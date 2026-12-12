import 'package:material_ui/material_ui.dart';

/// Omnivo remote visual system: dark, low-glare surfaces (used at night in a
/// dim room) with a single cyan→blue accent that marks what is interactive.
abstract final class OmnivoColors {
  static const background = Color(0xFF080B12);
  static const surface = Color(0xFF111723);
  static const surfaceHigh = Color(0xFF19212F);
  static const outline = Color(0xFF263042);
  static const accent = Color(0xFF2EC8FF);
  static const accentDeep = Color(0xFF2F6BFF);
  static const danger = Color(0xFFFF4D61);
  static const success = Color(0xFF34D399);
  static const warning = Color(0xFFFFB547);
  static const text = Color(0xFFE9EEF6);
  static const textMuted = Color(0xFF8792A6);

  static const accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [accent, accentDeep],
  );

  /// Raised-key gradient: slightly lighter at the top, like a physical button.
  static const keyGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF1E2738), Color(0xFF141B27)],
  );
}

ThemeData omnivoTheme() {
  const scheme = ColorScheme.dark(
    primary: OmnivoColors.accent,
    onPrimary: Color(0xFF00131D),
    secondary: OmnivoColors.accentDeep,
    surface: OmnivoColors.surface,
    onSurface: OmnivoColors.text,
    error: OmnivoColors.danger,
    outline: OmnivoColors.outline,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: Brightness.dark);
  return base.copyWith(
    scaffoldBackgroundColor: OmnivoColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: OmnivoColors.background,
      foregroundColor: OmnivoColors.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: OmnivoColors.surface,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: OmnivoColors.surfaceHigh,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: OmnivoColors.accent, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    textTheme: base.textTheme.apply(bodyColor: OmnivoColors.text, displayColor: OmnivoColors.text),
  );
}
