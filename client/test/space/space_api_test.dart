import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/services/pocket_nas_api_error.dart';

import '../support/fakes.dart';
import '../support/space_fakes.dart';

void main() {
  group('SpaceFolder.fromJson', () {
    test('reads everything the server sends', () {
      final f = SpaceFolder.fromJson(sFolder(
          'Photos',
          [
            sItem('Photos/2019', 5 * gb,
                dir: true, files: 40, category: 'image'),
            sItem('Photos/a.jpg', 4 * mb, category: 'image'),
          ],
          truncated: true,
          other: {'items': 7, 'bytes': 1000, 'files': 9},
          readOnly: true,
          online: false));
      expect(f.shareId, 1);
      expect(f.shareName, 'Media');
      expect(f.path, 'Photos');
      expect(f.parent, '');
      expect(f.totalBytes, 5 * gb + 4 * mb + 1000);
      expect(f.items, hasLength(2));
      expect(f.items.first.isDir, isTrue);
      expect(f.items.first.files, 40);
      expect(f.items.last.name, 'a.jpg');
      expect(f.truncated, isTrue);
      expect(f.other.items, 7);
      expect(f.other.bytes, 1000);
      expect(f.other.files, 9);
      expect(f.readOnly, isTrue);
      expect(f.online, isFalse);
      expect(f.indexed, isTrue);
      expect(f.scannedAt, isNotNull);
    });

    test('the top of a drive has no parent', () {
      expect(SpaceFolder.fromJson(sFolder('', [])).parent, isNull);
    });

    test('is forgiving about fields that are missing', () {
      final f = SpaceFolder.fromJson({'share_id': 3});
      expect(f.shareName, '');
      expect(f.path, '');
      expect(f.items, isEmpty);
      expect(f.totalBytes, 0);
      expect(f.truncated, isFalse);
      expect(f.other.items, 0);
      expect(f.readOnly, isFalse);
      expect(f.online, isTrue);
      expect(f.indexed, isTrue);
      expect(f.scannedAt, isNull);
    });

    test(
        'an item without a category or a date still reads, and a file counts as one file',
        () {
      final i = SpaceItem.fromJson({'name': 'x', 'path': 'x', 'size': 5});
      expect(i.category, 'other');
      expect(i.modifiedAt, '');
      expect(i.files, 1);
      expect(i.isDir, isFalse);
    });

    test('sizes that arrive as doubles are accepted', () {
      final i = SpaceItem.fromJson(
          {'name': 'x', 'path': 'x', 'size': 5.0, 'files': 2.0});
      expect(i.size, 5);
      expect(i.files, 2);
    });

    test('copyWith changes only the size and the count', () {
      final i = SpaceItem.fromJson(
          sItem('Photos', 10, dir: true, files: 3, category: 'image'));
      final j = i.copyWith(size: 4, files: 1);
      expect(j.size, 4);
      expect(j.files, 1);
      expect(j.name, 'Photos');
      expect(j.category, 'image');
      expect(j.isDir, isTrue);
    });
  });

  group('api.spaceFolder', () {
    test('asks for the top of a share without a path', () async {
      final asked = <Map<String, dynamic>>[];
      final h = Harness({
        'GET /api/v1/housekeeping/space': (RequestOptions o) {
          asked.add(o.queryParameters);
          return FakeResponse(200, sFolder('', []));
        },
      });
      await h.api.spaceFolder(1);
      expect(asked.single, {'share_id': 1});
    });

    test('sends the path when there is one', () async {
      final asked = <Map<String, dynamic>>[];
      final h = Harness({
        'GET /api/v1/housekeeping/space': (RequestOptions o) {
          asked.add(o.queryParameters);
          return FakeResponse(200, sFolder('Photos/2019', []));
        },
      });
      final f = await h.api.spaceFolder(2, path: 'Photos/2019');
      expect(asked.single, {'share_id': 2, 'path': 'Photos/2019'});
      expect(f.parent, 'Photos');
    });

    test('turns a server error into the NAS message', () async {
      final h = Harness({
        'GET /api/v1/housekeeping/space': (_) =>
            const FakeResponse(404, {'error': 'folder not found'}),
      });
      expect(
        h.api.spaceFolder(1, path: 'nope'),
        throwsA(isA<PocketNasApiException>()
            .having((e) => e.statusCode, 'status', 404)
            .having((e) => e.message, 'message', 'folder not found')),
      );
    });
  });
}
