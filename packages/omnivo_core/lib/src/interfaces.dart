/// Core contracts every device integration implements.
library;

import 'dart:typed_data';

import 'cancellation.dart';
import 'capability.dart';
import 'command.dart';
import 'errors.dart';
import 'identity.dart';
import 'state.dart';

/// A device integration (e.g. LG webOS). Stateless factory + metadata.
abstract interface class DeviceAdapter {
  /// Namespace used in [DeviceId]s, e.g. `lg-webos`.
  String get adapterId;

  /// Human-readable adapter name for diagnostics.
  String get displayName;

  /// Discovery mechanisms this adapter supports (may be empty).
  List<DeviceDiscoveryProvider> get discoveryProviders;

  /// Builds a descriptor for a user-entered host (manual IP fallback).
  /// Returns `null` and does not touch the network if the host is invalid.
  DeviceDescriptor? descriptorForManualHost(String host);

  /// Creates (but does not open) a connection to [device].
  DeviceConnection createConnection(DeviceDescriptor device);

  /// Checks whether [host] speaks this adapter's protocol, using only the
  /// protocol's own unauthenticated identification step (e.g. a hello or a
  /// device-info GET) — never sends credentials, never pairs. Returns a
  /// descriptor with a stable, IP-independent id when recognised, `null`
  /// otherwise. Must honour [timeout] and [cancel] and never throw for
  /// network errors.
  Future<DeviceDescriptor?> probeHost(String host, {Duration timeout, CancellationToken? cancel});
}

/// A device seen on the network during a discovery session.
final class DiscoveredDevice {
  const DiscoveredDevice({required this.descriptor, required this.source, required this.seenAt});

  final DeviceDescriptor descriptor;

  /// Mechanism that found it, e.g. `ssdp`, `manual`.
  final String source;
  final DateTime seenAt;
}

/// One discovery mechanism. Implementations must:
/// * stop and close sockets when [timeout] elapses or [cancel] fires;
/// * never throw out of the stream for recoverable network errors — report
///   them through [onError] and end the stream gracefully;
/// * only perform passive/standard discovery (no port scanning).
abstract interface class DeviceDiscoveryProvider {
  String get id;

  Stream<DiscoveredDevice> discover({
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  });
}

/// How a device authorizes a client (Phase 02, ADR-023). A device may
/// combine several (Android TV: [certificate] + [pin]).
enum PairingMethod {
  /// User approves a prompt on the device (LG PROMPT, Samsung "Allow").
  userApproval,

  /// Device shows a code the user types into the app.
  pin,

  /// Client presents a persistent client certificate (mutual TLS).
  certificate,
}

/// What the device asks the user to type.
final class PinRequest {
  const PinRequest({required this.length, this.hex = false, this.attempt = 1});

  /// Number of characters shown on the device.
  final int length;

  /// True when the code is hexadecimal (0-9, A-F), else decimal digits.
  final bool hex;

  /// 1 for the first prompt; incremented after a wrong code.
  final int attempt;

  /// Normalizes and validates user input; `null` when malformed.
  String? normalize(String input) {
    final v = input.trim().toUpperCase();
    final ok = hex ? RegExp('^[0-9A-F]{$length}\$') : RegExp('^[0-9]{$length}\$');
    return ok.hasMatch(v) ? v : null;
  }
}

/// Asks the user for the code shown on the device. Returns `null` when the
/// user cancels. Must never be logged.
typedef PinProvider = Future<String?> Function(PinRequest request);

/// Pairing lifecycle for devices that need user approval.
abstract interface class PairingProvider {
  PairingStatus get pairingStatus;

  /// Mechanisms this device uses; the UI selects the flow from these.
  Set<PairingMethod> get methods;

  /// Starts pairing. Completes with the final status (paired, rejected,
  /// timedOut, failed). Never retries on its own. Adapters whose [methods]
  /// include [PairingMethod.pin] call [pin] (and fail with
  /// [PairingStatus.failed] when it is null or returns null).
  Future<PairingStatus> pair({CancellationToken? cancel, PinProvider? pin});

  /// Deletes stored credentials for this device and disconnects.
  Future<void> forgetPairing();
}

/// A live session with one device.
abstract interface class DeviceConnection {
  DeviceDescriptor get device;

  DeviceState get state;

  CapabilitySet get capabilities;

  /// All lifecycle, state and capability changes.
  Stream<DeviceEvent> get events;

  /// Null when the device needs no pairing. Such a connection must report
  /// `state.pairing == PairingStatus.paired` (it is usable once connected);
  /// the contract suite enforces this.
  PairingProvider? get pairing;

  /// Opens the session using stored credentials, if any. Does not prompt the
  /// user: if credentials are missing, connects unpaired (capabilities stay
  /// unknown) and the caller decides whether to call [PairingProvider.pair].
  Future<void> connect({CancellationToken? cancel});

  Future<void> disconnect();

  /// Executes a command. Never throws for device/network problems: they are
  /// returned as [CommandFailed]/[CommandUnsupported]. Never auto-retries.
  Future<CommandResult> execute(DeviceCommand command);

  /// Releases all resources. The connection cannot be reused.
  Future<void> dispose();
}

/// Optional: a connection that can load item artwork (app icons) from the
/// device itself. Returns null when unavailable; never contacts third parties.
abstract interface class ItemIconSource {
  Future<Uint8List?> loadItemIcon(NamedItem item);
}

/// Platform secure storage abstraction (Keychain / Android Keystore).
/// Keys are namespaced by the caller; values are opaque strings.
abstract interface class CredentialStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Non-persistent [CredentialStore] for tests and the simulated device.
final class InMemoryCredentialStore implements CredentialStore {
  final Map<String, String> _values = {};

  /// Test hook: snapshot of stored keys (never values) for assertions.
  Iterable<String> get keys => _values.keys;

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);
}

/// Helper: gate a command on the capability set. Returns a
/// [CommandUnsupported] if the capability is not usable, else `null`.
CommandUnsupported? checkCapability(CapabilitySet caps, DeviceCommand command) {
  final state = caps[command.requiredCapability];
  return state.isUsable ? null : CommandUnsupported(command.requiredCapability, state);
}
