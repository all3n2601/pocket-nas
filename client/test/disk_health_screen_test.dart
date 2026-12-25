import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/disk_health_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> health({
  String status = 'healthy',
  List<Object?> alerts = const [],
  int disksOnline = 2,
  int disksTotal = 2,
  int sharesOnline = 1,
  int sharesTotal = 1,
  int trashItems = 3,
  int trashBytes = 2048,
  int versionSnapshots = 5,
}) =>
    {
      'status': status,
      'alerts': alerts,
      'summary': {
        'disks_total': disksTotal,
        'disks_online': disksOnline,
        'shares_total': sharesTotal,
        'shares_online': sharesOnline,
        'trash_items': trashItems,
        'trash_bytes': trashBytes,
        'version_snapshots': versionSnapshots,
      },
    };

Harness harness({Map<String, Object?>? healthJson, List<Object?>? disksJson}) =>
    Harness({
      'GET /api/v1/system/health': json(healthJson ?? health()),
      'GET /api/v1/disks': json(disksJson ??
          [
            disk('Disk 1', 1000, 400),
            {
              'name': 'Disk 2',
              'path': '/mnt/usb',
              'total_bytes': 2000,
              'free_bytes': 100,
              'kind': 'external',
              'online': true
            },
          ]),
    });

Future<void> pumpHealth(WidgetTester tester, Harness h) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(DiskHealthScreen(api: h.api)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows health summary and disks', (tester) async {
    await pumpHealth(tester, harness());
    expect(find.text('Disk health'), findsWidgets);
    expect(find.text('Healthy'), findsOneWidget);
    expect(find.text('2/2'), findsWidgets);
    expect(find.text('1/1'), findsOneWidget);
    expect(find.text('5'), findsOneWidget); // snapshots
    expect(find.text('Disk 1'), findsOneWidget);
    expect(find.text('Disk 2'), findsOneWidget);
    expect(find.text('All systems healthy'), findsOneWidget);
  });

  testWidgets('shows alerts and warning status', (tester) async {
    final h = harness(
        healthJson: health(
      status: 'warning',
      alerts: [
        {
          'level': 'warning',
          'kind': 'disk_space',
          'title': 'Disk 1 is 85% full',
          'detail': '150.0 GB remaining on /disk1'
        },
      ],
    ));
    await pumpHealth(tester, h);
    expect(find.text('Needs attention'), findsOneWidget);
    expect(find.text('Disk 1 is 85% full'), findsOneWidget);
    expect(find.text('150.0 GB remaining on /disk1'), findsOneWidget);
    expect(find.text('warning'), findsWidgets);
  });

  testWidgets('shows offline disk state', (tester) async {
    final h = harness(disksJson: [
      {
        'name': 'Disk 1',
        'path': '/disk1',
        'total_bytes': 1000,
        'free_bytes': 400,
        'kind': 'internal',
        'online': false
      },
    ]);
    await pumpHealth(tester, h);
    expect(find.text('Disk 1'), findsOneWidget);
    expect(find.text('Offline'), findsWidgets);
    expect(find.text('Disk is offline'), findsOneWidget);
  });

  testWidgets('shows load error', (tester) async {
    final h = Harness({
      'GET /api/v1/system/health': json({'error': 'boom'}, 500),
      'GET /api/v1/disks': json([disk('Disk 1', 1000, 400)]),
    });
    await pumpHealth(tester, h);
    expect(find.text('boom'), findsOneWidget);
  });
}
