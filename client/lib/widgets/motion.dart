import 'package:flutter/material.dart';

import '../theme/pocket_nas_theme.dart';

/// Fades and lifts [child] in once, later for higher [index]. Shows the child
/// at once when the platform asks for reduced motion.
class StaggerIn extends StatelessWidget {
  const StaggerIn({super.key, required this.index, required this.child, this.enabled = true});

  final int index;
  final Widget child;

  /// When false the child shows at once. The widget tree stays the same either
  /// way, so turning it off keeps the child's state.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final instant = !enabled || PocketNasMotion.reduced(context);
    final total = 380 + index * 70;
    final curve = Interval(index * 70 / total, 1, curve: Curves.easeOutCubic);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: instant ? Duration.zero : Duration(milliseconds: total),
      curve: curve,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 10), child: child),
      ),
    );
  }
}

/// Scales its child down slightly while pressed.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.onTap, required this.child, this.borderRadius = 16});

  final VoidCallback? onTap;
  final Widget child;
  final double borderRadius;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final reduced = PocketNasMotion.reduced(context);
    // A pointer (macOS, tablets with a mouse) gets the click cursor and a slight lift.
    return MouseRegion(
      cursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: reduced ? 1 : (_down ? 0.97 : (_hover ? 1.015 : 1)),
          duration: PocketNasMotion.fast,
          curve: PocketNasMotion.curve,
          child: widget.child,
        ),
      ),
    );
  }
}

/// A pulsing placeholder box for loading states.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.width, this.height = 16, this.radius = 8});

  final double? width;
  final double height;
  final double radius;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PocketNasMotion.reduced(context)) {
      _pulse.stop();
      _pulse.value = 0.5;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) => Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: Color.lerp(palette.raised, palette.line, 0.4 + 0.6 * _pulse.value),
            borderRadius: BorderRadius.circular(widget.radius),
          ),
        ),
      ),
    );
  }
}
