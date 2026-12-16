import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hearth/screens/files_screen.dart';
import 'package:hearth/screens/video_player_screen.dart';
import 'package:hearth/services/video_backend.dart';
import 'package:hearth/widgets/empty_state.dart';
import 'package:hearth/widgets/file_thumb.dart';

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
