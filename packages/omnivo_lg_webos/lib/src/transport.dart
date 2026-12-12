/// WebSocket transport for SSAP. Abstracted so tests can inject failures.
library;

import 'dart:async';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';

import 'tls_trust.dart';

/// Wraps a typed [DeviceError] for internal control flow. Never escapes the
/// public `DeviceConnection` API (converted to `CommandFailed` etc.).
final class DeviceException implements Exception {
  const DeviceException(this.error);
  final DeviceError error;
  @override
  String toString() => 'DeviceException($error)';
}

abstract interface class SsapSocket {
  /// Inbound frames (`String` for text, `List<int>` for binary).
  Stream<Object?> get frames;
  void send(String text);
  Future<void> close();
}

typedef SsapSocketFactory = Future<SsapSocket> Function(Uri uri, LgTlsTrust trust, Duration timeout);

final class IoWebSocketSsapSocket implements SsapSocket {
  IoWebSocketSsapSocket._(this._ws, this._client);

  final WebSocket _ws;
  final HttpClient _client;

  /// Connects with [trust] scoped to this socket only. Only `wss` is allowed.
  static Future<SsapSocket> connect(Uri uri, LgTlsTrust trust, Duration timeout) async {
    if (uri.scheme != 'wss') {
      throw DeviceException(ProtocolFailure('Refusing non-TLS scheme "${uri.scheme}"'));
    }
    final client = trust.createClient(connectTimeout: timeout);
    try {
      final ws = await WebSocket.connect(uri.toString(), customClient: client).timeout(timeout);
      ws.pingInterval = const Duration(seconds: 15);
      return IoWebSocketSsapSocket._(ws, client);
    } on TimeoutException {
      client.close(force: true);
      throw DeviceException(TimeoutFailure('Connect timed out', timeout: timeout));
    } on HandshakeException catch (_) {
      client.close(force: true);
      if (trust.pinMismatch) {
        throw const DeviceException(
          TrustFailure(
            'TV certificate differs from the one pinned at pairing. Connection refused; '
            'forget the device and pair again if this change is expected.',
          ),
        );
      }
      throw const DeviceException(TrustFailure('TLS handshake failed'));
    } on WebSocketException catch (e) {
      client.close(force: true);
      throw DeviceException(ConnectionFailure('WebSocket upgrade failed: ${e.message}'));
    } on SocketException catch (e) {
      client.close(force: true);
      throw DeviceException(ConnectionFailure('Socket error: ${e.osError?.message ?? e.message}'));
    } on HttpException catch (e) {
      client.close(force: true);
      throw DeviceException(ConnectionFailure('Connection error: ${e.message}'));
    }
  }

  @override
  Stream<Object?> get frames => _ws;

  @override
  void send(String text) {
    if (_ws.readyState != WebSocket.open) {
      throw const DeviceException(NotConnectedFailure());
    }
    _ws.add(text);
  }

  @override
  Future<void> close() async {
    try {
      await _ws.close(WebSocketStatus.normalClosure).timeout(const Duration(seconds: 2));
    } catch (_) {
      // best effort
    }
    _client.close(force: true);
  }
}
