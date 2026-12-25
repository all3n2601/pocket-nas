import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/services/pocket_nas_api_error.dart';

import 'support/fakes.dart';

void main() {
  streamingTests();
  connectAndAiTests();
  searchTests();
  housekeepingTests();
  bulkTests();
  organizeTests();
  shareLinkTests();
  usersActivityTests();
  collectionTests();
  tunnelTests();
  group('lockoutMessage', () {
    test('matches the web wording', () {
      expect(lockoutMessage(0), 'Too many attempts. Try again in a minute.');
      expect(lockoutMessage(30), 'Too many attempts. Try again in a minute.');
      expect(lockoutMessage(60), 'Too many attempts. Try again in a minute.');
      expect(lockoutMessage(61), 'Too many attempts. Try again in 2 minutes.');
      expect(
          lockoutMessage(600), 'Too many attempts. Try again in 10 minutes.');
      expect(
          lockoutMessage(900), 'Too many attempts. Try again in 15 minutes.');
    });
  });

  group('PocketNasApiException', () {
    test('keeps the retry delay of a 429', () async {
      final h = Harness({
        'POST /api/v1/login': json(
            {'error': 'too many attempts', 'retry_after_seconds': 600}, 429),
      });
      final error = await h.api
          .login('ada', 'x')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<PocketNasApiException>());
      expect((error as PocketNasApiException).statusCode, 429);
      expect(error.retryAfterSeconds, 600);
    });

    test('has no retry delay otherwise', () async {
      final h = Harness({
        'POST /api/v1/login': json({'error': 'invalid credentials'}, 401)
      });
      final error = await h.api
          .login('ada', 'x')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).retryAfterSeconds, isNull);
    });
  });

  group('login', () {
    test('sends the device name when given', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/login': (RequestOptions o) {
          body = o.data;
          return const FakeResponse(200, {
            'token': 't',
            'user': {'id': 1, 'username': 'ada'}
          });
        },
      });
      await h.api.login('ada', 'pw', deviceName: 'My Pixel');
      expect(body,
          {'username': 'ada', 'password': 'pw', 'device_name': 'My Pixel'});
    });

    test('omits a blank device name', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/login': (RequestOptions o) {
          body = o.data;
          return const FakeResponse(200, {
            'token': 't',
            'user': {'id': 1, 'username': 'ada'}
          });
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
            {
              'id': 's1',
              'device_name': 'Pixel 8',
              'ip': '10.0.0.2',
              'created_at': '2026-05-01T10:00:00Z',
              'last_seen_at': '2026-05-02T10:00:00Z',
              'current': true
            },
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
      expect(h.adapter.requests, [
        'DELETE /api/v1/sessions/s2',
        'POST /api/v1/sessions/revoke-others'
      ]);
    });

    test('lists backup devices', () async {
      final h = Harness({
        'GET /api/v1/backup/devices': json({
          'devices': [
            {
              'device_id': 'p1',
              'device_name': 'Pixel',
              'photos': 2,
              'bytes': 20,
              'last_backup_at': '2026-05-02T12:00:00Z'
            },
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
      'id': 't1',
      'share_id': 1,
      'share_name': 'Media',
      'name': 'a.txt',
      'original_path': 'docs/a.txt',
      'is_dir': false,
      'size': 5,
      'deleted_at': '2026-05-01T12:00:00Z',
      'expires_at': '2026-05-31T12:00:00Z',
    };

    test('lists the trash', () async {
      final h = Harness({
        'GET /api/v1/trash': json({
          'retention_days': 30,
          'items': [item]
        })
      });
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

  group('health and versions', () {
    test('gets system health', () async {
      final h = Harness({
        'GET /api/v1/system/health': json({
          'status': 'warning',
          'alerts': [
            {
              'level': 'warning',
              'kind': 'disk_space',
              'title': 'Disk is 85% full',
              'detail': '10 GB left'
            }
          ],
          'summary': {
            'disks_total': 2,
            'disks_online': 1,
            'shares_total': 3,
            'shares_online': 2,
            'trash_items': 4,
            'trash_bytes': 100,
            'version_snapshots': 7,
          }
        }),
      });
      final report = await h.api.systemHealth();
      expect(report.status, 'warning');
      expect(report.alerts.single.title, 'Disk is 85% full');
      expect(report.summary.disksOnline, 1);
      expect(report.summary.versionSnapshots, 7);
    });

    test('lists, creates, and restores versions', () async {
      Object? createBody;
      final h = Harness({
        'GET /api/v1/versions': (RequestOptions o) {
          expect(o.queryParameters['share_id'], 1);
          expect(o.queryParameters['path'], 'docs/a.txt');
          return const FakeResponse(200, {
            'versions': [
              {
                'id': 'v1',
                'share_id': 1,
                'path': 'docs/a.txt',
                'size': 12,
                'note': 'manual',
                'created_at': '2026-05-01T12:00:00Z'
              }
            ]
          });
        },
        'POST /api/v1/versions': (RequestOptions o) {
          createBody = o.data;
          return const FakeResponse(200, {
            'id': 'v2',
            'share_id': 1,
            'path': 'docs/a.txt',
            'size': 12,
            'note': 'before edit',
            'created_at': '2026-05-02T12:00:00Z'
          });
        },
        'POST /api/v1/versions/v1/restore':
            json({'ok': true, 'path': 'docs/a.txt'}),
      });
      final versions = await h.api.listVersions(1, 'docs/a.txt');
      expect(versions.single.id, 'v1');
      expect(versions.single.note, 'manual');

      final created =
          await h.api.createVersion(1, 'docs/a.txt', note: 'before edit');
      expect(created.id, 'v2');
      expect(createBody,
          {'share_id': 1, 'path': 'docs/a.txt', 'note': 'before edit'});

      await h.api.restoreVersion('v1');
      expect(h.adapter.requests, contains('POST /api/v1/versions/v1/restore'));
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

    test('convertedStreamUri points at the stream route with just the path',
        () {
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
      final h = Harness({
        'GET /api/v1/system/capabilities': json({'error': 'nope'}, 500)
      });
      final error = await h.api
          .capabilities()
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).message, 'nope');
    });
  });
}

Map<String, Object?> hitJson(String name,
        {String path = '',
        bool dir = false,
        String? snippet,
        int shareId = 1}) =>
    {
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
      await h.api.search(
          q: 'budg',
          type: 'image',
          after: '2026-12-09',
          shareId: 2,
          offset: 50);
      expect(seen, {
        'q': 'budg',
        'type': 'image',
        'after': '2026-12-09',
        'share_id': 2,
        'offset': 50
      });
      await h.api.search();
      expect(seen, isEmpty);
    });

    test('parses results and has_more', () async {
      final h = Harness({
        'GET /api/v1/search': json({
          'results': [
            hitJson('ideas.md',
                path: 'Notes/ideas.md', snippet: 'the \u0002budget\u0003')
          ],
          'has_more': true,
        }),
      });
      final page = await h.api.search(q: 'budget');
      expect(page.hasMore, isTrue);
      final r = page.results.single;
      expect((r.shareId, r.shareName, r.path, r.name, r.isDir, r.size, r.kind),
          (1, 'Media', 'Notes/ideas.md', 'ideas.md', false, 2048, 'doc'));
      expect(r.snippet, 'the \u0002budget\u0003');
      expect(r.parentPath, 'Notes');
    });

    test('a null snippet stays null and a top-level file has no parent',
        () async {
      final h = Harness({
        'GET /api/v1/search': json({
          'results': [hitJson('a.txt')],
          'has_more': false
        })
      });
      final r = (await h.api.search()).results.single;
      expect(r.snippet, isNull);
      expect(r.parentPath, '');
    });

    test('search errors become PocketNasApiException', () async {
      final h = Harness({
        'GET /api/v1/search': json({'error': 'invalid date'}, 400)
      });
      final error = await h.api
          .search(after: 'x')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).message, 'invalid date');
    });

    test('indexStatus and rescanIndex parse the status', () async {
      final h = Harness({
        'GET /api/v1/index/status': json({
          'files': 12,
          'scanned_at': '2026-12-16T10:00:00Z',
          'scanning': false
        }),
        'POST /api/v1/index/rescan':
            json({'files': 15, 'scanned_at': null, 'scanning': false}),
      });
      final a = await h.api.indexStatus();
      expect((a.files, a.scannedAt, a.scanning),
          (12, '2026-12-16T10:00:00Z', false));
      final b = await h.api.rescanIndex();
      expect((b.files, b.scannedAt), (15, null));
      expect(h.adapter.requests, contains('POST /api/v1/index/rescan'));
    });
  });
}

void bulkTests() {
  group('bulk and zip', () {
    test('bulkDelete sends paths and parses failures', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/shares/2/bulk-delete': (RequestOptions o) {
          body = o.data;
          return const FakeResponse(200, {
            'trashed': 1,
            'failed': [
              {'path': 'b.txt', 'error': 'share is read-only'},
            ],
          });
        },
      });
      final result = await h.api.bulkDelete(2, ['a.txt', 'b.txt']);
      expect(body, {
        'paths': ['a.txt', 'b.txt']
      });
      expect((
        result.trashed,
        result.failed.single.path,
        result.failed.single.error
      ), (
        1,
        'b.txt',
        'share is read-only'
      ));
    });

    test('bulk move and copy send dest_share_id and dest_dir', () async {
      final bodies = <Object?>[];
      FakeResponse ok(RequestOptions o) {
        bodies.add(o.data);
        return const FakeResponse(200, {
          'succeeded': [
            {'from': 'a.txt', 'to': 'Dest/a.txt'},
          ],
          'failed': <Object>[],
        });
      }

      final h = Harness({
        'POST /api/v1/shares/1/move': ok,
        'POST /api/v1/shares/1/copy': ok,
      });
      final moved =
          await h.api.bulkMove(1, ['a.txt'], destShareId: 2, destDir: 'Dest');
      final copied =
          await h.api.bulkCopy(1, ['a.txt'], destShareId: 2, destDir: 'Dest');
      expect(bodies, [
        {
          'paths': ['a.txt'],
          'dest_share_id': 2,
          'dest_dir': 'Dest'
        },
        {
          'paths': ['a.txt'],
          'dest_share_id': 2,
          'dest_dir': 'Dest'
        },
      ]);
      expect((moved.succeeded.single.from, moved.succeeded.single.to),
          ('a.txt', 'Dest/a.txt'));
      expect(moved.failed, isEmpty);
      expect(copied.succeeded.single.to, 'Dest/a.txt');
    });

    test('zipPayload posts paths and name and returns bytes', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/shares/1/zip': (o) {
          body = o.data;
          return const FakeResponse(200, [80, 75, 3, 4]);
        },
      });
      final bytes = await h.api
          .zipPayload(shareId: 1, paths: ['a.txt', 'Docs'], name: 'Media');
      expect(body, {
        'paths': ['a.txt', 'Docs'],
        'name': 'Media'
      });
      expect(bytes, [80, 75, 3, 4]);
    });

    test('downloadZip writes the archive to disk', () async {
      final dir = await Directory.systemTemp.createTemp('pocket-nas-zip-test');
      addTearDown(() => dir.delete(recursive: true));
      final h = Harness({
        'POST /api/v1/shares/1/zip': (_) => const FakeResponse(200, [1, 2, 3]),
      });
      final path = '${dir.path}/out.zip';
      await h.api.downloadZip(shareId: 1, paths: ['Docs'], savePath: path);
      expect(await File(path).readAsBytes(), [1, 2, 3]);
    });

    test('a zip error body becomes its server message', () async {
      final h = Harness({
        'POST /api/v1/shares/1/zip':
            json({'error': 'selection exceeds 1 GB zip limit'}, 400),
      });
      final error = await h.api
          .zipPayload(shareId: 1, paths: ['big.iso']).then<Object?>((_) => null,
              onError: (Object e) => e);
      expect((error as PocketNasApiException).message,
          'selection exceeds 1 GB zip limit');
    });
  });
}

