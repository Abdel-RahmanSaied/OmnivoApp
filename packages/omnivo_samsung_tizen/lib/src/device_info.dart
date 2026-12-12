/// REST device information (`GET http://<tv>:8001/api/v2/`), untrusted and
/// bounded. Used for identification (probeHost), generation selection,
/// power state and the Wake-on-LAN MAC.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';

import 'protocol.dart';

/// Largest device-info body accepted (real replies are ~1–2 KiB).
const int maxDeviceInfoBytes = 32 * 1024;

/// Firmware generations (see PROTOCOL-NOTES.md, generation matrix).
enum SamsungGeneration {
  /// 2016–2017 Tizen: `ws://:8001`, Allow prompt, no token.
  tizenPlain,

  /// 2018+ Tizen (`TokenAuthSupport: "true"`): `wss://:8002` + token.
  tizenToken,

  /// 2014–2015 H/J series: encrypted PIN pairing on port 8000. Unsupported.
  encryptedHJ,
}

/// Maps the REST `PowerState` string onto [PowerState]. Only "on" (HA
/// bridge.py) and "standby" (Samsung developer forum report) are known.
PowerState? mapSamsungPowerState(String? raw) => switch (raw?.toLowerCase()) {
  'on' => PowerState.on,
  'standby' => PowerState.standby,
  _ => null,
};

final RegExp _uuidPattern = RegExp(r'^[A-Za-z0-9-]{1,64}$');

/// Normalizes `uuid:be95…` → `be95…` (lower case). Null when malformed.
String? normalizeSamsungDeviceId(Object? raw) {
  if (raw is! String) return null;
  final v = raw.startsWith('uuid:') ? raw.substring(5) : raw;
  return _uuidPattern.hasMatch(v) ? v.toLowerCase() : null;
}

/// Normalizes a MAC; null for malformed (e.g. `aa:ee:tt:hh:ee:rr`),
/// all-zero or broadcast addresses.
String? normalizeSamsungMac(Object? input) {
  if (input is! String) return null;
  final hex = input.trim().replaceAll(RegExp('[:-]'), '').toLowerCase();
  if (!RegExp(r'^[0-9a-f]{12}$').hasMatch(hex)) return null;
  if (hex == '000000000000' || hex == 'ffffffffffff') return null;
  return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
}

/// Validated subset of the REST device info. MAC is kept only for
/// Wake-on-LAN and never logged.
final class SamsungDeviceInfo {
  const SamsungDeviceInfo({
    required this.deviceId,
    this.name,
    this.modelName,
    this.modelCode,
    this.os,
    this.powerStateRaw,
    this.tokenAuthSupport = false,
    this.frameTv = false,
    this.wifiMac,
    this.networkType,
    this.apiVersion,
  });

  /// IP-independent id from `device.duid` / `device.id` / `id`.
  final String deviceId;
  final String? name;

  /// e.g. `UE43LS003`.
  final String? modelName;

  /// e.g. `17_KANTM_UHD` (first two digits are the model year).
  final String? modelCode;
  final String? os;
  final String? powerStateRaw;
  final bool tokenAuthSupport;
  final bool frameTv;
  final String? wifiMac;
  final String? networkType;
  final String? apiVersion;

  PowerState? get power => mapSamsungPowerState(powerStateRaw);

  /// Model year from [modelCode] (`17_…` → 2017), when present.
  int? get modelYear {
    final m = RegExp(r'^(\d{2})_').firstMatch(modelCode ?? '');
    return m == null ? null : 2000 + int.parse(m.group(1)!);
  }

  /// Transport choice is driven by TokenAuthSupport, never by year. H/J
  /// detection mirrors HA bridge.py `model_requires_encryption`
  /// (`modelName[4] in ("H", "J")`), applied only without token support.
  SamsungGeneration get generation {
    if (tokenAuthSupport) return SamsungGeneration.tizenToken;
    final m = modelName;
    if (m != null && m.length > 4 && (m[4] == 'H' || m[4] == 'J')) return SamsungGeneration.encryptedHJ;
    return SamsungGeneration.tizenPlain;
  }

