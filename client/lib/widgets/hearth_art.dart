import 'dart:math' as math;

import 'package:flutter/material.dart';

class HearthMark extends StatelessWidget {
  const HearthMark({super.key, this.size = 36, this.color = const Color(0xFF2F6FED)});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _MarkPainter(color),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.07
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final w = size.width;
    final h = size.height;
    final roof = Path()
      ..moveTo(w * 0.16, h * 0.52)
      ..lineTo(w * 0.5, h * 0.16)
      ..lineTo(w * 0.84, h * 0.52);
    canvas.drawPath(roof, paint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.28, h * 0.48, w * 0.44, h * 0.36),
        Radius.circular(w * 0.06),
      ),
      paint,
    );
    canvas.drawCircle(
      Offset(w * 0.5, h * 0.66),
      w * 0.045,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _MarkPainter oldDelegate) => oldDelegate.color != color;
}

class StorageGlyph extends StatefulWidget {
  const StorageGlyph({super.key, required this.kind, required this.used});

  final String kind;
  final double used;

  @override
  State<StorageGlyph> createState() => _StorageGlyphState();
}

class _StorageGlyphState extends State<StorageGlyph> with TickerProviderStateMixin {
  late final AnimationController _spin;
  late final AnimationController _level;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));
    _level = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce) {
      _spin.stop();
      _level.value = widget.used.clamp(0, 1);
    } else {
      if (!_spin.isAnimating) {
        _spin.repeat();
      }
      _level.animateTo(widget.used.clamp(0, 1));
    }
  }

  @override
  void didUpdateWidget(StorageGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.used != widget.used && !MediaQuery.disableAnimationsOf(context)) {
      _level.animateTo(widget.used.clamp(0, 1));
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    _level.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_spin, _level]),
      builder: (context, _) {
        return CustomPaint(
          size: const Size(112, 84),
          painter: _StoragePainter(
            kind: widget.kind,
            level: _level.value,
            spin: _spin.value,
          ),
        );
      },
    );
  }
}

class _StoragePainter extends CustomPainter {
  _StoragePainter({required this.kind, required this.level, required this.spin});

  final String kind;
  final double level;
  final double spin;

  @override
  void paint(Canvas canvas, Size size) {
    final external = kind == 'external';
    final accent = external
        ? const Color(0xFFF0A202)
        : kind == 'unknown'
            ? const Color(0xFF5B6B7C)
            : const Color(0xFF2F6FED);
    final wash = external
        ? const Color(0xFFFFF4DC)
        : kind == 'unknown'
            ? const Color(0xFFEEF2F6)
            : const Color(0xFFE7F0FF);
    final w = size.width;
    final h = size.height;
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.02, h * 0.12, w * 0.58, h * 0.76),
      Radius.circular(h * 0.16),
    );
    canvas.drawRRect(body, Paint()..color = wash);
    canvas.drawRRect(
      body,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    final inner = Rect.fromLTWH(w * 0.08, h * 0.22, w * 0.46, h * 0.56);
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(inner, Radius.circular(h * 0.1)));
    final fillHeight = inner.height * level.clamp(0, 1);
    canvas.drawRect(
      Rect.fromLTWH(inner.left, inner.bottom - fillHeight, inner.width, fillHeight),
      Paint()..color = accent.withValues(alpha: 0.34),
    );
    canvas.restore();

    if (external) {
      final plug = RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.58, h * 0.38, w * 0.1, h * 0.24),
        const Radius.circular(2),
      );
      canvas.drawRRect(plug, Paint()..color = accent);
      final phase = spin * 20;
      final dash = Paint()
        ..color = accent
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      for (var i = 0; i < 3; i++) {
        final x = w * 0.72 + ((i * 8 + phase) % 22);
        canvas.drawLine(Offset(x, h * 0.5), Offset(x + 4, h * 0.5), dash);
      }
    } else {
      final center = Offset(w * 0.32, h * 0.5);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(spin * math.pi * 2);
      final ring = Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      canvas.drawCircle(Offset.zero, h * 0.16, Paint()..color = Colors.white);
      canvas.drawCircle(Offset.zero, h * 0.16, ring);
      canvas.drawCircle(Offset.zero, h * 0.08, ring);
      final spoke = Paint()
        ..color = accent
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(0, -h * 0.14), Offset(0, -h * 0.05), spoke);
      canvas.drawLine(Offset(0, h * 0.05), Offset(0, h * 0.14), spoke);
      canvas.drawLine(Offset(-h * 0.14, 0), Offset(-h * 0.05, 0), spoke);
      canvas.drawLine(Offset(h * 0.05, 0), Offset(h * 0.14, 0), spoke);
      canvas.restore();
      canvas.drawCircle(center, h * 0.028, Paint()..color = accent);
      final arm = Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: Offset(w * 0.42, h * 0.5), radius: h * 0.2),
        -math.pi / 2.4,
        math.pi / 1.2,
        false,
        arm,
      );
    }

    final ledOpacity = 0.35 + (0.65 * (0.5 + 0.5 * math.sin(spin * math.pi * 4)));
    canvas.drawCircle(
      Offset(w * 0.52, h * 0.24),
      h * 0.035,
      Paint()..color = const Color(0xFF22A06B).withValues(alpha: ledOpacity),
    );

    final ringCenter = Offset(w * 0.84, h * 0.5);
    final radius = h * 0.2;
    final track = Paint()
      ..color = const Color(0xFFE6EDF5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    final arc = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(ringCenter, radius, Paint()..color = Colors.white);
    canvas.drawCircle(ringCenter, radius, track);
    canvas.drawArc(
      Rect.fromCircle(center: ringCenter, radius: radius),
      -math.pi / 2,
      math.pi * 2 * level.clamp(0, 1),
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant _StoragePainter oldDelegate) {
    return oldDelegate.kind != kind || oldDelegate.level != level || oldDelegate.spin != spin;
  }
}
