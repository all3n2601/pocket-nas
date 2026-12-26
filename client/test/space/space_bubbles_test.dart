import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/screens/space/space_bubbles.dart';

SpaceItem item(String name, int size, {bool dir = false}) => SpaceItem(
    name: name,
    path: 'Root/$name',
    isDir: dir,
    size: size,
    files: dir ? 3 : 1,
    category: 'other',
    modifiedAt: '2026-01-01T00:00:00Z');

const none = SpaceOther();

void main() {
  test('draws one bubble per item when everything is big enough', () {
    final out = layoutBubbles(
        [item('a', 900), item('b', 800), item('c', 700)], none, 900, 560);
    expect(
        out.map((b) => b.id).toList()..sort(), ['Root/a', 'Root/b', 'Root/c']);
    expect(out.every((b) => b is ItemBubble), isTrue);
  });

  test('makes the biggest item the biggest bubble', () {
    final out = layoutBubbles([
      item('small', 10),
      item('big', 1000),
      item('mid', 200)
    ], none, 900, 560, minRadius: 1);
    final r = {for (final b in out) b.id: b.r};
    expect(r['Root/big'], greaterThan(r['Root/mid']!));
    expect(r['Root/mid'], greaterThan(r['Root/small']!));
  });

  test('folds tiny items into one "smaller items" bubble', () {
    final items = [
      item('huge', 5000000000),
      item('a', 40),
      item('b', 30),
      item('c', 20),
      item('d', 5)
    ];
    final out = layoutBubbles(items, none, 900, 560);
    final group = out.whereType<GroupBubble>().single;
    expect(group.items.map((i) => i.name), ['a', 'b', 'c', 'd']);
    expect(group.count, 4);
    expect(group.bytes, 95);
    expect(out.whereType<ItemBubble>().map((b) => b.id), ['Root/huge']);
    expect(group.r, greaterThan(0));
  });

  test('counts what the server left out in the group', () {
    final out = layoutBubbles([item('a', 500), item('b', 400)],
        const SpaceOther(items: 12, bytes: 60), 900, 560);
    final group = out.whereType<GroupBubble>().single;
    expect(group.unlisted, 12);
    expect(group.count, 12);
    expect(group.bytes, 60);
  });

  test('gives empty (zero-byte) items no bubble', () {
    final out =
        layoutBubbles([item('a', 500), item('zero', 0)], none, 900, 560);
    expect(out.map((b) => b.id), ['Root/a']);
  });

  test('returns nothing for an empty folder or a stage of no size', () {
    expect(layoutBubbles([], none, 900, 560), isEmpty);
    expect(layoutBubbles([item('zero', 0)], none, 900, 560), isEmpty);
    expect(layoutBubbles([item('a', 9)], none, 0, 0), isEmpty);
  });

  test('a single item becomes one big bubble', () {
    final out = layoutBubbles([item('only', 123)], none, 900, 560);
    expect(out, hasLength(1));
    expect(out.single.r, greaterThan(100));
  });

  test('keeps the biggest alone instead of folding everything into one blob',
      () {
    final items = [for (var i = 0; i < 60; i++) item('f$i', 1000)];
    final out = layoutBubbles(items, none, 358, 300);
    expect(out.length, greaterThan(2));
    expect(out.whereType<ItemBubble>(), isNotEmpty);
    final shown = out.whereType<ItemBubble>().length;
    final grouped =
        out.whereType<GroupBubble>().fold<int>(0, (n, g) => n + g.count);
    expect(shown + grouped, 60);
  });

  test(
      'never lets bubbles overlap or leave the stage, and every bubble can be tapped',
      () {
    final items = [
      for (var i = 0; i < 80; i++)
        item('f$i', (1e9 / math.pow(i + 1, 1.7)).round() + 1, dir: i % 3 == 0)
    ];
    for (final (w, h) in [(900.0, 560.0), (358.0, 420.0)]) {
      final out =
          layoutBubbles(items, const SpaceOther(items: 5, bytes: 100), w, h);
      for (final b in out) {
        expect(b.r, greaterThanOrEqualTo(20), reason: '$w r');
        expect(b.x - b.r, greaterThanOrEqualTo(0));
        expect(b.x + b.r, lessThanOrEqualTo(w));
        expect(b.y - b.r, greaterThanOrEqualTo(0));
        expect(b.y + b.r, lessThanOrEqualTo(h));
      }
      for (var a = 0; a < out.length; a++) {
        for (var b = a + 1; b < out.length; b++) {
          final d = math.sqrt(math.pow(out[a].x - out[b].x, 2) +
              math.pow(out[a].y - out[b].y, 2));
          expect(d, greaterThanOrEqualTo(out[a].r + out[b].r - 1e-6));
        }
      }
      expect(out.any((b) => b.id == smallerGroupId), isTrue);
    }
  });

  test('is deterministic whatever order the items arrive in', () {
    final items = [item('a', 500), item('b', 400), item('c', 10), item('d', 5)];
    final a = layoutBubbles(items, none, 900, 560);
    final b = layoutBubbles(items.reversed.toList(), none, 900, 560);
    expect(a.map((x) => (x.id, x.x, x.y, x.r)).toList(),
        b.map((x) => (x.id, x.x, x.y, x.r)).toList());
  });
}
