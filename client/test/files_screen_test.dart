import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/audio_player_screen.dart';
import 'package:pocket_nas/screens/collections_screen.dart';
import 'package:pocket_nas/screens/favorites_screen.dart';
import 'package:pocket_nas/screens/files_screen.dart';
import 'package:pocket_nas/screens/folder_picker_screen.dart';
import 'package:pocket_nas/screens/share_links_screen.dart';
import 'package:pocket_nas/screens/housekeeping_screen.dart';
import 'package:pocket_nas/screens/search_screen.dart';
import 'package:pocket_nas/screens/text_preview_screen.dart';
import 'package:pocket_nas/screens/video_player_screen.dart';
import 'package:pocket_nas/services/video_backend.dart';
import 'package:pocket_nas/widgets/empty_state.dart';
import 'package:pocket_nas/widgets/file_thumb.dart';

import 'support/fakes.dart';

Harness harness(
        {List<Object> entries = const [], Map<String, Object?>? theShare}) =>
    Harness({
      'GET /api/v1/shares': json([theShare ?? share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': entries}),
    });

Future<void> pumpFiles(
  WidgetTester tester,
  Harness h, {
  Future<Directory> Function()? saveDirectory,
  Future<void> Function(String path, List<int> bytes)? writeBytes,
}) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(
    app(Scaffold(
        body: FilesScreen(
            api: h.api, saveDirectory: saveDirectory, writeBytes: writeBytes))),
  );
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
  test(
      'isStreamableVideo accepts mp4 mov m4v webm in any case and rejects the rest',
      () {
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
          {
            'share_id': 2,
            'share_name': 'Backups',
            'path': 'Reports',
            'name': 'Reports',
            'is_dir': true,
            'size': 0,
            'modified_at': '2026-03-05T10:00:00Z',
            'kind': 'folder',
            'snippet': null
          },
        ],
        'has_more': false,
      }),
      'GET /api/v1/index/status':
          json({'files': 1, 'scanned_at': null, 'scanning': false}),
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
      'GET /api/v1/housekeeping/summary':
          json({'files': 0, 'bytes': 0, 'by_kind': [], 'shares': []}),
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
          {
            'share_id': 1,
            'share_name': 'Media',
            'path': 'Reports/2023/budget.csv',
            'name': 'budget.csv',
            'is_dir': false,
            'size': 10,
            'modified_at': '2026-03-05T10:00:00Z',
            'kind': 'sheet',
            'snippet': null
          },
        ],
        'has_more': false,
      }),
      'GET /api/v1/index/status':
          json({'files': 1, 'scanned_at': null, 'scanning': false}),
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
    await tester.pumpWidget(app(Scaffold(
        body: FilesScreen(
            api: h.api, videoBackendFactory: (_, __) => _StubBackend()))));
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
      // Already converted, so the converted stream opens without waiting.
      'POST /api/v1/shares/1/convert': json({'state': 'ready', 'percent': 100, 'eta_seconds': 0, 'error': null}),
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
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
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
    await pumpFiles(
        tester,
        harness(entries: [
          entry('Docs', dir: true),
          entry('notes.txt'),
          entry('song.mp3')
        ]));
    expect(find.text('Docs'), findsOneWidget);
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('song.mp3'), findsOneWidget);
  });

  testWidgets('a 200 character name does not overflow a phone-width card',
      (tester) async {
    final long = '${'x' * 196}.txt';
    await pumpFiles(tester, harness(entries: [entry(long)]));
    expect(tester.takeException(), isNull);
    expect(find.text(long), findsOneWidget);
  });

  testWidgets('read-only shares hide upload and new folder', (tester) async {
    await pumpFiles(
        tester,
        harness(
            entries: [entry('a.txt')],
            theShare: share(1, 'Media', writable: false)));
    expect(find.byTooltip('Upload'), findsNothing);
    expect(find.byTooltip('New folder'), findsNothing);
    expect(find.text('This share is read-only.'), findsOneWidget);
  });

  testWidgets('writable shares offer upload and new folder', (tester) async {
    await pumpFiles(tester, harness(entries: [entry('a.txt')]));
    expect(find.byTooltip('Upload'), findsOneWidget);
    expect(find.byTooltip('New folder'), findsOneWidget);
  });

  testWidgets('offline shares explain themselves and disable changes',
      (tester) async {
    await pumpFiles(
        tester, harness(theShare: share(1, 'Media', online: false)));
    expect(find.textContaining('offline'), findsWidgets);
    expect(find.byTooltip('Upload'), findsNothing);
  });

  testWidgets(
      'the actions sheet offers rename and delete and asks before deleting',
      (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt')]
      }),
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

  testWidgets('the Trash button is always there and opens the trash',
      (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media', writable: false)]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt')]
      }),
      'GET /api/v1/trash': json({'retention_days': 30, 'items': <Object>[]}),
    });
    await pumpFiles(tester, h);
    expect(find.byTooltip('Trash'), findsOneWidget);
    await tester.tap(find.byTooltip('Trash'));
    await tester.pumpAndSettle();
    expect(find.text('Trash is empty.'), findsOneWidget);
    expect(h.adapter.requests, contains('GET /api/v1/trash'));
  });

  testWidgets('the toolbar has a Space map button that opens the map', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': [entry('a.txt')]}),
      'GET /api/v1/housekeeping/space': json({
        'share_id': 1,
        'share_name': 'Media',
        'path': '',
        'parent': null,
        'total_bytes': 10,
        'total_files': 1,
        'items': [
          {'name': 'a.txt', 'path': 'a.txt', 'is_dir': false, 'size': 10, 'files': 1, 'category': 'doc', 'modified_at': ''}
        ],
        'truncated': false,
        'other': {'items': 0, 'bytes': 0, 'files': 0},
        'read_only': false,
        'online': true,
        'indexed': true,
        'scanned_at': null,
      }),
    });
    await pumpFiles(tester, h);
    expect(find.byTooltip('Space map'), findsOneWidget);
    await tester.tap(find.byTooltip('Space map'));
    await tester.pumpAndSettle();
    expect(find.text('What is taking up space'), findsOneWidget);
    expect(h.adapter.requests, contains('GET /api/v1/housekeeping/space'));
  });

  testWidgets('a listing failure shows its message', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'error': 'disk unavailable'}, 503),
    });
    await pumpFiles(tester, h);
    expect(find.text('disk unavailable'), findsOneWidget);
  });

  testWidgets('a file action sheet zips a single item into the save folder',
      (tester) async {
    final dir = Directory('/tmp/pocket-nas-files-zip');
    Object? body;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt')]
      }),
      'POST /api/v1/shares/1/zip': (o) {
        body = o.data;
        return const FakeResponse(200, [1, 2, 3]);
      },
    });
    String? savedPath;
    List<int>? savedBytes;
    await pumpFiles(
      tester,
      h,
      saveDirectory: () async => dir,
      writeBytes: (path, bytes) async {
        savedPath = path;
        savedBytes = bytes;
      },
    );
    await tester.tap(find.byTooltip('Actions for a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download ZIP'));
    await tester.pumpAndSettle();
    expect(body, {
      'paths': ['a.txt'],
      'name': 'a.txt'
    });
    expect(savedPath, '${dir.path}/a.txt.zip');
    expect(savedBytes, [1, 2, 3]);
    expect(find.textContaining('Saved zip to'), findsOneWidget);
  });

  testWidgets('multi-select zips all chosen paths under the share name',
      (tester) async {
    final dir = Directory('/tmp/pocket-nas-files-zip2');
    Object? body;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt'), entry('Docs', dir: true)]
      }),
      'POST /api/v1/shares/1/zip': (o) {
        body = o.data;
        return const FakeResponse(200, [4, 5]);
      },
    });
    String? savedPath;
    List<int>? savedBytes;
    await pumpFiles(
      tester,
      h,
      saveDirectory: () async => dir,
      writeBytes: (path, bytes) async {
        savedPath = path;
        savedBytes = bytes;
      },
    );
    await tester.tap(find.byTooltip('Select a.txt'));
    await tester.tap(find.byTooltip('Select Docs'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Download ZIP'));
    await tester.pumpAndSettle();
    expect(body, {
      'paths': ['a.txt', 'Docs'],
      'name': 'Media',
    });
    expect(savedPath, '${dir.path}/Media.zip');
    expect(savedBytes, [4, 5]);
  });

  testWidgets('Move picks a destination folder and posts the transfer',
      (tester) async {
    Object? moveBody;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt'), entry('Dest', dir: true)]
      }),
      'POST /api/v1/shares/1/move': (o) {
        moveBody = o.data;
        return const FakeResponse(200, {
          'succeeded': [
            {'from': 'a.txt', 'to': 'Dest/a.txt'},
          ],
          'failed': <Object>[],
        });
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    expect(find.byType(FolderPickerScreen), findsOneWidget);
    await tester.tap(find.text('Dest'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this folder'));
    await tester.pumpAndSettle();
    expect(moveBody, {
      'paths': ['a.txt'],
      'dest_share_id': 1,
      'dest_dir': 'Dest',
    });
    expect(find.text('Moved 1 item.'), findsOneWidget);
  });

  testWidgets('multi-select copies to the chosen share root', (tester) async {
    Object? copyBody;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media'), share(2, 'Docs')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt'), entry('b.txt')]
      }),
      'GET /api/v1/shares/2/files': json({'path': '', 'entries': <Object>[]}),
      'POST /api/v1/shares/1/copy': (o) {
        copyBody = o.data;
        return const FakeResponse(200, {
          'succeeded': [
            {'from': 'a.txt', 'to': 'a.txt'},
            {'from': 'b.txt', 'to': 'b.txt'},
          ],
          'failed': <Object>[],
        });
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Select a.txt'));
    await tester.tap(find.byTooltip('Select b.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Copy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Docs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this folder'));
    await tester.pumpAndSettle();
    expect(copyBody, {
      'paths': ['a.txt', 'b.txt'],
      'dest_share_id': 2,
      'dest_dir': '',
    });
    expect(find.text('Copied 2 items.'), findsOneWidget);
  });

  testWidgets('multi-select deletes through bulk-delete after confirming',
      (tester) async {
    Object? deleteBody;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt'), entry('b.txt')]
      }),
      'POST /api/v1/shares/1/bulk-delete': (o) {
        deleteBody = o.data;
        return const FakeResponse(200, {
          'trashed': 2,
          'failed': <Object>[],
        });
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Select a.txt'));
    await tester.tap(find.byTooltip('Select b.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete selected'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 2 items?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(deleteBody, {
      'paths': ['a.txt', 'b.txt'],
    });
    expect(find.text('Moved 2 items to trash.'), findsOneWidget);
  });

  testWidgets('rename posts from and to paths', (tester) async {
    Object? renameBody;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt')]
      }),
      'POST /api/v1/shares/1/rename': (o) {
        renameBody = o.data;
        return const FakeResponse(200, {'from': 'a.txt', 'to': 'b.txt'});
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'b.txt');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(renameBody, {'from': 'a.txt', 'to': 'b.txt'});
  });

  testWidgets('the action sheet stars an item and refreshes folder meta',
      (tester) async {
    var starred = false;
    Object? favBody;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt')]
      }),
      'GET /api/v1/organize/folder': (o) => FakeResponse(200, {
            'favorites': starred ? ['a.txt'] : <String>[],
            'item_tags': <String, Object>{},
          }),
      'POST /api/v1/favorites': (o) {
        favBody = o.data;
        starred = true;
        return const FakeResponse(200, {'ok': true});
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Star'));
    await tester.pumpAndSettle();
    expect(favBody, {'share_id': 1, 'path': 'a.txt'});
    expect(find.byTooltip('Starred'), findsOneWidget);
    expect(find.text('Starred 1 item.'), findsOneWidget);
  });

  testWidgets('multi-select stars every selected path', (tester) async {
    final bodies = <Object?>[];
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt'), entry('b.txt')]
      }),
      'POST /api/v1/favorites': (o) {
        bodies.add(o.data);
        return const FakeResponse(200, {'ok': true});
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Select a.txt'));
    await tester.tap(find.byTooltip('Select b.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Star selected'));
    await tester.pumpAndSettle();
    expect(bodies, [
      {'share_id': 1, 'path': 'a.txt'},
      {'share_id': 1, 'path': 'b.txt'},
    ]);
  });

  testWidgets('multi-select applies a tag to every selected path',
      (tester) async {
    final tagBodies = <Object?>[];
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt'), entry('b.txt')]
      }),
      'GET /api/v1/tags': json({
        'tags': [
          {'id': 7, 'name': 'Work', 'color': 'emerald', 'count': 0},
        ],
      }),
      'POST /api/v1/tags/7/items': (o) {
        tagBodies.add(o.data);
        final body = o.data as Map;
        return FakeResponse(200, {'ok': true, 'path': body['path']});
      },
      'GET /api/v1/organize/folder': (o) => FakeResponse(200, {
            'favorites': <String>[],
            'item_tags': {
              for (final body in tagBodies)
                (body as Map)['path'] as String: [
                  {'id': 7, 'name': 'Work', 'color': 'emerald'},
                ],
            },
          }),
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Select a.txt'));
    await tester.tap(find.byTooltip('Select b.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tag selected'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect(tagBodies, [
      {'share_id': 1, 'path': 'a.txt'},
      {'share_id': 1, 'path': 'b.txt'},
    ]);
    expect(find.byTooltip('Work'), findsNWidgets(2));
  });

  testWidgets(
      'the Favorites button opens starred items and a folder opens there',
      (tester) async {
    final paths = <String>[];
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': (o) {
        paths.add('${o.queryParameters['path']}');
        return const FakeResponse(200, {'path': '', 'entries': <Object>[]});
      },
      'GET /api/v1/favorites': json({
        'items': [
          {
            'share_id': 1,
            'share_name': 'Media',
            'path': 'Docs',
            'name': 'Docs',
            'is_dir': true,
            'size': 0,
            'modified_at': '',
            'created_at': '2026-03-06T10:00:00Z',
          },
        ],
      }),
      'GET /api/v1/tags': json({'tags': <Object>[]}),
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Favorites'));
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesScreen), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(FavoritesScreen), matching: find.text('Docs')));
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesScreen), findsNothing);
    expect(paths.last, 'Docs');
  });

  testWidgets(
      'the action sheet creates a download share link with password and expiry',
      (tester) async {
    Object? body;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt')]
      }),
      'POST /api/v1/share-links': (o) {
        body = o.data;
        return const FakeResponse(201, {
          'token': 'tok1',
          'share_id': 1,
          'share_name': 'Media',
          'path': 'a.txt',
          'mode': 'download',
          'has_password': true,
          'expires_at': '2026-03-07T10:00:00Z',
          'downloads': 0,
          'created_at': '2026-03-06T10:00:00Z',
        });
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share link'));
    await tester.pumpAndSettle();
    expect(find.text('Download link'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'pw');
    await tester.enterText(find.byType(TextField).at(1), '48');
    await tester.tap(find.widgetWithText(TextButton, 'Create link'));
    await tester.pumpAndSettle();
    expect(body, {
      'share_id': 1,
      'path': 'a.txt',
      'mode': 'download',
      'password': 'pw',
      'expires_in_hours': 48,
    });
    expect(find.textContaining('Created download link for “a.txt”'), findsOneWidget);
    expect(find.textContaining('expires in 48 hours'), findsOneWidget);
  });

  testWidgets('a folder share link defaults to upload mode', (tester) async {
    Object? body;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('Docs', dir: true, size: 0)],
      }),
      'POST /api/v1/share-links': (o) {
        body = o.data;
        return const FakeResponse(201, {
          'token': 'tok2',
          'share_id': 1,
          'share_name': 'Media',
          'path': 'Docs',
          'mode': 'upload',
          'has_password': false,
          'expires_at': null,
          'downloads': 0,
          'created_at': '2026-03-06T10:00:00Z',
        });
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for Docs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share link'));
    await tester.pumpAndSettle();
    expect(find.text('Upload drop link'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Create link'));
    await tester.pumpAndSettle();
    expect(body, {'share_id': 1, 'path': 'Docs', 'mode': 'upload'});
    expect(find.textContaining('Created upload link for “Docs”'), findsOneWidget);
    expect(find.textContaining('does not expire'), findsOneWidget);
  });

  testWidgets('changing the share link type in the dialog is the type that is sent', (tester) async {
    Object? body;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt')]
      }),
      'POST /api/v1/share-links': (o) {
        body = o.data;
        return const FakeResponse(201, {
          'token': 'tok3',
          'share_id': 1,
          'share_name': 'Media',
          'path': 'a.txt',
          'mode': 'upload',
          'has_password': false,
          'expires_at': null,
          'downloads': 0,
          'created_at': '2026-03-06T10:00:00Z',
        });
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload drop link').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Create link'));
    await tester.pumpAndSettle();
    expect((body as Map)['mode'], 'upload');
  });

  for (final bad in ['abc', '0', '-5', '1.5']) {
    testWidgets('an invalid expiry "$bad" creates no link instead of a link that never expires', (tester) async {
      var posts = 0;
      final h = Harness({
        'GET /api/v1/shares': json([share(1, 'Media')]),
        'GET /api/v1/shares/1/files': json({
          'path': '',
          'entries': [entry('a.txt')]
        }),
        'POST /api/v1/share-links': (o) {
          posts++;
          return const FakeResponse(500, {'error': 'unexpected'});
        },
      });
      await pumpFiles(tester, h);
      await tester.tap(find.byTooltip('Actions for a.txt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share link'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), bad);
      await tester.tap(find.widgetWithText(TextButton, 'Create link'));
      await tester.pumpAndSettle();
      expect(posts, 0);
      expect(find.textContaining('No link was created'), findsOneWidget);
    });
  }

  test('safeLocalFileName keeps a name inside its folder', () {
    expect(safeLocalFileName('../../etc/passwd', fallback: 'x'), '.._.._etc_passwd'.replaceFirst(RegExp(r'^\.+'), ''));
    expect(safeLocalFileName('..', fallback: 'x'), 'x');
    expect(safeLocalFileName('.', fallback: 'x'), 'x');
    expect(safeLocalFileName('  ', fallback: 'x'), 'x');
    expect(safeLocalFileName(r'C:\Windows\a.txt', fallback: 'x'), 'C__Windows_a.txt');
    expect(safeLocalFileName('Holiday photos', fallback: 'x'), 'Holiday photos');
    expect(safeLocalFileName('a\x00b', fallback: 'x'), 'a_b');
  });

  testWidgets('the Share links button opens the link list', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': <Object>[]}),
      'GET /api/v1/share-links': json({'links': <Object>[]}),
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Share links'));
    await tester.pumpAndSettle();
    expect(find.byType(ShareLinksScreen), findsOneWidget);
    expect(find.textContaining('No share links yet'), findsOneWidget);
  });

  test('isAudioName and isTextPreviewName match the web patterns', () {
    for (final name in [
      'a.mp3',
      'a.M4A',
      'a.wav',
      'a.flac',
      'a.ogg',
      'a.aac'
    ]) {
      expect(isAudioName(name), isTrue, reason: name);
    }
    for (final name in ['a.mp4', 'a.txt', 'mp3']) {
      expect(isAudioName(name), isFalse, reason: name);
    }
    for (final name in [
      'a.txt',
      'a.MD',
      'a.json',
      'a.tsx',
      'a.yml',
      'a.yaml'
    ]) {
      expect(isTextPreviewName(name), isTrue, reason: name);
    }
    for (final name in ['a.jpg', 'a.pdf', 'a.zip', 'txt']) {
      expect(isTextPreviewName(name), isFalse, reason: name);
    }
  });

  testWidgets('tapping an audio file opens the audio player', (tester) async {
    final h = harness(entries: [entry('song.mp3')]);
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(
        body: FilesScreen(
            api: h.api, videoBackendFactory: (_, __) => _StubBackend()))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('song.mp3'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AudioPlayerScreen), findsOneWidget);
  });

  testWidgets('tapping a text file opens the text preview', (tester) async {
    Map<String, dynamic>? query;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('notes.md')]
      }),
      'GET /api/v1/preview/text': (o) {
        query = o.queryParameters;
        return const FakeResponse(200, {
          'name': 'notes.md',
          'path': 'notes.md',
          'size': 5,
          'truncated': false,
          'content': 'hello text',
        });
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.text('notes.md'));
    await tester.pumpAndSettle();
    expect(find.byType(TextPreviewScreen), findsOneWidget);
    expect(query, {'share_id': 1, 'path': 'notes.md'});
    expect(
        find.textContaining('hello text', findRichText: true), findsOneWidget);
  });

  testWidgets('the action sheet adds a file to a chosen album', (tester) async {
    Object? body;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.jpg')]
      }),
      'GET /api/v1/albums': json({
        'albums': [
          {
            'id': 3,
            'name': 'Trip',
            'description': '',
            'created_at': '',
            'count': 0
          },
        ],
      }),
      'POST /api/v1/albums/3/items': (o) {
        body = o.data;
        return const FakeResponse(200, {'ok': true});
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.jpg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to album'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trip'));
    await tester.pumpAndSettle();
    expect(body, {'share_id': 1, 'path': 'a.jpg'});
    expect(find.text('Added 1 item to “Trip”.'), findsOneWidget);
  });

  testWidgets('multi-select adds every selected file to a playlist',
      (tester) async {
    final bodies = <Object?>[];
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.mp3'), entry('b.mp3')]
      }),
      'GET /api/v1/playlists': json({
        'playlists': [
          {'id': 4, 'name': 'Mix', 'created_at': '', 'count': 0},
        ],
      }),
      'POST /api/v1/playlists/4/items': (o) {
        bodies.add(o.data);
        return const FakeResponse(200, {'ok': true});
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Select a.mp3'));
    await tester.tap(find.byTooltip('Select b.mp3'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add to playlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mix'));
    await tester.pumpAndSettle();
    expect(bodies, [
      {'share_id': 1, 'path': 'a.mp3'},
      {'share_id': 1, 'path': 'b.mp3'},
    ]);
    expect(find.text('Added 2 items to “Mix”.'), findsOneWidget);
  });

  testWidgets('with no albums the picker points at Collections',
      (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.jpg')]
      }),
      'GET /api/v1/albums': json({'albums': <Object>[]}),
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.jpg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to album'));
    await tester.pumpAndSettle();
    expect(
        find.text('No albums yet. Create one in Collections.'), findsOneWidget);
  });

  testWidgets('Collections opens, and choosing an item jumps to its folder',
      (tester) async {
    final paths = <String>[];
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': (o) {
        paths.add('${o.queryParameters['path']}');
        return const FakeResponse(200, {'path': '', 'entries': []});
      },
      'GET /api/v1/albums': json({
        'albums': [
          {
            'id': 3,
            'name': 'Trip',
            'description': '',
            'created_at': '',
            'count': 1
          },
        ],
      }),
      'GET /api/v1/playlists': json({'playlists': <Object>[]}),
      'GET /api/v1/albums/3/items': json({
        'items': [
          {
            'share_id': 1,
            'share_name': 'Media',
            'path': 'Trips/a.jpg',
            'name': 'a.jpg',
            'added_at': '',
          },
        ],
      }),
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Collections'));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionsScreen), findsOneWidget);
    await tester.tap(find.text('Trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('a.jpg'));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionsScreen), findsNothing);
    expect(paths.last, 'Trips');
  });

  testWidgets('renaming a folder inside a subfolder keeps its parent path',
      (tester) async {
    Object? renameBody;
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': (o) {
        final path = o.queryParameters['path'];
        if (path == 'Docs') {
          return FakeResponse(200, {
            'path': 'Docs',
            'entries': [
              {...entry('Old', dir: true), 'path': 'Docs/Old'}
            ],
          });
        }
        return FakeResponse(200, {
          'path': '',
          'entries': [
            {...entry('Docs', dir: true), 'path': 'Docs'}
          ],
        });
      },
      'POST /api/v1/shares/1/rename': (o) {
        renameBody = o.data;
        return const FakeResponse(200, {'from': 'Docs/Old', 'to': 'Docs/New'});
      },
    });
    await pumpFiles(tester, h);
    await tester.tap(find.text('Docs'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions for Old'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' New ');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(renameBody, {'from': 'Docs/Old', 'to': 'Docs/New'});
  });

  testWidgets('a rename conflict shows the server message', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('a.txt')]
      }),
      'POST /api/v1/shares/1/rename':
          json({'error': 'destination already exists'}, 409),
    });
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'b.txt');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('destination already exists'), findsOneWidget);
  });

  testWidgets('read-only shares do not offer Rename', (tester) async {
    final h = harness(
        entries: [entry('a.txt')],
        theShare: share(1, 'Media', writable: false));
    await pumpFiles(tester, h);
    await tester.tap(find.byTooltip('Actions for a.txt'));
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsNothing);
    expect(find.text('Copy'), findsOneWidget);
  });
}
