import 'package:material_ui/material_ui.dart';
import 'package:omnivo_core/omnivo_core.dart';

import '../../l10n/gen/app_localizations.dart';
import '../diagnostics_controller.dart';
import '../ui/pin_dialog.dart';

class DeviceTab extends StatelessWidget {
  const DeviceTab({super.key, required this.controller});
  final DiagnosticsController controller;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final conn = controller.connection;
    if (conn == null) {
      return Center(
        child: Padding(padding: const EdgeInsets.all(24), child: Text(l.noDeviceSelected)),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _StatusCard(controller: controller, conn: conn),
        _InfoCard(conn: conn),
        _RemoteCard(controller: controller, conn: conn),
        _CapabilitiesCard(conn: conn),
        _ResultsCard(controller: controller),
      ],
    );
  }
}

String statusLabel(AppLocalizations l, SupportStatus s) => switch (s) {
  SupportStatus.supported => l.statusSupported,
  SupportStatus.unsupported => l.statusUnsupported,
  SupportStatus.unknown => l.statusUnknown,
  SupportStatus.temporarilyUnavailable => l.statusUnavailable,
};

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    ),
  );
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.controller, required this.conn});
  final DiagnosticsController controller;
  final DeviceConnection conn;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final s = conn.state;
    final connected = s.connection == ConnectionStatus.connected;
    return _Section(
      title: conn.device.name,
      children: [
        if (conn.device.isSimulated) Chip(label: Text(l.simulated)),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            Chip(
              key: const Key('connectionChip'),
              avatar: const Icon(Icons.link, size: 16),
              label: Text('${l.connection}: ${s.connection.name}'),
            ),
            Chip(
              key: const Key('pairingChip'),
              avatar: const Icon(Icons.key, size: 16),
              label: Text('${l.pairing}: ${s.pairing.name}'),
            ),
          ],
        ),
        if (s.lastError != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text('${s.lastError}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        if (s.pairing == PairingStatus.awaitingUserApproval)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Expanded(child: Text(l.pairingPrompt)),
              ],
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (!connected) OutlinedButton(onPressed: controller.reconnect, child: Text(l.reconnect)),
            if (connected) OutlinedButton(onPressed: controller.disconnect, child: Text(l.disconnect)),
            if (conn.pairing != null && s.pairing != PairingStatus.paired && !controller.pairingInProgress)
              FilledButton(
                key: const Key('pairButton'),
                onPressed: () => controller.pair(pin: pinProviderFor(context)),
                child: Text(l.pair),
              ),
            if (controller.pairingInProgress) TextButton(onPressed: controller.cancelPairing, child: Text(l.cancel)),
            if (conn.pairing != null && s.pairing == PairingStatus.paired)
              TextButton(
                onPressed: () async {
                  if (await confirm(context, l.forgetConfirm)) await controller.forget();
                },
                child: Text(l.forget),
              ),
          ],
        ),
      ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.conn});
  final DeviceConnection conn;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final s = conn.state;
    String v(Object? x) => x == null ? l.unknownValue : '$x';
    String b(bool? x) => x == null ? l.unknownValue : (x ? l.yes : l.no);
    final rows = <(String, String)>[
      (l.fieldModel, v(s.info.model)),
      (l.fieldSoftware, v(s.info.softwareVersion)),
      (l.fieldPower, v(s.powerState)),
      (l.fieldVolume, v(s.volume)),
      (l.fieldMuted, b(s.muted)),
      (l.fieldCurrentApp, v(s.currentAppId)),
      (l.fieldCurrentInput, v(s.currentInputId)),
      (l.fieldInputs, v(s.inputs?.length)),
      (l.fieldApps, v(s.apps?.length)),
      for (final e in s.info.extra.entries) (e.key, e.value),
    ];
    return _Section(
      title: l.deviceInfo,
      children: [
        for (final (k, val) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 130, child: Text(k, style: Theme.of(context).textTheme.bodySmall)),
                Expanded(child: SelectableText(val)),
              ],
            ),
          ),
      ],
    );
  }
}

