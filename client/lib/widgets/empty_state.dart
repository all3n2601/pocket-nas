import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/pocket_nas_theme.dart';

enum EmptyKind { folder, photos }

class EmptyState extends StatefulWidget {
  const EmptyState({super.key, required this.kind, required this.message, this.hint, this.actionLabel, this.onAction});

  final EmptyKind kind;
  final String message;

  /// A second, quieter line: what to do next.
  final String? hint;

  /// An optional button under the text, for the obvious next step.
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  State<EmptyState> createState() => _EmptyStateState();
}

class _EmptyStateState extends State<EmptyState> with SingleTickerProviderStateMixin {
  // Three gentle bobs, then it rests.
  late final AnimationController _float = AnimationController(vsync: this, duration: const Duration(seconds: 12));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started && !PocketNasMotion.reduced(context)) {
      _started = true;
      _float.forward();
    }
  }

  @override
  void dispose() {
    _float.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: CustomPaint(
              size: const Size(160, 120),
              painter: _IllustrationPainter(kind: widget.kind, palette: palette, t: _float),
            ),
          ),
          const SizedBox(height: 12),
          Text(widget.message, textAlign: TextAlign.center, style: TextStyle(color: palette.muted, height: 1.4)),
          if (widget.hint != null) ...[
            const SizedBox(height: 6),
            Text(widget.hint!, textAlign: TextAlign.center, style: TextStyle(color: palette.muted, height: 1.4, fontSize: 13)),
          ],
          if (widget.actionLabel != null && widget.onAction != null) ...[
            const SizedBox(height: 14),
            FilledButton(onPressed: widget.onAction, child: Text(widget.actionLabel!)),
          ],
        ],
      ),
    );
  }
}

class _IllustrationPainter extends CustomPainter {
  _IllustrationPainter({required this.kind, required this.palette, required this.t}) : super(repaint: t);

  final EmptyKind kind;
  final PocketNasPalette palette;
  final Animation<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final bob = t.value >= 1 ? 0.0 : -5 * math.sin(t.value * math.pi * 6).abs();
    final fill = Paint()..color = palette.surface;
    final back = Paint()..color = palette.raised;
    final accentStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = palette.accent;

    canvas.drawOval(Rect.fromCenter(center: const Offset(80, 106), width: 92, height: 12), back);
    canvas.translate(0, bob);

    if (kind == EmptyKind.folder) {
      final backShape = Path()
        ..moveTo(32, 34)
        ..quadraticBezierTo(32, 26, 40, 26)
        ..lineTo(62, 26)
        ..lineTo(70, 35)
        ..lineTo(120, 35)
        ..quadraticBezierTo(128, 35, 128, 43)
        ..lineTo(128, 87)
        ..quadraticBezierTo(128, 95, 120, 95)
        ..lineTo(40, 95)
        ..quadraticBezierTo(32, 95, 32, 87)
        ..close();
      canvas.drawPath(backShape, back);
      final front = RRect.fromRectAndRadius(const Rect.fromLTWH(28, 44, 104, 53), const Radius.circular(8));
      canvas.drawRRect(front, fill);
      canvas.drawRRect(front, accentStroke);
      canvas.drawLine(const Offset(80, 62), const Offset(80, 76), accentStroke);
      canvas.drawLine(const Offset(73, 69), const Offset(87, 69), accentStroke);
    } else {
      canvas.save();
      canvas.translate(78, 53);
      canvas.rotate(-8 * math.pi / 180);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 68, height: 62), const Radius.circular(10)), back);
      canvas.restore();
      canvas.save();
      canvas.translate(84, 61);
      canvas.rotate(5 * math.pi / 180);
      final photo = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 68, height: 62), const Radius.circular(10));
      canvas.drawRRect(photo, fill);
      canvas.drawRRect(photo, accentStroke);
      canvas.drawCircle(const Offset(-12, -11), 7, Paint()..color = palette.accent2);
      final hill = Path()
        ..moveTo(-30, 23)
        ..lineTo(-10, 3)
        ..lineTo(2, 15)
        ..lineTo(10, 7)
        ..lineTo(28, 23);
      canvas.drawPath(hill, accentStroke);
      canvas.restore();
    }
    canvas.translate(0, -bob);
    canvas.drawCircle(const Offset(26, 30), 2.5, Paint()..color = palette.accent2);
    canvas.drawLine(const Offset(140, 56), const Offset(140, 62), accentStroke);
    canvas.drawLine(const Offset(137, 59), const Offset(143, 59), accentStroke);
  }

  @override
  bool shouldRepaint(covariant _IllustrationPainter old) => old.kind != kind || old.palette != palette;
}
