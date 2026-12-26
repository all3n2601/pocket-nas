import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/models.dart';
import '../../services/pocket_nas_api.dart';
import '../../theme/pocket_nas_theme.dart';
import '../../widgets/file_thumb.dart' show FileThumb, isImageName;
import '../home_screen.dart' show formatBytes;
import 'space_categories.dart';
import 'space_controller.dart' show SpaceTick;
import 'space_format.dart';

const double _minTap = 44;

/// The same folder as the map, as a list anyone can use with a keyboard or a screen reader.
/// It is a sliver: put it in a [CustomScrollView] (see [SpaceListScroll]).
///
/// Keyboard: Up and Down move between rows, Home and End jump to the first or last, Enter opens
/// a folder (or ticks a file), Space ticks. Only one row is in the tab order, so Tab moves on.
class SpaceList extends StatefulWidget {
  const SpaceList({
    super.key,
    required this.api,
    required this.shareId,
    required this.items,
    required this.total,
    required this.sort,
    required this.onSort,
    required this.tickOf,
    required this.coveredName,
    required this.hot,
    required this.onHot,
    required this.onOpen,
    required this.onToggle,
    required this.readOnly,
    required this.moreItems,
    required this.moreBytes,
    this.heading,
    this.label = 'Items in this folder',
    this.showSort = true,
  });

  final PocketNasApi api;
  final int shareId;
  final List<SpaceItem> items;
  final int total;
  final SpaceSort sort;
  final ValueChanged<SpaceSort> onSort;
  final SpaceTick Function(SpaceItem) tickOf;
  final String Function(SpaceItem) coveredName;
  final String? hot;
  final ValueChanged<String?> onHot;
  final ValueChanged<SpaceItem> onOpen;
  final ValueChanged<SpaceItem> onToggle;
  final bool readOnly;

  /// Entries the server left out of the list, and what they add up to.
  final int moreItems;
  final int moreBytes;
  final String? heading;
  final String label;
  final bool showSort;

  @override
  State<SpaceList> createState() => _SpaceListState();
}

class _SpaceListState extends State<SpaceList> {
  final Map<String, FocusNode> _nodes = {};
  List<SpaceItem> _sorted = const [];
  // The row that lit up its bubble by being focused, so that losing focus only
  // clears what focus itself set (and never a hover that came from the map).
  String? _focusedRow;

  void _focusChanged(String path, bool focused) {
    if (focused) {
      _focusedRow = path;
      widget.onHot(path);
    } else if (_focusedRow == path) {
      _focusedRow = null;
      widget.onHot(null);
    }
  }