class _CapabilitiesCard extends StatelessWidget {
  const _CapabilitiesCard({required this.conn});
  final DeviceConnection conn;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    Color color(SupportStatus s) => switch (s) {
      SupportStatus.supported => Colors.green.shade700,
      SupportStatus.unsupported => scheme.error,
      SupportStatus.unknown => scheme.outline,
      SupportStatus.temporarilyUnavailable => Colors.orange.shade800,
    };
    return _Section(
      title: l.capabilities,
      children: [
        for (final e in conn.capabilities.asMap.entries)
          ListTile(
            key: Key('cap-${e.key.name}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.circle, size: 12, color: color(e.value.status)),
            title: Text(e.key.name, textDirection: TextDirection.ltr),
            subtitle: Text([statusLabel(l, e.value.status), e.value.evidence.name, ?e.value.reason].join(' · ')),
          ),
      ],
    );
  }
}

class _RemoteCard extends StatefulWidget {
  const _RemoteCard({required this.controller, required this.conn});
  final DiagnosticsController controller;
  final DeviceConnection conn;

  @override
  State<_RemoteCard> createState() => _RemoteCardState();
}

class _RemoteCardState extends State<_RemoteCard> {
  final _text = TextEditingController();
  double? _volume;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(DeviceCommand cmd) async {
    final l = AppLocalizations.of(context);
    if (cmd.disruptive && !await confirm(context, l.confirmDisruptive(cmd.name))) return;
    await widget.controller.execute(cmd);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final caps = widget.conn.capabilities;
    final s = widget.conn.state;
    VoidCallback? on(DeviceCapability cap, DeviceCommand cmd) => caps.supports(cap) ? () => _run(cmd) : null;

    Widget btn(String label, DeviceCapability cap, DeviceCommand cmd, {Key? key, IconData? icon}) => icon == null
        ? OutlinedButton(key: key, onPressed: on(cap, cmd), child: Text(label))
        : IconButton.outlined(key: key, tooltip: label, onPressed: on(cap, cmd), icon: Icon(icon));

    const nav = DeviceCapability.navigation;
    return _Section(
      title: l.remote,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            btn(l.powerOff, DeviceCapability.powerOff, const PowerOff(), key: const Key('powerOff')),
            btn(l.powerOn, DeviceCapability.powerOn, const PowerOn(), key: const Key('powerOn')),
            btn(l.refresh, DeviceCapability.deviceInfo, const RefreshState()),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            btn(
              l.volumeDown,
              DeviceCapability.volumeStep,
              const VolumeStep(StepDirection.down),
              key: const Key('volDown'),
            ),
            btn(l.volumeUp, DeviceCapability.volumeStep, const VolumeStep(StepDirection.up), key: const Key('volUp')),
            btn(
              s.muted == true ? l.unmute : l.mute,
              DeviceCapability.mute,
              SetMute(!(s.muted ?? false)),
              key: const Key('mute'),
            ),
            btn(l.channelDown, DeviceCapability.channelStep, const ChannelStep(StepDirection.down)),
            btn(l.channelUp, DeviceCapability.channelStep, const ChannelStep(StepDirection.up)),
          ],
        ),
        if (caps.supports(DeviceCapability.volumeSet))
          Row(
            children: [
              Text(l.setVolume),
              Expanded(
                child: Slider(
                  value: (_volume ?? s.volume?.toDouble() ?? 0).clamp(0, 100),
                  max: 100,
                  divisions: 100,
                  label: '${(_volume ?? s.volume ?? 0).round()}',
                  onChanged: (v) => setState(() => _volume = v),
                  onChangeEnd: (v) async {
                    await _run(SetVolume(v.round()));
                    setState(() => _volume = null);
                  },
                ),
              ),
            ],
          ),
        const SizedBox(height: 8),
        // D-pad keeps physical orientation in RTL: "left" must always be left.
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: Column(
              children: [
                btn('↑', nav, const Navigate(NavigationKey.up), key: const Key('navUp'), icon: Icons.keyboard_arrow_up),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    btn(
                      '←',
                      nav,
                      const Navigate(NavigationKey.left),
                      key: const Key('navLeft'),
                      icon: Icons.keyboard_arrow_left,
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('navOk'),
                      onPressed: on(nav, const Navigate(NavigationKey.ok)),
                      child: Text(l.ok),
                    ),
                    const SizedBox(width: 8),
                    btn(
                      '→',
                      nav,
                      const Navigate(NavigationKey.right),
                      key: const Key('navRight'),
                      icon: Icons.keyboard_arrow_right,
                    ),
                  ],
                ),
                btn(
                  '↓',
                  nav,
                  const Navigate(NavigationKey.down),
                  key: const Key('navDown'),
                  icon: Icons.keyboard_arrow_down,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            btn(l.back, nav, const Navigate(NavigationKey.back)),
            btn(l.home, nav, const Navigate(NavigationKey.home)),
          ],
        ),
        const SizedBox(height: 8),
        Directionality(
          textDirection: TextDirection.ltr, // media transport is direction-neutral
          child: Wrap(
            spacing: 4,
            alignment: WrapAlignment.center,
            children: [
              btn(
                l.rewind,
                DeviceCapability.mediaPlayback,
                const MediaControl(MediaAction.rewind),
                icon: Icons.fast_rewind,
              ),
              btn(l.play, DeviceCapability.mediaPlayback, const MediaControl(MediaAction.play), icon: Icons.play_arrow),
              btn(l.pause, DeviceCapability.mediaPlayback, const MediaControl(MediaAction.pause), icon: Icons.pause),
              btn(l.stop, DeviceCapability.mediaPlayback, const MediaControl(MediaAction.stop), icon: Icons.stop),
              btn(
                l.fastForward,
                DeviceCapability.mediaPlayback,
                const MediaControl(MediaAction.fastForward),
                icon: Icons.fast_forward,
              ),
            ],
          ),
        ),
        if ((s.inputs?.isNotEmpty ?? false) && caps.supports(DeviceCapability.inputSwitch))
          _PickerRow(label: l.switchInput, items: s.inputs!, onPick: (id) => _run(SwitchInput(id))),
        if ((s.apps?.isNotEmpty ?? false) && caps.supports(DeviceCapability.appLaunch))
          _PickerRow(label: l.launchApp, items: s.apps!, onPick: (id) => _run(LaunchApp(id))),
        if (caps.supports(DeviceCapability.textInput))
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  maxLength: 256,
                  decoration: InputDecoration(labelText: l.textToSend),
                ),
              ),
              TextButton(
                onPressed: () {
                  if (_text.text.isNotEmpty) _run(SendText(_text.text));
                },
                child: Text(l.send),
              ),
            ],
          ),
      ],
    );
  }
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({required this.label, required this.items, required this.onPick});
  final String label;
  final List<NamedItem> items;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: DropdownMenu<String>(
      label: Text(label),
      expandedInsets: EdgeInsets.zero,
      dropdownMenuEntries: [for (final i in items) DropdownMenuEntry(value: i.id, label: i.label)],
      onSelected: (v) {
        if (v != null) onPick(v);
      },
    ),
  );
}

