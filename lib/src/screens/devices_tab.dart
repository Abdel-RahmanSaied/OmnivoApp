import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:omnivo_core/omnivo_core.dart';

import '../../l10n/gen/app_localizations.dart';
import '../diagnostics_controller.dart';
import '../ui/manual_connect_message.dart';

class DevicesTab extends StatefulWidget {
  const DevicesTab({super.key, required this.controller, required this.onSelected});
  final DiagnosticsController controller;
  final VoidCallback onSelected;

  @override
  State<DevicesTab> createState() => _DevicesTabState();
}

class _DevicesTabState extends State<DevicesTab> {
  final _host = TextEditingController();
  String? _hostError;

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  Future<void> _manual() async {
    final l = AppLocalizations.of(context);
    final r = await widget.controller.connectManual(_host.text);
    if (!mounted) return;
    setState(() => _hostError = r == ManualConnectResult.connected ? null : manualConnectMessage(l, r));
    if (r == ManualConnectResult.connected) widget.onSelected();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final c = widget.controller;
    final devices = c.visibleDevices;
    final errors = c.discovery?.errors ?? const <DeviceError>[];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            FilledButton.icon(
              key: const Key('scanButton'),
              onPressed: c.scanning ? null : c.startScan,
              icon: c.scanning
                  ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.search),
              label: Text(c.scanning ? l.scanning : l.scan),
            ),
            const SizedBox(width: 8),
            if (c.scanning) TextButton(onPressed: c.cancelScan, child: Text(l.stopScan)),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                key: const Key('manualHostField'),
                controller: _host,
                keyboardType: TextInputType.url,
                autocorrect: false,
                textDirection: TextDirection.ltr, // IP addresses are always LTR
                decoration: InputDecoration(
                  labelText: l.manualHostLabel,
                  hintText: l.manualHostHint,
                  errorText: _hostError,
                  errorMaxLines: 3,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) {
                  if (_hostError != null) setState(() => _hostError = null);
                },
                onSubmitted: (_) => _manual(),
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton(key: const Key('manualConnect'), onPressed: _manual, child: Text(l.connect)),
            ),
          ],
        ),
        SwitchListTile(
          key: const Key('simulatedToggle'),
          contentPadding: EdgeInsets.zero,
          title: Text(l.showSimulated),
          value: c.showSimulated,
          onChanged: (v) => c.showSimulated = v,
        ),
        const Divider(),
        if (devices.isEmpty && !c.scanning)
          Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(l.noDevicesFound)),
        for (final d in devices)
          Card(
            child: ListTile(
              key: Key('device-${d.descriptor.id}'),
              leading: const Icon(Icons.tv),
              title: Text(d.descriptor.name),
              subtitle: Text(
                [d.descriptor.model, d.descriptor.transport.host, d.source].whereType<String>().join(' · '),
                textDirection: TextDirection.ltr,
              ),
              trailing: d.descriptor.isSimulated ? Chip(label: Text(l.simulated)) : const Icon(Icons.chevron_right),
              onTap: () async {
                widget.onSelected();
                await c.select(d.descriptor);
              },
            ),
          ),
        if (errors.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(l.discoveryErrors, style: Theme.of(context).textTheme.titleSmall),
          for (final e in errors) Text('• $e', style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
        if (!kIsWebSafePlatformAndroid) ...[
          const SizedBox(height: 12),
          Text(l.ssdpHintIos, style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    );
  }
}

/// iOS needs Apple's multicast entitlement for SSDP; show the hint there.
bool get kIsWebSafePlatformAndroid => !Platform.isIOS;
