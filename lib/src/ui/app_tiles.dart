import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:omnivo_core/omnivo_core.dart';

import 'theme.dart';

/// App launcher tile: real icon from the TV when available, otherwise a
/// stable coloured letter tile.
class AppTile extends StatelessWidget {
  const AppTile({
    super.key,
    required this.app,
    required this.running,
    required this.onTap,
    this.icons,
    this.favorite = false,
    this.onLongPress,
  });
  final NamedItem app;
  final ItemIconSource? icons;
  final bool running;
  final VoidCallback? onTap;

  /// Pinned to the favorites row; shows a star badge.
  final bool favorite;

  /// Long-press toggles the favorite pin.
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final initial = app.label.characters.isEmpty ? '?' : app.label.characters.first.toUpperCase();
    // Stable per-app hue so tiles are distinguishable without app artwork.
    final hue = (app.id.hashCode % 360).abs().toDouble();
    return SizedBox(
      width: 76,
      child: InkWell(
        key: Key('app-${app.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AppIcon(app: app, icons: icons, running: running, fallback: appLetterTile(initial, hue)),
                PositionedDirectional(
                  top: -4,
                  end: -4,
                  child: AnimatedScale(
                    scale: favorite ? 1 : 0,
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutBack,
                    child: Container(
                      key: favorite ? Key('fav-badge-${app.id}') : null,
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(color: OmnivoColors.warning, shape: BoxShape.circle),
                      child: const Icon(Icons.star_rounded, size: 13, color: Colors.black),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              app.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: OmnivoColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

Widget appLetterTile(String initial, double hue, {double size = 60}) => Container(
  width: size,
  height: size,
  decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(size * 0.3),
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        HSLColor.fromAHSL(1, hue, 0.55, 0.42).toColor(),
        HSLColor.fromAHSL(1, (hue + 40) % 360, 0.6, 0.28).toColor(),
      ],
    ),
  ),
  alignment: Alignment.center,
  child: Text(
    initial,
    style: TextStyle(fontSize: size * 0.4, fontWeight: FontWeight.w800, color: Colors.white),
  ),
);

/// Real app artwork loaded from the TV (pinned TLS, cached per connection);
/// the letter tile shows while loading and whenever the TV has no icon.
class AppIcon extends StatelessWidget {
  const AppIcon({
    super.key,
    required this.app,
    required this.icons,
    required this.running,
    required this.fallback,
    this.size = 60,
  });
  final double size;
  final NamedItem app;
  final ItemIconSource? icons;
  final bool running;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final src = icons;
    final tile = src == null || app.iconUrl == null
        ? fallback
        : FutureBuilder<Uint8List?>(
            future: src.loadItemIcon(app),
            builder: (_, snap) {
              final bytes = snap.data;
              // Cross-fade from the letter tile to the real icon on arrival.
              return AnimatedSwitcher(
                duration: const Duration(milliseconds: 350),
                switchInCurve: Curves.easeOut,
                child: bytes == null
                    ? KeyedSubtree(key: const ValueKey('letter'), child: fallback)
                    : Container(
                        key: const ValueKey('icon'),
                        width: size,
                        height: size,
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E2738),
                          borderRadius: BorderRadius.circular(size * 0.3),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Image.memory(
                          bytes,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          filterQuality: FilterQuality.medium,
                          errorBuilder: (_, _, _) => fallback,
                        ),
                      ),
              );
            },
          );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        border: Border.all(color: running ? OmnivoColors.accent : Colors.transparent, width: 2),
      ),
      child: tile,
    );
  }
}
