import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/models.dart';
import '../../services/pocket_nas_api.dart';
import '../../services/pocket_nas_api_error.dart';
import '../../services/selection.dart';

/// The four kinds of clean-up the screen offers.
enum TidyCategory { duplicates, large, old, junk }

enum TidyPhase {
  /// Asking the server what it already knows.
  loading,

  /// Nothing scanned yet; waiting for the person to start.
  idle,

  /// A duplicate scan is running (or its results are being collected).
  scanning,

  /// Results are on screen.
  results,

  /// Loading or scanning failed.
  error,
}

const largeSizeChoices = <(int, String)>[
  (10 * 1024 * 1024, '10 MB'),
  (100 * 1024 * 1024, '100 MB'),
  (1024 * 1024 * 1024, '1 GB')
];
const oldYearChoices = [1, 2, 5];

String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

String _yearsAgo(int years, [DateTime? now]) {
  final at = (now ?? DateTime.now()).toUtc();
  final d = DateTime.utc(at.year - years, at.month, at.day);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

class TidyListing {
  const TidyListing(this.results, this.hasMore);
  final List<SearchResult> results;
  final bool hasMore;
}

/// What one category holds right now.
class TidyStats {
  const TidyStats(
      {required this.items,
      required this.bytes,
      this.truncated = false,
      this.groups = 0});

  /// Files and folders that would move (duplicates: the extra copies).
  final int items;
  final int bytes;

  /// The server (or the listing page size) cut the list short, so there may be more.
  final bool truncated;

  /// Duplicates only: how many sets of identical files.
  final int groups;
}

/// Where the scan is, for the progress ring and its caption. Everything here comes from the server.
enum TidyStep { preparing, comparing, collecting }

/// What a confirmed clean-up will send.
class TidyPlan {
  const TidyPlan(
      {required this.category,
      required this.ticked,
      required this.keys,
      required this.bytes,
      required this.wholeFolders});

  final TidyCategory category;

  /// Everything ticked and on screen.
  final int ticked;

  /// What is sent: ticked items minus anything inside another ticked folder.
  final List<String> keys;
  final int bytes;
  final Set<String> wholeFolders;
}

class TidyOutcome {
  const TidyOutcome(
      {required this.category, required this.result, required this.freedBytes});

  final TidyCategory category;
  final CleanResult result;
  final int freedBytes;
}

/// All state of the Tidy up screen: what the scan found, what is ticked, and the clean-up itself.
/// The hub and the review (a pushed page or a side panel) both listen to one instance.
class TidyController extends ChangeNotifier {
  TidyController(
      {required this.api,
      this.pollInterval = const Duration(milliseconds: 1500)});

  final PocketNasApi api;
  final Duration pollInterval;

  TidyPhase phase = TidyPhase.loading;
  String? error;

  StorageSummary? summary;
  DuplicateReport? dup;
  List<JunkGroup>? junk;
  TidyListing? large;
  TidyListing? old;

  int largeMin = largeSizeChoices[1].$1;
  int oldAge = 1;
  bool largeLoading = false;
  bool oldLoading = false;

  TidyStep step = TidyStep.preparing;
  int scanDone = 0;
  int scanTotal = 0;

  TidyCategory reviewing = TidyCategory.duplicates;
  Set<String> selected = {};
  bool busy = false;
  TidyOutcome? outcome;

  /// Bytes moved to the trash since this screen opened.
  int freedBytes = 0;

  Timer? _poll;
  bool _disposed = false;
  int _largeReq = 0;
  int _oldReq = 0;

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  // ---- loading and scanning -------------------------------------------------

  String _message(Object err) =>
      err is PocketNasApiException ? err.message : 'Something went wrong.';

  void _fail(Object err) {
    if (_disposed) return;
    _poll?.cancel();
    error = _message(err);
    phase = TidyPhase.error;
    notifyListeners();
  }

  /// First look when the screen opens: resume a running scan, show results the server already
  /// has, or wait for the person to press Scan.
  Future<void> init() async {
    _poll?.cancel();
    error = null;
    phase = TidyPhase.loading;
    notifyListeners();
    try {
      final report = await api.duplicates();
      if (_disposed) return;
      dup = report;
      if (report.scanning) {
        _track(report);
        phase = TidyPhase.scanning;
        notifyListeners();
        _schedulePoll();
      } else if (report.scannedAt != null || report.groups.isNotEmpty) {
        await _collect();
      } else {
        final s = await api.storageSummary();
        if (_disposed) return;
        summary = s;
        phase = TidyPhase.idle;
        notifyListeners();
      }
    } on PocketNasApiException catch (e) {
      _fail(e);
    }
  }

  /// The one primary action: refresh the index, hash candidates, then gather the rest.
  Future<void> scan() async {
    if (phase == TidyPhase.scanning) return;
    selected = {};
    outcome = null;
    error = null;
    step = TidyStep.preparing;
    scanDone = 0;
    scanTotal = 0;
    phase = TidyPhase.scanning;
    notifyListeners();
    try {
      await api.startDuplicateScan();
      await _pollOnce();
    } on PocketNasApiException catch (e) {
      _fail(e);
    }
  }

  void _track(DuplicateReport report) {
    scanDone = report.done;
    scanTotal = report.total;
    step = report.total == 0 ? TidyStep.preparing : TidyStep.comparing;
  }

  void _schedulePoll() {
    _poll?.cancel();
    _poll = Timer(pollInterval, () => _pollOnce().catchError(_fail));
  }

  Future<void> _pollOnce() async {
    _poll?.cancel();
    final report = await api.duplicates();
    if (_disposed) return;
    dup = report;
    if (report.scanning) {
      _track(report);
      notifyListeners();
      _schedulePoll();
      return;
    }
    await _collect();
  }

  /// Reads the index-backed lists, which are cheap once the scan has refreshed the index.
  Future<void> _collect() async {
    step = TidyStep.collecting;
    if (phase == TidyPhase.scanning) notifyListeners();
    try {
      final loaded = await Future.wait<Object?>([
        api.storageSummary(),
        api.junk(),
        api.search(sort: 'size', minSize: largeMin),
        api.search(sort: 'oldest', before: _yearsAgo(oldAge)),
      ]);
      if (_disposed) return;
      summary = loaded[0] as StorageSummary;
      junk = loaded[1] as List<JunkGroup>;
      final l = loaded[2] as SearchPage;
      final o = loaded[3] as SearchPage;
      large = TidyListing(l.results, l.hasMore);
      old = TidyListing(o.results, o.hasMore);
      selected = {};
      phase = TidyPhase.results;
      notifyListeners();
    } on PocketNasApiException catch (e) {
      _fail(e);
    }
  }

  /// Pull to refresh: reloads whatever the screen is showing without starting a new scan.
  Future<void> refresh() => phase == TidyPhase.results ? _collect() : init();

  Future<void> setLargeMin(int bytes) async {
    if (bytes == largeMin) return;
    largeMin = bytes;
    selected = {};
    error = null;
    largeLoading = true;
    final id = ++_largeReq;
    notifyListeners();
    try {
      final page = await api.search(sort: 'size', minSize: bytes);
      if (!_disposed && id == _largeReq) {
        large = TidyListing(page.results, page.hasMore);
      }
    } on PocketNasApiException catch (e) {
      if (!_disposed && id == _largeReq) error = _message(e);
    } finally {
      if (!_disposed && id == _largeReq) {
        largeLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> setOldAge(int years) async {
    if (years == oldAge) return;
    oldAge = years;
    selected = {};
    error = null;
    oldLoading = true;
    final id = ++_oldReq;
    notifyListeners();
    try {
      final page = await api.search(sort: 'oldest', before: _yearsAgo(years));
      if (!_disposed && id == _oldReq) {
        old = TidyListing(page.results, page.hasMore);
      }
    } on PocketNasApiException catch (e) {
      if (!_disposed && id == _oldReq) error = _message(e);
    } finally {
      if (!_disposed && id == _oldReq) {
        oldLoading = false;
        notifyListeners();
      }
    }
  }

  // ---- what the lists hold --------------------------------------------------

  TidyStats stats(TidyCategory c) {
    switch (c) {
      case TidyCategory.duplicates:
        final groups = dup?.groups ?? const <DuplicateGroup>[];
        return TidyStats(
          items: groups.fold(0, (n, g) => n + g.files.length - 1),
          bytes: groups.fold(0, (n, g) => n + g.wasted),
          groups: groups.length,
        );
      case TidyCategory.large:
        final l = large;
        return TidyStats(
            items: l?.results.length ?? 0,
            bytes: l?.results.fold<int>(0, (n, r) => n + r.size) ?? 0,
            truncated: l?.hasMore ?? false);
      case TidyCategory.old:
        final o = old;
        return TidyStats(
            items: o?.results.length ?? 0,
            bytes: o?.results.fold<int>(0, (n, r) => n + r.size) ?? 0,
            truncated: o?.hasMore ?? false);
      case TidyCategory.junk:
        final groups = junk ?? const <JunkGroup>[];
        return TidyStats(
          items: groups.fold(0, (n, g) => n + g.items.length),
          bytes: groups.fold(0, (n, g) => n + g.totalBytes),
          truncated: groups.any((g) => g.truncated),
        );
    }
  }

  int get totalItems =>
      TidyCategory.values.fold(0, (n, c) => n + stats(c).items);

  /// Sum of the categories' own sizes; the shares in the ring and the bars are fractions of it.
  int get categoryBytes =>
      TidyCategory.values.fold(0, (n, c) => n + stats(c).bytes);

  /// Bytes the four lists would free together, counting a file that shows up in several lists once.
  int get reclaimableBytes {
    final sizes = <String, int>{};
    for (final c in TidyCategory.values) {
      sizes.addAll(sizesFor(c, duplicatesKeepNewest: true));
    }
    return sizes.values.fold(0, (a, b) => a + b);
  }

  bool get hasResults => phase == TidyPhase.results;

  /// The category with the most to give back, the place "Review and clean" starts.
  TidyCategory get biggest {
    var best = TidyCategory.duplicates;
    var bestBytes = -1;
    for (final c in TidyCategory.values) {
      final s = stats(c);
      if (s.items > 0 && s.bytes > bestBytes) {
        best = c;
        bestBytes = s.bytes;
      }
    }
    return best;
  }

  /// Size of every item that can be ticked in [c]. With [duplicatesKeepNewest] only the copies
  /// that would go if the newest of each group is kept.
  Map<String, int> sizesFor(TidyCategory c,
      {bool duplicatesKeepNewest = false}) {
    final sizes = <String, int>{};
    switch (c) {
      case TidyCategory.duplicates:
        for (final g in dup?.groups ?? const <DuplicateGroup>[]) {
          for (final f in duplicatesKeepNewest ? g.files.skip(1) : g.files) {
            sizes[itemKey(f.shareId, f.path)] = g.size;
          }
        }
      case TidyCategory.large:
        for (final r in large?.results ?? const <SearchResult>[]) {
          sizes[itemKey(r.shareId, r.path)] = r.size;
        }
      case TidyCategory.old:
        for (final r in old?.results ?? const <SearchResult>[]) {
          sizes[itemKey(r.shareId, r.path)] = r.size;
        }
      case TidyCategory.junk:
        for (final g in junk ?? const <JunkGroup>[]) {
          for (final i in g.items) {
            sizes[itemKey(i.shareId, i.path)] = i.size;
          }
        }
    }
    return sizes;
  }

  /// Folders from the system-clutter group (like __MACOSX) are junk together with their contents.
  Set<String> get wholeFolders => {
        for (final g in junk ?? const <JunkGroup>[])
          if (g.id == 'os-junk')
            for (final i in g.items)
              if (i.isDir) itemKey(i.shareId, i.path),
      };

  // ---- selection ------------------------------------------------------------

  void openReview(TidyCategory c) {
    if (c != reviewing) selected = {};
    reviewing = c;
    error = null;
    outcome = null;
    notifyListeners();
  }

  /// Leaves the review: nothing stays ticked behind the person's back.
  void closeReview() {
    selected = {};
    outcome = null;
    error = null;
    notifyListeners();
  }

  void toggle(String key) {
    selected = {...selected};
    if (!selected.remove(key)) selected.add(key);
    notifyListeners();
  }

  void addAll(Iterable<String> keys) {
    selected = {...selected, ...keys};
    notifyListeners();
  }

  void clearSelection() {
    selected = {};
    notifyListeners();
  }

  /// Ticks everything in the current list (never offered for duplicates: that would tick every copy).
  void selectEverything() {
    selected = sizesFor(reviewing).keys.toSet();
    notifyListeners();
  }

  /// Duplicates: tick every copy but the newest of each group.
  void keepNewestOfEach() {
    selected = {...selected, ...selectAllButNewest(dup?.groups ?? const [])};
    notifyListeners();
  }

  /// Duplicates: keep [keep] and tick the other copies in its group.
  void keepOnly(DuplicateGroup group, DuplicateFile keep) {
    final keepKey = itemKey(keep.shareId, keep.path);
    final next = {...selected};
    for (final f in group.files) {
      final key = itemKey(f.shareId, f.path);
      if (key == keepKey) {
        next.remove(key);
      } else {
        next.add(key);
      }
    }
    selected = next;
    notifyListeners();
  }

  /// Groups where every copy is ticked, so nothing would be left.
  List<DuplicateGroup> get groupsEmptied => reviewing == TidyCategory.duplicates
      ? groupsFullySelected(dup?.groups ?? const [], selected)
      : const [];

  int get selectedBytes => sumBytes(sizesFor(reviewing), selected);

  int get selectedCount {
    final visible = sizesFor(reviewing).keys.toSet();
    return selected.where(visible.contains).length;
  }

  // ---- clean-up -------------------------------------------------------------

  /// What would be sent now, or null (with [error] set) when it must not be.
  TidyPlan? planTrash() {
    // Only what is on screen right now, whatever happened to the lists since it was ticked.
    final sizes = sizesFor(reviewing);
    final ticked = selected.where(sizes.containsKey).toSet();
    if (groupsEmptied.isNotEmpty) {
      error =
          'That would trash every copy of a file. Keep at least one copy of each.';
      notifyListeners();
      return null;
    }
    final keys = withoutNested(ticked).toList();
    if (keys.isEmpty) {
      selected = {};
      notifyListeners();
      return null;
    }
    final whole = wholeFolders;
    return TidyPlan(
      category: reviewing,
      ticked: ticked.length,
      keys: keys,
      bytes: sumBytes(sizes, ticked),
      wholeFolders: keys.where(whole.contains).toSet(),
    );
  }

  Future<void> trash(TidyPlan plan) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      final sizes = sizesFor(plan.category);
      final result = await api.cleanItems(
          [for (final k in plan.keys) parseKey(k)],
          allowNonEmpty: plan.wholeFolders);
      if (_disposed) return;
      final failed = {
        for (final f in result.failed) itemKey(f.shareId, f.path)
      };
      final sent = plan.keys.where((k) => !failed.contains(k)).toSet();
      // A folder that moved took everything inside it along.
      bool gone(String key) =>
          sent.contains(key) || sent.any((folder) => isInside(key, folder));
      final freed = sizes.entries
          .where((e) => gone(e.key))
          .fold<int>(0, (n, e) => n + e.value);
      // The index trails the disk by a few seconds, so drop what moved instead of asking again.
      final report = dup;
      if (report != null) {
        dup = report.withGroups([
          for (final g in report.groups)
            if (g.files.where((f) => !gone(itemKey(f.shareId, f.path))).length >
                1)
              DuplicateGroup(
                size: g.size,
                wasted: g.size *
                    (g.files
                            .where((f) => !gone(itemKey(f.shareId, f.path)))
                            .length -
                        1),
                files: g.files
                    .where((f) => !gone(itemKey(f.shareId, f.path)))
                    .toList(),
              ),
        ]);
      }
      junk = junk
          ?.map((g) => g.withItems(
              g.items.where((i) => !gone(itemKey(i.shareId, i.path))).toList()))
          .where((g) => g.items.isNotEmpty)
          .toList();
      large = _prune(large, gone);
      old = _prune(old, gone);
      selected = {};
      freedBytes += freed;
      outcome = TidyOutcome(
          category: plan.category, result: result, freedBytes: freed);
    } on PocketNasApiException catch (e) {
      error = _message(e);
    } finally {
      if (!_disposed) {
        busy = false;
        notifyListeners();
      }
    }
  }

  void dismissOutcome() {
    outcome = null;
    notifyListeners();
  }

  TidyListing? _prune(TidyListing? listing, bool Function(String) gone) =>
      listing == null
          ? null
          : TidyListing(
              listing.results
                  .where((r) => !gone(itemKey(r.shareId, r.path)))
                  .toList(),
              listing.hasMore);
}
