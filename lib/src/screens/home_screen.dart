import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../diagnostics_controller.dart';
import 'device_tab.dart';
import 'devices_tab.dart';
import 'logs_tab.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.controller, required this.onToggleLocale});
  final DiagnosticsController controller;
  final VoidCallback onToggleLocale;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(l.appTitle),
          actions: [
            TextButton(key: const Key('toggleLocale'), onPressed: widget.onToggleLocale, child: Text(l.switchLanguage)),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(24),
            child: Container(
              width: double.infinity,
              color: Theme.of(context).colorScheme.tertiaryContainer,
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
              child: Text(l.diagnosticBanner, style: Theme.of(context).textTheme.labelSmall),
            ),
          ),
        ),
        body: SafeArea(
          child: IndexedStack(
            index: _tab,
            children: [
              DevicesTab(controller: widget.controller, onSelected: () => setState(() => _tab = 1)),
              DeviceTab(controller: widget.controller),
              LogsTab(controller: widget.controller),
            ],
          ),
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: [
            NavigationDestination(icon: const Icon(Icons.wifi_find), label: l.tabDevices),
            NavigationDestination(icon: const Icon(Icons.tv), label: l.tabDevice),
            NavigationDestination(icon: const Icon(Icons.receipt_long), label: l.tabLogs),
          ],
        ),
      ),
    );
  }
}
