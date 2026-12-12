// Regression tests for lifecycle races and identity bugs found by the
// independent QA review (H1, H2, M1, L1 and weak correlation coverage).
import 'dart:async';
import 'dart:convert';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_lg_webos/omnivo_lg_webos.dart';
import 'package:test/test.dart';

import 'support/mock_webos_server.dart';

/// Wraps a real socket and records whether it was closed.
final class _TrackedSocket implements SsapSocket {
  _TrackedSocket(this._inner);
  final SsapSocket _inner;
  bool closed = false;
  @override
  Stream<Object?> get frames => _inner.frames;
  @override
  void send(String text) => _inner.send(text);
  @override
  Future<void> close() {
    closed = true;
    return _inner.close();
  }
}

/// Fully scripted socket: the test decides what arrives and when.
final class _FakeSocket implements SsapSocket {
  final inbound = StreamController<Object?>();
  final sent = <Map<String, Object?>>[];
  @override
  Stream<Object?> get frames => inbound.stream;
  @override
  void send(String text) => sent.add(jsonDecode(text) as Map<String, Object?>);
  @override
  Future<void> close() async {
    if (!inbound.isClosed) await inbound.close();
  }
}

void main() {
  late MockWebOsServer tv;
  late InMemoryCredentialStore store;
  late List<String> wolSent;
  late List<_TrackedSocket> sockets;
  final connections = <LgWebOsConnection>[];

  /// [delayMain]/[delayPointer] postpone socket establishment so the test can
  /// race disconnect()/dispose() against it.
  LgWebOsAdapter adapter({Duration delayMain = Duration.zero, Duration delayPointer = Duration.zero}) => LgWebOsAdapter(
    credentials: store,
    port: tv.port,
    connectTimeout: const Duration(seconds: 2),
    requestTimeout: const Duration(seconds: 2),
    pairingTimeout: const Duration(seconds: 5),
    wakeOnLan: (mac, host) async => wolSent.add(mac),
    socketFactory: (uri, trust, timeout) async {
      await Future<void>.delayed(uri.path.length > 1 ? delayPointer : delayMain);
      final s = _TrackedSocket(await IoWebSocketSsapSocket.connect(uri, trust, timeout));
      sockets.add(s);
      return s;
    },
  );

  LgWebOsConnection open(LgWebOsAdapter a) {
    final c = a.createConnection(a.descriptorForManualHost('127.0.0.1')!);
    connections.add(c);
    return c;
  }

  setUp(() async {
    tv = await MockWebOsServer.start();
    store = InMemoryCredentialStore();
    wolSent = [];
    sockets = [];
  });

  tearDown(() async {
    for (final c in connections) {
      await c.dispose();
    }
    connections.clear();
    await tv.close();
  });

  group('H1: connect racing disconnect/dispose', () {
    test('disconnect() during socket open → ends disconnected, new socket closed', () async {
      final c = open(adapter(delayMain: const Duration(milliseconds: 200)));
      final connecting = c.connect();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await c.disconnect();
      await connecting;
      expect(c.state.connection, ConnectionStatus.disconnected);
      expect(sockets, hasLength(1));
      expect(sockets.single.closed, isTrue);
    });

    test('dispose() during socket open → no live socket left behind', () async {
      final c = open(adapter(delayMain: const Duration(milliseconds: 200)));
      final connecting = c.connect();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await c.dispose();
      await connecting;
      expect(c.state.connection, isNot(ConnectionStatus.connected));
      expect(sockets.single.closed, isTrue);
    });

    test('a connection can be re-established after an overtaken connect', () async {
      final c = open(adapter(delayMain: const Duration(milliseconds: 100)));
      final first = c.connect();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await c.disconnect();
      await first;
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
    });
  });

  group('H2: manual-host identity on a fresh connection object', () {
    test('forgetPairing removes the stored key before any connect', () async {
      final a = adapter();
      final first = open(a);
      await first.connect();
      expect(await first.pair(), PairingStatus.paired);
      await first.dispose();
      expect(store.keys.where((k) => k.contains('pairing')), hasLength(1));

      final fresh = open(a);
      await fresh.forgetPairing();
      expect(store.keys, isEmpty, reason: 'key and host alias must both be gone');

      await fresh.connect();
      expect(fresh.pairingStatus, PairingStatus.unpaired, reason: 'must require a new on-TV prompt');
    });

    test('offline PowerOn works on a fresh manual-host object (TV off)', () async {
      final a = adapter();
      final first = open(a);
      await first.connect();
      await first.pair();
      await first.dispose();
      final fresh = open(a);
      expect(await fresh.execute(const PowerOn()), isA<CommandSucceeded>());
      expect(wolSent, isNotEmpty);
    });

    test('a corrupt host alias is ignored, not trusted', () async {
      await store.write(LgCredentialRepository.hostAliasKey('127.0.0.1'), '../../evil key');
      final fresh = open(adapter());
      expect(await fresh.execute(const PowerOn()), isA<CommandUnsupported>());
    });
  });

  test('M1: disconnect during pointer-socket open → no stale pointer socket reused', () async {
    final a = adapter(delayPointer: const Duration(milliseconds: 200));
    final c = open(a);
    await c.connect();
    await c.pair();
    final nav = c.execute(const Navigate(NavigationKey.up));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await c.disconnect();
    expect(await nav, isA<CommandFailed>());
    final pointerSockets = sockets.skip(1).toList();
    expect(pointerSockets, isNotEmpty);
    expect(pointerSockets.every((s) => s.closed), isTrue);

    await c.connect();
    expect(await c.execute(const Navigate(NavigationKey.down)), isA<CommandSucceeded>());
    expect(tv.countUri('com.webos.service.networkinput/getPointerInputSocket'), 2, reason: 'fresh socket per session');
  });

  test('L1: concurrent pair() calls share one attempt and one result', () async {
    final c = open(adapter());
    await c.connect();
    final results = await Future.wait([c.pair(), c.pair()]);
    expect(results, [PairingStatus.paired, PairingStatus.paired]);
    expect(tv.ofType('register'), hasLength(1));
  });

  test('correlation: out-of-order replies reach their own requests', () async {
    final socket = _FakeSocket();
    final client = SsapClient(socket);
    final a = client.request('audio/getVolume');
    final b = client.request('system/getSystemInfo');
    expect(socket.sent, hasLength(2));
    final [idA, idB] = [for (final m in socket.sent) m['id']];
    expect(idA, isNot(idB));
    // Reply to the SECOND request first.
    socket.inbound.add(
      jsonEncode({
        'type': 'response',
        'id': idB,
        'payload': {'which': 'B'},
      }),
    );
    socket.inbound.add(
      jsonEncode({
        'type': 'response',
        'id': idA,
        'payload': {'which': 'A'},
      }),
    );
    expect((await a).payload['which'], 'A');
    expect((await b).payload['which'], 'B');
    await client.close();
  });
}
