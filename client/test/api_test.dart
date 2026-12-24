import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/services/pocket_nas_api_error.dart';

import 'support/fakes.dart';

void main() {
  streamingTests();
  searchTests();
  housekeepingTests();
  group('lockoutMessage', () {
    test('matches the web wording', () {
      expect(lockoutMessage(0), 'Too many attempts. Try again in a minute.');
      expect(lockoutMessage(30), 'Too many attempts. Try again in a minute.');
      expect(lockoutMessage(60), 'Too many attempts. Try again in a minute.');
      expect(lockoutMessage(61), 'Too many attempts. Try again in 2 minutes.');
      expect(lockoutMessage(600), 'Too many attempts. Try again in 10 minutes.');
      expect(lockoutMessage(900), 'Too many attempts. Try again in 15 minutes.');
    });
  });

  group('PocketNasApiException', () {
    test('keeps the retry delay of a 429', () async {
      final h = Harness({
        'POST /api/v1/login': json({'error': 'too many attempts', 'retry_after_seconds': 600}, 429),
      });
      final error = await h.api.login('ada', 'x').then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<PocketNasApiException>());
      expect((error as PocketNasApiException).statusCode, 429);
      expect(error.retryAfterSeconds, 600);
    });

    test('has no retry delay otherwise', () async {
      final h = Harness({'POST /api/v1/login': json({'error': 'invalid credentials'}, 401)});
      final error = await h.api.login('ada', 'x').then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).retryAfterSeconds, isNull);
    });
  });

  group('login', () {
    test('sends the device name when given', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/login': (RequestOptions o) {
          body = o.data;
          return const FakeResponse(200, {'token': 't', 'user': {'id': 1, 'username': 'ada'}});
        },
      });
      await h.api.login('ada', 'pw', deviceName: 'My Pixel');
      expect(body, {'username': 'ada', 'password': 'pw', 'device_name': 'My Pixel'});
    });

    test('omits a blank device name', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/login': (RequestOptions o) {
          body = o.data;
          return const FakeResponse(200, {'token': 't', 'user': {'id': 1, 'username': 'ada'}});
        },
      });
      await h.api.login('ada', 'pw', deviceName: '  ');
      expect(body, {'username': 'ada', 'password': 'pw'});
    });
  });

  group('sessions', () {
    test('lists sessions', () async {
      final h = Harness({
        'GET /api/v1/sessions': json({
          'sessions': [
            {'id': 's1', 'device_name': 'Pixel 8', 'ip': '10.0.0.2', 'created_at': '2026-05-01T10:00:00Z', 'last_seen_at': '2026-05-02T10:00:00Z', 'current': true},
          ],
        }),
      });
      final sessions = await h.api.listSessions();
      expect(sessions, hasLength(1));
      expect(sessions.first.id, 's1');
      expect(sessions.first.deviceName, 'Pixel 8');
      expect(sessions.first.ip, '10.0.0.2');
      expect(sessions.first.current, isTrue);
      expect(sessions.first.lastSeenAt, '2026-05-02T10:00:00Z');
    });

    test('revokes one session and others', () async {
      final h = Harness({
        'DELETE /api/v1/sessions/s2': (_) => const FakeResponse(204),
        'POST /api/v1/sessions/revoke-others': json({'revoked': 3}),
      });
      await h.api.revokeSession('s2');
      expect(await h.api.revokeOtherSessions(), 3);
      expect(h.adapter.requests, ['DELETE /api/v1/sessions/s2', 'POST /api/v1/sessions/revoke-others']);
    });

    test('lists backup devices', () async {
      final h = Harness({
        'GET /api/v1/backup/devices': json({
          'devices': [
            {'device_id': 'p1', 'device_name': 'Pixel', 'photos': 2, 'bytes': 20, 'last_backup_at': '2026-05-02T12:00:00Z'},
          ],
        }),
      });
      final devices = await h.api.listBackupDevices();
      expect(devices.single.deviceName, 'Pixel');
      expect(devices.single.photos, 2);
      expect(devices.single.bytes, 20);
    });
  });

  group('trash', () {
    final item = {
      'id': 't1', 'share_id': 1, 'share_name': 'Media', 'name': 'a.txt', 'original_path': 'docs/a.txt',
      'is_dir': false, 'size': 5, 'deleted_at': '2026-05-01T12:00:00Z', 'expires_at': '2026-05-31T12:00:00Z',
    };

    test('lists the trash', () async {
      final h = Harness({'GET /api/v1/trash': json({'retention_days': 30, 'items': [item]})});
      final trash = await h.api.listTrash();
      expect(trash.retentionDays, 30);
      expect(trash.items.single.name, 'a.txt');
      expect(trash.items.single.originalPath, 'docs/a.txt');
      expect(trash.items.single.shareName, 'Media');
      expect(trash.items.single.isDir, isFalse);
      expect(trash.items.single.size, 5);
      expect(trash.items.single.expiresAt, '2026-05-31T12:00:00Z');
    });

    test('restores, deletes one, and empties', () async {
      final h = Harness({
        'POST /api/v1/trash/t1/restore': json({'path': 'docs/a (2).txt'}),
        'DELETE /api/v1/trash/t1': (_) => const FakeResponse(204),
        'DELETE /api/v1/trash': json({'deleted': 4}),
      });
      expect(await h.api.restoreTrash('t1'), 'docs/a (2).txt');
      await h.api.deleteTrashItem('t1');
      expect(await h.api.emptyTrash(), 4);
    });
  });
}

