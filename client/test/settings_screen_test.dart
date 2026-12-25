import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/settings_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> share(int id, String name, String path,
        {bool writable = true, bool online = true}) =>
    {
      'id': id,
      'name': name,
      'path': path,
      'writable': writable,
      'online': online
    };

Map<String, Object?> session(String id, String name, {bool current = false}) =>
    {
      'id': id,
      'device_name': name,
      'ip': '10.0.0.5',
      'created_at': '2026-05-01T10:00:00Z',
      'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      'current': current,
    };

Harness harness(
        {Object? shares,
        Map<String, FakeResponse Function(dynamic)> extra = const {}}) =>
    Harness({
      'GET /api/v1/shares': shares is FakeResponse Function(dynamic)
          ? shares
          : json(shares ?? <Object>[]),
      'GET /api/v1/sessions': json({
        'sessions': [session('s1', 'This Mac', current: true)]
      }),
      'GET /api/v1/backup/devices': json({'devices': <Object>[]}),
      ...extra.map((k, v) => MapEntry(k, (o) => v(o))),
    });

class Calls {
  int signOut = 0;
  int theme = 0;
  int intro = 0;
}

Future<Calls> pumpSettings(
  WidgetTester tester,
  Harness h, {
  bool dark = false,
  bool showIntro = true,
  bool signingOut = false,
  double height = 2400,
}) async {
  phoneSize(tester, height: height);
  reduceMotion(tester);
  final calls = Calls();
  await tester.pumpWidget(app(Scaffold(
    body: SettingsScreen(
      api: h.api,
      username: 'ada',
      dark: dark,
      onToggleTheme: () => calls.theme++,
      showIntro: showIntro,
      onToggleIntro: () => calls.intro++,
      onSignOut: () => calls.signOut++,
      signingOut: signingOut,
      active: true,
    ),
  )));
  await tester.pumpAndSettle();
  return calls;
}

