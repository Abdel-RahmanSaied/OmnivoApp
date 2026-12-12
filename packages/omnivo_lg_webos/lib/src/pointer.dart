/// LG pointer/input socket: navigation buttons, pointer move/click/scroll.
library;

import 'dart:async';

import 'package:omnivo_core/omnivo_core.dart';

import 'ssap_message.dart';
import 'tls_trust.dart';
import 'transport.dart';

/// Validates the socketPath returned by
/// `ssap://com.webos.service.networkinput/getPointerInputSocket`. The TV
/// chooses this URL, so it is untrusted: it must be `wss` on the very same
/// host and port as the paired main connection.
Uri? validatePointerSocketPath(Object? socketPath, {required String host, required int port}) {
  if (socketPath is! String || socketPath.length > 512) return null;
  final uri = Uri.tryParse(socketPath);
  if (uri == null || uri.scheme != 'wss') return null;
  final h = uri.host.toLowerCase();
  if (h != host.toLowerCase() || uri.port != port) return null;
  if (uri.userInfo.isNotEmpty || uri.hasFragment) return null;
  return uri;
}

/// Button names accepted by the pointer socket (subset used by Omnivo).
const navigationButtonNames = {
  NavigationKey.up: 'UP',
  NavigationKey.down: 'DOWN',
  NavigationKey.left: 'LEFT',
  NavigationKey.right: 'RIGHT',
  NavigationKey.ok: 'ENTER',
  NavigationKey.back: 'BACK',
  NavigationKey.home: 'HOME',
  NavigationKey.menu: 'MENU', // source: aiowebostv button list (not physically verified)
};

String buttonFrame(String name) {
  if (!RegExp(r'^[A-Z0-9_]{1,32}$').hasMatch(name)) {
    throw ArgumentError.value(name, 'name', 'invalid button name');
  }
  return 'type:button\nname:$name\n\n';
}

int _clampDelta(int v) => v.clamp(-500, 500);

String moveFrame(int dx, int dy) => 'type:move\ndx:${_clampDelta(dx)}\ndy:${_clampDelta(dy)}\ndown:0\n\n';
String scrollFrame(int dx, int dy) => 'type:scroll\ndx:${_clampDelta(dx)}\ndy:${_clampDelta(dy)}\n\n';
const String clickFrame = 'type:click\n\n';

final class PointerChannel {
  PointerChannel._(this._socket) {
    _sub = _socket.frames.listen(
      (f) {
        // The TV is not expected to send anything; oversize → close.
        if (f is String && f.length > maxPointerMessageChars) close();
      },
      onError: (_) => close(),
      onDone: () => _closed = true,
    );
  }

  static Future<PointerChannel> open(Uri uri, LgTlsTrust trust, SsapSocketFactory factory, Duration timeout) async =>
      PointerChannel._(await factory(uri, trust, timeout));

  final SsapSocket _socket;
  late final StreamSubscription<Object?> _sub;
  bool _closed = false;

  bool get isClosed => _closed;

  void send(String frame) {
    if (_closed) throw const DeviceException(NotConnectedFailure('Pointer socket closed'));
    _socket.send(frame);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sub.cancel();
    await _socket.close();
  }
}
