/// Persisted pairing record for one Samsung TV (CredentialStore only).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:omnivo_core/omnivo_core.dart';

import 'device_info.dart';
import 'protocol.dart';

final class SamsungPairingRecord {
  const SamsungPairingRecord({required this.deviceId, required this.secure, this.token, this.certDer, this.mac});

  /// REST duid; the record (and token) is bound to this TV.
  final String deviceId;

  /// True when paired over `wss://:8002`. A secure record is never used over
  /// plaintext (no downgrade).
  final bool secure;

  /// SECRET (2018+). Never logged, never in errors, never sent over ws.
  final String? token;

  /// Leaf certificate pinned at pairing (secure records only).
  final Uint8List? certDer;

  /// Wake-on-LAN MAC (device-identifying; never logged).
  final String? mac;

  static String storageKey(String deviceId) => 'omnivo.samsung-tizen.$deviceId';

  SamsungPairingRecord copyWith({String? token, String? mac}) => SamsungPairingRecord(
    deviceId: deviceId,
    secure: secure,
    token: token ?? this.token,
    certDer: certDer,
    mac: mac ?? this.mac,
  );

  String encode() => jsonEncode({
    'v': 1,
    'id': deviceId,
    'secure': secure,
    'token': ?token,
    if (certDer != null) 'cert': base64.encode(certDer!),
    'mac': ?mac,
  });

  /// Null for anything corrupt, inconsistent or of an unknown version.
  static SamsungPairingRecord? decode(String? raw) {
    if (raw == null || raw.length > 16 * 1024) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map<String, Object?> || m['v'] != 1) return null;
      final id = normalizeSamsungDeviceId(m['id']);
      final secure = m['secure'];
      final token = m['token'];
      final cert = m['cert'];
      if (id == null || secure is! bool) return null;
      if (token != null && !isPlausibleToken(token)) return null;
      Uint8List? der;
      if (cert != null) {
        if (cert is! String) return null;
        der = base64.decode(cert);
        if (der.isEmpty) return null;
      }
      // A secure record must carry its pin; a plain one has no token/pin.
      if (secure && der == null) return null;
      if (!secure && (token != null || der != null)) return null;
      return SamsungPairingRecord(
        deviceId: id,
        secure: secure,
        token: token as String?,
        certDer: der,
        mac: normalizeSamsungMac(m['mac']),
      );
    } on FormatException {
      return null;
    }
  }
}

/// Namespaced storage: `omnivo.samsung-tizen.<deviceId>` for records and
/// `omnivo.samsung-tizen.host.<host>` (non-secret id alias for offline
/// power-on / forget on manual-IP connections).
final class SamsungCredentialRepository {
  SamsungCredentialRepository(this._store);
  final CredentialStore _store;

  Future<SamsungPairingRecord?> load(String deviceId) async {
    final r = SamsungPairingRecord.decode(await _store.read(SamsungPairingRecord.storageKey(deviceId)));
    // Defence in depth: a record stored under another TV's key is ignored.
    return r != null && r.deviceId == deviceId ? r : null;
  }

  Future<void> save(SamsungPairingRecord r) => _store.write(SamsungPairingRecord.storageKey(r.deviceId), r.encode());

  Future<void> delete(String deviceId) => _store.delete(SamsungPairingRecord.storageKey(deviceId));

  static String hostAliasKey(String host) => 'omnivo.samsung-tizen.host.${host.toLowerCase()}';

  Future<String?> deviceIdForHost(String host) async => normalizeSamsungDeviceId(await _store.read(hostAliasKey(host)));

  Future<void> saveHostAlias(String host, String deviceId) => _store.write(hostAliasKey(host), deviceId);

  Future<void> deleteHostAlias(String host) => _store.delete(hostAliasKey(host));
}
