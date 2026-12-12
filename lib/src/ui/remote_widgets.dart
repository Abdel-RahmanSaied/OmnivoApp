import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'remote_sections.dart' show syncMotion;
import 'theme.dart';

enum KeyTone { normal, accent, danger }

/// A physical-feeling remote key: shrinks slightly and ticks the haptic
/// engine on press. With [repeat], holding the key repeats [onPressed]
/// (volume/channel), like a real remote.
class RemoteKey extends StatefulWidget {
  const RemoteKey({
    super.key,
    required this.onPressed,
    required this.semanticLabel,
    this.icon,
    this.label,
    this.size = 64,
    this.tone = KeyTone.normal,
    this.circle = true,
    this.repeat = false,
    this.active = false,
  });

  final VoidCallback? onPressed;
  final String semanticLabel;
  final IconData? icon;
  final String? label;
  final double size;
  final KeyTone tone;
  final bool circle;
  final bool repeat;

  /// Highlighted state (e.g. muted).
  final bool active;

  @override
  State<RemoteKey> createState() => _RemoteKeyState();
}

class _RemoteKeyState extends State<RemoteKey> {
  bool _down = false;
  Timer? _repeatDelay;
  Timer? _repeatTimer;

  void _fire() {
    HapticFeedback.selectionClick();
    widget.onPressed?.call();
  }

  void _start() {
    if (widget.onPressed == null) return;
    setState(() => _down = true);
    _fire();
    if (widget.repeat) {
      _repeatDelay = Timer(const Duration(milliseconds: 450), () {
        _repeatTimer = Timer.periodic(const Duration(milliseconds: 160), (_) => _fire());
      });
    }
  }

  void _end() {
    _repeatDelay?.cancel();
    _repeatTimer?.cancel();
    if (mounted && _down) setState(() => _down = false);
  }

  @override
  void dispose() {
    _repeatDelay?.cancel();
    _repeatTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final fg = switch (widget.tone) {
      _ when !enabled => OmnivoColors.textMuted.withValues(alpha: 0.45),
      KeyTone.danger => OmnivoColors.danger,
      KeyTone.accent => const Color(0xFF00131D),
      KeyTone.normal => widget.active ? OmnivoColors.accent : OmnivoColors.text,
    };
    final radius = widget.circle ? widget.size / 2 : 18.0;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        onTapDown: (_) => _start(),
        onTapUp: (_) => _end(),
        onTapCancel: _end,
        child: AnimatedScale(
          scale: _down ? 0.92 : 1,
          duration: const Duration(milliseconds: 90),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.circle ? widget.size : null,
            height: widget.size,
            constraints: widget.circle ? null : BoxConstraints(minWidth: widget.size),
            padding: widget.circle ? null : const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              gradient: widget.tone == KeyTone.accent && enabled
                  ? OmnivoColors.accentGradient
                  : OmnivoColors.keyGradient,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: widget.active || (_down && enabled)
                    ? OmnivoColors.accent.withValues(alpha: 0.7)
                    : OmnivoColors.outline,
              ),
              boxShadow: [
                const BoxShadow(color: Color(0x66000000), blurRadius: 12, offset: Offset(0, 6)),
                if (widget.tone == KeyTone.accent && enabled)
                  BoxShadow(color: OmnivoColors.accent.withValues(alpha: 0.35), blurRadius: 24),
              ],
            ),
            alignment: Alignment.center,
            child: widget.icon != null
                ? Icon(widget.icon, color: fg, size: widget.size * 0.4)
                : Text(
                    widget.label ?? '',
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 15),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Circular direction pad. Always laid out LTR: "left" means the TV's left,
/// whatever the UI language (an Arabic UI must not swap arrow keys).
class DPad extends StatelessWidget {
  const DPad({
    super.key,
    required this.onUp,
    required this.onDown,
    required this.onLeft,
    required this.onRight,
    required this.onOk,
    required this.okLabel,
    required this.labels,
    this.size = 248,
  });

  final VoidCallback? onUp, onDown, onLeft, onRight, onOk;
  final String okLabel;

  /// Accessibility labels: up, down, left, right.
  final (String, String, String, String) labels;
  final double size;

