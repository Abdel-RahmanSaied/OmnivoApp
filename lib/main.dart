import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_lg_webos/omnivo_lg_webos.dart';
import 'package:omnivo_android_tv/omnivo_android_tv.dart';
import 'package:omnivo_samsung_tizen/omnivo_samsung_tizen.dart';

import 'l10n/gen/app_localizations.dart';
import 'src/diagnostics_controller.dart';
import 'src/screens/home_screen.dart';
import 'src/services/platform_services.dart';
import 'src/ui/remote_screen.dart';
import 'src/ui/theme.dart';

void main() {
  // Composition root: the only place that knows which integrations exist.
  final log = DiagnosticLog();
  final store = SecureCredentialStore();
  final lg = LgWebOsAdapter(credentials: store, log: log);
  // Phase 02 adapters (mock-verified only; no physical validation yet).
  final samsung = SamsungTizenAdapter(credentials: store, log: log);
  // Roku (packages/omnivo_roku) is on legal hold and is deliberately NOT a
  // dependency of the app: Roku's ECP documentation says ECP commands may not
  // be sent from third-party platforms such as mobile apps (OPEN-ISSUES C-1).
  // No flag can enable it; re-adding it requires an owner decision.
  final androidTv = AndroidTvAdapter(credentials: store, log: log);

  // Debug-only screenshot mode (simulator: SIMCTL_CHILD_OMNIVO_SHOT=<scene>).
  // Uses the clearly labelled demo TV; compiled out of release builds.
  final shot = kDebugMode ? Platform.environment['OMNIVO_SHOT'] : null;

  final controller = DiagnosticsController(
    // Priority order = manual-IP probe order and tie-break (ADR-024).
    adapters: [lg, samsung, androidTv],
    manualAdapterId: lg.adapterId,
    simulated: FakeDeviceAdapter(
      capabilities: shot == null
          ? FakeDeviceAdapter.defaultCapabilities
          : {for (final c in DeviceCapability.values) c: SupportStatus.supported},
      apps: shot == null ? const [] : _demoApps,
    ),
    log: log,
    preferences: shot == null ? store : null,
  );
  if (shot != null && shot != 'connect' && shot != 'picker') {
    unawaited(() async {
      await controller.select(FakeDeviceAdapter.simulatedTv);
      if (shot != 'pairing') await controller.pair();
    }());
  }

  runApp(
    OmnivoApp(
      controller: controller,
      initialLocale: shot?.endsWith('-ar') ?? false ? const Locale('ar') : null,
      restoreOnStart: shot == null,
      initialTouchpad: shot?.startsWith('touchpad') ?? false,
      openPickerOnStart: shot == 'picker',
    ),
  );
}

const _demoApps = [
  NamedItem('netflix', 'Netflix'),
  NamedItem('youtube.leanback.v4', 'YouTube'),
  NamedItem('amazon', 'Prime Video'),
  NamedItem('com.webos.app.livetv', 'Live TV'),
  NamedItem('spotify', 'Spotify'),
  NamedItem('com.webos.app.browser', 'Browser'),
];

const supportedLocales = [Locale('en'), Locale('ar')];

/// App root. [diagnosticsHome] starts on the engineering diagnostics screens
/// (used by their widget tests); the product home is the remote.
class OmnivoApp extends StatefulWidget {
  const OmnivoApp({
    super.key,
    required this.controller,
    this.initialLocale,
    this.diagnosticsHome = false,
    this.restoreOnStart = true,
    this.initialTouchpad = false,
    this.openPickerOnStart = false,
  });

  final DiagnosticsController controller;
  final Locale? initialLocale;
  final bool diagnosticsHome;
  final bool restoreOnStart;
  final bool initialTouchpad;
  final bool openPickerOnStart;

  @override
  State<OmnivoApp> createState() => _OmnivoAppState();
}

class _OmnivoAppState extends State<OmnivoApp> with WidgetsBindingObserver {
  late Locale? _locale = widget.initialLocale;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.controller.onResumed();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.dispose();
    super.dispose();
  }

  void _toggleLocale(BuildContext context) {
    final current = Localizations.localeOf(context).languageCode;
    setState(() => _locale = Locale(current == 'ar' ? 'en' : 'ar'));
  }

  Widget _diagnostics(BuildContext c) =>
      HomeScreen(controller: widget.controller, onToggleLocale: () => _toggleLocale(c));

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (c) => AppLocalizations.of(c).productTitle,
      locale: _locale,
      supportedLocales: supportedLocales,
      // material_ui's plural list = Material + Cupertino + Widgets (all ar/en).
      localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
      theme: omnivoTheme(),
      home: Builder(
        builder: (c) => widget.diagnosticsHome
            ? _diagnostics(c)
            : RemoteScreen(
                controller: widget.controller,
                restoreOnStart: widget.restoreOnStart,
                initialTouchpad: widget.initialTouchpad,
                openPickerOnStart: widget.openPickerOnStart,
                onToggleLocale: () => _toggleLocale(c),
                onOpenDiagnostics: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (r) => _diagnostics(r))),
              ),
      ),
    );
  }
}
