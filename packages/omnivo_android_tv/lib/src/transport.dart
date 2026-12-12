/// TLS transport for the Android TV ports (6466 remote, 6467 pairing).
///
/// Trust policy (per connection, never global — no `HttpOverrides`, no
/// process-wide callback): the TV's certificate is self-signed, so system
/// validation never applies (`SecurityContext(withTrustedRoots: false)`) and
/// every handshake goes through [AtvTlsTrust.evaluate]:
/// * only the exact address:port being connected to is eligible;
/// * with a pin: accept iff SHA-256(leaf DER) equals the pin;
/// * without a pin (probe / first pairing): accept and record the
///   fingerprint (trust on first use); the caller persists it.
/// There is no plaintext fallback.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:omnivo_core/omnivo_core.dart';

import 'x509.dart';

/// Wraps a typed [DeviceError] for internal control flow. Never escapes the
/// public `DeviceConnection` API.
final class AtvException implements Exception {
  const AtvException(this.error, {this.handshakeRejected = false});
  final DeviceError error;

  /// The TLS handshake failed for a reason other than our pin (typically the
  /// TV refusing our client certificate).
  final bool handshakeRejected;
  @override
  String toString() => 'AtvException($error)';
}

final class AtvTlsTrust {
  AtvTlsTrust({required this.address, required this.port, this.pinnedSha256, this.observeOnly = false});

  final InternetAddress address;
  final int port;

  /// Lower-case hex SHA-256 of the expected leaf DER, or null (TOFU).
  final String? pinnedSha256;

  /// Probe mode: record the certificate, then refuse the handshake so no
  /// session is established and no client credential is ever sent.
  final bool observeOnly;

  /// Leaf certificate observed during the handshake (DER), if any.
  Uint8List? observedDer;
  String? observedSha256;

  /// Set when a certificate was refused because of a pin mismatch.
  bool pinMismatch = false;

  bool evaluate(X509Certificate cert) {
    final der = cert.der;
    observedDer = der;
    final fp = sha256Hex(der);
    observedSha256 = fp;
    if (observeOnly) return false;
    final pin = pinnedSha256;
    if (pin == null) return true;
    if (pin != fp) {
      pinMismatch = true;
      return false;
    }
    return true;
  }
}

/// One TLS byte stream to the TV.
abstract interface class AtvSocket {
  Stream<Uint8List> get input;

  /// Leaf certificate the TV presented (DER).
  Uint8List? get peerCertificateDer;
  void add(List<int> bytes);
  Future<void> close();
}

/// Everything needed to open one TLS connection.
final class AtvEndpoint {
  const AtvEndpoint({required this.trust, required this.timeout, this.clientIdentity});
  final AtvTlsTrust trust;
  final Duration timeout;

  /// Client certificate + key; null for the unauthenticated probe.
  final TlsIdentity? clientIdentity;

  InternetAddress get address => trust.address;
  int get port => trust.port;
}

typedef AtvSocketFactory = Future<AtvSocket> Function(AtvEndpoint endpoint);

final class IoAtvSocket implements AtvSocket {
  IoAtvSocket._(this._s) : peerCertificateDer = _s.peerCertificate?.der {
    // Write-side errors surface on `done`; read-side errors (reported to the
    // channel) carry the same information. Never leave them unhandled.
    _s.done.then<void>((_) {}, onError: (Object _) {});
  }

  final SecureSocket _s;
  @override
  final Uint8List? peerCertificateDer;

  /// Opens a TLS connection with [AtvEndpoint.trust] scoped to this socket.
  static Future<AtvSocket> connect(AtvEndpoint ep) async {
    final ctx = SecurityContext(withTrustedRoots: false);
    final id = ep.clientIdentity;
    if (id != null) {
      ctx
        ..useCertificateChainBytes(id.certificatePem.codeUnits)
        ..usePrivateKeyBytes(id.privateKeyPem.codeUnits);
    }
    final trust = ep.trust;
    try {
      final s = await SecureSocket.connect(
        ep.address,
        ep.port,
        context: ctx,
        timeout: ep.timeout,
        onBadCertificate: trust.evaluate,
      ).timeout(ep.timeout);
      // Defence in depth: re-check the leaf actually used for the session.
      final der = s.peerCertificate?.der;
      if (der == null || (trust.pinnedSha256 != null && sha256Hex(der) != trust.pinnedSha256)) {
        s.destroy();
        trust.pinMismatch = der != null;
        throw const AtvException(TrustFailure('TV certificate could not be verified'));
      }
      if (trust.observedSha256 == null) {
        trust.observedDer = der;
        trust.observedSha256 = sha256Hex(der);
      }
      return IoAtvSocket._(s);
    } on AtvException {
      rethrow;
    } on TimeoutException {
      throw AtvException(TimeoutFailure('Connect timed out', timeout: ep.timeout));
    } on HandshakeException {
      if (trust.pinMismatch) throw const AtvException(TrustFailure(_pinMismatchMessage));
      throw const AtvException(ConnectionFailure('TLS handshake refused by the TV'), handshakeRejected: true);
    } on SocketException catch (e) {
      throw AtvException(ConnectionFailure('Socket error: ${e.osError?.message ?? e.message}'));
    } on TlsException catch (e) {
      throw AtvException(ConnectionFailure('TLS error: ${e.type}'), handshakeRejected: true);
    }
  }

  @override
  Stream<Uint8List> get input => _s;

  @override
  void add(List<int> bytes) => _s.add(bytes);

  @override
  Future<void> close() async {
    try {
      await _s.close().timeout(const Duration(seconds: 2));
    } on Object {
      // best effort
    }
    _s.destroy();
  }
}

const _pinMismatchMessage =
    'TV certificate differs from the one pinned at pairing. Connection refused; '
    'forget the device and pair again if this change is expected.';

/// Sanitized pin mismatch error shared by every path.
const pinMismatchFailure = TrustFailure(_pinMismatchMessage);
