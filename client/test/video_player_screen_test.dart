import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/video_player_screen.dart';
import 'package:pocket_nas/services/video_backend.dart';

import 'support/fakes.dart';

class FakeVideoBackend extends ValueNotifier<VideoState> implements VideoBackend {
  FakeVideoBackend() : super(const VideoState());

  Object? initializeError;
  Object? playError;
  Completer<void>? seekGate;
  final calls = <String>[];
  Duration? lastSeek;
  bool disposed = false;

  @override
  Future<void> initialize() async {
    calls.add('initialize');
    if (initializeError != null) {
      throw initializeError!;
    }
    value = const VideoState(initialized: true, duration: Duration(minutes: 2, seconds: 5), position: Duration(seconds: 42), aspectRatio: 16 / 9);
  }

  @override
  Future<void> play() async {
    calls.add('play');
    if (playError != null) {
      throw playError!;
    }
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
    await seekGate?.future;
    value = value.copyWith(position: position);
  }

  @override
  Widget buildView() => const SizedBox(key: Key('fake-video'), width: 160, height: 90);

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

const convertPath = '/api/v1/shares/3/convert';
const statusPath = '/api/v1/shares/3/convert-status';

Map<String, Object?> convertBody(String state, {int? percent, int? eta, String? error}) => {
      'state': state,
      'percent': percent,
      'eta_seconds': eta,
      'error': error,
    };

/// A server whose conversion has already finished, so the converted stream opens at once.
Map<String, FakeResponse Function(RequestOptions)> readyServer() => {
      'POST $convertPath': json(convertBody('ready', percent: 100, eta: 0)),
      'GET $statusPath': json(convertBody('ready', percent: 100, eta: 0)),
      'DELETE $convertPath': json(convertBody('idle')),
    };

class Opened {
  Uri? url;
  Map<String, String>? headers;
}

Future<FakeVideoBackend> pumpPlayer(
  WidgetTester tester, {
  Object? initializeError,
  Object? playError,
  Completer<void>? seekGate,
  Opened? opened,
  List<Uri>? openedUrls,
  List<FakeVideoBackend>? backends,
  String path = 'Trips/clip.mp4',
  String name = 'clip.mp4',
  bool transcodingAvailable = false,
  Future<void> Function()? onDownload,
  bool settle = true,
  Harness? harness,
  bool reduced = true,
  bool wide = false,
}) async {
  if (wide) {
    desktopSize(tester, 1300);
  } else {
    phoneSize(tester);
  }
  if (reduced) reduceMotion(tester);
  final fake = FakeVideoBackend()
    ..initializeError = initializeError
    ..playError = playError
    ..seekGate = seekGate;
  final fakes = backends == null || backends.isEmpty ? [fake] : backends;
  var attempt = 0;
  final h = harness ?? Harness(readyServer());
  await tester.pumpWidget(
    app(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => VideoPlayerScreen(
                    api: h.api,
                    shareId: 3,
                    path: path,
                    name: name,
                    transcodingAvailable: transcodingAvailable,
                    pollInterval: const Duration(seconds: 1),
                    onDownload: onDownload ?? () async {},
                    backendFactory: (url, headers) {
                      opened?.url = url;
                      opened?.headers = headers;
                      openedUrls?.add(url);
                      final picked = attempt < fakes.length ? attempt : fakes.length - 1;
                      attempt++;
                      return fakes[picked];
                    },
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return fakes.first;
}

void main() {
  conversionTests();
  testWidgets('shows a spinner until initialized', (tester) async {
    final fake = await pumpPlayer(tester, settle: false);
    fake.value = const VideoState();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('fake-video')), findsNothing);
  });

  testWidgets('initializes then shows the video, controls and name', (tester) async {
    final fake = await pumpPlayer(tester);
    expect(fake.calls, contains('initialize'));
    expect(find.byKey(const Key('fake-video')), findsOneWidget);
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('starts playing on its own, then pause and play buttons call the backend', (tester) async {
    final fake = await pumpPlayer(tester);
    expect(fake.calls, ['initialize', 'play']);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(fake.calls.last, 'pause');
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(fake.calls.last, 'play');
  });

  testWidgets('dragging the seek bar seeks', (tester) async {
    final fake = await pumpPlayer(tester);
    await tester.drag(find.byType(Slider), const Offset(120, 0));
    await tester.pump();
    expect(fake.calls, contains('seekTo'));
    expect(fake.lastSeek, isNotNull);
    expect(fake.lastSeek!, greaterThan(const Duration(seconds: 42)));
  });

  testWidgets('shows elapsed and total time', (tester) async {
    await pumpPlayer(tester);
    expect(find.text('0:42 / 2:05'), findsOneWidget);
  });

  testWidgets('an initialize failure shows the error and Download instead', (tester) async {
    await pumpPlayer(tester, initializeError: Exception('boom'));
    expect(find.text("This video can't be played here."), findsOneWidget);
    expect(find.text('Download instead'), findsOneWidget);
    expect(find.byKey(const Key('fake-video')), findsNothing);
  });

  testWidgets('a backend error after playback starts shows the error state', (tester) async {
    final fake = await pumpPlayer(tester);
    fake.value = fake.value.copyWith(error: 'HTTP 401');
    await tester.pump();
    expect(find.text("This video can't be played here."), findsOneWidget);
    expect(find.text('Download instead'), findsOneWidget);
  });

  testWidgets('Download instead calls onDownload', (tester) async {
    var downloads = 0;
    await pumpPlayer(tester, initializeError: Exception('x'), onDownload: () async => downloads++);
    await tester.tap(find.text('Download instead'));
    await tester.pump();
    expect(downloads, 1);
  });

  testWidgets('passes the stream url and the bearer header to the backend factory', (tester) async {
    final opened = Opened();
    await pumpPlayer(tester, opened: opened);
    expect(opened.url!.path, '/api/v1/shares/3/download');
    expect(opened.url!.queryParameters, {'path': 'Trips/clip.mp4', 'inline': 'true'});
    expect(opened.headers, {'Authorization': 'Bearer tok'});
  });

  testWidgets('the back button returns to the previous screen', (tester) async {
    await pumpPlayer(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    expect(find.byType(VideoPlayerScreen), findsNothing);
  });

  testWidgets('leaving disposes the backend', (tester) async {
    final fake = await pumpPlayer(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(fake.disposed, isTrue);
  });

  testWidgets('the seek bar stays where it was dropped until the seek finishes', (tester) async {
    final gate = Completer<void>();
    final fake = await pumpPlayer(tester, seekGate: gate);
    double sliderValue() => tester.widget<Slider>(find.byType(Slider)).value;
    final before = sliderValue();
    expect(before, 42000);
    await tester.drag(find.byType(Slider), const Offset(120, 0));
    await tester.pump();
    final dropped = sliderValue();
    expect(dropped, greaterThan(before), reason: 'must not snap back to the old position while seeking');
    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(sliderValue(), fake.value.position.inMilliseconds.toDouble());
  });

  testWidgets('a play that fails after loading shows the error state instead of crashing', (tester) async {
    await pumpPlayer(tester, playError: Exception('cannot play'));
    expect(tester.takeException(), isNull);
    expect(find.text("This video can't be played here."), findsOneWidget);
    expect(find.text('Download instead'), findsOneWidget);
  });

  testWidgets('falls back to the converted stream when direct playback fails', (tester) async {
    final first = FakeVideoBackend()..initializeError = Exception('unsupported codec');
    final second = FakeVideoBackend();
    final urls = <Uri>[];
    await pumpPlayer(
      tester,
      path: 'Trips/clip.mp4',
      name: 'clip.mp4',
      transcodingAvailable: true,
      backends: [first, second],
      openedUrls: urls,
    );
    expect(urls, hasLength(2));
    expect(urls[0].path, '/api/v1/shares/3/download');
    expect(urls[0].queryParameters, {'path': 'Trips/clip.mp4', 'inline': 'true'});
    expect(urls[1].path, '/api/v1/shares/3/stream');
    expect(urls[1].queryParameters, {'path': 'Trips/clip.mp4'});
    expect(first.disposed, isTrue);
    expect(second.calls, ['initialize', 'play']);
    expect(find.byKey(const Key('fake-video')), findsOneWidget);
    expect(find.text("This video can't be played here."), findsNothing);
  });

  testWidgets('falls back when the direct stream errors after playback starts', (tester) async {
    final first = FakeVideoBackend();
    final second = FakeVideoBackend();
    final urls = <Uri>[];
    await pumpPlayer(
      tester,
      path: 'Trips/clip.mov',
      name: 'clip.mov',
      transcodingAvailable: true,
      backends: [first, second],
      openedUrls: urls,
    );
    first.value = first.value.copyWith(error: 'HTTP 415');
    await tester.pumpAndSettle();
    expect(urls.map((u) => u.path), ['/api/v1/shares/3/download', '/api/v1/shares/3/stream']);
    expect(first.disposed, isTrue);
    expect(second.calls, ['initialize', 'play']);
    expect(find.text("This video can't be played here."), findsNothing);
  });

  testWidgets('opens MKV straight from the converted stream when transcoding is available', (tester) async {
    final fake = FakeVideoBackend();
    final urls = <Uri>[];
    await pumpPlayer(
      tester,
      path: 'Movies/film.mkv',
      name: 'film.mkv',
      transcodingAvailable: true,
      backends: [fake],
      openedUrls: urls,
    );
    expect(urls.single.path, '/api/v1/shares/3/stream');
    expect(urls.single.queryParameters, {'path': 'Movies/film.mkv'});
    expect(fake.calls, ['initialize', 'play']);
    expect(find.byKey(const Key('fake-video')), findsOneWidget);
  });

  testWidgets('shows the download fallback when direct and converted playback both fail', (tester) async {
    final first = FakeVideoBackend()..initializeError = Exception('direct failed');
    final second = FakeVideoBackend()..initializeError = Exception('converted failed');
    final urls = <Uri>[];
    await pumpPlayer(
      tester,
      path: 'Movies/clip.mp4',
      name: 'clip.mp4',
      transcodingAvailable: true,
      backends: [first, second],
      openedUrls: urls,
    );
    expect(urls, hasLength(2));
    expect(urls[0].path, '/api/v1/shares/3/download');
    expect(urls[1].path, '/api/v1/shares/3/stream');
    expect(first.disposed, isTrue);
    expect(second.calls, ['initialize']);
    expect(find.text("This video can't be played here."), findsOneWidget);
    expect(find.text('Download instead'), findsOneWidget);
  });

  testWidgets('AVI goes straight to the converted stream and fails without retrying direct', (tester) async {
    final first = FakeVideoBackend()..initializeError = Exception('converted failed');
    final urls = <Uri>[];
    await pumpPlayer(
      tester,
      path: 'Movies/film.avi',
      name: 'film.avi',
      transcodingAvailable: true,
      backends: [first],
      openedUrls: urls,
    );
    expect(urls.single.path, '/api/v1/shares/3/stream');
    expect(find.text("This video can't be played here."), findsOneWidget);
  });

  testWidgets('without transcoding a direct video never calls the converted stream', (tester) async {
    final fake = FakeVideoBackend()..initializeError = Exception('no');
    final urls = <Uri>[];
    await pumpPlayer(tester, backends: [fake], openedUrls: urls);
    expect(urls, hasLength(1));
    expect(urls.single.path, '/api/v1/shares/3/download');
    expect(find.text("This video can't be played here."), findsOneWidget);
  });
}

/// A server whose conversion advances through [steps], one per status check. The first
/// step answers the POST that starts it.
class SlowServer {
  SlowServer(this.steps);

  final List<Map<String, Object?>> steps;
  int _next = 0;
  int starts = 0;
  int cancels = 0;

  Harness harness() => Harness({
        'POST $convertPath': (_) {
          starts++;
          _next = 1;
          return FakeResponse(202, steps.first);
        },
        'GET $statusPath': (_) {
          final step = steps[_next < steps.length ? _next : steps.length - 1];
          _next++;
          return FakeResponse(200, step);
        },
        'DELETE $convertPath': (_) {
          cancels++;
          return FakeResponse(200, convertBody('idle'));
        },
      });
}

/// Lets the fake server's answers (a few async hops through Dio) reach the screen.
Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 5));
  }
}

/// Closes the player and lets the cancel request it sends finish, so no timer is left over.
Future<void> closePlayer(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await flush(tester);
}

Future<void> secs(WidgetTester tester, [int n = 1]) async {
  await tester.pump(Duration(seconds: n));
  await flush(tester);
}

void conversionTests() {
  testWidgets('shows progress and a time estimate, then plays the converted file by itself', (tester) async {
    final server = SlowServer([
      convertBody('converting', percent: 42, eta: 60),
      convertBody('converting', percent: 71, eta: 20),
      convertBody('ready', percent: 100, eta: 0),
    ]);
    final fake = FakeVideoBackend();
    final urls = <Uri>[];
    await pumpPlayer(
      tester,
      path: 'Movies/film.mkv',
      name: 'film.mkv',
      transcodingAvailable: true,
      harness: server.harness(),
      backends: [fake],
      openedUrls: urls,
      settle: false,
    );
    await flush(tester);
    expect(find.text('Converting for playback… 42% (about 1 min left)'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byKey(const Key('conversion-progress'))).value, 0.42);
    expect(find.text('Cancel'), findsOneWidget);
    // Nothing is loaded from the stream while it converts.
    expect(urls, isEmpty);
    expect(find.byType(Slider), findsNothing);

    await secs(tester);
    expect(find.text('Converting for playback… 71% (about 20 sec left)'), findsOneWidget);
    expect(urls, isEmpty);

    await secs(tester);
    expect(urls, hasLength(1));
    expect(urls.single.path, '/api/v1/shares/3/stream');
    expect(urls.single.queryParameters, {'path': 'Movies/film.mkv'});
    expect(fake.calls, ['initialize', 'play']);
    expect(find.byKey(const Key('fake-video')), findsOneWidget);
    expect(find.textContaining('Converting for playback'), findsNothing);
    expect(find.text('Cancel'), findsNothing);
    expect(server.cancels, 0);
    expect(server.starts, 1);
  });

  testWidgets('a file converted earlier plays at once', (tester) async {
    final urls = <Uri>[];
    final fake = FakeVideoBackend();
    await pumpPlayer(tester, path: 'a.mkv', name: 'a.mkv', transcodingAvailable: true, backends: [fake], openedUrls: urls);
    expect(urls.single.path, '/api/v1/shares/3/stream');
    expect(fake.calls, ['initialize', 'play']);
  });

  testWidgets('says when it is queued, and shows an unknown length as a moving bar', (tester) async {
    final server = SlowServer([
      convertBody('queued', percent: 0),
      convertBody('converting'),
    ]);
    await pumpPlayer(
      tester,
      path: 'a.mkv',
      name: 'a.mkv',
      transcodingAvailable: true,
      harness: server.harness(),
      settle: false,
      reduced: false,
    );
    await flush(tester);
    expect(find.text('Waiting for another conversion to finish…'), findsOneWidget);
    await secs(tester);
    expect(find.text('Converting for playback…'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byKey(const Key('conversion-progress'))).value, isNull);
    await closePlayer(tester);
  });

  testWidgets('with reduced motion an unknown length is a calm static bar', (tester) async {
    final server = SlowServer([convertBody('converting')]);
    await pumpPlayer(tester, path: 'a.mkv', name: 'a.mkv', transcodingAvailable: true, harness: server.harness(), settle: false);
    await flush(tester);
    expect(find.text('Converting for playback…'), findsOneWidget);
    expect(find.byKey(const Key('conversion-progress')), findsNothing);
    final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.value, 1);
    await closePlayer(tester);
  });

  testWidgets('Cancel stops the conversion and offers to retry or download', (tester) async {
    final server = SlowServer([convertBody('converting', percent: 10, eta: 90)]);
    var downloads = 0;
    final urls = <Uri>[];
    await pumpPlayer(
      tester,
      path: 'a.mkv',
      name: 'a.mkv',
      transcodingAvailable: true,
      harness: server.harness(),
      onDownload: () async => downloads++,
      openedUrls: urls,
      settle: false,
    );
    await flush(tester);
    await tester.tap(find.text('Cancel'));
    await flush(tester);
    expect(server.cancels, 1);
    expect(find.text('Conversion cancelled.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    // Polling has stopped.
    await secs(tester, 3);
    expect(server.cancels, 1);

    await tester.tap(find.text('Download original instead'));
    await flush(tester);
    expect(downloads, 1);

    await tester.tap(find.text('Try again'));
    await flush(tester);
    expect(server.starts, 2);
    expect(find.text('Converting for playback… 10% (about 2 min left)'), findsOneWidget);
    expect(urls, isEmpty);
    await closePlayer(tester);
  });

  testWidgets('leaving the player while it converts cancels the conversion', (tester) async {
    final server = SlowServer([convertBody('converting', percent: 10, eta: 90)]);
    await pumpPlayer(tester, path: 'a.mkv', name: 'a.mkv', transcodingAvailable: true, harness: server.harness(), settle: false);
    await flush(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await flush(tester);
    expect(find.byType(VideoPlayerScreen), findsNothing);
    expect(server.cancels, 1);
  });

  testWidgets('leaving after it finished does not cancel anything', (tester) async {
    final server = SlowServer([convertBody('ready', percent: 100, eta: 0)]);
    await pumpPlayer(tester, path: 'a.mkv', name: 'a.mkv', transcodingAvailable: true, harness: server.harness());
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(server.cancels, 0);
  });

  testWidgets('a failed conversion shows why and falls back to downloading the original', (tester) async {
    final server = SlowServer([
      convertBody('converting', percent: 5),
      convertBody('failed', error: 'could not convert video'),
    ]);
    var downloads = 0;
    await pumpPlayer(
      tester,
      path: 'a.mkv',
      name: 'a.mkv',
      transcodingAvailable: true,
      harness: server.harness(),
      onDownload: () async => downloads++,
      settle: false,
    );
    await flush(tester);
    await secs(tester);
    expect(find.text('Could not convert this video. could not convert video'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Download original instead'));
    await flush(tester);
    expect(downloads, 1);
    // A failed conversion has nothing left to cancel on leaving.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(server.cancels, 0);
  });

  testWidgets('a video the server cannot convert has no retry', (tester) async {
    final server = SlowServer([convertBody('unsupported', error: 'video conversion is not available')]);
    await pumpPlayer(tester, path: 'a.mkv', name: 'a.mkv', transcodingAvailable: true, harness: server.harness(), settle: false);
    await flush(tester);
    expect(find.textContaining('video conversion is not available'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Download original instead'), findsOneWidget);
  });

  testWidgets('a direct format that fails to play is converted with progress', (tester) async {
    final server = SlowServer([
      convertBody('converting', percent: 30, eta: 30),
      convertBody('ready', percent: 100, eta: 0),
    ]);
    final first = FakeVideoBackend()..initializeError = Exception('unsupported codec');
    final second = FakeVideoBackend();
    final urls = <Uri>[];
    await pumpPlayer(
      tester,
      path: 'Trips/clip.mp4',
      name: 'clip.mp4',
      transcodingAvailable: true,
      harness: server.harness(),
      backends: [first, second],
      openedUrls: urls,
      settle: false,
    );
    await flush(tester);
    expect(urls.map((u) => u.path), ['/api/v1/shares/3/download']);
    expect(first.disposed, isTrue);
    expect(find.text('Converting for playback… 30% (about 30 sec left)'), findsOneWidget);
    await secs(tester);
    expect(urls.map((u) => u.path), ['/api/v1/shares/3/download', '/api/v1/shares/3/stream']);
    expect(second.calls, ['initialize', 'play']);
    expect(find.text("This video can't be played here."), findsNothing);
  });

  testWidgets('the progress panel fits a wide desktop window', (tester) async {
    final server = SlowServer([convertBody('converting', percent: 55, eta: 3700)]);
    await pumpPlayer(
      tester,
      path: 'a.mkv',
      name: 'a.mkv',
      transcodingAvailable: true,
      harness: server.harness(),
      settle: false,
      wide: true,
    );
    await flush(tester);
    expect(find.text('Converting for playback… 55% (about 1 h 2 min left)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await closePlayer(tester);
  });
}
