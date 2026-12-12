/// Narrowly scoped TLS trust for LG webOS SSAP (`wss://<tv>:3001`).
///
/// Why this exists: LG TVs present a certificate chained to LG's private
/// "LG webOS TV Root CA", with CN "LGE TV SSG" (not the IP). System
/// validation therefore always fails. Third-party evidence and our own probe
/// (serial 2001, notBefore 2018 on a 2024 TV) indicate this leaf is shared
/// across TVs, so pinning proves "same LG certificate as at pairing", not
/// "this exact TV". Device identity is additionally bound via the SSAP hello
/// deviceUUID (see LgWebOsConnection). See docs/engineering/SECURITY-NOTES.md.
///
/// Policy (per connection, never global):
/// * only the exact host:port being connected to is eligible;
/// * with a pin: accept iff SHA-256(leaf DER) equals the pin;
/// * without a pin (first contact / pairing): accept, record the fingerprint,
///   and the caller persists it with the credentials (trust on first use).
/// There is no plaintext fallback.
library;

import 'dart:io';

import 'package:crypto/crypto.dart';

String certificateSha256(X509Certificate cert) =>
    sha256.convert(cert.der).bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(':');

final class LgTlsTrust {
  LgTlsTrust({required this.host, required this.port, this.pinnedSha256});

  final String host;
  final int port;

  /// Lower-case, colon-separated hex SHA-256 of the leaf DER.
  final String? pinnedSha256;

  /// Fingerprint seen during the last handshake, if any.
  String? observedSha256;

  /// Set when a certificate was refused because of a pin mismatch.
  bool pinMismatch = false;

  bool evaluate(X509Certificate cert, String host, int port) {
    if (host != this.host || port != this.port) return false;
    final fp = certificateSha256(cert);
    observedSha256 = fp;
    final pin = pinnedSha256;
    if (pin == null) return true;
    final ok = pin.toLowerCase() == fp;
    if (!ok) pinMismatch = true;
    return ok;
  }

  /// A fresh client whose trust applies only to this connection.
  HttpClient createClient({Duration connectTimeout = const Duration(seconds: 5)}) {
    // No system roots: every certificate, even a publicly valid one, goes
    // through [evaluate], so pinning and TOFU recording always apply.
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = connectTimeout
      ..findProxy = ((_) => 'DIRECT')
      ..userAgent = 'Omnivo/0.1';
    client.badCertificateCallback = evaluate;
    return client;
  }
}
