/// Manufacturer-neutral device commands.
library;

import 'capability.dart';

/// Base of all commands. Every command declares the capability it needs, and
/// whether re-sending it is safe ([idempotent]). The core never retries
/// commands automatically; [idempotent] documents what a caller *may* do.
sealed class DeviceCommand {
  const DeviceCommand();

  DeviceCapability get requiredCapability;

  /// True when sending twice has the same effect as sending once.
  bool get idempotent;

  /// True for commands that visibly disrupt the user (power, input change).
  /// Diagnostic tooling asks for confirmation before sending these.
  bool get disruptive => false;

  /// Stable name for logs (never includes user-entered payloads).
  String get name;
}

final class PowerOff extends DeviceCommand {
  const PowerOff();
  @override
  DeviceCapability get requiredCapability => DeviceCapability.powerOff;
  @override
  bool get idempotent => true;
  @override
  bool get disruptive => true;
  @override
  String get name => 'powerOff';
}

final class PowerOn extends DeviceCommand {
  const PowerOn();
  @override
  DeviceCapability get requiredCapability => DeviceCapability.powerOn;
  @override
  bool get idempotent => true;
  @override
  bool get disruptive => true;
  @override
  String get name => 'powerOn';
}

enum StepDirection { up, down }

final class VolumeStep extends DeviceCommand {
  const VolumeStep(this.direction);
  final StepDirection direction;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.volumeStep;
  @override
  bool get idempotent => false;
  @override
  String get name => 'volume.${direction.name}';
}

final class SetVolume extends DeviceCommand {
  SetVolume(this.level) {
    if (level < 0 || level > 100) {
      throw RangeError.range(level, 0, 100, 'level');
    }
  }
  final int level;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.volumeSet;
  @override
  bool get idempotent => true;
  @override
  String get name => 'volume.set';
}

final class SetMute extends DeviceCommand {
  const SetMute(this.muted);
  final bool muted;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.mute;
  @override
  bool get idempotent => true;
  @override
  String get name => muted ? 'mute.on' : 'mute.off';
}

final class ChannelStep extends DeviceCommand {
  const ChannelStep(this.direction);
  final StepDirection direction;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.channelStep;
  @override
  bool get idempotent => false;
  @override
  String get name => 'channel.${direction.name}';
}

enum NavigationKey { up, down, left, right, ok, back, home, menu }

final class Navigate extends DeviceCommand {
  const Navigate(this.key);
  final NavigationKey key;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.navigation;
  @override
  bool get idempotent => false;
  @override
  String get name => 'nav.${key.name}';
}

enum MediaAction {
  play,
  pause,
  stop,
  rewind,
  fastForward,

  /// Single play/pause key (toggle). Not idempotent.
  playPause,
}

final class MediaControl extends DeviceCommand {
  const MediaControl(this.action);
  final MediaAction action;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.mediaPlayback;
  @override
  bool get idempotent => action == MediaAction.play || action == MediaAction.pause || action == MediaAction.stop;
  @override
  String get name => 'media.${action.name}';
}

final class LaunchApp extends DeviceCommand {
  const LaunchApp(this.appId);
  final String appId;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.appLaunch;
  @override
  bool get idempotent => true;
  @override
  String get name => 'app.launch';
}

final class SwitchInput extends DeviceCommand {
  const SwitchInput(this.inputId);
  final String inputId;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.inputSwitch;
  @override
  bool get idempotent => true;
  @override
  bool get disruptive => true;
  @override
  String get name => 'input.switch';
}

/// Inserts text into the focused on-screen text field.
final class SendText extends DeviceCommand {
  const SendText(this.text);
  final String text;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.textInput;
  @override
  bool get idempotent => false;
  @override
  String get name => 'text.insert'; // text itself is never logged
}

final class SendEnter extends DeviceCommand {
  const SendEnter();
  @override
  DeviceCapability get requiredCapability => DeviceCapability.textInput;
  @override
  bool get idempotent => false;
  @override
  String get name => 'text.enter';
}

final class PointerMove extends DeviceCommand {
  const PointerMove(this.dx, this.dy);
  final int dx;
  final int dy;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.pointer;
  @override
  bool get idempotent => false;
  @override
  String get name => 'pointer.move';
}

final class PointerClick extends DeviceCommand {
  const PointerClick();
  @override
  DeviceCapability get requiredCapability => DeviceCapability.pointer;
  @override
  bool get idempotent => false;
  @override
  String get name => 'pointer.click';
}

final class PointerScroll extends DeviceCommand {
  const PointerScroll(this.dx, this.dy);
  final int dx;
  final int dy;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.pointer;
  @override
  bool get idempotent => false;
  @override
  String get name => 'pointer.scroll';
}

/// Re-reads device information/state (volume, inputs, apps…).
final class RefreshState extends DeviceCommand {
  const RefreshState();
  @override
  DeviceCapability get requiredCapability => DeviceCapability.deviceInfo;
  @override
  bool get idempotent => true;
  @override
  String get name => 'state.refresh';
}

/// Flips power (on ↔ standby) with a single key. Not idempotent: the caller
/// cannot know the resulting state unless the device reports it.
final class TogglePower extends DeviceCommand {
  const TogglePower();
  @override
  DeviceCapability get requiredCapability => DeviceCapability.powerToggle;
  @override
  bool get idempotent => false;
  @override
  bool get disruptive => true;
  @override
  String get name => 'power.toggle';
}

/// Flips mute. Not idempotent.
final class ToggleMute extends DeviceCommand {
  const ToggleMute();
  @override
  DeviceCapability get requiredCapability => DeviceCapability.muteToggle;
  @override
  bool get idempotent => false;
  @override
  String get name => 'mute.toggle';
}

/// Deletes [count] characters before the cursor in the focused text field.
final class DeleteText extends DeviceCommand {
  DeleteText([this.count = 1]) {
    if (count < 1 || count > 256) throw RangeError.range(count, 1, 256, 'count');
  }
  final int count;
  @override
  DeviceCapability get requiredCapability => DeviceCapability.textDelete;
  @override
  bool get idempotent => false;
  @override
  String get name => 'text.delete';
}
