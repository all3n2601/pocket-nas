import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/models.dart';
import '../../services/pocket_nas_api.dart';
import '../../theme/pocket_nas_theme.dart';
import '../../widgets/responsive.dart';
import '../home_screen.dart' show formatBytes;
import '../trash_screen.dart';
import 'space_art.dart';
import 'space_bubbles.dart';
import 'space_categories.dart';
import 'space_controller.dart';
import 'space_dialogs.dart';
import 'space_format.dart';
import 'space_head.dart';
import 'space_hover_card.dart';
import 'space_list.dart';
import 'space_map.dart';
import 'space_tray.dart';

/// How wide the content may grow on a big window.
const double spaceMaxWidth = 1440;

/// Space map: an interactive bubble map of where the storage goes. Tap or click a folder to look
/// inside, tick what you do not need as you go, and move it to the trash (restorable for 30
/// days) from the tray at the bottom.
class SpaceMapScreen extends StatefulWidget {
  const SpaceMapScreen({
    super.key,
    required this.api,
    this.pollInterval = const Duration(milliseconds: 2500),
    this.initialShareId,
    this.initialPath = '',
  });

  final PocketNasApi api;
  final Duration pollInterval;
  final int? initialShareId;
  final String initialPath;

  @override
  State<SpaceMapScreen> createState() => _SpaceMapScreenState();
}

class _SpaceMapScreenState extends State<SpaceMapScreen> {
  late final SpaceController _c = SpaceController(
    api: widget.api,
    pollInterval: widget.pollInterval,
    initialShareId: widget.initialShareId,
    initialPath: widget.initialPath,
  );

  /// Map or list, on a phone.
  bool _showList = false;
  String? _leaving;
  Timer? _timer;

  /// The last thing used was a finger, so the hints say "tap" and "hold".
  late bool _touch = defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;

  SpaceFolder? _laidOut;
  Size? _laidOutSize;
  List<Bubble> _bubbles = const [];

