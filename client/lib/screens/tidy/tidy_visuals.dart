import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../../services/format.dart' show groupDigits;
import '../../theme/pocket_nas_theme.dart';
import '../home_screen.dart' show formatBytes;
import 'tidy_controller.dart';

/// Colour of each clean-up category, derived from the palette so both themes stay in tune.
Color categoryColor(PocketNasPalette p, TidyCategory c) => switch (c) {
      TidyCategory.duplicates => p.accent,
      TidyCategory.large => p.accent2,
      TidyCategory.old => p.success,
      TidyCategory.junk => Color.lerp(p.accent, p.danger, 0.55)!,
    };

IconData categoryIcon(TidyCategory c) => switch (c) {
      TidyCategory.duplicates => Icons.file_copy_outlined,
      TidyCategory.large => Icons.inventory_2_outlined,
      TidyCategory.old => Icons.history_rounded,
      TidyCategory.junk => Icons.cleaning_services_outlined,
    };

String categoryTitle(TidyCategory c) => switch (c) {
      TidyCategory.duplicates => 'Duplicates',
      TidyCategory.large => 'Large files',
      TidyCategory.old => 'Old files',
      TidyCategory.junk => 'Junk',
    };

enum GaugeMode { idle, scanning, results, clean, error }

/// One slice of the results ring.
class GaugeSegment {
  const GaugeSegment(this.fraction, this.color);
  final double fraction;
  final Color color;
}

/// The big radial gauge: a track while idle, a spinning (or truly filling) arc while scanning,
/// category-coloured arcs that sweep in when results arrive, and a solid ring when all is tidy.
class TidyGauge extends StatefulWidget {
  const TidyGauge({
    super.key,
    required this.mode,
    required this.child,
    this.size = 240,
    this.progress,
    this.segments = const [],
    this.semanticLabel,
    this.semanticValue,
  });

  final GaugeMode mode;
  final double size;

  /// Scanning: 0-1 when the server reports it, null while the amount of work is unknown.
  final double? progress;
  final List<GaugeSegment> segments;
  final Widget child;
  final String? semanticLabel;
  final String? semanticValue;

  @override
  State<TidyGauge> createState() => _TidyGaugeState();
}

