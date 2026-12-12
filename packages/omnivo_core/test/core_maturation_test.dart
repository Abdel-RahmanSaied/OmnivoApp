import 'package:omnivo_core/omnivo_core.dart';
import 'package:test/test.dart';

/// Adapter stub for registry tests: recognises exactly [knownHost].
final class _ProbeAdapter implements DeviceAdapter {
  _ProbeAdapter(this.adapterId, this.knownHost, {this.fails = false, this.delay = Duration.zero});
  @override
  final String adapterId;
  final String knownHost;
  final bool fails;
  final Duration delay;
  int probes = 0;
  CancellationToken? lastToken;

  @override
  String get displayName => adapterId;
  @override
  List<DeviceDiscoveryProvider> get discoveryProviders => const [];
  @override
  DeviceDescriptor? descriptorForManualHost(String host) => null;
  @override
  DeviceConnection createConnection(DeviceDescriptor device) => throw UnimplementedError();
  @override
  Future<DeviceDescriptor?> probeHost(String host, {Duration? timeout, CancellationToken? cancel}) async {
    probes++;
    lastToken = cancel;
    await Future<void>.delayed(delay);
    if (fails) throw StateError('boom');
    if (host != knownHost) return null;
    return DeviceDescriptor(
      id: DeviceId(adapterId, 'uuid-1'),
      adapterId: adapterId,
      type: DeviceType.tv,
      name: adapterId,
      transport: ConnectionTransport(kind: TransportKind.lan, host: host),
    );
  }
}

