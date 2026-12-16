import 'package:flutter/material.dart';

/// Light-mode constants kept for screens that have not read the palette from
/// [HearthScope] yet. New code should use [HearthScope.of].
abstract final class HearthColors {
  static const background = Color(0xFFFAF6F1);
  static const surface = Color(0xFFFFFFFF);
  static const text = Color(0xFF2A211B);
  static const muted = Color(0xFF7A6C60);
  static const brass = Color(0xFFFF7A3D);
  static const danger = Color(0xFFE5584F);
}

abstract final class HearthRadius {
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
}

abstract final class HearthMotion {
  static const fast = Duration(milliseconds: 150);
  static const medium = Duration(milliseconds: 260);
  static const slow = Duration(milliseconds: 900);
  static const curve = Curves.easeOutCubic;

  /// True when the platform asks for reduced or no animation.
  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

class HearthPalette {
  const HearthPalette({
    required this.dark,
    required this.bg,
    required this.surface,
    required this.raised,
    required this.text,
    required this.muted,
    required this.line,
    required this.accent,
    required this.accent2,
    required this.success,
    required this.danger,
  });

  final bool dark;
  final Color bg;
  final Color surface;
  final Color raised;
  final Color text;
  final Color muted;
  final Color line;
  final Color accent;
  final Color accent2;
  final Color success;
  final Color danger;

  /// Same as [surface]; kept for older call sites.
  Color get card => surface;
  Color get accentSoft => accent.withValues(alpha: dark ? 0.16 : 0.12);
  Color get dangerSoft => danger.withValues(alpha: dark ? 0.18 : 0.12);
  Color get onAccent => const Color(0xFF2A1205);
  LinearGradient get accentGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [accent, accent2],
      );
  List<BoxShadow> get shadow => [
        BoxShadow(
          color: dark ? const Color(0x4D000000) : const Color(0x14502D14),
          blurRadius: 14,
          offset: const Offset(0, 4),
        ),
      ];

  static const light = HearthPalette(
    dark: false,
    bg: Color(0xFFFAF6F1),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFF3ECE4),
    text: Color(0xFF2A211B),
    muted: Color(0xFF7A6C60),
    line: Color(0x1A2A211B),
    accent: Color(0xFFFF7A3D),
    accent2: Color(0xFFFFB347),
    success: Color(0xFF4CB782),
    danger: Color(0xFFE5584F),
  );

  static const night = HearthPalette(
    dark: true,
    bg: Color(0xFF14110F),
    surface: Color(0xFF1D1916),
    raised: Color(0xFF26211D),
    text: Color(0xFFF4EEE8),
    muted: Color(0xFFA89C90),
    line: Color(0x1AF4EEE8),
    accent: Color(0xFFFF7A3D),
    accent2: Color(0xFFFFB347),
    success: Color(0xFF4CB782),
    danger: Color(0xFFE5584F),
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
  final p = dark ? HearthPalette.night : HearthPalette.light;
  final colorScheme = (dark ? ColorScheme.dark : ColorScheme.light)(
    surface: p.surface,
    onSurface: p.text,
    primary: p.accent,
    onPrimary: p.onAccent,
    secondary: p.accent2,
    error: p.danger,
    onError: Colors.white,
    outline: p.line,
  );

  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(HearthRadius.sm),
        borderSide: BorderSide(color: color, width: width),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    scaffoldBackgroundColor: p.bg,
    colorScheme: colorScheme,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: p.bg,
      foregroundColor: p.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3),
    ),
    cardTheme: CardThemeData(
      color: p.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(HearthRadius.lg),
        side: BorderSide(color: p.line),
      ),
    ),
    dividerColor: p.line,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.raised,
      hintStyle: TextStyle(color: p.muted),
      labelStyle: TextStyle(color: p.muted),
      enabledBorder: border(p.line),
      focusedBorder: border(p.accent, 1.5),
      errorBorder: border(p.danger),
      focusedErrorBorder: border(p.danger, 1.5),
    ),
    textTheme: TextTheme(
      headlineSmall: TextStyle(color: p.text, fontWeight: FontWeight.w700, letterSpacing: -0.4),
      titleLarge: TextStyle(color: p.text, fontWeight: FontWeight.w700, letterSpacing: -0.3),
      titleMedium: TextStyle(color: p.text, fontWeight: FontWeight.w600),
      bodyLarge: TextStyle(color: p.text),
      bodyMedium: TextStyle(color: p.text),
      bodySmall: TextStyle(color: p.muted),
      labelLarge: TextStyle(color: p.text, fontWeight: FontWeight.w600),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.raised,
      behavior: SnackBarBehavior.floating,
      contentTextStyle: TextStyle(color: p.text),
      actionTextColor: p.accent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HearthRadius.sm)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : p.muted),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent : p.raised),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.accent : p.line),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.accentSoft,
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: s.contains(WidgetState.selected) ? p.accent : p.muted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(color: s.contains(WidgetState.selected) ? p.accent : p.muted),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        elevation: 0,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HearthRadius.sm)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HearthRadius.sm)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.text,
        side: BorderSide(color: p.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HearthRadius.sm)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.accent),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HearthRadius.lg)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(HearthRadius.lg))),
    ),
    listTileTheme: ListTileThemeData(iconColor: p.muted, textColor: p.text),
  );
}