void shareLinkTests() {
  group('share links', () {
    Map<String, Object?> linkJson(
            {String token = 'tok1', String mode = 'download'}) =>
        {
          'token': token,
          'share_id': 1,
          'share_name': 'Media',
          'path': 'Docs/a.txt',
          'mode': mode,
          'has_password': true,
          'expires_at': '2026-03-07T10:00:00Z',
          'downloads': 2,
          'created_at': '2026-03-06T10:00:00Z',
        };

    test('listShareLinks parses link fields and target', () async {
      final h = Harness({
        'GET /api/v1/share-links': json({
          'links': [linkJson()]
        }),
      });
      final links = await h.api.listShareLinks();
      final link = links.single;
      expect((link.token, link.shareId, link.shareName, link.path, link.mode),
          ('tok1', 1, 'Media', 'Docs/a.txt', 'download'));
      expect((link.hasPassword, link.expiresAt, link.downloads, link.createdAt),
          (true, '2026-03-07T10:00:00Z', 2, '2026-03-06T10:00:00Z'));
      expect(link.target, 'Media/Docs/a.txt');
      expect(link.isUpload, isFalse);
    });

    test('createShareLink sends mode, password and expiry only when provided',
        () async {
      final bodies = <Object?>[];
      final h = Harness({
        'POST /api/v1/share-links': (o) {
          bodies.add(o.data);
          return FakeResponse(201, linkJson());
        },
      });
      final created = await h.api.createShareLink(
          shareId: 1,
          path: 'Docs/a.txt',
          password: ' secret ',
          expiresInHours: 24);
      await h.api.createShareLink(
          shareId: 1, path: 'Docs', mode: 'upload', password: '   ');
      expect(
          () => h.api
              .createShareLink(shareId: 1, path: 'Docs', expiresInHours: 0),
          throwsArgumentError);
      expect(
          () => h.api
              .createShareLink(shareId: 1, path: 'Docs', expiresInHours: -3),
          throwsArgumentError);
      expect(bodies, [
        {
          'share_id': 1,
          'path': 'Docs/a.txt',
          'mode': 'download',
          'password': 'secret',
          'expires_in_hours': 24
        },
        {'share_id': 1, 'path': 'Docs', 'mode': 'upload'},
      ]);
      expect(created.token, 'tok1');
    });

    test(
        'deleteShareLink calls the token path and publicLinkUrl points at the mode route',
        () async {
      final h = Harness({
        'DELETE /api/v1/share-links/tok1': json({'ok': true}),
      });
      await h.api.deleteShareLink('tok1');
      expect(h.adapter.requests, contains('DELETE /api/v1/share-links/tok1'));
      const download = ShareLink(
        token: 'tok1',
        shareId: 1,
        shareName: 'Media',
        path: 'a.txt',
        mode: 'download',
        hasPassword: false,
        expiresAt: null,
        downloads: 0,
        createdAt: '',
      );
      const upload = ShareLink(
        token: 'tok2',
        shareId: 1,
        shareName: 'Media',
        path: '',
        mode: 'upload',
        hasPassword: false,
        expiresAt: null,
        downloads: 0,
        createdAt: '',
      );
      expect(h.api.publicLinkUrl(download),
          'http://pocket-nas.test/api/v1/public/links/tok1/download');
      expect(h.api.publicLinkUrl(upload),
          'http://pocket-nas.test/api/v1/public/links/tok2/upload');
      expect(upload.target, 'Media/(root)');
    });
  });
}

