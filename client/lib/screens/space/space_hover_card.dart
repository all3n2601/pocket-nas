import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/pocket_nas_theme.dart';
import '../home_screen.dart' show formatBytes;
import 'space_bubbles.dart';
import 'space_categories.dart';
import 'space_format.dart';

const double hoverCardWidth = 244;
const double _gap = 12;
const double _pad = 8;

/// Where the card goes: above the bubble if there is room, else below, else beside it, else
/// over it when the bubble fills the stage. Returns the card's top-left corner.
Offset placeCard(
    {required double x,
    required double y,
    required double r,
    required Size stage,
    required double cardHeight}) {
  final width = stage.width;
  final height = stage.height;
  double clamp(double n, double lo, double hi) => math.max(lo, math.min(hi, n));
  final midX = clamp(x - hoverCardWidth / 2, _pad,
      math.max(_pad, width - hoverCardWidth - _pad));
  final midY = clamp(
      y - cardHeight / 2, _pad, math.max(_pad, height - cardHeight - _pad));
  if (y - r - _gap - cardHeight >= _pad) {
    return Offset(midX, y - r - _gap - cardHeight);
  }
  if (y + r + _gap + cardHeight <= height - _pad) {
    return Offset(midX, y + r + _gap);
  }
  if (x + r + _gap + hoverCardWidth <= width - _pad) {
    return Offset(x + r + _gap, midY);
  }
  if (x - r - _gap - hoverCardWidth >= _pad) {
    return Offset(x - r - _gap - hoverCardWidth, midY);
  }
  return Offset(midX, midY);
}

/// The card that follows a hovered bubble: name, size, share of the folder and when it changed.
class SpaceHoverCard extends StatelessWidget {
  const SpaceHoverCard(
      {super.key,
      required this.bubble,
      required this.total,
      required this.stage,
      required this.readOnly});

  final Bubble bubble;
  final int total;
  final Size stage;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final group = bubble is GroupBubble ? bubble as GroupBubble : null;
    final item = bubble is ItemBubble ? (bubble as ItemBubble).item : null;
    final cat = item == null ? SpaceCategory.other : categoryOf(item);
    final hue = categoryColor(p, cat);
    final height = group != null ? 132.0 : 178.0;
    final at = placeCard(
        x: bubble.x,
        y: bubble.y,
        r: bubble.r,
        stage: stage,
        cardHeight: height);

    TextStyle line([Color? c]) =>
        TextStyle(fontSize: 13, height: 1.35, color: c ?? p.muted);
    final name = group != null ? '${group.count} smaller items' : item!.name;
    final size = formatBytes(group?.bytes ?? item!.size);
    final share = percentText(group?.bytes ?? item!.size, total);

    return Positioned(
      left: at.dx,
      top: at.dy,
      width: hoverCardWidth,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Container(
            key: const ValueKey('space-hover-card'),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(PocketNasRadius.md),
              border: Border.all(color: p.line),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: p.dark ? 0.5 : 0.14),
                    blurRadius: 24,
                    offset: const Offset(0, 8)),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: p.text)),
                const SizedBox(height: 2),
                Text(size,
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 24,
                        letterSpacing: -0.6,
                        color: p.text)),
                Text(
                    item != null && item.isDir
                        ? '$share of this folder, ${countOf(item.files, 'file')}'
                        : '$share of this folder',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: line()),
                if (item != null) ...[
                  const SizedBox(height: 4),
                  Row(children: [
                    Container(
                        width: 10,
                        height: 10,
                        decoration:
                            BoxDecoration(color: hue, shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                          item.isDir
                              ? 'Mostly ${categoryLabel(cat).toLowerCase()}'
                              : categoryLabel(cat),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: line()),
                    ),
                  ]),
                  if (item.modifiedAt.isNotEmpty)
                    Text('Changed ${shortDate(item.modifiedAt)}',
                        style: line()),
                ],
                const SizedBox(height: 6),
                Text(
                    group != null
                        ? 'Too small to show one by one. Click to see them.'
                        : item!.isDir
                            ? 'Click to open'
                            : readOnly
                                ? ''
                                : 'Click to select',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: p.accent)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
