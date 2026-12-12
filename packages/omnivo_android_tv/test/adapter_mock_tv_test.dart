/// End-to-end tests against the loopback mock Android TV (real TLS, test-time
/// certificates). No packet ever leaves 127.0.0.1.
library;

import 'dart:async';
import 'dart:io';

import 'package:omnivo_android_tv/omnivo_android_tv.dart';
import 'package:omnivo_core/omnivo_core.dart';
import 'package:test/test.dart';

import 'support/harness.dart';
import 'support/mock_android_tv.dart';

Future<void> waitFor(bool Function() cond, {Duration timeout = const Duration(seconds: 3)}) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsed > timeout) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Flips the check byte so the code fails the local verification.
String mistype(String code) {
  final first = (int.parse(code.substring(0, 2), radix: 16) + 1) & 0xff;
  return '${first.toRadixString(16).padLeft(2, '0').toUpperCase()}${code.substring(2)}';
}

void main() {
  late MockAndroidTv tv;
  late InMemoryCredentialStore store;
  late DiagnosticLog log;
  late AndroidTvAdapter adapter;

  setUp(() async {
    tv = await MockAndroidTv.start();
    store = InMemoryCredentialStore();
    log = DiagnosticLog();
    adapter = adapterFor(tv, store, log: log);
  });
  tearDown(() => tv.close());

  AndroidTvConnection manual([String host = '127.0.0.1']) =>
      adapter.createConnection(adapter.descriptorForManualHost(host)!);

  Future<AndroidTvConnection> paired() async {
    final c = manual();
    await c.connect();
    expect(await c.pair(pin: pinFrom(tv)), PairingStatus.paired);
    return c;
  }

  group('pairing', () {
    test('happy path: unpaired connect, PIN, pinned record, remote session, capabilities', () async {
      final c = manual();
      final pairingEvents = <PairingStatus>[];
      c.events.listen((e) {
        if (e is PairingChanged) pairingEvents.add(e.status);
      });
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
      expect(c.pairingStatus, PairingStatus.unpaired);
      expect(c.methods, {PairingMethod.certificate, PairingMethod.pin});
      await waitFor(() => tv.pairingConnections == 1);
      expect(tv.clientNames, isEmpty, reason: 'connect() alone sends no pairing message');

      final requests = <PinRequest>[];
      final status = await c.pair(
        pin: (r) async {
          requests.add(r);
          return tv.lastCode!.toLowerCase(); // case-insensitive entry
        },
      );
      expect(status, PairingStatus.paired);
      expect(requests.single.length, 6);
      expect(requests.single.hex, isTrue);
      expect(requests.single.attempt, 1);
      expect(pairingEvents, containsAllInOrder([PairingStatus.awaitingPin, PairingStatus.paired]));
      expect(tv.clientNames, ['Omnivo']);
      expect(tv.secretsReceived, 1);
      expect(c.state.connection, ConnectionStatus.connected);
      expect(tv.clientConfigureFeatures, [allFeatures]);
      expect(c.negotiatedFeatures, allFeatures);

      // State pushed by the TV.
      expect(c.state.power, PowerState.on);
      expect(c.state.volume, 7);
      expect(c.state.muted, isFalse);
      expect(c.state.currentAppId, 'com.google.android.youtube.tv');
      expect(c.state.info.model, 'Mock Model');
      expect(c.state.info.extra['remoteServiceVersion'], '6.0.0');

      // Capabilities with evidence and constraints.
      final caps = c.capabilities;
      expect(caps[DeviceCapability.navigation].isUsable, isTrue);
      expect(caps[DeviceCapability.navigation].evidence, CapabilityEvidence.deviceAdvertised);
      expect(caps[DeviceCapability.navigation].constraint<OptionsConstraint>()!.options, {
        for (final k in NavigationKey.values) k.name,
      });
      expect(caps[DeviceCapability.mediaPlayback].constraint<OptionsConstraint>()!.options, {
        for (final a in MediaAction.values) a.name,
      });
      expect(caps[DeviceCapability.volumeStep].constraint<RangeConstraint>(), const RangeConstraint(0, 15));
      expect(caps[DeviceCapability.mute].isUsable, isTrue);
      expect(caps[DeviceCapability.textInput].constraint<MaxLengthConstraint>()!.maxLength, 256);
      for (final cap in [
        DeviceCapability.volumeSet,
        DeviceCapability.powerOn,
        DeviceCapability.powerOff,
        DeviceCapability.inputSwitch,
        DeviceCapability.pointer,
        DeviceCapability.appList,
      ]) {
        expect(caps[cap].status, SupportStatus.unsupported, reason: cap.name);
        expect(caps[cap].reason, isNotNull, reason: cap.name);
      }

      // Pins stored for this device only, plus the per-install client identity.
      expect(store.keys.toSet(), {'omnivo.android-tv.client-identity', 'omnivo.android-tv.device.host-127.0.0.1'});
      final rec = AndroidTvDeviceRecord.decode(await store.read('omnivo.android-tv.device.host-127.0.0.1'))!;
      expect(rec.pairingPin, sha256Hex(TestIdentities.server.certificateDer));
      expect(rec.name, 'Mock Google TV');
      await c.dispose();
    });

    test('a mistyped code is rejected locally and re-prompted (nothing sent)', () async {
      final c = manual();
      await c.connect();
      final attempts = <int>[];
      final status = await c.pair(
        pin: (r) async {
          attempts.add(r.attempt);
          return switch (r.attempt) {
            1 => mistype(tv.lastCode!),
            2 => 'not-hex',
            _ => tv.lastCode,
          };
        },
      );
      expect(status, PairingStatus.paired);
      expect(attempts, [1, 2, 3]);
      expect(tv.secretsReceived, 1, reason: 'only the correct code reaches the TV');
      await c.dispose();
    });

    test('too many wrong codes → failed, no secret ever sent, pairing socket closed', () async {
      final c = manual();
      await c.connect();
      var asked = 0;
      final status = await c.pair(
        pin: (r) async {
          asked++;
          return mistype(tv.lastCode!);
        },
      );
      expect(status, PairingStatus.failed);
      expect(asked, 3);
      expect(tv.secretsReceived, 0);
      expect(c.state.lastError, isA<AuthorizationFailure>());
      expect(await store.read('omnivo.android-tv.device.host-127.0.0.1'), isNull);
      expect(c.state.connection, ConnectionStatus.disconnected);
      await c.dispose();
    });

    test('user cancels at the PIN prompt (provider returns null)', () async {
      final c = manual();
      await c.connect();
      expect(await c.pair(pin: (_) async => null), PairingStatus.failed);
      expect(c.state.lastError, isA<CancelledFailure>());
      expect(tv.secretsReceived, 0);
      await c.dispose();
    });

    test('no PIN provider → failed without contacting the TV', () async {
      final c = manual();
      await c.connect();
      expect(await c.pair(), PairingStatus.failed);
      expect(tv.clientNames, isEmpty);
      await c.dispose();
    });

    test('cancellation token while waiting for the PIN', () async {
      final c = manual();
      await c.connect();
      final cancel = CancellationToken();
      final never = Completer<String?>();
      final f = c.pair(
        cancel: cancel,
        pin: (_) {
          Timer(const Duration(milliseconds: 50), cancel.cancel);
          return never.future;
        },
      );
      expect(await f.timeout(const Duration(seconds: 2)), PairingStatus.failed);
      expect(c.state.lastError, isA<CancelledFailure>());
      expect(c.state.connection, isNot(ConnectionStatus.connected));
      await c.dispose();
    });

    test('PIN entry timeout → timedOut', () async {
      final a = adapterFor(tv, store, pinEntryTimeout: const Duration(milliseconds: 100));
      final c = a.createConnection(a.descriptorForManualHost('127.0.0.1')!);
      await c.connect();
      expect(await c.pair(pin: (_) => Completer<String?>().future), PairingStatus.timedOut);
      await c.dispose();
    });

    test('TV rejects the secret (STATUS_BAD_SECRET) → rejected', () async {
      tv.rejectSecret = true;
      final c = manual();
      await c.connect();
      expect(await c.pair(pin: pinFrom(tv)), PairingStatus.rejected);
      expect(c.state.lastError, isA<AuthorizationFailure>());
      expect(await store.read('omnivo.android-tv.device.host-127.0.0.1'), isNull);
      await c.dispose();
    });

    test('pair() works without a prior connect()', () async {
      final c = manual();
      expect(await c.pair(pin: pinFrom(tv)), PairingStatus.paired);
      expect(c.state.connection, ConnectionStatus.connected);
      await c.dispose();
    });
  });

  group('trust', () {
    test('TV certificate changed after pairing → TrustFailure, never downgraded', () async {
      final c = await paired();
      await c.dispose();
      final impostor = await MockAndroidTv.start(server: TestIdentities.otherServer);
      addTearDown(impostor.close);
      final a2 = adapterFor(impostor, store); // same store, same manual descriptor
      final c2 = a2.createConnection(a2.descriptorForManualHost('127.0.0.1')!);
      await c2.connect();
      expect(c2.state.connection, ConnectionStatus.failed);
      expect(c2.state.lastError, isA<TrustFailure>());
      expect(impostor.remoteConnections, 0, reason: 'handshake refused before any session');
      // Re-pairing over the existing pin is refused too (forget first).
      expect(await c2.pair(pin: pinFrom(impostor)), PairingStatus.failed);
      expect(c2.state.lastError, isA<TrustFailure>());
      expect(impostor.clientNames, isEmpty);
      // The stored pin is untouched.
      final rec = AndroidTvDeviceRecord.decode(await store.read('omnivo.android-tv.device.host-127.0.0.1'))!;
      expect(rec.pairingPin, sha256Hex(TestIdentities.server.certificateDer));
      // After forgetPairing the user can pair the new TV deliberately.
      await c2.forgetPairing();
      expect(await c2.pair(pin: pinFrom(impostor)), PairingStatus.paired);
      await c2.dispose();
    });

    test('remote port presenting a different certificate than at pairing → TrustFailure', () async {
      final split = await MockAndroidTv.start(remoteServer: TestIdentities.otherServer);
      addTearDown(split.close);
      final a = adapterFor(split, store);
      final c = a.createConnection(a.descriptorForManualHost('127.0.0.1')!);
      await c.pair(pin: pinFrom(split));
      expect(c.state.connection, ConnectionStatus.failed);
      expect(c.state.lastError, isA<TrustFailure>());
      expect(split.openRemoteSessions, 0);
      await c.dispose();
    });

    test('cancelling a reconnect does not mark the device unpaired', () async {
      Completer<void>? gate;
      final a = adapterFor(
        tv,
        store,
        socketFactory: (ep) async {
          await gate?.future;
          return IoAtvSocket.connect(ep);
        },
      );
      final c = a.createConnection(a.descriptorForManualHost('127.0.0.1')!);
      expect(await c.pair(pin: pinFrom(tv)), PairingStatus.paired);
      await c.disconnect();
      gate = Completer<void>();
      final cancel = CancellationToken();
      final f = c.connect(cancel: cancel);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancel.cancel();
      gate.complete();
      await f;
      expect(c.state.lastError, isA<CancelledFailure>());
      expect(c.pairingStatus, PairingStatus.paired, reason: 'our own cancel is not a TV rejection');
      expect(await store.read('omnivo.android-tv.device.host-127.0.0.1'), isNotNull);
      gate = null;
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
      await c.dispose();
    });

    test('MAC-based descriptor refuses a different TV at the same address', () async {
      final d = DeviceDescriptor(
        id: DeviceId('android-tv', AndroidTvAdapter.localIdForMac('aa:bb:cc:dd:ee:02')),
        adapterId: 'android-tv',
        type: DeviceType.tv,
        name: 'Other',
        transport: ConnectionTransport(kind: TransportKind.lan, host: '127.0.0.1', port: tv.remotePort),
      );
      final c = adapter.createConnection(d);
      await c.connect();
      expect(c.state.connection, ConnectionStatus.failed);
      expect(c.state.lastError, isA<TrustFailure>());
      await c.dispose();
    });

    test('TV forgot this client: silent close after handshake → AuthorizationFailure', () async {
      final c = await paired();
      await c.disconnect();
      tv.pairedClients.clear();
      await c.connect();
      expect(c.state.connection, ConnectionStatus.failed);
      expect(c.state.lastError, isA<AuthorizationFailure>());
      expect(c.pairingStatus, PairingStatus.unpaired);
      await c.dispose();
    });

    test('TV refuses the client certificate during the TLS handshake → AuthorizationFailure', () async {
      final strict = await MockAndroidTv.start(rejectRemoteAtTls: true);
      addTearDown(strict.close);
      final a = adapterFor(strict, store);
      final c = a.createConnection(a.descriptorForManualHost('127.0.0.1')!);
      final status = await c.pair(pin: pinFrom(strict));
      expect(status, PairingStatus.unpaired);
      expect(c.state.lastError, isA<AuthorizationFailure>());
      await c.dispose();
    });
  });

  group('remote session', () {
    test('answers keepalive pings (ping → pong with the same value)', () async {
      final c = await paired();
      tv.ping(42);
      tv.ping(-7);
      await waitFor(() => tv.pingResponses.length == 2);
      expect(tv.pingResponses, [42, -7]);
      expect(c.pingsAnswered, 2);
      await c.dispose();
    });

    test('no keepalive within idleTimeout closes the session (no reconnect)', () async {
      final a = adapterFor(tv, store, idleTimeout: const Duration(milliseconds: 800));
      final c = a.createConnection(a.descriptorForManualHost('127.0.0.1')!);
      await c.connect();
      await c.pair(pin: pinFrom(tv));
      // Pings keep it alive …
      for (var i = 0; i < 12; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        tv.ping(i);
      }
      expect(c.state.connection, ConnectionStatus.connected);
      // … silence does not.
      await waitFor(() => c.state.connection == ConnectionStatus.disconnected);
      expect(c.state.lastError, isA<TimeoutFailure>());
      expect(c.capabilities[DeviceCapability.navigation].status, SupportStatus.temporarilyUnavailable);
      final before = tv.remoteConnections;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(tv.remoteConnections, before, reason: 'never reconnects on its own');
      await c.dispose();
    });

    test('commands sent by the user also keep the session alive (TV skips pings then)', () async {
      final a = adapterFor(tv, store, idleTimeout: const Duration(milliseconds: 800));
      final c = a.createConnection(a.descriptorForManualHost('127.0.0.1')!);
      await c.pair(pin: pinFrom(tv));
      for (var i = 0; i < 16; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await c.execute(const Navigate(NavigationKey.down));
      }
      expect(c.state.connection, ConnectionStatus.connected);
      await c.dispose();
    });

    test('every supported command is serialized to the right key / message', () async {
      final c = await paired();
      final results = <String, CommandResult>{};
      Future<void> run(DeviceCommand cmd) async => results[cmd.name] = await c.execute(cmd);
      for (final k in NavigationKey.values) {
        await run(Navigate(k));
      }
      for (final a in MediaAction.values) {
        await run(MediaControl(a));
      }
      await run(const ChannelStep(StepDirection.up));
      await run(const ChannelStep(StepDirection.down));
      await run(const SendEnter());
      await run(DeleteText(3));
      await waitFor(() => tv.keys.length == 20);
      expect(tv.keys, [19, 20, 21, 22, 23, 4, 3, 82, 126, 127, 86, 89, 90, 85, 166, 167, 66, 67, 67, 67]);
      for (final r in results.values) {
        expect((r as CommandSucceeded).delivery, DeliveryLevel.sent, reason: 'fire-and-forget keys');
      }

      tv.keys.clear();
      final up = await c.execute(const VolumeStep(StepDirection.up));
      expect((up as CommandSucceeded).delivery, DeliveryLevel.confirmed);
      expect(c.state.volume, 8);
      final down = await c.execute(const VolumeStep(StepDirection.down));
      expect((down as CommandSucceeded).delivery, DeliveryLevel.confirmed);
      expect(c.state.volume, 7);
      // A volume push that did not move the requested way is not proof.
      tv.volumeStuck = true;
      final stuck = await c.execute(const VolumeStep(StepDirection.up));
      expect((stuck as CommandSucceeded).delivery, DeliveryLevel.sent);
      tv.volumeStuck = false;
      final mute = await c.execute(const ToggleMute());
      expect((mute as CommandSucceeded).stateConfirmed, isTrue);
      expect(c.state.muted, isTrue);
      final setMute = await c.execute(const SetMute(true));
      // Nothing is sent (mute is a toggle) and the cached state may be stale.
      expect((setMute as CommandSucceeded).delivery, DeliveryLevel.acknowledged);
      final unmute = await c.execute(const SetMute(false));
      expect((unmute as CommandSucceeded).stateConfirmed, isTrue);
      expect(c.state.muted, isFalse);
      final power = await c.execute(const TogglePower());
      expect((power as CommandSucceeded).stateConfirmed, isTrue);
      expect(c.state.power, PowerState.standby);
      expect(tv.keys, [24, 25, 24, 164, 164, 26], reason: 'SetMute(true) while muted sends nothing');

      final text = await c.execute(const SendText('héllo'));
      expect((text as CommandSucceeded).delivery, DeliveryLevel.sent);
      await waitFor(() => tv.texts.isNotEmpty);
      expect(tv.texts, ['héllo']);

      expect(await c.execute(const LaunchApp('https://www.youtube.com')), isA<CommandSucceeded>());
      expect(await c.execute(const LaunchApp('com.netflix.ninja')), isA<CommandSucceeded>());
      final bad = await c.execute(const LaunchApp('file:///etc/passwd'));
      expect((bad as CommandFailed).error, isA<InvalidInputFailure>());
      final badText = await c.execute(SendText('a' * 257));
      expect((badText as CommandFailed).error, isA<InvalidInputFailure>());
      await waitFor(() => tv.appLinks.length == 2);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(tv.appLinks, ['https://www.youtube.com', 'com.netflix.ninja']);
      expect(tv.texts, hasLength(1));
      await c.dispose();
    });

    test('without a state push, delivery is honestly reported as sent', () async {
      final c = await paired();
      tv.reactToKeys = false;
      final r = await c.execute(const VolumeStep(StepDirection.up));
      expect((r as CommandSucceeded).delivery, DeliveryLevel.sent);
      expect(tv.keys, [24]);
      await c.dispose();
    });

    test('unsupported commands are never sent', () async {
      final c = await paired();
      for (final cmd in [
        const PowerOn(),
        const PowerOff(),
        SetVolume(10),
        const SwitchInput('HDMI_1'),
        const PointerMove(1, 1),
        const PointerClick(),
        const PointerScroll(0, 1),
      ]) {
        expect(await c.execute(cmd), isA<CommandUnsupported>(), reason: cmd.name);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(tv.keys, isEmpty);
      expect(tv.appLinks, isEmpty);
      await c.dispose();
    });

    test('features the TV does not enable are unsupported and never sent', () async {
      tv.features = 1 | 32 | 64; // ping, power, volume — no key/ime/app link
      final c = await paired();
      expect(c.capabilities[DeviceCapability.navigation].status, SupportStatus.unsupported);
      expect(c.capabilities[DeviceCapability.navigation].evidence, CapabilityEvidence.deviceAdvertised);
      expect(c.capabilities[DeviceCapability.textInput].status, SupportStatus.unsupported);
      expect(c.capabilities[DeviceCapability.appLaunch].status, SupportStatus.unsupported);
      expect(await c.execute(const Navigate(NavigationKey.ok)), isA<CommandUnsupported>());
      expect(await c.execute(const SendText('x')), isA<CommandUnsupported>());
      expect(await c.execute(const LaunchApp('com.a.b')), isA<CommandUnsupported>());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(tv.keys, isEmpty);
      expect(tv.texts, isEmpty);
      expect(tv.clientConfigureFeatures, [1 | 32 | 64], reason: 'client only enables what both support');
      await c.dispose();
    });

    test('reported volume maximum becomes the RangeConstraint', () async {
      final c = await paired();
      tv
        ..volumeMax = 100
        ..volumeLevel = 40;
      tv.pushVolumeToAll();
      await waitFor(() => c.state.volume == 40);
      expect(c.capabilities[DeviceCapability.volumeStep].constraint<RangeConstraint>(), const RangeConstraint(0, 100));
      // An implausible report is ignored for the range.
      tv
        ..volumeMax = 0
        ..volumeLevel = 3;
      tv.pushVolumeToAll();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.state.volume, 40);
      expect(c.capabilities[DeviceCapability.volumeStep].constraint<RangeConstraint>(), const RangeConstraint(0, 100));
      await c.dispose();
    });

    test('malformed messages: tolerated up to the limit, then the session closes', () async {
      final c = await paired();
      final junk = MessageFramer.frame([0x0b]); // wire type 3 (group) → undecodable
      for (var i = 0; i < 5; i++) {
        tv.sendRawToRemote(junk);
      }
      tv.ping(1);
      await waitFor(() => tv.pingResponses.isNotEmpty);
      expect(c.state.connection, ConnectionStatus.connected);
      tv.sendRawToRemote(junk);
      await waitFor(() => c.state.connection == ConnectionStatus.disconnected);
      expect(c.state.lastError, isA<ProtocolFailure>());
      await c.dispose();
    });

    test('oversize frame closes immediately', () async {
      final c = await paired();
      tv.sendRawToRemote(encodeVarint(maxMessageBytes + 1));
      await waitFor(() => c.state.connection == ConnectionStatus.disconnected);
      expect(c.state.lastError, isA<ProtocolFailure>());
      await c.dispose();
    });

    test('TV never finishes the handshake → TimeoutFailure', () async {
      final c = await paired();
      await c.disconnect();
      tv.sendStart = false;
      await c.connect();
      expect(c.state.connection, ConnectionStatus.failed);
      expect(c.state.lastError, isA<TimeoutFailure>());
      await c.dispose();
    });
  });

  group('lifecycle', () {
    test('connection lost → disconnected; manual reconnect uses stored credentials', () async {
      final c = await paired();
      tv.dropAll();
      await waitFor(() => c.state.connection == ConnectionStatus.disconnected);
      expect(c.state.volume, isNull);
      expect(c.capabilities[DeviceCapability.volumeStep].status, SupportStatus.temporarilyUnavailable);
      final conns = tv.remoteConnections;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(tv.remoteConnections, conns, reason: 'no reconnect loop');
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
      expect(c.pairingStatus, PairingStatus.paired);
      expect(c.capabilities[DeviceCapability.volumeStep].isUsable, isTrue);
      expect(tv.secretsReceived, 1, reason: 'no re-pairing');
      // A brand-new connection object (e.g. app restart) also reconnects.
      final c2 = manual();
      await c2.connect();
      expect(c2.pairingStatus, PairingStatus.paired);
      await c.dispose();
      await c2.dispose();
    });

    test('connect cancelled before it starts', () async {
      final c = manual();
      final cancel = CancellationToken()..cancel();
      await c.connect(cancel: cancel);
      expect(c.state.connection, ConnectionStatus.failed);
      expect(c.state.lastError, isA<CancelledFailure>());
      await c.dispose();
    });

    test('connect cancelled while the socket is opening; late socket is closed', () async {
      final opened = <AtvSocket>[];
      final gate = Completer<void>();
      final a = adapterFor(
        tv,
        store,
        socketFactory: (ep) async {
          await gate.future;
          final s = await IoAtvSocket.connect(ep);
          opened.add(s);
          return s;
        },
      );
      final c = a.createConnection(a.descriptorForManualHost('127.0.0.1')!);
      final cancel = CancellationToken();
      final f = c.connect(cancel: cancel);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancel.cancel();
      await f;
      expect(c.state.lastError, isA<CancelledFailure>());
      gate.complete();
      await waitFor(() => opened.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.state.connection, ConnectionStatus.failed);
      await c.dispose();
    });

    test('disconnect() during connect wins (session generation)', () async {
      final c = manual();
      final f = c.connect();
      await c.disconnect();
      await f;
      expect(c.state.connection, isNot(ConnectionStatus.connected));
      await c.dispose();
    });

    test('forgetPairing removes only this device; client identity stays', () async {
      final c = await paired();
      await c.forgetPairing();
      expect(store.keys.toList(), ['omnivo.android-tv.client-identity']);
      expect(c.pairingStatus, PairingStatus.unpaired);
      await c.dispose();
    });
  });

  group('isolation and secrets', () {
    test('credentials are per device; the client certificate is shared', () async {
      final a = await paired();
      // Another TV (other identity, other MAC) identified by its probe id.
      final tv2 = await MockAndroidTv.start(server: TestIdentities.otherServer);
      addTearDown(tv2.close);
      final a2 = adapterFor(tv2, store);
      final d2 = (await a2.probeHost('127.0.0.1'))!;
      final c2 = a2.createConnection(d2);
      await c2.connect();
      expect(c2.pairingStatus, PairingStatus.unpaired, reason: 'pins of TV 1 never apply to TV 2');
      expect(await c2.pair(pin: pinFrom(tv2)), PairingStatus.paired);
      expect(store.keys.toSet(), {
        'omnivo.android-tv.client-identity',
        'omnivo.android-tv.device.host-127.0.0.1',
        'omnivo.android-tv.device.${d2.id.localId}',
      });
      final r1 = AndroidTvDeviceRecord.decode(await store.read('omnivo.android-tv.device.host-127.0.0.1'))!;
      final r2 = AndroidTvDeviceRecord.decode(await store.read('omnivo.android-tv.device.${d2.id.localId}'))!;
      expect(r1.pairingPin, isNot(r2.pairingPin));
      await c2.forgetPairing();
      expect(await store.read('omnivo.android-tv.device.host-127.0.0.1'), isNotNull);
      await a.dispose();
      await c2.dispose();
    });

    test('logs never contain the PIN, the private key, the certificate or the MAC', () async {
      final c = await paired();
      await c.execute(const SendText('secret text'));
      await c.forgetPairing();
      final all = log.entries.map((e) => e.toString()).join('\n');
      expect(all, isNot(contains(tv.lastCode!)));
      expect(all.toLowerCase(), isNot(contains(tv.lastCode!.toLowerCase())));
      expect(all, isNot(contains('PRIVATE KEY')));
      expect(all, isNot(contains('BEGIN CERTIFICATE')));
      expect(all.toLowerCase(), isNot(contains('aa:bb:cc:dd:ee:01')));
      expect(all, isNot(contains('secret text')));
      await c.dispose();
    });
  });

  group('destination validation', () {
    test('public IP is refused before any socket is opened', () async {
      var calls = 0;
      final a = adapterFor(
        tv,
        store,
        socketFactory: (ep) {
          calls++;
          return IoAtvSocket.connect(ep);
        },
      );
      final c = a.createConnection(a.descriptorForManualHost('8.8.8.8')!);
      await c.connect();
      expect(c.state.connection, ConnectionStatus.failed);
      expect(c.state.lastError, isA<InvalidInputFailure>());
      expect(await c.pair(pin: (_) async => '000000'), PairingStatus.failed);
      expect(await a.probeHost('8.8.8.8'), isNull);
      expect(await a.probeHost('100.64.0.1'), isNull, reason: 'CGNAT is not local');
      expect(calls, 0);
      await c.dispose();
    });

    test('a hostname that resolves publicly is refused (DNS rebinding)', () async {
      var calls = 0;
      final a = AndroidTvAdapter(
        credentials: store,
        identityGenerator: () async => TestIdentities.client,
        hostLookup: (h) async => [InternetAddress('192.168.1.5'), InternetAddress('93.184.216.34')],
        socketFactory: (ep) {
          calls++;
          throw StateError('must not connect');
        },
      );
      final c = a.createConnection(a.descriptorForManualHost('tv.example')!);
      await c.connect();
      expect(c.state.lastError, isA<InvalidInputFailure>());
      expect(calls, 0);
      await c.dispose();
    });
  });

  group('probeHost', () {
    test('identifies the TV from its certificate without pairing or credentials', () async {
      final d = await adapter.probeHost('127.0.0.1', timeout: const Duration(seconds: 2));
      expect(d, isNotNull);
      expect(d!.id.localId, AndroidTvAdapter.localIdForMac('aa:bb:cc:dd:ee:01'), reason: 'same id as mDNS bt');
      expect(d.name, 'Mock Google TV');
      expect(d.adapterId, 'android-tv');
      expect(tv.clientNames, isEmpty);
      expect(tv.pairingConnections, 0, reason: 'handshake refused by the probe: no session');
      expect(store.keys, isEmpty, reason: 'probe never creates or reads credentials');
    });

    test('a TLS service that is not an Android TV → null; closed port → null', () async {
      final nonTv = generateSelfSignedIdentity(commonName: 'printer.local', bits: 1024);
      final notTv = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext(withTrustedRoots: false)
          ..useCertificateChainBytes(nonTv.certificatePem.codeUnits)
          ..usePrivateKeyBytes(nonTv.privateKeyPem.codeUnits),
      );
      notTv.listen((_) {}, onError: (Object _) {});
      addTearDown(notTv.close);
      final a0 = AndroidTvAdapter(credentials: store, pairingPort: notTv.port);
      expect(await a0.probeHost('127.0.0.1', timeout: const Duration(seconds: 1)), isNull);
      final plain = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      plain.listen((s) => s.write('HTTP/1.0 200 OK\r\n\r\n'));
      addTearDown(plain.close);
      final a = AndroidTvAdapter(credentials: store, pairingPort: plain.port);
      expect(await a.probeHost('127.0.0.1', timeout: const Duration(seconds: 1)), isNull);
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      final a2 = AndroidTvAdapter(credentials: store, pairingPort: port);
      expect(await a2.probeHost('127.0.0.1', timeout: const Duration(seconds: 1)), isNull);
    });

    test('honours cancel', () async {
      final cancel = CancellationToken()..cancel();
      expect(await adapter.probeHost('127.0.0.1', cancel: cancel), isNull);
    });
  });
}
