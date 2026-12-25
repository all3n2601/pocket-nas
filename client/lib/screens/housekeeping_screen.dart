import 'dart:async';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../services/selection.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/file_thumb.dart';
import '../widgets/motion.dart';
import 'home_screen.dart' show formatBytes;
import 'trash_screen.dart';

const _tabs = ['Overview', 'Duplicates', 'Large', 'Old', 'Junk'];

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

const _largeSizes = <(int, String)>[(10 * 1024 * 1024, '10 MB'), (100 * 1024 * 1024, '100 MB'), (1024 * 1024 * 1024, '1 GB')];
const _oldYears = [1, 2, 5];

String _plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

String _parentOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

String _whereIs(String share, String path) {
  final folder = _parentOf(path);
  return folder.isEmpty ? share : '$share / $folder';
}

String _yearsAgo(int years, [DateTime? now]) {
  final at = (now ?? DateTime.now()).toUtc();
  final d = DateTime.utc(at.year - years, at.month, at.day);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

class _Listing {
  const _Listing(this.results, this.hasMore);
  final List<SearchResult> results;
  final bool hasMore;
}

/// Storage overview, duplicates, large and old files, and junk, with one-step cleanup into the trash.
class HousekeepingScreen extends StatefulWidget {
  const HousekeepingScreen({super.key, required this.api, this.pollInterval = const Duration(milliseconds: 1500)});

  final PocketNasApi api;
  final Duration pollInterval;

  @override
  State<HousekeepingScreen> createState() => _HousekeepingScreenState();
}

class _HousekeepingScreenState extends State<HousekeepingScreen> with SingleTickerProviderStateMixin {
  late final TabController _controller = TabController(length: _tabs.length, vsync: this);
  Timer? _poll;
  int _tab = 0;
  String? _error;
  Set<String> _selected = {};
  bool _busy = false;
  CleanResult? _outcome;

  StorageSummary? _summary;
  DuplicateReport? _dup;
  List<JunkGroup>? _junk;
  _Listing? _large;
  _Listing? _old;
  int _largeReq = 0;
  int _oldReq = 0;
  int _largeMin = _largeSizes[1].$1;
  int _oldAge = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _changeTab(int index) {
    if (index == _tab) return;
    setState(() {
      _tab = index;
      _selected = {};
      _error = null;
    });
    _load();
  }

  void _fail(Object err) {
    if (mounted) setState(() => _error = err is PocketNasApiException ? err.message : 'Something went wrong.');
  }

  /// Each tab loads when it opens; the overview is read fresh every time.
  Future<void> _load() async {
    _poll?.cancel();
    try {
      switch (_tab) {
        case 0:
          final summary = await widget.api.storageSummary();
          if (mounted) setState(() => _summary = summary);
        case 1:
          await _loadDuplicates();
        case 2:
          final id = ++_largeReq;
          setState(() {
            _large = null;
            _selected = {};
          });
          final page = await widget.api.search(sort: 'size', minSize: _largeMin);
          if (mounted && id == _largeReq) setState(() => _large = _Listing(page.results, page.hasMore));
        case 3:
          final id = ++_oldReq;
          setState(() {
            _old = null;
            _selected = {};
          });
          final page = await widget.api.search(sort: 'oldest', before: _yearsAgo(_oldAge));
          if (mounted && id == _oldReq) setState(() => _old = _Listing(page.results, page.hasMore));
        case 4:
          final groups = await widget.api.junk();
          if (mounted) setState(() => _junk = groups);
      }
    } on PocketNasApiException catch (e) {
      _fail(e);
    }
  }

  Future<void> _loadDuplicates() async {
    _poll?.cancel();
    final report = await widget.api.duplicates();
    if (!mounted) return;
    setState(() => _dup = report);
    if (report.scanning) _poll = Timer(widget.pollInterval, () => _loadDuplicates().catchError(_fail));
  }

  Future<void> _scanDuplicates() async {
    setState(() {
      _error = null;
      _selected = {};
    });
    try {
      await widget.api.startDuplicateScan();
      await _loadDuplicates();
    } on PocketNasApiException catch (e) {
      _fail(e);
    }
  }

  Future<void> _scanIndex() async {
    try {
      await widget.api.rescanIndex();
      final summary = await widget.api.storageSummary();
      if (mounted) setState(() => _summary = summary);
    } on PocketNasApiException catch (e) {
      _fail(e);
    }
  }

  void _toggle(String key) {
    setState(() {
      _selected = {..._selected};
      if (!_selected.remove(key)) _selected.add(key);
    });
  }

  void _addAll(Iterable<String> keys) => setState(() => _selected = {..._selected, ...keys});

  Map<String, int> get _sizes {
    final sizes = <String, int>{};
    if (_tab == 1) {
      for (final g in _dup?.groups ?? <DuplicateGroup>[]) {
        for (final f in g.files) {
          sizes[itemKey(f.shareId, f.path)] = g.size;
        }
      }
    }
    for (final r in (_tab == 2 ? _large : _tab == 3 ? _old : null)?.results ?? <SearchResult>[]) {
      sizes[itemKey(r.shareId, r.path)] = r.size;
    }
    if (_tab == 4) {
      for (final g in _junk ?? <JunkGroup>[]) {
        for (final i in g.items) {
          sizes[itemKey(i.shareId, i.path)] = i.size;
        }
      }
    }
    return sizes;
  }

  /// Folders from the system-clutter group (like __MACOSX) are junk together with their contents.
  Set<String> get _wholeFolders => {
        for (final g in _junk ?? <JunkGroup>[])
          if (g.id == 'os-junk')
            for (final i in g.items)
              if (i.isDir) itemKey(i.shareId, i.path),
      };

  Future<void> _moveToTrash() async {
    // Only what is on screen right now, whatever happened to the lists since it was ticked.
    final visible = _sizes.keys.toSet();
    final ticked = _selected.where(visible.contains).toSet();
    if (_tab == 1 && groupsFullySelected(_dup?.groups ?? [], ticked).isNotEmpty) {
      setState(() => _error = 'That would trash every copy of a file. Keep at least one copy of each.');
      return;
    }
    final keys = withoutNested(ticked).toList();
    if (keys.isEmpty) {
      setState(() => _selected = {});
      return;
    }
    final ok = await confirmAction(
      context,
      title: 'Move to trash',
      message: 'Move ${_plural(ticked.length, 'item')} to the trash? You can restore them for 30 days.',
      confirmLabel: 'Move to trash',
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final wholeFolders = _wholeFolders;
      final result = await widget.api.cleanItems([for (final k in keys) parseKey(k)], allowNonEmpty: keys.where(wholeFolders.contains).toSet());
      final failed = {for (final f in result.failed) itemKey(f.shareId, f.path)};
      final sent = keys.where((k) => !failed.contains(k)).toSet();
      // A folder that moved took everything inside it along.
      bool gone(String key) => sent.contains(key) || sent.any((folder) => isInside(key, folder));
      if (!mounted) return;
      // The index trails the disk by a few seconds, so drop what moved instead of asking again.
      setState(() {
        _outcome = result;
        _selected = {};
        final dup = _dup;
        if (dup != null) {
          _dup = dup.withGroups([
            for (final g in dup.groups)
              if (g.files.where((f) => !gone(itemKey(f.shareId, f.path))).length > 1)
                DuplicateGroup(
                  size: g.size,
                  wasted: g.size * (g.files.where((f) => !gone(itemKey(f.shareId, f.path))).length - 1),
                  files: g.files.where((f) => !gone(itemKey(f.shareId, f.path))).toList(),
                ),
          ]);
        }
        _junk = _junk
            ?.map((g) => g.withItems(g.items.where((i) => !gone(itemKey(i.shareId, i.path))).toList()))
            .where((g) => g.items.isNotEmpty)
            .toList();
        _large = _prune(_large, gone);
        _old = _prune(_old, gone);
      });
    } on PocketNasApiException catch (e) {
      _fail(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  _Listing? _prune(_Listing? listing, bool Function(String) gone) =>
      listing == null ? null : _Listing(listing.results.where((r) => !gone(itemKey(r.shareId, r.path))).toList(), listing.hasMore);

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final allCopies = _tab == 1 ? groupsFullySelected(_dup?.groups ?? [], _selected) : <DuplicateGroup>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tidy up'),
        bottom: TabBar(controller: _controller, onTap: _changeTab, isScrollable: true, tabAlignment: TabAlignment.start, tabs: [for (final t in _tabs) Tab(text: t)]),
      ),
      body: ContentFrame(child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: TextStyle(color: palette.danger))),
            if (allCopies.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'You have ticked every copy of ${_plural(allCopies.length, 'file')}. Keep at least one copy of each.',
                  style: TextStyle(color: palette.danger),
                ),
              ),
            if (_outcome != null) _outcomeView(palette, _outcome!),
            ..._body(palette),
          ],
        ),
      )),
      bottomNavigationBar: _selected.isEmpty ? null : _bar(palette, disabled: allCopies.isNotEmpty),
    );
  }

  Widget _outcomeView(PocketNasPalette palette, CleanResult r) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_outline, size: 18, color: palette.success),
              const SizedBox(width: 6),
              Expanded(child: Text('Moved ${_plural(r.trashed, 'item')} to the trash.', style: TextStyle(color: palette.success, fontWeight: FontWeight.w600))),
              TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TrashScreen(api: widget.api))),
                child: const Text('Open trash'),
              ),
            ],
          ),
          if (r.failed.isNotEmpty) ...[
            Text('Could not move ${_plural(r.failed.length, 'item')}:', style: TextStyle(color: palette.danger)),
            for (final f in r.failed) Text('${f.path}: ${f.error}', style: TextStyle(color: palette.danger, fontSize: 13)),
          ],
        ],
      ),
    );
  }

  Widget _bar(PocketNasPalette palette, {required bool disabled}) {
    final count = _selected.length;
    return Material(
      color: palette.surface,
      elevation: 8,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('${_plural(count, 'item')} selected · ${formatBytes(sumBytes(_sizes, _selected))}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  TextButton(onPressed: () => setState(() => _selected = {}), child: const Text('Clear')),
                ],
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: palette.danger),
                  onPressed: _busy || disabled ? null : _moveToTrash,
                  child: Text('Move ${_plural(count, 'item')} to trash'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _body(PocketNasPalette palette) {
    switch (_tab) {
      case 0:
        return _overview(palette);
      case 1:
        return _duplicates(palette);
      case 2:
        return [
          _filter(palette, 'At least', DropdownButton<int>(
            value: _largeMin,
            underline: const SizedBox.shrink(),
            items: [for (final (value, label) in _largeSizes) DropdownMenuItem(value: value, child: Text(label))],
            onChanged: (v) {
              if (v == null) return;
              setState(() => _largeMin = v);
              _load();
            },
          )),
          ..._fileList(palette, _large, 'No files this large.'),
        ];
      case 3:
        return [
          _filter(palette, 'Older than', DropdownButton<int>(
            value: _oldAge,
            underline: const SizedBox.shrink(),
            items: [for (final y in _oldYears) DropdownMenuItem(value: y, child: Text(_plural(y, 'year')))],
            onChanged: (v) {
              if (v == null) return;
              setState(() => _oldAge = v);
              _load();
            },
          )),
          ..._fileList(palette, _old, 'Nothing that old.'),
        ];
      default:
        return _junkView(palette);
    }
  }

  Widget _filter(PocketNasPalette palette, String label, Widget dropdown) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [Text(label, style: TextStyle(color: palette.muted, fontSize: 13)), const SizedBox(width: 10), dropdown]),
      );

  List<Widget> _skeleton() => [for (var i = 0; i < 4; i++) const Padding(padding: EdgeInsets.only(bottom: 10), child: Skeleton(height: 64, radius: PocketNasRadius.md))];

  List<Widget> _overview(PocketNasPalette palette) {
    final s = _summary;
    if (s == null) return _skeleton();
    if (s.files == 0) {
      return [
        const EmptyState(kind: EmptyKind.folder, message: 'Nothing indexed yet.'),
        Center(child: FilledButton(onPressed: _scanIndex, child: const Text('Scan now'))),
      ];
    }
    final biggest = s.byKind.fold(1, (m, k) => k.bytes > m ? k.bytes : m);
    return [
      Text(formatBytes(s.bytes), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
      Padding(padding: const EdgeInsets.only(bottom: 14), child: Text('in ${_plural(s.files, 'file')}', style: TextStyle(color: palette.muted))),
      _usageCard(palette, [for (final k in s.byKind) (_kindLabels[k.kind] ?? k.kind, k.bytes / biggest, formatBytes(k.bytes))]),
      for (final share in s.shares)
        if (share.folders.isNotEmpty) ...[
          Padding(padding: const EdgeInsets.only(top: 18, bottom: 8), child: Text('${share.shareName}: biggest folders', style: const TextStyle(fontWeight: FontWeight.w700))),
          _usageCard(palette, [
            for (final f in share.folders) (f.name, f.bytes / (share.folders.first.bytes == 0 ? 1 : share.folders.first.bytes), '${formatBytes(f.bytes)} · ${_plural(f.files, 'file')}'),
          ]),
        ],
    ];
  }

  Widget _usageCard(PocketNasPalette palette, List<(String, double, String)> rows) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(color: palette.surface, borderRadius: BorderRadius.circular(PocketNasRadius.md), border: Border.all(color: palette.line)),
      child: Column(
        children: [
          for (final (label, fraction, size) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)), Text(size, style: TextStyle(color: palette.muted, fontSize: 13))]),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(value: fraction.clamp(0.02, 1.0), minHeight: 6, color: palette.accent, backgroundColor: palette.raised),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _duplicates(PocketNasPalette palette) {
    final r = _dup;
    if (r == null) return _skeleton();
    // After a server restart the scan time is gone but the groups are still there.
    final scanned = r.scannedAt != null || r.groups.isNotEmpty;
    final hasGroups = r.groups.isNotEmpty && !r.scanning;
    final status = r.scanning
        ? (r.total == 0 ? 'Preparing…' : 'Hashing ${r.done} of ${r.total} files…')
        : scanned
            ? '${_plural(r.groups.length, 'group')} of identical files · ${formatBytes(r.wastedBytes)} wasted'
            : 'Look for files that are exactly the same.';
    return [
      Text(status, style: TextStyle(color: palette.muted)),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (hasGroups) OutlinedButton(onPressed: () => _addAll(selectAllButNewest(r.groups)), child: const Text('Select all but the newest')),
          if (hasGroups) TextButton(onPressed: () => setState(() => _selected = {}), child: const Text('Clear')),
          FilledButton(onPressed: r.scanning ? null : _scanDuplicates, child: Text(scanned ? 'Scan again' : 'Find duplicates')),
        ],
      ),
      const SizedBox(height: 14),
      if (scanned && !r.scanning && r.groups.isEmpty) const EmptyState(kind: EmptyKind.folder, message: 'No duplicate files found.'),
      // While a scan runs the old groups may be about to change, so they are not offered.
      if (!r.scanning)
        for (final g in r.groups)
          _card(palette, [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
              child: Text('${formatBytes(g.size)} × ${g.files.length} copies · ${formatBytes(g.wasted)} wasted', style: TextStyle(color: palette.muted, fontSize: 13)),
            ),
            for (var i = 0; i < g.files.length; i++)
              _checkRow(
                palette,
                key: itemKey(g.files[i].shareId, g.files[i].path),
                name: g.files[i].name,
                isDir: false,
                subtitle: '${_whereIs(g.files[i].shareName, g.files[i].path)} · ${i == 0 ? 'Newest · ' : ''}${timeAgo(g.files[i].modifiedAt)}',
              ),
          ]),
    ];
  }

  List<Widget> _fileList(PocketNasPalette palette, _Listing? listing, String empty) {
    if (listing == null) return _skeleton();
    if (listing.results.isEmpty) return [EmptyState(kind: EmptyKind.folder, message: empty)];
    return [
      _card(palette, [
        for (final r in listing.results)
          _checkRow(palette, key: itemKey(r.shareId, r.path), name: r.name, isDir: r.isDir, subtitle: '${_whereIs(r.shareName, r.path)} · ${formatBytes(r.size)} · ${timeAgo(r.modifiedAt)}'),
      ]),
      if (listing.hasMore) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Showing the first ${listing.results.length}. Move some, then reopen for more.', style: TextStyle(color: palette.muted, fontSize: 13))),
    ];
  }

  List<Widget> _junkView(PocketNasPalette palette) {
    final groups = _junk;
    if (groups == null) return _skeleton();
    if (groups.isEmpty) return const [EmptyState(kind: EmptyKind.folder, message: 'No junk found. Nice and tidy.')];
    return [
      for (final g in groups)
        _card(palette, [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(g.label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      const SizedBox(height: 2),
                      Text('${g.description} ${_plural(g.items.length, 'item')} · ${formatBytes(g.totalBytes)}', style: TextStyle(color: palette.muted, fontSize: 13)),
                    ],
                  ),
                ),
                IconButton(tooltip: 'Select all in ${g.label}', onPressed: () => _addAll([for (final i in g.items) itemKey(i.shareId, i.path)]), icon: const Icon(Icons.select_all)),
              ],
            ),
          ),
          for (final i in g.items) _checkRow(palette, key: itemKey(i.shareId, i.path), name: i.name, isDir: i.isDir, subtitle: '${_whereIs(i.shareName, i.path)} · ${i.isDir ? 'Folder' : formatBytes(i.size)}'),
          if (g.truncated) Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 12), child: Text('Showing the first ${g.items.length}. Clean these, then look again for more.', style: TextStyle(color: palette.muted, fontSize: 13))),
        ]),
    ];
  }

  // A Material (not a coloured box) so the rows' tap ripple is drawn on top of the card.
  Widget _card(PocketNasPalette palette, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: palette.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(PocketNasRadius.md), side: BorderSide(color: palette.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
      );

  Widget _checkRow(PocketNasPalette palette, {required String key, required String name, required bool isDir, required String subtitle}) {
    final kind = fileKindOf(name, isDir: isDir);
    return CheckboxListTile(
      value: _selected.contains(key),
      onChanged: (_) => _toggle(key),
      controlAffinity: ListTileControlAffinity.leading,
      secondary: Icon(kindIcon(kind), color: kindColor(kind)),
      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.muted, fontSize: 13)),
    );
  }
}
