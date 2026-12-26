import '../../models/models.dart';

/// `"<share id>:<path>"`: one file or folder in one share.
typedef SpaceKey = String;

String spaceKey(int shareId, String path) => '$shareId:$path';

/// One ticked file or folder, with what it holds.
class Picked {
  const Picked({
    required this.key,
    required this.shareId,
    required this.path,
    required this.name,
    required this.isDir,
    required this.bytes,
    required this.files,
  });

  factory Picked.from(int shareId, SpaceItem item) => Picked(
        key: spaceKey(shareId, item.path),
        shareId: shareId,
        path: item.path,
        name: item.name,
        isDir: item.isDir,
        bytes: item.size,
        files: item.files,
      );

  final SpaceKey key;
  final int shareId;
  final String path;
  final String name;
  final bool isDir;
  final int bytes;
  final int files;
}

bool _inside(Picked child, Picked folder) =>
    child.shareId == folder.shareId && child.path.startsWith('${folder.path}/');

/// What has been ticked, in the order it was ticked. It survives moving between folders.
class SpaceSelection {
  const SpaceSelection._(this._items);
  const SpaceSelection.empty() : _items = const {};

  final Map<SpaceKey, Picked> _items;

  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;
  bool contains(SpaceKey key) => _items.containsKey(key);
  Iterable<Picked> get values => _items.values;
  List<Picked> get picked => _items.values.toList();

  /// The ticked folder that already takes this item along with it, if any.
  Picked? coveredBy(Picked item) {
    for (final other in _items.values) {
      if (other.key != item.key && other.isDir && _inside(item, other)) {
        return other;
      }
    }
    return null;
  }

  /// Ticks or unticks one item. A folder wins over what is inside it: ticking a folder drops
  /// anything inside it that was ticked, and an item inside a ticked folder cannot be ticked
  /// on its own (it already goes with the folder).
  SpaceSelection toggle(Picked item) {
    final next = Map<SpaceKey, Picked>.of(_items);
    if (next.containsKey(item.key)) {
      next.remove(item.key);
      return SpaceSelection._(next);
    }
    if (coveredBy(item) != null) return this;
    if (item.isDir) {
      for (final other in _items.values) {
        if (_inside(other, item)) next.remove(other.key);
      }
    }
    next[item.key] = item;
    return SpaceSelection._(next);
  }

  SpaceSelection remove(SpaceKey key) {
    if (!_items.containsKey(key)) return this;
    return SpaceSelection._(Map.of(_items)..remove(key));
  }

  /// Takes out items the server no longer has (after they moved to the trash).
  SpaceSelection without(Iterable<SpaceKey> keys) {
    final next = Map<SpaceKey, Picked>.of(_items);
    for (final k in keys) {
      next.remove(k);
    }
    return next.length == _items.length ? this : SpaceSelection._(next);
  }

  int get bytes => _items.values.fold(0, (n, p) => n + p.bytes);
  int get files => _items.values.fold(0, (n, p) => n + p.files);
  int get folderCount => _items.values.where((p) => p.isDir).length;
}

/// Splits a long list into runs no longer than [size], in order.
List<List<T>> chunk<T>(List<T> items, int size) => [
      for (var at = 0; at < items.length; at += size)
        items.sublist(at, at + size > items.length ? items.length : at + size),
    ];

/// What a folder looks like once [moved] items have gone to the trash. The file index trails
/// the disk by a little, so the screen shows this straight away instead of asking again.
SpaceFolder pruneFolder(SpaceFolder folder, List<Picked> moved) {
  final prefix = folder.path.isEmpty ? '' : '${folder.path}/';
  var items = folder.items;
  var other = folder.other;
  var bytes = 0;
  var files = 0;
  for (final m in moved) {
    if (m.shareId != folder.shareId || !m.path.startsWith(prefix)) continue;
    final rest = m.path.substring(prefix.length);
    final first = rest.split('/').first;
    final childPath = prefix + first;
    final listed = items.any((i) => i.path == childPath);
    int clamp(int n) => n < 0 ? 0 : n;
    if (rest == first) {
      if (listed) {
        items = items.where((i) => i.path != childPath).toList();
      } else {
        other = SpaceOther(
            items: clamp(other.items - 1),
            bytes: clamp(other.bytes - m.bytes),
            files: clamp(other.files - m.files));
      }
    } else if (listed) {
      items = [
        for (final i in items)
          i.path == childPath
              ? i.copyWith(
                  size: clamp(i.size - m.bytes),
                  files: clamp(i.files - m.files))
              : i
      ];
    } else {
      other = SpaceOther(
          items: other.items,
          bytes: clamp(other.bytes - m.bytes),
          files: clamp(other.files - m.files));
    }
    bytes += m.bytes;
    files += m.files;
  }
  if (bytes == 0 && files == 0 && identical(items, folder.items)) return folder;
  return folder.copyWith(
    items: items,
    other: other,
    truncated: other.items > 0,
    totalBytes: folder.totalBytes - bytes < 0 ? 0 : folder.totalBytes - bytes,
    totalFiles: folder.totalFiles - files < 0 ? 0 : folder.totalFiles - files,
  );
}
