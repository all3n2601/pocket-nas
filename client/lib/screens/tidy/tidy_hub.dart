import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/format.dart' show groupDigits;
import '../../theme/pocket_nas_theme.dart';
import '../../widgets/motion.dart';
import '../home_screen.dart' show formatBytes;
import '../space/space_art.dart';
import 'tidy_controller.dart';
import 'tidy_visuals.dart';

const double _minTap = 44;

const _kindLabels = {
  'video': 'Videos',
  'image': 'Images',
  'audio': 'Audio',
  'doc': 'Documents',
  'sheet': 'Spreadsheets',
  'archive': 'Archives',
  'code': 'Code',
  'other': 'Other',
};

String categoryBlurb(TidyCategory c, TidyController t) => switch (c) {
      TidyCategory.duplicates =>
        'Identical copies of the same file. You always keep one.',
      TidyCategory.large =>
        'Files over ${largeSizeChoices.firstWhere((e) => e.$1 == t.largeMin, orElse: () => largeSizeChoices[1]).$2}, usually videos and archives.',
      TidyCategory.old =>
        'Files not changed in over ${plural(t.oldAge, 'year')}.',
      TidyCategory.junk => 'Temp files, system clutter and empty folders.',
    };

String countLabel(TidyCategory c, TidyStats s) {
  final n = itemsLabel(s.items, more: s.truncated);
  return switch (c) {
    TidyCategory.duplicates => '${plural(s.groups, 'set')} of identical files',
    TidyCategory.junk =>
      '$n ${s.items == 1 && !s.truncated ? 'item' : 'items'}',
    _ => '$n ${s.items == 1 && !s.truncated ? 'file' : 'files'}',
  };
}

/// The gauge with its headline, copy and the one primary button.
class TidyHero extends StatelessWidget {
  const TidyHero(
      {super.key,
      required this.controller,
      required this.wide,
      required this.onReview});

  final TidyController controller;
  final bool wide;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final c = controller;
    final size = wide ? 248.0 : 232.0;

    final nothing = c.phase == TidyPhase.results && c.totalItems == 0;
    final mode = switch (c.phase) {
      TidyPhase.loading || TidyPhase.idle => GaugeMode.idle,
      TidyPhase.scanning => GaugeMode.scanning,
      TidyPhase.error => GaugeMode.error,
      TidyPhase.results => nothing ? GaugeMode.clean : GaugeMode.results,
    };

    final shares = c.categoryBytes;
    final segments = [
      for (final cat in TidyCategory.values)
        GaugeSegment(shares == 0 ? 0 : c.stats(cat).bytes / shares,
            categoryColor(palette, cat)),
    ];
    final progress = c.phase == TidyPhase.scanning &&
            c.step == TidyStep.comparing &&
            c.scanTotal > 0
        ? c.scanDone / c.scanTotal
        : null;

    final gauge = TidyGauge(
      mode: mode,
      size: size,
      progress: progress,
      segments: segments,
      semanticLabel: switch (mode) {
        GaugeMode.idle => 'Tidy up',
        GaugeMode.scanning => 'Scanning',
        GaugeMode.results => 'Space you can reclaim',
        GaugeMode.clean => 'Nothing to clean',
        GaugeMode.error => 'Scan failed',
      },
      semanticValue: switch (mode) {
        GaugeMode.results =>
          '${formatBytes(c.reclaimableBytes)} can be reclaimed',
        GaugeMode.scanning =>
          progress == null ? 'In progress' : '${(progress * 100).round()}%',
        _ => null,
      },
      child: FittedBox(
          fit: BoxFit.scaleDown,
          child: _centre(context, palette, c, mode, size, progress)),
    );

