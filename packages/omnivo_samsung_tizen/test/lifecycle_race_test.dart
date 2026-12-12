/// Lifecycle races (mirrors the LG adapter's lifecycle_race_test scenarios
/// that apply to Samsung) and injected-socket failure paths.
library;

import 'dart:async';
import 'dart:convert';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_samsung_tizen/omnivo_samsung_tizen.dart';
import 'package:test/test.dart';

import 'support/harness.dart';
import 'support/mock_samsung_tv.dart';
import 'support/test_certs.dart';

/// Scripted socket: emits the given frames, optionally throws on send.
final class FakeSocket implements SamsungSocket {
  FakeSocket({this.throwOnSend = false});
  final bool throwOnSend;
  final ctrl = StreamController<Object?>();
  final sent = <String>[];
  bool closed = false;

  @override
  Stream<Object?> get frames => ctrl.stream;

  @override
  void send(String text) {
    if (throwOnSend) throw const SamsungDeviceException(NotConnectedFailure());
    sent.add(text);
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!ctrl.isClosed) await ctrl.close();
  }
}

void main() {
  late TestCerts certs;
  late MockSamsungTv tv;
  late InMemoryCredentialStore store;
  setUpAll(() async => certs = await TestCerts.generate());
  tearDownAll(() async => certs.dispose());
  setUp(() async {
    tv = await MockSamsungTv.start(certs.a);
    store = InMemoryCredentialStore();
  });
  tearDown(() async => tv.close());

  Future<void> pairOnce() async {
    final c = manualConnection(buildAdapter(tv: tv, store: store));
    await c.connect();
    expect(await c.pair(), PairingStatus.paired);
    await c.dispose();
  }

  for (final how in ['disconnect', 'dispose']) {
    test('$how() during a pending Allow prompt ends pairing promptly and closes the socket', () async {
      tv.prompt = MockPrompt.silent;
      final c = manualConnection(buildAdapter(tv: tv, store: store, pairingTimeout: const Duration(seconds: 20)));
      await c.connect();
      final f = c.pair();
      await eventually(() => c.state.pairing == PairingStatus.awaitingUserApproval && tv.sessionCount == 1);
      how == 'disconnect' ? await c.disconnect() : await c.dispose();
      expect(await f.timeout(const Duration(seconds: 2)), PairingStatus.failed);
      expect(c.state.pairing, isNot(PairingStatus.awaitingUserApproval));
      await eventually(() => tv.sessionCount == 0);
      if (how == 'disconnect') {
        tv.prompt = MockPrompt.approve;
        await c.connect();
        expect(await c.pair(), PairingStatus.paired, reason: 'a later pair() opens a new socket');
        expect(tv.secureUpgrades, 2);
        await c.dispose();
      }
    });
  }

  test('disconnect() during socket open → ends disconnected, new socket closed', () async {
    await pairOnce();
    final c = manualConnection(buildAdapter(tv: tv, store: store));
    final f = c.connect();
    await eventually(() => tv.secureUpgrades == 2 || c.state.connection != ConnectionStatus.connecting);
    await c.disconnect();
    await f;
    expect(c.state.connection, ConnectionStatus.disconnected);
    await eventually(() => tv.sessionCount == 0);
    await c.dispose();
  });

  test('a connection can be re-established after an overtaken connect', () async {
    await pairOnce();
    final c = manualConnection(buildAdapter(tv: tv, store: store));
    final f = c.connect();
    await c.disconnect();
    await f;
    await c.connect();
    expect(c.state.connection, ConnectionStatus.connected);
    expect(c.state.pairing, PairingStatus.paired);
    await c.dispose();
  });

  test('forgetPairing on a fresh manual-host object removes the stored record before any connect', () async {
    await pairOnce();
    expect(store.keys, isNotEmpty);
    final c = manualConnection(buildAdapter(tv: tv, store: store));
    await c.forgetPairing();
    expect(store.keys, isEmpty);
    await c.dispose();
  });

  test('a corrupt host alias is ignored, not trusted', () async {
    await store.write(SamsungCredentialRepository.hostAliasKey('127.0.0.1'), '../../etc');
    final rec = Recorder();
    final c = manualConnection(buildAdapter(tv: tv, store: store, rec: rec));
    expect(await c.execute(const PowerOn()), isA<CommandUnsupported>());
    expect(rec.wakes, isEmpty);
    await c.dispose();
  });

  test('send failing right after the handshake leaves no unhandled async error', () async {
    tv.tokenAuth = false; // plain ws path: fake socket needs no TLS trust
    final fake = FakeSocket(throwOnSend: true);
    final a = buildAdapter(tv: tv, store: store, socketFactory: (uri, trust, timeout) async => fake);
    final c = manualConnection(a);
    await c.connect();
    final f = c.pair();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    fake.ctrl.add(jsonEncode({'event': 'ms.channel.connect', 'data': <String, Object?>{}}));
    expect(await f, PairingStatus.paired);
    // RefreshState also requests the app list through the throwing socket.
    expect(await c.execute(const RefreshState()), isA<CommandSucceeded>());
    expect(await c.execute(const VolumeStep(StepDirection.up)), isA<CommandFailed>());
    await Future<void>.delayed(const Duration(milliseconds: 1200)); // > requestTimeout
    await c.dispose();
    expect(fake.closed, isTrue);
  });

  test('the TV closing the socket mid-pairing → failed, never retried', () async {
    tv.prompt = MockPrompt.silent;
    final c = manualConnection(buildAdapter(tv: tv, store: store));
    await c.connect();
    final f = c.pair();
    await eventually(() => tv.sessionCount == 1);
    await tv.dropSessions();
    expect(await f, PairingStatus.failed);
    expect(tv.secureUpgrades, 1);
    await c.dispose();
  });
}
