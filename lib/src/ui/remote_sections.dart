import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omnivo_core/omnivo_core.dart';

import '../../l10n/gen/app_localizations.dart';
import 'app_tiles.dart';
import 'theme.dart';

// ------------------------------------------------------------ animation --

/// Starts/stops a looping [controller] according to the system "Reduce
/// Motion" setting (iOS Settings → Accessibility → Motion).
void syncMotion(BuildContext context, AnimationController controller, {bool run = true, bool reverse = false}) {
  final allowed = run && !MediaQuery.of(context).disableAnimations;
  if (allowed && !controller.isAnimating) {
    controller.repeat(reverse: reverse);
  } else if (!allowed && controller.isAnimating) {
    controller
      ..stop()
      ..value = 0;
  }
}

/// Fades and slides its child up once, after [index] × 60 ms, so remote
/// sections arrive one after another instead of all at once.
class Entrance extends StatelessWidget {
  const Entrance({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final i = index.clamp(0, 6);
    if (MediaQuery.of(context).disableAnimations) return child;
    final total = 380 + i * 60;
    final start = i * 60 / total;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(start, 1, curve: Curves.easeOutCubic),
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 24 * (1 - t)), child: child),
      ),
      child: child,
    );
  }
}

/// Small status dot that breathes while [pulsing] (connecting / live).
class PulseDot extends StatefulWidget {
  const PulseDot({super.key, required this.color, this.pulsing = false, this.size = 8});
  final Color color;
  final bool pulsing;
  final double size;

  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncMotion(context, _c, run: widget.pulsing);
  }

  @override
  void didUpdateWidget(PulseDot old) {
    super.didUpdateWidget(old);
    syncMotion(context, _c, run: widget.pulsing);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox.square(
      dimension: s * 2.4,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Stack(
          alignment: Alignment.center,
          children: [
            if (widget.pulsing)
              Container(
                width: s * (1 + 1.4 * _c.value),
                height: s * (1 + 1.4 * _c.value),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withValues(alpha: 0.45 * (1 - _c.value)),
                ),
              ),
            Container(
              width: s,
              height: s,
              decoration: BoxDecoration(
                color: widget.color,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: widget.color.withValues(alpha: 0.6), blurRadius: 6)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Slowly drifting radial glows behind the remote — depth without noise.
class AmbientBackground extends StatefulWidget {
  const AmbientBackground({super.key, required this.child});
  final Widget child;

  @override
  State<AmbientBackground> createState() => _AmbientBackgroundState();
}

class _AmbientBackgroundState extends State<AmbientBackground> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 14));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncMotion(context, _c);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Respect "Reduce Motion": keep the glows, stop the drift.
    final still = MediaQuery.of(context).disableAnimations;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final a = still ? 0.0 : _c.value * 2 * math.pi;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(-0.6 + 0.25 * math.sin(a), -0.75 + 0.1 * math.cos(a)),
              radius: 1.1,
              colors: [OmnivoColors.accentDeep.withValues(alpha: 0.16), Colors.transparent],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0.8 + 0.15 * math.cos(a), 0.4 + 0.2 * math.sin(a)),
                radius: 0.9,
                colors: [OmnivoColors.accent.withValues(alpha: 0.08), Colors.transparent],
              ),
            ),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Gently floating hero glyph with a slowly rotating accent ring.
class FloatingGlyph extends StatefulWidget {
  const FloatingGlyph({super.key, required this.child, this.size = 160});
  final Widget child;
  final double size;

  @override
  State<FloatingGlyph> createState() => _FloatingGlyphState();
}

class _FloatingGlyphState extends State<FloatingGlyph> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 4));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncMotion(context, _c);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.of(context).disableAnimations;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final t = still ? 0.0 : _c.value;
        return SizedBox.square(
          dimension: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.rotate(
                angle: t * 2 * math.pi,
                child: Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: SweepGradient(
                      colors: [
                        OmnivoColors.accent.withValues(alpha: 0),
                        OmnivoColors.accent.withValues(alpha: 0.5),
                        OmnivoColors.accentDeep.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
              Container(
                width: widget.size - 4,
                height: widget.size - 4,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: OmnivoColors.background),
              ),
              Transform.translate(offset: Offset(0, 6 * math.sin(t * 2 * math.pi)), child: child),
            ],
          ),
        );
      },
      child: widget.child,
    );
  }
}

// ---------------------------------------------------------- now playing --

/// What's on the TV right now + live volume. Cross-fades when the app or
/// input changes; the volume bar animates to new levels.
class NowPlayingCard extends StatelessWidget {
  const NowPlayingCard({super.key, required this.state, required this.icons, required this.onVolumeTap});

  final DeviceState state;
  final ItemIconSource? icons;
  final VoidCallback? onVolumeTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final apps = state.apps ?? const <NamedItem>[];
    final inputs = state.inputs ?? const <NamedItem>[];
    final app = apps.where((a) => a.id == state.currentAppId).firstOrNull;
    final input = inputs.where((i) => i.id == state.currentInputId).firstOrNull;
    final title = input?.label ?? app?.label ?? l.homeScreen;
    final muted = state.muted ?? false;
    final volume = state.volume;
    final key = '${state.currentAppId}|${state.currentInputId}';

