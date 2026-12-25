import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/home_shell.dart';
import 'package:pocket_nas/services/app_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

Future<(Harness, List<String>)> pumpShell(WidgetTester tester, Map<String, FakeResponse Function(dynamic)> extra) async {
  phoneSize(tester, height: 2400);
  reduceMotion(tester);
  SharedPreferences.setMockInitialValues({});
  final prefs = await AppPreferences.load();
  final h = Harness({
    'GET /api/v1/disks': json(<Object>[]),
    'GET /api/v1/shares': json(<Object>[]),
    ...extra.map((k, v) => MapEntry(k, (o) => v(o))),
  });
  final events = <String>[];
  await tester.pumpWidget(app(HomeShell(
    api: h.api,
    preferences: prefs,
    username: 'ada',
    onLoggedOut: () => events.add('out'),
    dark: false,
    onToggleTheme: () => events.add('theme'),
    showIntro: true,
    onToggleIntro: () => events.add('intro'),
  )));
  await tester.pumpAndSettle();
  return (h, events);
}

/// The shell keeps its spinner until the parent swaps screens, which the test
/// parent does not do, so pumpAndSettle would never finish.
Future<void> settleSignOut(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> openSettings(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Settings')));
  await tester.pumpAndSettle();
}

int selected(WidgetTester tester) => tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

void main() {
  testWidgets('navigation destinations switch pages', (tester) async {
    await pumpShell(tester, {});
    expect(selected(tester), 0);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Files')));
    await tester.pumpAndSettle();
    expect(selected(tester), 1);
    expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 1);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Backup')));
    await tester.pumpAndSettle();
    expect(selected(tester), 2);
    expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 2);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Settings')));
    await tester.pumpAndSettle();
    expect(selected(tester), 3);
    expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 3);
  });

  testWidgets('there are four destinations', (tester) async {
    await pumpShell(tester, {});
    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).destinations, hasLength(4));
    for (final label in ['Home', 'Files', 'Backup', 'Settings']) {
      expect(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)), findsOneWidget);
    }
    expect(find.descendant(of: find.byType(NavigationBar), matching: find.text('Devices')), findsNothing);
  });

  testWidgets('the app bar no longer carries Sign out or the theme button', (tester) async {
    await pumpShell(tester, {});
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Sign out')), findsNothing);
    expect(find.byTooltip('Dark mode'), findsNothing);
  });

  testWidgets('sign out calls the API and then the callback', (tester) async {
    final (h, events) = await pumpShell(tester, {'POST /api/v1/logout': (_) => const FakeResponse(204)});
    await openSettings(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Sign out'));
    await settleSignOut(tester);
    expect(h.adapter.requests, contains('POST /api/v1/logout'));
    expect(events, ['out']);
  });

  testWidgets('sign out still completes when the server errors', (tester) async {
    final (h, events) = await pumpShell(tester, {'POST /api/v1/logout': (_) => const FakeResponse(500, {'error': 'x'})});
    h.tokens.value = 'tok';
    await openSettings(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Sign out'));
    await settleSignOut(tester);
    expect(events, ['out']);
    expect(h.tokens.value, isNull);
  });

  testWidgets('a session ended elsewhere takes the user back to sign-in', (tester) async {
    final (h, events) = await pumpShell(tester, {'GET /api/v1/sessions': (_) => const FakeResponse(401, {'error': 'unauthorized'})});
    await settleSignOut(tester);
    expect(events, ['out']);
    expect(h.api.token, isNull, reason: 'the dead token must not be kept');
  });

  testWidgets('a wrong password during sign-in is not mistaken for an ended session', (tester) async {
    final (h, events) = await pumpShell(tester, {'POST /api/v1/login': (_) => const FakeResponse(401, {'error': 'invalid credentials'})});
    final attempt = h.api.login('ada', 'x').then<void>((_) {}, onError: (Object _) {});
    await settleSignOut(tester);
    await attempt;
    expect(events, isNot(contains('out')));
  });

  testWidgets('the theme button reaches the callback', (tester) async {
    final (_, events) = await pumpShell(tester, {});
    await openSettings(tester);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Dark mode'));
    expect(events, ['theme']);
  });
}