void usersActivityTests() {
  group('users and activity', () {
    test('listUsers parses accounts', () async {
      final h = Harness({
        'GET /api/v1/users': json({
          'users': [
            {
              'id': 1,
              'username': 'ada',
              'role': 'owner',
              'created_at': '2026-03-06T10:00:00Z',
            },
            {
              'id': 2,
              'username': 'sam',
              'role': 'member',
              'created_at': '2026-03-07T10:00:00Z',
            },
          ],
        }),
      });
      final users = await h.api.listUsers();
      expect(users, hasLength(2));
      final ada = users.first;
      expect((ada.id, ada.username, ada.role, ada.createdAt),
          (1, 'ada', 'owner', '2026-03-06T10:00:00Z'));
      expect(users[1].role, 'member');
    });

    test('createUser posts username, password and role', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/users': (o) {
          body = o.data;
          return const FakeResponse(201, {
            'id': 3,
            'username': 'lee',
            'role': 'admin',
            'created_at': '2026-03-08T10:00:00Z',
          });
        },
      });
      final created =
          await h.api.createUser('lee', 'longenough', role: 'admin');
      expect(
          body, {'username': 'lee', 'password': 'longenough', 'role': 'admin'});
      expect((created.id, created.username, created.role), (3, 'lee', 'admin'));
    });

    test('createUser defaults to the member role', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/users': (o) {
          body = o.data;
          return const FakeResponse(201, {
            'id': 4,
            'username': 'lee',
            'role': 'member',
            'created_at': '2026-03-08T10:00:00Z',
          });
        },
      });
      await h.api.createUser('lee', 'longenough');
      expect(body,
          {'username': 'lee', 'password': 'longenough', 'role': 'member'});
    });

    test('deleteUser calls the id path', () async {
      final h = Harness({
        'DELETE /api/v1/users/2': json({'ok': true}),
      });
      await h.api.deleteUser(2);
      expect(h.adapter.requests, contains('DELETE /api/v1/users/2'));
    });

    test('listActivity parses events', () async {
      final h = Harness({
        'GET /api/v1/activity': json({
          'events': [
            {
              'id': 9,
              'actor': 'ada',
              'action': 'user_create',
              'target': 'sam',
              'detail': 'member',
              'created_at': '2026-03-07T10:00:00Z',
            },
          ],
        }),
      });
      final event = (await h.api.listActivity()).single;
      expect((event.id, event.actor, event.action, event.target, event.detail),
          (9, 'ada', 'user_create', 'sam', 'member'));
      expect(event.createdAt, '2026-03-07T10:00:00Z');
    });

    test('a forbidden user call keeps its status code', () async {
      final h = Harness({
        'POST /api/v1/users': json({'error': 'admin role required'}, 403),
      });
      final error = await h.api
          .createUser('lee', 'longenough')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<PocketNasApiException>());
      expect((error as PocketNasApiException).statusCode, 403);
      expect(error.message, 'admin role required');
    });
  });
}

