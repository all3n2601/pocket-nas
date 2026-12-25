import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/activity_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> eventJson({
  int id = 1,
  String actor = 'ada',
  String action = 'user_create',
  String target = 'sam',
  String detail = 'member',
  int hoursAgo = 2,
}) =>
    {
      'id': id,
      'actor': actor,
      'action': action,
      'target': target,
      'detail': detail,
      'created_at': DateTime.now()
          .toUtc()
          .subtract(Duration(hours: hoursAgo))
          .toIso8601String(),
    };

Future<void> pumpActivity(WidgetTester tester, Harness h) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(ActivityScreen(api: h.api)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists events with readable times', (tester) async {
    final h = Harness({
      'GET /api/v1/activity': json({
        'events': [
          eventJson(),
          eventJson(
              id: 2,
              actor: 'sam',
              action: 'share_link',
              target: 'Media/Docs/a.txt',
              detail: 'download',
              hoursAgo: 26),
        ],
      }),
    });
    await pumpActivity(tester, h);
    expect(find.text('ada · user_create'), findsOneWidget);
    expect(find.text('sam — member'), findsOneWidget);
    expect(find.text('sam · share_link'), findsOneWidget);
    expect(find.text('Media/Docs/a.txt — download'), findsOneWidget);
    expect(find.text('2 hours ago'), findsOneWidget);
    expect(find.text('1 day ago'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an event without detail shows just its target', (tester) async {
    final h = Harness({
      'GET /api/v1/activity': json({
        'events': [eventJson(detail: '')],
      }),
    });
    await pumpActivity(tester, h);
    expect(find.text('sam'), findsOneWidget);
  });

  testWidgets('an empty log explains that events appear here', (tester) async {
    final h = Harness({
      'GET /api/v1/activity': json({'events': <Object>[]}),
    });
    await pumpActivity(tester, h);
    expect(find.textContaining('No events logged yet'), findsOneWidget);
  });

  testWidgets('a failed load shows its error', (tester) async {
    final h = Harness({
      'GET /api/v1/activity': json({'error': 'disk exploded'}, 500),
    });
    await pumpActivity(tester, h);
    expect(find.text('disk exploded'), findsOneWidget);
  });

  testWidgets('refresh reloads the log', (tester) async {
    final h = Harness({
      'GET /api/v1/activity': json({
        'events': [eventJson()],
      }),
    });
    await pumpActivity(tester, h);
    await tester.tap(find.byTooltip('Refresh activity'));
    await tester.pumpAndSettle();
    expect(
        h.adapter.requests.where((r) => r == 'GET /api/v1/activity').length, 2);
    expect(find.text('ada · user_create'), findsOneWidget);
  });
}
