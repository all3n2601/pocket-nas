import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/models.dart';
import '../../theme/pocket_nas_theme.dart';
import '../home_screen.dart' show formatBytes;
import 'space_bubbles.dart';
import 'space_categories.dart';
import 'space_controller.dart' show SpaceArrive, SpaceTick;
import 'space_format.dart';

/// Pointer targets: what is under a point on the map.
enum MapHit { none, body, check }

({Bubble? bubble, MapHit hit}) hitTest(List<Bubble> bubbles, Offset p,
    {bool checks = true}) {
  for (final b in bubbles.reversed) {
    if (checks && b is ItemBubble) {
      final badge = badgeCentre(b);
      if ((p - badge).distance <= badgeHitRadius(b.r)) {
        return (bubble: b, hit: MapHit.check);
      }
    }
    final dx = p.dx - b.x;
    final dy = p.dy - b.y;
    if (dx * dx + dy * dy <= b.r * b.r) return (bubble: b, hit: MapHit.body);
  }
  return (bubble: null, hit: MapHit.none);
}

Offset badgeCentre(Bubble b) => Offset(b.x + b.r * 0.707, b.y - b.r * 0.707);
double badgeRadius(double r) => (r * 0.2).clamp(8.0, 12.0);
double badgeHitRadius(double r) => (r * 0.34).clamp(14.0, 20.0);

/// The bubble map. A single painter draws every bubble (with gentle drift, hover lift, selection
/// and entrance animations); pointer handling finds the bubble under the finger or mouse.
/// The list beside it is the keyboard and screen reader version, so the map itself is one
/// image with a spoken summary.
class SpaceBubbleMap extends StatefulWidget {
  const SpaceBubbleMap({
    super.key,
    required this.bubbles,
    required this.size,
    required this.epoch,
    required this.label,
    required this.tickOf,
    required this.hot,
    required this.onHot,
    required this.onOpen,
    required this.onToggle,
    required this.onOpenGroup,
    required this.onPeek,
    this.leaving,
    this.arrive = SpaceArrive.none,
    this.readOnly = false,
  });

  final List<Bubble> bubbles;
  final Size size;

  /// Changes whenever another folder is shown, to play the entrance again.
  final int epoch;
  final String label;
  final SpaceTick Function(SpaceItem item) tickOf;
  final String? hot;
  final ValueChanged<String?> onHot;
  final ValueChanged<SpaceItem> onOpen;
  final ValueChanged<SpaceItem> onToggle;
  final VoidCallback onOpenGroup;

  /// A touch on a bubble, so the peek strip can say what it is.
  final ValueChanged<SpaceItem?> onPeek;

  /// Id of the bubble being zoomed into, or [leavingBack] while going up a level.
  final String? leaving;
  final SpaceArrive arrive;
  final bool readOnly;

  static const leavingBack = '__back';

  @override
  State<SpaceBubbleMap> createState() => _SpaceBubbleMapState();
}

class _Repaint extends ChangeNotifier {
  void bump() => notifyListeners();
}