  FocusNode _node(String path) =>
      _nodes.putIfAbsent(path, () => FocusNode(debugLabel: 'row $path'));

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _focusRow(int index) {
    if (_sorted.isEmpty) return;
    final i = index.clamp(0, _sorted.length - 1);
    final path = _sorted[i].path;
    final node = _nodes[path];
    if (node != null && node.context != null) {
      node.requestFocus();
      Scrollable.ensureVisible(node.context!,
          alignment: 0.5, duration: Duration.zero);
      return;
    }
    // The row has not been built yet: scroll to its end of the list, then focus it.
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null) return;
    position
        .jumpTo(i == 0 ? position.minScrollExtent : position.maxScrollExtent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final n = _nodes[path];
      if (n != null && n.context != null) {
        n.requestFocus();
        Scrollable.ensureVisible(n.context!, duration: Duration.zero);
      }
    });
  }

  KeyEventResult _onKey(SpaceItem item, int index, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _focusRow(index + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _focusRow(index - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      _focusRow(0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      _focusRow(_sorted.length - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      if (!widget.readOnly && widget.tickOf(item) != SpaceTick.covered) {
        widget.onToggle(item);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      _activate(item);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _activate(SpaceItem item) {
    if (item.isDir) {
      widget.onOpen(item);
    } else if (!widget.readOnly && widget.tickOf(item) != SpaceTick.covered) {
      widget.onToggle(item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final w = widget;
    _sorted = sortItems(w.items, w.sort);
    final biggest = w.items.fold<int>(1, (m, i) => i.size > m ? i.size : m);
    final tabbable = _sorted.any((i) => i.path == w.hot)
        ? w.hot
        : (_sorted.isEmpty ? null : _sorted.first.path);
    final scale = MediaQuery.textScalerOf(context).scale(1);

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 0, 4),
      // A Wrap, not a Row: at very large text the sort control drops under the heading.
      child: Wrap(
        alignment:
            w.heading != null ? WrapAlignment.spaceBetween : WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (w.heading != null)
            Semantics(
              header: true,
              child: Text(w.heading!,
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                      color: p.text)),
            ),
          if (w.showSort)
            PopupMenuButton<SpaceSort>(
              key: const ValueKey('space-sort'),
              tooltip: 'Sort the list',
              initialValue: w.sort,
              onSelected: w.onSort,
              position: PopupMenuPosition.under,
              constraints: const BoxConstraints(minWidth: 180),
              itemBuilder: (_) => [
                for (final s in SpaceSort.values)
                  PopupMenuItem(
                      value: s,
                      height: _minTap,
                      child: Text(sortLabel(s),
                          style: TextStyle(
                              fontWeight: s == w.sort
                                  ? FontWeight.w700
                                  : FontWeight.w500))),
              ],
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _minTap),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.swap_vert_rounded, size: 18, color: p.muted),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(sortLabel(w.sort),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: p.text,
                              fontSize: 14)),
                    ),
                    Icon(Icons.arrow_drop_down_rounded, color: p.muted),
                  ]),
                ),
              ),
            ),
        ],
      ),
    );

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: header),
        SliverSemantics(
          container: true,
          explicitChildNodes: true,
          label: w.label,
          sliver: SliverList.builder(
            itemCount: _sorted.length,
            itemBuilder: (context, i) {
              final item = _sorted[i];
              final node = _node(item.path);
              return _Row(
                key: ValueKey('space-row-${item.path}'),
                api: w.api,
                shareId: w.shareId,
                item: item,
                total: w.total,
                biggest: biggest,
                tick: w.tickOf(item),
                coveredName: w.coveredName(item),
                hot: w.hot == item.path,
                readOnly: w.readOnly,
                node: node,
                tabbable: item.path == tabbable,
                showIcon: scale < 1.6,
                onHot: w.onHot,
                onFocused: (focused) => _focusChanged(item.path, focused),
                onOpen: () => w.onOpen(item),
                onToggle: () => w.onToggle(item),
                onActivate: () => _activate(item),
                onKey: (event) => _onKey(item, i, event),
              );
            },
          ),
        ),
        if (w.moreItems > 0)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
              child: Text(
                  'And ${countOf(w.moreItems, 'smaller item')}'
                  '${w.moreBytes > 0 ? ' that add up to ${formatBytes(w.moreBytes)}' : ''}.',
                  style:
                      TextStyle(color: p.muted, fontSize: 13.5, height: 1.4)),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
      ],
    );
  }
}

/// A list on its own: padding, and scrolling.
class SpaceListScroll extends StatelessWidget {
  const SpaceListScroll(
      {super.key,
      required this.list,
      this.padding = EdgeInsets.zero,
      this.controller});

