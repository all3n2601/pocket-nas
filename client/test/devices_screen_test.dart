import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/devices_screen.dart';
import 'package:pocket_nas/widgets/motion.dart';

import 'support/fakes.dart';

Map<String, Object?> session(String id, String name, {bool current = false, String ip = '192.168.1.20', Duration age = const Duration(hours: 3)}) => {
      'id': id,
      'device_name': name,
      'ip': ip,
      'created_at': '2026-05-01T10:00:00Z',
      'last_seen_at': DateTime.now().toUtc().subtract(age).toIso8601String(),
      'current': current,
    };

Map<String, Object?> phone() => {
      'device_id': 'p1',
      'device_name': 'Pixel',
      'photos': 2,
      'bytes': 2048,
      'last_backup_at': DateTime.now().toUtc().subtract(const Duration(days: 2)).toIso8601String(),
    };

Harness harness({
  List<Object> sessions = const [],
  List<Object> phones = const [],
  Map<String, FakeResponse Function(dynamic)> extra = const {},
}) {
  return Harness({
    'GET /api/v1/sessions': json({'sessions': sessions}),
    'GET /api/v1/backup/devices': json({'devices': phones}),
    ...extra.map((k, v) => MapEntry(k, (o) => v(o))),
  });
}

Future<void> pumpDevices(WidgetTester tester, Harness h, {bool active = true}) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: DevicesSection(api: h.api, active: active)))));
  await tester.pumpAndSettle();
}

Finder inDialog(String text) => find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

void main() {
  testWidgets('lists signed-in devices and marks this one', (tester) async {
    final h = harness(sessions: [session('s1', 'Chrome on macOS', current: true, age: Duration.zero), session('s2', 'Pixel 8')]);
    await pumpDevices(tester, h);
    expect(find.text('Chrome on macOS'), findsOneWidget);
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('Pixel 8'), findsOneWidget);
    expect(find.textContaining('3 hours ago'), findsOneWidget);
    expect(find.textContaining('192.168.1.20'), findsWidgets);
    expect(find.byTooltip('Sign out Pixel 8'), findsOneWidget);
    expect(find.byTooltip('Sign out Chrome on macOS'), findsNothing);
  });

  testWidgets('signing a device out asks first, then calls the server and reloads', (tester) async {
    final h = harness(
      sessions: [session('s1', 'This one', current: true), session('s2', 'Pixel 8')],
      extra: {'DELETE /api/v1/sessions/s2': (_) => const FakeResponse(204)},
    );
    await pumpDevices(tester, h);
    await tester.tap(find.byTooltip('Sign out Pixel 8'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(h.adapter.requests.where((r) => r.startsWith('DELETE')), isEmpty);
    await tester.tap(inDialog('Sign out'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('DELETE /api/v1/sessions/s2'));
    expect(h.adapter.requests.where((r) => r == 'GET /api/v1/sessions').length, 2);
  });

  testWidgets('cancelling the confirmation does nothing', (tester) async {
    final h = harness(sessions: [session('s1', 'This one', current: true), session('s2', 'Pixel 8')]);
    await pumpDevices(tester, h);
    await tester.tap(find.byTooltip('Sign out Pixel 8'));
    await tester.pumpAndSettle();
    await tester.tap(inDialog('Cancel'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests.where((r) => r.startsWith('DELETE')), isEmpty);
  });

  testWidgets('sign out all other devices confirms, calls the server and says how many', (tester) async {
    final h = harness(
      sessions: [session('s1', 'This one', current: true), session('s2', 'Pixel 8')],
      extra: {'POST /api/v1/sessions/revoke-others': (_) => const FakeResponse(200, {'revoked': 1})},
    );
    await pumpDevices(tester, h);
    await tester.tap(find.text('Sign out all other devices'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, isNot(contains('POST /api/v1/sessions/revoke-others')));
    await tester.tap(inDialog('Sign out all'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('POST /api/v1/sessions/revoke-others'));
    expect(find.text('Signed out 1 other device.'), findsOneWidget);
  });

  testWidgets('sign out all is hidden when this is the only device', (tester) async {
    await pumpDevices(tester, harness(sessions: [session('s1', 'This one', current: true)]));
    expect(find.text('Sign out all other devices'), findsNothing);
  });

  testWidgets('phone backups show counts and size', (tester) async {
    await pumpDevices(tester, harness(sessions: [session('s1', 'This one', current: true)], phones: [phone()]));
    expect(find.text('Pixel'), findsOneWidget);
    expect(find.textContaining('2 photos'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);
    expect(find.textContaining('Last backup 2 days ago'), findsOneWidget);
  });

  testWidgets('says when no phone has backed up', (tester) async {
    await pumpDevices(tester, harness(sessions: [session('s1', 'This one', current: true)]));
    expect(find.text('No phones have backed up yet.'), findsOneWidget);
  });

  testWidgets('shows skeletons while loading', (tester) async {
    phoneSize(tester);
    reduceMotion(tester);
    final h = harness(sessions: [session('s1', 'This one', current: true)]);
    await tester.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: DevicesSection(api: h.api, active: true)))));
    expect(find.byType(Skeleton), findsWidgets);
    await tester.pumpAndSettle();
  });

  testWidgets('a failed load shows the reason', (tester) async {
    final h = Harness({
      'GET /api/v1/sessions': json({'error': 'Server is unwell.'}, 500),
      'GET /api/v1/backup/devices': json({'devices': <Object>[]}),
    });
    await pumpDevices(tester, h);
    expect(find.text('Server is unwell.'), findsOneWidget);
  });

  testWidgets('a long device name does not overflow a phone-width row', (tester) async {
    final long = 'D' * 200;
    await pumpDevices(tester, harness(sessions: [session('s1', long, current: true)]));
    expect(tester.takeException(), isNull);
    expect(find.text(long), findsOneWidget);
  });

  testWidgets('reloads when the tab becomes active', (tester) async {
    final h = harness(sessions: [session('s1', 'This one', current: true)]);
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: DevicesSection(api: h.api, active: false)))));
    await tester.pumpAndSettle();
    final before = h.adapter.requests.where((r) => r == 'GET /api/v1/sessions').length;
    await tester.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: DevicesSection(api: h.api, active: true)))));
    await tester.pumpAndSettle();
    expect(h.adapter.requests.where((r) => r == 'GET /api/v1/sessions').length, before + 1);
  });
}