class _SpaceBubbleMapState extends State<SpaceBubbleMap>
    with SingleTickerProviderStateMixin {
  final _repaint = _Repaint();
  late final _ticker = createTicker(_onTick);
  final _anim = _MapAnim();
  bool _reduced = false;
  MouseCursor _cursor = MouseCursor.defer;
  Timer? _pressTimer;
  bool _pressFired = false;

  @override
  void initState() {
    super.initState();
    _anim.hot = widget.hot;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = PocketNasMotion.reduced(context);
    if (reduced != _reduced || !_ticker.isActive && !reduced) {
      _reduced = reduced;
      _sync();
    }
  }

  void _sync() {
    if (_reduced) {
      if (_ticker.isActive) _ticker.stop();
      _anim.snap(widget);
      _repaint.bump();
    } else if (!_ticker.isActive) {
      _anim
        ..now = 0
        ..enterStart = 0
        ..leaveStart = null;
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(SpaceBubbleMap old) {
    super.didUpdateWidget(old);
    if (old.epoch != widget.epoch || old.size != widget.size) {
      _anim.enterStart = _anim.now;
      _anim.leaveStart = null;
    }
    if (old.leaving != widget.leaving) {
      _anim.leaveStart = widget.leaving == null ? null : _anim.now;
    }
    _anim.hot = widget.hot;
    if (_reduced) _anim.snap(widget);
    _repaint.bump();
  }

  void _onTick(Duration elapsed) {
    final w = widget;
    _anim.step(elapsed, w);
    _repaint.bump();
  }

  @override
  void dispose() {
    _pressTimer?.cancel();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  // ---- pointer -------------------------------------------------------------

  void _hover(PointerHoverEvent e) {
    final hit =
        hitTest(widget.bubbles, e.localPosition, checks: !widget.readOnly);
    final id = hit.bubble?.id;
    if (id != widget.hot) widget.onHot(id);
    final cursor =
        hit.bubble == null ? MouseCursor.defer : SystemMouseCursors.click;
    if (cursor != _cursor) setState(() => _cursor = cursor);
  }

  void _exit(PointerExitEvent e) {
    widget.onHot(null);
    if (_cursor != MouseCursor.defer) {
      setState(() => _cursor = MouseCursor.defer);
    }
  }

  bool _canTick(SpaceItem item) =>
      !widget.readOnly && widget.tickOf(item) != SpaceTick.covered;

  void _tap(TapUpDetails d) {
    if (_pressFired) {
      _pressFired = false;
      return;
    }
    final hit =
        hitTest(widget.bubbles, d.localPosition, checks: !widget.readOnly);
    final b = hit.bubble;
    if (b == null) {
      widget.onPeek(null);
      return;
    }
    if (b is GroupBubble) return widget.onOpenGroup();
    final item = (b as ItemBubble).item;
    final touch =
        d.kind == PointerDeviceKind.touch || d.kind == PointerDeviceKind.stylus;
    if (hit.hit == MapHit.check) {
      if (_canTick(item)) widget.onToggle(item);
      return;
    }
    if (touch) {
      // A tap on a touch screen ticks and says what it is; opening a folder is a long press
      // or the Open button in the peek strip, so a tap is never ambiguous.
      unawaited(HapticFeedback.selectionClick().catchError((Object _) {}));
      widget.onPeek(item);
      if (_canTick(item)) widget.onToggle(item);
      return;
    }
    if (item.isDir) {
      widget.onOpen(item);
    } else if (_canTick(item)) {
      widget.onToggle(item);
    }
  }

  void _longPress(Offset at) {
    final hit = hitTest(widget.bubbles, at, checks: false);
    final b = hit.bubble;
    if (b is ItemBubble && b.item.isDir) {
      _pressFired = true;
      unawaited(HapticFeedback.mediumImpact().catchError((Object _) {}));
      widget.onOpen(b.item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final theme = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.25);
    final painter = _MapPainter(
      bubbles: widget.bubbles,
      palette: p,
      base: theme.textTheme.bodyMedium ?? const TextStyle(),
      textScale: scale,
      tickOf: widget.tickOf,
      readOnly: widget.readOnly,
      anim: _anim,
      reduced: _reduced,
      leaving: widget.leaving,
      repaint: _repaint,
    );
    return Semantics(
      container: true,
      image: true,
      label: widget.label,
      child: ExcludeSemantics(
        child: MouseRegion(
          cursor: _cursor,
          onHover: _hover,
          onExit: _exit,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: _tap,
            onLongPressStart: (d) => _longPress(d.localPosition),
            onLongPressEnd: (_) => Future<void>.delayed(
                const Duration(milliseconds: 50), () => _pressFired = false),
            child: SizedBox.fromSize(
              size: widget.size,
              child: CustomPaint(
                key: const ValueKey('space-map-paint'),
                painter: painter,
                size: widget.size,
                isComplex: true,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Everything that moves, advanced once per frame by the state and read by the painter.
class _MapAnim {
  double now = 0;
  double enterStart = 0;
  double? leaveStart;
  String? hot;
  double dim = 0;
  final Map<String, double> hover = {};
  final Map<String, double> picked = {};
  SpaceTick Function(SpaceItem)? _tickOf;

  void step(Duration elapsed, SpaceBubbleMap w) {
    final t = elapsed.inMicroseconds / 1e6;
    final dt = (t - now).clamp(0.0, 0.05);
    now = t;
    _tickOf = w.tickOf;
    final rate = dt / 0.16;
    for (final b in w.bubbles) {
      _approach(hover, b.id, hot == b.id ? 1 : 0, rate);
      _approach(picked, b.id, _isPicked(b) ? 1 : 0, rate * 1.4);
    }
    dim += ((hot != null ? 1.0 : 0.0) - dim) * math.min(1, rate);
  }

  bool _isPicked(Bubble b) =>
      b is ItemBubble && _tickOf != null && _tickOf!(b.item) != SpaceTick.off;

  void _approach(Map<String, double> m, String id, double target, double rate) {
    final cur = m[id] ?? target;
    final next = cur + (target - cur) * math.min(1.0, rate);
    m[id] = (next - target).abs() < 0.004 ? target : next;
  }

  /// Reduced motion: everything is at its final value at once.
  void snap(SpaceBubbleMap w) {
    _tickOf = w.tickOf;
    for (final b in w.bubbles) {
      hover[b.id] = hot == b.id ? 1 : 0;
      picked[b.id] = _isPicked(b) ? 1 : 0;
    }
    dim = hot != null ? 1 : 0;
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.bubbles,
    required this.palette,
    required this.base,
    required this.textScale,
    required this.tickOf,
    required this.readOnly,
    required this.anim,
    required this.reduced,
    required this.leaving,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final List<Bubble> bubbles;
  final PocketNasPalette palette;
  final TextStyle base;
  final double textScale;
  final SpaceTick Function(SpaceItem) tickOf;
  final bool readOnly;
  final _MapAnim anim;
  final bool reduced;
  final String? leaving;

  PocketNasPalette get p => palette;

  @override
  void paint(Canvas canvas, Size size) {
    _paintBackdrop(canvas, size);
    // Fresh each frame: bubble state in the animation maps may be missing for a moment.
    for (var n = 0; n < bubbles.length; n++) {
      _paintBubble(canvas, bubbles[n], n);
    }
  }

  void _paintBackdrop(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = p.raised);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.56, -0.64),
          radius: 0.9,
          colors: [
            p.accent.withValues(alpha: p.dark ? 0.10 : 0.07),
            Colors.transparent
          ],
        ).createShader(rect),
    );
    // A faint dot grid, like graph paper.
    final dot = Paint()
      ..color = p.text.withValues(alpha: p.dark ? 0.07 : 0.085);
    const step = 22.0;
    for (var y = step / 2; y < size.height; y += step) {
      for (var x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 0.9, dot);
      }
    }
  }

  TextPainter _text(
      String text, double size, FontWeight weight, Color color, double maxWidth,
      {double? letterSpacing}) {
    final tp = TextPainter(
      text: TextSpan(
          text: text,
          style: base.copyWith(
              fontSize: size,
              fontWeight: weight,
              color: color,
              letterSpacing: letterSpacing,
              height: 1.15,
              fontFeatures: const [FontFeature.tabularFigures()])),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 1,
      ellipsis: '…',
      textScaler: TextScaler.noScaling,
    )..layout(maxWidth: math.max(1, maxWidth));
    return tp;
  }

  TextPainter _icon(IconData icon, double size, Color color) {
    return TextPainter(
      text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
              fontSize: size,
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
              color: color,
              height: 1)),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  void _paintBubble(Canvas canvas, Bubble b, int n) {
    final isGroup = b is GroupBubble;
    final item = b is ItemBubble ? b.item : null;
    final isDir = item?.isDir ?? false;
    final cat = item == null ? SpaceCategory.other : categoryOf(item);
    final hue = categoryColor(p, cat);
    final hover = anim.hover[b.id] ?? (anim.hot == b.id ? 1.0 : 0.0);
    final picked = anim.picked[b.id] ??
        (item != null && tickOf(item) != SpaceTick.off ? 1.0 : 0.0);
    final covered = item != null && tickOf(item) == SpaceTick.covered;

    // Entrance, drift and leaving.
    var scale = 1.0;
    var alpha = 1.0;
    var dx = 0.0, dy = 0.0;
    if (!reduced) {
      final age = anim.now - anim.enterStart - n.clamp(0, 22) * 0.034;
      final e = (age / 0.56).clamp(0.0, 1.0);
      if (e < 1) {
        const from = 0.88;
        scale *= from + (1 - from) * Curves.easeOutBack.transform(e);
        alpha *= Curves.easeOut.transform(e);
      }
      final period = 6.5 + (n % 5) * 0.9;
      final phase = -((n * 1.37) % 6);
      final w = (anim.now + phase) / period * math.pi * 2;
      dy = math.sin(w) * 2.0;
      dx = math.sin(w * 0.7 + n) * 1.2;
      final ls = anim.leaveStart;
      if (ls != null) {
        final l = Curves.easeInCubic
            .transform(((anim.now - ls) / 0.3).clamp(0.0, 1.0));
        if (leaving == b.id) {
          scale *= 1 + 0.5 * l;
          alpha *= 1 - ((l - 0.6) / 0.4).clamp(0.0, 1.0);
        } else {
          scale *= 1 - 0.08 * l;
          alpha *= 1 - l;
        }
      }
    }
    if (alpha <= 0.003) return;
    scale *= 1 + 0.04 * Curves.easeOut.transform(hover);
    if (anim.dim > 0 && hover < 1) {
      alpha *= 1 - 0.45 * anim.dim * (1 - hover);
    }
    if (covered) alpha *= 0.82;

    final c = Offset(b.x + dx, b.y + dy);
    final r = b.r * scale;
    final bounds = Rect.fromCircle(center: c, radius: r + 14);
    final layer = alpha < 0.995;
    if (layer) {
      canvas.saveLayer(
          bounds, Paint()..color = Colors.white.withValues(alpha: alpha));
    }

    final selected = picked > 0;
    final accent = p.accent;

    // Soft shadow under what you are pointing at or have ticked.
    final lift = math.max(hover, picked * 0.6);
    if (lift > 0.01) {
      canvas.drawCircle(
        c + Offset(0, 3 + 3 * lift),
        r - 1,
        Paint()
          ..color =
              Colors.black.withValues(alpha: (p.dark ? 0.35 : 0.13) * lift)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 + 6 * lift),
      );
    }

    // Halo.
    if (selected) {
      canvas.drawCircle(
          c, r + 6, Paint()..color = accent.withValues(alpha: 0.09 * picked));
      canvas.drawCircle(
          c,
          r + 6,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = accent.withValues(alpha: 0.45 * picked));
    } else if (hover > 0.01) {
      canvas.drawCircle(
          c,
          r + 6,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = hue.withValues(alpha: 0.38 * hover));
    }

    // Body.
    final tint = bubbleTint(p) + 0.03 * hover;
    var fill = isGroup ? p.surface : Color.lerp(p.surface, hue, tint)!;
    var stroke = isGroup
        ? p.line.withValues(alpha: p.dark ? 0.3 : 0.2)
        : Color.lerp(p.surface, hue, 0.78)!;
    if (isGroup) stroke = Color.lerp(p.surface, p.muted, 0.45)!;
    if (selected) {
      final sel = Color.lerp(p.surface, accent, p.dark ? 0.24 : 0.17)!;
      fill = Color.lerp(fill, sel, picked)!;
      stroke = Color.lerp(stroke, accent, picked)!;
    }
    final bodyRect = Rect.fromCircle(center: c, radius: r);
    final lighter = Color.lerp(fill, Colors.white, p.dark ? 0.08 : 0.38)!;
    canvas.drawCircle(
      c,
      math.max(1, r - 1),
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.4, -0.5),
          radius: 1.05,
          colors: [lighter, fill],
        ).createShader(bodyRect),
    );
    canvas.drawCircle(
        c,
        math.max(1, r - 1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 + 1.0 * math.max(hover * 0.75, picked)
          ..color = stroke);

    // Folders wear a ring; the group a dashed one.
    if (isDir) {
      final ringR = math.max(1.0, r * 0.86);
      canvas.drawCircle(
          c,
          ringR,
          Paint()
            ..color =
                Color.lerp(p.surface, hue, 0.12)!.withValues(alpha: 0.55));
      canvas.drawCircle(
          c,
          ringR,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.25
            ..color = hue.withValues(alpha: 0.5));
    } else if (isGroup) {
      _dashedRing(canvas, c, math.max(1.0, r * 0.86),
          Color.lerp(p.surface, p.muted, 0.5)!);
    }

    _paintLabel(canvas, b, c, r, hue, item, isDir, isGroup);

    // The tick circle.
    if (item != null && !readOnly && (hover > 0.01 || picked > 0.01)) {
      final bc = Offset(c.dx + r * 0.707, c.dy - r * 0.707);
      final br = badgeRadius(r);
      final vis = math.max(hover, picked);
      canvas.drawCircle(
          bc,
          br,
          Paint()
            ..color =
                Color.lerp(p.surface, accent, picked)!.withValues(alpha: vis));
      canvas.drawCircle(
          bc,
          br,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = Color.lerp(p.text.withValues(alpha: 0.4), accent, picked)!
                .withValues(alpha: vis));
      if (picked > 0.05) {
        final tick = Path()
          ..moveTo(bc.dx - br * 0.36, bc.dy + br * 0.02)
          ..lineTo(bc.dx - br * 0.1, bc.dy + br * 0.3)
          ..lineTo(bc.dx + br * 0.4, bc.dy - br * 0.28);
        canvas.drawPath(
            tick,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.1
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..color = p.onAccent.withValues(alpha: picked));
      }
    }

    if (layer) canvas.restore();
  }

  void _dashedRing(Canvas canvas, Offset c, double radius, Color color) {
    const dash = 3.0, gap = 6.0;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..color = color;
    final step = (dash + gap) / radius;
    final len = dash / radius;
    final rect = Rect.fromCircle(center: c, radius: radius);
    for (var a = 0.0; a < math.pi * 2 - 0.001; a += step) {
      canvas.drawArc(rect, a, len, false, paint);
    }
  }

  void _paintLabel(Canvas canvas, Bubble b, Offset c, double r, Color hue,
      SpaceItem? item, bool isDir, bool isGroup) {
    final showName = r >= 34;
    if (!showName) {
      // Too small for words: a picture of what it is, so the colour has a shape too.
      if (r >= 18) {
        final icon = isGroup
            ? Icons.more_horiz_rounded
            : isDir
                ? Icons.folder_rounded
                : categoryIcon(categoryOf(item!));
        final color =
            isGroup ? p.muted : Color.lerp(hue, p.text, p.dark ? 0.2 : 0.35)!;
        final tp = _icon(icon, math.min(r * 0.95, 26), color);
        tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
      }
      return;
    }
    final showSize = r >= 44;
    final showMeta = r >= 62;
    final showGlyph = r >= 52;
    final fontName = (r * 0.17).clamp(11.0, 22.0) * textScale;
    final inner = r * 0.8;

    final name = isGroup ? '${(b as GroupBubble).count} smaller' : item!.name;
    final sizeText =
        formatBytes(isGroup ? (b as GroupBubble).bytes : item!.size);
    final meta = isGroup
        ? 'items'
        : isDir
            ? countOf(item!.files, 'file')
            : '';

    final glyphSize = (r * 0.3).clamp(18.0, 30.0);
    final glyphColor =
        isGroup ? p.muted : Color.lerp(hue, p.text, p.dark ? 0.2 : 0.35)!;

    // Stack: glyph, name, size, meta. Drop the least important until it fits the circle.
    var useMeta = showMeta && meta.isNotEmpty;
    var useSize = showSize;
    var useGlyph = showGlyph;
    double blockH() =>
        (useGlyph ? glyphSize + 4 : 0) +
        fontName * 1.25 +
        (useSize ? fontName * 1.2 : 0) +
        (useMeta ? fontName * 1.1 : 0);
    while (blockH() > inner * 1.55) {
      if (useMeta) {
        useMeta = false;
      } else if (useGlyph) {
        useGlyph = false;
      } else if (useSize) {
        useSize = false;
      } else {
        break;
      }
    }
    var y = c.dy - blockH() / 2;

    double widthAt(double midY) {
      final off = midY - c.dy;
      return 2 * math.sqrt(math.max(0, inner * inner - off * off));
    }

    if (useGlyph) {
      final icon = isGroup
          ? Icons.more_horiz_rounded
          : isDir
              ? Icons.folder_rounded
              : categoryIcon(categoryOf(item!));
      final tp = _icon(icon, glyphSize, glyphColor);
      tp.paint(
          canvas, Offset(c.dx - tp.width / 2, y + (glyphSize - tp.height) / 2));
      y += glyphSize + 4;
    }

    final nameH = fontName * 1.25;
    final maxName = widthAt(y + nameH / 2);
    if (maxName >= fontName * 2.6) {
      final tp = _text(name, fontName, FontWeight.w700, p.text, maxName);
      tp.paint(
          canvas, Offset(c.dx - tp.width / 2, y + (nameH - tp.height) / 2));
    }
    y += nameH;
    if (useSize) {
      final h = fontName * 1.2;
      final tp = _text(sizeText, fontName * 0.9, FontWeight.w600,
          p.text.withValues(alpha: 0.84), widthAt(y + h / 2));
      tp.paint(canvas, Offset(c.dx - tp.width / 2, y + (h - tp.height) / 2));
      y += h;
    }
    if (useMeta) {
      final h = fontName * 1.1;
      final tp = _text(meta, fontName * 0.8, FontWeight.w500,
          p.text.withValues(alpha: 0.8), widthAt(y + h / 2));
      tp.paint(canvas, Offset(c.dx - tp.width / 2, y + (h - tp.height) / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _MapPainter old) =>
      !identical(old.bubbles, bubbles) ||
      old.palette != palette ||
      old.textScale != textScale ||
      old.readOnly != readOnly ||
      old.reduced != reduced ||
      old.leaving != leaving ||
      old.base != base;
}
