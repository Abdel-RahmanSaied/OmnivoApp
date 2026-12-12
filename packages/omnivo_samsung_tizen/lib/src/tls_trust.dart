/// Per-connection TLS trust for `wss://<tv>:8002` (2018+ token API).
///
/// Samsung TVs present a self-signed certificate (references disable
/// verification entirely: samsungtvws `CERT_NONE`). Omnivo instead pins the
/// leaf certificate per TV, trust-on-first-use, scoped to one connection —
/// never a global bypass:
/// * only the exact host:port being connected to is eligible;
/// * system roots are NOT trusted, so every certificate goes through
///   [SamsungTlsTrust.evaluate] (a publicly valid certificate cannot bypass
///   the pin);
/// * with a pin: accept iff the leaf DER bytes equal the pin;
/// * without a pin (pairing): accept and record the DER, which the caller
///   persists with the token.
/// The pin is the full DER (no hashing dependency needed). There is no
/// plaintext fallback for a TV paired over TLS.
library;

import 'dart:io';
import 'dart:typed_data';

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

final class SamsungTlsTrust {
  SamsungTlsTrust({required this.host, required this.port, this.pinnedDer});

  final String host;
  final int port;

  /// Leaf certificate DER pinned at pairing; null on first contact.
  final Uint8List? pinnedDer;

  /// Leaf DER seen during the last handshake.
  Uint8List? observedDer;

  /// Set when a certificate was refused because it differs from the pin.
  bool pinMismatch = false;

  bool evaluate(X509Certificate cert, String host, int port) {
    if (host != this.host || port != this.port) return false;
    final der = cert.der;
    observedDer = der;
    final pin = pinnedDer;
    if (pin == null) return true;
    final ok = _bytesEqual(pin, der);
    if (!ok) pinMismatch = true;
    return ok;
  }

  /// A fresh client whose trust applies only to this connection.
  HttpClient createClient({Duration connectTimeout = const Duration(seconds: 5)}) {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = connectTimeout
      ..userAgent = 'Omnivo/0.1'
      ..findProxy = ((_) => 'DIRECT'); // LAN only: never via a proxy
    client.badCertificateCallback = evaluate;
    return client;
  }
}
