/// Credential storage for the Android TV adapter (CredentialStore only).
///
/// Keys (all namespaced `omnivo.android-tv.`):
/// * `omnivo.android-tv.client-identity` — the per-install client
///   certificate + RSA private key (PEM). The key is a SECRET: never logged,
///   never shown, never sent anywhere except as TLS client authentication.
///   Shared by every Android TV this install pairs with (as the Google TV
///   app and androidtvremote2 do).
/// * `omnivo.android-tv.device.<localId>` — per-device pin (SHA-256 of the
///   TV's TLS leaf certificate seen at pairing, enforced on both ports). Not
///   secret, but integrity-relevant; isolated per device.
library;

import 'dart:async';
import 'dart:convert';

import 'package:omnivo_core/omnivo_core.dart';

import 'x509.dart';

/// Produces a fresh client identity. Injectable so tests can reuse one
/// pre-generated key instead of paying RSA key generation per test.
typedef IdentityGenerator = Future<TlsIdentity> Function();

Future<TlsIdentity> defaultIdentityGenerator() async => generateSelfSignedIdentity();

final class AndroidTvDeviceRecord {
  const AndroidTvDeviceRecord({required this.pairingPin, this.name});

  /// SHA-256 (hex) of the TV certificate seen on the pairing port — the
  /// certificate whose RSA key is bound into the pairing secret. Enforced on
  /// the pairing and the remote port alike.
  final String pairingPin;

  /// Name derived from the certificate subject (non-secret, display only).
  final String? name;

  String encode() => jsonEncode({'v': 1, 'pair': pairingPin, 'name': ?name});

  static final _hex64 = RegExp(r'^[0-9a-f]{64}$');

  /// Null for anything corrupt or from an unknown schema version.
  static AndroidTvDeviceRecord? decode(String? raw) {
    if (raw == null || raw.length > 2048) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map<String, Object?> || m['v'] != 1) return null;
      final pair = m['pair'], name = m['name'];
      if (pair is! String || !_hex64.hasMatch(pair)) return null;
      return AndroidTvDeviceRecord(pairingPin: pair, name: name is String && name.length <= 128 ? name : null);
    } on FormatException {
      return null;
    }
  }
}

final class AndroidTvCredentials {
  AndroidTvCredentials(this._store, {IdentityGenerator? generator})
    : _generator = generator ?? defaultIdentityGenerator;

  final CredentialStore _store;
  final IdentityGenerator _generator;
  Future<TlsIdentity>? _ensuring;

  static const clientIdentityKey = 'omnivo.android-tv.client-identity';
  static final _localIdPattern = RegExp(r'^[A-Za-z0-9._:\-\[\]%]{1,160}$');

  static String deviceKey(String localId) {
    if (!_localIdPattern.hasMatch(localId)) throw ArgumentError('Unsafe device id for a storage key');
    return 'omnivo.android-tv.device.$localId';
  }

  /// The stored client identity, or null (never generates).
  Future<TlsIdentity?> loadClientIdentity() async {
    final raw = await _store.read(clientIdentityKey);
    if (raw == null || raw.length > 16 * 1024) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map<String, Object?> || m['v'] != 1) return null;
      final cert = m['cert'], key = m['key'];
      if (cert is! String || key is! String) return null;
      if (pemDecode(cert, 'CERTIFICATE') == null || pemDecode(key, 'RSA PRIVATE KEY') == null) return null;
      parseCertificatePem(cert); // must carry an RSA key
      return TlsIdentity(certificatePem: cert, privateKeyPem: key);
    } on FormatException {
      return null;
    }
  }

  /// Returns the install's client identity, generating and persisting it on
  /// first use. Single-flight: concurrent callers share one generation, so
  /// two connections can never persist two different certificates.
  Future<TlsIdentity> ensureClientIdentity() {
    return _ensuring ??= () async {
      try {
        final existing = await loadClientIdentity();
        if (existing != null) return existing;
        final id = await _generator();
        await _store.write(clientIdentityKey, jsonEncode({'v': 1, 'cert': id.certificatePem, 'key': id.privateKeyPem}));
        return id;
      } finally {
        _ensuring = null;
      }
    }();
  }

  Future<AndroidTvDeviceRecord?> loadDevice(String localId) async =>
      AndroidTvDeviceRecord.decode(await _store.read(deviceKey(localId)));

  Future<void> saveDevice(String localId, AndroidTvDeviceRecord r) => _store.write(deviceKey(localId), r.encode());

  Future<void> deleteDevice(String localId) => _store.delete(deviceKey(localId));
}
