import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/screens/space/space_bubbles.dart';
import 'package:pocket_nas/screens/space/space_hover_card.dart';
import 'package:pocket_nas/screens/space/space_map.dart';

SpaceItem item(String name, {bool dir = false}) => SpaceItem(
    name: name,
    path: name,
    isDir: dir,
    size: 10,
    files: 1,
    category: 'other',
    modifiedAt: '');

void main() {
  group('hitTest', () {
    final a = ItemBubble('a', 100, 100, 60, item('a', dir: true));
    final b = ItemBubble('b', 220, 100, 50, item('b'));
    const g =
        GroupBubble(100, 240, 30, items: [], unlisted: 0, count: 3, bytes: 3);
    final bubbles = <Bubble>[a, b, g];

    test('finds the bubble under a point', () {
      expect(hitTest(bubbles, const Offset(100, 110)).bubble, a);
      expect(hitTest(bubbles, const Offset(220, 100)).bubble, b);
      expect(hitTest(bubbles, const Offset(100, 240)).bubble, g);
    });

    test('empty space hits nothing', () {
      final r = hitTest(bubbles, const Offset(400, 400));
      expect(r.bubble, isNull);
      expect(r.hit, MapHit.none);
    });

    test('the edge counts, just outside does not', () {
      expect(hitTest(bubbles, const Offset(160, 100), checks: false).bubble, a);
      expect(hitTest(bubbles, const Offset(160.5, 100), checks: false).bubble,
          isNull);
    });

    test(
        'the tick circle wins over the body, but only for items and only when asked',
        () {
      final badge = badgeCentre(a);
      expect(hitTest(bubbles, badge).hit, MapHit.check);
      expect(hitTest(bubbles, badge, checks: false).hit, MapHit.body);
      expect(hitTest(bubbles, Offset(g.x + g.r * 0.707, g.y - g.r * 0.707)).hit,
          MapHit.body);
    });

    test('the tick circle is a real target even on a small bubble', () {
      expect(badgeHitRadius(10), greaterThanOrEqualTo(14));
      expect(badgeHitRadius(500), lessThanOrEqualTo(20));
      expect(badgeRadius(10), greaterThanOrEqualTo(8));
    });

    test('the bubble drawn last (on top) is hit first where two overlap', () {
      final top = ItemBubble('top', 120, 100, 60, item('top'));
      expect(
          hitTest([a, top], const Offset(110, 100), checks: false).bubble, top);
    });
  });

  group('placeCard', () {
    const stage = Size(800, 600);
    const h = 178.0;

    test('goes above a bubble when there is room', () {
      final at = placeCard(x: 400, y: 400, r: 50, stage: stage, cardHeight: h);
      expect(at.dy + h, lessThan(400 - 50));
    });

    test('goes below when there is no room above', () {
      final at = placeCard(x: 400, y: 100, r: 50, stage: stage, cardHeight: h);
      expect(at.dy, greaterThan(150));
    });

    test('goes beside a bubble that fills the stage height', () {
      final at = placeCard(x: 150, y: 300, r: 290, stage: stage, cardHeight: h);
      expect(at.dx, greaterThan(150 + 290));
    });

    test('always stays inside the stage', () {
      for (final x in <double>[0, 50, 400, 790]) {
        for (final y in <double>[0, 50, 300, 590]) {
          for (final r in <double>[10, 80, 280]) {
            final at = placeCard(x: x, y: y, r: r, stage: stage, cardHeight: h);
            expect(at.dx, greaterThanOrEqualTo(0));
            expect(at.dy, greaterThanOrEqualTo(0));
            expect(at.dx + hoverCardWidth, lessThanOrEqualTo(stage.width));
            expect(at.dy + h, lessThanOrEqualTo(stage.height));
          }
        }
      }
    });

    test('a stage smaller than the card still gives a sane position', () {
      final at = placeCard(
          x: 50, y: 50, r: 20, stage: const Size(200, 100), cardHeight: h);
      expect(at.dx.isFinite && at.dy.isFinite, isTrue);
    });
  });
}
