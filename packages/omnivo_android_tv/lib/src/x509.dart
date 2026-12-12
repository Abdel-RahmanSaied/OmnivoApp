/// Minimal, bounded DER / X.509 support for the Android TV client identity.
///
/// Only what the protocol needs:
/// * build a self-signed RSA-2048 certificate (profile copied from
///   androidtvremote2 `certificate_generator.py`: CN + SAN DNS name,
///   BasicConstraints CA:true pathlen 0, SHA256withRSA, 10 years);
/// * read the RSA modulus/exponent and subject attributes from a peer
///   certificate (DER from `SecureSocket.peerCertificate`).
///
/// The reader never trusts lengths: every read is bounds-checked and the
/// nesting depth is limited. Any malformed input throws [FormatException].
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Largest certificate the reader accepts (real TV certificates are ~1 KiB).
const int maxCertificateDerBytes = 16 * 1024;

// ------------------------------------------------------------------ writer --

Uint8List _len(int n) {
  if (n < 0x80) return Uint8List.fromList([n]);
  final bytes = <int>[];
  var v = n;
  while (v > 0) {
    bytes.insert(0, v & 0xff);
    v >>= 8;
  }
  return Uint8List.fromList([0x80 | bytes.length, ...bytes]);
}

Uint8List derTlv(int tag, List<int> value) {
  final b = BytesBuilder(copy: false)
    ..addByte(tag)
    ..add(_len(value.length))
    ..add(value);
  return b.takeBytes();
}

Uint8List derSeq(List<List<int>> items) => derTlv(0x30, [for (final i in items) ...i]);
Uint8List derSet(List<List<int>> items) => derTlv(0x31, [for (final i in items) ...i]);

/// Minimal big-endian unsigned magnitude (no sign byte). Zero → empty.
Uint8List unsignedBytes(BigInt v) {
  if (v.isNegative) throw ArgumentError('negative');
  if (v == BigInt.zero) return Uint8List(0);
  final hex = v.toRadixString(16);
  final padded = hex.length.isOdd ? '0$hex' : hex;
  return Uint8List.fromList([
    for (var i = 0; i < padded.length; i += 2) int.parse(padded.substring(i, i + 2), radix: 16),
  ]);
}

Uint8List derInt(BigInt v) {
  var b = unsignedBytes(v);
  if (b.isEmpty) b = Uint8List.fromList([0]);
  if (b[0] & 0x80 != 0) b = Uint8List.fromList([0, ...b]);
  return derTlv(0x02, b);
}

Uint8List derOid(String dotted) {
  final parts = dotted.split('.').map(int.parse).toList();
  final out = <int>[parts[0] * 40 + parts[1]];
  for (final p in parts.skip(2)) {
    final chunk = <int>[p & 0x7f];
    var v = p >> 7;
    while (v > 0) {
      chunk.insert(0, 0x80 | (v & 0x7f));
      v >>= 7;
    }
    out.addAll(chunk);
  }
  return derTlv(0x06, out);
}

Uint8List derUtf8(String s) => derTlv(0x0c, utf8.encode(s));
Uint8List derNull() => Uint8List.fromList([0x05, 0x00]);
Uint8List derBitString(List<int> bytes) => derTlv(0x03, [0, ...bytes]);
Uint8List derOctets(List<int> bytes) => derTlv(0x04, bytes);

Uint8List _derTime(DateTime t) {
  final u = t.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  final body = '${two(u.month)}${two(u.day)}${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
  // RFC 5280: UTCTime through 2049, GeneralizedTime from 2050.
  return u.year < 2050
      ? derTlv(0x17, ascii.encode('${two(u.year % 100)}$body'))
      : derTlv(0x18, ascii.encode('${u.year.toString().padLeft(4, '0')}$body'));
}

const _oidRsaEncryption = '1.2.840.113549.1.1.1';
const _oidSha256WithRsa = '1.2.840.113549.1.1.11';
const _oidCommonName = '2.5.4.3';
const _oidDnQualifier = '2.5.4.46';
const _oidBasicConstraints = '2.5.29.19';
const _oidSubjectAltName = '2.5.29.17';

