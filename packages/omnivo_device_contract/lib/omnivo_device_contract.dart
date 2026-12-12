/// Shared DeviceConnection contract (ADR-025). Every adapter package runs
/// [deviceConnectionContract] from its own tests against a deterministic
/// mock of its protocol. Test-only: never imported by app code.
library;

import 'package:omnivo_core/omnivo_core.dart';
import 'package:test/test.dart';

/// One command of every kind, so adding a command type extends the contract.
List<DeviceCommand> allContractCommands() => <DeviceCommand>[
  const PowerOff(),
  const PowerOn(),
  const TogglePower(),
  const VolumeStep(StepDirection.up),
  SetVolume(10),
  const SetMute(true),
  const ToggleMute(),
  const ChannelStep(StepDirection.down),
  for (final k in NavigationKey.values) Navigate(k),
  for (final a in MediaAction.values) MediaControl(a),
  const LaunchApp('netflix'),
  const SwitchInput('HDMI_2'),
  const SendText('x'),
  DeleteText(1),
  const SendEnter(),
  const PointerMove(1, 1),
  const PointerClick(),
  const PointerScroll(0, 1),
  const RefreshState(),
];

/// How the suite drives one adapter.
final class ContractHarness {
  const ContractHarness({required this.create, this.tearDown, this.pair, this.requiresPairing = true});

  /// A fresh, unconnected connection to the adapter's mock device.
  final Future<DeviceConnection> Function() create;
  final Future<void> Function()? tearDown;

  /// Completes pairing on a connected connection (supplies a PIN, approves a
  /// prompt…). Defaults to `pairing!.pair()`.
  final Future<PairingStatus> Function(DeviceConnection c)? pair;

  /// False for protocols without pairing (e.g. Roku ECP): the suite then
  /// expects capabilities to resolve right after connect.
  final bool requiresPairing;
}

Future<void> _ready(ContractHarness h, DeviceConnection c) async {
  await c.connect();
  if (!h.requiresPairing) return;
  final status = await (h.pair?.call(c) ?? c.pairing!.pair());
  expect(status, PairingStatus.paired);
}

/// Disruptive commands the suite never sends to a connected mock in the
/// "every command" test (power off ends the session on several protocols).
bool _endsSession(DeviceCommand c) => c is PowerOff || c is TogglePower;

void deviceConnectionContract(String name, Future<ContractHarness> Function() setUpHarness) {
  group('DeviceConnection contract: $name', () {
    late ContractHarness h;
    setUp(() async => h = await setUpHarness());
    tearDown(() async => h.tearDown?.call());

    test('execute before connect fails with a typed result (never throws)', () async {
      final c = await h.create();
      for (final cmd in allContractCommands().where((c) => c is! PowerOn)) {
        final r = await c.execute(cmd);
        expect(r, anyOf(isA<CommandFailed>(), isA<CommandUnsupported>()), reason: cmd.name);
      }
      await c.dispose();
    });

    test('pairing declares its methods; unpaired capabilities stay unknown', () async {
      final c = await h.create();
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
      if (h.requiresPairing) {
        expect(c.pairing, isNotNull);
        expect(c.pairing!.methods, isNotEmpty);
        for (final cap in DeviceCapability.values) {
          expect(c.capabilities[cap].status, SupportStatus.unknown, reason: cap.name);
        }
        expect(await c.execute(const VolumeStep(StepDirection.up)), isA<CommandUnsupported>());
      } else {
        // Convention: no PairingProvider means the device is ready to use,
        // so state.pairing must say `paired` (the UI gates on it).
        expect(c.pairing, isNull);
        expect(c.state.pairing, PairingStatus.paired);
        expect(c.capabilities.asMap.values.where((s) => s.isUsable), isNotEmpty);
      }
      await c.dispose();
    });

    test('ready: every command returns a typed result, never throws', () async {
      final c = await h.create();
      await _ready(h, c);
      for (final cmd in allContractCommands().where((c) => !_endsSession(c))) {
        final usable = c.capabilities[cmd.requiredCapability].isUsable;
        final r = await c.execute(cmd);
        if (usable) {
          // A usable capability must actually work against the mock. The only
          // accepted failures are input the protocol cannot express (e.g. a
          // play/pause toggle on a protocol with separate keys) or the mock
          // TV rejecting a sample id such as an unknown app.
          expect(
            r,
            anyOf(
              isA<CommandSucceeded>(),
              isA<CommandFailed>().having(
                (f) => f.error,
                'error',
                anyOf(isA<InvalidInputFailure>(), isA<DeviceRejected>()),
              ),
            ),
            reason: '${cmd.name} is usable, so it must succeed (got $r)',
          );
        } else {
          expect(r, anyOf(isA<CommandUnsupported>(), isA<CommandFailed>()), reason: cmd.name);
        }
      }
      await c.dispose();
    });

    test('unsupported capabilities are never sent', () async {
      final c = await h.create();
      await _ready(h, c);
      for (final cmd in allContractCommands().where((c) => !_endsSession(c))) {
        if (c.capabilities[cmd.requiredCapability].status == SupportStatus.unsupported) {
          expect(await c.execute(cmd), isA<CommandUnsupported>(), reason: cmd.name);
        }
      }
      await c.dispose();
    });

    test('disconnect marks supported capabilities temporarily unavailable', () async {
      final c = await h.create();
      await _ready(h, c);
      final supported = c.capabilities.asMap.entries.where((e) => e.value.isUsable).map((e) => e.key).toList();
      expect(supported, isNotEmpty);
      await c.disconnect();
      for (final cap in supported) {
        expect(c.capabilities[cap].status, SupportStatus.temporarilyUnavailable, reason: cap.name);
      }
      expect(c.state.connection, ConnectionStatus.disconnected);
      expect(c.state.volume, isNull, reason: 'live values are dropped while disconnected');
      await c.dispose();
    });

    test('disposed connection fails safely and dispose is idempotent', () async {
      final c = await h.create();
      await c.connect();
      await c.dispose();
      expect(await c.execute(const SetMute(false)), isA<CommandFailed>());
      await c.dispose();
    });
  });
}
