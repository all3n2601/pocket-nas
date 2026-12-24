import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/pocket_nas_theme.dart';

/// Used share of a disk as 0-100. Anything that is not a finite, positive total
/// reads as 0 so rings never draw NaN or negative arcs.
double ringPercent(num used, num total) {
  if (!used.isFinite || !total.isFinite || total <= 0) return 0;
  return (used / total * 100).clamp(0, 100).toDouble();
}

Path _vaultHouse() => Path()
  ..moveTo(9.5, 16.4)
  ..lineTo(16, 10.6)
  ..lineTo(22.5, 16.4)
  ..lineTo(22.5, 22.2)
  ..arcToPoint(const Offset(20.7, 24), radius: const Radius.circular(1.8))
  ..lineTo(11.3, 24)
  ..arcToPoint(const Offset(9.5, 22.2), radius: const Radius.circular(1.8))
  ..close();

class PocketNasMark extends StatefulWidget {
  const PocketNasMark({super.key, this.size = 28, this.animated = false});

  final double size;
  final bool animated;

  @override
  State<PocketNasMark> createState() => _PocketNasMarkState();
}

class _PocketNasMarkState extends State<PocketNasMark> with SingleTickerProviderStateMixin {
  late final AnimationController _flicker =
      AnimationController(vsync: this, duration: const Duration(seconds: 3));

  void _sync() {
    final shouldRun = widget.animated && !PocketNasMotion.reduced(context);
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
  void didUpdateWidget(PocketNasMark oldWidget) {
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
    final palette = PocketNasScope.of(context);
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

  final PocketNasPalette palette;
  final Animation<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 32, size.height / 32);
    final bgRect = RRect.fromRectAndRadius(const Rect.fromLTWH(2, 2, 28, 28), const Radius.circular(9));
    final gradient = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomLeft,
        end: Alignment.topRight,
        colors: [const Color(0xFF1D4ED8), palette.accent, palette.accent2],
      ).createShader(const Rect.fromLTWH(2, 2, 28, 28));
    canvas.drawRRect(bgRect, gradient);

    // Subtle top sheen border
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(2.75, 2.75, 26.5, 26.5), const Radius.circular(8.25)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.center,
          colors: [Colors.white.withValues(alpha: 0.34), Colors.white.withValues(alpha: 0)],
        ).createShader(const Rect.fromLTWH(2, 2, 28, 16)),
    );

    final house = _vaultHouse();
    canvas.drawPath(house, Paint()..color = Colors.white.withValues(alpha: 0.18));
    canvas.drawPath(
      house,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.65
        ..strokeJoin = StrokeJoin.round,
    );

    final wave = 0.5 + 0.5 * math.sin(t.value * math.pi * 2);
    canvas.save();
    canvas.translate(16, 20.2);
    canvas.scale(1 + 0.06 * wave, 1 + 0.04 * wave);
    canvas.translate(-16, -20.2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(13.5, 16.4, 5, 7.6), const Radius.circular(2.5)),
      Paint()..color = Colors.white.withValues(alpha: 0.90 + 0.10 * wave),
    );
    canvas.restore();

    canvas.drawCircle(const Offset(16, 7.3), 1.45, Paint()..color = Colors.white.withValues(alpha: 0.9));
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
    final palette = PocketNasScope.of(context);
    final percent = ringPercent(used, total);
    final rounded = percent.round();
    final critical = percent >= 90;
    final duration = PocketNasMotion.reduced(context) ? Duration.zero : PocketNasMotion.slow;
    return Semantics(
      label: '$label: $rounded% used',
      container: true,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: percent / 100),
          duration: duration,
          curve: PocketNasMotion.curve,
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