void streamingTests() {
  group('streaming', () {
    test('streamUri carries the path and the inline flag', () {
      final h = Harness({});
      final uri = h.api.streamUri(3, 'Trips/clip.mp4');
      expect(uri.path, '/api/v1/shares/3/download');
      expect(uri.queryParameters, {'path': 'Trips/clip.mp4', 'inline': 'true'});
    });

    test('streamHeaders sends the bearer token', () {
      expect(Harness({}).api.streamHeaders, {'Authorization': 'Bearer tok'});
    });

    test('streamHeaders is empty without a token', () {
      final h = Harness({});
      expect(h.apiFor('http://pocket-nas.test').streamHeaders, isEmpty);
    });

    test('convertedStreamUri points at the stream route with just the path', () {
      final uri = Harness({}).api.convertedStreamUri(3, 'Movies/film mkv');
      expect(uri.path, '/api/v1/shares/3/stream');
      expect(uri.queryParameters, {'path': 'Movies/film mkv'});
    });

    test('capabilities parses the video transcoding flag', () async {
      final h = Harness({
        'GET /api/v1/system/capabilities': json({'video_transcoding': true}),
      });
      final caps = await h.api.capabilities();
      expect(caps.videoTranscoding, isTrue);
    });

    test('capabilities defaults to false when the field is missing', () async {
      final h = Harness({'GET /api/v1/system/capabilities': json({})});
      expect((await h.api.capabilities()).videoTranscoding, isFalse);
    });

    test('capabilities errors become PocketNasApiException', () async {
      final h = Harness({'GET /api/v1/system/capabilities': json({'error': 'nope'}, 500)});
      final error = await h.api.capabilities().then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).message, 'nope');
    });
  });
}

Map<String, Object?> hitJson(String name, {String path = '', bool dir = false, String? snippet, int shareId = 1}) => {
      'share_id': shareId,
      'share_name': 'Media',
      'path': path.isEmpty ? name : path,
      'name': name,
      'is_dir': dir,
      'size': 2048,
      'modified_at': '2026-03-05T10:00:00Z',
      'kind': dir ? 'folder' : 'doc',
      'snippet': snippet,
    };

