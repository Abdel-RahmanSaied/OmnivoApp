/// Redaction and sanitized diagnostic logging.
library;

import 'dart:collection';
import 'dart:convert';

/// Removes secrets from text before it reaches any log or UI.
///
/// Redacts values of sensitive JSON-ish keys (quoted or unquoted, any case,
/// `-`/`_` variants) and long opaque tokens. Redaction is applied on write,
/// so the log buffer itself never holds a secret.
final class Redactor {
  const Redactor({this.extraSensitiveKeys = const []});

  /// Keys whose values are always replaced.
  static const sensitiveKeys = [
    'client-key',
    'client_key',
    'clientkey',
    'pairingkey',
    'pairing-key',
    'pin',
    'password',
    'token',
    'secret',
    'signature',
    'authorization',
  ];

  final List<String> extraSensitiveKeys;

  static const replacement = '«redacted»';

  RegExp _keyPattern(String key) {
    final k = RegExp.escape(key).replaceAll(r'\-', '[-_]?').replaceAll('_', '[-_]?');
    // "key": "value" | 'key': 'value' | key=value | key: value
    return RegExp('(["\']?$k["\']?\\s*[:=]\\s*)("([^"\\\\]|\\\\.)*"|\'[^\']*\'|[^\\s,}\\]&]+)', caseSensitive: false);
  }

  /// Opaque tokens of 24+ hex/base64 chars (client keys are 32 hex chars).
  static final _opaqueToken = RegExp(r'(?<![A-Za-z0-9+/=_-])[A-Fa-f0-9]{24,}(?![A-Za-z0-9])');

  /// Any 32+ char run of [A-Za-z0-9_] (non-hex keys). Excludes '-' so UUIDs
  /// and colon-separated fingerprints stay readable in diagnostics.
  static final _longToken = RegExp(r'(?<![A-Za-z0-9_])[A-Za-z0-9_]{32,}(?![A-Za-z0-9_])');

  String redact(String input) {
    var out = input;
    for (final key in [...sensitiveKeys, ...extraSensitiveKeys]) {
      out = out.replaceAllMapped(_keyPattern(key), (m) => '${m[1]}"$replacement"');
    }
    return out.replaceAll(_opaqueToken, replacement).replaceAll(_longToken, replacement);
  }

  /// Redacts a decoded JSON structure (returns a deep copy).
  Object? redactJson(Object? value) {
    final keys = {
      ...sensitiveKeys,
      ...extraSensitiveKeys,
    }.map((k) => k.replaceAll(RegExp('[-_]'), '').toLowerCase()).toSet();
    Object? walk(Object? v) {
      if (v is Map) {
        return {
          for (final e in v.entries)
            e.key: keys.contains('${e.key}'.replaceAll(RegExp('[-_]'), '').toLowerCase()) ? replacement : walk(e.value),
        };
      }
      if (v is List) return [for (final x in v) walk(x)];
      if (v is String) return redact(v);
      return v;
    }

    return walk(value);
  }

  String redactJsonString(String json) {
    try {
      return jsonEncode(redactJson(jsonDecode(json)));
    } on FormatException {
      return redact(json);
    }
  }
}

enum LogLevel { debug, info, warning, error }

final class LogEntry {
  const LogEntry(this.time, this.level, this.source, this.message);
  final DateTime time;
  final LogLevel level;
  final String source;
  final String message;

  @override
  String toString() => '${time.toIso8601String()} ${level.name.toUpperCase()} [$source] $message';
}

/// Bounded in-memory log. Every message is redacted and truncated on write.
/// Nothing is persisted or transmitted.
final class DiagnosticLog {
  DiagnosticLog({this.capacity = 500, this.maxMessageLength = 2000, Redactor? redactor})
    : _redactor = redactor ?? const Redactor();

  final int capacity;
  final int maxMessageLength;
  final Redactor _redactor;
  final Queue<LogEntry> _entries = Queue();
  final List<void Function(LogEntry)> _listeners = [];

  List<LogEntry> get entries => List.unmodifiable(_entries);

  void addListener(void Function(LogEntry) l) => _listeners.add(l);
  void removeListener(void Function(LogEntry) l) => _listeners.remove(l);

  void log(LogLevel level, String source, String message) {
    var clean = _redactor.redact(message);
    if (clean.length > maxMessageLength) {
      clean = '${clean.substring(0, maxMessageLength)}… (${clean.length - maxMessageLength} chars truncated)';
    }
    final entry = LogEntry(DateTime.now(), level, source, clean);
    _entries.addLast(entry);
    while (_entries.length > capacity) {
      _entries.removeFirst();
    }
    for (final l in List.of(_listeners)) {
      l(entry);
    }
  }

  void debug(String source, String m) => log(LogLevel.debug, source, m);
  void info(String source, String m) => log(LogLevel.info, source, m);
  void warning(String source, String m) => log(LogLevel.warning, source, m);
  void error(String source, String m) => log(LogLevel.error, source, m);

  void clear() => _entries.clear();
}
