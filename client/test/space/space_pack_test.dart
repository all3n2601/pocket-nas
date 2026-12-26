import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/space/space_pack.dart';

const w = 900.0;
const h = 560.0;

List<PackInput> inputs(List<double> values) =>
    [for (var i = 0; i < values.length; i++) PackInput('n$i', values[i])];

void main() {
  test('returns nothing for nothing', () {
    expect(packCircles([], w, h), isEmpty);
  });

  test('centres a single circle and keeps it inside the box', () {
    final c = packCircles(inputs([5000]), w, h).single;
    expect(c.x, closeTo(w / 2, 1e-6));
    expect(c.y, closeTo(h / 2, 1e-6));
    expect(c.r, greaterThan(0));
    expect(c.r, lessThanOrEqualTo(math.min(w, h) / 2));
  });

  test(
      'gives zero, negative and NaN values no area and leaves the others alone',
      () {
    final out = packCircles(inputs([100, 0, 50, -3, double.nan]), w, h);
    expect(out.map((c) => c.id), ['n0', 'n1', 'n2', 'n3', 'n4']);
    expect([out[1].r, out[3].r, out[4].r], [0, 0, 0]);
    expect(out[0].r, greaterThan(out[2].r));
    expect(out[2].r, greaterThan(0));
  });

  test('copes with all zeros and with a box of no size', () {
    expect(packCircles(inputs([0, 0]), w, h).every((c) => c.r == 0), isTrue);
    expect(packCircles(inputs([4, 9]), 0, 0).every((c) => c.r == 0), isTrue);
  });

  test('makes area proportional to value', () {
    final out = packCircles(inputs([400, 100]), w, h);
    expect(out[0].r / out[1].r, closeTo(2, 1e-5));
  });

  test('is deterministic', () {
    final values = inputs([900, 40, 300, 300, 12, 77, 5000, 1]);
    final a = packCircles(values, w, h);
    final b = packCircles(values, w, h);
    for (var i = 0; i < a.length; i++) {
      expect([a[i].x, a[i].y, a[i].r], [b[i].x, b[i].y, b[i].r]);
    }
  });

  test('keeps input order and ids', () {
    final out = packCircles(inputs([1, 100, 10]), w, h);
    expect(out.map((c) => c.id), ['n0', 'n1', 'n2']);
  });

  test('sizes never go the wrong way round', () {
    final values = <double>[1, 900, 25, 400, 400, 3, 70, 16];
    final out = packCircles(inputs(values), w, h);
    for (var a = 0; a < values.length; a++) {
      for (var b = 0; b < values.length; b++) {
        if (values[a] > values[b]) expect(out[a].r, greaterThan(out[b].r));
        if (values[a] == values[b]) expect(out[a].r, closeTo(out[b].r, 1e-9));
      }
    }
  });

  for (final (label, n) in [
    ('two', 2),
    ('a handful', 7),
    ('a few dozen', 40),
    ('a lot', 120)
  ]) {
    test('never overlaps and stays inside the box with $label', () {
      for (final (bw, bh) in [
        (w, h),
        (358.0, 420.0),
        (1200.0, 400.0),
        (300.0, 900.0)
      ]) {
        final rand = math.Random(n * 7 + bw.toInt());
        final values = [
          for (var i = 0; i < n; i++)
            (math.exp(rand.nextDouble() * 12)).roundToDouble() + 1
        ];
        final out = packCircles(inputs(values), bw, bh, margin: 8, gap: 4);
        for (final c in out) {
          expect(c.x - c.r, greaterThanOrEqualTo(8 - 1e-6),
              reason: '$bw x $bh left');
          expect(c.x + c.r, lessThanOrEqualTo(bw - 8 + 1e-6),
              reason: '$bw x $bh right');
          expect(c.y - c.r, greaterThanOrEqualTo(8 - 1e-6),
              reason: '$bw x $bh top');
          expect(c.y + c.r, lessThanOrEqualTo(bh - 8 + 1e-6),
              reason: '$bw x $bh bottom');
        }
        for (var a = 0; a < out.length; a++) {
          for (var b = a + 1; b < out.length; b++) {
            final gap = math.sqrt(math.pow(out[a].x - out[b].x, 2) +
                    math.pow(out[a].y - out[b].y, 2)) -
                out[a].r -
                out[b].r;
            expect(gap, greaterThan(-1e-6), reason: '$bw x $bh $a/$b');
          }
        }
      }
    });
  }

  test('leaves a visible gap between neighbours', () {
    final out = packCircles(inputs([100, 90, 80, 70, 60, 50]), w, h, gap: 6);
    var tightest = double.infinity;
    for (var a = 0; a < out.length; a++) {
      for (var b = a + 1; b < out.length; b++) {
        tightest = math.min(
            tightest,
            math.sqrt(math.pow(out[a].x - out[b].x, 2) +
                    math.pow(out[a].y - out[b].y, 2)) -
                out[a].r -
                out[b].r);
      }
    }
    expect(tightest, greaterThan(5.9));
  });

  test('spreads sideways in a wide box and upward in a tall one', () {
    final values = inputs([500, 400, 300, 250, 200, 150, 100, 80, 60]);
    ({double wide, double tall}) extent(double bw, double bh) {
      final out = packCircles(values, bw, bh);
      return (
        wide: out.map((c) => c.x + c.r).reduce(math.max) -
            out.map((c) => c.x - c.r).reduce(math.min),
        tall: out.map((c) => c.y + c.r).reduce(math.max) -
            out.map((c) => c.y - c.r).reduce(math.min),
      );
    }

    final wide = extent(1200, 400);
    expect(wide.wide, greaterThan(wide.tall));
    final tall = extent(400, 1200);
    expect(tall.tall, greaterThan(tall.wide));
  });

  test('uses the room it is given', () {
    final out =
        packCircles(inputs([300, 280, 260, 240, 220, 200, 180, 160]), w, h);
    final used = out.fold<double>(0, (s, c) => s + math.pi * c.r * c.r);
    expect(used / (w * h), greaterThan(0.3));
  });

  test('copes with sizes that differ by eleven orders of magnitude', () {
    final out = packCircles(inputs([5e11, 3e9, 40000, 12, 1]), w, h);
    expect(out[0].r, greaterThan(out[1].r));
    expect(
        out.every((c) => c.x.isFinite && c.y.isFinite && c.r.isFinite), isTrue);
  });
}
