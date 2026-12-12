/// WebSocket transport for the Samsung remote channel. Abstracted so tests
/// can inject sockets; the default implementation uses dart:io.
library;

import 'dart:async';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';

import 'tls_trust.dart';

/// Wraps a typed [DeviceError] for internal control flow. Never escapes the
/// public `DeviceConnection` API.
final class SamsungDeviceException implements Exception {
  const SamsungDeviceException(this.error);
  final DeviceError error;
  @override
  String toString() => 'SamsungDeviceException($error)';
}

abstract interface class SamsungSocket {
  /// Inbound frames (`String` for text, `List<int>` for binary).
  Stream<Object?> get frames;
  void send(String text);
  Future<void> close();
}

/// [trust] is non-null exactly when [uri] is `wss`. Implementations must
/// throw [SamsungDeviceException] with a message that never contains [uri]
/// (its query may carry the token).
typedef SamsungSocketFactory = Future<SamsungSocket> Function(Uri uri, SamsungTlsTrust? trust, Duration timeout);

final class IoSamsungSocket implements SamsungSocket {
  IoSamsungSocket._(this._ws, this._client);

  final WebSocket _ws;
  final HttpClient _client;

  static Future<SamsungSocket> connect(Uri uri, SamsungTlsTrust? trust, Duration timeout) async {
    final secure = uri.scheme == 'wss';
    if (!secure && uri.scheme != 'ws') {
      throw const SamsungDeviceException(ProtocolFailure('Unsupported scheme'));
    }
    if (secure != (trust != null)) {
      throw const SamsungDeviceException(ProtocolFailure('TLS trust must be scoped to wss connections'));
    }
    if (!secure && uri.queryParameters.containsKey('token')) {
      throw const SamsungDeviceException(ProtocolFailure('Refusing to send a token over plaintext'));
    }
    final client =
        trust?.createClient(connectTimeout: timeout) ??
        (HttpClient()
          ..connectionTimeout = timeout
          ..findProxy = ((_) => 'DIRECT'));
    // Fixed messages only: dart:io exception texts may echo the URL (token).
    try {
      final ws = await WebSocket.connect(
        uri.toString(),
        customClient: client,
        compression: CompressionOptions.compressionOff, // no inflate bombs
      ).timeout(timeout);
      ws.pingInterval = const Duration(seconds: 15);
      return IoSamsungSocket._(ws, client);
    } on TimeoutException {
      client.close(force: true);
      throw SamsungDeviceException(TimeoutFailure('Connect timed out', timeout: timeout));
    } on HandshakeException {
      client.close(force: true);
      if (trust?.pinMismatch ?? false) {
        throw const SamsungDeviceException(
          TrustFailure(
            'TV certificate differs from the one pinned at pairing. Connection refused and token NOT sent; '
            'forget the device and pair again if this change is expected.',
          ),
        );
      }
      throw const SamsungDeviceException(TrustFailure('TLS handshake failed'));
    } on WebSocketException {
      client.close(force: true);
      throw const SamsungDeviceException(ConnectionFailure('WebSocket upgrade refused by the TV'));
    } on SocketException {
      client.close(force: true);
      throw const SamsungDeviceException(ConnectionFailure('Could not reach the TV'));
    } on HttpException {
      client.close(force: true);
      throw const SamsungDeviceException(ConnectionFailure('Connection error during WebSocket upgrade'));
    } on Object {
      client.close(force: true);
      throw const SamsungDeviceException(ConnectionFailure('WebSocket connect failed'));
    }
  }

  @override
  Stream<Object?> get frames => _ws;

  @override
  void send(String text) {
    if (_ws.readyState != WebSocket.open) throw const SamsungDeviceException(NotConnectedFailure());
    try {
      _ws.add(text);
    } on StateError {
      throw const SamsungDeviceException(NotConnectedFailure());
    }
  }

  @override
  Future<void> close() async {
    try {
      await _ws.close(WebSocketStatus.normalClosure).timeout(const Duration(seconds: 2));
    } on Object {
      // best effort
    }
    _client.close(force: true);
  }
}
