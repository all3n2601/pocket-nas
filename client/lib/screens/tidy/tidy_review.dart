import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../services/pocket_nas_api.dart';
import '../../services/selection.dart';
import '../../theme/pocket_nas_theme.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/file_thumb.dart';
import '../../widgets/motion.dart';
import '../home_screen.dart' show formatBytes;
import '../trash_screen.dart';
import 'tidy_controller.dart';
import 'tidy_visuals.dart';

const double _minTap = 44;
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec'
];

String _shortDate(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  return d == null ? iso : '${_months[d.month - 1]} ${d.day}, ${d.year}';
}

String _parentOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

String _whereIs(String share, String path) {
  final folder = _parentOf(path);
  return folder.isEmpty ? share : '$share / $folder';
}

String _emptyMessage(TidyCategory c) => switch (c) {
      TidyCategory.duplicates => 'No duplicate files found.',
      TidyCategory.large => 'No files this large.',
      TidyCategory.old => 'Nothing that old.',
      TidyCategory.junk => 'No junk found. Nice and tidy.',
    };

String _emptyHint(TidyCategory c) => switch (c) {
      TidyCategory.duplicates => 'Tidy up compares what is inside each file, so renamed copies count too.',
      TidyCategory.large => 'Try a smaller size above to see more.',
      TidyCategory.old => 'Try a shorter time above. Files you have not touched for a while show up here.',
      TidyCategory.junk => 'It looks for .DS_Store, Thumbs.db, unfinished downloads, empty files and empty folders.',
    };

/// The review as its own pushed page (phones).
class TidyReviewPage extends StatelessWidget {
  const TidyReviewPage({super.key, required this.controller});

  final TidyController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Review')),
      body: TidyReview(
          controller: controller,
          onClose: () => Navigator.of(context).maybePop()),
    );
  }
}

/// Categories, filters, the list with its checkboxes, the action bar, the confirmation and the
/// success state. Lives in a pushed page on phones and in a side panel on wide windows.
class TidyReview extends StatelessWidget {
  const TidyReview(
      {super.key,
      required this.controller,
      required this.onClose,
      this.panel = false});

  final TidyController controller;
  final VoidCallback onClose;
  final bool panel;

  Future<void> _clean(BuildContext context) async {
    final plan = controller.planTrash();
    if (plan == null) return;
    final ok = await showDialog<bool>(
        context: context, builder: (_) => _ConfirmDialog(plan: plan));
    if (ok != true) return;
    await controller.trash(plan);
  }

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final outcome = c.outcome;
        return ColoredBox(
          color: p.bg,
          child: Column(
            children: [
              if (panel) _PanelHeader(onClose: onClose),
              if (outcome == null) ...[
                _CategoryChips(controller: c),
                _Toolbar(controller: c),
                if (c.error != null) _Banner(message: c.error!),
                if (c.groupsEmptied.isNotEmpty && c.error == null)
                  _Banner(
                      message:
                          'You have ticked every copy of ${plural(c.groupsEmptied.length, 'file')}. Keep at least one copy of each.'),
                Expanded(child: _ListArea(controller: c)),
                _ActionBar(controller: c, onClean: () => _clean(context)),
              ] else
                Expanded(
                    child: _Success(
                        controller: c, outcome: outcome, onDone: onClose)),
            ],
          ),
        );
      },
    );
  }
}

class _PanelHeader extends StatelessWidget {
  const _PanelHeader({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 12, 4),
        child: Row(
          children: [
            Expanded(
                child: Semantics(
                    header: true,
                    child: Text('Review',
                        style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            color: p.text)))),
            IconButton(
                tooltip: 'Close',
                constraints:
                    const BoxConstraints(minWidth: _minTap, minHeight: _minTap),
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded)),
          ],
        ),
      ),
    );
  }
}

class _CategoryChips extends StatelessWidget {
  const _CategoryChips({required this.controller});

  final TidyController controller;

