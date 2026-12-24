import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/login_screen.dart';
import 'package:pocket_nas/services/app_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

Future<(Harness, List<String>)> pumpLogin(
  WidgetTester tester,
  Map<String, FakeResponse Function(RequestOptions)> routes,
) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await AppPreferences.load();
  final harness = Harness(routes);
  final loggedIn = <String>[];
  await tester.pumpWidget(app(LoginScreen(
    preferences: prefs,
    dark: false,
    onToggleTheme: () {},
    onLoggedIn: (api, name) => loggedIn.add(name),
    apiFactory: harness.apiFor,
  )));
  return (harness, loggedIn);
}

Finder field(String label) => find.widgetWithText(TextField, label);

void main() {
  testWidgets('refuses an empty server address without calling the API', (tester) async {
    reduceMotion(tester);
    final (harness, loggedIn) = await pumpLogin(tester, {});
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a server address'), findsOneWidget);
    expect(harness.adapter.requests, isEmpty);
    expect(loggedIn, isEmpty);
  });

  testWidgets('signs in and reports the username', (tester) async {
    reduceMotion(tester);
    final (harness, loggedIn) = await pumpLogin(tester, {
      'POST /api/v1/login': json({
        'token': 'abc',
        'user': {'id': 1, 'username': 'ada'},
      }),
    });
    await tester.pumpAndSettle();
    await tester.enterText(field('Server URL'), 'http://192.168.1.20:8787/');
    await tester.enterText(field('Username'), ' ada ');
    await tester.enterText(field('Password'), 'hunter22');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(loggedIn, ['ada']);
    expect(harness.adapter.requests, ['POST /api/v1/login']);
    expect(harness.tokens.value, 'abc');
  });

  testWidgets('shows the server error and lets the user retry', (tester) async {
    reduceMotion(tester);
    final (_, loggedIn) = await pumpLogin(tester, {
      'POST /api/v1/login': json({'error': 'invalid credentials'}, 401),
    });
    await tester.pumpAndSettle();
    await tester.enterText(field('Server URL'), 'http://x');
    await tester.enterText(field('Username'), 'ada');
    await tester.enterText(field('Password'), 'nope');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('invalid credentials'), findsOneWidget);
    expect(loggedIn, isEmpty);
    expect(tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Sign in')).onPressed, isNotNull);
  });

  testWidgets('explains a lockout with the time to wait', (tester) async {
    reduceMotion(tester);
    final (_, loggedIn) = await pumpLogin(tester, {
      'POST /api/v1/login': json({'error': 'too many attempts', 'retry_after_seconds': 600}, 429),
    });
    await tester.pumpAndSettle();
    await tester.enterText(field('Server URL'), 'http://x');
    await tester.enterText(field('Username'), 'ada');
    await tester.enterText(field('Password'), 'pw');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Too many attempts. Try again in 10 minutes.'), findsOneWidget);
    expect(loggedIn, isEmpty);
  });

  testWidgets('sends the stored device name with the login', (tester) async {
    reduceMotion(tester);
    SharedPreferences.setMockInitialValues({'device_name': 'My Pixel'});
    final prefs = await AppPreferences.load();
    Object? body;
    final harness = Harness({
      'POST /api/v1/login': (RequestOptions o) {
        body = o.data;
        return const FakeResponse(200, {'token': 'abc', 'user': {'id': 1, 'username': 'ada'}});
      },
    });
    await tester.pumpWidget(app(LoginScreen(
      preferences: prefs,
      dark: false,
      onToggleTheme: () {},
      onLoggedIn: (api, name) {},
      apiFactory: harness.apiFor,
    )));
    await tester.pumpAndSettle();
    await tester.enterText(field('Server URL'), 'http://x');
    await tester.enterText(field('Username'), 'ada');
    await tester.enterText(field('Password'), 'pw');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect((body as Map)['device_name'], 'My Pixel');
  });

  testWidgets('fields finish their entrance animation without settling the logo', (tester) async {
    await pumpLogin(tester, {});
    await tester.pump(const Duration(seconds: 2));
    expect(field('Server URL'), findsOneWidget);
    final opacity = tester.widgetList<Opacity>(find.ancestor(of: field('Server URL'), matching: find.byType(Opacity)));
    for (final o in opacity) {
      expect(o.opacity, 1);
    }
    expect(tester.takeException(), isNull);
  });
}