  @override
  Widget build(BuildContext context) {
    final arrow = size * 0.27;
    final center = size * 0.38;
    Widget dir(Key key, IconData icon, VoidCallback? cb, String label) =>
        _ArrowZone(key: key, icon: icon, onPressed: cb, size: arrow, label: label);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const RadialGradient(colors: [Color(0xFF1A2232), Color(0xFF0F151F)]),
          border: Border.all(color: OmnivoColors.outline, width: 1.2),
          boxShadow: [
            const BoxShadow(color: Color(0x88000000), blurRadius: 30, offset: Offset(0, 14)),
            BoxShadow(color: OmnivoColors.accent.withValues(alpha: 0.10), blurRadius: 40, spreadRadius: 2),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Thin accent ring: makes the pad read as "the" primary control.
            Container(
              width: size * 0.86,
              height: size * 0.86,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: OmnivoColors.accent.withValues(alpha: 0.18)),
              ),
            ),
            Positioned(top: 6, child: dir(const Key('navUp'), Icons.keyboard_arrow_up_rounded, onUp, labels.$1)),
            Positioned(
              bottom: 6,
              child: dir(const Key('navDown'), Icons.keyboard_arrow_down_rounded, onDown, labels.$2),
            ),
            Positioned(left: 6, child: dir(const Key('navLeft'), Icons.keyboard_arrow_left_rounded, onLeft, labels.$3)),
            Positioned(
              right: 6,
              child: dir(const Key('navRight'), Icons.keyboard_arrow_right_rounded, onRight, labels.$4),
            ),
            Breathing(
              size: center,
              active: onOk != null,
              child: RemoteKey(
                key: const Key('navOk'),
                onPressed: onOk,
                semanticLabel: okLabel,
                label: okLabel,
                size: center,
                tone: KeyTone.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArrowZone extends StatefulWidget {
  const _ArrowZone({super.key, required this.icon, required this.onPressed, required this.size, required this.label});
  final IconData icon;
  final VoidCallback? onPressed;
  final double size;
  final String label;

  @override
  State<_ArrowZone> createState() => _ArrowZoneState();
}

class _ArrowZoneState extends State<_ArrowZone> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    return Semantics(
      button: true,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled
            ? (_) {
                setState(() => _down = true);
                HapticFeedback.selectionClick();
                widget.onPressed!();
              }
            : null,
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _down ? OmnivoColors.accent.withValues(alpha: 0.14) : Colors.transparent,
          ),
          child: Icon(
            widget.icon,
            size: widget.size * 0.62,
            color: !enabled
                ? OmnivoColors.textMuted.withValues(alpha: 0.4)
                : _down
                ? OmnivoColors.accent
                : OmnivoColors.text,
          ),
        ),
      ),
    );
  }
}

/// Vertical +/– rocker (volume, channel). Holding repeats.
class Rocker extends StatelessWidget {
  const Rocker({
    super.key,
    required this.label,
    required this.onUp,
    required this.onDown,
    required this.upLabel,
    required this.downLabel,
    this.upKey,
    this.downKey,
  });

  final String label;
  final VoidCallback? onUp, onDown;
  final String upLabel, downLabel;
  final Key? upKey, downKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 76,
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        gradient: OmnivoColors.keyGradient,
        borderRadius: BorderRadius.circular(38),
        border: Border.all(color: OmnivoColors.outline),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 14, offset: Offset(0, 6))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RockerHalf(key: upKey, icon: Icons.add_rounded, onPressed: onUp, label: upLabel),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              label,
              style: const TextStyle(
                color: OmnivoColors.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
              ),
            ),
          ),
          _RockerHalf(key: downKey, icon: Icons.remove_rounded, onPressed: onDown, label: downLabel),
        ],
      ),
    );
  }
}

class _RockerHalf extends StatelessWidget {
  const _RockerHalf({super.key, required this.icon, required this.onPressed, required this.label});
  final IconData icon;
  final VoidCallback? onPressed;
  final String label;

  @override
  Widget build(BuildContext context) =>
      RemoteKey(onPressed: onPressed, semanticLabel: label, icon: icon, size: 62, repeat: true);
}

