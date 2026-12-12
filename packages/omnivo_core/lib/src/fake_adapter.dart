/// Deterministic fake device for tests and UI development.
///
/// Every descriptor it produces has `isSimulated: true`; responses are
/// generated locally and must never be presented as real device output.
library;

import 'dart:async';

import 'cancellation.dart';
import 'capability.dart';
import 'command.dart';
import 'errors.dart';
import 'identity.dart';
import 'interfaces.dart';
import 'state.dart';

/// Scripted pairing outcome for [FakeDeviceConnection].
enum FakePairingScript {
  approve,
  reject,
  timeout,

  /// PIN pairing: the "device" shows [FakeDeviceAdapter.pairingPin] and the
  /// user must type it (exercises the app's PIN flow).
  pin,
}

final class FakeDeviceAdapter implements DeviceAdapter {
  FakeDeviceAdapter({
    Map<DeviceCapability, SupportStatus>? capabilities,
    this.requiresPairing = true,
    this.pairingScript = FakePairingScript.approve,
    this.failConnect = false,
    this.apps = const [],
    this.pairingPin = '1234',
    this.constraints = const {},
    this.offlineWake,
    this.trackConnections = false,
  }) : capabilities = capabilities ?? defaultCapabilities;

  /// Code "shown on the device" for [FakePairingScript.pin].
  final String pairingPin;

  static const id = 'fake';

  static const defaultCapabilities = <DeviceCapability, SupportStatus>{
    DeviceCapability.powerOff: SupportStatus.supported,
    DeviceCapability.powerOn: SupportStatus.unsupported,
    DeviceCapability.volumeStep: SupportStatus.supported,
    DeviceCapability.volumeSet: SupportStatus.supported,
    DeviceCapability.mute: SupportStatus.supported,
    DeviceCapability.channelStep: SupportStatus.unsupported,
    DeviceCapability.navigation: SupportStatus.supported,
    DeviceCapability.mediaPlayback: SupportStatus.supported,
    DeviceCapability.deviceInfo: SupportStatus.supported,
    DeviceCapability.inputList: SupportStatus.supported,
    DeviceCapability.inputSwitch: SupportStatus.supported,
  };

  final Map<DeviceCapability, SupportStatus> capabilities;

  /// Per-capability constraints (e.g. an [OptionsConstraint] of media keys),
  /// so UI tests can model protocols such as Roku or Samsung.
  final Map<DeviceCapability, List<CapabilityConstraint>> constraints;

  /// When set, `PowerOn` while disconnected simulates Wake-on-LAN and returns
  /// this delivery level (UI tests for honest power-on wording).
  final DeliveryLevel? offlineWake;

  /// Launch points reported by the simulated TV (demo / UI tests).
  final List<NamedItem> apps;
  final bool requiresPairing;
  final FakePairingScript pairingScript;
  final bool failConnect;

  static final DeviceDescriptor simulatedTv = DeviceDescriptor(
    id: DeviceId(id, 'simulated-tv-1'),
    adapterId: id,
    type: DeviceType.tv,
    name: 'Simulated TV',
    manufacturer: 'Omnivo (simulated)',
    model: 'FAKE-1',
    transport: const ConnectionTransport.simulated(),
    isSimulated: true,
  );

  @override
  String get adapterId => id;

  @override
  String get displayName => 'Simulated device';

  @override
  List<DeviceDiscoveryProvider> get discoveryProviders => [
    FakeDiscoveryProvider([simulatedTv]),
  ];

  @override
  DeviceDescriptor? descriptorForManualHost(String host) => null;

  @override
  Future<DeviceDescriptor?> probeHost(String host, {Duration? timeout, CancellationToken? cancel}) async => null;

  @override
  FakeDeviceConnection createConnection(DeviceDescriptor device) {
    final c = FakeDeviceConnection(device, this);
    if (trackConnections) connections.add(c);
    return c;
  }

  /// Test hook: when true, [connections] records every connection created
  /// (lifecycle/leak checks). Off by default so the shipped demo adapter does
  /// not retain disposed connections.
  final bool trackConnections;

  /// Every connection this adapter created, if [trackConnections] is set.
  final List<FakeDeviceConnection> connections = [];
}

