/// Android `KeyEvent` key codes used by Omnivo, and the command → key map.
///
/// Values are Android's public `KeyEvent.KEYCODE_*` constants
/// (https://developer.android.com/reference/android/view/KeyEvent), as
/// mirrored by `RemoteKeyCode` in remotemessage.proto.
library;

import 'package:omnivo_core/omnivo_core.dart';

abstract final class AndroidKey {
  static const home = 3;
  static const back = 4;
  static const dpadUp = 19;
  static const dpadDown = 20;
  static const dpadLeft = 21;
  static const dpadRight = 22;
  static const dpadCenter = 23;
  static const volumeUp = 24;
  static const volumeDown = 25;
  static const power = 26;
  static const enter = 66;
  static const del = 67;
  static const menu = 82;
  static const mediaPlayPause = 85;
  static const mediaStop = 86;
  static const mediaRewind = 89;
  static const mediaFastForward = 90;
  static const mediaPlay = 126;
  static const mediaPause = 127;
  static const volumeMute = 164;
  static const channelUp = 166;
  static const channelDown = 167;
  static const tvInput = 178;
}

const Map<NavigationKey, int> navigationKeyCodes = {
  NavigationKey.up: AndroidKey.dpadUp,
  NavigationKey.down: AndroidKey.dpadDown,
  NavigationKey.left: AndroidKey.dpadLeft,
  NavigationKey.right: AndroidKey.dpadRight,
  NavigationKey.ok: AndroidKey.dpadCenter,
  NavigationKey.back: AndroidKey.back,
  NavigationKey.home: AndroidKey.home,
  NavigationKey.menu: AndroidKey.menu,
};

const Map<MediaAction, int> mediaKeyCodes = {
  MediaAction.play: AndroidKey.mediaPlay,
  MediaAction.pause: AndroidKey.mediaPause,
  MediaAction.playPause: AndroidKey.mediaPlayPause,
  MediaAction.stop: AndroidKey.mediaStop,
  MediaAction.rewind: AndroidKey.mediaRewind,
  MediaAction.fastForward: AndroidKey.mediaFastForward,
};

/// The single key code for commands that map 1:1 onto one key press, or
/// null for commands that are not a single key (text, app launch, …).
int? keyCodeFor(DeviceCommand c) => switch (c) {
  Navigate(:final key) => navigationKeyCodes[key],
  MediaControl(:final action) => mediaKeyCodes[action],
  VolumeStep(:final direction) => direction == StepDirection.up ? AndroidKey.volumeUp : AndroidKey.volumeDown,
  ChannelStep(:final direction) => direction == StepDirection.up ? AndroidKey.channelUp : AndroidKey.channelDown,
  ToggleMute() => AndroidKey.volumeMute,
  TogglePower() => AndroidKey.power,
  SendEnter() => AndroidKey.enter,
  _ => null,
};