void main() {
  testWidgets('shows who is signed in and the server address', (tester) async {
    await pumpSettings(tester, harness());
    expect(find.text('ada'), findsOneWidget);
    expect(find.text('http://pocket-nas.test'), findsOneWidget);
  });

  testWidgets('Sign out calls the callback', (tester) async {
    final calls = await pumpSettings(tester, harness());
    await tester.tap(find.widgetWithText(OutlinedButton, 'Sign out'));
    expect(calls.signOut, 1);
  });

  testWidgets('while signing out the button is a spinner and cannot be tapped',
      (tester) async {
    phoneSize(tester);
    reduceMotion(tester);
    var taps = 0;
    final h = harness();
    await tester.pumpWidget(app(Scaffold(
      body: SettingsScreen(
          api: h.api,
          username: 'ada',
          dark: false,
          onToggleTheme: () {},
          showIntro: true,
          onToggleIntro: () {},
          onSignOut: () => taps++,
          signingOut: true,
          active: true),
    )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Sign out'), findsNothing);
    expect(taps, 0);
  });

  testWidgets('the Dark mode switch reflects the theme and calls the callback',
      (tester) async {
    final calls = await pumpSettings(tester, harness(), dark: true);
    final tile = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Dark mode'));
    expect(tile.value, isTrue);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Dark mode'));
    expect(calls.theme, 1);
  });

  testWidgets(
      'the Show intro animation switch reflects the setting and calls the callback',
      (tester) async {
    for (final on in [true, false]) {
      final calls = await pumpSettings(tester, harness(), showIntro: on);
      final tile = tester.widget<SwitchListTile>(
          find.widgetWithText(SwitchListTile, 'Show intro animation'));
      expect(tile.value, on);
      await tester.tap(find.widgetWithText(SwitchListTile, 'Show intro animation'));
      expect(calls.intro, 1);
      expect(calls.theme, 0);
    }
  });

  testWidgets('lists folders with their state', (tester) async {
    await pumpSettings(
        tester,
        harness(shares: [
          share(1, 'Media', 'D:/media'),
          share(2, 'Archive', 'E:/archive', writable: false, online: false)
        ]));
    expect(find.text('Media'), findsOneWidget);
    expect(find.text('D:/media'), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);
    expect(find.text('Can edit'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('Read only'), findsOneWidget);
  });

  testWidgets('a very long folder path wraps without overflowing',
      (tester) async {
    final long = 'D:/${'deep-folder-name/' * 10}end';
    await pumpSettings(tester, harness(shares: [share(1, 'Media', long)]));
    expect(tester.takeException(), isNull);
    expect(find.text(long), findsOneWidget);
  });

  testWidgets('says when there are no folders', (tester) async {
    await pumpSettings(tester, harness());
    expect(find.text('No folders yet. Add one from the web page.'),
        findsOneWidget);
  });

  testWidgets('a failed folder load shows its error while the rest still works',
      (tester) async {
    final h = harness(
        shares: (_) => const FakeResponse(500, {'error': 'disk exploded'}));
    final calls = await pumpSettings(tester, h);
    expect(find.textContaining('disk exploded'), findsOneWidget);
    expect(find.text('ada'), findsOneWidget);
    expect(find.text('This Mac'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Sign out'));
    expect(calls.signOut, 1);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Dark mode'));
    expect(calls.theme, 1);
  });

  testWidgets('opens the users and activity screens', (tester) async {
    final h = harness(extra: {
      'GET /api/v1/users': (_) => const FakeResponse(200, {
            'users': [
              {
                'id': 1,
                'username': 'ada',
                'role': 'owner',
                'created_at': '2026-03-06T10:00:00Z'
              },
            ],
          }),
      'GET /api/v1/activity': (_) =>
          const FakeResponse(200, {'events': <Object>[]}),
    });
    await pumpSettings(tester, h);
    await tester.ensureVisible(find.text('Users'));
    await tester.tap(find.text('Users'));
    await tester.pumpAndSettle();
    expect(find.text('Users'), findsOneWidget);
    expect(find.byType(TextField), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Activity log'));
    await tester.tap(find.text('Activity log'));
    await tester.pumpAndSettle();
    expect(find.text('Activity log'), findsOneWidget);
    expect(find.textContaining('No events logged yet'), findsOneWidget);
  });

  testWidgets('shows the devices section', (tester) async {
    await pumpSettings(tester, harness());
    expect(find.text('Signed in'), findsOneWidget);
    expect(find.text('This device'), findsOneWidget);
  });

  testWidgets('Connect and Assistant rows are listed and open their screens',
      (tester) async {
    final h = harness(extra: {
      'GET /api/v1/system/connect': (_) => const FakeResponse(200, {
            'primary_url': 'http://192.168.1.20:8787',
            'port': 8787,
            'hostname': 'MacBox',
            'mdns': 'macbox.local',
            'lan_ip': '192.168.1.20',
            'tailscale': {'installed': false, 'ip': null, 'url': null},
            'webdav': {
              'enabled': true,
              'url': 'http://192.168.1.20:8787/webdav/'
            },
            'shares': 0,
            'urls': [
              {
                'label': 'Home Wi-Fi (LAN)',
                'kind': 'lan',
                'url': 'http://192.168.1.20:8787'
              },
            ],
          }),
      'GET /api/v1/system/info': (_) =>
          const FakeResponse(500, {'error': 'nope'}),
      'GET /api/v1/ai/settings': (_) => const FakeResponse(200, {
            'provider': 'openai',
            'model': 'gpt-4o-mini',
            'base_url': '',
            'has_api_key': false,
            'allowed_share_ids': <int>[],
            'providers': <Object>[],
          }),
    });
    await pumpSettings(tester, h);
    await tester.ensureVisible(find.text('Connect'));
    expect(find.text('Assistant'), findsOneWidget);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('http://192.168.1.20:8787'), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Assistant'));
    await tester.tap(find.text('Assistant'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Every share starts disabled'), findsOneWidget);
  });

  testWidgets('shows disk health entry and opens it', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json(<Object>[]),
      'GET /api/v1/sessions': json({
        'sessions': [session('s1', 'This Mac', current: true)]
      }),
      'GET /api/v1/backup/devices': json({'devices': <Object>[]}),
      'GET /api/v1/system/health': json({
        'status': 'healthy',
        'alerts': <Object>[],
        'summary': {
          'disks_total': 1,
          'disks_online': 1,
          'shares_total': 1,
          'shares_online': 1,
          'trash_items': 0,
          'trash_bytes': 0,
          'version_snapshots': 0,
        }
      }),
      'GET /api/v1/disks': json([disk('Disk 1', 1000, 400)]),
    });
    await pumpSettings(tester, h);
    expect(find.text('Disk health'), findsOneWidget);
    await tester.tap(find.text('Disk health'));
    await tester.pumpAndSettle();
    expect(find.text('All systems healthy'), findsOneWidget);
  });

  testWidgets('pull to refresh reloads folders and devices', (tester) async {
    final h = harness();
    await pumpSettings(tester, h, height: 1300);
    int count(String route) =>
        h.adapter.requests.where((r) => r == route).length;
    final sessionsBefore = count('GET /api/v1/sessions');
    final sharesBefore = count('GET /api/v1/shares');
    await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(count('GET /api/v1/shares'), sharesBefore + 1);
    expect(count('GET /api/v1/sessions'), sessionsBefore + 1);
  });
}