void searchTests() {
  group('search', () {
    test('sends only the filters that are set', () async {
      Map<String, dynamic>? seen;
      final h = Harness({
        'GET /api/v1/search': (RequestOptions o) {
          seen = o.queryParameters;
          return const FakeResponse(200, {'results': [], 'has_more': false});
        },
      });
      await h.api.search(q: 'budg', type: 'image', after: '2026-12-09', shareId: 2, offset: 50);
      expect(seen, {'q': 'budg', 'type': 'image', 'after': '2026-12-09', 'share_id': 2, 'offset': 50});
      await h.api.search();
      expect(seen, isEmpty);
    });

    test('parses results and has_more', () async {
      final h = Harness({
        'GET /api/v1/search': json({
          'results': [hitJson('ideas.md', path: 'Notes/ideas.md', snippet: 'the \u0002budget\u0003')],
          'has_more': true,
        }),
      });
      final page = await h.api.search(q: 'budget');
      expect(page.hasMore, isTrue);
      final r = page.results.single;
      expect((r.shareId, r.shareName, r.path, r.name, r.isDir, r.size, r.kind), (1, 'Media', 'Notes/ideas.md', 'ideas.md', false, 2048, 'doc'));
      expect(r.snippet, 'the \u0002budget\u0003');
      expect(r.parentPath, 'Notes');
    });

    test('a null snippet stays null and a top-level file has no parent', () async {
      final h = Harness({'GET /api/v1/search': json({'results': [hitJson('a.txt')], 'has_more': false})});
      final r = (await h.api.search()).results.single;
      expect(r.snippet, isNull);
      expect(r.parentPath, '');
    });

    test('search errors become PocketNasApiException', () async {
      final h = Harness({'GET /api/v1/search': json({'error': 'invalid date'}, 400)});
      final error = await h.api.search(after: 'x').then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).message, 'invalid date');
    });

    test('indexStatus and rescanIndex parse the status', () async {
      final h = Harness({
        'GET /api/v1/index/status': json({'files': 12, 'scanned_at': '2026-12-16T10:00:00Z', 'scanning': false}),
        'POST /api/v1/index/rescan': json({'files': 15, 'scanned_at': null, 'scanning': false}),
      });
      final a = await h.api.indexStatus();
      expect((a.files, a.scannedAt, a.scanning), (12, '2026-12-16T10:00:00Z', false));
      final b = await h.api.rescanIndex();
      expect((b.files, b.scannedAt), (15, null));
      expect(h.adapter.requests, contains('POST /api/v1/index/rescan'));
    });
  });
}