  /// Non-sensitive key/values for diagnostics (no MAC, no IP).
  Map<String, String> get diagnostics => {
    'deviceId': deviceId,
    'modelCode': ?modelCode,
    'os': ?os,
    'powerState': ?powerStateRaw,
    'tokenAuthSupport': '$tokenAuthSupport',
    'frameTv': '$frameTv',
    'networkType': ?networkType,
    'apiVersion': ?apiVersion,
    'generation': generation.name,
    if (modelYear != null) 'modelYear': '$modelYear',
  };
}

String? _s(Object? v, [int max = 128]) {
  if (v is! String) return null;
  final t = v.trim();
  if (t.isEmpty) return null;
  return t.length > max ? t.substring(0, max) : t;
}

/// Parses a REST device-info body. Returns null unless it is a JSON object
/// with a `device` object, a Samsung SmartTV type and a valid id.
SamsungDeviceInfo? parseSamsungDeviceInfo(String body) {
  if (body.length > maxDeviceInfoBytes) return null;
  final Object? j;
  try {
    j = jsonDecode(body);
  } on FormatException {
    return null;
  }
  if (j is! Map<String, Object?>) return null;
  final d = j['device'];
  if (d is! Map<String, Object?>) return null;
  final type = _s(d['type']) ?? _s(j['type']);
  if (type == null || !type.toLowerCase().contains('samsung')) return null;
  final id =
      normalizeSamsungDeviceId(d['duid']) ?? normalizeSamsungDeviceId(d['id']) ?? normalizeSamsungDeviceId(j['id']);
  if (id == null) return null;
  return SamsungDeviceInfo(
    deviceId: id,
    name: _s(d['name']) ?? _s(j['name']),
    modelName: _s(d['modelName'], 32),
    modelCode: _s(d['model'], 64),
    os: _s(d['OS'], 32),
    powerStateRaw: _s(d['PowerState'], 32),
    tokenAuthSupport: d['TokenAuthSupport'] == 'true',
    frameTv: d['FrameTVSupport'] == 'true',
    wifiMac: normalizeSamsungMac(d['wifiMac']),
    networkType: _s(d['networkType'], 32),
    apiVersion: _s(j['version'], 32),
  );
}

/// Fetches the raw device-info body. Injectable for tests. Must honour
/// [timeout], return null on any failure and never follow redirects.
typedef DeviceInfoFetcher = Future<String?> Function(Uri uri, Duration timeout);

/// Default fetcher: plain HTTP GET, no redirects, byte-limited, whole-request
/// deadline.
Future<String?> fetchDeviceInfoBody(Uri uri, Duration timeout) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..userAgent = 'Omnivo/0.1'
    ..findProxy = ((_) => 'DIRECT'); // LAN only: never via a proxy
  Future<String?> run() async {
    final req = await client.getUrl(uri);
    req.followRedirects = false;
    final res = await req.close();
    if (res.statusCode != 200) {
      await res.drain<void>().catchError((_) {});
      return null;
    }
    final declared = res.contentLength;
    if (declared > maxDeviceInfoBytes) return null;
    final bytes = <int>[];
    await for (final chunk in res) {
      bytes.addAll(chunk);
      if (bytes.length > maxDeviceInfoBytes) return null;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  try {
    return await run().timeout(timeout);
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// GETs and parses device info from `http://<address>:<port>/api/v2/`.
Future<SamsungDeviceInfo?> loadSamsungDeviceInfo(
  String address, {
  required int port,
  required Duration timeout,
  DeviceInfoFetcher fetcher = fetchDeviceInfoBody,
  CancellationToken? cancel,
}) async {
  if (cancel?.isCancelled ?? false) return null;
  final uri = Uri(scheme: 'http', host: address, port: port, path: deviceInfoPath);
  final body = await Future.any<String?>([
    fetcher(uri, timeout).catchError((Object _) => null),
    Future<String?>.delayed(timeout + const Duration(milliseconds: 200), () => null),
    if (cancel != null) cancel.whenCancelled.then((_) => null),
  ]);
  if (body == null || (cancel?.isCancelled ?? false)) return null;
  return parseSamsungDeviceInfo(body);
}
