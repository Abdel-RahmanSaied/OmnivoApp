import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnivo_app/src/diagnostics_controller.dart';
import 'package:omnivo_app/src/services/platform_services.dart';
import 'package:omnivo_core/omnivo_core.dart';

DeviceDescriptor _tv(String localId) => DeviceDescriptor(
  id: DeviceId(FakeDeviceAdapter.id, localId),
  adapterId: FakeDeviceAdapter.id,
  type: DeviceType.tv,
  name: localId,
  transport: const ConnectionTransport.simulated(),
  isSimulated: true,
);

/// A LAN (non-simulated) descriptor served by the fake adapter, so select()
/// takes the "remember last host" path and awaits the preferences write.
DeviceDescriptor _lanTv(String localId, String host) => DeviceDescriptor(
  id: DeviceId(FakeDeviceAdapter.id, localId),
  adapterId: FakeDeviceAdapter.id,
  type: DeviceType.tv,
  name: localId,
  transport: ConnectionTransport(kind: TransportKind.lan, host: host),
);

/// Preferences store whose writes take a while (secure storage is async).
final class _SlowPrefs implements CredentialStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Adapter whose probe and discovery hang until cancelled (records tokens).
final class _SlowAdapter implements DeviceAdapter {
  final tokens = <CancellationToken?>[];
  @override
  String get adapterId => 'slow';
  @override
  String get displayName => 'Slow';
  @override
  List<DeviceDiscoveryProvider> get discoveryProviders => [_SlowProvider()];
  @override
  DeviceDescriptor? descriptorForManualHost(String host) => null;
  @override
  DeviceConnection createConnection(DeviceDescriptor device) => throw UnimplementedError();
  @override
  Future<DeviceDescriptor?> probeHost(String host, {Duration? timeout, CancellationToken? cancel}) async {
    tokens.add(cancel);
    await Future.any([Future<void>.delayed(const Duration(seconds: 3)), ?cancel?.whenCancelled]);
    if (cancel?.isCancelled ?? false) return null;
    return _tv('found-$host');
  }
}

final class _SlowProvider implements DeviceDiscoveryProvider {
  @override
  String get id => 'slow';
  @override
  Stream<DiscoveredDevice> discover({
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError)? onError,
  }) => StreamController<DiscoveredDevice>().stream; // never emits, never closes
}

