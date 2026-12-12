/// Pure SSAP registration (pairing) state machine. No I/O — fully testable.
library;

import 'package:omnivo_core/omnivo_core.dart';

import 'manifest.dart';
import 'ssap_message.dart';

enum RegistrationPhase { awaitingFirstReply, awaitingUserApproval, done }

sealed class RegistrationOutcome {
  const RegistrationOutcome();
}

final class Registered extends RegistrationOutcome {
  const Registered(this.clientKey);
  final String clientKey;
}

/// The TV wants to show a prompt, but the caller only allowed silent
/// reconnection (stored key no longer accepted).
final class PromptNotAllowed extends RegistrationOutcome {
  const PromptNotAllowed();
}

/// The TV refused the signed manifest; caller may retry once, unsigned.
final class RetryUnsigned extends RegistrationOutcome {
  const RetryUnsigned(this.reason);
  final String reason;
}

final class UserRejected extends RegistrationOutcome {
  const UserRejected(this.reason);
  final String reason;
}

final class ApprovalTimedOut extends RegistrationOutcome {
  const ApprovalTimedOut();
}

final class RegistrationFailed extends RegistrationOutcome {
  const RegistrationFailed(this.error);
  final DeviceError error;
}

/// Client keys observed from LG TVs are 32 hex chars; accept a conservative
/// superset but reject anything that could smuggle control characters.
bool isPlausibleClientKey(Object? v) =>
    v is String && v.isNotEmpty && v.length <= 128 && RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(v);

final class RegistrationMachine {
  RegistrationMachine({required this.manifest, required this.allowPrompt, this.existingClientKey});

  final ManifestKind manifest;
  final bool allowPrompt;
  final String? existingClientKey;

  RegistrationPhase phase = RegistrationPhase.awaitingFirstReply;
  RegistrationOutcome? outcome;

  bool get isDone => phase == RegistrationPhase.done;

  RegistrationOutcome _finish(RegistrationOutcome o) {
    phase = RegistrationPhase.done;
    return outcome = o;
  }

  /// Feeds one reply. Returns the outcome once terminal, else null.
  RegistrationOutcome? onMessage(SsapMessage m) {
    if (isDone) return outcome;
    switch (m.type) {
      case 'registered':
        final key = m.payload['client-key'];
        if (isPlausibleClientKey(key)) return _finish(Registered(key as String));
        if (key == null && existingClientKey != null) return _finish(Registered(existingClientKey!));
        return _finish(const RegistrationFailed(ProtocolFailure('registered without a valid client key')));
      case 'response' when !m.isError && m.payload['pairingType'] == 'PROMPT':
        if (phase == RegistrationPhase.awaitingUserApproval) return null;
        if (!allowPrompt) return _finish(const PromptNotAllowed());
        phase = RegistrationPhase.awaitingUserApproval;
        return null;
      case 'response' when !m.isError:
        return null; // informational
      default:
        if (!m.isError) return null; // unknown types ignored
        final text = m.errorText;
        final lower = text.toLowerCase();
        if (phase == RegistrationPhase.awaitingFirstReply) {
          if (manifest == ManifestKind.signed &&
              (m.errorCode == 403 || lower.contains('blacklist') || lower.contains('certificate'))) {
            return _finish(RetryUnsigned(text));
          }
          return _finish(RegistrationFailed(AuthorizationFailure(text)));
        }
        if (lower.contains('cancel') ||
            lower.contains('timeout') ||
            lower.contains('time out') ||
            lower.contains('expire')) {
          return _finish(const ApprovalTimedOut());
        }
        return _finish(UserRejected(text));
    }
  }

  /// Local deadline expired.
  RegistrationOutcome onTimeout(Duration t) => _finish(
    phase == RegistrationPhase.awaitingUserApproval
        ? const ApprovalTimedOut()
        : RegistrationFailed(TimeoutFailure('No registration reply', timeout: t)),
  );
}
