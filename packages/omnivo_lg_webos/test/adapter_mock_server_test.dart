import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';
import 'package:omnivo_lg_webos/omnivo_lg_webos.dart';
import 'package:test/test.dart';

import 'support/mock_webos_server.dart';

void main() {
  late MockWebOsServer tv;
  late InMemoryCredentialStore store;
  late DiagnosticLog log;
  late List<String> wolSent;
  final connections = <LgWebOsConnection>[];

  LgWebOsAdapter adapter({
    Duration pairing = const Duration(seconds: 5),
    Duration request = const Duration(seconds: 2),
    int? port,
  }) => LgWebOsAdapter(
    credentials: store,
    log: log,
    port: port ?? tv.port,
    wakeConfirmTimeout: const Duration(milliseconds: 400),
    wakeProbeInterval: const Duration(milliseconds: 50),
    connectTimeout: const Duration(seconds: 2),
    requestTimeout: request,
    pairingTimeout: pairing,
    powerOffAckTimeout: const Duration(milliseconds: 300),
    wakeOnLan: (mac, host) async => wolSent.add(mac),
  );

  LgWebOsConnection open({LgWebOsAdapter? a, DeviceDescriptor? d}) {
    final ad = a ?? adapter();
    final c = ad.createConnection(d ?? ad.descriptorForManualHost('127.0.0.1')!);
    connections.add(c);
    return c;
  }

  Future<LgWebOsConnection> paired() async {
    final c = open();
    await c.connect();
    expect(await c.pair(), PairingStatus.paired);
    return c;
  }

  setUp(() async {
    tv = await MockWebOsServer.start();
    store = InMemoryCredentialStore();
    log = DiagnosticLog(capacity: 2000);
    wolSent = [];
  });

  tearDown(() async {
    for (final c in connections) {
      await c.dispose();
    }
    connections.clear();
    await tv.close();
  });

  group('connection & pairing lifecycle', () {
    test('connect unpaired: hello info, TLS fingerprint observed, capabilities unknown', () async {
      final c = open();
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
      expect(c.pairingStatus, PairingStatus.unpaired);
      expect(c.deviceUuid, tv.uuid);
      expect(c.tlsFingerprint, matches(RegExp(r'^([0-9a-f]{2}:){31}[0-9a-f]{2}$')));
      expect(c.state.info.extra['osReleaseVersion'], '11.2.0');
      for (final cap in DeviceCapability.values) {
        expect(c.capabilities[cap].status, SupportStatus.unknown);
      }
      final r = await c.execute(const VolumeStep(StepDirection.up));
      expect(r, isA<CommandUnsupported>());
      expect(tv.countUri('audio/volumeUp'), 0);
      expect(tv.ofType('register'), isEmpty, reason: 'connect must never start pairing');
    });

    test('pair (user approves): credentials stored, info + state populated', () async {
      final events = <String>[];
      final c = open();
      c.events.listen((e) {
        if (e is PairingChanged) events.add(e.status.name);
      });
      await c.connect();
      expect(await c.pair(), PairingStatus.paired);
      expect(events, ['awaitingUserApproval', 'paired']);
      final rec = LgPairingRecord.decode(await store.read(LgPairingRecord.storageKey(tv.uuid)))!;
      expect(rec.clientKey, tv.issuedKey);
      expect(rec.certSha256, c.tlsFingerprint);
      expect(rec.manifest, ManifestKind.signed);
      expect(rec.macAddresses, ['aa:bb:cc:dd:ee:01', 'aa:bb:cc:dd:ee:02']);
      expect(c.state.info.model, 'MOCK55');
      expect(c.state.info.softwareVersion, '33.22.65');
      expect(c.state.volume, 12);
      expect(c.state.muted, isFalse);
      expect(c.state.inputs, [const NamedItem('HDMI_1', 'HDMI 1'), const NamedItem('HDMI_2', 'HDMI 2')]);
      expect(c.state.currentInputId, 'HDMI_1');
      expect(c.state.apps!.map((a) => a.id), ['netflix', 'youtube.leanback.v4']);
      expect(c.state.powerState, 'Active');
      expect(c.capabilities[DeviceCapability.deviceInfo].evidence, CapabilityEvidence.observedResponse);
      expect(c.capabilities[DeviceCapability.volumeStep].evidence, CapabilityEvidence.protocolDefault);
      expect(c.capabilities[DeviceCapability.wakeOnLan].status, SupportStatus.supported);
    });

    test('pair() connects first when needed', () async {
      final c = open();
      expect(await c.pair(), PairingStatus.paired);
    });

    test('reconnect with stored credentials does not prompt', () async {
      final first = await paired();
      await first.disconnect();
      expect(first.capabilities[DeviceCapability.volumeStep].status, SupportStatus.temporarilyUnavailable);
      final promptsBefore = tv.prompts;
      final second = open();
      await second.connect();
      expect(second.pairingStatus, PairingStatus.paired);
      expect(tv.prompts, promptsBefore);
      final sentKey = (tv.ofType('register').last['payload'] as Map)['client-key'];
      expect(sentKey, tv.issuedKey);
      expect(await second.execute(const VolumeStep(StepDirection.down)), isA<CommandSucceeded>());
    });

    test('user rejects: rejected, nothing stored', () async {
      tv.pairing = MockPairing.reject;
      final c = open();
      expect(await c.pair(), PairingStatus.rejected);
      expect(store.keys, isEmpty);
      expect(c.state.lastError, isA<AuthorizationFailure>());
    });

    test('prompt ignored: times out locally, nothing stored', () async {
      tv.pairing = MockPairing.silent;
      final c = open(a: adapter(pairing: const Duration(milliseconds: 300)));
      expect(await c.pair(), PairingStatus.timedOut);
      expect(store.keys, isEmpty);
    });

    test('TV cancels prompt: timedOut', () async {
      tv.pairing = MockPairing.cancelError;
      expect(await open().pair(), PairingStatus.timedOut);
    });

    test('pairing is cancellable', () async {
      tv.pairing = MockPairing.silent;
      final c = open();
      await c.connect();
      final cancel = CancellationToken();
      final f = c.pair(cancel: cancel);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      cancel.cancel();
      expect(await f, PairingStatus.failed);
      expect(c.state.lastError, isA<CancelledFailure>());
      expect(c.state.connection, ConnectionStatus.disconnected, reason: 'socket closed → TV withdraws prompt');
      expect(store.keys, isEmpty);
    });

    test('signed manifest blacklisted → one unsigned retry → paired (unsigned recorded)', () async {
      tv.rejectSignedManifest = true;
      final c = await paired();
      final regs = tv.ofType('register').toList();
      expect(regs, hasLength(2));
      expect(((regs[0]['payload'] as Map)['manifest'] as Map).containsKey('signatures'), isTrue);
      expect(((regs[1]['payload'] as Map)['manifest'] as Map).containsKey('signatures'), isFalse);
      expect(c.manifestKind, ManifestKind.unsigned);
      // Reconnect goes straight to unsigned.
      await c.disconnect();
      final c2 = open();
      await c2.connect();
      expect(c2.pairingStatus, PairingStatus.paired);
      expect(tv.ofType('register'), hasLength(3));
    });

    test('stored key revoked on TV: no silent prompt, credentials deleted', () async {
      final c = await paired();
      await c.disconnect();
      tv.validKeys.clear();
      final c2 = open();
      await c2.connect();
      expect(c2.state.connection, ConnectionStatus.failed);
      expect(c2.state.lastError, isA<AuthorizationFailure>());
      expect(c2.pairingStatus, PairingStatus.unpaired);
      expect(store.keys, isEmpty);
    });

    test('forgetPairing removes credentials', () async {
      final c = await paired();
      await c.forgetPairing();
      expect(store.keys, isEmpty);
      expect(c.pairingStatus, PairingStatus.unpaired);
      expect(c.state.connection, ConnectionStatus.disconnected);
    });

    test('unreachable host → typed failure, not exception', () async {
      final port = tv.port;
      await tv.close();
      final a = LgWebOsAdapter(credentials: store, port: port, connectTimeout: const Duration(seconds: 1));
      final c = a.createConnection(a.descriptorForManualHost('127.0.0.1')!);
      connections.add(c);
      await c.connect();
      expect(c.state.connection, ConnectionStatus.failed);
      expect(c.state.lastError, isA<ConnectionFailure>());
      tv = await MockWebOsServer.start(); // for tearDown
    });
  });

  group('trust & identity', () {
    test('pin mismatch: refuses and never sends the client key', () async {
      final c = await paired();
      await c.disconnect();
      final rec = LgPairingRecord.decode(await store.read(LgPairingRecord.storageKey(tv.uuid)))!;
      await LgCredentialRepository(store).save(
        LgPairingRecord(
          deviceUuid: rec.deviceUuid,
          clientKey: rec.clientKey,
          certSha256: '00:11',
          manifest: rec.manifest,
        ),
      );
      final regsBefore = tv.ofType('register').length;
      final c2 = open();
      await c2.connect();
      expect(c2.state.connection, ConnectionStatus.failed);
      expect(c2.state.lastError, isA<TrustFailure>());
      expect(tv.ofType('register').length, regsBefore);
    });

    test('changed server certificate (different cert at same address) is refused', () async {
      final c = await paired();
      await c.disconnect();
      final port = tv.port;
      await tv.close();
      tv = await MockWebOsServer.start(cert: 'b', port: port);
      final c2 = open();
      await c2.connect();
      expect(c2.state.lastError, isA<TrustFailure>());
      expect(tv.ofType('register'), isEmpty);
    });

    test('different TV UUID at a discovered address is refused before registering', () async {
      final a = adapter();
      final d = DeviceDescriptor(
        id: DeviceId(LgWebOsAdapter.id, 'ffffffff-0000-0000-0000-000000000000'),
        adapterId: LgWebOsAdapter.id,
        type: DeviceType.tv,
        name: 'x',
        transport: ConnectionTransport(kind: TransportKind.lan, host: '127.0.0.1', port: tv.port),
      );
      final c = open(a: a, d: d);
      await c.connect();
      expect(c.state.lastError, isA<TrustFailure>());
      expect(tv.ofType('register'), isEmpty);
    });

    test('trust callback rejects other host/port', () async {
      final trust = LgTlsTrust(host: '127.0.0.1', port: tv.port + 1);
      await expectLater(
        IoWebSocketSsapSocket.connect(Uri.parse('wss://127.0.0.1:${tv.port}'), trust, const Duration(seconds: 2)),
        throwsA(isA<DeviceException>().having((e) => e.error, 'error', isA<TrustFailure>())),
      );
    });

    test('plaintext ws:// is refused (no downgrade path)', () async {
      await expectLater(
        IoWebSocketSsapSocket.connect(
          Uri.parse('ws://127.0.0.1:${tv.port}'),
          LgTlsTrust(host: '127.0.0.1', port: tv.port),
          const Duration(seconds: 1),
        ),
        throwsA(isA<DeviceException>().having((e) => e.error, 'error', isA<ProtocolFailure>())),
      );
    });

    test('adapter never writes the client key to diagnostic logs (independent of Redactor)', () async {
      final c = await paired();
      await c.execute(const VolumeStep(StepDirection.up));
      await c.disconnect();
      await open().connect();
      final all = log.entries.map((e) => e.toString()).join('\n');
      expect(all, isNot(contains(tv.issuedKey)));
      expect(all, isNot(contains('aa:bb:cc:dd:ee:01')), reason: 'MACs are not logged');
    });
  });

  group('commands', () {
    test('volume / mute / media / app / input / text map to SSAP requests', () async {
      final c = await paired();
      expect(await c.execute(const VolumeStep(StepDirection.up)), isA<CommandSucceeded>());
      expect(await c.execute(SetVolume(20)), isA<CommandSucceeded>());
      expect(await c.execute(const SetMute(true)), isA<CommandSucceeded>());
      expect(await c.execute(const MediaControl(MediaAction.pause)), isA<CommandSucceeded>());
      expect(await c.execute(const LaunchApp('netflix')), isA<CommandSucceeded>());
      expect(await c.execute(const SwitchInput('HDMI_2')), isA<CommandSucceeded>());
      expect(await c.execute(const SendText('hello')), isA<CommandSucceeded>());
      Map<String, Object?> payloadOf(String uri) =>
          tv.received.lastWhere((m) => m['uri'] == 'ssap://$uri')['payload'] as Map<String, Object?>;
      expect(payloadOf('audio/setVolume'), {'volume': 20});
      expect(payloadOf('audio/setMute'), {'mute': true});
      expect(payloadOf('system.launcher/launch'), {'id': 'netflix'});
      expect(payloadOf('tv/switchInput'), {'inputId': 'HDMI_2'});
      expect(payloadOf('com.webos.service.ime/insertText'), {
        'text': 'hello',
        'replace': false,
      }, reason: 'integer replace is silently dropped by webOS 11.2 (Phase 01-B regression)');
      expect(c.capabilities[DeviceCapability.volumeStep].evidence, CapabilityEvidence.observedResponse);
    });

    test('invalid ids/text are rejected locally', () async {
      final c = await paired();
      expect((await c.execute(const LaunchApp('a b;rm')) as CommandFailed).error, isA<InvalidInputFailure>());
      expect((await c.execute(const SwitchInput('')) as CommandFailed).error, isA<InvalidInputFailure>());
      expect((await c.execute(SendText('x' * 300)) as CommandFailed).error, isA<InvalidInputFailure>());
    });

    test('404 → CommandUnsupported(observedRejection); later calls not sent', () async {
      tv.errors['tv/channelUp'] = '404 no such service or method';
      final c = await paired();
      final r = await c.execute(const ChannelStep(StepDirection.up));
      expect(r, isA<CommandUnsupported>());
      expect((r as CommandUnsupported).state.evidence, CapabilityEvidence.observedRejection);
      expect(c.capabilities[DeviceCapability.channelStep].status, SupportStatus.unsupported);
      await c.execute(const ChannelStep(StepDirection.down));
      expect(tv.countUri('tv/channelDown'), 0);
    });

    test('401 on info endpoint marks capability unsupported but pairing proceeds', () async {
      tv.errors['tv/getExternalInputList'] = '401 insufficient permissions';
      final c = await paired();
      expect(c.capabilities[DeviceCapability.inputList].status, SupportStatus.unsupported);
      expect(c.state.inputs, isNull);
    });

    test('other device errors → CommandFailed(DeviceRejected)', () async {
      tv.errors['audio/volumeDown'] = '500 Application error';
      final c = await paired();
      final r = await c.execute(const VolumeStep(StepDirection.down));
      expect((r as CommandFailed).error, isA<DeviceRejected>());
      expect(c.capabilities[DeviceCapability.volumeStep].status, SupportStatus.supported);
    });

    test('timeout → CommandFailed(TimeoutFailure), sent exactly once (no retry)', () async {
      tv.silent.add('media.controls/play');
      final c = open(a: adapter(request: const Duration(milliseconds: 300)));
      await c.pair();
      final r = await c.execute(const MediaControl(MediaAction.play));
      expect((r as CommandFailed).error, isA<TimeoutFailure>());
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(tv.countUri('media.controls/play'), 1);
    });

    test('power off without ack → sent once, unconfirmed', () async {
      tv.silent.add('system/turnOff');
      final c = await paired();
      final r = await c.execute(const PowerOff()) as CommandSucceeded;
      expect(r.delivery, DeliveryLevel.sent);
      expect(tv.countUri('system/turnOff'), 1);
    });

    test('power on: WoL with stored MACs; a reply is only "reachable", never confirmed', () async {
      final c = await paired();
      final r = await c.execute(const PowerOn()) as CommandSucceeded;
      // Physically, webOS 11.2 answers hello (and reports "Active") with the
      // screen dark, so reachability must not be reported as confirmed.
      expect(r.delivery, DeliveryLevel.acknowledged);
      expect(r.stateConfirmed, isFalse);
      expect(wolSent, ['aa:bb:cc:dd:ee:01', 'aa:bb:cc:dd:ee:02']);
    });

    test('power on: TV never answers → reported as sent, not success-confirmed', () async {
      await paired();
      // Same stored pairing, but nothing listens on this port any more.
      final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = free.port;
      await free.close();
      final a = adapter(port: deadPort);
      final r = await open(a: a).execute(const PowerOn()) as CommandSucceeded;
      expect(r.delivery, DeliveryLevel.sent);
      expect(r.detail, contains('did not answer'));
    });

    test('power on: the WoL target is the validated address; a refused destination sends nothing (R-7)', () async {
      await paired();
      final d = DeviceDescriptor(
        id: DeviceId(LgWebOsAdapter.id, tv.uuid),
        adapterId: LgWebOsAdapter.id,
        type: DeviceType.tv,
        name: 'tv',
        transport: ConnectionTransport(kind: TransportKind.lan, host: 'tv.example', port: tv.port),
      );
      // The saved name now resolves outside the LAN (e.g. DNS rebinding).
      final refused = adapter()
        ..destinationCheck = (h) => resolveLocalDestination(h, lookup: (_) async => [InternetAddress('203.0.113.7')]);
      final r = await open(a: refused, d: d).execute(const PowerOn());
      expect(r, isA<CommandFailed>());
      expect(wolSent, isEmpty, reason: 'no magic packet towards an unvalidated destination');
      // Resolves locally: the packet is aimed at the validated address, not the raw name.
      final targets = <String>[];
      final ok = LgWebOsAdapter(
        credentials: store,
        port: tv.port,
        wakeConfirmTimeout: const Duration(milliseconds: 100),
        wakeProbeInterval: const Duration(milliseconds: 50),
        wakeOnLan: (mac, host) async => targets.add(host),
      )..destinationCheck = (h) => resolveLocalDestination(h, lookup: (_) async => [InternetAddress('192.168.1.50')]);
      await open(a: ok, d: d).execute(const PowerOn());
      expect(targets, isNotEmpty);
      expect(targets.toSet(), {'192.168.1.50'});
    });

    test('power state strings map to typed PowerState', () {
      expect(LgWebOsConnection.mapPowerState('Active'), PowerState.on);
      expect(LgWebOsConnection.mapPowerState('Active Standby'), PowerState.standby);
      expect(LgWebOsConnection.mapPowerState('Request Suspend'), PowerState.transitioning);
      expect(LgWebOsConnection.mapPowerState('Screen Off'), PowerState.on, reason: 'TV on, panel dark (aiowebostv)');
      expect(LgWebOsConnection.mapPowerState('Bogus'), isNull);
      expect(LgWebOsConnection.mapPowerState(null), isNull);
    });

    test('text input is reported as acknowledged only, never confirmed', () async {
      final c = await paired();
      final r = await c.execute(const SendText('hi')) as CommandSucceeded;
      expect(r.delivery, DeliveryLevel.acknowledged);
      final d = await c.execute(DeleteText(2)) as CommandSucceeded;
      expect(d.delivery, DeliveryLevel.acknowledged);
    });

    test('power on works while disconnected (TV off) using stored MACs', () async {
      final c = await paired();
      await c.disconnect();
      final r = await c.execute(const PowerOn());
      expect(r, isA<CommandSucceeded>());
      expect(wolSent, hasLength(2));
      // Fresh connection object for an SSDP-discovered (uuid-identified) TV.
      final a = adapter();
      final d = DeviceDescriptor(
        id: DeviceId(LgWebOsAdapter.id, tv.uuid),
        adapterId: LgWebOsAdapter.id,
        type: DeviceType.tv,
        name: 'tv',
        transport: ConnectionTransport(kind: TransportKind.lan, host: '127.0.0.1', port: tv.port),
      );
      expect(await open(a: a, d: d).execute(const PowerOn()), isA<CommandSucceeded>());
      expect(wolSent, hasLength(4));
      // Unknown TV (never paired, different host) → typed unsupported, nothing sent.
      final ua = adapter();
      final unknown = open(a: ua, d: ua.descriptorForManualHost('127.0.0.2'));
      expect(await unknown.execute(const PowerOn()), isA<CommandUnsupported>());
      expect(wolSent, hasLength(4));
    });

    test('navigation goes over the pointer socket', () async {
      final c = await paired();
      expect(await c.execute(const Navigate(NavigationKey.up)), isA<CommandSucceeded>());
      await c.execute(const Navigate(NavigationKey.ok));
      await c.execute(const PointerMove(3, 4));
      await c.execute(const PointerClick());
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(tv.pointerFrames, [
        'type:button\nname:UP\n\n',
        'type:button\nname:ENTER\n\n',
        'type:move\ndx:3\ndy:4\ndown:0\n\n',
        'type:click\n\n',
      ]);
      expect(tv.countUri('com.webos.service.networkinput/getPointerInputSocket'), 1);
    });

    test('pointer socket URL to another host or plaintext is refused', () async {
      for (final path in ['wss://10.9.9.9:${tv.port}/resources/x', 'ws://127.0.0.1:${tv.port}/resources/x']) {
        tv.pointerSocketPath = path;
        final c = await paired();
        final r = await c.execute(const Navigate(NavigationKey.left));
        expect((r as CommandFailed).error, isA<ProtocolFailure>(), reason: path);
        await c.dispose();
      }
      expect(tv.pointerFrames, isEmpty);
    });
  });

  group('robustness', () {
    test('subscription pushes update state', () async {
      final c = await paired();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      tv.push('audio/getVolume', {'volume': 30, 'muted': true});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.state.volume, 30);
      expect(c.state.muted, isTrue);
      expect(c.capabilities[DeviceCapability.stateSubscription].evidence, CapabilityEvidence.observedResponse);
    });

    test('connection drop → disconnected, capabilities temporarily unavailable, manual reconnect works', () async {
      final c = await paired();
      final conn = <ConnectionStatus>[];
      c.events.listen((e) {
        if (e is ConnectionChanged) conn.add(e.status);
      });
      await tv.dropAll();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(c.state.connection, ConnectionStatus.disconnected);
      expect(conn, [ConnectionStatus.disconnected]);
      expect(c.capabilities[DeviceCapability.mute].status, SupportStatus.temporarilyUnavailable);
      expect(c.state.powerState, isNull, reason: 'stale power state must not be shown');
      expect(c.state.volume, isNull);
      expect(c.state.inputs, isNotEmpty);
      expect((await c.execute(const SetMute(true)) as CommandFailed).error, isA<NotConnectedFailure>());
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(c.state.connection, ConnectionStatus.disconnected, reason: 'no automatic reconnect loop');
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
      expect(c.pairingStatus, PairingStatus.paired);
      expect(c.capabilities[DeviceCapability.mute].status, SupportStatus.supported);
    });

    test('malformed and unsolicited frames are ignored; flood closes session', () async {
      final c = await paired();
      tv.injectRaw('not json');
      tv.injectRaw('{"type":"response","id":"nobody","payload":{}}');
      tv.injectRaw(utf8.encode('binary'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.state.connection, ConnectionStatus.connected);
      expect(await c.execute(const VolumeStep(StepDirection.up)), isA<CommandSucceeded>());
      for (var i = 0; i < 25; i++) {
        tv.injectRaw('{bad');
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(c.state.connection, ConnectionStatus.disconnected);
    });

    test('oversized frame is dropped, not processed', () async {
      final c = await paired();
      tv.injectRaw('{"type":"response","id":"x","payload":{"a":"${'a' * (maxSsapMessageChars + 10)}"}}');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(c.state.connection, ConnectionStatus.connected);
      expect(log.entries.any((e) => e.message.contains('frame too large')), isTrue);
    });

    test('concurrent requests are correlated by id', () async {
      final c = await paired();
      final results = await Future.wait([for (var i = 0; i < 10; i++) c.execute(SetVolume(i))]);
      expect(results.every((r) => r is CommandSucceeded), isTrue);
      final vols = tv.received
          .where((m) => m['uri'] == 'ssap://audio/setVolume')
          .map((m) => (m['payload'] as Map)['volume']);
      expect(vols, [for (var i = 0; i < 10; i++) i]);
      final ids = tv.received.map((m) => m['id']).toList();
      expect(ids.toSet().length, ids.length, reason: 'unique ids');
    });
  });

  test('SSDP provider maps LG responses to descriptors (loopback)', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((r) {
      r.response.write(
        '<root><device><friendlyName>[LG] webOS TV MOCK</friendlyName>'
        '<manufacturer>LG Electronics</manufacturer><modelNumber>MOCK55</modelNumber></device></root>',
      );
      r.response.close();
    });
    final udp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    udp.listen((e) {
      final d = udp.receive();
      if (d == null) return;
      udp.send(
        ascii.encode(
          'HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1:${http.port}/\r\n'
          'ST: urn:lge-com:service:webos-second-screen:1\r\n'
          'USN: uuid:${tv.uuid}::urn:lge-com:service:webos-second-screen:1\r\n\r\n',
        ),
        d.address,
        d.port,
      );
    });
    final a = LgWebOsAdapter(
      credentials: store,
      ssdp: SsdpClient(
        target: InternetAddress.loopbackIPv4,
        port: udp.port,
        bind: () => RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0),
        sends: 1,
      ),
    );
    final found = await a.discoveryProviders
        .firstWhere((p) => p.id == 'ssdp')
        .discover(timeout: const Duration(milliseconds: 500))
        .toList();
    expect(found, hasLength(1));
    final d = found.single.descriptor;
    expect(d.id, DeviceId(LgWebOsAdapter.id, tv.uuid));
    expect(d.name, '[LG] webOS TV MOCK');
    expect(d.model, 'MOCK55');
    expect(d.transport.host, '127.0.0.1');
    expect(d.isSimulated, isFalse);
    udp.close();
    await http.close(force: true);
  });

  test('public destinations are refused before any connection (R-7)', () async {
    var opened = 0;
    final a = LgWebOsAdapter(
      credentials: InMemoryCredentialStore(),
      socketFactory: (uri, trust, timeout) async {
        opened++;
        throw const DeviceException(ConnectionFailure('should not be called'));
      },
    );
    expect(a.descriptorForManualHost('8.8.8.8'), isNull, reason: 'public literals refused up front');
    // A descriptor from elsewhere (e.g. a stale saved device) is refused by the connection.
    final c = a.createConnection(
      DeviceDescriptor(
        id: DeviceId(LgWebOsAdapter.id, 'host-8.8.8.8'),
        adapterId: LgWebOsAdapter.id,
        type: DeviceType.tv,
        name: 'public',
        transport: const ConnectionTransport(kind: TransportKind.lan, host: '8.8.8.8', port: 3001),
      ),
    );
    await c.connect();
    expect(c.state.connection, ConnectionStatus.failed);
    expect(c.state.lastError, isA<InvalidInputFailure>());
    expect(await a.probeHost('8.8.8.8'), isNull);
    expect(await a.identifyHost('1.1.1.1'), isNull);
    expect(opened, 0, reason: 'no socket is ever opened to a public address');
    await c.dispose();
  });

  test('a hostname is connected by its validated address, never re-resolved (R-7)', () async {
    final hosts = <String>[];
    final a = LgWebOsAdapter(
      credentials: InMemoryCredentialStore(),
      socketFactory: (uri, trust, timeout) async {
        hosts
          ..add(uri.host)
          ..add(trust.host);
        throw const DeviceException(ConnectionFailure('stop here'));
      },
    )..destinationCheck = (h) => resolveLocalDestination(h, lookup: (_) async => [InternetAddress('192.168.1.50')]);
    final c = a.createConnection(a.descriptorForManualHost('tv.lan')!);
    await c.connect();
    await a.identifyHost('tv.lan');
    expect(hosts, everyElement('192.168.1.50'));
    expect(hosts, hasLength(4));
    await c.dispose();
  });

  test('descriptorForManualHost validates input without network access', () {
    final a = LgWebOsAdapter(credentials: store);
    expect(a.descriptorForManualHost('192.168.1.226')!.id.toString(), 'lg-webos:host-192.168.1.226');
    expect(a.descriptorForManualHost('fe80::1')!.transport.uriHost, '[fe80::1]');
    expect(a.descriptorForManualHost('not a host'), isNull);
  });
}
