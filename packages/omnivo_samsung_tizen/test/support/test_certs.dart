/// Self-signed certificates generated at test time with `openssl` into a
/// temporary directory (deleted afterwards). No private key is committed.
library;

import 'dart:io';

final class TestCert {
  const TestCert(this.certPath, this.keyPath);
  final String certPath;
  final String keyPath;

  SecurityContext context() => SecurityContext()
    ..useCertificateChain(certPath)
    ..usePrivateKey(keyPath);
}

final class TestCerts {
  TestCerts._(this._dir, this.a, this.b);
  final Directory _dir;
  final TestCert a;
  final TestCert b;

  /// Fails loudly (never skips) if openssl is unavailable.
  static Future<TestCerts> generate() async {
    final dir = await Directory.systemTemp.createTemp('omnivo_samsung_certs_');
    Future<TestCert> one(String name) async {
      final cert = '${dir.path}/$name.cert.pem';
      final key = '${dir.path}/$name.key.pem';
      final r = await Process.run('openssl', [
        'req',
        '-x509',
        '-newkey',
        'ec',
        '-pkeyopt',
        'ec_paramgen_curve:prime256v1',
        '-nodes',
        '-keyout',
        key,
        '-out',
        cert,
        '-days',
        '2',
        '-subj',
        '/CN=mock-samsung-$name',
      ]);
      if (r.exitCode != 0) {
        throw StateError('openssl failed to generate a test certificate: ${r.stderr}');
      }
      return TestCert(cert, key);
    }

    return TestCerts._(dir, await one('a'), await one('b'));
  }

  Future<void> dispose() => _dir.delete(recursive: true);
}