final class FakeDiscoveryProvider implements DeviceDiscoveryProvider {
  FakeDiscoveryProvider(this.devices, {this.delay = Duration.zero});
  final List<DeviceDescriptor> devices;
  final Duration delay;

  @override
  String get id => 'fake';

  @override
  Stream<DiscoveredDevice> discover({
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  }) async* {
    for (final d in devices) {
      if (cancel?.isCancelled ?? false) return;
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      yield DiscoveredDevice(descriptor: d, source: id, seenAt: DateTime.now());
    }
  }
}

final class FakeDeviceConnection implements DeviceConnection, PairingProvider {
  FakeDeviceConnection(this.device, this._adapter)
    : _state = DeviceState(pairing: _adapter.requiresPairing ? PairingStatus.unpaired : PairingStatus.paired);

  final FakeDeviceAdapter _adapter;
  final _events = StreamController<DeviceEvent>.broadcast(sync: true);
  DeviceState _state;
  CapabilitySet _caps = CapabilitySet();
  bool _disposed = false;

  /// Test hook: true once [dispose] ran.
  bool get isDisposed => _disposed;

  /// Every command that reached the "device" (after capability gating).
  final List<DeviceCommand> sentCommands = [];

  @override
  final DeviceDescriptor device;

  @override
  DeviceState get state => _state;

  @override
  CapabilitySet get capabilities => _caps;

  @override
  Stream<DeviceEvent> get events => _events.stream;

  @override
  PairingProvider? get pairing => _adapter.requiresPairing ? this : null;

  @override
  PairingStatus get pairingStatus => _state.pairing;

  void _setState(DeviceState s) {
    _state = s;
    _emit(StateChanged(s));
  }

  void _setCaps(CapabilitySet c) {
    _caps = c;
    _emit(CapabilitiesChanged(c));
  }

