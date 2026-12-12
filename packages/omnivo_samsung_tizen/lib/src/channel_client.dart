/// Event client over a [SamsungSocket]: strict parsing, bounded frames,
/// malformed-frame and flood limits. The Samsung channel has no request ids,
/// so replies are matched by event name.
library;

import 'dart:async';

import 'package:omnivo_core/omnivo_core.dart';

import 'protocol.dart';
import 'transport.dart';

final class SamsungChannelClient {
  SamsungChannelClient(
    this._socket, {
    this._log,
    this.maxFrameLength = samsungMaxFrameLength,
    this.maxMalformedFrames = 20,
    this.floodMaxFrames = 200,
    this.floodWindow = const Duration(seconds: 1),
  }) {
    _sub = _socket.frames.listen(_onFrame, onError: _onError, onDone: _onDone, cancelOnError: false);
  }

  final SamsungSocket _socket;
  final DiagnosticLog? _log;
  final int maxFrameLength;

  /// After this many malformed frames the session is closed as hostile.
  final int maxMalformedFrames;

  /// More than [floodMaxFrames] frames inside one [floodWindow] closes the
  /// session (CPU/log flood guard).
  final int floodMaxFrames;
  final Duration floodWindow;

  late final StreamSubscription<Object?> _sub;
  final _messages = StreamController<SamsungMessage>.broadcast(sync: true);
  final Completer<DeviceError?> _closed = Completer();
  int _malformed = 0;
  int _windowCount = 0;
  DateTime _windowStart = DateTime.now();

  Stream<SamsungMessage> get messages => _messages.stream;

  bool get isClosed => _closed.isCompleted;

  /// Completes when the socket closes; value is the reason (null = clean).
  Future<DeviceError?> get done => _closed.future;

  void _onFrame(Object? frame) {
    if (isClosed) return;
    final now = DateTime.now();
    if (now.difference(_windowStart) > floodWindow) {
      _windowStart = now;
      _windowCount = 0;
    }
    if (++_windowCount > floodMaxFrames) {
      _log?.warning('samsung', 'Frame flood from TV; closing session');
      _shutdown(const ProtocolFailure('Too many frames from the TV'));
      return;
    }
    final SamsungMessage m;
    try {
      m = parseSamsungFrame(frame, maxLength: maxFrameLength);
    } on SamsungParseException catch (e) {
      _malformed++;
      _log?.warning('samsung', 'Dropped malformed frame: ${e.reason}');
      if (_malformed >= maxMalformedFrames) _shutdown(const ProtocolFailure('Too many malformed frames'));
      return;
    }
    _messages.add(m);
  }

  void _onError(Object _) => _shutdown(const ConnectionFailure('Socket error'));

  void _onDone() => _shutdown(const ConnectionFailure('Connection closed by the TV'));

  void _shutdown(DeviceError? reason) {
    if (_closed.isCompleted) return;
    _closed.complete(reason);
    _sub.cancel();
    _messages.close();
    _socket.close();
  }

  Future<void> close() async => _shutdown(null);

  void send(String text) {
    if (isClosed) throw const SamsungDeviceException(NotConnectedFailure());
    _socket.send(text);
  }

  /// Waits for the first message matching [test]. Throws
  /// [SamsungDeviceException] on timeout, cancellation or connection loss.
  Future<SamsungMessage> waitFor(bool Function(SamsungMessage) test, Duration timeout, {CancellationToken? cancel}) {
    final c = Completer<SamsungMessage>();
    late final StreamSubscription<SamsungMessage> sub;
    Timer? timer;
    void fail(DeviceError e) {
      if (c.isCompleted) return;
      timer?.cancel();
      sub.cancel();
      c.completeError(SamsungDeviceException(e));
    }

    sub = messages.listen((m) {
      if (c.isCompleted || !test(m)) return;
      timer?.cancel();
      sub.cancel();
      c.complete(m);
    });
    timer = Timer(timeout, () => fail(TimeoutFailure('No reply from the TV', timeout: timeout)));
    done.then((reason) => fail(reason ?? const NotConnectedFailure('Connection closed')));
    cancel?.whenCancelled.then((_) => fail(const CancelledFailure()));
    if (isClosed) fail(const NotConnectedFailure('Connection closed'));
    return c.future;
  }
}
