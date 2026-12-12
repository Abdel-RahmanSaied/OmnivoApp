import 'package:omnivo_core/omnivo_core.dart';
import 'package:test/test.dart';

void main() {
  late FakeDeviceAdapter adapter;
  late FakeDeviceConnection conn;

  setUp(() {
    adapter = FakeDeviceAdapter();
    conn = adapter.createConnection(FakeDeviceAdapter.simulatedTv);
  });
  tearDown(() => conn.dispose());

  test('descriptor is always marked simulated', () {
    expect(FakeDeviceAdapter.simulatedTv.isSimulated, isTrue);
    expect(FakeDeviceAdapter.simulatedTv.transport.kind, TransportKind.simulated);
  });

  test('discovery yields the simulated device and honours cancellation', () async {
    final p = adapter.discoveryProviders.single;
    final found = await p.discover(timeout: const Duration(seconds: 1)).toList();
    expect(found.single.descriptor.id, FakeDeviceAdapter.simulatedTv.id);
    final cancel = CancellationToken()..cancel();
    expect(await p.discover(timeout: const Duration(seconds: 1), cancel: cancel).toList(), isEmpty);
  });

  test('capabilities are unknown until paired, then simulated', () async {
    await conn.connect();
    expect(conn.state.connection, ConnectionStatus.connected);
    expect(conn.capabilities[DeviceCapability.volumeStep].status, SupportStatus.unknown);
    expect(await conn.execute(const VolumeStep(StepDirection.up)), isA<CommandUnsupported>());

    expect(await conn.pairing!.pair(), PairingStatus.paired);
    final vol = conn.capabilities[DeviceCapability.volumeStep];
    expect(vol.status, SupportStatus.supported);
    expect(vol.evidence, CapabilityEvidence.simulated);
  });

  test('lifecycle events are emitted in order', () async {
    final events = <String>[];
    conn.events.listen((e) {
      switch (e) {
        case ConnectionChanged(:final status):
          events.add('conn:${status.name}');
        case PairingChanged(:final status):
          events.add('pair:${status.name}');
        case StateChanged():
        case CapabilitiesChanged():
          break;
      }
    });
    await conn.connect();
    await conn.pairing!.pair();
    await conn.disconnect();
    expect(events, [
      'conn:connecting',
      'conn:connected',
      'pair:awaitingUserApproval',
      'pair:paired',
      'conn:disconnected',
    ]);
  });

  test('unsupported command returns typed result without being sent', () async {
    await conn.connect();
    await conn.pairing!.pair();
    final r = await conn.execute(const ChannelStep(StepDirection.up));
    expect(r, isA<CommandUnsupported>());
    expect((r as CommandUnsupported).state.status, SupportStatus.unsupported);
    expect(conn.sentCommands, isEmpty);
  });

  test('supported commands mutate simulated state', () async {
    await conn.connect();
    await conn.pairing!.pair();
    expect(await conn.execute(SetVolume(42)), isA<CommandSucceeded>());
    expect(conn.state.volume, 42);
    await conn.execute(const SetMute(true));
    expect(conn.state.muted, isTrue);
    expect(conn.sentCommands, hasLength(2));
  });

  test('disconnect makes supported capabilities temporarily unavailable', () async {
    await conn.connect();
    await conn.pairing!.pair();
    await conn.disconnect();
    expect(conn.capabilities[DeviceCapability.mute].status, SupportStatus.temporarilyUnavailable);
    expect(conn.capabilities[DeviceCapability.channelStep].status, SupportStatus.unsupported);
    final r = await conn.execute(const SetMute(true));
    expect((r as CommandFailed).error, isA<NotConnectedFailure>());
  });

  test('reconnect restores previously paired capabilities', () async {
    await conn.connect();
    await conn.pairing!.pair();
    await conn.disconnect();
    await conn.connect();
    expect(conn.capabilities[DeviceCapability.mute].status, SupportStatus.supported);
  });

  test('pairing rejection and timeout scripts', () async {
    for (final (script, expected) in [
      (FakePairingScript.reject, PairingStatus.rejected),
      (FakePairingScript.timeout, PairingStatus.timedOut),
    ]) {
      final c = FakeDeviceAdapter(pairingScript: script).createConnection(FakeDeviceAdapter.simulatedTv);
      await c.connect();
      expect(await c.pair(), expected);
      expect(c.capabilities[DeviceCapability.mute].status, SupportStatus.unknown);
      await c.dispose();
    }
  });

  test('pair without connection fails with typed status', () async {
    expect(await conn.pair(), PairingStatus.failed);
  });

  test('connect failure is reported, not thrown', () async {
    final c = FakeDeviceAdapter(failConnect: true).createConnection(FakeDeviceAdapter.simulatedTv);
    await c.connect();
    expect(c.state.connection, ConnectionStatus.failed);
    expect(c.state.lastError, isA<ConnectionFailure>());
    await c.dispose();
  });

  test('forgetPairing resets to unpaired and unknown capabilities', () async {
    await conn.connect();
    await conn.pairing!.pair();
    await conn.forgetPairing();
    expect(conn.pairingStatus, PairingStatus.unpaired);
    expect(conn.capabilities[DeviceCapability.mute].status, SupportStatus.unknown);
  });

  test('power off is sent but unconfirmed', () async {
    await conn.connect();
    await conn.pairing!.pair();
    final r = await conn.execute(const PowerOff()) as CommandSucceeded;
    expect(r.delivery, DeliveryLevel.sent);
  });
}
