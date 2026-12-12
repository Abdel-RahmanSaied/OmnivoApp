/// Framed protobuf message channel over an [AtvSocket].
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:omnivo_core/omnivo_core.dart';

import 'protobuf.dart';
import 'transport.dart';

/// Decoded-message callback: return normally for handled messages; throw
/// [ProtoFormatException] for malformed ones (counted toward the limit).
typedef MessageHandler = void Function(Uint8List body);

/// Splits the socket's byte stream into messages, enforces size and
/// malformed-message limits, and reports exactly one close reason.
///
/// * A corrupt/oversize length prefix closes immediately (no resync).
/// * More than [maxMalformed] undecodable bodies close the session.
final class MessageChannel {
  MessageChannel(this._socket, {this.maxMalformed = 5, int maxMessageLength = maxMessageBytes})
    : _framer = MessageFramer(maxMessageLength: maxMessageLength);

  final AtvSocket _socket;
  final MessageFramer _framer;
  final int maxMalformed;
  int malformedCount = 0;
  StreamSubscription<Uint8List>? _sub;
  final Completer<DeviceError?> _done = Completer();
  bool _closing = false;

  /// Completes once, with null for an intentional [close] or the reason.
  Future<DeviceError?> get done => _done.future;
  bool get isClosed => _done.isCompleted;
  Uint8List? get peerCertificateDer => _socket.peerCertificateDer;

  /// Messages received before the first one ever arrived? Used to tell a
  /// silent post-handshake rejection (TLS 1.3) from a later drop.
  int received = 0;

  void listen(MessageHandler onMessage) {
    _sub = _socket.input.listen(
      (chunk) {
        if (_done.isCompleted) return;
        final List<Uint8List> bodies;
        try {
          bodies = _framer.add(chunk);
        } on ProtoFormatException {
          _fail(const ProtocolFailure('Invalid message framing from the TV'));
          return;
        }
        for (final b in bodies) {
          if (_done.isCompleted) return;
          received++;
          try {
            onMessage(b);
          } on ProtoFormatException {
            if (++malformedCount > maxMalformed) {
              _fail(const ProtocolFailure('Too many malformed messages from the TV'));
              return;
            }
          }
        }
      },
      onError: (Object e) => _fail(ConnectionFailure('Connection error: ${e.runtimeType}')),
      onDone: () => _fail(const ConnectionFailure('Connection closed by the TV')),
      cancelOnError: true,
    );
  }

  /// Sends one length-prefixed message. Throws [AtvException] when closed.
  void send(Uint8List body) {
    if (_done.isCompleted || _closing) throw const AtvException(NotConnectedFailure());
    try {
      _socket.add(MessageFramer.frame(body));
    } on Object {
      _fail(const ConnectionFailure('Write failed'));
      throw const AtvException(ConnectionFailure('Write failed'));
    }
  }

  /// Closes the channel reporting [e] as the reason (e.g. keepalive lost).
  void abort(DeviceError e) => _fail(e);

  void _fail(DeviceError e) {
    if (_done.isCompleted) return;
    _done.complete(_closing ? null : e);
    unawaited(_shutdown());
  }

  Future<void> _shutdown() async {
    await _sub?.cancel();
    await _socket.close();
  }

  Future<void> close() async {
    _closing = true;
    if (!_done.isCompleted) _done.complete(null);
    await _shutdown();
  }
}
