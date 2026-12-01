import 'package:flutter/material.dart';

/// 10-foot cinema color palette and spacing tokens for Android TV.
abstract final class TvTokens {
  static const darkCanvas = Color(0xFF0B0F17);
  static const darkSurface = Color(0xFF141B29);
  static const darkElevated = Color(0xFF1C2638);
  static const darkHighlight = Color(0xFF25344E);
  static const darkBorder = Color(0xFF2A3750);
  static const darkAccent = Color(0xFF63A4FF);
  static const darkAccentContainer = Color(0xFF1B3660);
  static const darkOnAccentContainer = Color(0xFFE3EEFF);

  static const lightCanvas = Color(0xFFF3F6FB);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightElevated = Color(0xFFE8EEF8);
  static const lightBorder = Color(0xFFD0DBEC);
  static const lightAccent = Color(0xFF1D5FD6);

  /// Adaptive overscan-safe horizontal/vertical insets that look generous on
  /// 1080p/4K TVs while remaining comfortable in compact 640x360 test windows.
  static EdgeInsets overscanPadding(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final h = (size.width * 0.032).clamp(14.0, 44.0);
    final v = (size.height * 0.025).clamp(10.0, 26.0);
    return EdgeInsets.symmetric(horizontal: h, vertical: v);
  }
}

/// Builds the 10-foot Android TV theme layered onto [base].
ThemeData buildTvTheme(ThemeData base) {
  final isDark = base.brightness == Brightness.dark;
  final scheme = isDark
      ? base.colorScheme.copyWith(
          brightness: Brightness.dark,
          primary: TvTokens.darkAccent,
          onPrimary: const Color(0xFF06162E),
          primaryContainer: TvTokens.darkAccentContainer,
          onPrimaryContainer: TvTokens.darkOnAccentContainer,
          secondary: const Color(0xFF8AB9FF),
          secondaryContainer: const Color(0xFF1E2D45),
          onSecondaryContainer: const Color(0xFFDCE9FF),
          surface: TvTokens.darkCanvas,
          surfaceContainerLowest: const Color(0xFF080B12),
          surfaceContainerLow: TvTokens.darkSurface,
          surfaceContainer: TvTokens.darkElevated,
          surfaceContainerHigh: TvTokens.darkHighlight,
          surfaceContainerHighest: const Color(0xFF2C3C5A),
          onSurface: const Color(0xFFF2F6FC),
          onSurfaceVariant: const Color(0xFF99A7C0),
          outline: const Color(0xFF475775),
          outlineVariant: TvTokens.darkBorder,
        )
      : base.colorScheme.copyWith(
          brightness: Brightness.light,
          primary: TvTokens.lightAccent,
          surface: TvTokens.lightCanvas,
          surfaceContainerLow: TvTokens.lightSurface,
          surfaceContainer: TvTokens.lightElevated,
          outlineVariant: TvTokens.lightBorder,
        );

  final buttonStyle = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    textStyle: const WidgetStatePropertyAll(
      TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    ),
    side: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return BorderSide(color: scheme.primary, width: 2.5);
      }
      return const BorderSide(color: Colors.transparent, width: 2.5);
    }),
  );

  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    cardColor: scheme.surfaceContainerLow,
    dividerColor: scheme.outlineVariant,
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    textTheme: base.textTheme.copyWith(
      headlineLarge: base.textTheme.headlineLarge?.copyWith(
        fontSize: 30,
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      bodyLarge: base.textTheme.bodyLarge?.copyWith(
        fontSize: 16,
        color: scheme.onSurface,
      ),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(
        fontSize: 14,
        color: scheme.onSurface,
      ),
      bodySmall: base.textTheme.bodySmall?.copyWith(
        fontSize: 13,
        color: scheme.onSurfaceVariant,
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle.copyWith(
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) {
            return BorderSide(color: scheme.primary, width: 2.5);
          }
          return BorderSide(color: scheme.outlineVariant, width: 1.2);
        }),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
    iconButtonTheme: IconButtonThemeData(
      style: buttonStyle.copyWith(
        padding: const WidgetStatePropertyAll(EdgeInsets.all(10)),
      ),
    ),
  );
}