  void _emit(DeviceEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  void _resolveCaps() {
    if (_state.connection != ConnectionStatus.connected) {
      _setCaps(_caps.markUnavailable('disconnected'));
      return;
    }
    if (_state.pairing != PairingStatus.paired) {
      _setCaps(CapabilitySet());
      return;
    }
    _setCaps(
      CapabilitySet({
        for (final e in _adapter.capabilities.entries)
          e.key: CapabilityState(
            e.value,
            evidence: CapabilityEvidence.simulated,
            constraints:
                _adapter.constraints[e.key] ??
                (e.key == DeviceCapability.volumeSet ? const [RangeConstraint(0, 100)] : const []),
          ),
      }),
    );
  }

  @override
  Future<void> connect({CancellationToken? cancel}) async {
    _checkNotDisposed();
    _setState(_state.copyWith(connection: ConnectionStatus.connecting, clearError: true));
    _emit(const ConnectionChanged(ConnectionStatus.connecting));
    if (cancel?.isCancelled ?? false) {
      _setState(_state.copyWith(connection: ConnectionStatus.disconnected));
      _emit(const ConnectionChanged(ConnectionStatus.disconnected, CancelledFailure()));
      return;
    }
    if (_adapter.failConnect) {
      const err = ConnectionFailure('Simulated connection failure');
      _setState(_state.copyWith(connection: ConnectionStatus.failed, lastError: err));
      _emit(const ConnectionChanged(ConnectionStatus.failed, err));
      return;
    }
    _setState(
      _state.copyWith(
        connection: ConnectionStatus.connected,
        info: const DeviceInfo(name: 'Simulated TV', model: 'FAKE-1', softwareVersion: '0.0-sim'),
        volume: _state.volume ?? 10,
        muted: _state.muted ?? false,
        inputs: const [NamedItem('HDMI_1', 'HDMI 1 (sim)'), NamedItem('HDMI_2', 'HDMI 2 (sim)')],
        apps: _adapter.apps.isEmpty ? null : _adapter.apps,
      ),
    );
    _emit(const ConnectionChanged(ConnectionStatus.connected));
    _resolveCaps();
  }

  @override
  Set<PairingMethod> get methods =>
      _adapter.pairingScript == FakePairingScript.pin ? const {PairingMethod.pin} : const {PairingMethod.userApproval};

  @override
  Future<PairingStatus> pair({CancellationToken? cancel, PinProvider? pin}) async {
    _checkNotDisposed();
    if (_state.connection != ConnectionStatus.connected) {
      _emit(const PairingChanged(PairingStatus.failed, NotConnectedFailure()));
      return PairingStatus.failed;
    }
    final usesPin = _adapter.pairingScript == FakePairingScript.pin;
    final waiting = usesPin ? PairingStatus.awaitingPin : PairingStatus.awaitingUserApproval;
    _setState(_state.copyWith(pairing: waiting));
    _emit(PairingChanged(waiting));
    final PairingStatus outcome;
    if (cancel?.isCancelled ?? false) {
      outcome = PairingStatus.failed;
    } else if (usesPin) {
      outcome = await _pinOutcome(pin);
    } else {
      outcome = switch (_adapter.pairingScript) {
        FakePairingScript.approve => PairingStatus.paired,
        FakePairingScript.reject => PairingStatus.rejected,
        FakePairingScript.timeout => PairingStatus.timedOut,
        FakePairingScript.pin => PairingStatus.failed, // handled above
      };
    }
    _setState(_state.copyWith(pairing: outcome));
    _emit(PairingChanged(outcome));
    _resolveCaps();
    return outcome;
  }

  /// Up to three attempts, like real PIN pairing UIs; wrong codes re-prompt.
  Future<PairingStatus> _pinOutcome(PinProvider? pin) async {
    if (pin == null) return PairingStatus.failed;
    final hex = !RegExp(r'^[0-9]+$').hasMatch(_adapter.pairingPin);
    final request = PinRequest(length: _adapter.pairingPin.length, hex: hex);
    for (var attempt = 1; attempt <= 3; attempt++) {
      final entered = await pin(PinRequest(length: request.length, hex: hex, attempt: attempt));
      if (entered == null) return PairingStatus.failed;
      if (request.normalize(entered) == _adapter.pairingPin) return PairingStatus.paired;
    }
    return PairingStatus.rejected;
  }

  @override
  Future<void> forgetPairing() async {
    _setState(_state.copyWith(pairing: PairingStatus.unpaired));
    _emit(const PairingChanged(PairingStatus.unpaired));
    await disconnect();
    _caps = CapabilitySet();
  }

  @override
  Future<void> disconnect() async {
    if (_state.connection == ConnectionStatus.disconnected) return;
    _setState(_state.withoutLiveValues().copyWith(connection: ConnectionStatus.disconnected));
    _emit(const ConnectionChanged(ConnectionStatus.disconnected));
    _resolveCaps();
  }

  @override
  Future<CommandResult> execute(DeviceCommand command) async {
    final wake = _adapter.offlineWake;
    if (!_disposed && command is PowerOn && wake != null && _state.connection != ConnectionStatus.connected) {
      sentCommands.add(command);
      return CommandSucceeded(delivery: wake, detail: 'simulated Wake-on-LAN');
    }
    if (_disposed || _state.connection != ConnectionStatus.connected) {
      return const CommandFailed(NotConnectedFailure());
    }
    final unsupported = checkCapability(_caps, command);
    if (unsupported != null) return unsupported;
    sentCommands.add(command);
    switch (command) {
      case SetVolume(:final level):
        _setState(_state.copyWith(volume: level));
      case VolumeStep(:final direction):
        final v = (_state.volume ?? 0) + (direction == StepDirection.up ? 1 : -1);
        _setState(_state.copyWith(volume: v.clamp(0, 100)));
      case SetMute(:final muted):
        _setState(_state.copyWith(muted: muted));
      case ToggleMute():
        _setState(_state.copyWith(muted: !(_state.muted ?? false)));
      case SwitchInput(:final inputId):
        _setState(_state.copyWith(currentInputId: inputId));
      case PowerOff():
        await disconnect();
        return const CommandSucceeded(delivery: DeliveryLevel.sent, detail: 'simulated');
      default:
        break;
    }
    return const CommandSucceeded(detail: 'simulated');
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _events.close();
  }

  void _checkNotDisposed() {
    if (_disposed) throw StateError('Connection disposed');
  }
}
