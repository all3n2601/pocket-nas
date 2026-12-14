import 'package:flutter/material.dart';

class Scenery extends StatelessWidget {
  const Scenery({super.key, required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SceneryPainter(dark: dark),
      child: const SizedBox.expand(),
    );
  }
}

class _SceneryPainter extends CustomPainter {
  _SceneryPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final sky = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: dark
            ? const [Color(0xFF070D18), Color(0xFF1A3358), Color(0xFF3D2C44), Color(0xFF1B2433)]
            : const [Color(0xFF6EAFE6), Color(0xFFC5DFF6), Color(0xFFF6D3AE), Color(0xFFF8EAD8)],
        stops: const [0, 0.45, 0.72, 1],
      ).createShader(rect);
    canvas.drawRect(rect, sky);

    final orb = Offset(size.width * 0.78, size.height * 0.18);
    canvas.drawCircle(
      orb,
      size.width * 0.045,
      Paint()..color = dark ? const Color(0x29F4F0E2) : const Color(0x73FFF4D2),
    );
    canvas.drawCircle(
      orb,
      size.width * 0.026,
      Paint()..color = dark ? const Color(0xFFF6F3E8) : const Color(0xFFFFF8E4),
    );

    if (dark) {
      final star = Paint()..color = Colors.white;
      for (final spot in const [
        Offset(0.12, 0.1),
        Offset(0.2, 0.18),
        Offset(0.34, 0.08),
        Offset(0.48, 0.14),
        Offset(0.58, 0.07),
      ]) {
        canvas.drawCircle(Offset(size.width * spot.dx, size.height * spot.dy), 1.5, star);
      }
    }

    _ridge(canvas, size, 0.58, dark ? const Color(0xFF4A6A90) : const Color(0xFFD7E6F4), 0.08);
    _ridge(canvas, size, 0.68, dark ? const Color(0xFF2C4564) : const Color(0xFF8EABC6), 0.12);
    _ridge(canvas, size, 0.8, dark ? const Color(0xFF17283C) : const Color(0xFF5D7C9B), 0.1);
  }

  void _ridge(Canvas canvas, Size size, double y, Color color, double peak) {
    final path = Path()
      ..moveTo(0, size.height * y)
      ..quadraticBezierTo(size.width * 0.25, size.height * (y - peak), size.width * 0.45, size.height * (y - peak * 0.35))
      ..quadraticBezierTo(size.width * 0.7, size.height * (y - peak * 1.1), size.width, size.height * (y - peak * 0.4))
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SceneryPainter oldDelegate) => oldDelegate.dark != dark;
}
