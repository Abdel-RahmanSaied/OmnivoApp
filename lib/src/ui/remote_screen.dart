import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omnivo_core/omnivo_core.dart';

import '../../l10n/gen/app_localizations.dart';
import '../diagnostics_controller.dart';
import 'app_tiles.dart';
import 'remote_sections.dart';
import 'remote_widgets.dart';
import 'sleep_timer.dart';
import 'theme.dart';
import 'tv_picker_sheet.dart';
import 'pin_dialog.dart';

/// The product remote. Reads everything from [DiagnosticsController]; never
/// talks to an adapter directly.
class RemoteScreen extends StatefulWidget {
  const RemoteScreen({
    super.key,
    required this.controller,
    required this.onToggleLocale,
    required this.onOpenDiagnostics,
    this.restoreOnStart = true,
    this.initialTouchpad = false,
    this.openPickerOnStart = false,
  });

  final DiagnosticsController controller;
  final VoidCallback onToggleLocale;
  final VoidCallback onOpenDiagnostics;
  final bool restoreOnStart;
  final bool initialTouchpad;
  final bool openPickerOnStart;

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

enum _Mode { buttons, touchpad }

class _RemoteScreenState extends State<RemoteScreen> with WidgetsBindingObserver {
  late _Mode _mode = widget.initialTouchpad ? _Mode.touchpad : _Mode.buttons;
  DateTime _lastFailureToast = DateTime(0);

  // Volume overlay: shown briefly whenever the TV reports a new level.
  int? _lastVolume;
  bool? _lastMuted;
  bool _volumeVisible = false;
  Timer? _volumeTimer;

