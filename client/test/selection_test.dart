import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/services/selection.dart';

DuplicateGroup group(List<(int, String)> files) => DuplicateGroup(
      size: 100,
      wasted: 100 * (files.length - 1),
      files: [for (final (share, path) in files) DuplicateFile(shareId: share, shareName: 'Media', path: path, name: path, modifiedAt: '2026-01-01T00:00:00Z')],
    );

void main() {
  test('keys an item by share and path', () {
    expect(itemKey(1, 'a/b.txt'), '1:a/b.txt');
  });

  test('parses a key back, even when the path holds a colon', () {
    expect(parseKey('2:Docs/a:b.txt'), (shareId: 2, path: 'Docs/a:b.txt'));
  });

  test('selects every file but the first (newest) of each group', () {
    final groups = [
      group([(1, 'a'), (1, 'b')]),
      group([(1, 'c'), (2, 'd'), (1, 'e')]),
    ];
    expect(selectAllButNewest(groups), {'1:b', '2:d', '1:e'});
    expect(selectAllButNewest([]), isEmpty);
  });

  test('finds groups where every copy is selected', () {
    final groups = [
      group([(1, 'a'), (1, 'b')]),
      group([(1, 'c'), (1, 'd')]),
    ];
    expect(groupsFullySelected(groups, {'1:a', '1:b', '1:c'}), [groups[0]]);
    expect(groupsFullySelected(groups, {'1:b', '1:d'}), isEmpty);
  });

  test('the same path in another share is another file', () {
    final groups = [
      group([(1, 'a'), (2, 'a')]),
    ];
    expect(groupsFullySelected(groups, {'1:a'}), isEmpty);
  });

  test('adds up the sizes of the selected items', () {
    expect(sumBytes({'1:a': 10, '1:b': 20, '1:c': 40}, {'1:a', '1:c', '9:missing'}), 50);
  });

  test('knows when an item sits inside a folder in the same share', () {
    expect(isInside('1:__MACOSX/._a', '1:__MACOSX'), isTrue);
    expect(isInside('1:a/b/c', '1:a'), isTrue);
    expect(isInside('1:__MACOSX', '1:__MACOSX'), isFalse);
    expect(isInside('1:ab/c', '1:a'), isFalse);
    expect(isInside('2:a/b', '1:a'), isFalse);
  });

  test('drops items inside another selected folder', () {
    expect(withoutNested({'1:__MACOSX', '1:__MACOSX/._a', '1:other.txt', '2:__MACOSX/._b'}), {'1:__MACOSX', '1:other.txt', '2:__MACOSX/._b'});
    expect(withoutNested({'1:a', '1:ab/c'}), {'1:a', '1:ab/c'});
  });
}