void organizeTests() {
  group('favorites and tags', () {
    test('listFavorites parses items and their parent folder', () async {
      final h = Harness({
        'GET /api/v1/favorites': json({
          'items': [
            {
              'share_id': 1,
              'share_name': 'Media',
              'path': 'Docs/budget.csv',
              'name': 'budget.csv',
              'is_dir': false,
              'size': 10,
              'modified_at': '2026-03-05T10:00:00Z',
              'created_at': '2026-03-06T10:00:00Z',
            },
          ],
        }),
      });
      final items = await h.api.listFavorites();
      final item = items.single;
      expect((
        item.shareId,
        item.shareName,
        item.path,
        item.name,
        item.isDir,
        item.size
      ), (
        1,
        'Media',
        'Docs/budget.csv',
        'budget.csv',
        false,
        10
      ));
      expect(item.parentPath, 'Docs');
    });

    test('favorite add and remove send share_id and path', () async {
      Object? body;
      Map<String, dynamic>? query;
      final h = Harness({
        'POST /api/v1/favorites': (o) {
          body = o.data;
          return const FakeResponse(200, {'ok': true});
        },
        'DELETE /api/v1/favorites': (o) {
          query = o.queryParameters;
          return const FakeResponse(200, {'ok': true});
        },
      });
      await h.api.addFavorite(2, 'a.txt');
      await h.api.removeFavorite(2, 'a.txt');
      expect(body, {'share_id': 2, 'path': 'a.txt'});
      expect(query, {'share_id': 2, 'path': 'a.txt'});
    });

    test('tags list, create, update and delete', () async {
      final bodies = <Object?>[];
      final h = Harness({
        'GET /api/v1/tags': json({
          'tags': [
            {'id': 1, 'name': 'Work', 'color': 'sky', 'count': 2},
          ],
        }),
        'POST /api/v1/tags': (o) {
          bodies.add(o.data);
          return const FakeResponse(
              201, {'id': 2, 'name': 'Taxes', 'color': 'emerald', 'count': 0});
        },
        'PATCH /api/v1/tags/2': (o) {
          bodies.add(o.data);
          return const FakeResponse(
              200, {'id': 2, 'name': 'Bills', 'color': 'rose', 'count': 3});
        },
        'DELETE /api/v1/tags/2': json({'ok': true}),
      });
      final tags = await h.api.listTags();
      expect((
        tags.single.id,
        tags.single.name,
        tags.single.color,
        tags.single.count
      ), (
        1,
        'Work',
        'sky',
        2
      ));
      final created = await h.api.createTag('Taxes', color: 'emerald');
      final updated = await h.api.updateTag(2, name: 'Bills', color: 'rose');
      await h.api.deleteTag(2);
      expect(bodies, [
        {'name': 'Taxes', 'color': 'emerald'},
        {'name': 'Bills', 'color': 'rose'},
      ]);
      expect((created.id, updated.name, updated.color, updated.count),
          (2, 'Bills', 'rose', 3));
      expect(h.adapter.requests, contains('DELETE /api/v1/tags/2'));
    });

    test('tag items list, add and remove', () async {
      Object? body;
      Map<String, dynamic>? query;
      final h = Harness({
        'GET /api/v1/tags/7/items': json({
          'tag': {'id': 7, 'name': 'Work', 'color': 'emerald', 'count': 1},
          'items': [
            {
              'share_id': 1,
              'share_name': 'Media',
              'path': 'a.txt',
              'name': 'a.txt',
              'is_dir': false,
              'size': 5,
              'modified_at': '2026-03-05T10:00:00Z',
              'created_at': '2026-03-06T10:00:00Z',
            },
          ],
        }),
        'POST /api/v1/tags/7/items': (o) {
          body = o.data;
          return const FakeResponse(200, {'ok': true});
        },
        'DELETE /api/v1/tags/7/items': (o) {
          query = o.queryParameters;
          return const FakeResponse(200, {'ok': true});
        },
      });
      final result = await h.api.listTagItems(7);
      await h.api.addTagItem(7, 1, 'a.txt');
      await h.api.removeTagItem(7, 1, 'a.txt');
      expect((result.tag.name, result.items.single.name), ('Work', 'a.txt'));
      expect(body, {'share_id': 1, 'path': 'a.txt'});
      expect(query, {'share_id': 1, 'path': 'a.txt'});
    });

    test('folderMeta parses favorites and item tags', () async {
      Map<String, dynamic>? query;
      final h = Harness({
        'GET /api/v1/organize/folder': (o) {
          query = o.queryParameters;
          return const FakeResponse(200, {
            'favorites': ['a.txt', 'Docs'],
            'item_tags': {
              'a.txt': [
                {'id': 7, 'name': 'Work', 'color': 'emerald'},
              ],
            },
          });
        },
      });
      final meta = await h.api.folderMeta(shareId: 1, directory: 'Docs');
      expect(query, {'share_id': 1, 'directory': 'Docs'});
      expect(meta.favorites, {'a.txt', 'Docs'});
      expect((
        meta.itemTags['a.txt']!.single.id,
        meta.itemTags['a.txt']!.single.name,
        meta.itemTags['a.txt']!.single.color
      ), (
        7,
        'Work',
        'emerald'
      ));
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
          'by_kind': [
            {'kind': 'video', 'files': 1, 'bytes': 5000}
          ],
          'shares': [
            {
              'share_id': 1,
              'share_name': 'Media',
              'files': 8,
              'bytes': 5441,
              'folders': [
                {'name': 'Photos', 'files': 1, 'bytes': 300}
              ],
            },
          ],
        }),
      });
      final s = await h.api.storageSummary();
      expect((s.files, s.bytes), (8, 5441));
      expect((s.byKind.single.kind, s.byKind.single.bytes), ('video', 5000));
      expect((
        s.shares.single.shareName,
        s.shares.single.folders.single.name,
        s.shares.single.folders.single.files
      ), (
        'Media',
        'Photos',
        1
      ));
    });

    test('junk parses groups and items', () async {
      final h = Harness({
        'GET /api/v1/housekeeping/junk': json({
          'groups': [
            {
              'id': 'os-junk',
              'label': 'System clutter',
              'description': 'Hidden files.',
              'items': [
                {
                  'share_id': 1,
                  'share_name': 'Media',
                  'path': '.DS_Store',
                  'name': '.DS_Store',
                  'is_dir': false,
                  'size': 7
                }
              ],
              'total_bytes': 7,
              'truncated': true,
            },
          ],
        }),
      });
      final groups = await h.api.junk();
      expect((
        groups.single.id,
        groups.single.label,
        groups.single.totalBytes,
        groups.single.truncated
      ), (
        'os-junk',
        'System clutter',
        7,
        true
      ));
      expect((
        groups.single.items.single.path,
        groups.single.items.single.isDir,
        groups.single.items.single.size
      ), (
        '.DS_Store',
        false,
        7
      ));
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
                {
                  'share_id': 1,
                  'share_name': 'Media',
                  'path': 'a/new.bin',
                  'name': 'new.bin',
                  'modified_at': '2026-05-01T00:00:00Z'
                },
                {
                  'share_id': 1,
                  'share_name': 'Media',
                  'path': 'b/old.bin',
                  'name': 'old.bin',
                  'modified_at': '2026-03-01T00:00:00Z'
                },
              ],
            },
          ],
        }),
      });
      final r = await h.api.duplicates();
      expect((r.scanning, r.done, r.total, r.scannedAt, r.wastedBytes),
          (true, 3, 10, null, 2048));
      expect((
        r.groups.single.size,
        r.groups.single.wasted,
        r.groups.single.files.length,
        r.groups.single.files.first.name
      ), (
        2048,
        2048,
        2,
        'new.bin'
      ));
    });

    test('startDuplicateScan posts', () async {
      final h = Harness({
        'POST /api/v1/housekeeping/duplicates/scan':
            json({'scanning': true}, 202)
      });
      await h.api.startDuplicateScan();
      expect(h.adapter.requests,
          contains('POST /api/v1/housekeeping/duplicates/scan'));
    });

    test('cleanItems sends the items and parses the result', () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/housekeeping/clean': (RequestOptions o) {
          body = o.data;
          return const FakeResponse(200, {
            'trashed': 1,
            'failed': [
              {'share_id': 1, 'path': 'x', 'error': 'not found'}
            ],
          });
        },
      });
      final r = await h.api
          .cleanItems([(shareId: 1, path: 'a.jpg'), (shareId: 2, path: 'x')]);
      expect(body, {
        'items': [
          {'share_id': 1, 'path': 'a.jpg'},
          {'share_id': 2, 'path': 'x'},
        ],
      });
      expect((
        r.trashed,
        r.failed.single.path,
        r.failed.single.error,
        r.failed.single.shareId
      ), (
        1,
        'x',
        'not found',
        1
      ));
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

    test('cleanItems can allow a non-empty folder for chosen items only',
        () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/housekeeping/clean': (RequestOptions o) {
          body = o.data;
          return const FakeResponse(200, {'trashed': 2, 'failed': []});
        },
      });
      await h.api.cleanItems(
          [(shareId: 1, path: '__MACOSX'), (shareId: 1, path: 'a.jpg')],
          allowNonEmpty: {'1:__MACOSX'});
      expect(body, {
        'items': [
          {'share_id': 1, 'path': '__MACOSX', 'allow_non_empty': true},
          {'share_id': 1, 'path': 'a.jpg'},
        ],
      });
    });

    test('a failed clean becomes PocketNasApiException', () async {
      final h = Harness({
        'POST /api/v1/housekeeping/clean':
            json({'error': 'send between 1 and 500 items'}, 400)
      });
      final error = await h.api
          .cleanItems([]).then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).message,
          'send between 1 and 500 items');
    });
  });
}

