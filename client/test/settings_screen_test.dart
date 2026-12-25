import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/settings_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> share(int id, String name, String path, {bool writable = true, bool online = true}) =>
    {'id': id, 'name': name, 'path': path, 'writable': writable, 'online': online};

Map<String, Object?> session(String id, String name, {bool current = false}) => {
      'id': id,
      'device_name': name,
      'ip': '10.0.0.5',
      'created_at': '2026-05-01T10:00:00Z',
      'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      'current': current,
    };

Harness harness({Object? shares, Map<String, FakeResponse Function(dynamic)> extra = const {}}) => Harness({
      'GET /api/v1/shares': shares is FakeResponse Function(dynamic) ? shares : json(shares ?? <Object>[]),
      'GET /api/v1/sessions': json({'sessions': [session('s1', 'This Mac', current: true)]}),
      'GET /api/v1/backup/devices': json({'devices': <Object>[]}),
      ...extra.map((k, v) => MapEntry(k, (o) => v(o))),
    });

class Calls {
  int signOut = 0;
  int theme = 0;
}

Future<Calls> pumpSettings(
  WidgetTester tester,
  Harness h, {
  bool dark = false,
  bool signingOut = false,
}) async {
  phoneSize(tester);
  reduceMotion(tester);
  final calls = Calls();
  await tester.pumpWidget(app(Scaffold(
    body: SettingsScreen(
      api: h.api,
      username: 'ada',
      dark: dark,
      onToggleTheme: () => calls.theme++,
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

  testWidgets('while signing out the button is a spinner and cannot be tapped', (tester) async {
    phoneSize(tester);
    reduceMotion(tester);
    var taps = 0;
    final h = harness();
    await tester.pumpWidget(app(Scaffold(
      body: SettingsScreen(api: h.api, username: 'ada', dark: false, onToggleTheme: () {}, onSignOut: () => taps++, signingOut: true, active: true),
    )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Sign out'), findsNothing);
    expect(taps, 0);
  });

  testWidgets('the Dark mode switch reflects the theme and calls the callback', (tester) async {
    final calls = await pumpSettings(tester, harness(), dark: true);
    final tile = tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Dark mode'));
    expect(tile.value, isTrue);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Dark mode'));
    expect(calls.theme, 1);
  });

  testWidgets('lists folders with their state', (tester) async {
    await pumpSettings(tester, harness(shares: [share(1, 'Media', 'D:/media'), share(2, 'Archive', 'E:/archive', writable: false, online: false)]));
    expect(find.text('Media'), findsOneWidget);
    expect(find.text('D:/media'), findsOneWidget);
    expect(find.text('Online'), findsOneWidget);
    expect(find.text('Can edit'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('Read only'), findsOneWidget);
  });

  testWidgets('a very long folder path wraps without overflowing', (tester) async {
    final long = 'D:/${'deep-folder-name/' * 10}end';
    await pumpSettings(tester, harness(shares: [share(1, 'Media', long)]));
    expect(tester.takeException(), isNull);
    expect(find.text(long), findsOneWidget);
  });

  testWidgets('says when there are no folders', (tester) async {
    await pumpSettings(tester, harness());
    expect(find.text('No folders yet. Add one from the web page.'), findsOneWidget);
  });

  testWidgets('a failed folder load shows its error while the rest still works', (tester) async {
    final h = harness(shares: (_) => const FakeResponse(500, {'error': 'disk exploded'}));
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
              {'id': 1, 'username': 'ada', 'role': 'owner', 'created_at': '2026-03-06T10:00:00Z'},
            ],
          }),
      'GET /api/v1/activity': (_) => const FakeResponse(200, {'events': <Object>[]}),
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

  testWidgets('pull to refresh reloads folders and devices', (tester) async {
    final h = harness();
    await pumpSettings(tester, h);
    int count(String route) => h.adapter.requests.where((r) => r == route).length;
    final sessionsBefore = count('GET /api/v1/sessions');
    final sharesBefore = count('GET /api/v1/shares');
    await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(count('GET /api/v1/shares'), sharesBefore + 1);
    expect(count('GET /api/v1/sessions'), sessionsBefore + 1);
  });
}