String pemEncode(String label, List<int> der) {
  final b64 = base64.encode(der);
  final lines = [for (var i = 0; i < b64.length; i += 64) b64.substring(i, min(i + 64, b64.length))];
  return '-----BEGIN $label-----\n${lines.join('\n')}\n-----END $label-----\n';
}

/// Decodes the first PEM block with [label]; null when absent/corrupt.
Uint8List? pemDecode(String pem, String label) {
  final m = RegExp('-----BEGIN $label-----([A-Za-z0-9+/=\\s]+)-----END $label-----').firstMatch(pem);
  if (m == null) return null;
  try {
    return base64.decode(m.group(1)!.replaceAll(RegExp(r'\s'), ''));
  } on FormatException {
    return null;
  }
}

/// A client (or test server) identity: certificate + private key, PEM.
final class TlsIdentity {
  const TlsIdentity({required this.certificatePem, required this.privateKeyPem});

  final String certificatePem;

  /// SECRET. Never logged, never shown.
  final String privateKeyPem;

  Uint8List get certificateDer => pemDecode(certificatePem, 'CERTIFICATE')!;

  @override
  String toString() => 'TlsIdentity(<redacted>)';
}

SecureRandom _secureRandom() {
  final seed = Random.secure();
  return FortunaRandom()..seed(KeyParameter(Uint8List.fromList(List.generate(32, (_) => seed.nextInt(256)))));
}

