import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/audio_player_screen.dart';
import 'package:pocket_nas/services/video_backend.dart';

import 'support/fakes.dart';

class FakeAudioBackend extends ValueNotifier<VideoState>
    implements VideoBackend {
  FakeAudioBackend() : super(const VideoState());

  Object? initializeError;
  final calls = <String>[];
  Duration? lastSeek;
  bool disposed = false;

  @override
  Future<void> initialize() async {
    calls.add('initialize');
    if (initializeError != null) throw initializeError!;
    value = const VideoState(
        initialized: true,
        duration: Duration(minutes: 3, seconds: 20),
        position: Duration(seconds: 5));
  }

  @override
  Future<void> play() async {
    calls.add('play');
    value = value.copyWith(playing: true);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    value = value.copyWith(playing: false);
  }

  @override
  Future<void> seekTo(Duration position) async {
    calls.add('seekTo');
    lastSeek = position;
    value = value.copyWith(position: position);
  }

  @override
  Widget buildView() => const SizedBox();

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

Future<FakeAudioBackend> pumpAudio(
  WidgetTester tester, {
  Object? initializeError,
  Future<void> Function()? onDownload,
  void Function(Uri, Map<String, String>)? onOpen,
}) async {
  phoneSize(tester);
  reduceMotion(tester);
  final fake = FakeAudioBackend()..initializeError = initializeError;
  final h = Harness({});
  await tester.pumpWidget(app(AudioPlayerScreen(
    api: h.api,
    shareId: 2,
    path: 'Music/song.mp3',
    name: 'song.mp3',
    onDownload: onDownload ?? () async {},
    backendFactory: (url, headers) {
      onOpen?.call(url, headers);
      return fake;
    },
  )));
  await tester.pumpAndSettle();
  return fake;
}

void main() {
  testWidgets('initializes, starts playing and shows name and time',
      (tester) async {
    final fake = await pumpAudio(tester);
    expect(fake.calls, ['initialize', 'play']);
    expect(find.text('song.mp3'), findsNWidgets(2));
    expect(find.text('0:05 / 3:20'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
  });

  testWidgets('pause and play buttons call the backend', (tester) async {
    final fake = await pumpAudio(tester);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(fake.calls.last, 'pause');
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(fake.calls.last, 'play');
  });

  testWidgets('dragging the slider seeks forward', (tester) async {
    final fake = await pumpAudio(tester);
    await tester.drag(find.byType(Slider), const Offset(120, 0));
    await tester.pump();
    expect(fake.lastSeek, isNotNull);
    expect(fake.lastSeek!, greaterThan(const Duration(seconds: 5)));
  });

  testWidgets('streams from the download route with the bearer header',
      (tester) async {
    Uri? url;
    Map<String, String>? headers;
    await pumpAudio(tester, onOpen: (u, h) {
      url = u;
      headers = h;
    });
    expect(url!.path, '/api/v1/shares/2/download');
    expect(url!.queryParameters, {'path': 'Music/song.mp3', 'inline': 'true'});
    expect(headers, {'Authorization': 'Bearer tok'});
  });

  testWidgets('a failure offers Download instead', (tester) async {
    var downloads = 0;
    await pumpAudio(tester,
        initializeError: Exception('boom'),
        onDownload: () async => downloads++);
    expect(find.text("This audio can't be played here."), findsOneWidget);
    await tester.tap(find.text('Download instead'));
    await tester.pump();
    expect(downloads, 1);
  });

  testWidgets('leaving the screen disposes the backend', (tester) async {
    final fake = await pumpAudio(tester);
    await tester.pumpWidget(app(const SizedBox()));
    expect(fake.disposed, isTrue);
  });
}