    final Widget artwork = input != null
        ? Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(gradient: OmnivoColors.accentGradient, borderRadius: BorderRadius.circular(16)),
            child: const Icon(Icons.settings_input_hdmi_rounded, color: Color(0xFF00131D)),
          )
        : app != null
        ? AppIcon(
            app: app,
            icons: icons,
            running: false,
            size: 52,
            fallback: appLetterTile(
              app.label.characters.first.toUpperCase(),
              (app.id.hashCode % 360).abs().toDouble(),
              size: 52,
            ),
          )
        : Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: OmnivoColors.surfaceHigh, borderRadius: BorderRadius.circular(16)),
            child: const Icon(Icons.home_rounded, color: OmnivoColors.textMuted),
          );

    return Container(
      key: const Key('nowPlaying'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: OmnivoColors.surface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: OmnivoColors.outline),
      ),
      child: Row(
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 400),
            transitionBuilder: (child, a) => ScaleTransition(
              scale: Tween(begin: 0.8, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutBack)),
              child: FadeTransition(opacity: a, child: child),
            ),
            child: KeyedSubtree(key: ValueKey(key), child: artwork),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const PulseDot(color: OmnivoColors.success, pulsing: true, size: 6),
                    Text(
                      l.onTv,
                      style: const TextStyle(
                        color: OmnivoColors.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  layoutBuilder: (cur, prev) =>
                      Stack(alignment: AlignmentDirectional.centerStart, children: [...prev, ?cur]),
                  child: Text(
                    title,
                    key: ValueKey(title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          if (volume != null)
            InkWell(
              key: const Key('volumeChip'),
              borderRadius: BorderRadius.circular(16),
              onTap: onVolumeTap,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Column(
                  children: [
                    Icon(
                      muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                      size: 20,
                      color: muted ? OmnivoColors.danger : OmnivoColors.accent,
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: 56,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: muted ? 0 : volume / 100),
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, _) => ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: v,
                            minHeight: 5,
                            backgroundColor: OmnivoColors.outline,
                            color: OmnivoColors.accent,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('$volume', style: const TextStyle(fontSize: 12, color: OmnivoColors.textMuted)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// --------------------------------------------------------------- inputs --

class InputChips extends StatelessWidget {
  const InputChips({super.key, required this.inputs, required this.currentId, required this.onSelect});
  final List<NamedItem> inputs;
  final String? currentId;
  final void Function(NamedItem)? onSelect;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: inputs.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (_, i) {
        final input = inputs[i];
        final selected = input.id == currentId;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          decoration: BoxDecoration(
            gradient: selected ? OmnivoColors.accentGradient : null,
            color: selected ? null : OmnivoColors.surfaceHigh,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: selected ? Colors.transparent : OmnivoColors.outline),
          ),
          child: InkWell(
            key: Key('inputChip-${input.id}'),
            borderRadius: BorderRadius.circular(22),
            onTap: onSelect == null
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    onSelect!(input);
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.settings_input_hdmi_rounded,
                    size: 18,
                    color: selected ? const Color(0xFF00131D) : OmnivoColors.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    input.label,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: selected ? const Color(0xFF00131D) : OmnivoColors.text,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

// ----------------------------------------------------------------- apps --

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.action, this.onAction, this.actionKey});
  final String title;
  final String? action;
  final VoidCallback? onAction;
  final Key? actionKey;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      ),
      if (action != null) TextButton(key: actionKey, onPressed: onAction, child: Text(action!)),
    ],
  );
}

Future<void> showAppsGrid(
  BuildContext context, {
  required List<NamedItem> apps,
  required String? currentAppId,
  required ItemIconSource? icons,
  required void Function(NamedItem) onLaunch,
  Listenable? favoritesChanged,
  bool Function(String appId)? isFavorite,
  void Function(String appId)? onToggleFavorite,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (ctx) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.75,
    maxChildSize: 0.95,
    builder: (_, scroll) => _AppsGrid(
      apps: apps,
      currentAppId: currentAppId,
      icons: icons,
      scroll: scroll,
      favoritesChanged: favoritesChanged,
      isFavorite: isFavorite,
      onToggleFavorite: onToggleFavorite,
      onLaunch: (a) {
        Navigator.pop(ctx);
        onLaunch(a);
      },
    ),
  ),
);

class _AppsGrid extends StatefulWidget {
  const _AppsGrid({
    required this.apps,
    required this.currentAppId,
    required this.icons,
    required this.scroll,
    required this.onLaunch,
    this.favoritesChanged,
    this.isFavorite,
    this.onToggleFavorite,
  });
  final List<NamedItem> apps;
  final String? currentAppId;
  final ItemIconSource? icons;
  final ScrollController scroll;
  final void Function(NamedItem) onLaunch;
  final Listenable? favoritesChanged;
  final bool Function(String appId)? isFavorite;
  final void Function(String appId)? onToggleFavorite;

  @override
  State<_AppsGrid> createState() => _AppsGridState();
}

class _AppsGridState extends State<_AppsGrid> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final q = _q.trim().toLowerCase();
    final shown = q.isEmpty ? widget.apps : widget.apps.where((a) => a.label.toLowerCase().contains(q)).toList();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l.appsTitle,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Text('${widget.apps.length}', style: const TextStyle(color: OmnivoColors.textMuted)),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('appSearch'),
            decoration: InputDecoration(hintText: l.searchApps, prefixIcon: const Icon(Icons.search_rounded)),
            onChanged: (v) => setState(() => _q = v),
          ),
          if (widget.onToggleFavorite != null) ...[
            const SizedBox(height: 8),
            Text(l.favoritesHint, style: const TextStyle(color: OmnivoColors.textMuted, fontSize: 12)),
          ],
          const SizedBox(height: 16),
          Expanded(
            child: GridView.builder(
              controller: widget.scroll,
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 92,
                mainAxisExtent: 100,
                crossAxisSpacing: 8,
                mainAxisSpacing: 12,
              ),
              itemCount: shown.length,
              itemBuilder: (_, i) => Entrance(
                index: math.min(i, 12),
                child: Center(
                  child: ListenableBuilder(
                    // Rebuild the star badge live when a pin changes.
                    listenable: widget.favoritesChanged ?? const AlwaysStoppedAnimation(0),
                    builder: (_, _) => AppTile(
                      app: shown[i],
                      icons: widget.icons,
                      running: shown[i].id == widget.currentAppId,
                      favorite: widget.isFavorite?.call(shown[i].id) ?? false,
                      onTap: () => widget.onLaunch(shown[i]),
                      onLongPress: widget.onToggleFavorite == null
                          ? null
                          : () {
                              HapticFeedback.mediumImpact();
                              widget.onToggleFavorite!(shown[i].id);
                            },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --------------------------------------------------------------- volume --

Future<void> showVolumeSheet(
  BuildContext context, {
  required int initial,
  required bool muted,
  required void Function(int level) onSet,
  required VoidCallback onToggleMute,
}) => showModalBottomSheet<void>(
  context: context,
  builder: (_) => _VolumeSheet(initial: initial, muted: muted, onSet: onSet, onToggleMute: onToggleMute),
);

class _VolumeSheet extends StatefulWidget {
  const _VolumeSheet({required this.initial, required this.muted, required this.onSet, required this.onToggleMute});
  final int initial;
  final bool muted;
  final void Function(int) onSet;
  final VoidCallback onToggleMute;

  @override
  State<_VolumeSheet> createState() => _VolumeSheetState();
}

class _VolumeSheetState extends State<_VolumeSheet> {
  late double _v = widget.initial.toDouble();
  late bool _muted = widget.muted;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l.volumeTitle,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                  child: Text(
                    '${_v.round()}',
                    key: ValueKey(_v.round()),
                    style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: OmnivoColors.accent),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  onPressed: () {
                    setState(() => _muted = !_muted);
                    widget.onToggleMute();
                  },
                  icon: Icon(
                    _muted ? Icons.volume_off_rounded : Icons.volume_mute_rounded,
                    color: _muted ? OmnivoColors.danger : OmnivoColors.textMuted,
                  ),
                ),
                Expanded(
                  child: Slider(
                    key: const Key('volumeSlider'),
                    value: _v,
                    max: 100,
                    divisions: 100,
                    onChanged: (v) {
                      if (v.round() != _v.round()) HapticFeedback.selectionClick();
                      setState(() => _v = v);
                    },
                    // One command when the finger lifts — not one per pixel.
                    onChangeEnd: (v) => widget.onSet(v.round()),
                  ),
                ),
                const Icon(Icons.volume_up_rounded, color: OmnivoColors.textMuted),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Floating pill that slides in when the TV volume changes.
class VolumeOverlay extends StatelessWidget {
  const VolumeOverlay({super.key, required this.visible, required this.volume, required this.muted});
  final bool visible;
  final int? volume;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedSlide(
        offset: visible ? Offset.zero : const Offset(0, -1.5),
        duration: const Duration(milliseconds: 280),
        curve: visible ? Curves.easeOutBack : Curves.easeIn,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: OmnivoColors.surfaceHigh,
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: OmnivoColors.accent.withValues(alpha: 0.4)),
              boxShadow: [BoxShadow(color: OmnivoColors.accent.withValues(alpha: 0.25), blurRadius: 24)],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  color: muted ? OmnivoColors.danger : OmnivoColors.accent,
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 140,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: muted ? 0 : (volume ?? 0) / 100),
                    duration: const Duration(milliseconds: 250),
                    builder: (_, v, _) => ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: v,
                        minHeight: 6,
                        backgroundColor: OmnivoColors.outline,
                        color: OmnivoColors.accent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 26,
                  child: Text(
                    '${volume ?? ''}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