void housekeepingTests() {
  group('housekeeping', () {
    test('storageSummary parses totals, kinds and folders', () async {
      final h = Harness({
        'GET /api/v1/housekeeping/summary': json({
          'files': 8,
          'bytes': 5441,
          'by_kind': [{'kind': 'video', 'files': 1, 'bytes': 5000}],
          'shares': [
            {
              'share_id': 1,
              'share_name': 'Media',
              'files': 8,
              'bytes': 5441,
              'folders': [{'name': 'Photos', 'files': 1, 'bytes': 300}],
            },
          ],
        }),
      });
      final s = await h.api.storageSummary();
      expect((s.files, s.bytes), (8, 5441));
      expect((s.byKind.single.kind, s.byKind.single.bytes), ('video', 5000));
      expect((s.shares.single.shareName, s.shares.single.folders.single.name, s.shares.single.folders.single.files), ('Media', 'Photos', 1));
    });

    test('junk parses groups and items', () async {
      final h = Harness({
        'GET /api/v1/housekeeping/junk': json({
          'groups': [
            {
              'id': 'os-junk',
              'label': 'System clutter',
              'description': 'Hidden files.',
              'items': [{'share_id': 1, 'share_name': 'Media', 'path': '.DS_Store', 'name': '.DS_Store', 'is_dir': false, 'size': 7}],
              'total_bytes': 7,
              'truncated': true,
            },
          ],
        }),
      });
      final groups = await h.api.junk();
      expect((groups.single.id, groups.single.label, groups.single.totalBytes, groups.single.truncated), ('os-junk', 'System clutter', 7, true));
      expect((groups.single.items.single.path, groups.single.items.single.isDir, groups.single.items.single.size), ('.DS_Store', false, 7));
    });

    test('duplicates parses the report', () async {
      final h = Harness({
        'GET /api/v1/housekeeping/duplicates': json({
          'scanning': true,
          'done': 3,
          'total': 10,
          'scanned_at': null,
          'wasted_bytes': 2048,
          'groups': [
            {
              'size': 2048,
              'wasted': 2048,
              'files': [
                {'share_id': 1, 'share_name': 'Media', 'path': 'a/new.bin', 'name': 'new.bin', 'modified_at': '2026-05-01T00:00:00Z'},
                {'share_id': 1, 'share_name': 'Media', 'path': 'b/old.bin', 'name': 'old.bin', 'modified_at': '2026-03-01T00:00:00Z'},
              ],
            },
          ],
        }),
      });
      final r = await h.api.duplicates();
      expect((r.scanning, r.done, r.total, r.scannedAt, r.wastedBytes), (true, 3, 10, null, 2048));
      expect((r.groups.single.size, r.groups.single.wasted, r.groups.single.files.length, r.groups.single.files.first.name), (2048, 2048, 2, 'new.bin'));
    });

    test('startDuplicateScan posts', () async {
      final h = Harness({'POST /api/v1/housekeeping/duplicates/scan': json({'scanning': true}, 202)});
      await h.api.startDuplicateScan();
      expect(h.adapter.requests, contains('POST /api/v1/housekeeping/duplicates/scan'));
    });

    test('cleanItems sends the items and parses the result', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/housekeeping/clean': (RequestOptions o) {
          body = o.data;
          return const FakeResponse(200, {
            'trashed': 1,
            'failed': [{'share_id': 1, 'path': 'x', 'error': 'not found'}],
          });
        },
      });
      final r = await h.api.cleanItems([(shareId: 1, path: 'a.jpg'), (shareId: 2, path: 'x')]);
      expect(body, {
        'items': [
          {'share_id': 1, 'path': 'a.jpg'},
          {'share_id': 2, 'path': 'x'},
        ],
      });
      expect((r.trashed, r.failed.single.path, r.failed.single.error, r.failed.single.shareId), (1, 'x', 'not found', 1));
    });

    test('search can sort, set a minimum size and a before date', () async {
      Map<String, dynamic>? seen;
      final h = Harness({
        'GET /api/v1/search': (RequestOptions o) {
          seen = o.queryParameters;
          return const FakeResponse(200, {'results': [], 'has_more': false});
        },
      });
      await h.api.search(sort: 'size', minSize: 1000, before: '2025-01-01');
      expect(seen, {'sort': 'size', 'min_size': 1000, 'before': '2025-01-01'});
      await h.api.search(sort: 'modified');
      expect(seen, isEmpty, reason: 'the default sort is not sent');
    });

    test('cleanItems can allow a non-empty folder for chosen items only', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/housekeeping/clean': (RequestOptions o) {
          body = o.data;
          return const FakeResponse(200, {'trashed': 2, 'failed': []});
        },
      });
      await h.api.cleanItems([(shareId: 1, path: '__MACOSX'), (shareId: 1, path: 'a.jpg')], allowNonEmpty: {'1:__MACOSX'});
      expect(body, {
        'items': [
          {'share_id': 1, 'path': '__MACOSX', 'allow_non_empty': true},
          {'share_id': 1, 'path': 'a.jpg'},
        ],
      });
    });

    test('a failed clean becomes PocketNasApiException', () async {
      final h = Harness({'POST /api/v1/housekeeping/clean': json({'error': 'send between 1 and 500 items'}, 400)});
      final error = await h.api.cleanItems([]).then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).message, 'send between 1 and 500 items');
    });
  });
}
