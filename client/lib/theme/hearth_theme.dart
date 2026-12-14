import 'package:flutter/material.dart';

abstract final class HearthColors {
  static const background = Color(0xFFEEF2F6);
  static const surface = Color(0xFFFFFFFF);
  static const text = Color(0xFF1C2430);
  static const muted = Color(0xFF526072);
  static const brass = Color(0xFF2F6FED);
  static const danger = Color(0xFFD14343);
}

class HearthPalette {
  const HearthPalette({
    required this.dark,
    required this.surface,
    required this.text,
    required this.muted,
    required this.accent,
    required this.danger,
    required this.card,
    required this.line,
  });

  final bool dark;
  final Color surface;
  final Color text;
  final Color muted;
  final Color accent;
  final Color danger;
  final Color card;
  final Color line;

  static const light = HearthPalette(
    dark: false,
    surface: Color(0xD9FFFFFF),
    text: Color(0xFF1C2430),
    muted: Color(0xFF526072),
    accent: Color(0xFF2F6FED),
    danger: Color(0xFFD14343),
    card: Color(0xD9FFFFFF),
    line: Color(0xB3FFFFFF),
  );

  static const night = HearthPalette(
    dark: true,
    surface: Color(0xC7101824),
    text: Color(0xFFEEF3F8),
    muted: Color(0xFFC5D0DC),
    accent: Color(0xFF7AA2FF),
    danger: Color(0xFFFF8D8D),
    card: Color(0xC7101824),
    line: Color(0x14FFFFFF),
  );
}

class HearthScope extends InheritedWidget {
  const HearthScope({super.key, required this.palette, required super.child});

  final HearthPalette palette;

  static HearthPalette of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<HearthScope>();
    return scope?.palette ?? HearthPalette.light;
  }

  @override
  bool updateShouldNotify(HearthScope oldWidget) => oldWidget.palette != palette;
}

ThemeData buildHearthTheme({required bool dark}) {
  final palette = dark ? HearthPalette.night : HearthPalette.light;
  final colorScheme = (dark ? ColorScheme.dark : ColorScheme.light)(
    surface: palette.surface,
    onSurface: palette.text,
    primary: palette.accent,
    onPrimary: Colors.white,
    error: palette.danger,
    onError: palette.text,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    scaffoldBackgroundColor: Colors.transparent,
    colorScheme: colorScheme,
    appBarTheme: AppBarTheme(
      backgroundColor: palette.surface,
      foregroundColor: palette.text,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      color: palette.card,
      elevation: 0,
      margin: EdgeInsets.zero,
    ),
    dividerColor: palette.muted.withValues(alpha: 0.35),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.card,
      hintStyle: TextStyle(color: palette.muted),
      labelStyle: TextStyle(color: palette.muted),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: palette.muted.withValues(alpha: 0.4)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: palette.accent),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: palette.danger),
      ),
    ),
    textTheme: TextTheme(
      bodyLarge: TextStyle(color: palette.text),
      bodyMedium: TextStyle(color: palette.text),
      bodySmall: TextStyle(color: palette.muted),
      titleLarge: TextStyle(color: palette.text, fontWeight: FontWeight.w600),
      titleMedium: TextStyle(color: palette.text),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: palette.card,
      contentTextStyle: TextStyle(color: palette.text),
      actionTextColor: palette.accent,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return palette.accent;
        }
        return palette.muted;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return palette.accent.withValues(alpha: 0.35);
        }
        return palette.muted.withValues(alpha: 0.25);
      }),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: palette.surface,
      indicatorColor: dark ? const Color(0xFF243656) : const Color(0xFFE8F0FF),
      height: 68,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: palette.accent),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: palette.muted,
      textColor: palette.text,
    ),
  );
}