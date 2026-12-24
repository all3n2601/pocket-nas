import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/theme/pocket_nas_theme.dart';

double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('palettes use the spec colors', () {
    expect(PocketNasPalette.light.bg, const Color(0xFFF6F7F9));
    expect(PocketNasPalette.light.surface, const Color(0xFFFFFFFF));
    expect(PocketNasPalette.light.raised, const Color(0xFFECEEF2));
    expect(PocketNasPalette.light.text, const Color(0xFF111318));
    expect(PocketNasPalette.light.muted, const Color(0xFF525966));
    expect(PocketNasPalette.light.accent, const Color(0xFF2563EB));
    expect(PocketNasPalette.light.accent2, const Color(0xFF38BDF8));
    expect(PocketNasPalette.light.success, const Color(0xFF16A34A));
    expect(PocketNasPalette.light.danger, const Color(0xFFE11D48));
    expect(PocketNasPalette.night.bg, const Color(0xFF090A0D));
    expect(PocketNasPalette.night.surface, const Color(0xFF111318));
    expect(PocketNasPalette.night.raised, const Color(0xFF1A1D24));
    expect(PocketNasPalette.night.text, const Color(0xFFF5F7FA));
    expect(PocketNasPalette.night.muted, const Color(0xFF8D95A5));
    expect(PocketNasPalette.night.accent, const Color(0xFF3B82F6));
    expect(PocketNasPalette.night.accent2, const Color(0xFF60A5FA));
    expect(PocketNasPalette.night.success, const Color(0xFF34D399));
    expect(PocketNasPalette.night.danger, const Color(0xFFFB7185));
  });

  test('radii and motion tokens', () {
    expect(PocketNasRadius.sm, 12);
    expect(PocketNasRadius.md, 16);
    expect(PocketNasRadius.lg, 24);
    expect(PocketNasMotion.fast, const Duration(milliseconds: 150));
    expect(PocketNasMotion.medium, const Duration(milliseconds: 260));
    expect(PocketNasMotion.slow, const Duration(milliseconds: 900));
  });

  test('text and muted stay readable on the background', () {
    for (final p in [PocketNasPalette.light, PocketNasPalette.night]) {
      expect(contrast(p.text, p.bg), greaterThanOrEqualTo(4.5));
      expect(contrast(p.muted, p.bg), greaterThanOrEqualTo(4.5));
    }
  });

  test('theme has an opaque scaffold in the palette background', () {
    expect(buildPocketNasTheme(dark: true).scaffoldBackgroundColor, PocketNasPalette.night.bg);
    expect(buildPocketNasTheme(dark: false).scaffoldBackgroundColor, PocketNasPalette.light.bg);
  });

  testWidgets('PocketNasMotion.reduced follows the platform setting', (tester) async {
    late bool normal;
    late bool reduced;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(),
        child: Builder(builder: (context) {
          normal = PocketNasMotion.reduced(context);
          return MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Builder(builder: (inner) {
              reduced = PocketNasMotion.reduced(inner);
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
