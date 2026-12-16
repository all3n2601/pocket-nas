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
    expect(HearthPalette.light.bg, const Color(0xFFFAF6F1));
    expect(HearthPalette.light.surface, const Color(0xFFFFFFFF));
    expect(HearthPalette.light.raised, const Color(0xFFF3ECE4));
    expect(HearthPalette.light.text, const Color(0xFF2A211B));
    expect(HearthPalette.light.muted, const Color(0xFF7A6C60));
    expect(HearthPalette.night.bg, const Color(0xFF14110F));
    expect(HearthPalette.night.surface, const Color(0xFF1D1916));
    expect(HearthPalette.night.raised, const Color(0xFF26211D));
    expect(HearthPalette.night.text, const Color(0xFFF4EEE8));
    expect(HearthPalette.night.muted, const Color(0xFFA89C90));
    for (final p in [HearthPalette.light, HearthPalette.night]) {
      expect(p.accent, const Color(0xFFFF7A3D));
      expect(p.accent2, const Color(0xFFFFB347));
      expect(p.success, const Color(0xFF4CB782));
      expect(p.danger, const Color(0xFFE5584F));
    }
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