void main() {
  group('simultaneous device selection (OPEN-ISSUES C-23)', () {
    late FakeDeviceAdapter fake;
    late DiagnosticsController c;

    setUp(() {
      fake = FakeDeviceAdapter(trackConnections: true);
      c = DiagnosticsController(
        adapters: const [],
        manualAdapterId: FakeDeviceAdapter.id,
        simulated: fake,
        log: DiagnosticLog(),
      );
    });
    tearDown(() => c.dispose());

    List<FakeDeviceConnection> live() => [
      for (final x in fake.connections)
        if (!x.isDisposed) x,
    ];

    test('back-to-back selects: the last one wins and nothing is orphaned', () async {
      final first = c.select(_tv('tv-1'));
      final second = c.select(_tv('tv-2'));
      final third = c.select(_tv('tv-3'));
      await Future.wait([first, second, third]);
      expect(c.connection!.device.id.localId, 'tv-3');
      expect(live(), hasLength(1), reason: 'exactly one live connection');
      expect(identical(live().single, c.connection), isTrue);
    });

    test('a select while the previous one is connected disposes the previous', () async {
      await c.select(_tv('tv-1'));
      final firstConn = c.connection;
      await c.select(_tv('tv-2'));
      expect((firstConn! as FakeDeviceConnection).isDisposed, isTrue);
      expect(live(), hasLength(1));
      expect(c.connection!.device.id.localId, 'tv-2');
    });

    test('interleaved with an in-flight connect: still a single live connection', () async {
      final first = c.select(_tv('tv-1'));
      await Future<void>.delayed(Duration.zero); // let the first start connecting
      final second = c.select(_tv('tv-2'));
      await Future.wait([first, second]);
      expect(c.connection!.device.id.localId, 'tv-2');
      expect(live(), hasLength(1));
    });
  });

  test('select racing a slow preferences write: no orphaned connection (A1)', () async {
    final fake = FakeDeviceAdapter(trackConnections: true, requiresPairing: false);
    final c = DiagnosticsController(
      adapters: [fake],
      manualAdapterId: FakeDeviceAdapter.id,
      log: DiagnosticLog(),
      preferences: _SlowPrefs(),
    );
    final first = c.select(_lanTv('tv-1', '192.168.1.21'));
    await Future<void>.delayed(const Duration(milliseconds: 10)); // first is inside the write
    final second = c.select(_lanTv('tv-2', '192.168.1.22'));
    await Future.wait([first, second]);
    final live = [
      for (final x in fake.connections)
        if (!x.isDisposed) x,
    ];
    expect(c.connection!.device.id.localId, 'tv-2');
    expect(live, hasLength(1), reason: 'the first connection was disposed and never connected afterwards');
    expect(fake.connections.first.isDisposed, isTrue);
    c.dispose();
  });

  group('manual connect and scan lifecycle (OPEN-ISSUES C-23)', () {
    test('a newer manual connect cancels the earlier probe; the earlier one is superseded', () async {
      final slow = _SlowAdapter();
      final c = DiagnosticsController(
        adapters: [slow],
        manualAdapterId: 'slow',
        simulated: FakeDeviceAdapter(),
        log: DiagnosticLog(),
      );
      final first = c.connectManual('192.168.1.10');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final second = c.connectManual('192.168.1.11');
      expect(await first, ManualConnectResult.superseded);
      expect(slow.tokens.first!.isCancelled, isTrue, reason: 'the abandoned probe was told to stop');
      c.dispose();
      await second;
    });

    test('a device picked while a manual probe runs wins; the probe result is discarded', () async {
      final slow = _SlowAdapter();
      final c = DiagnosticsController(
        adapters: [slow],
        manualAdapterId: 'slow',
        simulated: FakeDeviceAdapter(),
        log: DiagnosticLog(),
      );
      final manual = c.connectManual('192.168.1.10');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await c.select(FakeDeviceAdapter.simulatedTv);
      // Let the slow probe finish on its own (3 s).
      expect(await manual, ManualConnectResult.superseded);
      expect(c.connection!.device.id, FakeDeviceAdapter.simulatedTv.id);
      c.dispose();
    });

    test('overlapping startScan calls leave exactly one scan running (A2)', () async {
      final lock = _CountingLock();
      final c = DiagnosticsController(
        adapters: [_SlowAdapter()],
        manualAdapterId: 'slow',
        simulated: FakeDeviceAdapter(),
        log: DiagnosticLog(),
        multicastLock: lock,
      );
      final a = c.startScan(timeout: const Duration(seconds: 30));
      final b = c.startScan(timeout: const Duration(seconds: 30));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(lock.held, 1, reason: 'only the newest scan holds the multicast lock');
      await c.cancelScan();
      await Future.wait([a, b]).timeout(const Duration(seconds: 2));
      expect(lock.held, 0, reason: 'lock released exactly once per acquire');
      c.dispose();
    });

    test('cancelScan releases a caller awaiting startScan', () async {
      final c = DiagnosticsController(
        adapters: [_SlowAdapter()],
        manualAdapterId: 'slow',
        simulated: FakeDeviceAdapter(),
        log: DiagnosticLog(),
      );
      var finished = false;
      final scan = c.startScan(timeout: const Duration(seconds: 30)).then((_) => finished = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await c.cancelScan();
      await scan.timeout(const Duration(seconds: 2));
      expect(finished, isTrue);
      c.dispose();
    });
  });
}

/// Multicast lock that counts outstanding acquisitions.
final class _CountingLock extends MulticastLock {
  int held = 0;
  @override
  Future<bool> acquire() async {
    held++;
    return true;
  }

  @override
  Future<void> release() async {
    held--;
  }
}
