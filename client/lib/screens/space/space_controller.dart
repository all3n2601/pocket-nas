import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/models.dart';
import '../../services/pocket_nas_api.dart';
import '../../services/pocket_nas_api_error.dart';
import '../home_screen.dart' show formatBytes;
import 'space_categories.dart';
import 'space_selection.dart';

enum SpacePhase { loading, ready, error, noDrives }

/// Which way the bubbles arrive: zooming in to a folder, or back out of one.
enum SpaceArrive { none, zoomIn, zoomOut }

class SpaceFailure {
  const SpaceFailure(this.path, this.name, this.reason);
  final String path;
  final String name;
  final String reason;
}

/// What a clean-up did, for the "Freed 3.4 GB" card.
class SpaceResult {
  const SpaceResult(
      {required this.trashed, required this.freed, required this.failed});
  final int trashed;
  final int freed;
  final List<SpaceFailure> failed;
}

/// Plain words for the short messages the server sends back.
String reasonFor(String error) => switch (error) {
      'not found' => 'it is already gone',
      'share is read-only' => 'this drive is read-only',
      'share is offline' => 'this drive is offline',
      'folder is not empty' => 'the folder has changed',
      '' => 'something went wrong',
      _ => error,
    };

const cleanBatch = 500;
const maxPolls = 40;

/// All state of the Space map screen: which drive and folder is open, what has been ticked, and
/// moving the ticked items to the trash. The map, the list and the tray all listen to one
/// instance.
class SpaceController extends ChangeNotifier {
  SpaceController({
    required this.api,
    this.pollInterval = const Duration(milliseconds: 2500),
    this.initialShareId,
    this.initialPath = '',
  });

  final PocketNasApi api;
  final Duration pollInterval;
  final int? initialShareId;
  final String initialPath;

  SpacePhase phase = SpacePhase.loading;
  String problem = '';

  /// The last failure was "could not reach the NAS", not an answer from it.
  bool unreachable = false;

  List<PocketNasShare>? shares;
  int? shareId;
  String path = '';
  SpaceFolder? data;

  /// Bytes in each share's root, to say how much of the whole a folder is.
  final Map<int, int> rootTotals = {};

  SpaceSelection selection = const SpaceSelection.empty();
  SpaceSort sort = SpaceSort.size;

  /// The bubble or row the pointer or keyboard is on.
  String? hot;

  /// A bubble tapped on a touch screen, shown in the peek strip.
  SpaceItem? active;
  bool groupOpen = false;

  /// Bumped on every move to another folder, so the map starts its entrance again.
  int epoch = 0;
  SpaceArrive arrive = SpaceArrive.none;

  bool scanning = false;
  String notice = '';

  bool busy = false;
  String trayError = '';
  SpaceResult? result;

  int _request = 0;
  int _polls = 0;
  Timer? _timer;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  // ---- loading -------------------------------------------------------------

  String _message(Object err, String fallback) =>
      err is PocketNasApiException ? err.message : fallback;

  bool _isUnreachable(Object err) =>
      err is PocketNasApiException && err.statusCode == null;

  /// The folder on screen, once the data for it has arrived.
  SpaceFolder? get here {
    final d = data;
    return d != null && d.shareId == shareId && d.path == path ? d : null;
  }

  Future<void> init() async {
    phase = SpacePhase.loading;
    problem = '';
    unreachable = false;
    notifyListeners();
    try {
      final list = await api.listShares();
      if (_disposed) return;
      shares = list;
      if (list.isEmpty) {
        phase = SpacePhase.noDrives;
        notifyListeners();
        return;
      }
      final wanted = initialShareId == null
          ? null
          : list.where((s) => s.id == initialShareId).firstOrNull;
      final first =
          wanted ?? list.firstWhere((s) => s.online, orElse: () => list.first);
      shareId = first.id;
      path = wanted == null ? '' : initialPath;
      await load();
    } on PocketNasApiException catch (e) {
      if (_disposed) return;
      shares = const [];
      unreachable = _isUnreachable(e);
      problem = e.message;
      phase = SpacePhase.error;
      notifyListeners();
    }
  }

  /// Looks at the folder again. [silent] keeps what is on screen while it does.
  Future<void> load({bool silent = false}) async {
    final id = shareId;
    if (id == null) return;
    final asked = ++_request;
    if (!silent) {
      phase = SpacePhase.loading;
      problem = '';
      unreachable = false;
      _polls = 0;
      notifyListeners();
    }
    try {
      final folder = await api.spaceFolder(id, path: path);
      if (asked != _request || _disposed) return;
      data = folder;
      phase = SpacePhase.ready;
      unreachable = false;
      if (folder.path.isEmpty) rootTotals[folder.shareId] = folder.totalBytes;
      _announce(folder);
      notifyListeners();
      _schedulePoll();
    } on PocketNasApiException catch (e) {
      if (asked != _request || _disposed) return;
      if (!silent) {
        problem = _message(e, 'Could not read this folder.');
        unreachable = _isUnreachable(e);
        phase = SpacePhase.error;
        notifyListeners();
      }
    }
  }