/// Generates an RSA-[bits] key and a self-signed certificate for [commonName].
/// CPU-heavy (seconds for 2048 bits on a phone): call once per install and
/// persist the result.
TlsIdentity generateSelfSignedIdentity({
  String commonName = 'atvremote',
  int bits = 2048,
  DateTime? now,
  Duration validity = const Duration(days: 3650),
}) {
  final gen = RSAKeyGenerator()
    ..init(ParametersWithRandom(RSAKeyGeneratorParameters(BigInt.from(65537), bits, 64), _secureRandom()));
  final pair = gen.generateKeyPair();
  final pub = pair.publicKey;
  final priv = pair.privateKey;

  final start = (now ?? DateTime.now()).toUtc();
  final name = derSeq([
    derSet([
      derSeq([derOid(_oidCommonName), derUtf8(commonName)]),
    ]),
  ]);
  final spki = derSeq([
    derSeq([derOid(_oidRsaEncryption), derNull()]),
    derBitString(derSeq([derInt(pub.modulus!), derInt(pub.exponent!)])),
  ]);
  final sigAlg = derSeq([derOid(_oidSha256WithRsa), derNull()]);
  final serial =
      BigInt.parse(
        List.generate(16, (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0')).join(),
        radix: 16,
      ) |
      BigInt.one;
  final extensions = derTlv(0xa3, [
    ...derSeq([
      derSeq([
        derOid(_oidBasicConstraints),
        derOctets(
          derSeq([
            derTlv(0x01, [0xff]),
            derInt(BigInt.zero),
          ]),
        ),
      ]),
      derSeq([
        derOid(_oidSubjectAltName),
        derOctets(derSeq([derTlv(0x82, ascii.encode(commonName))])),
      ]),
    ]),
  ]);
  final tbs = derSeq([
    derTlv(0xa0, derInt(BigInt.two)), // v3
    derInt(serial),
    sigAlg,
    name,
    derSeq([_derTime(start.subtract(const Duration(days: 1))), _derTime(start.add(validity))]),
    name,
    spki,
    extensions,
  ]);
  final signer = RSASigner(SHA256Digest(), '0609608648016503040201')
    ..init(true, PrivateKeyParameter<RSAPrivateKey>(priv));
  final sig = signer.generateSignature(tbs);
  final cert = derSeq([tbs, sigAlg, derBitString(sig.bytes)]);

  final p = priv.p!, q = priv.q!, d = priv.privateExponent!;
  final pkcs1 = derSeq([
    derInt(BigInt.zero),
    derInt(pub.modulus!),
    derInt(pub.exponent!),
    derInt(d),
    derInt(p),
    derInt(q),
    derInt(d % (p - BigInt.one)),
    derInt(d % (q - BigInt.one)),
    derInt(q.modInverse(p)),
  ]);
  return TlsIdentity(
    certificatePem: pemEncode('CERTIFICATE', cert),
    privateKeyPem: pemEncode('RSA PRIVATE KEY', pkcs1),
  );
}

// ------------------------------------------------------------------ reader --

final class _Der {
  _Der(this.bytes, this.start, this.end);
  final Uint8List bytes;
  final int start;
  final int end;
}

final class _Tlv {
  _Tlv(this.tag, this.valueStart, this.valueEnd, this.bytes);
  final int tag;
  final int valueStart;
  final int valueEnd;
  final Uint8List bytes;
  Uint8List get value => Uint8List.sublistView(bytes, valueStart, valueEnd);
  _Der get inner => _Der(bytes, valueStart, valueEnd);
}

/// Reads consecutive TLVs within [d]. Throws [FormatException] on overflow.
List<_Tlv> _children(_Der d, {int maxChildren = 64}) {
  final out = <_Tlv>[];
  var i = d.start;
  while (i < d.end) {
    if (out.length >= maxChildren) throw const FormatException('DER: too many elements');
    if (i + 2 > d.end) throw const FormatException('DER: truncated header');
    final tag = d.bytes[i++];
    if (tag & 0x1f == 0x1f) throw const FormatException('DER: high tag numbers unsupported');
    var len = d.bytes[i++];
    if (len & 0x80 != 0) {
      final n = len & 0x7f;
      if (n == 0 || n > 3) throw const FormatException('DER: unsupported length');
      if (i + n > d.end) throw const FormatException('DER: truncated length');
      len = 0;
      for (var k = 0; k < n; k++) {
        len = (len << 8) | d.bytes[i++];
      }
    }
    if (len > d.end - i) throw const FormatException('DER: length exceeds container');
    out.add(_Tlv(tag, i, i + len, d.bytes));
    i += len;
  }
  return out;
}

_Tlv _expect(_Tlv t, int tag) {
  if (t.tag != tag) throw FormatException('DER: expected tag 0x${tag.toRadixString(16)}');
  return t;
}

BigInt _bigUnsigned(Uint8List b) {
  var v = BigInt.zero;
  for (final x in b) {
    v = (v << 8) | BigInt.from(x);
  }
  return v;
}

/// RSA public key and subject of a peer certificate.
final class PeerCertificateInfo {
  const PeerCertificateInfo({required this.modulus, required this.exponent, this.commonName, this.dnQualifier});
  final BigInt modulus;
  final BigInt exponent;
  final String? commonName;
  final String? dnQualifier;
}

/// Parses an X.509 certificate (DER) far enough to get the RSA key and the
/// subject CN / dnQualifier. Throws [FormatException] for anything else
/// (including non-RSA keys, which the pairing secret cannot use).
PeerCertificateInfo parseCertificate(Uint8List der) {
  if (der.isEmpty || der.length > maxCertificateDerBytes) throw const FormatException('Certificate size');
  final top = _children(_Der(der, 0, der.length), maxChildren: 1);
  if (top.length != 1) throw const FormatException('DER: trailing data');
  final cert = _children(_expect(top.single, 0x30).inner);
  if (cert.length != 3) throw const FormatException('X.509: bad Certificate');
  final tbs = _children(_expect(cert[0], 0x30).inner);
  var k = 0;
  if (tbs.isNotEmpty && tbs[0].tag == 0xa0) k++; // version
  // serial, signature, issuer, validity, subject, spki
  if (tbs.length < k + 6) throw const FormatException('X.509: bad TBSCertificate');
  final subject = _expect(tbs[k + 4], 0x30);
  final spki = _children(_expect(tbs[k + 5], 0x30).inner);
  if (spki.length != 2) throw const FormatException('X.509: bad SPKI');
  final alg = _children(_expect(spki[0], 0x30).inner);
  if (alg.isEmpty || _expect(alg[0], 0x06).value.length != 9) throw const FormatException('X.509: not RSA');
  if (!_bytesEq(alg[0].value, derOid(_oidRsaEncryption).sublist(2))) throw const FormatException('X.509: not RSA');
  final bits = _expect(spki[1], 0x03).value;
  if (bits.isEmpty || bits[0] != 0) throw const FormatException('X.509: bad BIT STRING');
  final keySeq = _children(_Der(bits, 1, bits.length), maxChildren: 1);
  final key = _children(_expect(keySeq.single, 0x30).inner);
  if (key.length != 2) throw const FormatException('X.509: bad RSAPublicKey');
  final n = _bigUnsigned(_expect(key[0], 0x02).value);
  final e = _bigUnsigned(_expect(key[1], 0x02).value);
  if (n.bitLength < 512 || n.bitLength > 8192 || e <= BigInt.one) throw const FormatException('X.509: bad RSA key');

  String? cn;
  String? dnq;
  for (final rdn in _children(subject.inner)) {
    for (final atv in _children(_expect(rdn, 0x31).inner)) {
      final parts = _children(_expect(atv, 0x30).inner);
      if (parts.length != 2 || parts[0].tag != 0x06) continue;
      final oid = parts[0].value;
      final str = parts[1].value.length > 256 ? null : utf8.decode(parts[1].value, allowMalformed: true);
      if (_bytesEq(oid, derOid(_oidCommonName).sublist(2))) cn ??= str;
      if (_bytesEq(oid, derOid(_oidDnQualifier).sublist(2))) dnq ??= str;
    }
  }
  return PeerCertificateInfo(modulus: n, exponent: e, commonName: cn, dnQualifier: dnq);
}

/// RSA modulus/exponent from a PEM certificate (our own client cert).
PeerCertificateInfo parseCertificatePem(String pem) {
  final der = pemDecode(pem, 'CERTIFICATE');
  if (der == null) throw const FormatException('PEM: no CERTIFICATE block');
  return parseCertificate(der);
}

bool _bytesEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Name and MAC from an Android TV server certificate subject, following
/// androidtvremote2 `_parse_name_and_mac` (e.g. NVIDIA SHIELD
/// `CN=atvremote/darcy/darcy/SHIELD Android TV/XX:XX:XX:XX:XX:XX`).
/// Returns a normalized MAC only when the last CN segment is a valid MAC.
({String? name, String? mac}) parseAndroidTvSubject(PeerCertificateInfo info) {
  final cn = info.commonName ?? '';
  final cnParts = cn.split('/');
  final dnq = info.dnQualifier ?? '';
  String? name;
  if (dnq.isNotEmpty) {
    name = dnq.split('/').last;
  } else if (cnParts.length > 1) {
    name = cnParts[cnParts.length - 2];
  }
  return (name: name == null || name.isEmpty ? null : name, mac: normalizeMac(cnParts.last));
}

/// `aa:bb:cc:dd:ee:ff` lower-case, or null. Accepts `:` or `-` separators or
/// none. Rejects all-zero / broadcast addresses.
String? normalizeMac(String? raw) {
  if (raw == null) return null;
  final hex = raw.trim().toLowerCase().replaceAll(RegExp('[:-]'), '');
  if (!RegExp(r'^[0-9a-f]{12}$').hasMatch(hex)) return null;
  if (hex == '000000000000' || hex == 'ffffffffffff') return null;
  return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
}

/// Lower-case hex SHA-256.
String sha256Hex(List<int> data) {
  final d = SHA256Digest().process(Uint8List.fromList(data));
  return [for (final b in d) b.toRadixString(16).padLeft(2, '0')].join();
}
