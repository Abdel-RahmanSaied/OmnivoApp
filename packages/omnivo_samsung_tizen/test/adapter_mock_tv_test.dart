/// End-to-end adapter tests against the loopback mock Samsung TV.
library;

import 'dart:convert';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_samsung_tizen/omnivo_samsung_tizen.dart';
import 'package:test/test.dart';

import 'support/harness.dart';
import 'support/mock_samsung_tv.dart';
import 'support/test_certs.dart';

const duidA = 'be9554b9-c9fb-41f4-8920-22da015376a4';
const duidB = '0dd7f9c9-b9a0-4b7e-8c3e-1f2b3c4d5e6f';

void main() {
  late TestCerts certs;
  late MockSamsungTv tv;
  late InMemoryCredentialStore store;
  late Recorder rec;
  setUpAll(() async => certs = await TestCerts.generate());
  tearDownAll(() async => certs.dispose());
  setUp(() async {
    tv = await MockSamsungTv.start(certs.a);
    store = InMemoryCredentialStore();
    rec = Recorder();
  });
  tearDown(() async => tv.close());

  Future<SamsungTizenConnection> paired({SamsungTizenAdapter? adapter}) async {
    final a = adapter ?? buildAdapter(tv: tv, store: store, rec: rec);
    final c = manualConnection(a);
    await c.connect();
    expect(await c.pair(), PairingStatus.paired);
    return c;
  }

  group('pairing (2018+ wss + token)', () {
    test('connect without credentials opens no WebSocket; pair → Allow → token stored', () async {
      final a = buildAdapter(tv: tv, store: store, rec: rec);
      final c = manualConnection(a);
      final pairing = <PairingStatus>[];
      c.events.listen((e) {
        if (e is PairingChanged) pairing.add(e.status);
      });
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
      expect(c.state.pairing, PairingStatus.unpaired);
      expect(rec.socketUris, isEmpty, reason: 'no prompt is raised by connect()');
      expect(tv.prompts, 0);
      expect(c.pairing.methods, {PairingMethod.userApproval});

      expect(await c.pair(), PairingStatus.paired);
      expect(pairing, containsAllInOrder([PairingStatus.awaitingUserApproval, PairingStatus.paired]));
      expect(tv.prompts, 1);
      expect(tv.secureUpgrades, 1);
      expect(tv.upgradeQueries.single['name'], base64.encode(utf8.encode('Omnivo')));
      expect(tv.upgradeQueries.single.containsKey('token'), isFalse);
      expect(store.keys, containsAll(['omnivo.samsung-tizen.$duidA', 'omnivo.samsung-tizen.host.127.0.0.1']));
      final record = await a.credentials.load(duidA);
      expect(record!.token, tv.issuedToken);
      expect(record.secure, isTrue);
      expect(record.certDer, isNotEmpty);
      expect(record.mac, 'aa:bb:cc:dd:ee:01');
      await c.dispose();
    });

    test('capabilities after pairing: protocol defaults, observed device info/app list, UI constraints', () async {
      final c = await paired();
      final caps = c.capabilities;
      expect(caps[DeviceCapability.volumeStep].evidence, CapabilityEvidence.protocolDefault);
      expect(caps[DeviceCapability.deviceInfo].evidence, CapabilityEvidence.observedResponse);
      expect(caps[DeviceCapability.appList].evidence, CapabilityEvidence.observedResponse);
      expect(caps[DeviceCapability.mediaPlayback].constraint<OptionsConstraint>()!.options, {
        'play',
        'pause',
        'stop',
        'rewind',
        'fastForward',
      });
      expect(
        caps[DeviceCapability.navigation].constraint<OptionsConstraint>()!.options,
        NavigationKey.values.map((k) => k.name).toSet(),
      );
      expect(caps[DeviceCapability.inputSwitch].constraint<OptionsConstraint>()!.options, {'TV', 'HDMI'});
      for (final cap in [
        DeviceCapability.powerOff,
        DeviceCapability.volumeSet,
        DeviceCapability.mute,
        DeviceCapability.pointer,
        DeviceCapability.textDelete,
        DeviceCapability.inputList,
        DeviceCapability.stateSubscription,
      ]) {
        expect(caps[cap].status, SupportStatus.unsupported, reason: cap.name);
      }
      expect(caps[DeviceCapability.textInput].status, SupportStatus.temporarilyUnavailable);
      expect(caps[DeviceCapability.powerOn].status, SupportStatus.supported);
      expect(c.state.apps!.map((a) => a.id), ['111299001912', 'org.tizen.browser']);
      expect(c.state.power, PowerState.on);
      expect(c.state.powerState, 'on');
      expect(c.state.info.model, 'UE43LS003');
      expect(c.state.info.extra['generation'], 'tizenToken');
      await c.dispose();
    });

    test('non-outcome events before ms.channel.connect are skipped (any name)', () async {
      tv.preConnectEvents = ['ed.edenTV.update', 'ms.remote.touchEnable', 'vendor.unknown.event'];
      final c = await paired();
      expect(c.state.pairing, PairingStatus.paired);
      await c.dispose();
    });

    test('deny → rejected, nothing stored, socket closed', () async {
      tv.prompt = MockPrompt.deny;
      final c = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      await c.connect();
      expect(await c.pair(), PairingStatus.rejected);
      expect(c.state.lastError, isA<AuthorizationFailure>());
      expect(store.keys, isEmpty);
      await eventually(() => tv.sessionCount == 0);
      await c.dispose();
    });

    test('no answer → timedOut and the socket is closed (withdraws the prompt); never retried', () async {
      tv.prompt = MockPrompt.silent;
      final c = manualConnection(
        buildAdapter(tv: tv, store: store, rec: rec, pairingTimeout: const Duration(milliseconds: 300)),
      );
      await c.connect();
      expect(await c.pair(), PairingStatus.timedOut);
      expect(c.state.lastError, isA<TimeoutFailure>());
      await eventually(() => tv.sessionCount == 0);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(tv.secureUpgrades, 1, reason: 'no automatic retry');
      expect(store.keys, isEmpty);
      await c.dispose();
    });

    test('ms.channel.timeOut → failed with ConnectionFailure (TV asleep), not timedOut', () async {
      tv.prompt = MockPrompt.channelTimeOut;
      final c = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      await c.connect();
      expect(await c.pair(), PairingStatus.failed);
      expect(c.state.lastError, isA<ConnectionFailure>());
      await c.dispose();
    });

    test('cancellation aborts pairing and closes the socket', () async {
      tv.prompt = MockPrompt.silent;
      final c = manualConnection(
        buildAdapter(tv: tv, store: store, rec: rec, pairingTimeout: const Duration(seconds: 10)),
      );
      await c.connect();
      final cancel = CancellationToken();
      final f = c.pair(cancel: cancel);
      await eventually(() => tv.sessionCount == 1);
      cancel.cancel();
      expect(await f.timeout(const Duration(seconds: 2)), PairingStatus.failed);
      expect(c.state.lastError, isA<CancelledFailure>());
      await eventually(() => tv.sessionCount == 0);
      await c.dispose();
    });

    test('concurrent pair() calls share one attempt', () async {
      final c = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      await c.connect();
      final r = await Future.wait([c.pair(), c.pair()]);
      expect(r, [PairingStatus.paired, PairingStatus.paired]);
      expect(tv.prompts, 1);
      await c.dispose();
    });
  });

  group('token persistence and reuse', () {
    test('a fresh connection reuses the stored token: no prompt', () async {
      final c1 = await paired();
      await c1.dispose();
      final c2 = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      await c2.connect();
      expect(c2.state.pairing, PairingStatus.paired);
      expect(c2.state.connection, ConnectionStatus.connected);
      expect(tv.prompts, 1);
      expect(tv.upgradeQueries.last['token'], tv.issuedToken);
      await c2.dispose();
    });

    test('a token rotated by the TV replaces the stored one', () async {
      final c1 = await paired();
      await c1.dispose();
      tv.rotateTokenTo = '99887766';
      final a = buildAdapter(tv: tv, store: store, rec: rec);
      final c2 = manualConnection(a);
      await c2.connect();
      expect((await a.credentials.load(duidA))!.token, '99887766');
      await c2.dispose();
    });

    test('stored token rejected by the TV → AuthorizationFailure, record deleted, unpaired', () async {
      final c1 = await paired();
      await c1.dispose();
      tv
        ..validTokens.clear()
        ..prompt = MockPrompt.deny;
      final a = buildAdapter(tv: tv, store: store, rec: rec);
      final c2 = manualConnection(a);
      await c2.connect();
      expect(c2.state.connection, ConnectionStatus.failed);
      expect(c2.state.lastError, isA<AuthorizationFailure>());
      expect(c2.state.pairing, PairingStatus.unpaired);
      expect(await a.credentials.load(duidA), isNull);
      await c2.dispose();
    });

    test('stored token but the TV is asking again → connect gives up quickly, keeps the record', () async {
      final c1 = await paired();
      await c1.dispose();
      tv
        ..validTokens.clear()
        ..prompt = MockPrompt.silent;
      final a = buildAdapter(tv: tv, store: store, rec: rec);
      final c2 = manualConnection(a);
      await c2.connect();
      expect(c2.state.connection, ConnectionStatus.failed);
      expect(c2.state.lastError, isA<AuthorizationFailure>());
      expect(await a.credentials.load(duidA), isNotNull);
      await eventually(() => tv.sessionCount == 0);
      await c2.dispose();
    });

    test('forgetPairing removes the record and the host alias', () async {
      final c = await paired();
      await c.forgetPairing();
      expect(store.keys, isEmpty);
      expect(c.state.pairing, PairingStatus.unpaired);
      expect(c.capabilities[DeviceCapability.volumeStep].status, SupportStatus.unknown);
      await c.dispose();
    });
  });

  group('TLS trust (TOFU pin), identity binding and downgrade', () {
    test('certificate change → TrustFailure; the token never reaches the server', () async {
      final c1 = await paired();
      await c1.dispose();
      await tv.swapSecureCert(certs.b);
      final upgradesBefore = tv.upgradeQueries.length;
      final c2 = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      await c2.connect();
      expect(c2.state.connection, ConnectionStatus.failed);
      expect(c2.state.lastError, isA<TrustFailure>());
      expect(c2.state.lastError!.message, isNot(contains(tv.issuedToken)));
      expect(tv.upgradeQueries.length, upgradesBefore, reason: 'no HTTP upgrade after a TLS failure');
      expect(store.keys, contains('omnivo.samsung-tizen.$duidA'), reason: 'never silently re-paired');
      await c2.dispose();
    });

    test('a device spoofing TV A\'s duid with another certificate never sees A\'s token', () async {
      final c1 = await paired();
      await c1.dispose();
      final spoof = await MockSamsungTv.start(certs.b); // same duid as A by default
      addTearDown(spoof.close);
      final c2 = manualConnection(buildAdapter(tv: spoof, store: store));
      await c2.connect();
      expect(c2.state.lastError, isA<TrustFailure>());
      expect(spoof.upgradeQueries, isEmpty);
      await c2.dispose();
    });

    test('TV paired over TLS now claiming no token support → no plaintext downgrade', () async {
      final c1 = await paired();
      await c1.dispose();
      tv.tokenAuth = false;
      final c2 = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      await c2.connect();
      expect(c2.state.lastError, isA<TrustFailure>());
      expect(tv.plainUpgrades, 0);
      expect(rec.socketUris.where((u) => u.scheme == 'ws'), isEmpty);
      await c2.dispose();
    });

    test('a different TV answering for a discovered descriptor → TrustFailure', () async {
      final a = buildAdapter(tv: tv, store: store, rec: rec);
      final c = a.createConnection(
        DeviceDescriptor(
          id: DeviceId('samsung-tizen', duidB),
          adapterId: 'samsung-tizen',
          type: DeviceType.tv,
          name: 'TV B',
          transport: ConnectionTransport(kind: TransportKind.lan, host: '127.0.0.1', port: tv.securePort),
        ),
      );
      await c.connect();
      expect(c.state.lastError, isA<TrustFailure>());
      expect(rec.socketUris, isEmpty);
      await c.dispose();
    });

    test('refused upgrade: the token appears in no error, event or log entry', () async {
      final c1 = await paired();
      await c1.dispose();
      tv.refuseUpgrade = true;
      final log = DiagnosticLog();
      final c2 = manualConnection(buildAdapter(tv: tv, store: store, rec: rec, log: log));
      final events = <String>[];
      c2.events.listen(
        (e) => events.add(switch (e) {
          ConnectionChanged(:final error) => '$error',
          PairingChanged(:final error) => '$error',
          _ => '',
        }),
      );
      await c2.connect();
      expect(c2.state.lastError, isA<ConnectionFailure>());
      final token = tv.issuedToken;
      expect(c2.state.lastError.toString(), isNot(contains(token)));
      expect(events.join(), isNot(contains(token)));
      expect(log.entries.map((e) => e.message).join(), isNot(contains(token)));
      expect(rec.socketUris.last.queryParameters['token'], token, reason: 'sanity: it was attempted with the token');
      await c2.dispose();
    });
  });

  group('2016–2017 plain ws generation', () {
    setUp(() {
      tv
        ..tokenAuth = false
        ..modelName = 'UN55KU6290'
        ..modelCode = '16_JAZZL_UHD_BASIC'
        ..powerState = null;
    });

    test('pairs over ws without a token; reconnect without prompt', () async {
      final a = buildAdapter(tv: tv, store: store, rec: rec);
      final c1 = await paired(adapter: a);
      expect(tv.plainUpgrades, 1);
      expect(tv.secureUpgrades, 0);
      expect(tv.upgradeQueries.single.containsKey('token'), isFalse);
      final r = (await a.credentials.load(duidA))!;
      expect(r.secure, isFalse);
      expect(r.token, isNull);
      expect(c1.state.power, isNull, reason: 'no PowerState reported → unknown, never a default');
      await c1.dispose();
      final c2 = manualConnection(a);
      await c2.connect();
      expect(c2.state.pairing, PairingStatus.paired);
      expect(tv.prompts, 1);
      await c2.dispose();
    });

    test('H/J (2014–2015) TV → typed ProtocolFailure, nothing opened', () async {
      tv.modelName = 'UE48JU6400';
      final c = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      await c.connect();
      expect(c.state.lastError, isA<ProtocolFailure>());
      expect(c.state.lastError!.message, contains('not support'));
      expect(rec.socketUris, isEmpty);
      await c.dispose();
    });
  });

  group('commands', () {
    test('every supported command serializes to the sourced key and reports DeliveryLevel.sent', () async {
      final c = await paired();
      final cases = <(DeviceCommand, String)>[
        (const VolumeStep(StepDirection.up), 'KEY_VOLUP'),
        (const VolumeStep(StepDirection.down), 'KEY_VOLDOWN'),
        (const ChannelStep(StepDirection.up), 'KEY_CHUP'),
        (const ChannelStep(StepDirection.down), 'KEY_CHDOWN'),
        (const ToggleMute(), 'KEY_MUTE'),
        (const Navigate(NavigationKey.up), 'KEY_UP'),
        (const Navigate(NavigationKey.down), 'KEY_DOWN'),
        (const Navigate(NavigationKey.left), 'KEY_LEFT'),
        (const Navigate(NavigationKey.right), 'KEY_RIGHT'),
        (const Navigate(NavigationKey.ok), 'KEY_ENTER'),
        (const Navigate(NavigationKey.back), 'KEY_RETURN'),
        (const Navigate(NavigationKey.home), 'KEY_HOME'),
        (const Navigate(NavigationKey.menu), 'KEY_MENU'),
        (const MediaControl(MediaAction.play), 'KEY_PLAY'),
        (const MediaControl(MediaAction.pause), 'KEY_PAUSE'),
        (const MediaControl(MediaAction.stop), 'KEY_STOP'),
        (const MediaControl(MediaAction.rewind), 'KEY_REWIND'),
        (const MediaControl(MediaAction.fastForward), 'KEY_FF'),
        (const SwitchInput('HDMI'), 'KEY_HDMI'),
        (const SwitchInput('TV'), 'KEY_TV'),
        (const TogglePower(), 'KEY_POWER'),
      ];
      for (final (cmd, key) in cases) {
        final r = await c.execute(cmd);
        expect(r, isA<CommandSucceeded>(), reason: cmd.name);
        expect((r as CommandSucceeded).delivery, DeliveryLevel.sent, reason: cmd.name);
        await eventually(() => tv.keys.isNotEmpty && tv.keys.last == key);
        final params = tv.remoteParams.last;
        expect(params, {'Cmd': 'Click', 'DataOfCmd': key, 'Option': 'false', 'TypeOfRemote': 'SendRemoteKey'});
      }
      expect(tv.keys, cases.map((e) => e.$2).toList());
      await c.dispose();
    });

    test('app launch always uses DEEP_LINK; invalid ids are never sent', () async {
      final c = await paired();
      Map<String, Object?> lastLaunch() => (tv.emits.last['data'] as Map).cast();
      expect(((await c.execute(const LaunchApp('111299001912'))) as CommandSucceeded).delivery, DeliveryLevel.sent);
      await eventually(() => tv.emits.any((e) => e['event'] == 'ed.apps.launch'));
      expect(lastLaunch(), {'action_type': 'DEEP_LINK', 'appId': '111299001912', 'metaTag': ''});
      await c.execute(const LaunchApp('org.tizen.browser'));
      await eventually(() => lastLaunch()['appId'] == 'org.tizen.browser');
      expect(lastLaunch()['action_type'], 'DEEP_LINK');
      final before = tv.received.length;
      expect(await c.execute(const LaunchApp('evil"}')), isA<CommandFailed>());
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(tv.received.length, before);
      await c.dispose();
    });

    test('unsupported / unsourced commands are never sent', () async {
      final c = await paired();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final before = tv.received.length;
      for (final cmd in <DeviceCommand>[
        const PowerOff(),
        SetVolume(20),
        const SetMute(true),
        const SetMute(false),
        DeleteText(2),
        const PointerMove(1, 1),
        const PointerClick(),
        const PointerScroll(0, 1),
      ]) {
        expect(await c.execute(cmd), isA<CommandUnsupported>(), reason: cmd.name);
      }
      expect(await c.execute(const MediaControl(MediaAction.playPause)), isA<CommandFailed>());
      expect(await c.execute(const SwitchInput('HDMI_2')), isA<CommandFailed>());
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(tv.received.length, before);
      await c.dispose();
    });

    test('text input only while the TV keyboard is open (ms.remote.imeStart/imeEnd)', () async {
      final c = await paired();
      expect(await c.execute(const SendText('hi')), isA<CommandUnsupported>());
      expect(tv.remoteParams.where((p) => p['TypeOfRemote'] == 'SendInputString'), isEmpty);
      tv.sendEvent('ms.remote.imeStart');
      await eventually(() => c.capabilities[DeviceCapability.textInput].isUsable);
      expect(c.capabilities[DeviceCapability.textInput].evidence, CapabilityEvidence.observedResponse);
      final r = await c.execute(const SendText('héllo'));
      expect((r as CommandSucceeded).delivery, DeliveryLevel.sent);
      await eventually(() => tv.remoteParams.any((p) => p['TypeOfRemote'] == 'SendInputString'));
      final p = tv.remoteParams.firstWhere((p) => p['TypeOfRemote'] == 'SendInputString');
      expect(utf8.decode(base64.decode(p['Cmd'] as String)), 'héllo');
      expect(await c.execute(SendText('x' * 257)), isA<CommandFailed>());
      expect(await c.execute(const SendEnter()), isA<CommandSucceeded>());
      await eventually(() => tv.remoteParams.any((p) => p['TypeOfRemote'] == 'SendInputEnd'));
      tv.sendEvent('ms.remote.imeEnd');
      await eventually(() => !c.capabilities[DeviceCapability.textInput].isUsable);
      expect(await c.execute(const SendText('later')), isA<CommandUnsupported>());
      await c.dispose();
    });

    test('RefreshState re-reads REST power state and the app list', () async {
      final c = await paired();
      tv
        ..powerState = 'standby'
        ..apps = [
          {'appId': '3201606009684', 'app_type': 2, 'name': 'Spotify'},
        ];
      final r = await c.execute(const RefreshState());
      expect(r, isA<CommandSucceeded>());
      expect(c.state.power, PowerState.standby);
      expect(c.state.apps!.single.label, 'Spotify');
      await c.dispose();
    });

    test('commands before pairing are gated; after dispose they fail', () async {
      final c = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      expect(await c.execute(const VolumeStep(StepDirection.up)), isA<CommandFailed>());
      await c.connect();
      expect(await c.execute(const VolumeStep(StepDirection.up)), isA<CommandUnsupported>());
      await c.dispose();
      expect(await c.execute(const VolumeStep(StepDirection.up)), isA<CommandFailed>());
    });
  });

  group('power-on (Wake-on-LAN, injected sender)', () {
    test('offline power-on uses the stored MAC and confirms via REST of the same TV', () async {
      final c1 = await paired();
      await c1.dispose();
      final c2 = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      final r = await c2.execute(const PowerOn());
      expect(r, isA<CommandSucceeded>());
      expect((r as CommandSucceeded).delivery, DeliveryLevel.confirmed);
      expect(rec.wakes.single, ('aa:bb:cc:dd:ee:01', '127.0.0.1'));
      await c2.dispose();
    });

    test('TV still reporting standby → only "sent"', () async {
      final c1 = await paired();
      await c1.dispose();
      tv.powerState = 'standby';
      final c2 = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      final r = await c2.execute(const PowerOn());
      expect((r as CommandSucceeded).delivery, DeliveryLevel.sent);
      await c2.dispose();
    });

    test('TV answers but reports no PowerState → only "acknowledged", power stays unknown', () async {
      final c1 = await paired();
      await c1.dispose();
      tv.powerState = null;
      final c2 = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      final r = await c2.execute(const PowerOn());
      expect((r as CommandSucceeded).delivery, DeliveryLevel.acknowledged);
      expect(c2.state.power, isNull);
      await c2.dispose();
    });

    test('no valid MAC → power-on not usable, nothing sent', () async {
      tv.wifiMac = 'aa:ee:tt:hh:ee:rr';
      final c = await paired();
      expect(c.capabilities[DeviceCapability.powerOn].isUsable, isFalse);
      expect(await c.execute(const PowerOn()), isA<CommandUnsupported>());
      expect(rec.wakes, isEmpty);
      await c.dispose();
    });
  });

  test('TV revoking authorization mid-session ends the session and requires pairing again', () async {
    final c = await paired();
    expect(c.state.pairing, PairingStatus.paired);
    final keysBefore = store.keys.toSet();
    expect(keysBefore, isNotEmpty, reason: 'pairing record stored');
    tv.sendEvent('ms.channel.unauthorized');
    await eventually(() => c.state.pairing == PairingStatus.unpaired);
    expect(c.state.connection, ConnectionStatus.failed);
    expect(c.state.lastError, isA<AuthorizationFailure>());
    expect(store.keys, isEmpty, reason: 'token record and host alias removed');
    expect(c.capabilities[DeviceCapability.volumeStep].isUsable, isFalse);
    expect(await c.execute(const VolumeStep(StepDirection.up)), isA<CommandFailed>());
    await c.dispose();
  });

  group('robustness', () {
    test('malformed frames beyond the limit close the session (ProtocolFailure)', () async {
      final c = await paired(
        adapter: buildAdapter(tv: tv, store: store, rec: rec, maxMalformedFrames: 3),
      );
      tv
        ..sendRaw('{not json')
        ..sendRaw('[1]')
        ..sendRaw('{"noevent":1}');
      await eventually(() => c.state.connection == ConnectionStatus.disconnected);
      expect(c.state.lastError, isA<ProtocolFailure>());
      expect(c.capabilities[DeviceCapability.volumeStep].status, SupportStatus.temporarilyUnavailable);
      await c.dispose();
    });

    test('oversized frames are dropped (counted as malformed), the session survives below the limit', () async {
      final log = DiagnosticLog();
      final c = await paired(
        adapter: buildAdapter(tv: tv, store: store, rec: rec, log: log, maxFrameLength: 1024),
      );
      tv.sendRaw(jsonEncode({'event': 'ed.edenTV.update', 'data': 'x' * 4096}));
      await eventually(() => log.entries.any((e) => e.message.contains('too large')));
      expect(c.state.connection, ConnectionStatus.connected);
      await c.dispose();
    });

    test('frame flood closes the session', () async {
      final c = await paired(
        adapter: buildAdapter(tv: tv, store: store, rec: rec, floodMaxFrames: 5, floodWindow: const Duration(hours: 1)),
      );
      for (var i = 0; i < 10; i++) {
        tv.sendEvent('ms.remote.touchEnable');
      }
      await eventually(() => c.state.connection == ConnectionStatus.disconnected);
      expect(c.state.lastError, isA<ProtocolFailure>());
      await c.dispose();
    });

    test('connection loss → disconnected, no automatic reconnect; manual connect() reuses the token', () async {
      final c = await paired();
      final upgrades = tv.secureUpgrades;
      await tv.dropSessions();
      await eventually(() => c.state.connection == ConnectionStatus.disconnected);
      expect(c.capabilities[DeviceCapability.navigation].status, SupportStatus.temporarilyUnavailable);
      expect(c.state.power, isNull, reason: 'live values dropped');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(tv.secureUpgrades, upgrades, reason: 'no reconnect loop');
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
      expect(c.state.pairing, PairingStatus.paired);
      expect(tv.prompts, 1);
      expect(c.capabilities[DeviceCapability.navigation].isUsable, isTrue);
      await c.dispose();
    });

    test('dispose while connecting does not leak sessions or throw', () async {
      final c1 = await paired();
      await c1.dispose();
      final c2 = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
      final f = c2.connect();
      await c2.dispose();
      await f;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await eventually(() => tv.sessionCount == 0);
    });
  });

  group('credential isolation between two TVs', () {
    test('each TV only ever receives its own token', () async {
      final tvB = await MockSamsungTv.start(certs.b);
      addTearDown(tvB.close);
      tvB
        ..duid = 'uuid:$duidB'
        ..issuedToken = '55667788'
        ..wifiMac = 'aa:bb:cc:dd:ee:02';
      final a = buildAdapter(tv: tv, store: store);
      final b = buildAdapter(tv: tvB, store: store);
      final ca = await paired(adapter: a);
      final cb = await paired(adapter: b);
      await ca.dispose();
      await cb.dispose();
      expect(store.keys, containsAll(['omnivo.samsung-tizen.$duidA', 'omnivo.samsung-tizen.$duidB']));
      expect((await a.credentials.load(duidA))!.token, '11223344');
      expect((await b.credentials.load(duidB))!.token, '55667788');

      final ra = manualConnection(a);
      final rb = manualConnection(b);
      await ra.connect();
      await rb.connect();
      expect(ra.state.pairing, PairingStatus.paired);
      expect(rb.state.pairing, PairingStatus.paired);
      expect(tv.upgradeQueries.map((q) => q['token']), isNot(contains('55667788')));
      expect(tvB.upgradeQueries.map((q) => q['token']), isNot(contains('11223344')));
      expect(tv.upgradeQueries.last['token'], '11223344');
      expect(tvB.upgradeQueries.last['token'], '55667788');
      await ra.dispose();
      await rb.dispose();
    });
  });
}
