import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/hearth_theme.dart';

/// Used share of a disk as 0-100. Anything that is not a finite, positive total
/// reads as 0 so rings never draw NaN or negative arcs.
double ringPercent(num used, num total) {
  if (!used.isFinite || !total.isFinite || total <= 0) return 0;
  return (used / total * 100).clamp(0, 100).toDouble();
}

Path _outerFlame() => Path()
  ..moveTo(16, 2)
  ..cubicTo(16.9, 6.6, 23.2, 10, 23.2, 17.6)
  ..arcToPoint(const Offset(8.8, 17.6), radius: const Radius.circular(7.2), clockwise: true)
  ..cubicTo(8.8, 14.6, 10.4, 12.4, 12, 10.6)
  ..cubicTo(12.2, 12.8, 13.3, 14, 14.6, 14.4)
  ..cubicTo(14.2, 11, 14.4, 6.2, 16, 2)
  ..close();

Path _innerFlame() => Path()
  ..moveTo(16, 14.8)
  ..cubicTo(16.5, 17.1, 19.2, 18.2, 19.2, 20.8)
  ..arcToPoint(const Offset(12.8, 20.8), radius: const Radius.circular(3.2), clockwise: true)
  ..cubicTo(12.8, 19.1, 13.9, 18, 14.5, 16.9)
  ..cubicTo(15, 17.7, 15.5, 18, 15.9, 18)
  ..cubicTo(15.7, 17, 15.9, 15.8, 16, 14.8)
  ..close();

class HearthMark extends StatefulWidget {
  const HearthMark({super.key, this.size = 28, this.animated = false});

  final double size;
  final bool animated;

  @override
  State<HearthMark> createState() => _HearthMarkState();
}

class _HearthMarkState extends State<HearthMark> with SingleTickerProviderStateMixin {
  late final AnimationController _flicker =
      AnimationController(vsync: this, duration: const Duration(seconds: 3));

  void _sync() {
    final shouldRun = widget.animated && !HearthMotion.reduced(context);
    if (shouldRun && !_flicker.isAnimating) {
      _flicker.repeat();
    } else if (!shouldRun && _flicker.isAnimating) {
      _flicker.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(HearthMark oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _flicker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = HearthScope.of(context);
    return RepaintBoundary(
      child: ExcludeSemantics(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _MarkPainter(palette: palette, t: _flicker),
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({required this.palette, required this.t}) : super(repaint: t);

  final HearthPalette palette;
  final Animation<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 32, size.height / 32);
    final gradient = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [palette.accent, palette.accent2],
      ).createShader(const Rect.fromLTWH(0, 2, 32, 28));
    canvas.drawPath(_outerFlame(), gradient);

    final wave = math.sin(t.value * math.pi * 2);
    canvas.save();
    canvas.translate(16, 26);
    canvas.scale(1 + 0.04 * wave, 1 - 0.05 * wave);
    canvas.translate(-16, -26);
    canvas.drawPath(_innerFlame(), Paint()..color = palette.bg.withValues(alpha: 0.88));
    canvas.restore();

    canvas.drawLine(
      const Offset(7, 28.5),
      const Offset(25, 28.5),
      Paint()
        ..color = palette.muted.withValues(alpha: 0.6)
        ..strokeWidth = 1.75
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _MarkPainter old) => old.palette != palette;
}

class StorageRing extends StatelessWidget {
  const StorageRing({super.key, required this.used, required this.total, required this.label, this.size = 96});

  final int used;
  final int total;
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = HearthScope.of(context);
    final percent = ringPercent(used, total);
    final rounded = percent.round();
    final critical = percent >= 90;
    final duration = HearthMotion.reduced(context) ? Duration.zero : HearthMotion.slow;
    return Semantics(
      label: '$label: $rounded% used',
      container: true,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: percent / 100),
          duration: duration,
          curve: HearthMotion.curve,
          builder: (context, value, _) {
            return CustomPaint(
              painter: _RingPainter(
                value: value,
                track: palette.raised,
                from: critical ? palette.danger : palette.accent,
                to: critical ? palette.danger : palette.accent2,
              ),
              child: Center(
                child: Text(
                  '$rounded%',
                  style: TextStyle(
                    fontSize: size * 0.17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: critical ? palette.danger : palette.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.value, required this.track, required this.from, required this.to});

  final double value;
  final Color track;
  final Color from;
  final Color to;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * (8 / 96);
    final rect = Offset(stroke / 2, stroke / 2) & Size(size.width - stroke, size.height - stroke);
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );
    if (value <= 0) return;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * value,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..shader = LinearGradient(colors: [from, to], begin: Alignment.topLeft, end: Alignment.bottomRight)
            .createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.value != value || old.track != track || old.from != from || old.to != to;
}
