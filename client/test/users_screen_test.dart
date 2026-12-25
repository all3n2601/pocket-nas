import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/users_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> userJson({
  int id = 1,
  String username = 'ada',
  String role = 'owner',
}) =>
    {
      'id': id,
      'username': username,
      'role': role,
      'created_at': '2026-03-06T10:00:00Z',
    };

Future<void> pumpUsers(WidgetTester tester, Harness h) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(UsersScreen(api: h.api, currentUsername: 'ada')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists accounts with roles and marks the signed-in account',
      (tester) async {
    final h = Harness({
      'GET /api/v1/users': json({
        'users': [
          userJson(),
          userJson(id: 2, username: 'sam', role: 'member'),
        ],
      }),
    });
    await pumpUsers(tester, h);
    expect(find.text('ada'), findsOneWidget);
    expect(find.text('sam'), findsOneWidget);
    expect(find.textContaining('Role: Owner'), findsOneWidget);
    expect(find.textContaining('Role: Member'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(find.byTooltip('Delete sam'), findsOneWidget);
    expect(find.byTooltip('Delete ada'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('adds a user, clears the form and announces it', (tester) async {
    Object? body;
    final h = Harness({
      'GET /api/v1/users': json({
        'users': [userJson()]
      }),
      'POST /api/v1/users': (o) {
        body = o.data;
        return const FakeResponse(201, {
          'id': 2,
          'username': 'sam',
          'role': 'admin',
          'created_at': '2026-03-06T10:00:00Z',
        });
      },
    });
    await pumpUsers(tester, h);
    await tester.enterText(find.widgetWithText(TextField, 'Username'), ' sam ');
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'longenough');
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add user'));
    await tester.pumpAndSettle();
    expect(
        body, {'username': 'sam', 'password': 'longenough', 'role': 'admin'});
    expect(find.text('sam'), findsOneWidget);
    expect(find.textContaining('Role: Admin'), findsOneWidget);
    expect(find.text('Added account “sam”.'), findsOneWidget);
    final username =
        tester.widget<TextField>(find.widgetWithText(TextField, 'Username'));
    expect(username.controller?.text, isEmpty);
    final password =
        tester.widget<TextField>(find.widgetWithText(TextField, 'Password'));
    expect(password.controller?.text, isEmpty);
  });

  testWidgets('validates the username and password before posting',
      (tester) async {
    final h = Harness({
      'GET /api/v1/users': json({
        'users': [userJson()]
      }),
    });
    await pumpUsers(tester, h);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add user'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a username.'), findsOneWidget);

    await tester.enterText(
        find.widgetWithText(TextField, 'Username'), 'a' * 65);
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'longenough');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add user'));
    await tester.pumpAndSettle();
    expect(
        find.text('Username must be 64 characters or fewer.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Username'), 'sam');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'short');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add user'));
    await tester.pumpAndSettle();
    expect(
        find.text('Password must be at least 8 characters.'), findsOneWidget);
    expect(h.adapter.requests.where((r) => r.startsWith('POST /api/v1/users')),
        isEmpty);
  });

  testWidgets('deleting asks first, deletes the user and removes the row',
      (tester) async {
    final h = Harness({
      'GET /api/v1/users': json({
        'users': [userJson(), userJson(id: 2, username: 'sam', role: 'member')],
      }),
      'DELETE /api/v1/users/2': json({'ok': true}),
    });
    await pumpUsers(tester, h);
    await tester.tap(find.byTooltip('Delete sam'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Delete “sam”?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('DELETE /api/v1/users/2'));
    expect(find.text('sam'), findsNothing);
    expect(find.text('Deleted account “sam”.'), findsOneWidget);
  });

  testWidgets('a non-admin adding a user gets a clear message', (tester) async {
    final h = Harness({
      'GET /api/v1/users': json({
        'users': [userJson()]
      }),
      'POST /api/v1/users': json({'error': 'admin role required'}, 403),
    });
    await pumpUsers(tester, h);
    await tester.enterText(find.widgetWithText(TextField, 'Username'), 'sam');
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'longenough');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add user'));
    await tester.pumpAndSettle();
    expect(find.text('Only an admin can add or remove users.'), findsOneWidget);
    expect(find.textContaining('Role: Member'), findsNothing);
  });

  testWidgets('a non-admin deleting a user gets a clear message',
      (tester) async {
    final h = Harness({
      'GET /api/v1/users': json({
        'users': [userJson(), userJson(id: 2, username: 'sam', role: 'member')],
      }),
      'DELETE /api/v1/users/2': json({'error': 'admin role required'}, 403),
    });
    await pumpUsers(tester, h);
    await tester.tap(find.byTooltip('Delete sam'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Only an admin can add or remove users.'), findsOneWidget);
    expect(find.text('sam'), findsOneWidget);
  });

  testWidgets('a server error creating a user shows its message',
      (tester) async {
    final h = Harness({
      'GET /api/v1/users': json({
        'users': [userJson()]
      }),
      'POST /api/v1/users': json({'error': 'username already exists'}, 409),
    });
    await pumpUsers(tester, h);
    await tester.enterText(find.widgetWithText(TextField, 'Username'), 'ada');
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'longenough');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add user'));
    await tester.pumpAndSettle();
    expect(find.text('username already exists'), findsOneWidget);
  });
}
