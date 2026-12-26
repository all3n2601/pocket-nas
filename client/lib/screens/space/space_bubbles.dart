import 'dart:math' as math;

import '../../models/models.dart';
import 'space_pack.dart';

const smallerGroupId = '__smaller';

/// A bubble on the map: one file or folder, or the "N smaller items" group.
sealed class Bubble {
  const Bubble(this.id, this.x, this.y, this.r);
  final String id;
  final double x;
  final double y;
  final double r;
}

class ItemBubble extends Bubble {
  const ItemBubble(super.id, super.x, super.y, super.r, this.item);
  final SpaceItem item;
}

/// Everything too small to be a bubble of its own, folded into one.
class GroupBubble extends Bubble {
  const GroupBubble(double x, double y, double r,
      {required this.items,
      required this.unlisted,
      required this.count,
      required this.bytes})
      : super(smallerGroupId, x, y, r);

  final List<SpaceItem> items;

  /// Entries the server left out of its list (its long tail). They have no names to show.
  final int unlisted;
  final int count;
  final int bytes;
}

/// Biggest first, then by name so equal sizes keep a steady order.
int bySize(SpaceItem a, SpaceItem b) {
  final c = b.size.compareTo(a.size);
  return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

/// Turns one folder's children into bubbles that fit [width] x [height].
///
/// Items too small to read as a bubble (or beyond what the room can hold) are folded into a
/// single "smaller items" bubble. Empty items get no bubble: the list still shows them.
///
/// [minRadius] is the smallest bubble worth drawing, in pixels (default 24); [maxBubbles] the
/// most drawn at once besides the group (default 40, less when the room is small).
List<Bubble> layoutBubbles(
  List<SpaceItem> items,
  SpaceOther other,
  double width,
  double height, {
  double minRadius = 24,
  int maxBubbles = 40,
}) {
  if (width <= 0 || height <= 0) return const [];
  final room =
      (0.6 * width * height / (math.pi * minRadius * minRadius)).floor();
  final limit = math.max(4, math.min(maxBubbles, room));

  final sorted = items.where((i) => i.size > 0).toList()..sort(bySize);
  var shown = sorted.take(limit).toList();
  var folded = sorted.skip(limit).toList();
  final unlisted = other.items;

  for (var round = 0; round < 14; round++) {
    final groupBytes = folded.fold<int>(0, (n, i) => n + i.size) + other.bytes;
    final hasGroup = folded.length + unlisted > 0 && groupBytes > 0;
    // A group is drawn no smaller than the smallest bubble beside it and no bigger than the
    // biggest, so a long tail of similar items cannot crowd everything else out.
    final smallest = shown.isNotEmpty ? shown.last.size : groupBytes;
    final biggest = shown.isNotEmpty ? shown.first.size : groupBytes;
    final inputs = <PackInput>[
      for (final i in shown) PackInput(i.path, i.size.toDouble()),
      if (hasGroup)
        PackInput(
            smallerGroupId,
            math.min(math.max(groupBytes.toDouble(), smallest * 0.8),
                math.max(biggest.toDouble(), smallest * 0.8))),
    ];
    final packed = packCircles(inputs, width, height);

    final tooSmall = <SpaceItem>[
      for (var k = 0; k < shown.length; k++)
        if (packed[k].r < minRadius) shown[k],
    ];
    if (tooSmall.isEmpty || shown.length <= 1 || round == 13) {
      final out = <Bubble>[];
      for (final c in packed) {
        if (c.r <= 0) continue;
        if (c.id == smallerGroupId) {
          if (folded.length == 1 && unlisted == 0) {
            // One lonely small item reads better under its own name than as "1 smaller".
            out.add(ItemBubble(folded[0].path, c.x, c.y, c.r, folded[0]));
          } else {
            out.add(GroupBubble(c.x, c.y, c.r,
                items: folded,
                unlisted: unlisted,
                count: folded.length + unlisted,
                bytes: groupBytes));
          }
        } else {
          out.add(ItemBubble(
              c.id, c.x, c.y, c.r, shown.firstWhere((i) => i.path == c.id)));
        }
      }
      return out;
    }
    // Fold the smallest first. When most bubbles are too small, folding them all at once
    // would leave one anonymous blob, so fold half and look again: the rest grow as room
    // frees up.
    final fold = tooSmall.length * 2 <= shown.length
        ? tooSmall
        : tooSmall.sublist(
            tooSmall.length - math.max(1, (tooSmall.length / 2).ceil()));
    folded = [...fold, ...folded]..sort(bySize);
    shown = shown.where((i) => !fold.contains(i)).toList();
  }
  return const [];
}