    final text = _copy(context, palette, c, mode, nothing);
    if (!wide) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(child: gauge),
          const SizedBox(height: 20),
          ...text(CrossAxisAlignment.center, TextAlign.center),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(PocketNasRadius.lg),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        children: [
          gauge,
          const SizedBox(width: 40),
          Expanded(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: text(CrossAxisAlignment.start, TextAlign.start))),
        ],
      ),
    );
  }

  Widget _centre(BuildContext context, PocketNasPalette p, TidyController c,
      GaugeMode mode, double size, double? progress) {
    switch (mode) {
      case GaugeMode.idle:
        return TidyIllustration(size: size * 0.52);
      case GaugeMode.clean:
        return AnimatedCheck(size: size * 0.36);
      case GaugeMode.error:
        return Icon(Icons.error_outline_rounded,
            size: size * 0.3, color: p.danger);
      case GaugeMode.scanning:
        if (progress == null) {
          return Icon(Icons.manage_search_rounded,
              size: size * 0.3, color: p.accent);
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${(progress * 100).round()}%',
                style: TextStyle(
                    fontSize: size * 0.2,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                    color: p.text,
                    fontFeatures: const [FontFeature.tabularFigures()])),
            Text('compared', style: TextStyle(fontSize: 14, color: p.muted)),
          ],
        );
      case GaugeMode.results:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BytesCount(
              bytes: c.reclaimableBytes,
              style: TextStyle(
                  fontSize: size * 0.21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.5,
                  color: p.text),
              unitStyle: TextStyle(
                  fontSize: size * 0.1,
                  fontWeight: FontWeight.w700,
                  color: p.muted),
            ),
            const SizedBox(height: 2),
            Text('can be reclaimed',
                style: TextStyle(fontSize: 14, color: p.muted)),
          ],
        );
    }
  }

  List<Widget> Function(CrossAxisAlignment, TextAlign) _copy(
      BuildContext context,
      PocketNasPalette p,
      TidyController c,
      GaugeMode mode,
      bool nothing) {
    String title;
    String body;
    Widget? primary;
    Widget? secondary;
    String? footnote;
    switch (c.phase) {
      case TidyPhase.loading:
        title = 'Tidy up';
        body = 'Checking what your NAS already knows…';
      case TidyPhase.idle:
        title = 'Free up space on your NAS';
        body =
            'Look for duplicate files, junk, and large or old files you may no longer need. Nothing is removed until you say so, and removed items wait in the trash for 30 days.';
        primary = FilledButton.icon(
            onPressed: c.scan,
            icon: const Icon(Icons.search_rounded),
            label: const Text('Scan my files'));
        final s = c.summary;
        if (s != null && s.files > 0) {
          footnote =
              '${groupDigits(s.files)} ${s.files == 1 ? 'file' : 'files'} · ${formatBytes(s.bytes)} indexed';
        }
      case TidyPhase.scanning:
        switch (c.step) {
          case TidyStep.preparing:
            title = 'Preparing';
            body = 'Refreshing the file index…';
          case TidyStep.comparing:
            title = 'Comparing files';
            body = '${c.scanDone} of ${c.scanTotal} files checked';
          case TidyStep.collecting:
            title = 'Almost done';
            body = 'Looking for junk, large and old files…';
        }
        footnote =
            'You can leave this page. The scan keeps running on your NAS.';
      case TidyPhase.error:
        title = 'The scan could not finish';
        body = c.error ?? 'Something went wrong.';
        primary = FilledButton.icon(
            onPressed: c.init,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'));
      case TidyPhase.results:
        if (nothing) {
          title = 'You’re all tidy';
          body = 'No duplicates, junk, or large or old files turned up.';
          secondary = null;
          primary = FilledButton.icon(
              onPressed: c.scan,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Scan again'));
        } else {
          title = 'Ready to tidy up';
          final cats =
              TidyCategory.values.where((e) => c.stats(e).items > 0).length;
          body =
              '${plural(c.totalItems, 'item')} in $cats ${cats == 1 ? 'category' : 'categories'}. Review what goes: everything you remove is moved to the trash and can be restored for 30 days.';
          primary = FilledButton.icon(
              onPressed: onReview,
              icon: const Icon(Icons.auto_delete_outlined),
              label: const Text('Review and clean'));
          secondary = TextButton.icon(
              onPressed: c.scan,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Scan again'));
        }
        if (c.freedBytes > 0) {
          footnote = 'Freed ${formatBytes(c.freedBytes)} so far.';
        }
    }
    if (c.phase == TidyPhase.results && c.stats(TidyCategory.junk).truncated ||
        c.phase == TidyPhase.results &&
            (c.stats(TidyCategory.large).truncated ||
                c.stats(TidyCategory.old).truncated)) {
      footnote = [
        if (footnote != null) footnote,
        'Some lists are cut short. Clean those, then scan again for more.'
      ].join('\n');
    }

    return (cross, align) => [
          Semantics(
            header: true,
            child: Text(title,
                textAlign: align,
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    color: p.text,
                    height: 1.15)),
          ),
          const SizedBox(height: 8),
          Text(body,
              textAlign: align,
              style: TextStyle(
                  fontSize: 15,
                  height: 1.45,
                  color: c.phase == TidyPhase.error ? p.danger : p.muted)),
          if (primary != null || secondary != null) ...[
            const SizedBox(height: 20),
            Wrap(
              alignment: cross == CrossAxisAlignment.center
                  ? WrapAlignment.center
                  : WrapAlignment.start,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (primary != null)
                  ConstrainedBox(
                      constraints:
                          const BoxConstraints(minHeight: 48, minWidth: 180),
                      child: primary),
                if (secondary != null)
                  ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: _minTap),
                      child: secondary),
              ],
            ),
          ],
          if (footnote != null) ...[
            const SizedBox(height: 14),
            Text(footnote,
                textAlign: align,
                style: TextStyle(fontSize: 13, color: p.muted, height: 1.4)),
          ],
        ];
  }
}

