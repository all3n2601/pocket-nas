import 'package:flutter/material.dart';

/// Light-mode constants kept for screens that have not read the palette from
/// [PocketNasScope] yet. New code should use [PocketNasScope.of].
abstract final class PocketNasColors {
  static const background = Color(0xFFF6F7F9);
  static const surface = Color(0xFFFFFFFF);
  static const text = Color(0xFF111318);
  static const muted = Color(0xFF525966);
  static const brass = Color(0xFF2563EB);
  static const danger = Color(0xFFE11D48);
}

abstract final class PocketNasRadius {
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
}

abstract final class PocketNasMotion {
  static const fast = Duration(milliseconds: 150);
  static const medium = Duration(milliseconds: 260);
  static const slow = Duration(milliseconds: 900);
  static const curve = Curves.easeOutCubic;

  /// True when the platform asks for reduced or no animation.
  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

class PocketNasPalette {
  const PocketNasPalette({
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
  Color get onAccent => const Color(0xFFFFFFFF);
  LinearGradient get accentGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [accent, accent2],
      );
  List<BoxShadow> get shadow => [
        BoxShadow(
          color: dark ? const Color(0x73000000) : const Color(0x0E0F172A),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ];

  static const light = PocketNasPalette(
    dark: false,
    bg: Color(0xFFF6F7F9),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFECEEF2),
    text: Color(0xFF111318),
    muted: Color(0xFF525966),
    line: Color(0x17111318),
    accent: Color(0xFF2563EB),
    accent2: Color(0xFF38BDF8),
    success: Color(0xFF16A34A),
    danger: Color(0xFFE11D48),
  );

  static const night = PocketNasPalette(
    dark: true,
    bg: Color(0xFF090A0D),
    surface: Color(0xFF111318),
    raised: Color(0xFF1A1D24),
    text: Color(0xFFF5F7FA),
    muted: Color(0xFF8D95A5),
    line: Color(0x17F5F7FA),
    accent: Color(0xFF3B82F6),
    accent2: Color(0xFF60A5FA),
    success: Color(0xFF34D399),
    danger: Color(0xFFFB7185),
  );
}

class PocketNasScope extends InheritedWidget {
  const PocketNasScope({super.key, required this.palette, required super.child});

  final PocketNasPalette palette;

  static PocketNasPalette of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<PocketNasScope>();
    return scope?.palette ?? PocketNasPalette.light;
  }

  @override
  bool updateShouldNotify(PocketNasScope oldWidget) => oldWidget.palette != palette;
}

ThemeData buildPocketNasTheme({required bool dark}) {
  final p = dark ? PocketNasPalette.night : PocketNasPalette.light;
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
        borderRadius: BorderRadius.circular(PocketNasRadius.sm),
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
        borderRadius: BorderRadius.circular(PocketNasRadius.lg),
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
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
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: p.surface,
      indicatorColor: p.accentSoft,
      selectedIconTheme: IconThemeData(color: p.accent),
      unselectedIconTheme: IconThemeData(color: p.muted),
      selectedLabelTextStyle: TextStyle(color: p.accent, fontWeight: FontWeight.w600),
      unselectedLabelTextStyle: TextStyle(color: p.muted, fontWeight: FontWeight.w600),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        elevation: 0,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.text,
        side: BorderSide(color: p.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.accent),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      // Phones keep Material's 280 minimum; on a wide window dialogs stop at 560.
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PocketNasRadius.lg)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      constraints: const BoxConstraints(maxWidth: 560),
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(PocketNasRadius.lg))),
    ),
    listTileTheme: ListTileThemeData(iconColor: p.muted, textColor: p.text),
  );
}