  @override
  void initState() {
    super.initState();
    _c.init();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  // ---- moving around -------------------------------------------------------

  void _open(SpaceItem item) {
    if (!item.isDir || _leaving != null) return;
    _c.setGroupOpen(false);
    if (PocketNasMotion.reduced(context)) {
      return _c.goTo(item.path, SpaceArrive.zoomIn);
    }
    setState(() => _leaving = item.path);
    _timer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _leaving = null);
      _c.goTo(item.path, SpaceArrive.zoomIn);
    });
  }

  void _up(String target) {
    if (_leaving != null) return;
    if (PocketNasMotion.reduced(context)) {
      return _c.goTo(target, SpaceArrive.zoomOut);
    }
    setState(() => _leaving = SpaceBubbleMap.leavingBack);
    _timer = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      setState(() => _leaving = null);
      _c.goTo(target, SpaceArrive.zoomOut);
    });
  }

  void _back() {
    final parent = _c.here?.parent;
    if (parent != null) _up(parent);
  }

  // ---- the trash -----------------------------------------------------------

  Future<void> _move() async {
    final c = _c;
    if (c.readOnly) {
      c.setTrayError('This drive is read-only, so nothing can be moved.');
      return;
    }
    if (c.selection.isEmpty) return;
    final ok = await showDialog<bool>(
        context: context,
        builder: (_) => SpaceConfirmDialog(selection: c.selection));
    if (ok != true || !mounted) return;
    await c.moveToTrash();
    final result = c.result;
    if (result == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => SpaceFreedDialog(
        result: result,
        onOpenTrash: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => TrashScreen(api: widget.api))),
      ),
    );
    c.dismissResult();
  }

  // ---- layout --------------------------------------------------------------

  List<Bubble> _layout(SpaceFolder here, Size size) {
    if (!identical(here, _laidOut) || size != _laidOutSize) {
      _laidOut = here;
      _laidOutSize = size;
      _bubbles = layoutBubbles(here.items, here.other, size.width, size.height);
    }
    return _bubbles;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Space map')),
      body: Listener(
        onPointerDown: _notePointer,
        onPointerHover: _notePointer,
        child: ListenableBuilder(
          listenable: _c,
          builder: (context, _) => CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () {
                if (_c.groupOpen) {
                  _c.setGroupOpen(false);
                } else {
                  final nav = Navigator.of(context);
                  if (nav.canPop()) nav.maybePop();
                }
              },
              const SingleActivator(LogicalKeyboardKey.backspace): _back,
              const SingleActivator(LogicalKeyboardKey.arrowUp, meta: true):
                  _back,
              const SingleActivator(LogicalKeyboardKey.arrowUp, control: true):
                  _back,
            },
            child: Focus(
              autofocus: true,
              skipTraversal: true,
              child: _body(context),
            ),
          ),
        ),
      ),
    );
  }

  void _notePointer(PointerEvent e) {
    final touch =
        e.kind == PointerDeviceKind.touch || e.kind == PointerDeviceKind.stylus;
    if (touch != _touch) setState(() => _touch = touch);
  }

  Widget _body(BuildContext context) {
    final c = _c;
    final here = c.here;
    final compact = !context.isWideWindow;
    Widget content;
    if (c.phase == SpacePhase.noDrives) {
      content = const _Quiet(
          art: PebbleKind.empty,
          title: 'No drives to look at yet',
          text: 'Add a drive in Settings, and it will show up here.');
    } else if (c.phase == SpacePhase.error && here == null) {
      content = _Quiet(
        art: c.unreachable ? PebbleKind.offline : PebbleKind.error,
        title: c.unreachable
            ? 'Can’t reach your NAS'
            : 'Could not read this folder',
        text: c.unreachable
            ? 'Check that your NAS is on and that this device is on the same network, then try again.'
            : 'Something went wrong while looking through your files. Your files are fine; this is only the map.',
        detail: c.problem,
        actions: [
          FilledButton(
              key: const ValueKey('space-retry'),
              onPressed: c.retry,
              child: const Text('Try again')),
          if (c.path.isNotEmpty)
            TextButton(
                onPressed: () => c.goTo('', SpaceArrive.zoomOut),
                child: const Text('Back to your files')),
        ],
      );
    } else if (here == null) {
      content = const _Loading();
    } else {
      content = _loaded(context, c, here, compact);
    }
    return Column(
      children: [
        Semantics(
            liveRegion: true, label: c.notice, child: const SizedBox.shrink()),
        Expanded(child: content),
        SpaceTray(
          selection: c.selection,
          busy: c.busy,
          disabled: false,
          error: c.trayError,
          compact: compact,
          onRemove: c.removeKey,
          onClear: c.clearSelection,
          onMove: _move,
        ),
      ],
    );
  }

  Widget _loaded(
      BuildContext context, SpaceController c, SpaceFolder here, bool compact) {
    final p = PocketNasScope.of(context);
    final multi = (c.shares?.length ?? 0) > 1;
    final rootLabel = multi ? here.shareName : 'Your files';
    final parts = here.path.isEmpty ? const <String>[] : here.path.split('/');
    final crumbs = [
      Crumb(rootLabel, ''),
      for (var i = 0; i < parts.length; i++)
        Crumb(parts[i], parts.take(i + 1).join('/')),
    ];
    final looking = !here.indexed;
    final nothing = here.indexed && here.items.isEmpty && here.other.items == 0;
    final readOnly = c.readOnly;

    List<SpaceCategory> legendFor() {
      final bytes = <SpaceCategory, int>{};
      for (final i in here.items) {
        if (i.size <= 0) continue;
        final cat = categoryOf(i);
        bytes[cat] = (bytes[cat] ?? 0) + i.size;
      }
      final order = bytes.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return [for (final e in order.take(6)) e.key];
    }

    Widget head(List<SpaceCategory> legend) => SpaceHead(
          data: here,
          crumbs: crumbs,
          rootTotal: c.rootTotals[here.shareId],
          shares: c.shares ?? const [],
          legend: legend,
          scanning: c.scanning,
          compact: compact,
          bare: looking || nothing,
          onBack: _back,
          onGo: _up,
          onShare: c.chooseShare,
          onScan: c.scanAgain,
        );

    final banners = <Widget>[
      if (!here.online)
        const _Banner(
            icon: Icons.cloud_off_rounded,
            warn: true,
            text:
                'This drive is offline. You are seeing what was there last time, and nothing can be moved until it is back.')
      else if (here.readOnly)
        const _Banner(
            icon: Icons.lock_outline_rounded,
            warn: true,
            text:
                'This drive is read-only, so you can look around but not move anything.'),
      if (c.problem.isNotEmpty)
        _Banner(
            icon: Icons.error_outline_rounded, warn: false, text: c.problem),
    ];

    if (looking || nothing) {
      return ContentFrame(
        maxWidth: spaceMaxWidth,
        child: ListView(
          padding:
              EdgeInsets.fromLTRB(compact ? 16 : 24, 8, compact ? 16 : 24, 32),
          children: [
            head(const []),
            for (final b in banners) ...[const SizedBox(height: 12), b],
            const SizedBox(height: 24),
            if (looking)
              _Quiet(
                art: here.online ? PebbleKind.looking : PebbleKind.offline,
                inline: true,
                title: here.online
                    ? 'Still looking through your files…'
                    : 'This drive is offline',
                text: here.online
                    ? 'This can take a few minutes the first time. The map fills in as soon as it is ready.'
                    : 'Nothing has been looked through on it yet. The map will be here once it is back.',
                actions: [
                  if (here.online)
                    FilledButton(
                        key: const ValueKey('space-scan-now'),
                        onPressed: c.scanning ? null : c.scanAgain,
                        child: Text(c.scanning ? 'Scanning…' : 'Scan again')),
                ],
              )
            else
              _Quiet(
                art: PebbleKind.empty,
                inline: true,
                title: 'Nothing here',
                text: here.path.isNotEmpty
                    ? 'This folder is empty.'
                    : 'There are no files here yet.',
                actions: [
                  if (here.parent != null)
                    OutlinedButton(
                        key: const ValueKey('space-go-back'),
                        onPressed: _back,
                        child: const Text('Go back')),
                ],
              ),
          ],
        ),
      );
    }

    final biggest =
        here.items.isEmpty ? null : sortItems(here.items, SpaceSort.size).first;
    final mapLabel =
        'Bubble map of ${countOf(here.items.length, 'item')} in ${crumbs.last.label}.'
        '${biggest != null ? ' The biggest is ${biggest.name}, ${formatBytes(biggest.size)}.' : ''}'
        ' The list has the same things.';

    final wideEnough = MediaQuery.sizeOf(context).width >= 900;
    final pad = compact ? 16.0 : 24.0;

    Widget list({bool inGroup = false}) {
      final group =
          c.groupOpen ? _bubbles.whereType<GroupBubble>().firstOrNull : null;
      return SpaceList(
        api: widget.api,
        shareId: here.shareId,
        items: inGroup && group != null ? group.items : here.items,
        total: here.totalBytes,
        sort: inGroup ? SpaceSort.size : c.sort,
        onSort: c.setSort,
        showSort: !inGroup,
        tickOf: c.tickOf,
        coveredName: c.coveredName,
        hot: c.hot,
        onHot: c.setHot,
        onOpen: _open,
        onToggle: c.toggle,
        readOnly: readOnly,
        moreItems: inGroup ? (group?.unlisted ?? 0) : here.other.items,
        moreBytes: inGroup ? 0 : here.other.bytes,
        heading: inGroup ? null : 'Everything in this folder',
        label: inGroup ? 'Smaller items' : 'Items in ${crumbs.last.label}',
      );
    }

    Widget peek() {
      final a = c.active;
      if (a == null || c.groupOpen) return const SizedBox.shrink();
      final hue = categoryColor(p, categoryOf(a));
      return Positioned(
        left: 10,
        right: 10,
        bottom: 10,
        child: Container(
          key: const ValueKey('space-peek'),
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(PocketNasRadius.md),
            border: Border.all(color: p.line),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: p.dark ? 0.45 : 0.14),
                  blurRadius: 20,
                  offset: const Offset(0, 6)),
            ],
          ),
          child: Row(children: [
            Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: hue, shape: BoxShape.circle)),
            const SizedBox(width: 10),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w700, color: p.text)),
                    Text(
                        '${formatBytes(a.size)}, ${percentText(a.size, here.totalBytes)} of this folder'
                        '${a.isDir ? ', ${countOf(a.files, 'file')}' : ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: p.muted)),
                  ],
                ),
              ),
            ),
            if (a.isDir) const SizedBox(width: 12),
            if (a.isDir)
              FilledButton.tonal(
                key: const ValueKey('space-peek-open'),
                style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                onPressed: () => _open(a),
                child: const Text('Open'),
              ),
          ]),
        ),
      );
    }

    Widget stage() => LayoutBuilder(builder: (context, box) {
          final size = Size(box.maxWidth, box.maxHeight);
          final bubbles = _layout(here, size);
          final hot = c.hot == null
              ? null
              : bubbles.where((b) => b.id == c.hot).firstOrNull;
          final group = bubbles.whereType<GroupBubble>().firstOrNull;
          return DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(PocketNasRadius.lg),
              border: Border.all(color: p.line),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(PocketNasRadius.lg),
              child: Stack(
                key: const ValueKey('space-stage'),
                children: [
                  Positioned.fill(
                    child: SpaceBubbleMap(
                      bubbles: bubbles,
                      size: size,
                      epoch: c.epoch,
                      label: mapLabel,
                      tickOf: c.tickOf,
                      hot: c.hot,
                      onHot: c.setHot,
                      onOpen: _open,
                      onToggle: c.toggle,
                      onOpenGroup: () => c.setGroupOpen(true),
                      onPeek: c.setActive,
                      leaving: _leaving,
                      arrive: c.arrive,
                      readOnly: readOnly,
                    ),
                  ),
                  if (c.active != null && !c.groupOpen) peek(),
                  if (hot != null && !c.groupOpen)
                    SpaceHoverCard(
                        bubble: hot,
                        total: here.totalBytes,
                        stage: size,
                        readOnly: readOnly),
                  if (c.groupOpen && group != null)
                    Positioned.fill(
                      child: Material(
                        key: const ValueKey('space-group'),
                        color: p.surface,
                        child: Semantics(
                          container: true,
                          explicitChildNodes: true,
                          scopesRoute: true,
                          namesRoute: true,
                          label: '${group.count} smaller items',
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                                child: Row(children: [
                                  Expanded(
                                    child: Text(
                                        countOf(group.count, 'smaller item'),
                                        style: TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w800,
                                            color: p.text)),
                                  ),
                                  IconButton(
                                    key: const ValueKey('space-group-close'),
                                    tooltip: 'Close this list',
                                    constraints: const BoxConstraints(
                                        minWidth: 44, minHeight: 44),
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () => c.setGroupOpen(false),
                                  ),
                                ]),
                              ),
                              Expanded(
                                child: CustomScrollView(slivers: [
                                  SliverPadding(
                                      padding:
                                          const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                      sliver: list(inGroup: true)),
                                ]),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        });

    Widget hint() {
      final text = _touch
          ? (readOnly
              ? 'Hold a folder to open it.'
              : 'Tap a bubble to select it. Hold a folder to open it.')
          : (readOnly
              ? 'Click a folder to open it.'
              : 'Click a folder to open it. Use the circle on a bubble to select it.');
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(text,
            key: const ValueKey('space-hint'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: p.muted, height: 1.35)),
      );
    }

    // Wide and tall enough: the map and the list side by side, each filling its column.
    return ContentFrame(
      maxWidth: spaceMaxWidth,
      child: LayoutBuilder(builder: (context, box) {
        final sideBySide = wideEnough && box.maxHeight >= 560;
        final legend = legendFor();
        if (sideBySide) {
          return Padding(
            padding: EdgeInsets.fromLTRB(pad, 8, pad, 12),
            child: Column(
              children: [
                head(legend),
                for (final b in banners) ...[const SizedBox(height: 10), b],
                const SizedBox(height: 14),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 8,
                        child: Column(children: [
                          Expanded(child: stage()),
                          hint(),
                        ]),
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        flex: 5,
                        child: CustomScrollView(
                          key: const ValueKey('space-list-scroll'),
                          slivers: [
                            SliverPadding(
                                padding: EdgeInsets.zero, sliver: list())
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        final stageH = compact
            ? (box.maxWidth * 1.0)
                .clamp(300.0, math.max(300.0, box.maxHeight * 0.52))
                .toDouble()
            : (box.maxWidth * 0.78).clamp(420.0, 640.0);
        final showMap = !compact || !_showList;
        final showList = !compact || _showList;
        return CustomScrollView(
          key: const ValueKey('space-scroll'),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 8, pad, 0),
              sliver: SliverList.list(children: [
                head(legend),
                for (final b in banners) ...[const SizedBox(height: 10), b],
                const SizedBox(height: 14),
                if (compact) ...[
                  _ViewToggle(
                      showList: _showList,
                      onChanged: (v) => setState(() => _showList = v)),
                  const SizedBox(height: 12),
                ],
                if (showMap) ...[
                  SizedBox(height: stageH, child: stage()),
                  if (compact && legend.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SpaceLegend(legend: legend),
                  ],
                  hint(),
                  const SizedBox(height: 14),
                ],
              ]),
            ),
            if (showList)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad - 4, 0, pad, 16),
                sliver: list(),
              ),
            if (!showList)
              const SliverToBoxAdapter(child: SizedBox(height: 20)),
          ],
        );
      }),
    );
  }
}

class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.showList, required this.onChanged});

  final bool showList;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return Semantics(
      container: true,
      label: 'How to look at it',
      child: SegmentedButton<bool>(
        key: const ValueKey('space-toggle'),
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(
          minimumSize: const Size(0, 44),
          backgroundColor: p.surface,
          foregroundColor: p.muted,
          selectedBackgroundColor:
              p.accent.withValues(alpha: p.dark ? 0.22 : 0.12),
          selectedForegroundColor: p.accent,
          side: BorderSide(color: p.line),
        ),
        segments: const [
          ButtonSegment(
              value: false,
              icon: Icon(Icons.bubble_chart_outlined),
              label: Text('Map')),
          ButtonSegment(
              value: true,
              icon: Icon(Icons.view_list_rounded),
              label: Text('List')),
        ],
        selected: {showList},
        onSelectionChanged: (s) => onChanged(s.first),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text, required this.warn});

  final IconData icon;
  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final tone = warn ? categoryColor(p, SpaceCategory.archive) : p.danger;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: p.dark ? 0.16 : 0.1),
          borderRadius: BorderRadius.circular(PocketNasRadius.sm),
          border: Border.all(color: tone.withValues(alpha: 0.4)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: tone),
            const SizedBox(width: 10),
            Expanded(
                child: Text(text,
                    style:
                        TextStyle(color: p.text, fontSize: 14, height: 1.4))),
          ],
        ),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return Center(
      child: Semantics(
        liveRegion: true,
        label: 'Looking through your files',
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Pebbles(kind: PebbleKind.loading, size: 200),
              const SizedBox(height: 8),
              Text('Looking through your files…',
                  style: TextStyle(color: p.muted, fontSize: 15)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A quiet moment: a drawn picture, a line of explanation, and what to do about it.
class _Quiet extends StatelessWidget {
  const _Quiet(
      {required this.art,
      required this.title,
      required this.text,
      this.detail,
      this.actions = const [],
      this.inline = false});

  final PebbleKind art;
  final String title;
  final String text;
  final String? detail;
  final List<Widget> actions;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final body = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Pebbles(kind: art),
          const SizedBox(height: 12),
          Semantics(
            header: true,
            child: Text(title,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: p.text)),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(text,
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, height: 1.45, fontSize: 15)),
          ),
          if (detail != null && detail!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(detail!,
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12.5)),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in actions)
                  ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: a)
              ],
            ),
          ],
        ],
      ),
    );
    if (inline) return Center(child: body);
    return Center(child: SingleChildScrollView(child: body));
  }
}
