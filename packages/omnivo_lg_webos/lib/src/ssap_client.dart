/// SSAP request/response client over an [SsapSocket].
library;

import 'dart:async';

import 'package:omnivo_core/omnivo_core.dart';

import 'ssap_message.dart';
import 'transport.dart';

final class SsapClient {
  SsapClient(
    this._socket, {
    this.requestTimeout = const Duration(seconds: 10),
    DiagnosticLog? log,
    this.maxMalformedFrames = 20,
  }) : _log = log {
    _sub = _socket.frames.listen(_onFrame, onError: _onSocketError, onDone: _onDone, cancelOnError: false);
  }

  final SsapSocket _socket;
  final Duration requestTimeout;
  final DiagnosticLog? _log;

  /// After this many malformed frames the session is considered hostile and
  /// closed (prevents log flooding / CPU burn).
  final int maxMalformedFrames;

  late final StreamSubscription<Object?> _sub;
  final Map<String, void Function(SsapMessage)> _handlers = {};
  final Map<String, void Function(DeviceError)> _failures = {};
  final Completer<DeviceError?> _closed = Completer();
  int _nextId = 0;
  int _malformed = 0;

  bool get isClosed => _closed.isCompleted;

  /// Completes when the socket closes; value is the reason (null = clean).
  Future<DeviceError?> get done => _closed.future;

  String _id(String prefix) => '${prefix}_${_nextId++}';

  void _onFrame(Object? frame) {
    final SsapMessage m;
    try {
      m = parseSsapMessage(frame);
    } on SsapParseException catch (e) {
      _malformed++;
      _log?.warning('ssap', 'Dropped malformed frame: ${e.reason}');
      if (_malformed >= maxMalformedFrames) {
        _shutdown(const ProtocolFailure('Too many malformed frames'));
      }
      return;
    }
    // Physically observed (LG OLED55B46LA, 2026-12-09): the TV answers
    // `hello` WITHOUT echoing the request id. Route it to the pending hello.
    final id = m.id ?? (m.type == 'hello' ? _pendingHelloId : null);
    final h = id == null ? null : _handlers[id];
    if (h == null) {
      _log?.debug('ssap', 'Unsolicited ${m.type} (id=$id) ignored');
      return;
    }
    h(m);
  }

  void _onSocketError(Object e) {
    _shutdown(ConnectionFailure('Socket error: ${e.runtimeType}'));
  }

  void _onDone() => _shutdown(const ConnectionFailure('Connection closed by device'));

  void _shutdown(DeviceError? reason) {
    if (_closed.isCompleted) return;
    _closed.complete(reason);
    final fails = Map.of(_failures);
    _handlers.clear();
    _failures.clear();
    for (final f in fails.values) {
      f(reason ?? const NotConnectedFailure('Connection closed'));
    }
    _sub.cancel();
    _socket.close();
  }

  Future<void> close() async => _shutdown(null);

  void _send(String text) {
    if (isClosed) throw const DeviceException(NotConnectedFailure());
    _socket.send(text);
  }

  /// Sends one message and resolves with the first reply for its id.
  /// Throws [DeviceException] on timeout or connection loss. A device-side
  /// error is returned as a message with [SsapMessage.isError].
  Future<SsapMessage> _single(String type, {String? uri, Map<String, Object?>? payload, Duration? timeout}) {
    final id = _id(type);
    final c = Completer<SsapMessage>();
    void cleanup() {
      _handlers.remove(id);
      _failures.remove(id);
    }

    _handlers[id] = (m) {
      cleanup();
      if (!c.isCompleted) c.complete(m);
    };
    _failures[id] = (e) {
      cleanup();
      if (!c.isCompleted) c.completeError(DeviceException(e));
    };
    try {
      _send(encodeSsap(type: type, id: id, uri: uri, payload: payload));
    } on DeviceException {
      cleanup();
      rethrow;
    }
    final t = timeout ?? requestTimeout;
    return c.future.timeout(
      t,
      onTimeout: () {
        cleanup();
        throw DeviceException(TimeoutFailure('No reply to ${uri ?? type}', timeout: t));
      },
    );
  }

  String? _pendingHelloId;

  Future<SsapMessage> hello() {
    final f = _single('hello', payload: const {});
    _pendingHelloId = 'hello_${_nextId - 1}';
    return f.whenComplete(() => _pendingHelloId = null);
  }

  /// `ssap://` request. [uri] may omit the scheme.
  Future<SsapMessage> request(String uri, {Map<String, Object?>? payload, Duration? timeout}) => _single(
    'request',
    uri: uri.startsWith('ssap://') ? uri : 'ssap://$uri',
    payload: payload ?? const {},
    timeout: timeout,
  );

  /// Subscribes; the stream emits every message for the subscription until
  /// cancelled (which sends `unsubscribe`) or the connection closes.
  Stream<SsapMessage> subscribe(String uri, {Map<String, Object?>? payload}) {
    final id = _id('sub');
    final full = uri.startsWith('ssap://') ? uri : 'ssap://$uri';
    late StreamController<SsapMessage> ctrl;
    ctrl = StreamController<SsapMessage>(
      onListen: () {
        _handlers[id] = ctrl.add;
        _failures[id] = (e) {
          ctrl.addError(DeviceException(e));
          ctrl.close();
        };
        try {
          _send(encodeSsap(type: 'subscribe', id: id, uri: full, payload: payload ?? const {}));
        } on DeviceException catch (e) {
          ctrl.addError(e);
          ctrl.close();
        }
      },
      onCancel: () {
        _handlers.remove(id);
        _failures.remove(id);
        if (!isClosed) {
          try {
            _send(encodeSsap(type: 'unsubscribe', id: id, uri: full, payload: const {}));
          } on DeviceException {
            // closed meanwhile
          }
        }
      },
    );
    return ctrl.stream;
  }

  /// Sends `register` and streams every reply for it (prompt, registered,
  /// error). The caller drives the pairing state machine and cancels.
  Stream<SsapMessage> register(Map<String, Object?> payload) {
    final id = _id('register');
    late StreamController<SsapMessage> ctrl;
    ctrl = StreamController<SsapMessage>(
      onListen: () {
        _handlers[id] = ctrl.add;
        _failures[id] = (e) {
          ctrl.addError(DeviceException(e));
          ctrl.close();
        };
        try {
          _send(encodeSsap(type: 'register', id: id, payload: payload));
        } on DeviceException catch (e) {
          ctrl.addError(e);
          ctrl.close();
        }
      },
      onCancel: () {
        _handlers.remove(id);
        _failures.remove(id);
      },
    );
    return ctrl.stream;
  }
}