  Widget _chip(PocketNasPalette p, TidyCategory cat) {
    final stats = controller.stats(cat);
    final selected = cat == controller.reviewing;
    final tone = categoryColor(p, cat);
    return ChoiceChip(
      key: ValueKey('tidy-chip-${cat.name}'),
      selected: selected,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      avatar:
          Icon(categoryIcon(cat), size: 18, color: selected ? tone : p.muted),
      label: Text(
          '${categoryTitle(cat)}  ${stats.items}${stats.truncated ? '+' : ''}'),
      labelStyle: TextStyle(
          fontWeight: FontWeight.w600, color: selected ? p.text : p.muted),
      selectedColor: tone.withValues(alpha: p.dark ? 0.24 : 0.14),
      backgroundColor: p.surface,
      side: BorderSide(color: selected ? tone.withValues(alpha: 0.6) : p.line),
      shape: const StadiumBorder(),
      onSelected: (_) => controller.openReview(cat),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(24) + 40,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            for (final cat in TidyCategory.values) ...[
              if (cat != TidyCategory.values.first) const SizedBox(width: 8),
              _chip(p, cat),
            ],
          ],
        ),
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.controller});

  final TidyController controller;

  Widget _choices<T>(BuildContext context, String label,
      List<(T, String)> options, T value, void Function(T) onPick) {
    final p = PocketNasScope.of(context);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 4,
      children: [
        Text(label, style: TextStyle(fontSize: 13, color: p.muted)),
        for (final (v, text) in options)
          ChoiceChip(
            selected: v == value,
            showCheckmark: false,
            visualDensity: VisualDensity.standard,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            label: Text(text),
            labelStyle: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: v == value ? p.accent : p.muted),
            selectedColor: p.accentSoft,
            backgroundColor: Colors.transparent,
            side: BorderSide(
                color: v == value ? p.accent.withValues(alpha: 0.5) : p.line),
            shape: const StadiumBorder(),
            onSelected: (_) => onPick(v),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final filter = switch (c.reviewing) {
      TidyCategory.large => _choices<int>(
          context, 'At least', largeSizeChoices, c.largeMin, c.setLargeMin),
      TidyCategory.old => _choices<int>(
          context,
          'Older than',
          [for (final y in oldYearChoices) (y, plural(y, 'year'))],
          c.oldAge,
          c.setOldAge),
      _ => null,
    };
    final dup = c.reviewing == TidyCategory.duplicates;
    final hasItems = c.sizesFor(c.reviewing).isNotEmpty;
    final actions = <Widget>[
      if (dup && hasItems)
        TextButton(
            onPressed: c.keepNewestOfEach,
            style: _compact,
            child: const Text('Keep newest of each')),
      if (!dup && hasItems)
        TextButton(
            onPressed: c.selectEverything,
            style: _compact,
            child: const Text('Select all')),
      if (hasItems)
        TextButton(
            onPressed: c.selected.isEmpty ? null : c.clearSelection,
            style: _compact,
            child: Text(dup ? 'Clear' : 'Select none')),
    ];
    if (filter == null && actions.isEmpty) return const SizedBox(height: 4);
    final actionRow = Wrap(alignment: WrapAlignment.end, children: actions);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
      child: LayoutBuilder(
        builder: (context, box) {
          if (filter == null) {
            return Align(alignment: Alignment.centerRight, child: actionRow);
          }
          if (box.maxWidth >= 680) {
            return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: filter),
                  Flexible(child: actionRow)
                ]);
          }
          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                filter,
                Align(alignment: Alignment.centerRight, child: actionRow)
              ]);
        },
      ),
    );
  }

  static final _compact = TextButton.styleFrom(
      minimumSize: const Size(_minTap, _minTap),
      padding: const EdgeInsets.symmetric(horizontal: 10));
}

class _Banner extends StatelessWidget {
  const _Banner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: p.dangerSoft,
            borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline_rounded, size: 20, color: p.danger),
            const SizedBox(width: 10),
            Expanded(
                child: Text(message,
                    style: TextStyle(color: p.text, height: 1.35))),
          ],
        ),
      ),
    );
  }
}

sealed class _Entry {}

class _GroupHead extends _Entry {
  _GroupHead({required this.title, required this.subtitle, this.action});
  final String title;
  final String subtitle;
  final Widget? action;
}

class _FileEntryRow extends _Entry {
  _FileEntryRow({
    required this.key,
    required this.shareId,
    required this.shareName,
    required this.path,
    required this.name,
    required this.isDir,
    required this.size,
    this.modifiedAt,
    this.newest = false,
    this.group,
    this.file,
  });

