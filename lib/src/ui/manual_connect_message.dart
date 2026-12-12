import '../../l10n/gen/app_localizations.dart';
import '../diagnostics_controller.dart';

/// User-facing text for a failed manual connection.
String? manualConnectMessage(AppLocalizations l, ManualConnectResult r) => switch (r) {
  ManualConnectResult.connected || ManualConnectResult.superseded => null,
  ManualConnectResult.invalid => l.invalidHost,
  ManualConnectResult.notLocal => l.notLocalHost,
  ManualConnectResult.notFound => l.noTvAtAddress,
};
