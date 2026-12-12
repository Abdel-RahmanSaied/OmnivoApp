/// Capability model: what a specific device can do, with evidence.
library;

/// Abstract, manufacturer-neutral capabilities. The UI renders controls from
/// these, never from manufacturer names.
enum DeviceCapability {
  powerOff,
  powerOn,
  volumeStep,
  volumeSet,
  mute,
  channelStep,
  navigation,
  mediaPlayback,
  appLaunch,
  appList,
  inputSwitch,
  inputList,
  textInput,
  pointer,
  deviceInfo,
  stateSubscription,
  wakeOnLan,

  /// Single power key that flips on/standby (Samsung KEY_POWER, Android TV
  /// KEYCODE_POWER, Roku `Power`). Distinct from [powerOn]/[powerOff], which
  /// are explicit and idempotent.
  powerToggle,

  /// Mute key that flips state without the client knowing the current value.
  muteToggle,

  /// Deleting characters in the focused text field.
  textDelete,
}

/// Typed limits attached to a capability (Phase 02). Adapters report the
/// constraints they actually know; UI must not assume defaults.
sealed class CapabilityConstraint {
  const CapabilityConstraint();
}

/// Inclusive integer range, e.g. volume 0–100 step 1.
final class RangeConstraint extends CapabilityConstraint {
  const RangeConstraint(this.min, this.max, {this.step = 1}) : assert(min <= max), assert(step > 0);
  final int min;
  final int max;
  final int step;

  bool accepts(int v) => v >= min && v <= max && (v - min) % step == 0;

  @override
  bool operator ==(Object other) =>
      other is RangeConstraint && other.min == min && other.max == max && other.step == step;
  @override
  int get hashCode => Object.hash(min, max, step);
  @override
  String toString() => 'Range($min..$max/$step)';
}

/// Closed set of allowed values, e.g. text input limited to ASCII.
final class OptionsConstraint extends CapabilityConstraint {
  OptionsConstraint(Iterable<String> options) : options = Set.unmodifiable(options);
  final Set<String> options;

  @override
  bool operator ==(Object other) =>
      other is OptionsConstraint && other.options.length == options.length && other.options.containsAll(options);
  @override
  int get hashCode => Object.hashAllUnordered(options);
  @override
  String toString() => 'Options($options)';
}

/// Maximum length of a text payload (characters).
final class MaxLengthConstraint extends CapabilityConstraint {
  const MaxLengthConstraint(this.maxLength) : assert(maxLength > 0);
  final int maxLength;

  @override
  bool operator ==(Object other) => other is MaxLengthConstraint && other.maxLength == maxLength;
  @override
  int get hashCode => maxLength.hashCode;
  @override
  String toString() => 'MaxLength($maxLength)';
}

/// The four support states required by the Phase 01-A brief.
enum SupportStatus {
  /// Evidence says the device supports it right now.
  supported,

  /// Evidence says the device does not support it (or denies permission).
  unsupported,

  /// No evidence either way yet (e.g. before pairing).
  unknown,

  /// Normally supported, but not usable at the moment (e.g. disconnected).
  temporarilyUnavailable,
}

/// Where a support claim came from. Ordered roughly by strength.
enum CapabilityEvidence {
  /// Nothing observed.
  none,

  /// Assumed from protocol documentation / reference implementations.
  protocolDefault,

  /// The device advertised a matching service.
  deviceAdvertised,

  /// A real command/response confirmed it on this device.
  observedResponse,

  /// A real command was refused (404 / 401 / unsupported).
  observedRejection,

  /// Value produced by a fake/simulated adapter.
  simulated,
}

final class CapabilityState {
  const CapabilityState(
    this.status, {
    this.evidence = CapabilityEvidence.none,
    this.reason,
    this.constraints = const [],
    this.suspendedByDisconnect = false,
  });

  static const unknown = CapabilityState(SupportStatus.unknown);

  final SupportStatus status;
  final CapabilityEvidence evidence;
  final String? reason;

  /// Known limits for this capability (empty = none known).
  final List<CapabilityConstraint> constraints;

  /// True only when [CapabilitySet.markUnavailable] suspended a supported
  /// capability. Adapters may also mark a capability temporarily unavailable
  /// for their own reasons (e.g. Samsung text input until the TV's keyboard
  /// opens); [CapabilitySet.restoreAvailable] must not resurrect those.
  final bool suspendedByDisconnect;

  bool get isUsable => status == SupportStatus.supported;

  /// First constraint of type [T], if any.
  T? constraint<T extends CapabilityConstraint>() {
    for (final c in constraints) {
      if (c is T) return c;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is CapabilityState &&
      other.status == status &&
      other.evidence == evidence &&
      other.reason == reason &&
      other.suspendedByDisconnect == suspendedByDisconnect &&
      _listEq(other.constraints, constraints);

  @override
  int get hashCode => Object.hash(status, evidence, reason, suspendedByDisconnect, Object.hashAll(constraints));

  @override
  String toString() => 'CapabilityState(${status.name}, ${evidence.name}${reason == null ? '' : ', $reason'})';
}

/// Immutable map of capability → state. Missing entries are [SupportStatus.unknown].
final class CapabilitySet {
  CapabilitySet([Map<DeviceCapability, CapabilityState> states = const {}]) : _states = Map.unmodifiable(states);

  final Map<DeviceCapability, CapabilityState> _states;

  CapabilityState operator [](DeviceCapability c) => _states[c] ?? CapabilityState.unknown;

  bool supports(DeviceCapability c) => this[c].isUsable;

  Map<DeviceCapability, CapabilityState> get asMap => {for (final c in DeviceCapability.values) c: this[c]};

  CapabilitySet withState(DeviceCapability c, CapabilityState s) => CapabilitySet({..._states, c: s});

  CapabilitySet merge(Map<DeviceCapability, CapabilityState> updates) => CapabilitySet({..._states, ...updates});

  /// While disconnected, previously supported capabilities become
  /// [SupportStatus.temporarilyUnavailable]; other states are kept.
  CapabilitySet markUnavailable(String reason) => CapabilitySet({
    for (final e in _states.entries)
      e.key: e.value.status == SupportStatus.supported
          ? CapabilityState(
              SupportStatus.temporarilyUnavailable,
              evidence: e.value.evidence,
              reason: reason,
              constraints: e.value.constraints,
              suspendedByDisconnect: true,
            )
          : e.value,
  });

  /// Inverse of [markUnavailable].
  CapabilitySet restoreAvailable() => CapabilitySet({
    for (final e in _states.entries)
      e.key: e.value.suspendedByDisconnect
          ? CapabilityState(SupportStatus.supported, evidence: e.value.evidence, constraints: e.value.constraints)
          : e.value,
  });
}

bool _listEq(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
