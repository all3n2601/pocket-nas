import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/format.dart' show timeAgo;
import '../../theme/pocket_nas_theme.dart';
import '../home_screen.dart' show formatBytes;
import 'space_categories.dart';
import 'space_format.dart';

const double _minTap = 44;

class Crumb {
  const Crumb(this.label, this.path);
  final String label;
  final String path;
}

/// Back, "Your files > Photos > 2019", the drive switcher, and the big total for the folder.
class SpaceHead extends StatelessWidget {
  const SpaceHead({
    super.key,
    required this.data,
    required this.crumbs,
    required this.rootTotal,
    required this.shares,
    required this.legend,
    required this.scanning,
    required this.compact,
    required this.bare,
    required this.onBack,
    required this.onGo,
    required this.onShare,
    required this.onScan,
  });

  final SpaceFolder data;
  final List<Crumb> crumbs;

  /// Bytes in the whole drive, to say how much of it this folder is.
  final int? rootTotal;
  final List<PocketNasShare> shares;
  final List<SpaceCategory> legend;
  final bool scanning;
  final bool compact;

  /// Nothing to total up yet (empty, or still being scanned): leave the big number out.
  final bool bare;
  final VoidCallback onBack;
  final ValueChanged<String> onGo;
  final ValueChanged<int> onShare;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final atRoot = data.parent == null;
    final multi = shares.length > 1;
    final title = atRoot ? 'What is taking up space' : crumbs.last.label;
    final wholeName = multi ? data.shareName : 'your files';

    final total = Semantics(
      container: true,
      label: '${formatBytes(data.totalBytes)} in $title',
      child: ExcludeSemantics(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: CountUpBytes(
            key: ValueKey('total-${data.shareId}:${data.path}'),
            bytes: data.totalBytes,
            style: TextStyle(
                fontSize: compact ? 40 : 52,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.8,
                height: 1.05,
                color: p.text),
            unitStyle: TextStyle(
                fontSize: compact ? 22 : 28,
                fontWeight: FontWeight.w700,
                color: p.muted),
          ),
        ),
      ),
    );

    final detail = <Widget>[
      Text(
        '${countOf(data.totalFiles, 'file')}'
        '${atRoot || rootTotal == null || rootTotal == 0 ? '' : ', ${percentText(data.totalBytes, rootTotal!)} of $wholeName'}',
        style: TextStyle(fontSize: 15, color: p.muted),
      ),
      if (data.scannedAt != null)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
              width: 7,
              height: 7,
              decoration:
                  BoxDecoration(color: p.success, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Flexible(
            child: Text('Checked ${timeAgo(data.scannedAt!).toLowerCase()}',
                style: TextStyle(fontSize: 13, color: p.muted)),
          ),
        ]),
    ];

    final legendWrap =
        compact || legend.isEmpty ? null : SpaceLegend(legend: legend);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _NavRow(
            crumbs: crumbs,
            atRoot: atRoot,
            scanning: scanning,
            compact: compact,
            onBack: onBack,
            onGo: onGo,
            onScan: onScan),
        if (multi) ...[
          const SizedBox(height: 10),
          Semantics(
            container: true,
            label: 'Choose a drive',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in shares)
                  ChoiceChip(
                    key: ValueKey('drive-${s.id}'),
                    selected: s.id == data.shareId,
                    onSelected: (_) => onShare(s.id),
                    avatar: Icon(Icons.storage_rounded,
                        size: 18,
                        color: s.id == data.shareId ? p.accent : p.muted),
                    label: Text(s.online ? s.name : '${s.name} (offline)'),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    showCheckmark: false,
                  ),
              ],
            ),
          ),
        ],
        if (bare)
          Semantics(
              header: true,
              child: SizedBox(
                  height: 0,
                  child: Text(title, style: const TextStyle(fontSize: 0))))
        else ...[
          const SizedBox(height: 14),
          LayoutBuilder(builder: (context, box) {
            final side = box.maxWidth >= 760 && legendWrap != null;
            final main = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: p.muted)),
                ),
                const SizedBox(height: 2),
                total,
                const SizedBox(height: 6),
                Wrap(
                    spacing: 16,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: detail),
              ],
            );
            if (!side) {
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    main,
                    if (legendWrap != null) ...[
                      const SizedBox(height: 12),
                      legendWrap
                    ],
                  ]);
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: main),
                const SizedBox(width: 24),
                ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: legendWrap),
              ],
            );
          }),
        ],
      ],
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.crumbs,
    required this.atRoot,
    required this.scanning,
    required this.compact,
    required this.onBack,
    required this.onGo,
    required this.onScan,
  });

  final List<Crumb> crumbs;
  final bool atRoot;
  final bool scanning;
  final bool compact;
  final VoidCallback onBack;
  final ValueChanged<String> onGo;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return Row(
      children: [
        Semantics(
          button: true,
          enabled: !atRoot,
          label:
              atRoot ? 'Back (you are at the top)' : 'Back to the folder above',
          excludeSemantics: true,
          child: TextButton.icon(
            key: const ValueKey('space-back'),
            onPressed: atRoot ? null : onBack,
            style: TextButton.styleFrom(
                minimumSize: const Size(_minTap, _minTap),
                padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
                foregroundColor: p.text),
            icon: const Icon(Icons.arrow_back_rounded, size: 20),
            label: const Text('Back'),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(child: _Crumbs(crumbs: crumbs, onGo: onGo)),
        const SizedBox(width: 4),
        Semantics(
          button: true,
          label: scanning ? 'Scanning your files' : 'Scan again',
          excludeSemantics: true,
          child: Tooltip(
            message: 'Look through your files again',
            child: TextButton.icon(
              key: const ValueKey('space-scan'),
              onPressed: scanning ? null : onScan,
              style: TextButton.styleFrom(
                  minimumSize: const Size(_minTap, _minTap),
                  padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14),
                  foregroundColor: p.text),
              icon: scanning
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.2))
                  : const Icon(Icons.refresh_rounded, size: 20),
              label: compact
                  ? const SizedBox.shrink()
                  : Text(scanning ? 'Scanning…' : 'Scan again'),
            ),
          ),
        ),
      ],
    );
  }
}