/// One clean-up category: what it is, how much, how big a share, and the way in to review it.
class CategoryCard extends StatelessWidget {
  const CategoryCard(
      {super.key,
      required this.category,
      required this.controller,
      required this.onReview});

  final TidyCategory category;
  final TidyController controller;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final stats = controller.stats(category);
    final tone = categoryColor(p, category);
    final empty = stats.items == 0;
    final share = controller.categoryBytes == 0
        ? 0.0
        : stats.bytes / controller.categoryBytes;
    final title = categoryTitle(category);
    final size = formatBytes(stats.bytes);
    final summary =
        empty ? 'Nothing to clean' : '${countLabel(category, stats)}, $size';
    return Semantics(
      container: true,
      button: !empty,
      label: '$title. $summary.${empty ? '' : ' Review'}',
      child: ExcludeSemantics(
        child: Material(
          color: p.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(PocketNasRadius.lg),
              side: BorderSide(color: p.line)),
          child: InkWell(
            key: ValueKey('tidy-card-${category.name}'),
            onTap: empty ? null : onReview,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                            color: tone.withValues(alpha: p.dark ? 0.2 : 0.13),
                            borderRadius:
                                BorderRadius.circular(PocketNasRadius.sm)),
                        child:
                            Icon(categoryIcon(category), color: tone, size: 24),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                          child: Text(title,
                              style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: p.text,
                                  letterSpacing: -0.2))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(categoryBlurb(category, controller),
                      style: TextStyle(
                          fontSize: 13.5, height: 1.4, color: p.muted)),
                  const Expanded(child: SizedBox(height: 16)),
                  if (empty)
                    Row(children: [
                      Icon(Icons.check_circle_rounded,
                          size: 18, color: p.success),
                      const SizedBox(width: 6),
                      Text('All clear',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, color: p.success)),
                    ])
                  else ...[
                    Text(size,
                        style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            color: p.text)),
                    const SizedBox(height: 2),
                    Text(countLabel(category, stats),
                        style: TextStyle(fontSize: 13.5, color: p.muted)),
                    const SizedBox(height: 14),
                    _ShareBar(fraction: share, color: tone),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                            child: Text(
                                (share > 0 && share < 0.01
                                    ? '<1% of total'
                                    : '${(share * 100).round()}% of total'),
                                style:
                                    TextStyle(fontSize: 12.5, color: p.muted))),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: _minTap),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text('Review',
                                style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: p.accent)),
                            Icon(Icons.chevron_right_rounded, color: p.accent),
                          ]),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShareBar extends StatelessWidget {
  const _ShareBar({required this.fraction, required this.color});

  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final reduced = PocketNasMotion.reduced(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: SizedBox(
        height: 8,
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: p.raised)),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: fraction.clamp(0.0, 1.0)),
              duration: reduced ? Duration.zero : PocketNasMotion.slow,
              curve: PocketNasMotion.curve,
              builder: (context, v, _) => FractionallySizedBox(
                widthFactor: v == 0 ? 0 : v.clamp(0.04, 1.0),
                heightFactor: 1,
                alignment: Alignment.centerLeft,
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: color, borderRadius: BorderRadius.circular(99))),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The four cards in 1, 2 or 4 columns, depending on the room.
class CategoryGrid extends StatelessWidget {
  const CategoryGrid(
      {super.key, required this.controller, required this.onReview});

  final TidyController controller;
  final void Function(TidyCategory) onReview;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 1000 ? 4 : (box.maxWidth >= 560 ? 2 : 1);
        const gap = 14.0;
        const cats = TidyCategory.values;
        final rows = <Widget>[];
        for (var i = 0; i < cats.length; i += cols) {
          final slice = cats.sublist(i, (i + cols).clamp(0, cats.length));
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = 0; j < cols; j++) ...[
                    if (j > 0) const SizedBox(width: gap),
                    Expanded(
                      child: j < slice.length
                          ? StaggerIn(
                              index: i + j,
                              child: CategoryCard(
                                  category: slice[j],
                                  controller: controller,
                                  onReview: () => onReview(slice[j])))
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: gap),
            rows[i]
          ]
        ]);
      },
    );
  }
}

