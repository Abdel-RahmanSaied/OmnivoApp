/// Typed device errors and command results.
library;

import 'capability.dart';

/// Typed error taxonomy. Messages must never contain secrets; adapters are
/// responsible for passing only sanitized text.
sealed class DeviceError {
  const DeviceError(this.message);
  final String message;

  /// Short code for logs/UI.
  String get code;

  @override
  String toString() => '$code: $message';
}

/// Could not reach the device (refused, unreachable, reset).
final class ConnectionFailure extends DeviceError {
  const ConnectionFailure(super.message);
  @override
  String get code => 'connection';
}

/// The device did not answer within the configured time.
final class TimeoutFailure extends DeviceError {
  const TimeoutFailure(super.message, {this.timeout});
  final Duration? timeout;
  @override
  String get code => 'timeout';
}

/// No connection is open; the command was not sent.
final class NotConnectedFailure extends DeviceError {
  const NotConnectedFailure([super.message = 'Not connected']);
  @override
  String get code => 'not_connected';
}

/// Pairing is missing, was rejected, or the device denied permission.
final class AuthorizationFailure extends DeviceError {
  const AuthorizationFailure(super.message);
  @override
  String get code => 'authorization';
}

/// TLS identity did not match the pinned identity. Never downgraded.
final class TrustFailure extends DeviceError {
  const TrustFailure(super.message);
  @override
  String get code => 'trust';
}

/// The device sent something malformed or unexpected.
final class ProtocolFailure extends DeviceError {
  const ProtocolFailure(super.message);
  @override
  String get code => 'protocol';
}

/// The device understood but refused the command.
final class DeviceRejected extends DeviceError {
  const DeviceRejected(super.message);
  @override
  String get code => 'rejected';
}

/// The operation was cancelled by the caller.
final class CancelledFailure extends DeviceError {
  const CancelledFailure([super.message = 'Cancelled']);
  @override
  String get code => 'cancelled';
}

/// Invalid input supplied by the caller (e.g. malformed IP address).
final class InvalidInputFailure extends DeviceError {
  const InvalidInputFailure(super.message);
  @override
  String get code => 'invalid_input';
}

/// Result of executing a [DeviceCommand]. Exhaustively switchable.
sealed class CommandResult {
  const CommandResult();
}

/// How far a successful command is known to have got (Phase 02, ADR-022).
enum DeliveryLevel {
  /// Written to the transport; the protocol gives no reply (pointer socket,
  /// Wake-on-LAN packet, fire-and-forget keys).
  sent,

  /// The device replied that it accepted the request. This does NOT prove
  /// the visible effect (e.g. LG `insertText` is acknowledged even when no
  /// text field is focused).
  acknowledged,

  /// The device itself reported the resulting state (e.g. its power state,
  /// volume read back). A device merely answering again after a wake is
  /// [acknowledged], not confirmed: it says nothing about the display.
  confirmed,
}

final class CommandSucceeded extends CommandResult {
  const CommandSucceeded({this.delivery = DeliveryLevel.acknowledged, this.detail});

  final DeliveryLevel delivery;

  /// True when the device at least acknowledged the command.
  bool get acknowledged => delivery != DeliveryLevel.sent;

  /// True only when the resulting state was observed.
  bool get stateConfirmed => delivery == DeliveryLevel.confirmed;

  /// Sanitized, human-readable detail for diagnostics.
  final String? detail;

  @override
  String toString() => 'CommandSucceeded(${delivery.name}${detail == null ? '' : ', $detail'})';
}

/// The command was not sent because the capability is not usable.
final class CommandUnsupported extends CommandResult {
  const CommandUnsupported(this.capability, this.state);
  final DeviceCapability capability;
  final CapabilityState state;

  @override
  String toString() => 'CommandUnsupported(${capability.name}, $state)';
}

final class CommandFailed extends CommandResult {
  const CommandFailed(this.error);
  final DeviceError error;

  @override
  String toString() => 'CommandFailed($error)';
}
