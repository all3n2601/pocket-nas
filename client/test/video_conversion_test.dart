import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/services/video_conversion.dart';

import 'support/fakes.dart';

Map<String, Object?> body(String state, {int? percent, int? eta, String? error}) =>
    {'state': state, 'percent': percent, 'eta_seconds': eta, 'error': error};

/// Lets the fake server's answers (a few async hops through Dio) arrive.
Future<void> flush() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('ConvertStatus', () {
    test('reads the server fields, including nulls', () {
      final s = ConvertStatus.fromJson(body('converting', percent: 42, eta: 60));
      expect(s.state, ConvertState.converting);
      expect(s.percent, 42);
      expect(s.etaSeconds, 60);
      expect(s.error, isNull);
      final idle = ConvertStatus.fromJson(body('idle'));
      expect(idle.percent, isNull);
      expect(ConvertStatus.fromJson(body('failed', error: 'x')).error, 'x');
      expect(ConvertStatus.fromJson(const {'state': 'something-new'}).state, ConvertState.idle);
    });
  });

  group('wording', () {
    test('formatEta', () {
      expect(formatEta(null), isNull);
      expect(formatEta(-3), isNull);
      expect(formatEta(2), 'a few seconds left');
      expect(formatEta(12), 'about 15 sec left');
      expect(formatEta(60), 'about 1 min left');
      expect(formatEta(75), 'about 2 min left');
      expect(formatEta(3600), 'about 1 h left');
      expect(formatEta(5400), 'about 1 h 30 min left');
    });

    test('conversionLabel', () {
      expect(conversionLabel(null), 'Converting for playback…');
      expect(
        conversionLabel(const ConvertStatus(state: ConvertState.converting, percent: 42, etaSeconds: 60)),
        'Converting for playback… 42% (about 1 min left)',
      );
      expect(conversionLabel(const ConvertStatus(state: ConvertState.converting, percent: 7)), 'Converting for playback… 7%');
      expect(conversionLabel(const ConvertStatus(state: ConvertState.queued)), 'Waiting for another conversion to finish…');
    });
  });

  group('api', () {
    test('uses the convert routes with the path in the query', () async {
      final seen = <String>[];
      final h = Harness({
        'POST /api/v1/shares/2/convert': (o) {
          seen.add('POST ${o.uri.queryParameters['path']}');
          return FakeResponse(202, body('converting', percent: 1));
        },
        'GET /api/v1/shares/2/convert-status': (o) {
          seen.add('GET ${o.uri.queryParameters['path']}');
          return FakeResponse(200, body('ready', percent: 100, eta: 0));
        },
        'DELETE /api/v1/shares/2/convert': (o) {
          seen.add('DELETE ${o.uri.queryParameters['path']}');
          return FakeResponse(200, body('idle'));
        },
      });
      expect((await h.api.startConvert(2, 'Movies/a b.mkv')).state, ConvertState.converting);
      expect((await h.api.convertStatus(2, 'Movies/a b.mkv')).state, ConvertState.ready);
      expect((await h.api.cancelConvert(2, 'Movies/a b.mkv')).state, ConvertState.idle);
      expect(seen, ['POST Movies/a b.mkv', 'GET Movies/a b.mkv', 'DELETE Movies/a b.mkv']);
    });
  });

  group('VideoConversion', () {
    VideoConversion make(Harness h) => VideoConversion(
          api: h.api,
          shareId: 2,
          path: 'a.mkv',
          pollInterval: const Duration(milliseconds: 5),
        );

    test('follows the job to ready and then stops asking', () async {
      var polls = 0;
      final h = Harness({
        'POST /api/v1/shares/2/convert': json(body('queued', percent: 0), 202),
        'GET /api/v1/shares/2/convert-status': (_) {
          polls++;
          return FakeResponse(200, polls < 3 ? body('converting', percent: polls * 30, eta: 10) : body('ready', percent: 100, eta: 0));
        },
      });
      final c = make(h);
      final phases = <ConversionPhase>[];
      c.addListener(() => phases.add(c.phase));
      await c.start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.phase, ConversionPhase.ready);
      expect(phases.last, ConversionPhase.ready);
      expect(phases.where((p) => p == ConversionPhase.ready), hasLength(1));
      final asked = polls;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(polls, asked, reason: 'no polling after it finished');
      c.dispose();
      await flush();
      expect(h.adapter.requests.where((r) => r.startsWith('DELETE')), isEmpty, reason: 'nothing to cancel when done');
    });

    test('ready on the first answer needs no polling', () async {
      final h = Harness({'POST /api/v1/shares/2/convert': json(body('ready', percent: 100, eta: 0))});
      final c = make(h);
      await c.start();
      expect(c.phase, ConversionPhase.ready);
      expect(h.adapter.requests, ['POST /api/v1/shares/2/convert']);
      c.dispose();
    });

    test('dispose cancels a conversion that is still running', () async {
      final h = Harness({
        'POST /api/v1/shares/2/convert': json(body('converting', percent: 1), 202),
        'GET /api/v1/shares/2/convert-status': json(body('converting', percent: 2)),
        'DELETE /api/v1/shares/2/convert': json(body('idle')),
      });
      final c = make(h);
      await c.start();
      c.dispose();
      await flush();
      expect(h.adapter.requests.where((r) => r.startsWith('DELETE')), hasLength(1));
    });

    test('cancel stops polling and tells the server once', () async {
      final h = Harness({
        'POST /api/v1/shares/2/convert': json(body('converting', percent: 1), 202),
        'GET /api/v1/shares/2/convert-status': json(body('converting', percent: 2)),
        'DELETE /api/v1/shares/2/convert': json(body('idle')),
      });
      final c = make(h);
      await c.start();
      await c.cancel();
      expect(c.phase, ConversionPhase.cancelled);
      final asked = h.adapter.requests.length;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(h.adapter.requests.length, asked);
      c.dispose();
      await flush();
      expect(h.adapter.requests.where((r) => r.startsWith('DELETE')), hasLength(1), reason: 'not cancelled twice');
    });

    test('retry starts a fresh attempt after a failure', () async {
      var starts = 0;
      final h = Harness({
        'POST /api/v1/shares/2/convert': (_) {
          starts++;
          return FakeResponse(202, starts == 1 ? body('failed', error: 'could not convert video') : body('ready', percent: 100, eta: 0));
        },
      });
      final c = make(h);
      await c.start();
      expect(c.phase, ConversionPhase.failed);
      expect(c.error, 'could not convert video');
      expect(c.unsupported, isFalse);
      await c.retry();
      expect(c.phase, ConversionPhase.ready);
      expect(c.error, isNull);
      c.dispose();
    });

    test('an unsupported file fails without a retry', () async {
      final h = Harness({'POST /api/v1/shares/2/convert': json(body('unsupported', error: 'not a video file'))});
      final c = make(h);
      await c.start();
      expect(c.phase, ConversionPhase.failed);
      expect(c.unsupported, isTrue);
      expect(c.error, 'not a video file');
      c.dispose();
    });

    test('someone else cancelling it shows as cancelled', () async {
      final h = Harness({
        'POST /api/v1/shares/2/convert': json(body('converting', percent: 5), 202),
        'GET /api/v1/shares/2/convert-status': json(body('idle')),
      });
      final c = make(h);
      await c.start();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(c.phase, ConversionPhase.cancelled);
      c.dispose();
      await flush();
      expect(h.adapter.requests.where((r) => r.startsWith('DELETE')), isEmpty);
    });

    test('rides out one network blip, gives up after repeated failures', () async {
      var polls = 0;
      final h = Harness({
        'POST /api/v1/shares/2/convert': json(body('converting', percent: 5), 202),
        'GET /api/v1/shares/2/convert-status': (_) {
          polls++;
          return polls == 1 ? const FakeResponse(500, {'error': 'oops'}) : FakeResponse(200, body('converting', percent: 10 * polls));
        },
      });
      final c = make(h);
      await c.start();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(c.phase, ConversionPhase.working);
      expect(c.status?.percent, greaterThan(10));
      c.dispose();

      final broken = Harness({
        'POST /api/v1/shares/2/convert': json(body('converting', percent: 5), 202),
        'GET /api/v1/shares/2/convert-status': json({'error': 'down'}, 500),
        'DELETE /api/v1/shares/2/convert': json(body('idle')),
      });
      final d = make(broken);
      await d.start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(d.phase, ConversionPhase.failed);
      expect(d.error, 'Lost contact with the server.');
      d.dispose();
    });

    test('a missing share ends it at once', () async {
      final h = Harness({
        'POST /api/v1/shares/2/convert': json(body('converting'), 202),
        'GET /api/v1/shares/2/convert-status': json({'error': 'not found'}, 404),
      });
      final c = make(h);
      await c.start();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(c.phase, ConversionPhase.failed);
      expect(c.error, 'not found');
      c.dispose();
    });

    test('a start that cannot reach the server fails with a message', () async {
      final h = Harness({});
      final c = make(h);
      await c.start();
      expect(c.phase, ConversionPhase.failed);
      expect(c.error, isNotEmpty);
      c.dispose();
    });
  });
}