  final Widget list;
  final EdgeInsets padding;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => CustomScrollView(
        controller: controller,
        slivers: [SliverPadding(padding: padding, sliver: list)],
      );
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.api,
    required this.shareId,
    required this.item,
    required this.total,
    required this.biggest,
    required this.tick,
    required this.coveredName,
    required this.hot,
    required this.readOnly,
    required this.node,
    required this.tabbable,
    required this.showIcon,
    required this.onHot,
    required this.onFocused,
    required this.onOpen,
    required this.onToggle,
    required this.onActivate,
    required this.onKey,
  });

  final PocketNasApi api;
  final int shareId;
  final SpaceItem item;
  final int total;
  final int biggest;
  final SpaceTick tick;
  final String coveredName;
  final bool hot;
  final bool readOnly;
  final FocusNode node;
  final bool tabbable;
  final bool showIcon;
  final ValueChanged<String?> onHot;
  final ValueChanged<bool> onFocused;
  final VoidCallback onOpen;
  final VoidCallback onToggle;
  final VoidCallback onActivate;
  final KeyEventResult Function(KeyEvent) onKey;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final cat = categoryOf(item);
    final hue = categoryColor(p, cat);
    final on = tick != SpaceTick.off;
    final covered = tick == SpaceTick.covered;
    final reduced = PocketNasMotion.reduced(context);
    final sub = covered
        ? 'Included with $coveredName'
        : item.isDir
            ? countOf(item.files, 'file')
            : shortDate(item.modifiedAt);
    final label =
        '${item.isDir ? 'Open folder ' : ''}${item.name}, ${formatBytes(item.size)}'
        '${item.isDir ? ', ${countOf(item.files, 'file')}' : ''}'
        '${tick == SpaceTick.on ? ', selected' : ''}'
        '${covered ? ', included with $coveredName' : ''}';
    final fraction = (item.size / biggest).clamp(0.0, 1.0);

    return Focus(
      focusNode: node,
      skipTraversal: !tabbable,
      onFocusChange: onFocused,
      onKeyEvent: (_, event) => onKey(event),
      child: MouseRegion(
        onEnter: (_) => onHot(item.path),
        onExit: (_) => onHot(null),
        child: AnimatedBuilder(
          animation: node,
          builder: (context, child) {
            final focused = node.hasFocus;
            return AnimatedContainer(
              duration: reduced ? Duration.zero : PocketNasMotion.fast,
              margin: const EdgeInsets.symmetric(vertical: 2),
              decoration: BoxDecoration(
                color: on
                    ? p.accent.withValues(alpha: p.dark ? 0.16 : 0.09)
                    : (hot || focused ? p.raised : Colors.transparent),
                borderRadius: BorderRadius.circular(PocketNasRadius.sm),
                border: Border.all(
                    color: focused
                        ? p.accent
                        : (on
                            ? p.accent.withValues(alpha: 0.4)
                            : Colors.transparent),
                    width: focused ? 2 : 1),
              ),
              child: child,
            );
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ExcludeFocus(
                  child: Semantics(
                    label: covered
                        ? '${item.name} (included with $coveredName)'
                        : 'Select ${item.name}',
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Checkbox(
                        key: ValueKey('space-check-${item.path}'),
                        value: on,
                        side: BorderSide(color: p.muted, width: 1.5),
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        onChanged:
                            readOnly || covered ? null : (_) => onToggle(),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Semantics(
                    container: true,
                    button: true,
                    selected: tick == SpaceTick.on,
                    label: label,
                    onTap: onActivate,
                    excludeSemantics: true,
                    child: InkWell(
                      key: ValueKey('space-open-${item.path}'),
                      canRequestFocus: false,
                      borderRadius: BorderRadius.circular(PocketNasRadius.sm),
                      onTap: onActivate,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(2, 8, 12, 8),
                        child: Row(
                          children: [
                            if (showIcon) ...[
                              _Leading(
                                  api: api,
                                  shareId: shareId,
                                  item: item,
                                  hue: hue,
                                  cat: cat),
                              const SizedBox(width: 12),
                            ],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(item.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                          height: 1.25,
                                          color: p.text)),
                                  const SizedBox(height: 1),
                                  Text(sub,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 12.5, color: p.muted)),
                                  const SizedBox(height: 6),
                                  _Bar(
                                      fraction: fraction,
                                      color: hue,
                                      track: p.raised),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(formatBytes(item.size),
                                    style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14.5,
                                        color: p.text)),
                                Text(percentText(item.size, total),
                                    style: TextStyle(
                                        fontSize: 12.5, color: p.muted)),
                              ],
                            ),
                            if (item.isDir)
                              Padding(
                                padding: const EdgeInsets.only(left: 2),
                                child: Icon(Icons.chevron_right_rounded,
                                    color: p.muted),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar(
      {required this.fraction, required this.color, required this.track});

  final double fraction;
  final Color color;
  final Color track;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: SizedBox(
        height: 6,
        child: Stack(children: [
          Positioned.fill(child: ColoredBox(color: track)),
          FractionallySizedBox(
            widthFactor: fraction <= 0 ? 0 : fraction.clamp(0.03, 1.0),
            heightFactor: 1,
            alignment: Alignment.centerLeft,
            child: DecoratedBox(
                decoration: BoxDecoration(
                    color: color, borderRadius: BorderRadius.circular(99))),
          ),
        ]),
      ),
    );
  }
}

class _Leading extends StatelessWidget {
  const _Leading(
      {required this.api,
      required this.shareId,
      required this.item,
      required this.hue,
      required this.cat});

  final PocketNasApi api;
  final int shareId;
  final SpaceItem item;
  final Color hue;
  final SpaceCategory cat;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final thumb =
        !item.isDir && cat == SpaceCategory.image && isImageName(item.name);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 44,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: thumb
              ? FileThumb(
                  api: api,
                  shareId: shareId,
                  entry: FileEntry(
                      name: item.name,
                      path: item.path,
                      isDir: false,
                      size: item.size,
                      modifiedAt: item.modifiedAt))
              : ColoredBox(
                  color: hue.withValues(alpha: p.dark ? 0.22 : 0.14),
                  child: Icon(itemIcon(item),
                      color: Color.lerp(hue, p.text, p.dark ? 0.1 : 0.2),
                      size: 24)),
        ),
      ),
    );
  }
}