  final String key;
  final int shareId;
  final String shareName;
  final String path;
  final String name;
  final bool isDir;
  final int size;
  final String? modifiedAt;
  final bool newest;
  final DuplicateGroup? group;
  final DuplicateFile? file;
}

class _Note extends _Entry {
  _Note(this.text);
  final String text;
}

class _ListArea extends StatelessWidget {
  const _ListArea({required this.controller});

  final TidyController controller;

  List<_Entry> _entries() {
    final c = controller;
    final out = <_Entry>[];
    switch (c.reviewing) {
      case TidyCategory.duplicates:
        for (final g in c.dup?.groups ?? const <DuplicateGroup>[]) {
          out.add(_GroupHead(
              title: '${g.files.length} identical copies',
              subtitle:
                  '${formatBytes(g.size)} each · ${formatBytes(g.wasted)} can be reclaimed'));
          for (var i = 0; i < g.files.length; i++) {
            final f = g.files[i];
            out.add(_FileEntryRow(
                key: itemKey(f.shareId, f.path),
                shareId: f.shareId,
                shareName: f.shareName,
                path: f.path,
                name: f.name,
                isDir: false,
                size: g.size,
                modifiedAt: f.modifiedAt,
                newest: i == 0,
                group: g,
                file: f));
          }
        }
      case TidyCategory.large:
      case TidyCategory.old:
        final l = c.reviewing == TidyCategory.large ? c.large : c.old;
        for (final r in l?.results ?? const <SearchResult>[]) {
          out.add(_FileEntryRow(
              key: itemKey(r.shareId, r.path),
              shareId: r.shareId,
              shareName: r.shareName,
              path: r.path,
              name: r.name,
              isDir: r.isDir,
              size: r.size,
              modifiedAt: r.modifiedAt));
        }
        if (l != null && l.hasMore) {
          out.add(_Note(
              'Showing the first ${l.results.length}. Move some, then reopen for more.'));
        }
      case TidyCategory.junk:
        for (final g in c.junk ?? const <JunkGroup>[]) {
          out.add(_GroupHead(
            title: g.label,
            subtitle:
                '${g.description} ${plural(g.items.length, 'item')} · ${formatBytes(g.totalBytes)}',
            action: IconButton(
              tooltip: 'Select all in ${g.label}',
              constraints:
                  const BoxConstraints(minWidth: _minTap, minHeight: _minTap),
              onPressed: () => c.addAll(
                  [for (final i in g.items) itemKey(i.shareId, i.path)]),
              icon: const Icon(Icons.select_all_rounded),
            ),
          ));
          for (final i in g.items) {
            out.add(_FileEntryRow(
                key: itemKey(i.shareId, i.path),
                shareId: i.shareId,
                shareName: i.shareName,
                path: i.path,
                name: i.name,
                isDir: i.isDir,
                size: i.size));
          }
          if (g.truncated) {
            out.add(_Note(
                'Showing the first ${g.items.length}. Clean these, then look again for more.'));
          }
        }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final p = PocketNasScope.of(context);
    final loading = (c.reviewing == TidyCategory.large && c.largeLoading) ||
        (c.reviewing == TidyCategory.old && c.oldLoading);
    final entries = loading ? const <_Entry>[] : _entries();
    if (loading) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(children: [
          for (var i = 0; i < 5; i++)
            const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Skeleton(height: 64, radius: PocketNasRadius.md))
        ]),
      );
    }
    if (c.sizesFor(c.reviewing).isEmpty) {
      return SingleChildScrollView(
          child: Center(
              child: EmptyState(
                  kind: EmptyKind.folder,
                  message: _emptyMessage(c.reviewing),
                  hint: _emptyHint(c.reviewing))));
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(PocketNasRadius.md),
            border: Border.all(color: p.line)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(PocketNasRadius.md - 1),
          child: Material(
            color: Colors.transparent,
            child: ListView.builder(
              key: ValueKey('tidy-list-${c.reviewing.name}'),
              padding: EdgeInsets.zero,
              itemCount: entries.length,
              itemBuilder: (context, i) {
                final e = entries[i];
                return switch (e) {
                  _GroupHead() => _GroupHeader(head: e, first: i == 0),
                  _FileEntryRow() => _FileRow(
                      row: e,
                      controller: c,
                      divider: i > 0 && entries[i - 1] is! _GroupHead),
                  _Note() => Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(e.text,
                          style: TextStyle(fontSize: 13, color: p.muted))),
                };
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.head, required this.first});

  final _GroupHead head;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return Container(
      decoration: BoxDecoration(
          color: p.raised.withValues(alpha: p.dark ? 0.7 : 0.8),
          border:
              Border(top: first ? BorderSide.none : BorderSide(color: p.line))),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      constraints: const BoxConstraints(minHeight: 52),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(head.title,
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: p.text)),
                  const SizedBox(height: 1),
                  Text(head.subtitle,
                      style: TextStyle(
                          fontSize: 12.5, color: p.muted, height: 1.3)),
                ],
              ),
            ),
          ),
          if (head.action != null) head.action!,
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow(
      {required this.row, required this.controller, required this.divider});

  final _FileEntryRow row;
  final TidyController controller;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final c = controller;
    final selected = c.selected.contains(row.key);
    final kind = fileKindOf(row.name, isDir: row.isDir);
    final where = _whereIs(row.shareName, row.path);
    final date = row.modifiedAt == null ? null : _shortDate(row.modifiedAt!);
    final dup = row.group != null;
    final detail = [
      if (row.newest) 'Newest',
      if (!row.isDir) formatBytes(row.size) else 'Folder',
      if (date != null) date,
    ].join(' · ');

    return DecoratedBox(
      decoration: BoxDecoration(
          border: Border(
              top: divider ? BorderSide(color: p.line) : BorderSide.none)),
      child: MergeSemantics(
        child: InkWell(
          key: ValueKey('tidy-row-${row.key}'),
          onTap: () => c.toggle(row.key),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Checkbox(
                    value: selected,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    visualDensity: VisualDensity.standard,
                    side: BorderSide(color: p.muted, width: 1.5),
                    onChanged: (_) => c.toggle(row.key),
                  ),
                  _Leading(row: row, kind: kind, api: c.api),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(row.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontWeight: FontWeight.w600, color: p.text)),
                        const SizedBox(height: 2),
                        Text(where,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13, color: p.muted, height: 1.3)),
                        Text(detail,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12.5, color: p.muted, height: 1.3)),
                        if (dup) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            children: [
                              _KeepChip(trashing: selected),
                              TextButton(
                                onPressed: () =>
                                    c.keepOnly(row.group!, row.file!),
                                style: TextButton.styleFrom(
                                    minimumSize: const Size(_minTap, _minTap),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6),
                                    alignment: Alignment.centerLeft,
                                    tapTargetSize:
                                        MaterialTapTargetSize.padded),
                                child: const Text('Keep only this'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeepChip extends StatelessWidget {
  const _KeepChip({required this.trashing});

  final bool trashing;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final tone = trashing ? p.danger : p.success;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
          color: tone.withValues(alpha: p.dark ? 0.2 : 0.12),
          borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(trashing ? Icons.delete_outline_rounded : Icons.check_rounded,
            size: 14, color: tone),
        const SizedBox(width: 4),
        Flexible(
          child: Text(trashing ? 'Will move to trash' : 'Keeping',
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w700, color: tone)),
        ),
      ]),
    );
  }
}