void main() {
  group('capability constraints', () {
    test('range accepts in-range values on the step grid', () {
      const r = RangeConstraint(0, 100, step: 5);
      expect(r.accepts(0), isTrue);
      expect(r.accepts(100), isTrue);
      expect(r.accepts(7), isFalse);
      expect(r.accepts(105), isFalse);
      expect(r.accepts(-5), isFalse);
    });

    test('constraints survive unavailable/restore and take part in equality', () {
      final caps = CapabilitySet({
        DeviceCapability.volumeSet: const CapabilityState(
          SupportStatus.supported,
          constraints: [RangeConstraint(0, 60)],
        ),
      });
      final off = caps.markUnavailable('x');
      expect(off[DeviceCapability.volumeSet].constraint<RangeConstraint>(), const RangeConstraint(0, 60));
      final back = off.restoreAvailable()[DeviceCapability.volumeSet];
      expect(back, caps[DeviceCapability.volumeSet]);
      expect(back == const CapabilityState(SupportStatus.supported), isFalse);
      expect(OptionsConstraint(['a', 'b']), OptionsConstraint(['b', 'a']));
    });
  });

  test('restoreAvailable only resurrects what markUnavailable suspended', () {
    final caps = CapabilitySet({
      DeviceCapability.volumeStep: const CapabilityState(SupportStatus.supported),
      // Adapter-controlled condition (e.g. TV keyboard not open).
      DeviceCapability.textInput: const CapabilityState(
        SupportStatus.temporarilyUnavailable,
        reason: 'keyboard closed',
      ),
    });
    final back = caps.markUnavailable('disconnected').restoreAvailable();
    expect(back[DeviceCapability.volumeStep].status, SupportStatus.supported);
    expect(back[DeviceCapability.textInput].status, SupportStatus.temporarilyUnavailable);
  });

  group('commands', () {
    test('toggles are non-idempotent; power toggle is disruptive', () {
      expect(const TogglePower().idempotent, isFalse);
      expect(const TogglePower().disruptive, isTrue);
      expect(const ToggleMute().idempotent, isFalse);
      expect(const MediaControl(MediaAction.playPause).idempotent, isFalse);
    });

    test('DeleteText validates its count', () {
      expect(() => DeleteText(0), throwsRangeError);
      expect(() => DeleteText(257), throwsRangeError);
      expect(DeleteText(3).count, 3);
    });
  });

  group('delivery levels', () {
    test('sent < acknowledged < confirmed', () {
      expect(const CommandSucceeded(delivery: DeliveryLevel.sent).acknowledged, isFalse);
      expect(const CommandSucceeded().acknowledged, isTrue);
      expect(const CommandSucceeded().stateConfirmed, isFalse);
      expect(const CommandSucceeded(delivery: DeliveryLevel.confirmed).stateConfirmed, isTrue);
    });
  });

  group('PIN pairing model', () {
    test('PinRequest normalizes decimal and hex codes', () {
      const dec = PinRequest(length: 4);
      expect(dec.normalize(' 1234 '), '1234');
      expect(dec.normalize('12a4'), isNull);
      expect(dec.normalize('123'), isNull);
      const hex = PinRequest(length: 6, hex: true);
      expect(hex.normalize('a1b2c3'), 'A1B2C3');
      expect(hex.normalize('a1b2cg'), isNull);
    });

    test('fake PIN device: wrong code re-prompts, right code pairs', () async {
      final c = FakeDeviceAdapter(pairingScript: FakePairingScript.pin).createConnection(FakeDeviceAdapter.simulatedTv);
      await c.connect();
      expect(c.methods, {PairingMethod.pin});
      final attempts = <int>[];
      final status = await c.pair(
        pin: (r) async {
          attempts.add(r.attempt);
          return r.attempt == 1 ? '0000' : '1234';
        },
      );
      expect(status, PairingStatus.paired);
      expect(attempts, [1, 2]);
    });

    test('fake PIN device: cancel or missing provider fails; 3 wrong codes rejects', () async {
      final a = FakeDeviceAdapter(pairingScript: FakePairingScript.pin);
      final c1 = a.createConnection(FakeDeviceAdapter.simulatedTv);
      await c1.connect();
      expect(await c1.pair(), PairingStatus.failed);
      final c2 = a.createConnection(FakeDeviceAdapter.simulatedTv);
      await c2.connect();
      expect(await c2.pair(pin: (_) async => null), PairingStatus.failed);
      final c3 = a.createConnection(FakeDeviceAdapter.simulatedTv);
      await c3.connect();
      expect(await c3.pair(pin: (_) async => '9999'), PairingStatus.rejected);
    });
  });

  group('AdapterRegistry', () {
    test('rejects duplicate adapter ids', () {
      expect(() => AdapterRegistry([_ProbeAdapter('a', 'h'), _ProbeAdapter('a', 'h')]), throwsArgumentError);
    });

    test('probeHost asks every adapter concurrently and keeps priority order', () async {
      final slow = _ProbeAdapter('slow', '10.0.0.5', delay: const Duration(milliseconds: 50));
      final fast = _ProbeAdapter('fast', '10.0.0.5');
      final other = _ProbeAdapter('other', '10.0.0.9');
      final r = AdapterRegistry([slow, fast, other]);
      final found = await r.probeHost('10.0.0.5');
      expect(found.map((d) => d.adapterId), ['slow', 'fast']);
      expect([slow.probes, fast.probes, other.probes], [1, 1, 1]);
      expect(r.byId('fast'), same(fast));
      expect(r.byId('nope'), isNull);
    });

    test('a throwing or hanging adapter never breaks the others', () async {
      final r = AdapterRegistry([
        _ProbeAdapter('bad', '10.0.0.5', fails: true),
        _ProbeAdapter('hang', '10.0.0.5', delay: const Duration(seconds: 5)),
        _ProbeAdapter('good', '10.0.0.5'),
      ]);
      final found = await r.probeHost('10.0.0.5', timeout: const Duration(milliseconds: 100));
      expect(found.map((d) => d.adapterId), ['good']);
    });

    test('a probe past its deadline is told to stop (child token cancelled)', () async {
      final hang = _ProbeAdapter('hang', '10.0.0.5', delay: const Duration(seconds: 5));
      final r = AdapterRegistry([hang, _ProbeAdapter('good', '10.0.0.5')]);
      final found = await r.probeHost('10.0.0.5', timeout: const Duration(milliseconds: 100));
      expect(found.map((d) => d.adapterId), ['good']);
      expect(hang.lastToken, isNotNull);
      expect(hang.lastToken!.isCancelled, isTrue, reason: 'abandoned probe must not keep running');
    });

    test('cancelling mid-flight returns at once and cancels every probe', () async {
      final a = _ProbeAdapter('a', '10.0.0.5', delay: const Duration(seconds: 5));
      final b = _ProbeAdapter('b', '10.0.0.5', delay: const Duration(seconds: 5));
      final r = AdapterRegistry([a, b]);
      final token = CancellationToken();
      final sw = Stopwatch()..start();
      final pending = r.probeHost('10.0.0.5', timeout: const Duration(seconds: 4), cancel: token);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();
      expect(await pending, isEmpty);
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
      expect([a.lastToken!.isCancelled, b.lastToken!.isCancelled], [isTrue, isTrue]);
      expect(identical(a.lastToken, token), isFalse, reason: 'each adapter gets its own child token');
    });

    test('cancelled probe returns nothing', () async {
      final token = CancellationToken()..cancel();
      final r = AdapterRegistry([_ProbeAdapter('a', '10.0.0.5')]);
      expect(await r.probeHost('10.0.0.5', cancel: token), isEmpty);
    });
  });
}