void collectionTests() {
  group('albums, playlists and text preview', () {
    test('listAlbums parses albums and the count', () async {
      final h = Harness({
        'GET /api/v1/albums': json({
          'albums': [
            {
              'id': 3,
              'name': 'Trip',
              'description': 'Summer',
              'created_at': '2026-03-06T10:00:00Z',
              'count': 4,
            },
          ],
        }),
      });
      final album = (await h.api.listAlbums()).single;
      expect((album.id, album.name, album.description, album.count),
          (3, 'Trip', 'Summer', 4));
      expect(album.withCount(5).count, 5);
    });

    test('createAlbum and createPlaylist post their names', () async {
      final bodies = <Object?>[];
      final h = Harness({
        'POST /api/v1/albums': (o) {
          bodies.add(o.data);
          return const FakeResponse(200, {
            'id': 1,
            'name': 'Trip',
            'description': 'Summer',
            'created_at': '',
            'count': 0,
          });
        },
        'POST /api/v1/playlists': (o) {
          bodies.add(o.data);
          return const FakeResponse(
              200, {'id': 2, 'name': 'Mix', 'created_at': '', 'count': 0});
        },
      });
      final album = await h.api.createAlbum('Trip', description: 'Summer');
      final playlist = await h.api.createPlaylist('Mix');
      expect(bodies, [
        {'name': 'Trip', 'description': 'Summer'},
        {'name': 'Mix'},
      ]);
      expect((album.id, playlist.id, playlist.count), (1, 2, 0));
    });

    test('album items parse and deleting calls the id path', () async {
      final h = Harness({
        'GET /api/v1/albums/3/items': json({
          'items': [
            {
              'share_id': 1,
              'share_name': 'Media',
              'path': 'Trips/a.jpg',
              'name': 'a.jpg',
              'added_at': '2026-03-06T10:00:00Z',
            },
          ],
        }),
        'DELETE /api/v1/albums/3': json({'ok': true}),
      });
      final item = (await h.api.listAlbumItems(3)).single;
      expect((item.shareId, item.shareName, item.path, item.name),
          (1, 'Media', 'Trips/a.jpg', 'a.jpg'));
      await h.api.deleteAlbum(3);
      expect(h.adapter.requests, contains('DELETE /api/v1/albums/3'));
    });

    test('adding items posts share id and path', () async {
      final bodies = <Object?>[];
      final h = Harness({
        'POST /api/v1/albums/3/items': (o) {
          bodies.add(o.data);
          return const FakeResponse(200, {'ok': true});
        },
        'POST /api/v1/playlists/4/items': (o) {
          bodies.add(o.data);
          return const FakeResponse(200, {'ok': true});
        },
      });
      await h.api.addAlbumItem(3, 1, 'a.jpg');
      await h.api.addPlaylistItem(4, 2, 'Music/b.mp3');
      expect(bodies, [
        {'share_id': 1, 'path': 'a.jpg'},
        {'share_id': 2, 'path': 'Music/b.mp3'},
      ]);
    });

    test('playlists list, show tracks in order and delete', () async {
      final h = Harness({
        'GET /api/v1/playlists': json({
          'playlists': [
            {'id': 4, 'name': 'Mix', 'created_at': '', 'count': 2},
          ],
        }),
        'GET /api/v1/playlists/4/items': json({
          'items': [
            {
              'id': 9,
              'share_id': 2,
              'share_name': 'Music',
              'path': 'b.mp3',
              'name': 'b.mp3',
              'position': 1,
            },
          ],
        }),
        'DELETE /api/v1/playlists/4': json({'ok': true}),
      });
      final playlist = (await h.api.listPlaylists()).single;
      expect((playlist.id, playlist.name, playlist.count), (4, 'Mix', 2));
      expect(playlist.withCount(0).count, 0);
      final track = (await h.api.listPlaylistItems(4)).single;
      expect((track.id, track.shareId, track.path, track.position),
          (9, 2, 'b.mp3', 1));
      await h.api.deletePlaylist(4);
      expect(h.adapter.requests, contains('DELETE /api/v1/playlists/4'));
    });

    test('previewText sends share and path and parses the preview', () async {
      Map<String, dynamic>? query;
      final h = Harness({
        'GET /api/v1/preview/text': (o) {
          query = o.queryParameters;
          return const FakeResponse(200, {
            'name': 'a.md',
            'path': 'Docs/a.md',
            'size': 300000,
            'truncated': true,
            'content': '# Hi',
          });
        },
      });
      final preview = await h.api.previewText(shareId: 1, path: 'Docs/a.md');
      expect(query, {'share_id': 1, 'path': 'Docs/a.md'});
      expect((preview.name, preview.size, preview.truncated, preview.content),
          ('a.md', 300000, true, '# Hi'));
    });

    test('a failed collection call becomes PocketNasApiException', () async {
      final h = Harness({
        'POST /api/v1/albums': json({'error': 'album name is required'}, 400),
        'GET /api/v1/preview/text':
            json({'error': 'binary file cannot be previewed as text'}, 400),
      });
      final e1 = await h.api
          .createAlbum('')
          .then<Object?>((_) => null, onError: (Object e) => e);
      final e2 = await h.api
          .previewText(shareId: 1, path: 'x')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((e1 as PocketNasApiException).message, 'album name is required');
      expect((e2 as PocketNasApiException).message,
          'binary file cannot be previewed as text');
    });
  });
}