  void _watchVolume(DeviceState? s) {
    final v = s?.volume, m = s?.muted;
    final changed = _lastVolume != null && (v != _lastVolume || m != _lastMuted);
    _lastVolume = v;
    _lastMuted = m;
    if (!changed || v == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _volumeVisible = true);
      _volumeTimer?.cancel();
      _volumeTimer = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(() => _volumeVisible = false);
      });
    });
  }

  // Sleep timer. App-side: this TV exposes no sleep-timer API (settings
  // probe returned 500/404), and iOS freezes Dart timers while the app is
  // suspended — so the deadline is wall-clock and re-checked on resume.
  Timer? _sleepTimer;
  DateTime? _sleepAt;
  int? _sleepMinutes;
  DeviceId? _sleepDevice;

  void _setSleep(int minutes) {
    _sleepTimer?.cancel();
    if (minutes <= 0) {
      setState(() => _sleepAt = _sleepMinutes = _sleepDevice = null);
      return;
    }
    final d = Duration(minutes: minutes);
    setState(() {
      _sleepMinutes = minutes;
      _sleepAt = DateTime.now().add(d);
      _sleepDevice = c.connection?.device.id;
    });
    _sleepTimer = Timer(d, _sleepFire);
  }

  Future<void> _sleepFire() async {
    final device = _sleepDevice;
    _sleepTimer?.cancel();
    if (mounted) setState(() => _sleepAt = _sleepMinutes = _sleepDevice = null);
    final conn = c.connection;
    if (!mounted || device == null || conn == null || conn.device.id != device) return;
    // After a resume the socket is usually gone: one reconnect, then off.
    if (!_ready) await c.reconnect();
    if (!mounted || !identical(conn, c.connection) || !_ready) return;
    final r = await c.execute(const PowerOff());
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(r is CommandSucceeded ? l.sleepTimerFired : l.commandNotDelivered)));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final at = _sleepAt;
    if (state == AppLifecycleState.resumed && at != null && !DateTime.now().isBefore(at)) {
      unawaited(_sleepFire());
    }
  }

  Future<void> _openSleepSheet() async {
    final m = await showSleepTimerSheet(context, activeMinutes: _sleepMinutes);
    if (m != null && mounted) _setSleep(m);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _volumeTimer?.cancel();
    _sleepTimer?.cancel();
    super.dispose();
  }

  DiagnosticsController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Single attempt to the last TV — never a retry loop.
    if (widget.restoreOnStart) unawaited(c.restoreLastDevice());
    if (widget.openPickerOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showTvPicker(context, c);
      });
    }
  }

  // ------------------------------------------------------------ helpers --

  bool get _ready {
    final conn = c.connection;
    final s = conn?.state;
    // A connection without a PairingProvider (e.g. Roku ECP) needs no pairing.
    return s != null &&
        s.connection == ConnectionStatus.connected &&
        (conn!.pairing == null || s.pairing == PairingStatus.paired);
  }

  bool _can(DeviceCapability cap) {
    if (!_ready) return false;
    // `unknown` stays enabled (optimistic: e.g. Roku player volume over CEC
    // on Roku OS < 15 may work); the adapter reports failure if it does not.
    // Explicit-vs-toggle fallbacks prefer a `supported` command (_pick).
    final st = c.connection!.capabilities[cap].status;
    return st != SupportStatus.unsupported && st != SupportStatus.temporarilyUnavailable;
  }

  bool _supported(DeviceCapability cap) => _ready && c.connection!.capabilities[cap].isUsable;

  /// First command whose capability is `supported`, else the first that is at
  /// least not ruled out. Avoids sending an `unknown` explicit command (e.g.
  /// Android TV SetMute before the TV reports mute state) when a supported
  /// toggle exists.
  DeviceCommand? _pick(List<DeviceCommand> options) {
    for (final o in options) {
      if (_supported(o.requiredCapability) && _offered(o)) return o;
    }
    for (final o in options) {
      if (_can(o.requiredCapability) && _offered(o)) return o;
    }
    return null;
  }

  VoidCallback? _cmd(DeviceCommand command) =>
      _can(command.requiredCapability) && _offered(command) ? () => _send(command) : null;

  /// Parameterized capabilities: a device may support media/navigation in
  /// general but only some keys (Roku has a play/pause toggle, LG has none).
  /// Without an [OptionsConstraint] every key is assumed available.
  bool _offered(DeviceCommand command) {
    final name = switch (command) {
      MediaControl(:final action) => action.name,
      Navigate(:final key) => key.name,
      _ => null,
    };
    if (name == null) return true;
    final opts = c.connection?.capabilities[command.requiredCapability].constraint<OptionsConstraint>();
    return opts == null || opts.options.contains(name);
  }

  /// Media keys to render, from the device's declared actions.
  List<MediaAction> _mediaActions() {
    final opts = c.connection?.capabilities[DeviceCapability.mediaPlayback].constraint<OptionsConstraint>();
    const preferred = [
      MediaAction.rewind,
      MediaAction.play,
      MediaAction.pause,
      MediaAction.playPause,
      MediaAction.fastForward,
    ];
    if (opts == null) return const [MediaAction.rewind, MediaAction.play, MediaAction.pause, MediaAction.fastForward];
    return [
      for (final a in preferred)
        if (opts.options.contains(a.name)) a,
    ];
  }

  Future<void> _send(DeviceCommand command) async {
    final r = await c.execute(command);
    if (!mounted || r is! CommandFailed) return;
    // At most one failure toast every 3 s (held keys repeat).
    final now = DateTime.now();
    if (now.difference(_lastFailureToast) < const Duration(seconds: 3)) return;
    _lastFailureToast = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).commandNotDelivered)));
  }

  Future<void> _power() async {
    final conn = c.connection;
    if (conn == null) return;
    final l = AppLocalizations.of(context);
    if (_ready) {
      // Explicit power-off where the protocol has it, else the toggle key.
      await _send(_pick(const [PowerOff(), TogglePower()]) ?? const TogglePower());
      return;
    }
    // TV off/unreachable: Wake-on-LAN from the stored pairing. Physical LG
    // evidence: a TV that answers is not proof the screen is on, so each
    // delivery level gets its own wording and nothing promises "on".
    //   sent         → wake signal sent, no answer
    //   acknowledged → same TV reachable again; display state unknown
    //   confirmed    → the device itself reports power on
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(l.turningOn)));
    final r = await c.execute(const PowerOn());
    if (!mounted) return;
    messenger.hideCurrentSnackBar();
    if (r is! CommandSucceeded) {
      messenger.showSnackBar(SnackBar(content: Text(l.commandNotDelivered)));
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        key: Key('wake-${r.delivery.name}'),
        content: Text(switch (r.delivery) {
          DeliveryLevel.sent => l.wakeSent,
          DeliveryLevel.acknowledged => l.wakeReachable,
          DeliveryLevel.confirmed => l.wakeReportedOn,
        }),
      ),
    );
    // Only a bare "sent" needs time for the TV to boot its network stack;
    // once the TV answered (acknowledged/confirmed) reconnect at once.
    if (r.delivery == DeliveryLevel.sent) await Future<void>.delayed(const Duration(seconds: 10));
    if (mounted && identical(conn, c.connection) && !_ready) await c.reconnect();
  }

  // -------------------------------------------------------------- sheets --

  void _showInputs() {
    final state = c.connection?.state;
    final inputs = state?.inputs ?? const <NamedItem>[];
    final l = AppLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => _ListSheet(
        title: l.inputsTitle,
        items: [
          for (final i in inputs)
            (
              key: Key('input-${i.id}'),
              icon: Icons.settings_input_hdmi_rounded,
              label: i.label,
              selected: i.id == state?.currentInputId,
              onTap: () {
                Navigator.pop(ctx);
                _send(SwitchInput(i.id));
              },
            ),
        ],
      ),
    );
  }

  void _showKeyboard() {
    final l = AppLocalizations.of(context);
    final text = TextEditingController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.keyboardTitle, style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            TextField(
              key: const Key('keyboardField'),
              controller: text,
              autofocus: true,
              maxLength: 256,
              decoration: InputDecoration(hintText: l.keyboardHint, counterText: ''),
              onSubmitted: (v) async {
                Navigator.pop(ctx);
                if (v.isNotEmpty) await _send(SendText(v));
                await _send(const SendEnter());
              },
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () async {
                final v = text.text;
                Navigator.pop(ctx);
                if (v.isNotEmpty) await _send(SendText(v));
              },
              icon: const Icon(Icons.send_rounded),
              label: Text(l.send),
            ),
          ],
        ),
      ),
    ).whenComplete(text.dispose);
  }

  Future<void> _forget() async {
    await c.forget();
    await c.forgetLastDevice();
  }

  // --------------------------------------------------------------- build --

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final conn = c.connection;
        _watchVolume(conn?.state);
        return Scaffold(
          body: AmbientBackground(
            child: SafeArea(
              child: Stack(
                children: [
                  Column(
                    children: [
                      _Header(
                        controller: c,
                        onChangeTv: () => showTvPicker(context, c),
                        onToggleLocale: widget.onToggleLocale,
                        onOpenDiagnostics: widget.onOpenDiagnostics,
                        onForget: conn == null || conn.device.isSimulated ? null : _forget,
                      ),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 450),
                          switchInCurve: Curves.easeOutCubic,
                          transitionBuilder: (child, a) => FadeTransition(
                            opacity: a,
                            child: SlideTransition(
                              position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(a),
                              child: child,
                            ),
                          ),
                          child: conn == null
                              ? _ConnectHero(key: const ValueKey('hero'), onChoose: () => showTvPicker(context, c))
                              : ListView(
                                  key: ValueKey(conn.device.id),
                                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                                  children: [
                                    AnimatedSize(
                                      duration: const Duration(milliseconds: 300),
                                      curve: Curves.easeOutCubic,
                                      child: _StatusCard(controller: c, onRetry: c.reconnect),
                                    ),
                                    _remote(l),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 74),
                      child: VolumeOverlay(
                        visible: _volumeVisible,
                        volume: conn?.state.volume,
                        muted: conn?.state.muted ?? false,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  ItemIconSource? get _icons => c.connection is ItemIconSource ? c.connection! as ItemIconSource : null;

  void _openVolume(DeviceState state) => showVolumeSheet(
    context,
    initial: state.volume ?? 0,
    muted: state.muted ?? false,
    onSet: (v) => _send(SetVolume(v)),
    onToggleMute: () => _send(SetMute(!(c.connection?.state.muted ?? false))),
  );

  void _toggleFavorite(String appId) {
    HapticFeedback.mediumImpact();
    unawaited(c.toggleFavorite(appId));
  }

  Widget _favoritesRow(AppLocalizations l, List<NamedItem> apps, DeviceState state) {
    final byId = {for (final a in apps) a.id: a};
    final pinned = [for (final id in c.favorites) ?byId[id]];
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: pinned.isEmpty
          ? Container(
              key: const Key('favoritesEmpty'),
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: OmnivoColors.outline),
                color: OmnivoColors.surface.withValues(alpha: 0.6),
              ),
              child: Row(
                children: [
                  const Icon(Icons.star_outline_rounded, color: OmnivoColors.warning),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(l.favoritesHint, style: const TextStyle(color: OmnivoColors.textMuted)),
                  ),
                ],
              ),
            )
          : SizedBox(
              key: const Key('favoritesRow'),
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: pinned.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, i) => Entrance(
                  index: i,
                  child: AppTile(
                    app: pinned[i],
                    icons: _icons,
                    running: pinned[i].id == state.currentAppId,
                    favorite: true,
                    onTap: _cmd(LaunchApp(pinned[i].id)),
                    onLongPress: () => _toggleFavorite(pinned[i].id),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _remote(AppLocalizations l) {
    final state = c.connection!.state;
    final muted = state.muted ?? false;
    final apps = state.apps ?? const <NamedItem>[];
    final inputs = state.inputs ?? const <NamedItem>[];
    var n = 0;
    Widget e(Widget child) => Entrance(index: n++, child: child);
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 300),
      opacity: _ready ? 1 : 0.55,
      child: Column(
        children: [
          if (_ready)
            e(
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: NowPlayingCard(
                  state: state,
                  icons: _icons,
                  onVolumeTap: _can(DeviceCapability.volumeSet) ? () => _openVolume(state) : null,
                ),
              ),
            ),
          AnimatedSize(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            child: _sleepAt == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SleepTimerChip(
                        endsAt: _sleepAt!,
                        total: Duration(minutes: _sleepMinutes!),
                        onTap: _openSleepSheet,
                      ),
                    ),
                  ),
          ),
          if (apps.isNotEmpty && _ready) ...[
            e(SectionHeader(title: l.favoritesTitle)),
            const SizedBox(height: 6),
            e(_favoritesRow(l, apps, state)),
            const SizedBox(height: 20),
          ],
          e(
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                RemoteKey(
                  key: const Key('powerKey'),
                  onPressed: _power,
                  semanticLabel: l.powerLabel,
                  icon: Icons.power_settings_new_rounded,
                  tone: KeyTone.danger,
                ),
                RemoteKey(
                  key: const Key('inputsKey'),
                  onPressed: _can(DeviceCapability.inputSwitch) && inputs.isNotEmpty ? _showInputs : null,
                  semanticLabel: l.inputsTitle,
                  icon: Icons.input_rounded,
                ),
                RemoteKey(
                  key: const Key('keyboardKey'),
                  onPressed: _can(DeviceCapability.textInput) ? _showKeyboard : null,
                  semanticLabel: l.keyboardTitle,
                  icon: Icons.keyboard_alt_outlined,
                ),
                RemoteKey(
                  key: const Key('sleepKey'),
                  // Only explicit power-off: a toggle could turn a TV on.
                  onPressed: _supported(DeviceCapability.powerOff) ? _openSleepSheet : null,
                  semanticLabel: l.sleepTimerTitle,
                  icon: _sleepAt == null ? Icons.bedtime_outlined : Icons.bedtime_rounded,
                  active: _sleepAt != null,
                ),
                RemoteKey(
                  key: const Key('homeKey'),
                  onPressed: _cmd(const Navigate(NavigationKey.home)),
                  semanticLabel: l.home,
                  icon: Icons.home_rounded,
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          e(
            SegmentedButton<_Mode>(
              segments: [
                ButtonSegment(
                  value: _Mode.buttons,
                  label: Text(l.modeButtons),
                  icon: const Icon(Icons.gamepad_outlined),
                ),
                ButtonSegment(
                  value: _Mode.touchpad,
                  label: Text(l.modeTouchpad),
                  icon: const Icon(Icons.touch_app_outlined),
                ),
              ],
              selected: {_mode},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
          ),
          const SizedBox(height: 22),
          e(
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 320),
              switchInCurve: Curves.easeOutBack,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: ScaleTransition(scale: Tween(begin: 0.92, end: 1.0).animate(a), child: child),
              ),
              child: _mode == _Mode.buttons
                  ? DPad(
                      key: const ValueKey('dpad'),
                      onUp: _cmd(const Navigate(NavigationKey.up)),
                      onDown: _cmd(const Navigate(NavigationKey.down)),
                      onLeft: _cmd(const Navigate(NavigationKey.left)),
                      onRight: _cmd(const Navigate(NavigationKey.right)),
                      onOk: _cmd(const Navigate(NavigationKey.ok)),
                      okLabel: l.ok,
                      labels: (l.navUp, l.navDown, l.navLeft, l.navRight),
                    )
                  : Column(
                      key: const ValueKey('pad'),
                      children: [
                        Touchpad(
                          hint: l.touchpadHint,
                          onMove: _can(DeviceCapability.pointer) ? (dx, dy) => _send(PointerMove(dx, dy)) : null,
                          onScroll: _can(DeviceCapability.pointer) ? (dx, dy) => _send(PointerScroll(dx, dy)) : null,
                          onClick: _cmd(const PointerClick()),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            RemoteKey(
                              onPressed: _cmd(const Navigate(NavigationKey.back)),
                              semanticLabel: l.back,
                              icon: Icons.undo_rounded,
                              size: 52,
                            ),
                            RemoteKey(
                              onPressed: _cmd(const PointerClick()),
                              semanticLabel: l.ok,
                              label: l.ok,
                              size: 52,
                              tone: KeyTone.accent,
                            ),
                            RemoteKey(
                              onPressed: _cmd(const Navigate(NavigationKey.home)),
                              semanticLabel: l.home,
                              icon: Icons.home_rounded,
                              size: 52,
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 26),
          e(
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Rocker(
                  label: state.volume == null ? l.volLabel : '${l.volLabel} ${state.volume}',
                  upLabel: l.volumeUp,
                  downLabel: l.volumeDown,
                  upKey: const Key('volUpKey'),
                  downKey: const Key('volDownKey'),
                  onUp: _cmd(const VolumeStep(StepDirection.up)),
                  onDown: _cmd(const VolumeStep(StepDirection.down)),
                ),
                Column(
                  children: [
                    RemoteKey(
                      key: const Key('backKey'),
                      onPressed: _cmd(const Navigate(NavigationKey.back)),
                      semanticLabel: l.back,
                      icon: Icons.undo_rounded,
                      size: 58,
                    ),
                    const SizedBox(height: 14),
                    RemoteKey(
                      key: const Key('muteKey'),
                      onPressed: switch (_pick([SetMute(!muted), const ToggleMute()])) {
                        final cmd? => () => _send(cmd),
                        null => null,
                      },
                      semanticLabel: muted ? l.unmute : l.mute,
                      icon: muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                      active: muted,
                      size: 58,
                    ),
                  ],
                ),
                Rocker(
                  label: l.chLabel,
                  upLabel: l.channelUp,
                  downLabel: l.channelDown,
                  onUp: _cmd(const ChannelStep(StepDirection.up)),
                  onDown: _cmd(const ChannelStep(StepDirection.down)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 26),
          e(
            Directionality(
              // Transport controls follow the media timeline, which is LTR.
              textDirection: TextDirection.ltr,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final action in _mediaActions())
                    RemoteKey(
                      key: Key('media-${action.name}'),
                      onPressed: _cmd(MediaControl(action)),
                      semanticLabel: switch (action) {
                        MediaAction.rewind => l.rewind,
                        MediaAction.play => l.play,
                        MediaAction.pause => l.pause,
                        MediaAction.playPause => '${l.play} / ${l.pause}',
                        MediaAction.fastForward => l.fastForward,
                        MediaAction.stop => l.stop,
                      },
                      icon: switch (action) {
                        MediaAction.rewind => Icons.fast_rewind_rounded,
                        MediaAction.play => Icons.play_arrow_rounded,
                        MediaAction.pause => Icons.pause_rounded,
                        MediaAction.playPause => Icons.play_circle_outline_rounded,
                        MediaAction.fastForward => Icons.fast_forward_rounded,
                        MediaAction.stop => Icons.stop_rounded,
                      },
                      size: 56,
                    ),
                ],
              ),
            ),
          ),
          if (inputs.isNotEmpty && _ready) ...[
            const SizedBox(height: 28),
            e(SectionHeader(title: l.inputsTitle)),
            const SizedBox(height: 6),
            e(
              InputChips(
                inputs: inputs,
                currentId: state.currentInputId,
                onSelect: _can(DeviceCapability.inputSwitch) ? (i) => _send(SwitchInput(i.id)) : null,
              ),
            ),
          ],
          if (apps.isNotEmpty && _ready) ...[
            const SizedBox(height: 22),
            e(
              SectionHeader(
                title: l.appsTitle,
                action: l.seeAll,
                actionKey: const Key('seeAllApps'),
                onAction: () => showAppsGrid(
                  context,
                  apps: apps,
                  currentAppId: state.currentAppId,
                  icons: _icons,
                  onLaunch: (a) => _send(LaunchApp(a.id)),
                  favoritesChanged: c,
                  isFavorite: c.isFavorite,
                  onToggleFavorite: c.toggleFavorite,
                ),
              ),
            ),
            const SizedBox(height: 6),
            e(
              SizedBox(
                height: 96,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: apps.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) => AppTile(
                    app: apps[i],
                    icons: _icons,
                    running: apps[i].id == state.currentAppId,
                    favorite: c.isFavorite(apps[i].id),
                    onTap: _cmd(LaunchApp(apps[i].id)),
                    onLongPress: () => _toggleFavorite(apps[i].id),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- parts --

class _Header extends StatelessWidget {
  const _Header({
    required this.controller,
    required this.onChangeTv,
    required this.onToggleLocale,
    required this.onOpenDiagnostics,
    required this.onForget,
  });

  final DiagnosticsController controller;
  final VoidCallback onChangeTv, onToggleLocale, onOpenDiagnostics;
  final VoidCallback? onForget;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final conn = controller.connection;
    final s = conn?.state;
    final (color, status) = switch (s?.connection) {
      null => (OmnivoColors.textMuted, l.statusNotConnected),
      ConnectionStatus.connected => (OmnivoColors.success, l.statusConnected),
      ConnectionStatus.connecting => (OmnivoColors.warning, l.statusConnecting),
      _ => (OmnivoColors.danger, l.statusNotConnected),
    };
    final title = conn == null
        ? l.productTitle
        : conn.device.isSimulated
        ? l.demoTv
        : (s?.info.name ?? conn.device.name);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
      child: Row(
        children: [
          const TvGlyph(size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              key: const Key('changeTv'),
              borderRadius: BorderRadius.circular(12),
              onTap: onChangeTv,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                        ),
                      ),
                      const Icon(Icons.expand_more_rounded, color: OmnivoColors.textMuted),
                    ],
                  ),
                  Row(
                    children: [
                      PulseDot(color: color, pulsing: s?.connection == ConnectionStatus.connecting),

                      Text(status, style: const TextStyle(color: OmnivoColors.textMuted, fontSize: 13)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            key: const Key('menu'),
            icon: const Icon(Icons.more_vert_rounded),
            color: OmnivoColors.surfaceHigh,
            onSelected: (v) => switch (v) {
              'tv' => onChangeTv(),
              'lang' => onToggleLocale(),
              'diag' => onOpenDiagnostics(),
              'forget' => onForget?.call(),
              _ => null,
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'tv', child: Text(l.changeTvMenu)),
              PopupMenuItem(key: const Key('menuLanguage'), value: 'lang', child: Text(l.languageMenu)),
              PopupMenuItem(key: const Key('menuDiagnostics'), value: 'diag', child: Text(l.diagnosticsMenu)),
              if (onForget != null) PopupMenuItem(value: 'forget', child: Text(l.forgetTvMenu)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shown only when something needs the user: connecting, offline, pairing.
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.controller, required this.onRetry});
  final DiagnosticsController controller;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final s = controller.connection!.state;
    Widget? body;
    if (s.connection == ConnectionStatus.connecting) {
      body = Row(
        children: [
          const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 14),
          Expanded(child: Text(l.statusConnecting)),
        ],
      );
    } else if (s.connection != ConnectionStatus.connected) {
      body = _Message(
        icon: Icons.wifi_off_rounded,
        color: OmnivoColors.danger,
        text: l.tvUnreachable,
        action: TextButton(key: const Key('retryButton'), onPressed: onRetry, child: Text(l.tryAgain)),
      );
    } else if (s.pairing == PairingStatus.awaitingUserApproval ||
        s.pairing == PairingStatus.awaitingPin ||
        controller.pairingInProgress) {
      body = _Message(
        icon: Icons.tv_rounded,
        color: OmnivoColors.accent,
        text: s.pairing == PairingStatus.awaitingPin ? l.pinWaiting : l.pairWaiting,
        busy: true,
        action: TextButton(onPressed: controller.cancelPairing, child: Text(l.cancel)),
      );
    } else if (controller.connection!.pairing != null && s.pairing != PairingStatus.paired) {
      final failed = s.pairing != PairingStatus.unpaired;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.pairTitle, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(failed ? l.pairDidNotComplete : l.pairBody, style: const TextStyle(color: OmnivoColors.textMuted)),
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('pairButton'),
            onPressed: () => controller.pair(pin: pinProviderFor(context)),
            child: Text(l.pair),
          ),
        ],
      );
    }
    if (body == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: OmnivoColors.surface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: OmnivoColors.outline),
        ),
        child: body,
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.color, required this.text, this.action, this.busy = false});
  final IconData icon;
  final Color color;
  final String text;
  final Widget? action;
  final bool busy;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      busy
          ? SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: color))
          : Icon(icon, color: color),
      const SizedBox(width: 12),
      Expanded(child: Text(text)),
      ?action,
    ],
  );
}

class _ConnectHero extends StatelessWidget {
  const _ConnectHero({super.key, required this.onChoose});
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const FloatingGlyph(size: 170, child: TvGlyph(size: 104)),
          const SizedBox(height: 28),
          Text(
            l.connectYourTv,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Text(
            l.connectYourTvBody,
            textAlign: TextAlign.center,
            style: const TextStyle(color: OmnivoColors.textMuted, fontSize: 15),
          ),
          const SizedBox(height: 32),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('chooseTvButton'),
              onPressed: onChoose,
              icon: const Icon(Icons.search_rounded),
              label: Text(l.chooseTv),
            ),
          ),
        ],
      ),
    );
  }
}

class _ListSheet extends StatelessWidget {
  const _ListSheet({required this.title, required this.items});
  final String title;
  final List<({Key key, IconData icon, String label, bool selected, VoidCallback onTap})> items;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        ),
        for (final i in items)
          ListTile(
            key: i.key,
            leading: Icon(i.icon, color: i.selected ? OmnivoColors.accent : OmnivoColors.textMuted),
            title: Text(i.label),
            trailing: i.selected ? const Icon(Icons.check_circle_rounded, color: OmnivoColors.accent) : null,
            onTap: i.onTap,
          ),
        const SizedBox(height: 12),
      ],
    ),
  );
}