class _Crumbs extends StatelessWidget {
  const _Crumbs({required this.crumbs, required this.onGo});

  final List<Crumb> crumbs;
  final ValueChanged<String> onGo;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return Semantics(
      container: true,
      label: 'Where you are',
      child: LayoutBuilder(builder: (context, box) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: box.maxWidth),
            child: Row(
              children: [
                for (var i = 0; i < crumbs.length; i++) ...[
                  if (i == crumbs.length - 1)
                    Semantics(
                      label: '${crumbs[i].label}, current folder',
                      excludeSemantics: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(crumbs[i].label,
                            key: const ValueKey('crumb-current'),
                            maxLines: 1,
                            style: TextStyle(
                                fontWeight: FontWeight.w700, color: p.text)),
                      ),
                    )
                  else ...[
                    TextButton(
                      key: ValueKey('crumb-${crumbs[i].path}'),
                      onPressed: () => onGo(crumbs[i].path),
                      style: TextButton.styleFrom(
                          minimumSize: const Size(_minTap, _minTap),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          foregroundColor: p.muted,
                          textStyle: Theme.of(context)
                              .textTheme
                              .labelLarge
                              ?.copyWith(fontWeight: FontWeight.w600)),
                      child: Text(crumbs[i].label, maxLines: 1),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 18, color: p.muted),
                  ],
                ],
              ],
            ),
          ),
        );
      }),
    );
  }
}

/// What the colours mean: a dot and a name for each kind of file in the folder.
class SpaceLegend extends StatelessWidget {
  const SpaceLegend({super.key, required this.legend});

  final List<SpaceCategory> legend;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    if (legend.isEmpty) return const SizedBox.shrink();
    return Semantics(
      label: 'What the colours mean: ${legend.map(categoryLabel).join(', ')}',
      child: ExcludeSemantics(
        child: Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            for (final c in legend)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                        color: categoryColor(p, c), shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(categoryLabel(c),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: p.muted)),
                ),
              ]),
          ],
        ),
      ),
    );
  }
}