Map<String, Object?> connectJson() => {
      'primary_url': 'http://192.168.1.20:8787',
      'port': 8787,
      'hostname': 'MacBox',
      'mdns': 'macbox.local',
      'lan_ip': '192.168.1.20',
      'tailscale': {
        'installed': true,
        'ip': '100.64.0.2',
        'url': 'http://100.64.0.2:8787',
      },
      'webdav': {'enabled': true, 'url': 'http://192.168.1.20:8787/webdav/'},
      'shares': 2,
      'urls': [
        {
          'label': 'This computer',
          'kind': 'local',
          'url': 'http://127.0.0.1:8787'
        },
        {
          'label': 'Home Wi-Fi (LAN)',
          'kind': 'lan',
          'url': 'http://192.168.1.20:8787'
        },
        {
          'label': 'Hostname (mDNS)',
          'kind': 'mdns',
          'url': 'http://macbox.local:8787'
        },
        {
          'label': 'Tailscale (Anywhere)',
          'kind': 'tailscale',
          'url': 'http://100.64.0.2:8787'
        },
      ],
    };

Map<String, Object?> aiSettingsJson({bool hasKey = true}) => {
      'provider': 'anthropic',
      'model': 'claude-3-5-sonnet-latest',
      'base_url': '',
      'has_api_key': hasKey,
      'allowed_share_ids': [1, 3],
      'providers': [
        {'id': 'openai', 'label': 'OpenAI', 'default_model': 'gpt-4o-mini'},
        {
          'id': 'compatible',
          'label': 'OpenAI-compatible (Ollama / LM Studio)',
          'default_model': 'llama3.2',
        },
      ],
    };

