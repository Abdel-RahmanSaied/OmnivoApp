/// Device state, connection/pairing lifecycles, and events.
library;

import 'capability.dart';
import 'errors.dart';

enum ConnectionStatus { disconnected, connecting, connected, failed }

enum PairingStatus {
  /// No credentials stored for this device.
  unpaired,

  /// Waiting for the user to approve on the device (TV prompt).
  awaitingUserApproval,

  /// The device shows a code that the user must enter in the app.
  awaitingPin,

  /// Credentials exist and the device accepted them.
  paired,

  /// The user (or device) refused pairing.
  rejected,

  /// The approval window expired.
  timedOut,

  /// Pairing failed for another reason (network, protocol).
  failed,
}

/// Manufacturer-neutral device information. All fields optional: adapters
/// report only what they actually observed.
final class DeviceInfo {
  const DeviceInfo({this.name, this.model, this.softwareVersion, this.firmwareDetail, this.extra = const {}});

  final String? name;
  final String? model;
  final String? softwareVersion;
  final String? firmwareDetail;

  /// Additional non-sensitive key/values for the diagnostic inspector.
  final Map<String, String> extra;

  static const empty = DeviceInfo();
}

/// Manufacturer-neutral power state. `null` in [DeviceState.power] means
/// "not known"; adapters map device-specific strings onto these values.
enum PowerState {
  /// Screen on / fully active.
  on,

  /// Network standby: device answers on the network but the screen is off
  /// (e.g. LG "Active Standby", Roku "DisplayOff", Samsung "standby").
  standby,

  /// Reported off / not reachable after a power-off command.
  off,

  /// Device reports a transition (booting, shutting down).
  transitioning,
}

/// Named selectable source (HDMI input, app).
final class NamedItem {
  const NamedItem(this.id, this.label, {this.iconUrl});
  final String id;
  final String label;

  /// Device-local icon URL as reported by the device. Load it only through
  /// the connection's [ItemIconSource] (it may need device-specific trust).
  final String? iconUrl;

  @override
  bool operator ==(Object other) =>
      other is NamedItem && other.id == id && other.label == label && other.iconUrl == iconUrl;
  @override
  int get hashCode => Object.hash(id, label, iconUrl);
  @override
  String toString() => 'NamedItem($id, $label)';
}

/// Immutable snapshot of everything known about a connected device.
/// `null` always means "not known", never a default.
final class DeviceState {
  const DeviceState({
    this.connection = ConnectionStatus.disconnected,
    this.pairing = PairingStatus.unpaired,
    this.info = DeviceInfo.empty,
    this.powerState,
    this.power,
    this.volume,
    this.muted,
    this.currentInputId,
    this.currentAppId,
    this.inputs,
    this.apps,
    this.lastError,
  });

  final ConnectionStatus connection;
  final PairingStatus pairing;
  final DeviceInfo info;

  /// Raw power state string as reported by the device (e.g. "Active").
  final String? powerState;

  /// Typed power state, when the adapter can map [powerState].
  final PowerState? power;
  final int? volume;
  final bool? muted;
  final String? currentInputId;
  final String? currentAppId;
  final List<NamedItem>? inputs;
  final List<NamedItem>? apps;
  final DeviceError? lastError;

  /// Drops values that are only meaningful while connected (power, volume,
  /// mute, foreground app/input) so stale readings are never shown as current.
  /// Static information (info, input list, app list) is kept.
  DeviceState withoutLiveValues() => DeviceState(
    connection: connection,
    pairing: pairing,
    info: info,
    inputs: inputs,
    apps: apps,
    lastError: lastError,
  );

  DeviceState copyWith({
    ConnectionStatus? connection,
    PairingStatus? pairing,
    DeviceInfo? info,
    String? powerState,
    PowerState? power,
    int? volume,
    bool? muted,
    String? currentInputId,
    String? currentAppId,
    List<NamedItem>? inputs,
    List<NamedItem>? apps,
    DeviceError? lastError,
    bool clearError = false,
  }) => DeviceState(
    connection: connection ?? this.connection,
    pairing: pairing ?? this.pairing,
    info: info ?? this.info,
    powerState: powerState ?? this.powerState,
    power: power ?? this.power,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    currentInputId: currentInputId ?? this.currentInputId,
    currentAppId: currentAppId ?? this.currentAppId,
    inputs: inputs ?? this.inputs,
    apps: apps ?? this.apps,
    lastError: clearError ? null : (lastError ?? this.lastError),
  );
}

/// Events emitted by a [DeviceConnection]. Exhaustively switchable.
sealed class DeviceEvent {
  const DeviceEvent();
}

final class ConnectionChanged extends DeviceEvent {
  const ConnectionChanged(this.status, [this.error]);
  final ConnectionStatus status;
  final DeviceError? error;
}

final class PairingChanged extends DeviceEvent {
  const PairingChanged(this.status, [this.error]);
  final PairingStatus status;
  final DeviceError? error;
}

final class StateChanged extends DeviceEvent {
  const StateChanged(this.state);
  final DeviceState state;
}

final class CapabilitiesChanged extends DeviceEvent {
  const CapabilitiesChanged(this.capabilities);
  final CapabilitySet capabilities;
}