  String _announced = '';
  void _announce(SpaceFolder folder) {
    final key = '${folder.shareId}:${folder.path}';
    if (key == _announced) return;
    _announced = key;
    final name =
        folder.path.isEmpty ? 'your files' : folder.path.split('/').last;
    notice =
        'Showing $name: ${_bytes(folder.totalBytes)} in ${folder.items.length} ${folder.items.length == 1 ? 'item' : 'items'}.';
  }

  static String _bytes(int b) => formatBytes(b);

  /// A drive that has never been scanned fills in by itself.
  void _schedulePoll() {
    _timer?.cancel();
    final d = data;
    if (d == null || d.indexed || phase != SpacePhase.ready) return;
    if (_polls >= maxPolls) return;
    _timer = Timer(pollInterval, () {
      _polls++;
      load(silent: true);
    });
  }

  // ---- moving around -------------------------------------------------------

  void goTo(String next, SpaceArrive direction) {
    arrive = direction;
    epoch++;
    path = next;
    hot = null;
    active = null;
    groupOpen = false;
    load();
  }

  void chooseShare(int id) {
    if (id == shareId) return;
    shareId = id;
    data = null;
    goTo('', SpaceArrive.none);
  }

  void retry() => data == null && shares == null ? init() : load();

  Future<void> scanAgain() async {
    scanning = true;
    problem = '';
    notifyListeners();
    try {
      await api.rescanIndex();
      _polls = 0;
      await load(silent: true);
    } on PocketNasApiException catch (e) {
      problem = _message(e, 'Could not scan your files.');
    } finally {
      if (!_disposed) {
        scanning = false;
        notifyListeners();
      }
    }
  }

  // ---- looking and ticking -------------------------------------------------

  void setHot(String? id) {
    if (hot == id) return;
    hot = id;
    notifyListeners();
  }

  void setActive(SpaceItem? item) {
    if (identical(active, item)) return;
    active = item;
    notifyListeners();
  }

  void setGroupOpen(bool open) {
    groupOpen = open;
    notifyListeners();
  }

  void setSort(SpaceSort next) {
    sort = next;
    notifyListeners();
  }

  void toggle(SpaceItem item) {
    final id = shareId;
    if (id == null) return;
    trayError = '';
    selection = selection.toggle(Picked.from(id, item));
    notifyListeners();
  }

  void removeKey(SpaceKey key) {
    selection = selection.remove(key);
    notifyListeners();
  }

  void clearSelection() {
    selection = const SpaceSelection.empty();
    notifyListeners();
  }

  /// Whether the item is ticked, covered by a ticked folder, or neither.
  SpaceTick tickOf(SpaceItem item) {
    final id = shareId;
    if (id == null) return SpaceTick.off;
    final picked = Picked.from(id, item);
    if (selection.contains(picked.key)) return SpaceTick.on;
    return selection.coveredBy(picked) != null
        ? SpaceTick.covered
        : SpaceTick.off;
  }

  String coveredName(SpaceItem item) {
    final id = shareId;
    if (id == null) return '';
    return selection.coveredBy(Picked.from(id, item))?.name ?? '';
  }

  /// Nothing can be moved from a drive that is read-only or offline.
  bool get readOnly {
    final d = here;
    return d != null && (d.readOnly || !d.online);
  }

  void setTrayError(String message) {
    trayError = message;
    notifyListeners();
  }

  // ---- the trash -----------------------------------------------------------

  Future<void> moveToTrash() async {
    final picked = selection.picked;
    if (picked.isEmpty) return;
    busy = true;
    trayError = '';
    notifyListeners();
    try {
      final failed = <CleanFailure>[];
      var trashed = 0;
      for (final batch in chunk(picked, cleanBatch)) {
        // A folder goes with everything inside it, which is what the confirmation says.
        final outcome = await api.cleanItems(
          [for (final p in batch) (shareId: p.shareId, path: p.path)],
          allowNonEmpty: {
            for (final p in batch)
              if (p.isDir) p.key
          },
        );
        trashed += outcome.trashed;
        failed.addAll(outcome.failed);
      }
      final failedKeys = {for (final f in failed) spaceKey(f.shareId, f.path)};
      final moved = [
        for (final p in picked)
          if (!failedKeys.contains(p.key)) p
      ];
      final freed = moved.fold<int>(0, (n, p) => n + p.bytes);
      selection = selection.without(moved.map((p) => p.key));
      final cur = data;
      if (cur != null) data = pruneFolder(cur, moved);
      for (final p in moved) {
        final t = rootTotals[p.shareId];
        if (t != null) {
          rootTotals[p.shareId] = t - p.bytes < 0 ? 0 : t - p.bytes;
        }
      }
      active = null;
      result = SpaceResult(
        trashed: trashed,
        freed: freed,
        failed: [
          for (final f in failed)
            SpaceFailure(f.path, f.path.split('/').last, reasonFor(f.error))
        ],
      );
      // The index catches up with the disk in a moment; look again once it has.
      if (trashed > 0) {
        unawaited(api
            .rescanIndex()
            .then((_) => load(silent: true))
            .catchError((Object _) {}));
      }
    } on PocketNasApiException catch (e) {
      trayError = _message(e, 'Could not move the items to the trash.');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void dismissResult() {
    result = null;
    notifyListeners();
  }
}

enum SpaceTick { off, on, covered }
