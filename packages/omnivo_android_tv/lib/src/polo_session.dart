/// Request/response reader for the pairing (polo) channel.
library;

import 'dart:async';
import 'dart:collection';

import 'package:omnivo_core/omnivo_core.dart';

import 'channel.dart';
import 'messages.dart';
import 'transport.dart';

/// Queues decoded polo messages so the pairing flow can await them in order.
final class PoloReader {
  PoloReader(this.channel, {this.maxQueued = 8}) {
    channel.listen((body) {
      final m = PoloMessage.decode(body); // ProtoFormatException → counted
      if (_queue.length >= maxQueued) {
        channel.abort(const ProtocolFailure('TV sent unexpected pairing messages'));
        return;
      }
      _queue.add(m);
      _wake();
    });
    channel.done.then((_) => _wake());
  }

  final MessageChannel channel;
  final int maxQueued;
  final Queue<PoloMessage> _queue = Queue();
  Completer<void>? _waiter;

  void _wake() {
    final w = _waiter;
    _waiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  /// Next message, or [AtvException] on close / [timeout].
  Future<PoloMessage> next(Duration timeout) async {
    final sw = Stopwatch()..start();
    while (_queue.isEmpty) {
      if (channel.isClosed) {
        throw AtvException(await channel.done ?? const ConnectionFailure('Pairing connection closed'));
      }
      final left = timeout - sw.elapsed;
      if (left <= Duration.zero) throw AtvException(TimeoutFailure('TV did not answer', timeout: timeout));
      final w = _waiter ??= Completer<void>();
      await w.future.timeout(left, onTimeout: () {});
    }
    return _queue.removeFirst();
  }

  /// Awaits a message of [kind]; maps error statuses to typed failures.
  Future<PoloMessage> expect(PoloKind kind, Duration timeout) async {
    final m = await next(timeout);
    if (!m.ok) throw AtvException(poloStatusError(m.status));
    if (m.kind != kind) throw AtvException(ProtocolFailure('Unexpected pairing message (${m.kind.name})'));
    return m;
  }
}

DeviceError poloStatusError(int status) => switch (status) {
  Polo.statusBadSecret => const AuthorizationFailure('The TV rejected the pairing code'),
  Polo.statusBadConfiguration => const ProtocolFailure('The TV rejected the pairing configuration'),
  _ => DeviceRejected('The TV refused pairing (status $status)'),
};