class _TidyGaugeState extends State<TidyGauge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1500));

  void _sync() {
    final spinning = widget.mode == GaugeMode.scanning &&
        widget.progress == null &&
        !PocketNasMotion.reduced(context);
    if (spinning && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!spinning && _spin.isAnimating) {
      _spin.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(TidyGauge old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final reduced = PocketNasMotion.reduced(context);
    final target = switch (widget.mode) {
      GaugeMode.results || GaugeMode.clean || GaugeMode.error => 1.0,
      GaugeMode.scanning => widget.progress?.clamp(0.0, 1.0) ?? 0.0,
      GaugeMode.idle => 0.0,
    };
    final ringColor = switch (widget.mode) {
      GaugeMode.clean => palette.success,
      GaugeMode.error => palette.danger,
      _ => palette.accent,
    };
    return Semantics(
      container: true,
      label: widget.semanticLabel,
      value: widget.semanticValue,
      child: SizedBox.square(
        dimension: widget.size,
        child: TweenAnimationBuilder<double>(
          // Fills from where it is, so the ring never jumps back when the mode changes.
          tween: Tween(begin: 0, end: target),
          duration: reduced
              ? Duration.zero
              : (widget.mode == GaugeMode.results
                  ? PocketNasMotion.slow + const Duration(milliseconds: 300)
                  : PocketNasMotion.medium),
          curve: Curves.easeOutCubic,
          builder: (context, sweep, _) => AnimatedBuilder(
            animation: _spin,
            builder: (context, _) => CustomPaint(
              painter: _GaugePainter(
                mode: widget.mode,
                sweep: sweep,
                spin: _spin.value,
                indeterminate: widget.mode == GaugeMode.scanning &&
                    widget.progress == null,
                segments: widget.segments,
                track: palette.raised,
                glow: palette.accentSoft,
                from: ringColor,
                to: widget.mode == GaugeMode.error ||
                        widget.mode == GaugeMode.clean
                    ? ringColor
                    : palette.accent2,
              ),
              child: Padding(
                  padding: EdgeInsets.all(widget.size * 0.14),
                  child: Center(child: widget.child)),
            ),
          ),
        ),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter({
    required this.mode,
    required this.sweep,
    required this.spin,
    required this.indeterminate,
    required this.segments,
    required this.track,
    required this.glow,
    required this.from,
    required this.to,
  });

  final GaugeMode mode;
  final double sweep;
  final double spin;
  final bool indeterminate;
  final List<GaugeSegment> segments;
  final Color track;
  final Color glow;
  final Color from;
  final Color to;

  static const _start = -math.pi / 2;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.07;
    final rect = Offset(stroke / 2, stroke / 2) &
        Size(size.width - stroke, size.height - stroke);
    final radius = rect.width / 2;
    final centre = rect.center;

    // A soft disc inside the ring keeps the centre readable on both themes.
    canvas.drawCircle(
      centre,
      radius - stroke * 0.9,
      Paint()
        ..shader = RadialGradient(
                colors: [glow, glow.withValues(alpha: 0)],
                stops: const [0.2, 1])
            .createShader(Rect.fromCircle(center: centre, radius: radius)),
    );

    Paint ring(Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color;

    canvas.drawArc(rect, 0, math.pi * 2, false, ring(track));

    switch (mode) {
      case GaugeMode.idle:
        return;
      case GaugeMode.scanning:
        final paint = ring(from)
          ..shader = SweepGradient(
            startAngle: 0,
            endAngle: math.pi * 2,
            colors: [from, to, from],
            transform: const GradientRotation(_start),
          ).createShader(rect);
        if (indeterminate) {
          canvas.drawArc(rect, _start + spin * math.pi * 2, math.pi * 2 * 0.28,
              false, paint);
        } else if (sweep > 0) {
          canvas.drawArc(rect, _start, math.pi * 2 * sweep, false, paint);
        }
      case GaugeMode.clean:
      case GaugeMode.error:
        canvas.drawArc(rect, _start, math.pi * 2 * sweep, false, ring(from));
      case GaugeMode.results:
        _paintSegments(canvas, rect, radius, stroke);
    }
  }

  void _paintSegments(Canvas canvas, Rect rect, double radius, double stroke) {
    // A slice never gets thinner than a sliver you can see, so small categories stay on the ring.
    const floor = 0.07;
    final raw = segments.where((s) => s.fraction > 0).toList();
    final rawTotal = raw.fold<double>(0, (n, s) => n + s.fraction);
    if (rawTotal <= 0) return;
    final shown = [
      for (final s in raw)
        GaugeSegment(math.max(s.fraction / rawTotal, floor), s.color)
    ];
    final total = shown.fold<double>(0, (n, s) => n + s.fraction);
    final cap = (stroke / 2) / radius;
    final gap = shown.length > 1 ? cap * 2 + 0.04 : 0.0;
    var at = 0.0;
    for (final s in shown) {
      final span = s.fraction / total * math.pi * 2;
      final from = at;
      at += span;
      // The sweep reveals the ring clockwise, segment by segment.
      final visible = (sweep * math.pi * 2 - from).clamp(0.0, span);
      if (visible <= 0) continue;
      final start = _start + from + gap / 2;
      var length = (visible - (visible >= span ? gap : 0)).clamp(0.0, span);
      if (shown.length > 1 && length <= 0.0) length = 0.001;
      canvas.drawArc(
        rect,
        start,
        length,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = s.color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GaugePainter old) =>
      old.mode != mode ||
      old.sweep != sweep ||
      old.spin != spin ||
      old.indeterminate != indeterminate ||
      old.segments != segments ||
      old.track != track ||
      old.from != from;
}

/// A byte count that counts up from zero (and down again when space is freed). Shows the final
/// value at once when the platform asks for reduced motion.
class BytesCount extends StatelessWidget {
  const BytesCount(
      {super.key,
      required this.bytes,
      required this.style,
      required this.unitStyle});

  final int bytes;
  final TextStyle style;
  final TextStyle unitStyle;

  @override
  Widget build(BuildContext context) {
    final reduced = PocketNasMotion.reduced(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: bytes.toDouble()),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 1100),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) {
        final text = formatBytes(v.round());
        final space = text.indexOf(' ');
        return Text.rich(
          TextSpan(children: [
            TextSpan(text: text.substring(0, space), style: style),
            TextSpan(text: ' ${text.substring(space + 1)}', style: unitStyle),
          ]),
          textAlign: TextAlign.center,
          maxLines: 1,
        );
      },
    );
  }
}

/// A whole number that counts up, for item totals.
String itemsLabel(int n, {bool more = false}) =>
    '${groupDigits(n)}${more ? '+' : ''}';

/// A check that draws itself inside a growing circle.
class AnimatedCheck extends StatelessWidget {
  const AnimatedCheck({super.key, this.size = 88, this.color, this.icon});

  final double size;
  final Color? color;

  /// A different glyph (for the "nothing moved" case); drawn static.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final tone = color ?? palette.success;
    final reduced = PocketNasMotion.reduced(context);
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: reduced ? Duration.zero : const Duration(milliseconds: 700),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => SizedBox.square(
          dimension: size,
          child: icon != null
              ? Container(
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tone.withValues(alpha: 0.14 * t)),
                  child: Icon(icon, color: tone, size: size * 0.5),
                )
              : CustomPaint(painter: _CheckPainter(t: t, color: tone)),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter({required this.t, required this.color});

  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final disc = Curves.easeOutBack.transform((t / 0.55).clamp(0.0, 1.0));
    canvas.drawCircle(
        c, r * disc, Paint()..color = color.withValues(alpha: 0.14));
    canvas.drawCircle(
      c,
      r * disc - 1.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = color.withValues(alpha: 0.9),
    );
    final draw = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
    if (draw <= 0) return;
    final path = Path()
      ..moveTo(c.dx - r * 0.30, c.dy + r * 0.02)
      ..lineTo(c.dx - r * 0.08, c.dy + r * 0.24)
      ..lineTo(c.dx + r * 0.32, c.dy - r * 0.20);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.075
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    for (final PathMetric m in path.computeMetrics()) {
      canvas.drawPath(
          m.extractPath(0, m.length * Curves.easeOutCubic.transform(draw)),
          paint);
    }
  }

  @override
  bool shouldRepaint(covariant _CheckPainter old) =>
      old.t != t || old.color != color;
}

/// The resting picture inside the gauge before the first scan: a folder of tidy files with a few sparkles.
class TidyIllustration extends StatelessWidget {
  const TidyIllustration({super.key, this.size = 120});

  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return ExcludeSemantics(
        child: CustomPaint(
            size: Size.square(size), painter: _IllustrationPainter(palette)));
  }
}

class _IllustrationPainter extends CustomPainter {
  _IllustrationPainter(this.p);

  final PocketNasPalette p;

  Path _star(Offset c, double r) {
    final k = r * 0.28;
    return Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx + k, c.dy - k, c.dx + r, c.dy)
      ..quadraticBezierTo(c.dx + k, c.dy + k, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx - k, c.dy + k, c.dx - r, c.dy)
      ..quadraticBezierTo(c.dx - k, c.dy - k, c.dx, c.dy - r)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    Offset at(double x, double y) => Offset(s * x, s * y);

    // Two sheets peeking out of the folder.
    void sheet(double angle, Offset c, Color fill) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angle);
      final r = RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset.zero, width: s * 0.38, height: s * 0.46),
          Radius.circular(s * 0.04));
      canvas.drawRRect(r, Paint()..color = fill);
      canvas.drawRRect(
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = p.line);
      final line = Paint()
        ..color = p.line
        ..strokeWidth = s * 0.016
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < 3; i++) {
        canvas.drawLine(Offset(-s * 0.12, -s * 0.1 + i * s * 0.07),
            Offset(s * (i == 2 ? 0.02 : 0.12), -s * 0.1 + i * s * 0.07), line);
      }
      canvas.restore();
    }

    sheet(-0.16, at(0.4, 0.4), p.surface);
    sheet(0.12, at(0.58, 0.38), Color.lerp(p.surface, p.raised, 0.5)!);

    // The folder.
    final tab = Path()
      ..moveTo(s * 0.16, s * 0.46)
      ..lineTo(s * 0.16, s * 0.35)
      ..quadraticBezierTo(s * 0.16, s * 0.31, s * 0.2, s * 0.31)
      ..lineTo(s * 0.36, s * 0.31)
      ..lineTo(s * 0.42, s * 0.38)
      ..lineTo(s * 0.8, s * 0.38)
      ..lineTo(s * 0.8, s * 0.46)
      ..close();
    canvas.drawPath(tab, Paint()..color = p.accent.withValues(alpha: 0.55));
    final bodyRect = Rect.fromLTWH(s * 0.16, s * 0.46, s * 0.68, s * 0.36);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bodyRect, Radius.circular(s * 0.06)),
      Paint()
        ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [p.accent2, p.accent]).createShader(bodyRect),
    );

    // Sparkles.
    canvas.drawPath(
        _star(at(0.80, 0.22), s * 0.085), Paint()..color = p.accent2);
    canvas.drawPath(
        _star(at(0.22, 0.20), s * 0.05), Paint()..color = p.success);
    canvas.drawPath(_star(at(0.88, 0.52), s * 0.04), Paint()..color = p.accent);
    canvas.drawCircle(at(0.12, 0.5), s * 0.015, Paint()..color = p.accent2);
  }

  @override
  bool shouldRepaint(covariant _IllustrationPainter old) => old.p != p;
}
