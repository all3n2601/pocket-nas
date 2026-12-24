import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/favorites_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> favoriteJson({
  int shareId = 1,
  String shareName = 'Media',
  required String path,
  required String name,
  bool isDir = false,
  int size = 2048,
}) =>
    {
      'share_id': shareId,
      'share_name': shareName,
      'path': path,
      'name': name,
      'is_dir': isDir,
      'size': size,
      'modified_at': '2026-03-05T10:00:00Z',
      'created_at': '2026-03-06T10:00:00Z',
    };

Map<String, Object?> tagJson(int id, String name, {String color = 'cobalt', int count = 0}) =>
    {'id': id, 'name': name, 'color': color, 'count': count};

Future<void> pumpFavorites(WidgetTester tester, Harness h) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(FavoritesScreen(api: h.api)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists starred items and unstar removes one', (tester) async {
    Map<String, dynamic>? query;
    final h = Harness({
      'GET /api/v1/favorites': json({
        'items': [
          favoriteJson(path: 'Docs/budget.csv', name: 'budget.csv'),
          favoriteJson(path: 'Docs', name: 'Docs', isDir: true, size: 0),
        ],
      }),
      'GET /api/v1/tags': json({'tags': <Object>[]}),
      'DELETE /api/v1/favorites': (o) {
        query = o.queryParameters;
        return const FakeResponse(200, {'ok': true});
      },
    });
    await pumpFavorites(tester, h);
    expect(find.text('budget.csv'), findsOneWidget);
    expect(find.text('Docs'), findsOneWidget);
    expect(find.textContaining('Media / Docs'), findsOneWidget);
    expect(find.text('Starred 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Unstar budget.csv'));
    await tester.pumpAndSettle();
    expect(query, {'share_id': 1, 'path': 'Docs/budget.csv'});
    expect(find.text('budget.csv'), findsNothing);
    expect(find.text('Starred 1'), findsOneWidget);
  });

  testWidgets('selecting a tag shows its items and removing a tag updates the count', (tester) async {
    Map<String, dynamic>? query;
    final h = Harness({
      'GET /api/v1/favorites': json({'items': <Object>[]}),
      'GET /api/v1/tags': json({
        'tags': [tagJson(7, 'Work', color: 'emerald', count: 1)],
      }),
      'GET /api/v1/tags/7/items': json({
        'tag': tagJson(7, 'Work', color: 'emerald', count: 1),
        'items': [favoriteJson(path: 'a.txt', name: 'a.txt')],
      }),
      'DELETE /api/v1/tags/7/items': (o) {
        query = o.queryParameters;
        return const FakeResponse(200, {'ok': true});
      },
    });
    await pumpFavorites(tester, h);
    await tester.tap(find.text('Work 1'));
    await tester.pumpAndSettle();
    expect(find.text('a.txt'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove tag from a.txt'));
    await tester.pumpAndSettle();
    expect(query, {'share_id': 1, 'path': 'a.txt'});
    expect(find.text('a.txt'), findsNothing);
    expect(find.text('Work 0'), findsOneWidget);
    expect(find.text('No items tagged “Work”.'), findsOneWidget);
  });

  testWidgets('creating a tag sends its name and chosen color', (tester) async {
    Object? body;
    final h = Harness({
      'GET /api/v1/favorites': json({'items': <Object>[]}),
      'GET /api/v1/tags': json({'tags': <Object>[]}),
      'POST /api/v1/tags': (o) {
        body = o.data;
        return const FakeResponse(201, {'id': 9, 'name': 'Taxes', 'color': 'emerald', 'count': 0});
      },
    });
    await pumpFavorites(tester, h);
    expect(find.textContaining('No favorites yet'), findsOneWidget);
    await tester.tap(find.byTooltip('New tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Taxes');
    await tester.tap(find.byTooltip('Color emerald'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Create'));
    await tester.pumpAndSettle();
    expect(body, {'name': 'Taxes', 'color': 'emerald'});
    expect(find.text('Taxes 0'), findsOneWidget);
    expect(find.text('Created tag “Taxes”.'), findsOneWidget);
  });

  testWidgets('deleting the active tag confirms and returns to starred', (tester) async {
    final h = Harness({
      'GET /api/v1/favorites': json({'items': <Object>[]}),
      'GET /api/v1/tags': json({
        'tags': [tagJson(7, 'Work', count: 0)],
      }),
      'GET /api/v1/tags/7/items': json({
        'tag': tagJson(7, 'Work', count: 0),
        'items': <Object>[],
      }),
      'DELETE /api/v1/tags/7': json({'ok': true}),
    });
    await pumpFavorites(tester, h);
    await tester.tap(find.text('Work 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete tag'));
    await tester.pumpAndSettle();
    expect(find.text('Delete tag “Work”?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Work 0'), findsNothing);
    expect(find.text('Starred items'), findsOneWidget);
    expect(find.text('Deleted tag “Work”.'), findsOneWidget);
  });
}
