import 'package:material_ui/material_ui.dart';
import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';

import '../../l10n/gen/app_localizations.dart';
import '../diagnostics_controller.dart';
import 'theme.dart';
import 'manual_connect_message.dart';

Future<void> showTvPicker(BuildContext context, DiagnosticsController controller) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => TvPickerSheet(controller: controller),
);

/// Finds TVs (SSDP where the platform allows it) or takes an IP address.
class TvPickerSheet extends StatefulWidget {
  const TvPickerSheet({super.key, required this.controller});
  final DiagnosticsController controller;

  @override
  State<TvPickerSheet> createState() => _TvPickerSheetState();
}

/// SSDP answers in ~1 s where multicast works; the unicast LAN sweep (iOS)
/// needs ~7 s for a /24.
const _scanTime = Duration(seconds: 10);

class _TvPickerSheetState extends State<TvPickerSheet> {
  final _host = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    if (!c.scanning && c.discovery == null) c.startScan(timeout: _scanTime);
  }

  @override
  void dispose() {
    _host.dispose();
    super.dispose();
  }

  Future<void> _connectIp() async {
    final l = AppLocalizations.of(context);
    final r = await widget.controller.connectManual(_host.text.trim());
    if (!mounted) return;
    if (r == ManualConnectResult.connected) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = manualConnectMessage(l, r));
    }
  }

  Future<void> _pick(DeviceDescriptor d) async {
    Navigator.of(context).pop();
    await widget.controller.select(d);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final devices = c.visibleDevices;
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottomInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l.chooseTv, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 16),
              if (c.scanning)
                _Row(
                  leading: const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  text: l.searchingTvs,
                )
              else if (devices.isEmpty)
                _Row(
                  leading: const Icon(Icons.wifi_find_rounded, color: OmnivoColors.textMuted),
                  text: l.noTvsFound,
                ),
              // One tile per physical TV; extra protocols become chips.
              for (final g in DiscoverySnapshot(devices, running: false).physicalDevices)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _TvTile(
                    key: Key('pick-${g.primary.descriptor.id}'),
                    device: g.primary.descriptor,
                    title: g.primary.descriptor.isSimulated ? l.demoTv : g.primary.descriptor.name,
                    platforms: [
                      for (final e in g.endpoints)
                        (label: c.platformName(e.descriptor.adapterId), device: e.descriptor),
                    ],
                    onTap: () => _pick(g.primary.descriptor),
                    onPickProtocol: _pick,
                  ),
                ),
              const SizedBox(height: 4),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: c.scanning ? null : () => c.startScan(timeout: _scanTime),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(l.searchTvs),
                ),
              ),
              const Divider(height: 28, color: OmnivoColors.outline),
              Text(l.orEnterIp, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('pickerIpField'),
                      controller: _host,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        hintText: '192.168.1.20',
                        errorText: _error,
                        errorMaxLines: 2,
                        prefixIcon: const Icon(Icons.lan_outlined),
                      ),
                      onChanged: (_) {
                        if (_error != null) setState(() => _error = null);
                      },
                      onSubmitted: (_) => _connectIp(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(key: const Key('pickerConnect'), onPressed: _connectIp, child: Text(l.connect)),
                ],
              ),
              const SizedBox(height: 8),
              Text(l.ipHelp, style: const TextStyle(color: OmnivoColors.textMuted, fontSize: 13)),
              if (!c.showSimulated) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const Key('pickerDemo'),
                    onPressed: () => c.showSimulated = true,
                    child: Text(l.demoTv),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.leading, required this.text});
  final Widget leading;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        leading,
        const SizedBox(width: 12),
        Expanded(
          child: Text(text, style: const TextStyle(color: OmnivoColors.textMuted)),
        ),
      ],
    ),
  );
}

class _TvTile extends StatelessWidget {
  const _TvTile({
    super.key,
    required this.device,
    required this.title,
    required this.onTap,
    this.platforms = const [],
    this.onPickProtocol,
  });
  final DeviceDescriptor device;
  final String title;
  final VoidCallback onTap;

  /// Protocol endpoints for this TV (first = primary).
  final List<({String label, DeviceDescriptor device})> platforms;
  final void Function(DeviceDescriptor)? onPickProtocol;

  @override
  Widget build(BuildContext context) {
    final subtitle = [device.model, device.transport.host].whereType<String>().join(' · ');
    return Material(
      color: OmnivoColors.surfaceHigh,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const TvGlyph(size: 44),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                    if (subtitle.isNotEmpty)
                      Text(subtitle, style: const TextStyle(color: OmnivoColors.textMuted, fontSize: 13)),
                    if (platforms.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final p in platforms)
                            ActionChip(
                              key: Key('protocol-${p.device.id}'),
                              visualDensity: VisualDensity.compact,
                              label: Text(p.label, style: const TextStyle(fontSize: 12)),
                              onPressed: onPickProtocol == null ? null : () => onPickProtocol!(p.device),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: OmnivoColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Omnivo's own TV mark: a rounded tile with the accent gradient.
class TvGlyph extends StatelessWidget {
  const TvGlyph({super.key, this.size = 48});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      gradient: OmnivoColors.accentGradient,
      borderRadius: BorderRadius.circular(size * 0.3),
      boxShadow: [BoxShadow(color: OmnivoColors.accent.withValues(alpha: 0.3), blurRadius: size * 0.4)],
    ),
    child: Icon(Icons.connected_tv_rounded, color: const Color(0xFF00131D), size: size * 0.55),
  );
}
