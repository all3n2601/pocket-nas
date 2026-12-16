import '../models/models.dart';

/// `"<share id>:<path>"`: one file or folder in one share.
String itemKey(int shareId, String path) => '$shareId:$path';

({int shareId, String path}) parseKey(String key) {
  final colon = key.indexOf(':');
  return (shareId: int.parse(key.substring(0, colon)), path: key.substring(colon + 1));
}

/// Every file in every group except the first, which the server lists newest.
Set<String> selectAllButNewest(List<DuplicateGroup> groups) => {
      for (final group in groups)
        for (final file in group.files.skip(1)) itemKey(file.shareId, file.path),
    };

/// Groups where every copy is ticked, so the owner would be left with none.
List<DuplicateGroup> groupsFullySelected(List<DuplicateGroup> groups, Set<String> selected) => [
      for (final group in groups)
        if (group.files.isNotEmpty && group.files.every((f) => selected.contains(itemKey(f.shareId, f.path)))) group,
    ];

int sumBytes(Map<String, int> sizes, Set<String> selected) => selected.fold(0, (sum, key) => sum + (sizes[key] ?? 0));

/// True when [key] is a path inside the folder [folder], in the same share.
bool isInside(String key, String folder) {
  final a = parseKey(key);
  final b = parseKey(folder);
  return a.shareId == b.shareId && a.path.startsWith('${b.path}/');
}

/// Drops items inside another selected folder: trashing the folder takes them along.
Set<String> withoutNested(Set<String> keys) => {
      for (final key in keys)
        if (!keys.any((other) => other != key && isInside(key, other))) key,
    };
