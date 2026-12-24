import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/pocket_nas_theme.dart';

class BackupRing extends StatefulWidget {
  const BackupRing({super.key, required this.value, this.size = 140, this.child});

  /// 0-1 progress, or null while the amount of work is unknown.
  final double? value;
  final double size;
  final Widget? child;

  @override
  State<BackupRing> createState() => _BackupRingState();
}

class _BackupRingState extends State<BackupRing> with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  void _sync() {
    final spinning = widget.value == null && !PocketNasMotion.reduced(context);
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
  void didUpdateWidget(BackupRing oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    final raw = widget.value;
    final clamped = raw == null || !raw.isFinite ? null : raw.clamp(0.0, 1.0).toDouble();
    final duration = PocketNasMotion.reduced(context) ? Duration.zero : PocketNasMotion.medium;
    return Semantics(
      label: 'Backup progress',
      value: clamped == null ? 'In progress' : '${(clamped * 100).round()}%',
      container: true,
      child: SizedBox.square(
        dimension: widget.size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: clamped ?? 0),
          duration: duration,
          curve: PocketNasMotion.curve,
          builder: (context, progress, child) {
            return AnimatedBuilder(
              animation: _spin,
              builder: (context, _) => CustomPaint(
                painter: _BackupPainter(
                  progress: clamped == null ? 0.28 : progress,
                  rotation: clamped == null ? _spin.value * math.pi * 2 : 0,
                  track: palette.raised,
                  from: palette.accent,
                  to: palette.accent2,
                ),
                child: Center(child: child),
              ),
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}

class _BackupPainter extends CustomPainter {
  _BackupPainter({required this.progress, required this.rotation, required this.track, required this.from, required this.to});

  final double progress;
  final double rotation;
  final Color track;
  final Color from;
  final Color to;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.075;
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
    if (progress <= 0) return;
    canvas.drawArc(
      rect,
      -math.pi / 2 + rotation,
      math.pi * 2 * progress,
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
  bool shouldRepaint(covariant _BackupPainter old) =>
      old.progress != progress || old.rotation != rotation || old.track != track;
}
