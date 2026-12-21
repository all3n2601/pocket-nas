import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hearth/theme/hearth_theme.dart';

double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('palettes use the spec colors', () {
    expect(HearthPalette.light.bg, const Color(0xFFF6F7F9));
    expect(HearthPalette.light.surface, const Color(0xFFFFFFFF));
    expect(HearthPalette.light.raised, const Color(0xFFECEEF2));
    expect(HearthPalette.light.text, const Color(0xFF111318));
    expect(HearthPalette.light.muted, const Color(0xFF525966));
    expect(HearthPalette.light.accent, const Color(0xFF2563EB));
    expect(HearthPalette.light.accent2, const Color(0xFF38BDF8));
    expect(HearthPalette.light.success, const Color(0xFF16A34A));
    expect(HearthPalette.light.danger, const Color(0xFFE11D48));
    expect(HearthPalette.night.bg, const Color(0xFF090A0D));
    expect(HearthPalette.night.surface, const Color(0xFF111318));
    expect(HearthPalette.night.raised, const Color(0xFF1A1D24));
    expect(HearthPalette.night.text, const Color(0xFFF5F7FA));
    expect(HearthPalette.night.muted, const Color(0xFF8D95A5));
    expect(HearthPalette.night.accent, const Color(0xFF3B82F6));
    expect(HearthPalette.night.accent2, const Color(0xFF60A5FA));
    expect(HearthPalette.night.success, const Color(0xFF34D399));
    expect(HearthPalette.night.danger, const Color(0xFFFB7185));
  });

  test('radii and motion tokens', () {
    expect(HearthRadius.sm, 12);
    expect(HearthRadius.md, 16);
    expect(HearthRadius.lg, 24);
    expect(HearthMotion.fast, const Duration(milliseconds: 150));
    expect(HearthMotion.medium, const Duration(milliseconds: 260));
    expect(HearthMotion.slow, const Duration(milliseconds: 900));
  });

  test('text and muted stay readable on the background', () {
    for (final p in [HearthPalette.light, HearthPalette.night]) {
      expect(contrast(p.text, p.bg), greaterThanOrEqualTo(4.5));
      expect(contrast(p.muted, p.bg), greaterThanOrEqualTo(4.5));
    }
  });

  test('theme has an opaque scaffold in the palette background', () {
    expect(buildHearthTheme(dark: true).scaffoldBackgroundColor, HearthPalette.night.bg);
    expect(buildHearthTheme(dark: false).scaffoldBackgroundColor, HearthPalette.light.bg);
  });

  testWidgets('HearthMotion.reduced follows the platform setting', (tester) async {
    late bool normal;
    late bool reduced;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(),
        child: Builder(builder: (context) {
          normal = HearthMotion.reduced(context);
          return MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Builder(builder: (inner) {
              reduced = HearthMotion.reduced(inner);
              return const SizedBox();
            }),
          );
        }),
      ),
    );
    expect(normal, isFalse);
    expect(reduced, isTrue);
  });
}