class _Leading extends StatelessWidget {
  const _Leading({required this.row, required this.kind, required this.api});

  final _FileEntryRow row;
  final FileKind kind;
  final PocketNasApi api;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final tone = kindColor(kind);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 44,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: kind == FileKind.image && !row.isDir
              ? FileThumb(
                  api: api,
                  shareId: row.shareId,
                  entry: FileEntry(
                      name: row.name,
                      path: row.path,
                      isDir: false,
                      size: row.size,
                      modifiedAt: row.modifiedAt ?? ''))
              : ColoredBox(
                  color: tone.withValues(alpha: p.dark ? 0.2 : 0.12),
                  child: Icon(kindIcon(kind), color: tone, size: 24)),
        ),
      ),
    );
  }
}

class _ActionBar extends StatelessWidget {
  const _ActionBar({required this.controller, required this.onClean});

  final TidyController controller;
  final VoidCallback onClean;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final c = controller;
    final total = c.sizesFor(c.reviewing).length;
    final count = c.selectedCount;
    final blocked = c.groupsEmptied.isNotEmpty;
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('${plural(total, 'item')}, $count selected',
            style: TextStyle(fontWeight: FontWeight.w700, color: p.text)),
        const SizedBox(height: 2),
        Text(
            count == 0
                ? 'Nothing will be moved'
                : '${formatBytes(c.selectedBytes)} will go to the trash',
            style: TextStyle(fontSize: 13, color: p.muted)),
      ],
    );
    final button = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
            backgroundColor: p.danger,
            foregroundColor: Colors.white,
            disabledBackgroundColor: p.raised,
            disabledForegroundColor: p.muted),
        onPressed: c.busy || blocked || count == 0 ? null : onClean,
        icon: c.busy
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2.4, color: Colors.white))
            : const Icon(Icons.delete_outline_rounded),
        label: Text(c.busy
            ? 'Moving…'
            : (count == 0
                ? 'Move to trash'
                : 'Move ${plural(count, 'item')} to trash')),
      ),
    );
    return Material(
      color: p.surface,
      child: DecoratedBox(
        decoration:
            BoxDecoration(border: Border(top: BorderSide(color: p.line))),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth >= 520) {
                  return Row(children: [
                    Expanded(child: summary),
                    const SizedBox(width: 16),
                    button
                  ]);
                }
                return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [summary, const SizedBox(height: 10), button]);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({required this.plan});

  final TidyPlan plan;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final lines = <String>[
      '${formatBytes(plan.bytes)} will be moved to the trash.',
      if (plan.category == TidyCategory.duplicates)
        'A copy of each file stays where it is.',
      if (plan.wholeFolders.isNotEmpty)
        'Folders move together with everything inside them.',
      'You can restore them from the trash for 30 days. After that they are deleted for good.',
    ];
    return AlertDialog(
      title: Text('Move ${plural(plan.ticked, 'item')} to the trash?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in lines)
            Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(l, style: TextStyle(color: p.muted, height: 1.4)))
        ],
      ),
      actions: [
        TextButton(
            autofocus: true,
            style:
                TextButton.styleFrom(minimumSize: const Size(_minTap, _minTap)),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Cancel', style: TextStyle(color: p.muted))),
        FilledButton(
          style: FilledButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: Colors.white,
              minimumSize: const Size(_minTap, _minTap)),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Move to trash'),
        ),
      ],
    );
  }
}

