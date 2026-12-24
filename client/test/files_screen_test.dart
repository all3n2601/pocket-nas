import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/files_screen.dart';
import 'package:pocket_nas/screens/housekeeping_screen.dart';
import 'package:pocket_nas/screens/search_screen.dart';
import 'package:pocket_nas/screens/video_player_screen.dart';
import 'package:pocket_nas/services/video_backend.dart';
import 'package:pocket_nas/widgets/empty_state.dart';
import 'package:pocket_nas/widgets/file_thumb.dart';

import 'support/fakes.dart';

Harness harness({List<Object> entries = const [], Map<String, Object?>? theShare}) => Harness({
      'GET /api/v1/shares': json([theShare ?? share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': entries}),
    });

Future<void> pumpFiles(WidgetTester tester, Harness h) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api))));
  await tester.pumpAndSettle();
}

class _StubBackend extends ValueNotifier<VideoState> implements VideoBackend {
  _StubBackend() : super(const VideoState());
  @override
  Future<void> initialize() async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seekTo(Duration position) async {}
  @override
  Widget buildView() => const SizedBox();
}

void main() {
  test('isStreamableVideo accepts mp4 mov m4v webm in any case and rejects the rest', () {
    for (final name in ['a.mp4', 'a.MOV', 'a.m4v', 'a.WebM']) {
      expect(isStreamableVideo(name), isTrue, reason: name);
    }
    for (final name in ['a.mkv', 'a.jpg', 'a.txt', 'mp4', '.mp4']) {
      expect(isStreamableVideo(name), isFalse, reason: name);
    }
  });

  test('isConvertibleVideo accepts mkv and avi only', () {
    for (final name in ['a.mkv', 'a.MKV', 'a.avi', 'a.AVI']) {
      expect(isConvertibleVideo(name), isTrue, reason: name);
    }
    for (final name in ['a.mp4', 'a.jpg', 'mkv', '.avi']) {
      expect(isConvertibleVideo(name), isFalse, reason: name);
    }
  });

  testWidgets('the Search icon opens search, and a folder result opens that folder', (tester) async {
    final paths = <String>[];
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media'), share(2, 'Backups')]),
      'GET /api/v1/shares/2/files': (o) {
        paths.add('2:${o.queryParameters['path']}');
        return const FakeResponse(200, {'path': 'Reports', 'entries': []});
      },
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': []}),
      'GET /api/v1/search': json({
        'results': [
          {'share_id': 2, 'share_name': 'Backups', 'path': 'Reports', 'name': 'Reports', 'is_dir': true, 'size': 0, 'modified_at': '2026-03-05T10:00:00Z', 'kind': 'folder', 'snippet': null},
        ],
        'has_more': false,
      }),
      'GET /api/v1/index/status': json({'files': 1, 'scanned_at': null, 'scanning': false}),
    });
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsNothing);
    expect(paths, ['2:Reports']);
  });

  testWidgets('the Tidy up icon opens the housekeeping screen', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': []}),
      'GET /api/v1/housekeeping/summary': json({'files': 0, 'bytes': 0, 'by_kind': [], 'shares': []}),
    });
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tidy up'));
    await tester.pumpAndSettle();
    expect(find.byType(HousekeepingScreen), findsOneWidget);
  });

  testWidgets('a file result opens the folder that holds it', (tester) async {
    final paths = <String>[];
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': (o) {
        paths.add('${o.queryParameters['path']}');
        return const FakeResponse(200, {'path': 'Reports/2023', 'entries': []});
      },
      'GET /api/v1/search': json({
        'results': [
          {'share_id': 1, 'share_name': 'Media', 'path': 'Reports/2023/budget.csv', 'name': 'budget.csv', 'is_dir': false, 'size': 10, 'modified_at': '2026-03-05T10:00:00Z', 'kind': 'sheet', 'snippet': null},
        ],
        'has_more': false,
      }),
      'GET /api/v1/index/status': json({'files': 1, 'scanned_at': null, 'scanning': false}),
    });
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('budget.csv'));
    await tester.pumpAndSettle();
    expect(paths.last, 'Reports/2023');
  });

  testWidgets('tapping a video opens the player', (tester) async {
    final h = harness(entries: [entry('clip.mp4')]);
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api, videoBackendFactory: (_, __) => _StubBackend()))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('clip.mp4'));
    // The stub never finishes loading, so its spinner never settles; step the route in instead.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
  });

  testWidgets('opens MKV from the converted stream when transcoding is available', (tester) async {
    Uri? called;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': [entry('film.mkv')]}),
      'GET /api/v1/system/capabilities': json({'video_transcoding': true}),
    });
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api, videoBackendFactory: (url, __) {
      called = url;
      return _StubBackend();
    }))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('film.mkv'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    expect(called!.path, '/api/v1/shares/1/stream');
    expect(called!.queryParameters, {'path': 'film.mkv'});
  });

  testWidgets('keeps MKV download-only when transcoding is unavailable', (tester) async {
    final dir = Directory.systemTemp.createTempSync('pocket_nas_test_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => dir.path);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      dir.deleteSync(recursive: true);
    });
    var players = 0;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': [entry('film.mkv')]}),
      'GET /api/v1/system/capabilities': json({'video_transcoding': false}),
      'GET /api/v1/shares/1/download': json('video-bytes'),
    });
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api, videoBackendFactory: (_, __) {
      players++;
      return _StubBackend();
    }))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('film.mkv'));
    await tester.pumpAndSettle();
    expect(players, 0);
    expect(find.byType(VideoPlayerScreen), findsNothing);
    expect(h.adapter.requests.where((r) => r == 'GET /api/v1/shares/1/download'), isNotEmpty);
  });

  testWidgets('an empty folder shows the illustration and message', (tester) async {
    await pumpFiles(tester, harness());
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text('This folder is empty.'), findsOneWidget);
  });

  testWidgets('lists entries by name', (tester) async {
    await pumpFiles(tester, harness(entries: [entry('Docs', dir: true), entry('notes.txt'), entry('song.mp3')]));
    expect(find.text('Docs'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('song.mp3'), findsOneWidget);
  });

  testWidgets('a 200 character name does not overflow a phone-width card', (tester) async {
    final long = '${'x' * 196}.txt';
    await pumpFiles(tester, harness(entries: [entry(long)]));
    expect(tester.takeException(), isNull);
    expect(find.text(long), findsOneWidget);
  });

  testWidgets('read-only shares hide upload and new folder', (tester) async {
    await pumpFiles(tester, harness(entries: [entry('a.txt')], theShare: share(1, 'Media', writable: false)));
    expect(find.byTooltip('Upload'), findsNothing);
    expect(find.byTooltip('New folder'), findsNothing);
    expect(find.text('This share is read-only.'), findsOneWidget);
  });

  testWidgets('writable shares offer upload and new folder', (tester) async {
    await pumpFiles(tester, harness(entries: [entry('a.txt')]));
    expect(find.byTooltip('Upload'), findsOneWidget);
    expect(find.byTooltip('New folder'), findsOneWidget);
  });

  testWidgets('offline shares explain themselves and disable changes', (tester) async {
    await pumpFiles(tester, harness(theShare: share(1, 'Media', online: false)));
    expect(find.textContaining('offline'), findsWidgets);
    expect(find.byTooltip('Upload'), findsNothing);
  });

  testWidgets('the actions sheet offers rename and delete and asks before deleting', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': [entry('a.txt')]}),
      'DELETE /api/v1/shares/1/files': json(null, 204),
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.txt'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete “a.txt”?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests.where((r) => r.startsWith('DELETE')), isEmpty);
  });

  testWidgets('the Trash button is always there and opens the trash', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media', writable: false)]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': [entry('a.txt')]}),
      'GET /api/v1/trash': json({'retention_days': 30, 'items': <Object>[]}),
    });
    await pumpFiles(tester, h);
    expect(find.byTooltip('Trash'), findsOneWidget);
    await tester.tap(find.byTooltip('Trash'));
    await tester.pumpAndSettle();
    expect(find.text('Trash is empty.'), findsOneWidget);
    expect(h.adapter.requests, contains('GET /api/v1/trash'));
  });

  testWidgets('a listing failure shows its message', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'error': 'disk unavailable'}, 503),
    });
    await pumpFiles(tester, h);
    expect(find.text('disk unavailable'), findsOneWidget);
  });
}
