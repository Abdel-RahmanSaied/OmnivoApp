/// Samsung Tizen "remote control" WebSocket API: wire constants, outbound
/// message builders and strict inbound frame parsing.
///
/// Protocol facts (not code) come from samsungtvws (LGPL-3.0, read only)
/// and Home Assistant's `samsungtv` integration (Apache-2.0). See
/// PROTOCOL-NOTES.md for exact sources. Nothing here is physically verified.
library;

import 'dart:convert';

import 'package:omnivo_core/omnivo_core.dart';

/// Plain WebSocket + REST port (2016+). REST device info is served here.
const int samsungPlainPort = 8001;

/// TLS WebSocket port with token authentication (2018+, TokenAuthSupport).
const int samsungTlsPort = 8002;

/// Channel path of the remote-control API.
const String remoteChannelPath = '/api/v2/channels/samsung.remote.control';

/// REST device-info path.
const String deviceInfoPath = '/api/v2/';

/// Largest inbound WebSocket frame accepted (bytes / UTF-16 units). The
/// largest legitimate frame is the installed-app list (~200 B per app).
const int samsungMaxFrameLength = 256 * 1024;

/// Max apps kept from an installed-app list.
const int maxApps = 300;

/// Max characters accepted for [SendText] (SendInputString).
const int maxTextLength = 256;

/// Events that decide the channel handshake. Anything else the TV sends
/// first (status/UI notifications) is ignored until one of these arrives or
/// the handshake times out; the channel's frame, flood and malformed-frame
/// limits still apply. (Designed from the protocol's outcomes, not from a
/// curated list of noise events.)
const Set<String> handshakeOutcomeEvents = {
  SamsungEvents.channelConnect,
  SamsungEvents.channelUnauthorized,
  SamsungEvents.channelTimeOut,
  SamsungEvents.error,
};

abstract final class SamsungEvents {
  static const channelConnect = 'ms.channel.connect';
  static const channelUnauthorized = 'ms.channel.unauthorized';
  static const channelTimeOut = 'ms.channel.timeOut';
  static const error = 'ms.error';
  static const installedApps = 'ed.installedApp.get';
  static const appsLaunch = 'ed.apps.launch';
  static const imeStart = 'ms.remote.imeStart';
  static const imeEnd = 'ms.remote.imeEnd';
}

/// Key codes Omnivo sends. Every entry is sourced (see PROTOCOL-NOTES.md):
/// samsungtvws `shortcuts.py` (navigation/volume/channel/mute/power/menu/
/// home/source) and Home Assistant docs + `media_player.py` (media keys,
/// KEY_HDMI/KEY_TV sources).
abstract final class SamsungKeys {
  static const power = 'KEY_POWER';
  static const volUp = 'KEY_VOLUP';
  static const volDown = 'KEY_VOLDOWN';
  static const mute = 'KEY_MUTE';
  static const chUp = 'KEY_CHUP';
  static const chDown = 'KEY_CHDOWN';
  static const up = 'KEY_UP';
  static const down = 'KEY_DOWN';
  static const left = 'KEY_LEFT';
  static const right = 'KEY_RIGHT';
  static const enter = 'KEY_ENTER';
  static const back = 'KEY_RETURN';
  static const home = 'KEY_HOME';
  static const menu = 'KEY_MENU';
  static const play = 'KEY_PLAY';
  static const pause = 'KEY_PAUSE';
  static const stop = 'KEY_STOP';
  static const rewind = 'KEY_REWIND';
  static const fastForward = 'KEY_FF';
  static const hdmi = 'KEY_HDMI';
  static const tv = 'KEY_TV';
}

const Map<NavigationKey, String> navigationKeyCodes = {
  NavigationKey.up: SamsungKeys.up,
  NavigationKey.down: SamsungKeys.down,
  NavigationKey.left: SamsungKeys.left,
  NavigationKey.right: SamsungKeys.right,
  NavigationKey.ok: SamsungKeys.enter,
  NavigationKey.back: SamsungKeys.back,
  NavigationKey.home: SamsungKeys.home,
  NavigationKey.menu: SamsungKeys.menu,
};

/// No single sourced play/pause toggle key exists, so [MediaAction.playPause]
/// is absent on purpose.
const Map<MediaAction, String> mediaKeyCodes = {
  MediaAction.play: SamsungKeys.play,
  MediaAction.pause: SamsungKeys.pause,
  MediaAction.stop: SamsungKeys.stop,
  MediaAction.rewind: SamsungKeys.rewind,
  MediaAction.fastForward: SamsungKeys.fastForward,
};

/// Input ids accepted by [SwitchInput]: Samsung has no explicit input
/// selection over this API, only source keys (HA `SOURCES`).
const Map<String, String> sourceKeyCodes = {'TV': SamsungKeys.tv, 'HDMI': SamsungKeys.hdmi};

final RegExp _keyPattern = RegExp(r'^KEY_[A-Z0-9_]{1,32}$');

/// `ms.remote.control` / SendRemoteKey Click. `Option` is the string
/// "false" exactly as samsungtvws sends it.
String encodeKeyClick(String key) {
  if (!_keyPattern.hasMatch(key)) throw ArgumentError.value(key, 'key', 'not a KEY_* code');
  return jsonEncode({
    'method': 'ms.remote.control',
    'params': {'Cmd': 'Click', 'DataOfCmd': key, 'Option': 'false', 'TypeOfRemote': 'SendRemoteKey'},
  });
}

