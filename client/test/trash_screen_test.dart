import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/trash_screen.dart';
import 'package:pocket_nas/widgets/empty_state.dart';
import 'package:pocket_nas/widgets/motion.dart';

import 'support/fakes.dart';

Map<String, Object?> trashItem(String id, String name, {String path = '', bool dir = false, int size = 2048, int daysAgo = 1}) {
  final deleted = DateTime.now().toUtc().subtract(Duration(days: daysAgo));
  return {
    'id': id,
    'share_id': 1,
    'share_name': 'Media',
    'name': name,
    'original_path': path.isEmpty ? name : path,
    'is_dir': dir,
    'size': size,
    'deleted_at': deleted.toIso8601String(),
    'expires_at': deleted.add(const Duration(days: 30)).toIso8601String(),
  };
}

Harness harness(List<Object> items, {Map<String, FakeResponse Function(dynamic)> extra = const {}}) {
  return Harness({
    'GET /api/v1/trash': json({'retention_days': 30, 'items': items}),
    ...extra.map((k, v) => MapEntry(k, (o) => v(o))),
  });
}

Future<void> pumpTrash(WidgetTester tester, Harness h) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(TrashScreen(api: h.api)));
  await tester.pumpAndSettle();
}

/// The dialog's title can repeat the button's words, so match the button itself.
Finder inDialog(String text) =>
    find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(TextButton, text));

void main() {
  testWidgets('lists items with where they came from, size and days left', (tester) async {
    final h = harness([trashItem('t1', 'a.txt', path: 'docs/a.txt', daysAgo: 1), trashItem('t2', 'Folder', dir: true, size: 3, daysAgo: 10)]);
    await pumpTrash(tester, h);
    expect(find.text('Trash'), findsWidgets);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.textContaining('Media / docs'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);
    expect(find.textContaining('29 days left'), findsOneWidget);
    expect(find.textContaining('20 days left'), findsOneWidget);
    expect(find.text('Folder'), findsOneWidget);
    expect(find.textContaining('Items are deleted forever after 30 days.'), findsOneWidget);
  });

  testWidgets('restore puts the item back and says where', (tester) async {
    final h = harness(
      [trashItem('t1', 'a.txt', path: 'docs/a.txt')],
      extra: {'POST /api/v1/trash/t1/restore': (_) => const FakeResponse(200, {'path': 'docs/a (2).txt'})},
    );
    await pumpTrash(tester, h);
    await tester.tap(find.text('a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('POST /api/v1/trash/t1/restore'));
    expect(find.text('Restored to docs/a (2).txt'), findsOneWidget);
    expect(find.text('a.txt'), findsNothing);
  });

  testWidgets('delete forever asks first', (tester) async {
    final h = harness(
      [trashItem('t1', 'a.txt')],
      extra: {'DELETE /api/v1/trash/t1': (_) => const FakeResponse(204)},
    );
    await pumpTrash(tester, h);
    await tester.tap(find.text('a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete forever'));
    await tester.pumpAndSettle();
    expect(find.text('Delete “a.txt” forever?'), findsOneWidget);
    await tester.tap(inDialog('Cancel'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests.where((r) => r.startsWith('DELETE')), isEmpty);

    await tester.tap(find.text('a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete forever'));
    await tester.pumpAndSettle();
    await tester.tap(inDialog('Delete forever'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('DELETE /api/v1/trash/t1'));
    expect(find.text('a.txt'), findsNothing);
  });

  testWidgets('empty trash confirms, calls the server and reloads', (tester) async {
    var calls = 0;
    final h = Harness({
      'GET /api/v1/trash': (_) {
        calls++;
        return FakeResponse(200, {
          'retention_days': 30,
          'items': calls == 1 ? [trashItem('t1', 'a.txt'), trashItem('t2', 'b.txt')] : <Object>[],
        });
      },
      'DELETE /api/v1/trash': (_) => const FakeResponse(200, {'deleted': 2}),
    });
    await pumpTrash(tester, h);
    await tester.tap(find.byTooltip('Empty trash'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests.where((r) => r == 'DELETE /api/v1/trash'), isEmpty);
    await tester.tap(inDialog('Empty trash'));
    await tester.pumpAndSettle();
    expect(find.text('Deleted 2 items forever.'), findsOneWidget);
    expect(find.text('Trash is empty.'), findsOneWidget);
  });

  testWidgets('an empty trash shows the illustration and disables emptying', (tester) async {
    await pumpTrash(tester, harness([]));
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text('Trash is empty.'), findsOneWidget);
    final button = tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.delete_sweep_outlined));
    expect(button.onPressed, isNull);
  });

  testWidgets('shows skeletons while loading', (tester) async {
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(TrashScreen(api: harness([trashItem('t1', 'a.txt')]).api)));
    expect(find.byType(Skeleton), findsWidgets);
    await tester.pumpAndSettle();
  });

  testWidgets('a refused restore shows the server reason and keeps the item', (tester) async {
    final h = harness(
      [trashItem('t1', 'a.txt')],
      extra: {'POST /api/v1/trash/t1/restore': (_) => const FakeResponse(403, {'error': 'share is read-only'})},
    );
    await pumpTrash(tester, h);
    await tester.tap(find.text('a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(find.text('share is read-only'), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget);
  });

  testWidgets('a load failure shows the reason', (tester) async {
    final h = Harness({'GET /api/v1/trash': json({'error': 'boom'}, 500)});
    await pumpTrash(tester, h);
    expect(find.text('boom'), findsOneWidget);
  });

  testWidgets('a 200 character name does not overflow a phone-width row', (tester) async {
    final long = '${'x' * 196}.txt';
    await pumpTrash(tester, harness([trashItem('t1', long)]));
    expect(tester.takeException(), isNull);
    expect(find.text(long), findsOneWidget);
  });
}