class _ResultsCard extends StatelessWidget {
  const _ResultsCard({required this.controller});
  final DiagnosticsController controller;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return _Section(
      title: l.results,
      children: [
        if (controller.results.isEmpty) Text(l.noResults),
        for (final r in controller.results.take(20))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              switch (r.result) {
                CommandSucceeded(delivery: DeliveryLevel.confirmed) => Icons.verified,
                CommandSucceeded(delivery: DeliveryLevel.acknowledged) => Icons.check_circle,
                CommandSucceeded() => Icons.check_circle_outline, // sent, no acknowledgement
                CommandUnsupported() => Icons.block,
                CommandFailed() => Icons.error,
              },
              color: switch (r.result) {
                CommandSucceeded() => Colors.green.shade700,
                CommandUnsupported() => scheme.outline,
                CommandFailed() => scheme.error,
              },
            ),
            title: Text(r.commandName, textDirection: TextDirection.ltr),
            subtitle: Text('${r.simulated ? '[${l.simulated}] ' : ''}${r.result}'),
          ),
      ],
    );
  }
}

Future<bool> confirm(BuildContext context, String message) async {
  final l = AppLocalizations.of(context);
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(l.confirmTitle),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l.cancel)),
        FilledButton(key: const Key('confirmYes'), onPressed: () => Navigator.pop(c, true), child: Text(l.ok)),
      ],
    ),
  );
  return r ?? false;
}