class _Success extends StatelessWidget {
  const _Success(
      {required this.controller, required this.outcome, required this.onDone});

  final TidyController controller;
  final TidyOutcome outcome;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final r = outcome.result;
    final moved = r.trashed > 0;
    final c = controller;
    final remaining = c.sizesFor(outcome.category).isNotEmpty;
    final headline = !moved
        ? 'Nothing was moved'
        : (outcome.freedBytes > 0
            ? 'Freed ${formatBytes(outcome.freedBytes)}'
            : 'All cleaned up');
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedCheck(
                  size: 96,
                  color: moved ? p.success : p.danger,
                  icon: moved ? null : Icons.error_outline_rounded),
              const SizedBox(height: 20),
              Semantics(
                  liveRegion: true,
                  header: true,
                  child: Text(headline,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          color: p.text))),
              const SizedBox(height: 8),
              if (moved)
                Text(
                    'Moved ${plural(r.trashed, 'item')} to the trash. You can restore them for 30 days.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.muted, height: 1.45)),
              if (r.failed.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: p.dangerSoft,
                      borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Could not move ${plural(r.failed.length, 'item')}:',
                          style: TextStyle(
                              color: p.danger, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      for (final f in r.failed)
                        Text('${f.path}: ${f.error}',
                            style: TextStyle(
                                color: p.text, fontSize: 13, height: 1.35)),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              ConstrainedBox(
                  constraints:
                      const BoxConstraints(minHeight: 48, minWidth: 200),
                  child: FilledButton(
                      onPressed: onDone, child: const Text('Done'))),
              const SizedBox(height: 4),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  if (remaining)
                    TextButton(
                        style: TextButton.styleFrom(
                            minimumSize: const Size(_minTap, _minTap)),
                        onPressed: c.dismissOutcome,
                        child: const Text('Keep reviewing')),
                  if (moved)
                    TextButton(
                      style: TextButton.styleFrom(
                          minimumSize: const Size(_minTap, _minTap)),
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => TrashScreen(api: c.api))),
                      child: const Text('Open trash'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