/// Trackpad for the TV's on-screen pointer. One finger moves, two fingers
/// scroll, tap clicks. Moves are coalesced and sent at most every 40 ms so a
/// fast swipe does not flood the TV socket. A ripple marks each tap.
class Touchpad extends StatefulWidget {
  const Touchpad({super.key, required this.onMove, required this.onClick, required this.hint, this.onScroll});
  final void Function(int dx, int dy)? onMove;
  final void Function(int dx, int dy)? onScroll;
  final VoidCallback? onClick;
  final String hint;

  @override
  State<Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<Touchpad> with SingleTickerProviderStateMixin {
  double _dx = 0, _dy = 0, _sy = 0;
  Timer? _flush;
  Offset? _tapAt;
  bool _touching = false;
  late final _ripple = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  void _queue(Offset delta, {required bool scroll}) {
    if (scroll) {
      _sy += delta.dy;
    } else {
      _dx += delta.dx * 1.6;
      _dy += delta.dy * 1.6;
    }
    _flush ??= Timer(const Duration(milliseconds: 40), () {
      _flush = null;
      final x = _dx.round().clamp(-60, 60), y = _dy.round().clamp(-60, 60);
      final sy = (_sy / 6).round().clamp(-10, 10);
      _dx = 0;
      _dy = 0;
      if (sy != 0) _sy = 0;
      if (x != 0 || y != 0) widget.onMove?.call(x, y);
      if (sy != 0) widget.onScroll?.call(0, -sy);
    });
  }

  @override
  void dispose() {
    _flush?.cancel();
    _ripple.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('touchpad'),
      onScaleStart: (_) => setState(() => _touching = true),
      onScaleUpdate: widget.onMove == null
          ? null
          : (d) => _queue(d.focalPointDelta, scroll: d.pointerCount >= 2 && widget.onScroll != null),
      onScaleEnd: (_) => setState(() => _touching = false),
      onTapUp: widget.onClick == null
          ? null
          : (d) {
              HapticFeedback.lightImpact();
              setState(() => _tapAt = d.localPosition);
              _ripple.forward(from: 0);
              widget.onClick!();
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 248,
        decoration: BoxDecoration(
          color: OmnivoColors.surface,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: _touching ? OmnivoColors.accent.withValues(alpha: 0.6) : OmnivoColors.outline),
          boxShadow: [if (_touching) BoxShadow(color: OmnivoColors.accent.withValues(alpha: 0.18), blurRadius: 30)],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Center(
              child: AnimatedOpacity(
                opacity: _touching ? 0.25 : 1,
                duration: const Duration(milliseconds: 200),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.touch_app_outlined, color: OmnivoColors.accent.withValues(alpha: 0.7), size: 36),
                    const SizedBox(height: 10),
                    Text(widget.hint, style: const TextStyle(color: OmnivoColors.textMuted)),
                  ],
                ),
              ),
            ),
            if (_tapAt != null)
              AnimatedBuilder(
                animation: _ripple,
                builder: (_, _) {
                  final t = Curves.easeOut.transform(_ripple.value);
                  final r = 12 + 60 * t;
                  return Positioned(
                    left: _tapAt!.dx - r,
                    top: _tapAt!.dy - r,
                    child: Container(
                      width: r * 2,
                      height: r * 2,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: OmnivoColors.accent.withValues(alpha: 0.7 * (1 - t)), width: 2),
                        color: OmnivoColors.accent.withValues(alpha: 0.12 * (1 - t)),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// Slow "breathing" glow around the primary key while the remote is live.
class Breathing extends StatefulWidget {
  const Breathing({super.key, required this.child, required this.size, this.active = true});
  final Widget child;
  final double size;
  final bool active;

  @override
  State<Breathing> createState() => _BreathingState();
}

class _BreathingState extends State<Breathing> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncMotion(context, _c, run: widget.active, reverse: true);
  }

  @override
  void didUpdateWidget(Breathing old) {
    super.didUpdateWidget(old);
    syncMotion(context, _c, run: widget.active, reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active || MediaQuery.of(context).disableAnimations) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final t = Curves.easeInOut.transform(_c.value);
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: OmnivoColors.accent.withValues(alpha: 0.15 + 0.25 * t),
                blurRadius: 18 + 22 * t,
                spreadRadius: 1 + 5 * t,
              ),
            ],
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
