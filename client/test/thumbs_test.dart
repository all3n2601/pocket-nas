import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/services/pocket_nas_api.dart';
import 'package:pocket_nas/services/pocket_nas_api_error.dart';
import 'package:pocket_nas/widgets/file_thumb.dart';

import 'support/fakes.dart';

/// A valid 1x1 PNG.
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xFF, 0xFF, 0x3F,
  0x00, 0x05, 0xFE, 0x02, 0xFE, 0xA7, 0x35, 0x81, 0x84, 0x00, 0x00, 0x00,
  0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

const _thumbRoute = 'GET /api/v1/shares/1/thumb';

FileEntry _file(String name, {String path = ''}) => FileEntry(
    name: name,
    path: path.isEmpty ? name : path,
    isDir: false,
    size: 4000000,
    modifiedAt: '2026-03-05T10:00:00Z');

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  group('thumbSizeFor', () {
    test('picks the smallest allowed size that fills the box', () {
      expect(PocketNasApi.thumbSizeFor(44, 1), 128);
      expect(PocketNasApi.thumbSizeFor(44, 3), 256);
      expect(PocketNasApi.thumbSizeFor(128, 1), 128);
      expect(PocketNasApi.thumbSizeFor(129, 1), 256);
      expect(PocketNasApi.thumbSizeFor(150, 2), 512);
      expect(PocketNasApi.thumbSizeFor(9000, 3), 512);
    });

    test('copes with odd screen densities and boxes', () {
      expect(PocketNasApi.thumbSizeFor(100, 0), 128);
      expect(PocketNasApi.thumbSizeFor(100, double.nan), 128);
      expect(PocketNasApi.thumbSizeFor(double.infinity, 1), 128);
    });
  });

  group('fetchThumb', () {
    test('asks the thumb route with the size and the bearer token', () async {
      RequestOptions? seen;
      final h = Harness({
        _thumbRoute: (o) {
          seen = o;
          return FakeResponse(200, _png);
        },
      });
      final bytes = await h.api.fetchThumb(shareId: 1, path: 'Trips/a b.jpg', size: 256, version: '2026-03-05T10:00:00Z');
      expect(bytes, _png);
      expect(seen!.uri.path, '/api/v1/shares/1/thumb');
      expect(seen!.queryParameters, {'path': 'Trips/a b.jpg', 'size': 256, 'v': '2026-03-05T10:00:00Z'});
      expect(seen!.headers['Authorization'], 'Bearer tok');
      expect(h.adapter.requests.any((r) => r.endsWith('/download')), isFalse);
    });

    test('keeps thumbnails in memory and shares a download in flight', () async {
      final gate = Completer<void>();
      final h = Harness({_thumbRoute: (_) => FakeResponse(200, _png, gate.future)});
      final a = h.api.fetchThumb(shareId: 1, path: 'a.jpg', size: 128);
      final b = h.api.fetchThumb(shareId: 1, path: 'a.jpg', size: 128);
      gate.complete();
      await Future.wait([a, b]);
      await h.api.fetchThumb(shareId: 1, path: 'a.jpg', size: 128);
      expect(h.adapter.requests, hasLength(1));
      // Another size, another file or another version is a different picture.
      await h.api.fetchThumb(shareId: 1, path: 'a.jpg', size: 256);
      await h.api.fetchThumb(shareId: 1, path: 'b.jpg', size: 128);
      await h.api.fetchThumb(shareId: 1, path: 'a.jpg', size: 128, version: 'newer');
      expect(h.adapter.requests, hasLength(4));
    });

    test('asks once for a file the server cannot thumbnail', () async {
      for (final status in [413, 415, 422]) {
        final h = Harness({_thumbRoute: json({'error': 'nope'}, status)});
        for (var i = 0; i < 3; i++) {
          final error = await h.api
              .fetchThumb(shareId: 1, path: 'x.png', size: 128)
              .then<Object?>((_) => null, onError: (Object e) => e);
          expect(error, isA<PocketNasApiException>());
        }
        expect(h.adapter.requests, hasLength(1), reason: '$status');
      }
    });

    test('tries again after a failure that may pass', () async {
      var up = false;
      final h = Harness({_thumbRoute: (_) => up ? FakeResponse(200, _png) : const FakeResponse(503, {'error': 'share offline'})});
      final error = await h.api
          .fetchThumb(shareId: 1, path: 'x.png', size: 128)
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as PocketNasApiException).statusCode, 503);
      up = true;
      expect(await h.api.fetchThumb(shareId: 1, path: 'x.png', size: 128), _png);
    });
  });

  group('FileThumb', () {
    testWidgets('shows the thumbnail and asks for the size its box needs', (tester) async {
      phoneSize(tester);
      reduceMotion(tester);
      RequestOptions? seen;
      final h = Harness({
        _thumbRoute: (o) {
          seen = o;
          return FakeResponse(200, _png);
        },
      });
      await tester.pumpWidget(app(Scaffold(
          body: SizedBox(width: 150, height: 150, child: FileThumb(api: h.api, shareId: 1, entry: _file('IMG_1.jpg'))))));
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);
      expect(seen!.queryParameters['size'], 256);
      expect(h.adapter.requests, [_thumbRoute]);
    });

    testWidgets('asks for a sharper thumbnail on a dense desktop window', (tester) async {
      desktopSize(tester, 1280);
      tester.view.devicePixelRatio = 2;
      reduceMotion(tester);
      RequestOptions? seen;
      final h = Harness({
        _thumbRoute: (o) {
          seen = o;
          return FakeResponse(200, _png);
        },
      });
      await tester.pumpWidget(app(Scaffold(
          body: SizedBox(width: 150, height: 150, child: FileThumb(api: h.api, shareId: 1, entry: _file('IMG_1.jpg'))))));
      await _settle(tester);
      expect(seen!.queryParameters['size'], 512);
    });

    testWidgets('a list-row sized box asks for the smallest thumbnail', (tester) async {
      phoneSize(tester);
      reduceMotion(tester);
      RequestOptions? seen;
      final h = Harness({
        _thumbRoute: (o) {
          seen = o;
          return FakeResponse(200, _png);
        },
      });
      await tester.pumpWidget(app(Scaffold(
          body: SizedBox(width: 44, height: 44, child: FileThumb(api: h.api, shareId: 1, entry: _file('IMG_1.jpg'))))));
      await _settle(tester);
      expect(seen!.queryParameters['size'], 128);
    });

    testWidgets('falls back to the type icon when the server cannot thumbnail it', (tester) async {
      phoneSize(tester);
      reduceMotion(tester);
      final h = Harness({_thumbRoute: json({'error': 'unsupported image type'}, 415)});
      await tester.pumpWidget(app(Scaffold(
          body: SizedBox(width: 150, height: 150, child: FileThumb(api: h.api, shareId: 1, entry: _file('IMG_1.jpg'))))));
      await _settle(tester);
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(kindIcon(FileKind.image)), findsOneWidget);
    });

    testWidgets('files that are not decodable images never ask the server', (tester) async {
      phoneSize(tester);
      reduceMotion(tester);
      final h = Harness({_thumbRoute: (_) => FakeResponse(200, _png)});
      for (final name in ['photo.heic', 'notes.txt', 'raw.cr2']) {
        await tester.pumpWidget(app(Scaffold(
            body: SizedBox(width: 150, height: 150, child: FileThumb(api: h.api, shareId: 1, entry: _file(name))))));
        await _settle(tester);
        expect(find.byType(Image), findsNothing, reason: name);
      }
      expect(h.adapter.requests, isEmpty);
    });
  });
}
