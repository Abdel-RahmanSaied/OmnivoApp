/// SSAP message model: strict parsing of untrusted frames + builders.
library;

import 'dart:convert';

import 'package:omnivo_core/omnivo_core.dart';

/// Upper bound for main-socket frames (launch-point lists with icon URLs
/// can be a few hundred KB; channel lists — not requested — can be larger).
const int maxSsapMessageChars = 2 * 1024 * 1024;

/// Upper bound for pointer-socket frames (TV is not expected to send any).
const int maxPointerMessageChars = 8 * 1024;

/// A validated inbound SSAP message.
final class SsapMessage {
  const SsapMessage({required this.type, this.id, this.payload = const {}, this.error});

  /// `hello`, `response`, `registered`, `error`, ... (unknown types kept).
  final String type;
  final String? id;
  final Map<String, Object?> payload;

  /// Present on `type: error`, e.g. `401 insufficient permissions`.
  final String? error;

  /// Leading numeric status from [error], if any.
  int? get errorCode {
    final m = RegExp(r'^\s*(\d{3})\b').firstMatch(error ?? '');
    return m == null ? null : int.parse(m.group(1)!);
  }

  bool get isError => type == 'error' || (type == 'response' && payload['returnValue'] == false);

  /// Sanitized error text for logs/UI.
  String get errorText {
    final t = error ?? (payload['errorText'] as String?) ?? (payload['errorCode']?.toString());
    final s = (t == null || t.isEmpty) ? 'Unknown device error' : t;
    return s.length > 200 ? s.substring(0, 200) : s;
  }
}

/// Parses one frame. Throws [SsapParseException] for anything invalid.
SsapMessage parseSsapMessage(Object? frame, {int maxChars = maxSsapMessageChars}) {
  if (frame is! String) throw const SsapParseException('binary frame');
  if (frame.length > maxChars) {
    throw SsapParseException('frame too large (${frame.length} chars)');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(frame);
  } on FormatException {
    throw const SsapParseException('invalid JSON');
  }
  if (decoded is! Map<String, Object?>) throw const SsapParseException('not a JSON object');
  final type = decoded['type'];
  if (type is! String || type.isEmpty || type.length > 32) {
    throw const SsapParseException('missing/invalid type');
  }
  final rawId = decoded['id'];
  final String? id = switch (rawId) {
    null => null,
    String s when s.length <= 128 => s,
    int i => '$i',
    _ => throw const SsapParseException('invalid id'),
  };
  final rawPayload = decoded['payload'];
  final Map<String, Object?> payload = switch (rawPayload) {
    null => const {},
    Map<String, Object?> m => m,
    _ => throw const SsapParseException('payload is not an object'),
  };
  final err = decoded['error'];
  if (err != null && err is! String) throw const SsapParseException('invalid error field');
  return SsapMessage(type: type, id: id, payload: payload, error: err as String?);
}

final class SsapParseException implements Exception {
  const SsapParseException(this.reason);
  final String reason;
  @override
  String toString() => 'SsapParseException: $reason';
}

/// Maps a device error frame onto the core error taxonomy.
DeviceError deviceErrorFrom(SsapMessage m) => switch (m.errorCode) {
  401 || 403 => AuthorizationFailure(m.errorText),
  404 => DeviceRejected(m.errorText),
  _ => DeviceRejected(m.errorText),
};

/// True when the error means "this TV does not offer this endpoint/permission".
bool isCapabilityRejection(SsapMessage m) => m.errorCode == 404 || m.errorCode == 401;

String encodeSsap({required String type, required String id, String? uri, Map<String, Object?>? payload}) =>
    jsonEncode({'type': type, 'id': id, 'uri': ?uri, 'payload': ?payload});
