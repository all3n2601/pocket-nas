import 'package:flutter/material.dart';

import '../theme/pocket_nas_theme.dart';
import 'pocket_nas_art.dart';

/// The launch intro: the logo mark pops in over a soft expanding pulse, the
/// wordmark rises in letter by letter, the tagline fades in, then everything
/// fades away to reveal [child].
///
/// [child] is built from the first frame and stays underneath, so whatever the
/// app does at start-up (restoring the saved session) keeps running while the
/// intro plays. The overlay leaves at max(animation, [ready]): once [ready] it
/// never adds more than its short fade-out, and a slow start just holds the
/// finished frame until [ready].
///
/// It plays once for the lifetime of this state. [enabled] is read once, when
/// the state is created, so flipping it later neither cuts nor replays a run.
/// Reduced motion (like the other animations in the app) skips it entirely.
/// Tapping anywhere skips it.
class IntroSplash extends StatefulWidget {
  const IntroSplash({super.key, required this.child, this.ready = true, this.enabled = true});

  final Widget child;

  /// True once the app can show its real first screen.
  final bool ready;

  /// False skips the intro (the "Show intro animation" setting).
  final bool enabled;

  static const overlayKey = ValueKey<String>('intro-splash');

  /// Matches the native launch image (120 pt, centred) so the hand-off from the
  /// platform launch screen lands on the same mark in the same place.
  static const markSize = 120.0;

  static const entrance = Duration(milliseconds: 1400);
  static const exit = Duration(milliseconds: 350);
  static const skipExit = Duration(milliseconds: 160);

  @override
  State<IntroSplash> createState() => _IntroSplashState();
}

class _IntroSplashState extends State<IntroSplash> with TickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(vsync: this, duration: IntroSplash.entrance);
  late final AnimationController _exit = AnimationController(vsync: this, duration: IntroSplash.exit);
  late final bool _enabled = widget.enabled;
  bool _decided = false;
  bool _showing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_decided) return;
    _decided = true;
    // Same rule as the rest of the app's motion: reduced motion means no intro.
    _showing = _enabled && !PocketNasMotion.reduced(context);
    if (_showing) {
      _enter.addStatusListener(_entered);
      _exit.addStatusListener(_exited);
      _enter.forward();
    }
  }

  void _entered(AnimationStatus status) {
    if (status == AnimationStatus.completed) _leaveIfReady();
  }

  void _exited(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) setState(() => _showing = false);
  }

  void _leaveIfReady() {
    if (!_showing || _exit.isAnimating || _exit.value > 0) return;
    if (_enter.isCompleted && widget.ready) _exit.forward();
  }

  void _skip() {
    if (!_showing || _exit.isAnimating || _exit.value > 0) return;
    _enter.stop();
    _exit.duration = IntroSplash.skipExit;
    _exit.forward();
  }

  @override
  void didUpdateWidget(IntroSplash oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ready && !oldWidget.ready) _leaveIfReady();
  }

  @override
  void dispose() {
    _enter.dispose();
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(excluding: _showing, child: widget.child),
        if (_showing)
          Positioned.fill(
            key: IntroSplash.overlayKey,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _skip,
              child: FadeTransition(
                opacity: ReverseAnimation(CurvedAnimation(parent: _exit, curve: Curves.easeInCubic)),
                child: _IntroArt(t: _enter),
              ),
            ),
          ),
      ],
    );
  }
}

/// Maps the entrance controller onto the individual beats.
class _IntroArt extends StatelessWidget {
  const _IntroArt({required this.t});

  final Animation<double> t;

  static const _word = 'Pocket NAS';

  double _beat(double from, double to, [Curve curve = Curves.easeOutCubic]) =>
      Interval(from, to, curve: curve).transform(t.value);

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    const mark = IntroSplash.markSize;
    return Material(
      color: palette.bg,
      child: Semantics(
        container: true,
        label: 'Pocket NAS',
        hint: 'Tap to skip',
        excludeSemantics: true,
        child: AnimatedBuilder(
          animation: t,
          builder: (context, _) {
            final markIn = _beat(0, 0.45, Curves.easeOutBack);
            final markFade = _beat(0, 0.2);
            final pulse = _beat(0.05, 0.8);
            return Center(
              child: SizedBox(
                width: 320,
                height: mark,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: OverflowBox(
                        maxWidth: 700,
                        maxHeight: 700,
                        child: RepaintBoundary(
                          child: CustomPaint(
                            size: const Size.square(700),
                            painter: _PulsePainter(palette: palette, pulse: pulse, settle: markFade),
                          ),
                        ),
                      ),
                    ),
                    Opacity(
                      opacity: 0.55 + 0.45 * markFade,
                      child: Transform.scale(scale: 0.86 + 0.14 * markIn, child: const PocketNasMark(size: mark)),
                    ),
                    Positioned(
                      top: mark + 26,
                      left: 0,
                      right: 0,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Scales down rather than overflowing with large system fonts.
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < _word.length; i++) _letter(palette, i),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Opacity(
                            opacity: _beat(0.62, 0.92),
                            child: Text(
                              'Your files, at home.',
                              style: TextStyle(
                                color: palette.muted,
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _letter(PocketNasPalette palette, int i) {
    final start = 0.3 + i * 0.035;
    final p = _beat(start, start + 0.28);
    return Opacity(
      opacity: p,
      child: Transform.translate(
        offset: Offset(0, (1 - p) * 16),
        child: Text(
          _word[i],
          style: TextStyle(
            color: palette.text,
            fontSize: 34,
            height: 1.1,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
      ),
    );
  }
}

/// A soft glow behind the mark and one ring that expands and fades.
class _PulsePainter extends CustomPainter {
  _PulsePainter({required this.palette, required this.pulse, required this.settle});

  final PocketNasPalette palette;

  /// 0 to 1 over the whole pulse.
  final double pulse;

  /// 0 to 1 while the mark settles; drives the resting glow.
  final double settle;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final restingAlpha = (palette.dark ? 0.22 : 0.16) * settle;
    final glowRadius = 70 + 130 * pulse;
    final glowAlpha = (palette.dark ? 0.34 : 0.24) * (1 - pulse) + restingAlpha;
    canvas.drawCircle(
      c,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [palette.accent.withValues(alpha: glowAlpha), palette.accent.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: c, radius: glowRadius)),
    );
    if (pulse > 0 && pulse < 1) {
      canvas.drawCircle(
        c,
        64 + 200 * pulse,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * (1 - pulse) + 0.5
          ..color = palette.accent2.withValues(alpha: 0.55 * (1 - pulse)),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PulsePainter old) =>
      old.palette != palette || old.pulse != pulse || old.settle != settle;
}
