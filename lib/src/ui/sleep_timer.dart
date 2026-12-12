import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import 'theme.dart';

/// Durations offered by the sleep timer sheet, in minutes.
const sleepTimerChoices = [15, 30, 45, 60, 90];

String formatCountdown(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}

/// Live countdown pill with a draining progress ring. Owns only a 1 s
/// display ticker; the screen owns the timer that actually fires.
class SleepTimerChip extends StatefulWidget {
  const SleepTimerChip({super.key, required this.endsAt, required this.total, required this.onTap});
  final DateTime endsAt;
  final Duration total;
  final VoidCallback onTap;

  @override
  State<SleepTimerChip> createState() => _SleepTimerChipState();
}

class _SleepTimerChipState extends State<SleepTimerChip> {
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) {
    if (mounted) setState(() {});
  });

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final left = widget.endsAt.difference(DateTime.now());
    final fraction = widget.total.inSeconds == 0 ? 0.0 : (left.inSeconds / widget.total.inSeconds).clamp(0.0, 1.0);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('sleepChip'),
        borderRadius: BorderRadius.circular(30),
        onTap: widget.onTap,
        child: Ink(
          padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 16, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            color: OmnivoColors.surface,
            border: Border.all(color: OmnivoColors.accent.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 30,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(end: fraction),
                      duration: const Duration(milliseconds: 900),
                      builder: (_, v, _) => CircularProgressIndicator(
                        value: v,
                        strokeWidth: 3,
                        color: OmnivoColors.accent,
                        backgroundColor: OmnivoColors.outline,
                      ),
                    ),
                    const Icon(Icons.bedtime_rounded, size: 16, color: OmnivoColors.accent),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                l.sleepIn(formatCountdown(left)),
                style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Picks a duration in minutes; returns 0 for "Off", null when dismissed.
Future<int?> showSleepTimerSheet(BuildContext context, {required int? activeMinutes}) => showModalBottomSheet<int>(
  context: context,
  builder: (ctx) {
    final l = AppLocalizations.of(ctx);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.bedtime_rounded, color: OmnivoColors.accent),
                const SizedBox(width: 10),
                Text(
                  l.sleepTimerTitle,
                  style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(l.sleepTimerNote, style: const TextStyle(color: OmnivoColors.textMuted, fontSize: 13)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final m in sleepTimerChoices)
                  ChoiceChip(
                    key: Key('sleep-$m'),
                    label: Text(l.minutesShort(m)),
                    selected: activeMinutes == m,
                    onSelected: (_) => Navigator.pop(ctx, m),
                  ),
              ],
            ),
            if (activeMinutes != null) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                key: const Key('sleepOff'),
                onPressed: () => Navigator.pop(ctx, 0),
                icon: const Icon(Icons.close_rounded),
                label: Text(l.sleepTimerOff),
              ),
            ],
          ],
        ),
      ),
    );
  },
);