void connectAndAiTests() {
  group('connect', () {
    test('connectInfo parses addresses, tailscale and webdav', () async {
      final h = Harness({'GET /api/v1/system/connect': json(connectJson())});
      final info = await h.api.connectInfo();
      expect((
        info.primaryUrl,
        info.port,
        info.hostname,
        info.mdns,
        info.lanIp,
        info.shares,
      ), (
        'http://192.168.1.20:8787',
        8787,
        'MacBox',
        'macbox.local',
        '192.168.1.20',
        2,
      ));
      expect((info.tailscale.installed, info.tailscale.ip, info.tailscale.url),
          (true, '100.64.0.2', 'http://100.64.0.2:8787'));
      expect((info.webdav.enabled, info.webdav.url),
          (true, 'http://192.168.1.20:8787/webdav/'));
      expect(info.urls.map((u) => (u.label, u.kind, u.url)).toList(), [
        ('This computer', 'local', 'http://127.0.0.1:8787'),
        ('Home Wi-Fi (LAN)', 'lan', 'http://192.168.1.20:8787'),
        ('Hostname (mDNS)', 'mdns', 'http://macbox.local:8787'),
        ('Tailscale (Anywhere)', 'tailscale', 'http://100.64.0.2:8787'),
      ]);
    });

    test('connectInfo tolerates a missing lan ip and tailscale', () async {
      final h = Harness({
        'GET /api/v1/system/connect': json({
          'primary_url': 'http://127.0.0.1:8787',
          'port': 8787,
          'hostname': 'box',
          'mdns': 'box.local',
          'lan_ip': null,
          'tailscale': {'installed': false, 'ip': null, 'url': null},
          'webdav': {'enabled': true, 'url': 'http://127.0.0.1:8787/webdav/'},
          'shares': 0,
          'urls': <Object>[],
        }),
      });
      final info = await h.api.connectInfo();
      expect(info.lanIp, isNull);
      expect(info.tailscale.installed, isFalse);
      expect(info.urls, isEmpty);
    });

    test('systemInfo parses diagnostics', () async {
      final h = Harness({
        'GET /api/v1/system/info': json({
          'version': '1.2.3',
          'os': 'macos',
          'arch': 'aarch64',
          'data_dir': '/nas/data',
          'db_bytes': 4096,
          'shares': 2,
          'users': 1,
          'indexed_entries': 42,
          'trash_items': 3,
        }),
      });
      final info = await h.api.systemInfo();
      expect((info.version, info.os, info.arch, info.dataDir, info.dbBytes),
          ('1.2.3', 'macos', 'aarch64', '/nas/data', 4096));
      expect((info.shares, info.users, info.indexedEntries, info.trashItems),
          (2, 1, 42, 3));
    });

    test('connect errors become PocketNasApiException', () async {
      final h = Harness({
        'GET /api/v1/system/connect': json({'error': 'unauthorized'}, 401),
      });
      final error = await h.api
          .connectInfo()
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).message, 'unauthorized');
    });
  });

  group('ai', () {
    test('aiSettings parses flags and providers without any key field',
        () async {
      // Even if a stray key were present it must not be parsed or exposed.
      final body = {...aiSettingsJson(), 'api_key': 'sk-must-not-appear'};
      final h = Harness({'GET /api/v1/ai/settings': json(body)});
      final settings = await h.api.aiSettings();
      expect((
        settings.provider,
        settings.model,
        settings.baseUrl,
        settings.hasApiKey,
      ), (
        'anthropic',
        'claude-3-5-sonnet-latest',
        '',
        true
      ));
      expect(settings.allowedShareIds, [1, 3]);
      expect(
          settings.providers
              .map((p) => (p.id, p.label, p.defaultModel))
              .toList(),
          [
            ('openai', 'OpenAI', 'gpt-4o-mini'),
            (
              'compatible',
              'OpenAI-compatible (Ollama / LM Studio)',
              'llama3.2'
            ),
          ]);
    });

    test('putAiSettings sends a trimmed key only when one is given', () async {
      final bodies = <Object?>[];
      final h = Harness({
        'PUT /api/v1/ai/settings': (o) {
          bodies.add(o.data);
          return const FakeResponse(200, {'ok': true});
        },
      });
      await h.api.putAiSettings(
        provider: 'openai',
        model: 'gpt-4o-mini',
        baseUrl: '',
        apiKey: ' sk-test ',
        allowedShareIds: [1],
      );
      await h.api.putAiSettings(
        provider: 'compatible',
        model: 'llama3.2',
        baseUrl: 'http://127.0.0.1:11434/v1',
        apiKey: '   ',
        allowedShareIds: const [],
      );
      expect(bodies, [
        {
          'provider': 'openai',
          'model': 'gpt-4o-mini',
          'base_url': '',
          'api_key': 'sk-test',
          'allowed_share_ids': [1],
        },
        {
          'provider': 'compatible',
          'model': 'llama3.2',
          'base_url': 'http://127.0.0.1:11434/v1',
          'allowed_share_ids': <int>[],
        },
      ]);
    });

    test('putAiSettings clearKey sends clear_key and no replacement key',
        () async {
      Object? body;
      final h = Harness({
        'PUT /api/v1/ai/settings': (o) {
          body = o.data;
          return const FakeResponse(200, {'ok': true});
        },
      });
      await h.api.putAiSettings(
        provider: 'openai',
        model: 'gpt-4o-mini',
        baseUrl: '',
        apiKey: 'sk-ignored',
        allowedShareIds: [2],
        clearKey: true,
      );
      expect(body, {
        'provider': 'openai',
        'model': 'gpt-4o-mini',
        'base_url': '',
        'allowed_share_ids': [2],
        'clear_key': true,
      });
    });

    test('aiChat sends the prompt and parses reply, matches and proposals',
        () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/ai/chat': (o) {
          body = o.data;
          return const FakeResponse(200, {
            'reply': 'Found it.',
            'matches': [
              {
                'share_id': 1,
                'share_name': 'Media',
                'path': 'Docs/tax.pdf',
                'name': 'tax.pdf',
                'size': 10,
                'kind': 'doc',
                'is_dir': false,
              },
            ],
            'proposals': [
              {
                'op': 'rename',
                'share_id': 1,
                'path': 'Docs/tax.pdf',
                'to': 'Docs/taxes-2026.pdf',
                'reason': 'Clearer name',
              },
              {'op': 'mkdir', 'share_id': 1, 'path': 'Docs/2026'},
            ],
            'provider': 'openai',
          });
        },
      });
      final res = await h.api.aiChat('find my tax pdf');
      expect(body, {'prompt': 'find my tax pdf'});
      expect((res.reply, res.provider), ('Found it.', 'openai'));
      final match = res.matches.single;
      expect(
          (match.shareId, match.shareName, match.path, match.name, match.isDir),
          (1, 'Media', 'Docs/tax.pdf', 'tax.pdf', false));
      expect(res.proposals, hasLength(2));
      expect((
        res.proposals[0].op,
        res.proposals[0].to,
        res.proposals[0].reason,
      ), (
        'rename',
        'Docs/taxes-2026.pdf',
        'Clearer name'
      ));
      expect(res.proposals[1].to, isNull);
    });

    test('applyAiBatch sends summary and exact ops and parses the result',
        () async {
      Object? body;
      final h = Harness({
        'POST /api/v1/ai/batches/apply': (o) {
          body = o.data;
          return const FakeResponse(200, {
            'id': 'batch1',
            'executed': [
              {'op': 'rename', 'share_id': 1, 'from': 'a.txt', 'to': 'b.txt'},
              {'op': 'mkdir', 'share_id': 1, 'path': 'New'},
            ],
            'can_undo': true,
          });
        },
      });
      final result = await h.api.applyAiBatch(
        summary: 'tidy up',
        ops: const [
          AiProposedOp(
              op: 'rename',
              shareId: 1,
              path: 'a.txt',
              to: 'b.txt',
              reason: 'tidier'),
          AiProposedOp(op: 'mkdir', shareId: 1, path: 'New'),
          AiProposedOp(op: 'trash', shareId: 2, path: 'old.log'),
        ],
      );
      expect(body, {
        'summary': 'tidy up',
        'ops': [
          {
            'op': 'rename',
            'share_id': 1,
            'path': 'a.txt',
            'to': 'b.txt',
            'reason': 'tidier',
          },
          {'op': 'mkdir', 'share_id': 1, 'path': 'New'},
          {'op': 'trash', 'share_id': 2, 'path': 'old.log'},
        ],
      });
      expect((result.id, result.canUndo), ('batch1', true));
      expect(result.executed.map((e) => e.op).toList(), ['rename', 'mkdir']);
      expect((result.executed.first.from, result.executed.first.to),
          ('a.txt', 'b.txt'));
    });

    test('undoAiBatch posts to the encoded batch id', () async {
      final h = Harness({
        'POST /api/v1/ai/batches/batch1/undo': json({'ok': true}),
      });
      await h.api.undoAiBatch('batch1');
      expect(h.adapter.requests, ['POST /api/v1/ai/batches/batch1/undo']);
    });

    test('ai errors become PocketNasApiException', () async {
      final h = Harness({
        'POST /api/v1/ai/chat': json({'error': 'prompt is required'}, 400),
        'PUT /api/v1/ai/settings':
            json({'error': 'unsupported AI provider'}, 400),
      });
      final e1 = await h.api
          .aiChat('')
          .then<Object?>((_) => null, onError: (Object e) => e);
      final e2 = await h.api.putAiSettings(
          provider: 'nope',
          model: '',
          baseUrl: '',
          allowedShareIds: const []).then<Object?>((_) => null, onError: (Object e) => e);
      expect((e1 as PocketNasApiException).message, 'prompt is required');
      expect((e2 as PocketNasApiException).message, 'unsupported AI provider');
    });
  });
}

