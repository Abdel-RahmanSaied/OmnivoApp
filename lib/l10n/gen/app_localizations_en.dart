// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Omnivo Diagnostics';

  @override
  String get diagnosticBanner => 'Engineering diagnostic build — not the product UI';

  @override
  String get tabDevices => 'Devices';

  @override
  String get tabDevice => 'Device';

  @override
  String get tabLogs => 'Logs';

  @override
  String get switchLanguage => 'العربية';

  @override
  String get scan => 'Scan network';

  @override
  String get scanning => 'Scanning…';

  @override
  String get stopScan => 'Stop';

  @override
  String get noDevicesFound =>
      'No devices found yet. Make sure the TV is on and on the same Wi-Fi, or enter its IP address.';

  @override
  String get manualHostLabel => 'TV IP address';

  @override
  String get manualHostHint => 'e.g. 192.168.1.20';

  @override
  String get connect => 'Connect';

  @override
  String get invalidHost => 'Enter a valid IPv4/IPv6 address or hostname';

  @override
  String get showSimulated => 'Show simulated device';

  @override
  String get simulated => 'SIMULATED';

  @override
  String get discoveryErrors => 'Discovery problems';

  @override
  String get ssdpHintIos =>
      'If scanning finds nothing on iPhone, multicast may be blocked (Apple entitlement pending). Use the IP address instead.';

  @override
  String get noDeviceSelected => 'No device selected. Pick one on the Devices tab.';

  @override
  String get connection => 'Connection';

  @override
  String get pairing => 'Pairing';

  @override
  String get reconnect => 'Reconnect';

  @override
  String get disconnect => 'Disconnect';

  @override
  String get pair => 'Pair';

  @override
  String get cancel => 'Cancel';

  @override
  String get forget => 'Forget pairing';

  @override
  String get forgetConfirm => 'Remove the stored pairing for this TV? You will need to accept a new prompt on the TV.';

  @override
  String get pairingPrompt => 'Accept the request shown on your TV within 2 minutes.';

  @override
  String get deviceInfo => 'Device information';

  @override
  String get capabilities => 'Capability inspector';

  @override
  String get remote => 'Remote control';

  @override
  String get results => 'Command results';

  @override
  String get noResults => 'No commands sent yet.';

  @override
  String get fieldModel => 'Model';

  @override
  String get fieldSoftware => 'Software';

  @override
  String get fieldPower => 'Power';

  @override
  String get fieldVolume => 'Volume';

  @override
  String get fieldMuted => 'Muted';

  @override
  String get fieldCurrentApp => 'Current app';

  @override
  String get fieldCurrentInput => 'Current input';

  @override
  String get fieldInputs => 'Inputs';

  @override
  String get fieldApps => 'Apps';

  @override
  String get unknownValue => 'unknown';

  @override
  String get yes => 'Yes';

  @override
  String get no => 'No';

  @override
  String get powerOff => 'Power off';

  @override
  String get powerOn => 'Power on';

  @override
  String get volumeUp => 'Vol +';

  @override
  String get volumeDown => 'Vol −';

  @override
  String get mute => 'Mute';

  @override
  String get unmute => 'Unmute';

  @override
  String get setVolume => 'Set volume';

  @override
  String get channelUp => 'Ch +';

  @override
  String get channelDown => 'Ch −';

  @override
  String get ok => 'OK';

  @override
  String get back => 'Back';

  @override
  String get home => 'Home';

  @override
  String get play => 'Play';

  @override
  String get pause => 'Pause';

  @override
  String get stop => 'Stop';

  @override
  String get rewind => 'Rewind';

  @override
  String get fastForward => 'Fast forward';

  @override
  String get switchInput => 'Switch input';

  @override
  String get launchApp => 'Launch app';

  @override
  String get textToSend => 'Text to send';

  @override
  String get send => 'Send';

  @override
  String get refresh => 'Refresh state';

  @override
  String get confirmTitle => 'Confirm';

  @override
  String confirmDisruptive(String command) {
    return 'This command visibly affects the TV (\"$command\"). Send it?';
  }

  @override
  String get clearLogs => 'Clear';

  @override
  String get copyLogs => 'Copy';

  @override
  String get logsCopied => 'Sanitized logs copied';

  @override
  String get logsEmpty => 'No log entries.';

  @override
  String get statusSupported => 'supported';

  @override
  String get statusUnsupported => 'unsupported';

  @override
  String get statusUnknown => 'unknown';

  @override
  String get statusUnavailable => 'temporarily unavailable';

  @override
  String get productTitle => 'Omnivo Remote';

  @override
  String get connectYourTv => 'Connect your TV';

  @override
  String get connectYourTvBody => 'Keep your phone and TV on the same Wi‑Fi network.';

  @override
  String get chooseTv => 'Choose TV';

  @override
  String get searchTvs => 'Search for TVs';

  @override
  String get searchingTvs => 'Searching your network…';

  @override
  String get orEnterIp => 'Or enter the TV\'s IP address';

  @override
  String get ipHelp => 'On the TV: Settings → Network → Wi‑Fi → Advanced';

  @override
  String get noTvsFound => 'No TVs found automatically.';

  @override
  String get statusConnected => 'Connected';

  @override
  String get statusConnecting => 'Connecting…';

  @override
  String get statusNotConnected => 'Not connected';

  @override
  String get pairTitle => 'Pair with your TV';

  @override
  String get pairBody => 'Tap Pair, then choose Allow on your TV screen.';

  @override
  String get pairWaiting => 'Check your TV and select “Allow”';

  @override
  String get pairDidNotComplete => 'Pairing didn\'t complete. Try again.';

  @override
  String get tryAgain => 'Try again';

  @override
  String get tvUnreachable => 'Can\'t reach the TV. Make sure it\'s on, or turn it on with the power button.';

  @override
  String get inputsTitle => 'Inputs';

  @override
  String get appsTitle => 'Apps';

  @override
  String get keyboardTitle => 'Type on TV';

  @override
  String get keyboardHint => 'Text to send';

  @override
  String get modeButtons => 'Buttons';

  @override
  String get modeTouchpad => 'Touchpad';

  @override
  String get touchpadHint => 'Drag to move · Tap to click';

  @override
  String get volLabel => 'VOL';

  @override
  String get chLabel => 'CH';

  @override
  String get diagnosticsMenu => 'Diagnostics';

  @override
  String get languageMenu => 'العربية';

  @override
  String get forgetTvMenu => 'Forget this TV';

  @override
  String get changeTvMenu => 'Change TV';

  @override
  String get turningOn => 'Sending a wake signal to the TV…';

  @override
  String get commandNotDelivered => 'The TV didn\'t respond.';

  @override
  String get navUp => 'Up';

  @override
  String get navDown => 'Down';

  @override
  String get navLeft => 'Left';

  @override
  String get navRight => 'Right';

  @override
  String get powerLabel => 'Power';

  @override
  String get demoTv => 'Demo TV (simulated)';

  @override
  String get homeScreen => 'Home screen';

  @override
  String get onTv => 'ON YOUR TV';

  @override
  String get seeAll => 'See all';

  @override
  String get searchApps => 'Search apps';

  @override
  String get volumeTitle => 'Volume';

  @override
  String get favoritesTitle => 'Favorites';

  @override
  String get favoritesHint => 'Long-press any app to pin it here';

  @override
  String get sleepTimerTitle => 'Sleep timer';

  @override
  String get sleepTimerNote =>
      'Turns the TV off when time is up. Keep Omnivo open — iPhone pauses apps in the background, so the TV turns off as soon as you return if the time has passed.';

  @override
  String get sleepTimerOff => 'Turn off timer';

  @override
  String get sleepTimerFired => 'Sleep timer: TV turned off';

  @override
  String sleepIn(String time) {
    return 'Sleep in $time';
  }

  @override
  String minutesShort(int count) {
    return '$count min';
  }

  @override
  String get pinTitle => 'Enter the code on your TV';

  @override
  String pinBody(int length) {
    return 'Type the $length-character code shown on the TV screen.';
  }

  @override
  String pinInvalid(int length) {
    return 'The code has $length characters';
  }

  @override
  String get pinWrong => 'That code didn\'t match. Check the TV and try again.';

  @override
  String get pinWaiting => 'Enter the code shown on your TV';

  @override
  String get notLocalHost => 'Only addresses on your home network are allowed';

  @override
  String get noTvAtAddress => 'No supported TV answered at this address. Check it is on and on the same Wi-Fi.';

  @override
  String get platformLabel => 'Platform';

  @override
  String get wakeSent =>
      'Wake signal sent, but the TV has not answered yet. It may still be starting, or it may not support waking from this state.';

  @override
  String get wakeReachable => 'The TV is reachable again. Check that its screen is on — the TV cannot report that.';

  @override
  String get wakeReportedOn => 'The TV reports that it is on.';
}
