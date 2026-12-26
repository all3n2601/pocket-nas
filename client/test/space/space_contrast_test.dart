import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/space/space_categories.dart';
import 'package:pocket_nas/theme/pocket_nas_theme.dart';

double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  for (final (name, p) in [
    ('light', PocketNasPalette.light),
    ('dark', PocketNasPalette.night)
  ]) {
    group('bubble labels in $name', () {
      for (final c in SpaceCategory.values) {
        test('the name on a ${c.name} bubble can be read', () {
          final hue = categoryColor(p, c);
          // The strongest the fill ever gets: hovered (a little more tint).
          final resting = bubbleFill(p, hue);
          final hovered = Color.lerp(p.surface, hue, bubbleTint(p) + 0.03)!;
          expect(contrast(p.text, resting), greaterThanOrEqualTo(4.5),
              reason: 'resting');
          expect(contrast(p.text, hovered), greaterThanOrEqualTo(4.5),
              reason: 'hovered');
          // The smaller lines are drawn at 80% of the text colour, over the same fill.
          final soft = Color.alphaBlend(p.text.withValues(alpha: 0.8), resting);
          expect(contrast(soft, resting), greaterThanOrEqualTo(4.5),
              reason: 'secondary line');
        });
      }
    });
  }

  test('every kind of file has its own colour, in light and dark', () {
    for (final p in [PocketNasPalette.light, PocketNasPalette.night]) {
      final seen = {
        for (final c in SpaceCategory.values) categoryColor(p, c).toARGB32()
      };
      expect(seen.length, SpaceCategory.values.length);
    }
  });
}
