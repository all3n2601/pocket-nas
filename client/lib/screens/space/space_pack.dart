import 'dart:math' as math;

/// Circle packing for the Space map: a pure function, no widgets.
///
/// Each value becomes a circle whose area is proportional to it. Circles are placed largest
/// first, each touching two circles already placed, at the open spot nearest the middle
/// (stretched to the shape of the box so a wide stage fills out sideways). Nothing overlaps by
/// construction; the finished cluster is scaled to fit the box and centred in it. The same
/// input always gives the same output.
class PackInput {
  const PackInput(this.id, this.value);
  final String id;
  final double value;
}

class PackedCircle {
  const PackedCircle(this.id, this.x, this.y, this.r);
  final String id;
  final double x;
  final double y;
  final double r;

  @override
  String toString() => 'PackedCircle($id, $x, $y, $r)';
}

class _Unit {
  _Unit(this.i, this.r, this.x, this.y);
  final int i;
  final double r;
  final double x;
  final double y;
}

const _tolerance = 1e-9;

bool _fits(List<_Unit> placed, double x, double y, double r, double gap) {
  for (final c in placed) {
    final need = c.r + r + gap;
    final dx = c.x - x;
    final dy = c.y - y;
    if (dx * dx + dy * dy < need * need * (1 - _tolerance)) return false;
  }
  return true;
}

List<_Unit> _place(List<({int i, double r})> radii, double gap, double aspect) {
  final placed = <_Unit>[];
  for (final item in radii) {
    final i = item.i;
    final r = item.r;
    if (placed.isEmpty) {
      placed.add(_Unit(i, r, 0, 0));
      continue;
    }
    if (placed.length == 1) {
      placed.add(_Unit(i, r, placed[0].r + r + gap, 0));
      continue;
    }
    double? bestX;
    double? bestY;
    double bestScore = 0;
    for (var a = 0; a < placed.length; a++) {
      for (var b = a + 1; b < placed.length; b++) {
        final A = placed[a];
        final B = placed[b];
        final r1 = A.r + r + gap;
        final r2 = B.r + r + gap;
        final dx = B.x - A.x;
        final dy = B.y - A.y;
        final d = math.sqrt(dx * dx + dy * dy);
        if (d == 0 || d > r1 + r2 || d < (r1 - r2).abs()) continue;
        final along = (r1 * r1 - r2 * r2 + d * d) / (2 * d);
        final h2 = r1 * r1 - along * along;
        final h = h2 > 0 ? math.sqrt(h2) : 0.0;
        final mx = A.x + (dx * along) / d;
        final my = A.y + (dy * along) / d;
        for (final sign in const [1, -1]) {
          final x = mx + (sign * h * -dy) / d;
          final y = my + (sign * h * dx) / d;
          if (!_fits(placed, x, y, r, gap)) continue;
          final score = (x * x) / aspect + y * y * aspect;
          if (bestX == null ||
              score < bestScore - _tolerance * (1 + bestScore)) {
            bestX = x;
            bestY = y;
            bestScore = score;
          }
        }
      }
    }
    // Two circles always leave room somewhere; this is only a safety net.
    if (bestX == null) {
      final far = placed.fold<double>(
          0, (m, c) => math.max(m, math.sqrt(c.x * c.x + c.y * c.y) + c.r));
      bestX = far + r + gap;
      bestY = 0;
    }
    placed.add(_Unit(i, r, bestX, bestY!));
  }
  return placed;
}

({double scale, double minX, double maxX, double minY, double maxY}) _scaleOf(
  List<_Unit> cluster,
  double availW,
  double availH,
  double maxFraction,
  double shorterSide,
  double biggest,
) {
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  for (final c in cluster) {
    minX = math.min(minX, c.x - c.r);
    maxX = math.max(maxX, c.x + c.r);
    minY = math.min(minY, c.y - c.r);
    maxY = math.max(maxY, c.y + c.r);
  }
  final fit = math.min(availW / (maxX - minX), availH / (maxY - minY));
  final scale = math.min(fit, (maxFraction * shorterSide) / biggest);
  return (scale: scale, minX: minX, maxX: maxX, minY: minY, maxY: maxY);
}

/// Packs [items] into a [width] x [height] box. The result has one circle per input, in input
/// order. Items with no size (zero, negative, NaN) come back with radius 0 at the centre.
///
/// [margin] is free space around the whole cluster, [gap] the least space between two circles
/// (both in pixels), and [maxRadius] caps the biggest circle at that share of the shorter side.
List<PackedCircle> packCircles(
  List<PackInput> items,
  double width,
  double height, {
  double margin = 8,
  double gap = 4,
  double maxRadius = 0.46,
}) {
  final cx = width / 2;
  final cy = height / 2;
  final out = <PackedCircle>[
    for (final item in items) PackedCircle(item.id, cx, cy, 0)
  ];
  final live = <({int i, double r})>[
    for (var i = 0; i < items.length; i++)
      if (items[i].value > 0 && items[i].value.isFinite)
        (i: i, r: math.sqrt(items[i].value)),
  ]..sort((a, b) {
      final byRadius = b.r.compareTo(a.r);
      return byRadius != 0 ? byRadius : a.i.compareTo(b.i);
    });
  if (live.isEmpty || width <= 0 || height <= 0) return out;

  final aspect = (width / height).clamp(1 / 3, 3.0).toDouble();
  final availW = math.max(1.0, width - 2 * margin);
  final availH = math.max(1.0, height - 2 * margin);
  final biggest = live.first.r;
  final shorter = math.min(width, height);

  // First pass without a gap tells how much the cluster shrinks; the second keeps a real
  // pixel gap after that shrinking.
  final rough = _scaleOf(
      _place(live, 0, aspect), availW, availH, maxRadius, shorter, biggest);
  var cluster = _place(live, gap / rough.scale, aspect);
  var fitted = _scaleOf(cluster, availW, availH, maxRadius, shorter, biggest);
  if (fitted.scale < rough.scale) {
    cluster = _place(live, gap / fitted.scale, aspect);
    fitted = _scaleOf(cluster, availW, availH, maxRadius, shorter, biggest);
  }

  final scale = fitted.scale;
  final offsetX = cx - ((fitted.minX + fitted.maxX) / 2) * scale;
  final offsetY = cy - ((fitted.minY + fitted.maxY) / 2) * scale;
  for (final c in cluster) {
    out[c.i] = PackedCircle(items[c.i].id, c.x * scale + offsetX,
        c.y * scale + offsetY, c.r * scale);
  }
  return out;
}