/// "Where your space goes": the storage overview that used to be the first tab.
class UsageSection extends StatelessWidget {
  const UsageSection({super.key, required this.summary, required this.wide});

  final StorageSummary summary;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final biggest = summary.byKind.fold(1, (m, k) => k.bytes > m ? k.bytes : m);
    final byType = _UsageCard(
      title: 'By type',
      subtitle:
          '${formatBytes(summary.bytes)} in ${groupDigits(summary.files)} ${summary.files == 1 ? 'file' : 'files'}',
      rows: [
        for (final k in summary.byKind)
          (
            _kindLabels[k.kind] ?? k.kind,
            k.bytes / biggest,
            formatBytes(k.bytes)
          )
      ],
    );
    final folders = [
      for (final share in summary.shares)
        if (share.folders.isNotEmpty)
          _UsageCard(
            title: '${share.shareName}: biggest folders',
            rows: [
              for (final f in share.folders)
                (
                  f.name,
                  f.bytes /
                      (share.folders.first.bytes == 0
                          ? 1
                          : share.folders.first.bytes),
                  '${formatBytes(f.bytes)} · ${plural(f.files, 'file')}'
                ),
            ],
          ),
    ];
    final cards = [byType, ...folders];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
            header: true,
            child: Text('Where your space goes',
                style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: p.text))),
        const SizedBox(height: 12),
        if (wide && cards.length > 1)
          IntrinsicHeight(
            child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: cards[0]),
                  const SizedBox(width: 14),
                  Expanded(child: cards[1])
                ]),
          )
        else
          cards.first,
        for (var i = wide ? 2 : 1; i < cards.length; i++) ...[
          const SizedBox(height: 14),
          cards[i]
        ],
      ],
    );
  }
}

class _UsageCard extends StatelessWidget {
  const _UsageCard({required this.title, required this.rows, this.subtitle});

  final String title;
  final String? subtitle;
  final List<(String, double, String)> rows;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(PocketNasRadius.lg),
          border: Border.all(color: p.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontWeight: FontWeight.w700, fontSize: 15, color: p.text)),
          if (subtitle != null)
            Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(subtitle!,
                    style: TextStyle(fontSize: 13, color: p.muted))),
          const SizedBox(height: 6),
          for (final (label, fraction, size) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.text))),
                    const SizedBox(width: 8),
                    Text(size, style: TextStyle(color: p.muted, fontSize: 13)),
                  ]),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                        value: fraction.clamp(0.02, 1.0),
                        minHeight: 6,
                        color: p.accent,
                        backgroundColor: p.raised),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The way in to the Space map: a picture of bubbles and one line saying what it is for.
class SpaceMapCard extends StatelessWidget {
  const SpaceMapCard({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return LayoutBuilder(builder: (context, box) {
      final stacked = box.maxWidth < 520;
      final text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            child: Text('See it as a map',
                style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: p.text)),
          ),
          const SizedBox(height: 4),
          Text(
              'Every folder and file as a bubble, the bigger the bubble the more space it takes. Look inside folders and pick what you do not need.',
              style: TextStyle(fontSize: 14, height: 1.45, color: p.muted)),
          const SizedBox(height: 10),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: Text('Open Space map',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      TextStyle(fontWeight: FontWeight.w700, color: p.accent)),
            ),
            Icon(Icons.chevron_right_rounded, color: p.accent),
          ]),
        ],
      );
      final art = MiniMapArt(width: stacked ? 150 : 190);
      return Semantics(
        container: true,
        button: true,
        label:
            'See it as a map. Every folder and file as a bubble, sized by the space it takes. Open Space map',
        child: ExcludeSemantics(
          child: Material(
            color: p.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(PocketNasRadius.lg),
                side: BorderSide(color: p.line)),
            child: InkWell(
              key: const ValueKey('tidy-space-map'),
              onTap: onOpen,
              child: Ink(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      p.accent.withValues(alpha: p.dark ? 0.14 : 0.08),
                      p.surface,
                    ],
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Align(alignment: Alignment.centerLeft, child: art),
                            const SizedBox(height: 14),
                            text,
                          ],
                        )
                      : Row(
                          children: [
                            Expanded(child: text),
                            const SizedBox(width: 24),
                            art,
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}
