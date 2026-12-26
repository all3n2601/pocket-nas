import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/pocket_nas_theme.dart';
import 'space_categories.dart';

enum PebbleKind { loading, looking, empty, error, offline }

/// Small drawn pictures for the Space map's quiet moments. Colours come from the theme.
class Pebbles extends StatefulWidget {
  const Pebbles({super.key, required this.kind, this.size = 180});

  final PebbleKind kind;
  final double size;

  @override
  State<Pebbles> createState() => _PebblesState();
}

class _PebblesState extends State<Pebbles> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 4));

  bool get _alive =>
      widget.kind == PebbleKind.loading || widget.kind == PebbleKind.looking;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_alive && !PocketNasMotion.reduced(context)) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.size,
        height: widget.size * 0.7,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) =>
              CustomPaint(painter: _PebblePainter(p, widget.kind, _c.value)),
        ),
      ),
    );
  }
}

class _PebblePainter extends CustomPainter {
  _PebblePainter(this.p, this.kind, this.t);

  final PocketNasPalette p;
  final PebbleKind kind;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 200;
    canvas.scale(s);
    Offset o(double x, double y) => Offset(x, y);
    final bob = math.sin(t * math.pi * 2);

    canvas.drawOval(
        Rect.fromCenter(center: o(100, 124), width: 124, height: 12),
        Paint()..color = p.text.withValues(alpha: p.dark ? 0.25 : 0.07));

    void pebble(Offset c, double r, SpaceCategory cat, [double phase = 0]) {
      final hue = categoryColor(p, cat);
      final dy = math.sin((t + phase) * math.pi * 2) * 2.2;
      final centre = c + Offset(0, dy);
      final fill = bubbleFill(p, hue);
      canvas.drawCircle(
          centre,
          r,
          Paint()
            ..shader = RadialGradient(
              center: const Alignment(-0.4, -0.5),
              radius: 1.05,
              colors: [
                Color.lerp(fill, Colors.white, p.dark ? 0.08 : 0.4)!,
                fill
              ],
            ).createShader(Rect.fromCircle(center: centre, radius: r)));
      canvas.drawCircle(
          centre,
          r - 0.75,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = Color.lerp(p.surface, hue, 0.78)!);
    }

    Paint stroke(Color c, double w) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..color = c;

    switch (kind) {
      case PebbleKind.loading:
      case PebbleKind.looking:
        pebble(o(70, 76), 38, SpaceCategory.video);
        pebble(o(128, 62), 26, SpaceCategory.image, 0.25);
        pebble(o(140, 100), 14, SpaceCategory.archive, 0.5);
        pebble(o(98, 108), 9, SpaceCategory.sheet, 0.75);
        if (kind == PebbleKind.looking) {
          final c = o(112 + bob * 2, 70);
          canvas.drawCircle(
              c, 24, Paint()..color = p.surface.withValues(alpha: 0.55));
          canvas.drawCircle(c, 24, stroke(p.accent, 3.5));
          canvas.drawLine(c + o(17, 17), c + o(36, 36), stroke(p.accent, 5));
        }
      case PebbleKind.empty:
        canvas.drawCircle(
            o(100, 68), 44, stroke(p.muted.withValues(alpha: 0.5), 2));
        canvas.drawCircle(
            o(100, 68), 28, stroke(p.muted.withValues(alpha: 0.35), 2));
        canvas.drawCircle(o(100, 68), 4, Paint()..color = p.muted);
      case PebbleKind.error:
        canvas.drawCircle(
            o(100, 68), 44, stroke(p.danger.withValues(alpha: 0.7), 2.5));
        canvas.drawCircle(
            o(100, 68), 44, Paint()..color = p.danger.withValues(alpha: 0.08));
        canvas.drawLine(o(100, 48), o(100, 74), stroke(p.danger, 4.5));
        canvas.drawCircle(o(100, 88), 3, Paint()..color = p.danger);
      case PebbleKind.offline:
        canvas.drawCircle(
            o(100, 68), 44, stroke(p.muted.withValues(alpha: 0.5), 2));
        final wifi = stroke(p.muted, 3.5);
        canvas.drawArc(
            Rect.fromCenter(center: o(100, 80), width: 56, height: 56),
            -math.pi * 0.84,
            math.pi * 0.68,
            false,
            wifi);
        canvas.drawArc(
            Rect.fromCenter(center: o(100, 80), width: 30, height: 30),
            -math.pi * 0.84,
            math.pi * 0.68,
            false,
            wifi);
        canvas.drawCircle(o(100, 80), 3, Paint()..color = p.muted);
        canvas.drawLine(o(76, 100), o(124, 40), stroke(p.danger, 3.5));
    }
  }

  @override
  bool shouldRepaint(covariant _PebblePainter old) =>
      old.t != t || old.kind != kind || old.p != p;
}

/// A little cluster of bubbles for the Tidy up page's link to the Space map.
class MiniMapArt extends StatelessWidget {
  const MiniMapArt({super.key, this.width = 190});

  final double width;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: width * 120 / 220,
        child: CustomPaint(painter: _MiniPainter(p)),
      ),
    );
  }
}

class _MiniPainter extends CustomPainter {
  _MiniPainter(this.p);
  final PocketNasPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 220);
    void bubble(double x, double y, double r, SpaceCategory cat,
        {bool ring = false}) {
      final hue = categoryColor(p, cat);
      final fill = bubbleFill(p, hue);
      final c = Offset(x, y);
      canvas.drawCircle(
          c,
          r,
          Paint()
            ..shader = RadialGradient(
              center: const Alignment(-0.4, -0.5),
              radius: 1.05,
              colors: [
                Color.lerp(fill, Colors.white, p.dark ? 0.08 : 0.4)!,
                fill
              ],
            ).createShader(Rect.fromCircle(center: c, radius: r)));
      canvas.drawCircle(
          c,
          r - 0.75,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = Color.lerp(p.surface, hue, 0.78)!);
      if (ring) {
        canvas.drawCircle(
            c,
            r * 0.8,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.25
              ..color = hue.withValues(alpha: 0.5));
      }
    }

    bubble(78, 64, 46, SpaceCategory.video, ring: true);
    bubble(150, 48, 30, SpaceCategory.image);
    bubble(176, 92, 17, SpaceCategory.doc);
    bubble(128, 98, 12, SpaceCategory.archive);
    bubble(30, 104, 9, SpaceCategory.sheet);
  }

  @override
  bool shouldRepaint(covariant _MiniPainter old) => old.p != p;
}
