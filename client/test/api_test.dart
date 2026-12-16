import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hearth/services/hearth_api_error.dart';

import 'support/fakes.dart';

void main() {
  streamingTests();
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

  group('HearthApiException', () {
    test('keeps the retry delay of a 429', () async {
      final h = Harness({
        'POST /api/v1/login': json({'error': 'too many attempts', 'retry_after_seconds': 600}, 429),
      });
      final error = await h.api.login('ada', 'x').then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<HearthApiException>());
      expect((error as HearthApiException).statusCode, 429);
      expect(error.retryAfterSeconds, 600);
    });

    test('has no retry delay otherwise', () async {
      final h = Harness({'POST /api/v1/login': json({'error': 'invalid credentials'}, 401)});
      final error = await h.api.login('ada', 'x').then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as HearthApiException).retryAfterSeconds, isNull);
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
      expect(h.apiFor('http://hearth.test').streamHeaders, isEmpty);
    });
  });
}
