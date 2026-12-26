import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/screens/space/space_categories.dart';
import 'package:pocket_nas/screens/space/space_selection.dart';

SpaceItem it(String path, int size, {bool dir = false, int files = 1}) =>
    SpaceItem(
        name: path.split('/').last,
        path: path,
        isDir: dir,
        size: size,
        files: files,
        category: 'image',
        modifiedAt: '2026-01-01T00:00:00Z');

Picked pick(String path, int size, {bool dir = false, int files = 1}) =>
    Picked.from(1, it(path, size, dir: dir, files: files));

void main() {
  group('selection', () {
    test('toggles an item on and off and totals it', () {
      var s = const SpaceSelection.empty();
      s = s.toggle(pick('a.jpg', 100));
      expect(s.length, 1);
      expect(s.bytes, 100);
      s = s.toggle(pick('a.jpg', 100));
      expect(s.isEmpty, isTrue);
    });

    test('keeps the order things were ticked in', () {
      var s = const SpaceSelection.empty();
      for (final n in ['c', 'a', 'b']) {
        s = s.toggle(pick(n, 1));
      }
      expect(s.picked.map((p) => p.name), ['c', 'a', 'b']);
    });

    test('a folder wins: ticking it drops what was ticked inside it', () {
      var s = const SpaceSelection.empty();
      s = s
          .toggle(pick('P/a.jpg', 10))
          .toggle(pick('P/b.jpg', 20))
          .toggle(pick('Q/c.jpg', 5));
      s = s.toggle(pick('P', 30, dir: true, files: 2));
      expect(s.picked.map((p) => p.path), ['Q/c.jpg', 'P']);
      expect(s.bytes, 35);
    });

    test('an item inside a ticked folder cannot be ticked on its own', () {
      var s = const SpaceSelection.empty()
          .toggle(pick('P', 30, dir: true, files: 2));
      final inside = pick('P/a.jpg', 10);
      expect(s.coveredBy(inside)?.name, 'P');
      expect(identical(s.toggle(inside), s), isTrue);
    });

    test('a folder with a similar name does not cover its neighbour', () {
      final s =
          const SpaceSelection.empty().toggle(pick('Photo', 30, dir: true));
      expect(s.coveredBy(pick('Photos/a.jpg', 1)), isNull);
    });

    test('the same path in another share is a different item', () {
      final s = const SpaceSelection.empty()
          .toggle(Picked.from(1, it('P', 3, dir: true)));
      expect(s.coveredBy(Picked.from(2, it('P/a', 1))), isNull);
    });

    test('remove and without leave the rest alone', () {
      var s = const SpaceSelection.empty()
          .toggle(pick('a', 1))
          .toggle(pick('b', 2))
          .toggle(pick('c', 3));
      s = s.remove(spaceKey(1, 'b'));
      expect(s.picked.map((p) => p.name), ['a', 'c']);
      expect(identical(s.remove('9:zzz'), s), isTrue);
      s = s.without([spaceKey(1, 'a'), spaceKey(1, 'nope')]);
      expect(s.picked.map((p) => p.name), ['c']);
      expect(identical(s.without(const []), s), isTrue);
    });

    test('chunk splits in order', () {
      expect(chunk([1, 2, 3, 4, 5], 2), [
        [1, 2],
        [3, 4],
        [5]
      ]);
      expect(chunk(<int>[], 3), isEmpty);
    });
  });

  group('pruneFolder', () {
    SpaceFolder folder() => SpaceFolder(
          shareId: 1,
          shareName: 'Media',
          path: 'Photos',
          parent: '',
          totalBytes: 1000,
          totalFiles: 30,
          items: [
            it('Photos/2019', 600, dir: true, files: 20),
            it('Photos/cover.jpg', 300),
            it('Photos/note.txt', 100)
          ],
          truncated: false,
          other: const SpaceOther(),
          readOnly: false,
          online: true,
          indexed: true,
          scannedAt: null,
        );

    test('removes a trashed child and the totals shrink', () {
      final out = pruneFolder(folder(), [pick('Photos/cover.jpg', 300)]);
      expect(out.items.map((i) => i.name), ['2019', 'note.txt']);
      expect(out.totalBytes, 700);
      expect(out.totalFiles, 29);
    });

    test('shrinks a folder that something inside it left', () {
      final out = pruneFolder(folder(), [pick('Photos/2019/x.jpg', 100)]);
      final inner = out.items.firstWhere((i) => i.name == '2019');
      expect(inner.size, 500);
      expect(inner.files, 19);
      expect(out.totalBytes, 900);
    });

    test('ignores other shares and other folders', () {
      final f = folder();
      expect(
          identical(
              pruneFolder(f, [Picked.from(2, it('Photos/cover.jpg', 300))]), f),
          isTrue);
      expect(identical(pruneFolder(f, [pick('Videos/a.mov', 300)]), f), isTrue);
    });

    test('takes from the long tail when the child was not listed', () {
      final f = folder().copyWith(
          other: const SpaceOther(items: 3, bytes: 50, files: 3),
          truncated: true);
      final out = pruneFolder(f, [pick('Photos/tiny.jpg', 10)]);
      expect(out.other.items, 2);
      expect(out.other.bytes, 40);
      expect(out.truncated, isTrue);
    });

    test('never goes below zero', () {
      final out =
          pruneFolder(folder(), [pick('Photos/2019/x.jpg', 99999, files: 999)]);
      expect(out.items.firstWhere((i) => i.name == '2019').size, 0);
      expect(out.totalBytes, 0);
      expect(out.totalFiles, 0);
    });
  });

  group('categories and sorting', () {
    test('unknown categories read as other', () {
      expect(categoryNamed('hologram'), SpaceCategory.other);
      expect(categoryNamed('video'), SpaceCategory.video);
    });

    test('percent text never says 0% for a sliver', () {
      expect(percentText(1, 1000), 'under 1%');
      expect(percentText(0, 1000), '0%');
      expect(percentText(500, 1000), '50%');
      expect(percentText(5, 0), '0%');
    });

    test('sorts by size, name (numbers as numbers), newest and oldest', () {
      const a = SpaceItem(
          name: 'IMG 10',
          path: 'a',
          isDir: false,
          size: 5,
          files: 1,
          category: 'image',
          modifiedAt: '2026-01-03T00:00:00Z');
      const b = SpaceItem(
          name: 'img 2',
          path: 'b',
          isDir: false,
          size: 9,
          files: 1,
          category: 'image',
          modifiedAt: '2026-01-01T00:00:00Z');
      const c = SpaceItem(
          name: 'Zed',
          path: 'c',
          isDir: true,
          size: 7,
          files: 4,
          category: 'doc',
          modifiedAt: '2026-01-02T00:00:00Z');
      final all = [a, b, c];
      expect(
          sortItems(all, SpaceSort.size).map((i) => i.path), ['b', 'c', 'a']);
      expect(
          sortItems(all, SpaceSort.name).map((i) => i.path), ['b', 'a', 'c']);
      expect(
          sortItems(all, SpaceSort.newest).map((i) => i.path), ['a', 'c', 'b']);
      expect(
          sortItems(all, SpaceSort.oldest).map((i) => i.path), ['b', 'c', 'a']);
    });
  });
}
