/// Persisted pairing record for one LG TV (stored only in a CredentialStore).
library;

import 'dart:convert';

import 'package:omnivo_core/omnivo_core.dart';

import 'manifest.dart';
import 'registration.dart';
import 'wake_on_lan.dart';

final class LgPairingRecord {
  const LgPairingRecord({
    required this.deviceUuid,
    required this.clientKey,
    required this.certSha256,
    required this.manifest,
    this.macAddresses = const [],
  });

  /// From the SSAP hello `deviceUUID`; binds the key to one TV.
  final String deviceUuid;

  /// SECRET. Never logged, never shown.
  final String clientKey;

  /// TLS leaf fingerprint observed at pairing (pin).
  final String certSha256;
  final ManifestKind manifest;

  /// For Wake-on-LAN. Device-identifying; never logged.
  final List<String> macAddresses;

  static String storageKey(String deviceUuid) => 'omnivo.lg-webos.pairing.$deviceUuid';

  LgPairingRecord copyWith({List<String>? macAddresses}) => LgPairingRecord(
    deviceUuid: deviceUuid,
    clientKey: clientKey,
    certSha256: certSha256,
    manifest: manifest,
    macAddresses: macAddresses ?? this.macAddresses,
  );

  String encode() => jsonEncode({
    'v': 1,
    'uuid': deviceUuid,
    'key': clientKey,
    'cert': certSha256,
    'manifest': manifest.name,
    'macs': macAddresses,
  });

  /// Returns null for anything corrupt or from an unknown schema version.
  static LgPairingRecord? decode(String? raw) {
    if (raw == null || raw.length > 4096) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map<String, Object?> || m['v'] != 1) return null;
      final uuid = m['uuid'], key = m['key'], cert = m['cert'], man = m['manifest'], macs = m['macs'];
      if (uuid is! String || uuid.isEmpty || !isPlausibleClientKey(key) || cert is! String) return null;
      final kind = ManifestKind.values.where((k) => k.name == man).firstOrNull;
      if (kind == null) return null;
      return LgPairingRecord(
        deviceUuid: uuid,
        clientKey: key as String,
        certSha256: cert,
        manifest: kind,
        macAddresses: [
          if (macs is List)
            for (final x in macs)
              if (x is String && normalizeMac(x) != null) normalizeMac(x)!,
        ],
      );
    } on FormatException {
      return null;
    }
  }
}

final class LgCredentialRepository {
  LgCredentialRepository(this._store);
  final CredentialStore _store;

  Future<LgPairingRecord?> load(String uuid) async =>
      LgPairingRecord.decode(await _store.read(LgPairingRecord.storageKey(uuid)));

  Future<void> save(LgPairingRecord r) => _store.write(LgPairingRecord.storageKey(r.deviceUuid), r.encode());

  Future<void> delete(String uuid) => _store.delete(LgPairingRecord.storageKey(uuid));

  // Host alias: lets a manual-IP connection (whose id carries no UUID) find
  // its pairing record before it has connected, e.g. to forget it or to send
  // Wake-on-LAN while the TV is off. Not secret; kept beside the record.
  static String hostAliasKey(String host) => 'omnivo.lg-webos.host.${host.toLowerCase()}';
  static final _uuidPattern = RegExp(r'^[a-z0-9-]{1,64}$');

  Future<String?> uuidForHost(String host) async {
    final v = await _store.read(hostAliasKey(host));
    return v != null && _uuidPattern.hasMatch(v) ? v : null;
  }

  Future<void> saveHostAlias(String host, String uuid) => _store.write(hostAliasKey(host), uuid);

  Future<void> deleteHostAlias(String host) => _store.delete(hostAliasKey(host));
}
