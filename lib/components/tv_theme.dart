import 'package:flutter/material.dart';

ThemeData tvTheme(ThemeData theme) {
  final style = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
    textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 18)),
    side: WidgetStateProperty.resolveWith(
      (states) => BorderSide(
        color: states.contains(WidgetState.focused)
            ? theme.colorScheme.onSurface
            : Colors.transparent,
        width: 3,
      ),
    ),
  );
  return theme.copyWith(
    textTheme: theme.textTheme.copyWith(
      titleLarge: theme.textTheme.titleLarge?.copyWith(fontSize: 26),
      titleMedium: theme.textTheme.titleMedium?.copyWith(fontSize: 20),
      bodyLarge: theme.textTheme.bodyLarge?.copyWith(fontSize: 18),
      bodyMedium: theme.textTheme.bodyMedium?.copyWith(fontSize: 16),
      bodySmall: theme.textTheme.bodySmall?.copyWith(fontSize: 14),
    ),
    textButtonTheme: TextButtonThemeData(style: style),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: style.copyWith(
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.focused)
                ? theme.colorScheme.onSurface
                : theme.colorScheme.outline,
            width: states.contains(WidgetState.focused) ? 3 : 1,
          ),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: style),
    iconButtonTheme: IconButtonThemeData(style: style),
  );
}
