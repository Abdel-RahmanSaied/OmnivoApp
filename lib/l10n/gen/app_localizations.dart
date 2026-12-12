import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'gen/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale) : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate = _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('ar'), Locale('en')];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Omnivo Diagnostics'**
  String get appTitle;

  /// No description provided for @diagnosticBanner.
  ///
  /// In en, this message translates to:
  /// **'Engineering diagnostic build — not the product UI'**
  String get diagnosticBanner;

  /// No description provided for @tabDevices.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get tabDevices;

  /// No description provided for @tabDevice.
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get tabDevice;

  /// No description provided for @tabLogs.
  ///
  /// In en, this message translates to:
  /// **'Logs'**
  String get tabLogs;

  /// No description provided for @switchLanguage.
  ///
  /// In en, this message translates to:
  /// **'العربية'**
  String get switchLanguage;

  /// No description provided for @scan.
  ///
  /// In en, this message translates to:
  /// **'Scan network'**
  String get scan;

  /// No description provided for @scanning.
  ///
  /// In en, this message translates to:
  /// **'Scanning…'**
  String get scanning;

  /// No description provided for @stopScan.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get stopScan;

  /// No description provided for @noDevicesFound.
  ///
  /// In en, this message translates to:
  /// **'No devices found yet. Make sure the TV is on and on the same Wi-Fi, or enter its IP address.'**
  String get noDevicesFound;

  /// No description provided for @manualHostLabel.
  ///
  /// In en, this message translates to:
  /// **'TV IP address'**
  String get manualHostLabel;

  /// No description provided for @manualHostHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. 192.168.1.20'**
  String get manualHostHint;

  /// No description provided for @connect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connect;

  /// No description provided for @invalidHost.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid IPv4/IPv6 address or hostname'**
  String get invalidHost;

  /// No description provided for @showSimulated.
  ///
  /// In en, this message translates to:
  /// **'Show simulated device'**
  String get showSimulated;

  /// No description provided for @simulated.
  ///
  /// In en, this message translates to:
  /// **'SIMULATED'**
  String get simulated;

  /// No description provided for @discoveryErrors.
  ///
  /// In en, this message translates to:
  /// **'Discovery problems'**
  String get discoveryErrors;

  /// No description provided for @ssdpHintIos.
  ///
  /// In en, this message translates to:
  /// **'If scanning finds nothing on iPhone, multicast may be blocked (Apple entitlement pending). Use the IP address instead.'**
  String get ssdpHintIos;

  /// No description provided for @noDeviceSelected.
  ///
  /// In en, this message translates to:
  /// **'No device selected. Pick one on the Devices tab.'**
  String get noDeviceSelected;

  /// No description provided for @connection.
  ///
  /// In en, this message translates to:
  /// **'Connection'**
  String get connection;

  /// No description provided for @pairing.
  ///
  /// In en, this message translates to:
  /// **'Pairing'**
  String get pairing;

  /// No description provided for @reconnect.
  ///
  /// In en, this message translates to:
  /// **'Reconnect'**
  String get reconnect;

  /// No description provided for @disconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get disconnect;

  /// No description provided for @pair.
  ///
  /// In en, this message translates to:
  /// **'Pair'**
  String get pair;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @forget.
  ///
  /// In en, this message translates to:
  /// **'Forget pairing'**
  String get forget;

  /// No description provided for @forgetConfirm.
  ///
  /// In en, this message translates to:
  /// **'Remove the stored pairing for this TV? You will need to accept a new prompt on the TV.'**
  String get forgetConfirm;

  /// No description provided for @pairingPrompt.
  ///
  /// In en, this message translates to:
  /// **'Accept the request shown on your TV within 2 minutes.'**
  String get pairingPrompt;

  /// No description provided for @deviceInfo.
  ///
  /// In en, this message translates to:
  /// **'Device information'**
  String get deviceInfo;

  /// No description provided for @capabilities.
  ///
  /// In en, this message translates to:
  /// **'Capability inspector'**
  String get capabilities;

  /// No description provided for @remote.
  ///
  /// In en, this message translates to:
  /// **'Remote control'**
  String get remote;

  /// No description provided for @results.
  ///
  /// In en, this message translates to:
  /// **'Command results'**
  String get results;

  /// No description provided for @noResults.
  ///
  /// In en, this message translates to:
  /// **'No commands sent yet.'**
  String get noResults;

  /// No description provided for @fieldModel.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get fieldModel;

  /// No description provided for @fieldSoftware.
  ///
  /// In en, this message translates to:
  /// **'Software'**
  String get fieldSoftware;

  /// No description provided for @fieldPower.
  ///
  /// In en, this message translates to:
  /// **'Power'**
  String get fieldPower;

  /// No description provided for @fieldVolume.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get fieldVolume;

  /// No description provided for @fieldMuted.
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get fieldMuted;

  /// No description provided for @fieldCurrentApp.
  ///
  /// In en, this message translates to:
  /// **'Current app'**
  String get fieldCurrentApp;

  /// No description provided for @fieldCurrentInput.
  ///
  /// In en, this message translates to:
  /// **'Current input'**
  String get fieldCurrentInput;

  /// No description provided for @fieldInputs.
  ///
  /// In en, this message translates to:
  /// **'Inputs'**
  String get fieldInputs;

  /// No description provided for @fieldApps.
  ///
  /// In en, this message translates to:
  /// **'Apps'**
  String get fieldApps;

  /// No description provided for @unknownValue.
  ///
  /// In en, this message translates to:
  /// **'unknown'**
  String get unknownValue;

  /// No description provided for @yes.
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get yes;

  /// No description provided for @no.
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get no;

  /// No description provided for @powerOff.
  ///
  /// In en, this message translates to:
  /// **'Power off'**
  String get powerOff;

  /// No description provided for @powerOn.
  ///
  /// In en, this message translates to:
  /// **'Power on'**
  String get powerOn;

  /// No description provided for @volumeUp.
  ///
  /// In en, this message translates to:
  /// **'Vol +'**
  String get volumeUp;

  /// No description provided for @volumeDown.
  ///
  /// In en, this message translates to:
  /// **'Vol −'**
  String get volumeDown;

  /// No description provided for @mute.
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get mute;

  /// No description provided for @unmute.
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get unmute;

  /// No description provided for @setVolume.
  ///
  /// In en, this message translates to:
  /// **'Set volume'**
  String get setVolume;

  /// No description provided for @channelUp.
  ///
  /// In en, this message translates to:
  /// **'Ch +'**
  String get channelUp;

  /// No description provided for @channelDown.
  ///
  /// In en, this message translates to:
  /// **'Ch −'**
  String get channelDown;

  /// No description provided for @ok.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get ok;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @home.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get home;

  /// No description provided for @play.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get play;

  /// No description provided for @pause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pause;

  /// No description provided for @stop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get stop;

  /// No description provided for @rewind.
  ///
  /// In en, this message translates to:
  /// **'Rewind'**
  String get rewind;

  /// No description provided for @fastForward.
  ///
  /// In en, this message translates to:
  /// **'Fast forward'**
  String get fastForward;

  /// No description provided for @switchInput.
  ///
  /// In en, this message translates to:
  /// **'Switch input'**
  String get switchInput;

  /// No description provided for @launchApp.
  ///
  /// In en, this message translates to:
  /// **'Launch app'**
  String get launchApp;

  /// No description provided for @textToSend.
  ///
  /// In en, this message translates to:
  /// **'Text to send'**
  String get textToSend;

  /// No description provided for @send.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get send;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh state'**
  String get refresh;

  /// No description provided for @confirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get confirmTitle;

  /// No description provided for @confirmDisruptive.
  ///
  /// In en, this message translates to:
  /// **'This command visibly affects the TV (\"{command}\"). Send it?'**
  String confirmDisruptive(String command);

  /// No description provided for @clearLogs.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clearLogs;

  /// No description provided for @copyLogs.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copyLogs;

  /// No description provided for @logsCopied.
  ///
  /// In en, this message translates to:
  /// **'Sanitized logs copied'**
  String get logsCopied;

  /// No description provided for @logsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No log entries.'**
  String get logsEmpty;

  /// No description provided for @statusSupported.
  ///
  /// In en, this message translates to:
  /// **'supported'**
  String get statusSupported;

  /// No description provided for @statusUnsupported.
  ///
  /// In en, this message translates to:
  /// **'unsupported'**
  String get statusUnsupported;

  /// No description provided for @statusUnknown.
  ///
  /// In en, this message translates to:
  /// **'unknown'**
  String get statusUnknown;

  /// No description provided for @statusUnavailable.
  ///
  /// In en, this message translates to:
  /// **'temporarily unavailable'**
  String get statusUnavailable;

  /// No description provided for @productTitle.
  ///
  /// In en, this message translates to:
  /// **'Omnivo Remote'**
  String get productTitle;

  /// No description provided for @connectYourTv.
  ///
  /// In en, this message translates to:
  /// **'Connect your TV'**
  String get connectYourTv;

  /// No description provided for @connectYourTvBody.
  ///
  /// In en, this message translates to:
  /// **'Keep your phone and TV on the same Wi‑Fi network.'**
  String get connectYourTvBody;

  /// No description provided for @chooseTv.
  ///
  /// In en, this message translates to:
  /// **'Choose TV'**
  String get chooseTv;

  /// No description provided for @searchTvs.
  ///
  /// In en, this message translates to:
  /// **'Search for TVs'**
  String get searchTvs;

  /// No description provided for @searchingTvs.
  ///
  /// In en, this message translates to:
  /// **'Searching your network…'**
  String get searchingTvs;

  /// No description provided for @orEnterIp.
  ///
  /// In en, this message translates to:
  /// **'Or enter the TV\'s IP address'**
  String get orEnterIp;

  /// No description provided for @ipHelp.
  ///
  /// In en, this message translates to:
  /// **'On the TV: Settings → Network → Wi‑Fi → Advanced'**
  String get ipHelp;

  /// No description provided for @noTvsFound.
  ///
  /// In en, this message translates to:
  /// **'No TVs found automatically.'**
  String get noTvsFound;

  /// No description provided for @statusConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get statusConnected;

  /// No description provided for @statusConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get statusConnecting;

  /// No description provided for @statusNotConnected.
  ///
  /// In en, this message translates to:
  /// **'Not connected'**
  String get statusNotConnected;

  /// No description provided for @pairTitle.
  ///
  /// In en, this message translates to:
  /// **'Pair with your TV'**
  String get pairTitle;

  /// No description provided for @pairBody.
  ///
  /// In en, this message translates to:
  /// **'Tap Pair, then choose Allow on your TV screen.'**
  String get pairBody;

  /// No description provided for @pairWaiting.
  ///
  /// In en, this message translates to:
  /// **'Check your TV and select “Allow”'**
  String get pairWaiting;

  /// No description provided for @pairDidNotComplete.
  ///
  /// In en, this message translates to:
  /// **'Pairing didn\'t complete. Try again.'**
  String get pairDidNotComplete;

  /// No description provided for @tryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get tryAgain;

  /// No description provided for @tvUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the TV. Make sure it\'s on, or turn it on with the power button.'**
  String get tvUnreachable;

  /// No description provided for @inputsTitle.
  ///
  /// In en, this message translates to:
  /// **'Inputs'**
  String get inputsTitle;

  /// No description provided for @appsTitle.
  ///
  /// In en, this message translates to:
  /// **'Apps'**
  String get appsTitle;

  /// No description provided for @keyboardTitle.
  ///
  /// In en, this message translates to:
  /// **'Type on TV'**
  String get keyboardTitle;

  /// No description provided for @keyboardHint.
  ///
  /// In en, this message translates to:
  /// **'Text to send'**
  String get keyboardHint;

  /// No description provided for @modeButtons.
  ///
  /// In en, this message translates to:
  /// **'Buttons'**
  String get modeButtons;

  /// No description provided for @modeTouchpad.
  ///
  /// In en, this message translates to:
  /// **'Touchpad'**
  String get modeTouchpad;

  /// No description provided for @touchpadHint.
  ///
  /// In en, this message translates to:
  /// **'Drag to move · Tap to click'**
  String get touchpadHint;

  /// No description provided for @volLabel.
  ///
  /// In en, this message translates to:
  /// **'VOL'**
  String get volLabel;

  /// No description provided for @chLabel.
  ///
  /// In en, this message translates to:
  /// **'CH'**
  String get chLabel;

  /// No description provided for @diagnosticsMenu.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get diagnosticsMenu;

  /// No description provided for @languageMenu.
  ///
  /// In en, this message translates to:
  /// **'العربية'**
  String get languageMenu;

  /// No description provided for @forgetTvMenu.
  ///
  /// In en, this message translates to:
  /// **'Forget this TV'**
  String get forgetTvMenu;

  /// No description provided for @changeTvMenu.
  ///
  /// In en, this message translates to:
  /// **'Change TV'**
  String get changeTvMenu;

  /// No description provided for @turningOn.
  ///
  /// In en, this message translates to:
  /// **'Sending a wake signal to the TV…'**
  String get turningOn;

  /// No description provided for @commandNotDelivered.
  ///
  /// In en, this message translates to:
  /// **'The TV didn\'t respond.'**
  String get commandNotDelivered;

  /// No description provided for @navUp.
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get navUp;

  /// No description provided for @navDown.
  ///
  /// In en, this message translates to:
  /// **'Down'**
  String get navDown;

  /// No description provided for @navLeft.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get navLeft;

  /// No description provided for @navRight.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get navRight;

  /// No description provided for @powerLabel.
  ///
  /// In en, this message translates to:
  /// **'Power'**
  String get powerLabel;

  /// No description provided for @demoTv.
  ///
  /// In en, this message translates to:
  /// **'Demo TV (simulated)'**
  String get demoTv;

  /// No description provided for @homeScreen.
  ///
  /// In en, this message translates to:
  /// **'Home screen'**
  String get homeScreen;

  /// No description provided for @onTv.
  ///
  /// In en, this message translates to:
  /// **'ON YOUR TV'**
  String get onTv;

  /// No description provided for @seeAll.
  ///
  /// In en, this message translates to:
  /// **'See all'**
  String get seeAll;

  /// No description provided for @searchApps.
  ///
  /// In en, this message translates to:
  /// **'Search apps'**
  String get searchApps;

  /// No description provided for @volumeTitle.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get volumeTitle;

  /// No description provided for @favoritesTitle.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get favoritesTitle;

  /// No description provided for @favoritesHint.
  ///
  /// In en, this message translates to:
  /// **'Long-press any app to pin it here'**
  String get favoritesHint;

  /// No description provided for @sleepTimerTitle.
  ///
  /// In en, this message translates to:
  /// **'Sleep timer'**
  String get sleepTimerTitle;

  /// No description provided for @sleepTimerNote.
  ///
  /// In en, this message translates to:
  /// **'Turns the TV off when time is up. Keep Omnivo open — iPhone pauses apps in the background, so the TV turns off as soon as you return if the time has passed.'**
  String get sleepTimerNote;

  /// No description provided for @sleepTimerOff.
  ///
  /// In en, this message translates to:
  /// **'Turn off timer'**
  String get sleepTimerOff;

  /// No description provided for @sleepTimerFired.
  ///
  /// In en, this message translates to:
  /// **'Sleep timer: TV turned off'**
  String get sleepTimerFired;

  /// No description provided for @sleepIn.
  ///
  /// In en, this message translates to:
  /// **'Sleep in {time}'**
  String sleepIn(String time);

  /// No description provided for @minutesShort.
  ///
  /// In en, this message translates to:
  /// **'{count} min'**
  String minutesShort(int count);

  /// No description provided for @pinTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter the code on your TV'**
  String get pinTitle;

  /// No description provided for @pinBody.
  ///
  /// In en, this message translates to:
  /// **'Type the {length}-character code shown on the TV screen.'**
  String pinBody(int length);

  /// No description provided for @pinInvalid.
  ///
  /// In en, this message translates to:
  /// **'The code has {length} characters'**
  String pinInvalid(int length);

  /// No description provided for @pinWrong.
  ///
  /// In en, this message translates to:
  /// **'That code didn\'t match. Check the TV and try again.'**
  String get pinWrong;

  /// No description provided for @pinWaiting.
  ///
  /// In en, this message translates to:
  /// **'Enter the code shown on your TV'**
  String get pinWaiting;

  /// No description provided for @notLocalHost.
  ///
  /// In en, this message translates to:
  /// **'Only addresses on your home network are allowed'**
  String get notLocalHost;

  /// No description provided for @noTvAtAddress.
  ///
  /// In en, this message translates to:
  /// **'No supported TV answered at this address. Check it is on and on the same Wi-Fi.'**
  String get noTvAtAddress;

  /// No description provided for @platformLabel.
  ///
  /// In en, this message translates to:
  /// **'Platform'**
  String get platformLabel;

  /// No description provided for @wakeSent.
  ///
  /// In en, this message translates to:
  /// **'Wake signal sent, but the TV has not answered yet. It may still be starting, or it may not support waking from this state.'**
  String get wakeSent;

  /// No description provided for @wakeReachable.
  ///
  /// In en, this message translates to:
  /// **'The TV is reachable again. Check that its screen is on — the TV cannot report that.'**
  String get wakeReachable;

  /// No description provided for @wakeReportedOn.
  ///
  /// In en, this message translates to:
  /// **'The TV reports that it is on.'**
  String get wakeReportedOn;
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['ar', 'en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return AppLocalizationsAr();
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
