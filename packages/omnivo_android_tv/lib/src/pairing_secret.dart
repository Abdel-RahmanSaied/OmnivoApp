/// Pairing secret computation (polo HEXADECIMAL encoding, 6 symbols).
///
/// From androidtvremote2 `pairing.py` `async_finish_pairing` (and Google's
/// google-tv-pairing-protocol `PoloChallengeResponse`):
///
///     secret = SHA-256(client_modulus ‖ client_exponent ‖
///                      server_modulus ‖ server_exponent ‖ bytes(code[2:]))
///
/// where each integer is its minimal big-endian magnitude (no sign byte),
/// and the first secret byte must equal `int(code[0:2], 16)`. That check
/// lets the client reject a mistyped code without sending anything.
library;

import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

import 'x509.dart';

final class RsaPublicNumbers {
  const RsaPublicNumbers(this.modulus, this.exponent);
  final BigInt modulus;
  final BigInt exponent;
}

final _hex6 = RegExp(r'^[0-9A-F]{6}$');

/// Computes the 32-byte secret for [code] (6 hex characters, any case).
/// Returns null when the code is malformed or fails the local check byte —
/// i.e. it cannot be the code shown on the TV.
Uint8List? pairingSecretFor({
  required RsaPublicNumbers client,
  required RsaPublicNumbers server,
  required String code,
}) {
  final c = code.trim().toUpperCase();
  if (!_hex6.hasMatch(c)) return null;
  final nonce = Uint8List.fromList([for (var i = 2; i < 6; i += 2) int.parse(c.substring(i, i + 2), radix: 16)]);
  final d = SHA256Digest();
  for (final part in [
    unsignedBytes(client.modulus),
    unsignedBytes(client.exponent),
    unsignedBytes(server.modulus),
    unsignedBytes(server.exponent),
    nonce,
  ]) {
    d.update(part, 0, part.length);
  }
  final out = Uint8List(32);
  d.doFinal(out, 0);
  return out[0] == int.parse(c.substring(0, 2), radix: 16) ? out : null;
}