void tunnelTests() {
  group('tunnel', () {
    test('status, start and stop parse the tunnel object', () async {
      final h = Harness({
        'GET /api/v1/system/tunnel': json({
          'state': 'on',
          'url': 'https://a.trycloudflare.com',
          'error': null,
          'cloudflared_installed': true,
        }),
        'POST /api/v1/system/tunnel/start': json({
          'state': 'starting',
          'url': null,
          'error': null,
          'cloudflared_installed': true,
        }),
        'POST /api/v1/system/tunnel/stop': json({
          'state': 'off',
          'url': null,
          'error': null,
          'cloudflared_installed': true,
        }),
      });
      final on = await h.api.tunnelStatus();
      expect(on.isOn, isTrue);
      expect(on.url, 'https://a.trycloudflare.com');
      expect(on.cloudflaredInstalled, isTrue);
      expect((await h.api.startTunnel()).isStarting, isTrue);
      final off = await h.api.stopTunnel();
      expect(off.state, 'off');
      expect(off.isOn, isFalse);
    });

    test('an error state carries its message; a 404 keeps its status',
        () async {
      final h = Harness({
        'GET /api/v1/system/tunnel': json({
          'state': 'error',
          'url': null,
          'error': 'cloudflared exited',
          'cloudflared_installed': true,
        }),
      });
      final t = await h.api.tunnelStatus();
      expect(t.isError, isTrue);
      expect(t.error, 'cloudflared exited');
      final e = await h.api
          .startTunnel()
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((e as PocketNasApiException).statusCode, 404);
    });

    test('connect info carries the optional tunnel object', () {
      final without = ConnectInfo.fromJson({'primary_url': 'http://x'});
      expect(without.tunnel, isNull);
      final withTunnel = ConnectInfo.fromJson({
        'primary_url': 'http://x',
        'tunnel': {'state': 'starting'},
      });
      expect(withTunnel.tunnel!.isStarting, isTrue);
    });
  });
}