/// SendInputString: UTF-8 text, base64-encoded, `DataOfCmd: base64`.
String encodeInputString(String text) => jsonEncode({
  'method': 'ms.remote.control',
  'params': {'Cmd': base64.encode(utf8.encode(text)), 'DataOfCmd': 'base64', 'TypeOfRemote': 'SendInputString'},
});

/// SendInputEnd: finishes the current IME input.
String encodeInputEnd() => jsonEncode({
  'method': 'ms.remote.control',
  'params': {'TypeOfRemote': 'SendInputEnd'},
});

String encodeInstalledAppsRequest() => jsonEncode({
  'method': 'ms.channel.emit',
  'params': {'event': SamsungEvents.installedApps, 'to': 'host'},
});

/// Valid Tizen app ids: numeric store ids (`111299001912`) or reverse-DNS
/// ids (`org.tizen.browser`).
final RegExp appIdPattern = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

/// `ed.apps.launch` with `action_type: DEEP_LINK`, the launch form Home
/// Assistant's integration uses for every app. A per-app-type rule is not
/// used: it is not documented by a primary source (OPEN-ISSUES C-17).
String encodeAppLaunch(String appId) {
  if (!appIdPattern.hasMatch(appId)) throw ArgumentError.value(appId, 'appId', 'invalid app id');
  const action = 'DEEP_LINK';
  return jsonEncode({
    'method': 'ms.channel.emit',
    'params': {
      'event': SamsungEvents.appsLaunch,
      'to': 'host',
      'data': {'action_type': action, 'appId': appId, 'metaTag': ''},
    },
  });
}

/// The `name` query parameter is the base64 of the client name.
String encodeClientName(String name) => base64.encode(utf8.encode(name));

/// Tokens observed in references are short digit strings or 32 hex chars.
final RegExp _tokenPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
bool isPlausibleToken(Object? v) => v is String && _tokenPattern.hasMatch(v);

/// Builds the channel URI. [token] is only ever attached to `wss` URIs.
Uri remoteChannelUri({
  required String host,
  required int port,
  required bool secure,
  required String clientName,
  String? token,
}) {
  if (token != null && !secure) throw ArgumentError('A token is never sent over plaintext');
  if (token != null && !isPlausibleToken(token)) throw ArgumentError('Malformed token');
  return Uri(
    scheme: secure ? 'wss' : 'ws',
    host: host,
    port: port,
    path: remoteChannelPath,
    queryParameters: {'name': encodeClientName(clientName), 'token': ?token},
  );
}

/// A validated inbound frame.
final class SamsungMessage {
  const SamsungMessage(this.event, this.data, this.raw);
  final String event;

  /// `data` member (object) or empty map when absent/not an object.
  final Map<String, Object?> data;

  /// Full decoded object (never logged: may contain the token).
  final Map<String, Object?> raw;

  /// `data.token` on `ms.channel.connect`, when plausible.
  String? get token {
    final t = data['token'];
    return isPlausibleToken(t) ? t as String : null;
  }

  /// `data.message` of `ms.error` (bounded).
  String? get errorMessage {
    final m = data['message'];
    return m is String ? (m.length > 200 ? m.substring(0, 200) : m) : null;
  }
}

final class SamsungParseException implements Exception {
  const SamsungParseException(this.reason);
  final String reason;
  @override
  String toString() => 'SamsungParseException($reason)';
}

final RegExp _eventPattern = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

/// Strict parse: text frame, ≤ [maxFrameLength], JSON object with a
/// well-formed string `event`.
SamsungMessage parseSamsungFrame(Object? frame, {int maxLength = samsungMaxFrameLength}) {
  if (frame is! String) throw const SamsungParseException('non-text frame');
  if (frame.length > maxLength) throw SamsungParseException('frame too large (${frame.length} > $maxLength)');
  final Object? decoded;
  try {
    decoded = jsonDecode(frame);
  } on FormatException {
    throw const SamsungParseException('invalid JSON');
  }
  if (decoded is! Map<String, Object?>) throw const SamsungParseException('not a JSON object');
  final event = decoded['event'];
  if (event is! String || !_eventPattern.hasMatch(event)) throw const SamsungParseException('missing/invalid event');
  final data = decoded['data'];
  return SamsungMessage(event, data is Map<String, Object?> ? data : const {}, decoded);
}

/// One app from `ed.installedApp.get`.
final class SamsungApp {
  const SamsungApp(this.appId, this.name, this.appType);
  final String appId;
  final String name;
  final int? appType;
}

/// Parses `data.data[]` of `ed.installedApp.get` (HA fixture shape). Bad
/// entries are skipped; at most [maxApps] kept.
List<SamsungApp> parseInstalledApps(SamsungMessage m) {
  final list = m.data['data'];
  if (list is! List) return const [];
  final out = <SamsungApp>[];
  for (final a in list) {
    if (out.length >= maxApps) break;
    if (a is! Map) continue;
    final id = a['appId'], name = a['name'], type = a['app_type'];
    if (id is! String || !appIdPattern.hasMatch(id)) continue;
    final label = name is String && name.trim().isNotEmpty ? name.trim() : id;
    out.add(SamsungApp(id, label.length > 128 ? label.substring(0, 128) : label, type is int ? type : null));
  }
  return out;
}
