import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/versions_screen.dart';
import 'package:pocket_nas/widgets/empty_state.dart';

import 'support/fakes.dart';

Map<String, Object?> version(String id,
        {int size = 2048,
        String note = 'Manual snapshot',
        String createdAt = '2026-05-01T12:00:00Z'}) =>
    {
      'id': id,
      'share_id': 1,
      'path': 'docs/a.txt',
      'size': size,
      'note': note,
      'created_at': createdAt,
    };

Harness harness(List<Object> versions,
    {Map<String, FakeResponse Function(dynamic)> extra = const {}}) {
  return Harness({
    'GET /api/v1/versions': json({'versions': versions}),
    ...extra.map((k, v) => MapEntry(k, (o) => v(o))),
  });
}

Future<void> pumpVersions(WidgetTester tester, Harness h,
    {bool canRestore = true}) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(VersionsScreen(
    api: h.api,
    shareId: 1,
    shareName: 'Media',
    path: 'docs/a.txt',
    canRestore: canRestore,
  )));
  await tester.pumpAndSettle();
}

Finder inDialog(String text) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.widgetWithText(TextButton, text));

void main() {
  testWidgets('lists versions with metadata', (tester) async {
    final h =
        harness([version('v1', note: 'Before edit'), version('v2', note: '')]);
    await pumpVersions(tester, h);
    expect(find.text('Versions'), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.textContaining('Media / docs/a.txt'), findsOneWidget);
    expect(find.textContaining('Before edit'), findsOneWidget);
    expect(find.textContaining('Snapshot'), findsOneWidget);
    expect(find.text('Restore'), findsNWidgets(2));
  });

  testWidgets('restores a version after confirmation', (tester) async {
    final h = harness(
      [version('v1')],
      extra: {
        'POST /api/v1/versions/v1/restore': (_) =>
            const FakeResponse(200, {'ok': true, 'path': 'docs/a.txt'})
      },
    );
    await pumpVersions(tester, h);
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(find.text('Restore this version'), findsOneWidget);
    await tester.tap(inDialog('Cancel'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests.where((r) => r.contains('/restore')), isEmpty);

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.tap(inDialog('Restore'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('POST /api/v1/versions/v1/restore'));
    expect(find.text('Version restored.'), findsOneWidget);
  });

  testWidgets('empty state when no versions', (tester) async {
    await pumpVersions(tester, harness([]));
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.textContaining('No snapshots yet'), findsOneWidget);
  });

  testWidgets('restore disabled when not writable', (tester) async {
    await pumpVersions(tester, harness([version('v1')]), canRestore: false);
    final button =
        tester.widget<TextButton>(find.widgetWithText(TextButton, 'Restore'));
    expect(button.onPressed, isNull);
  });

  testWidgets('load error shown', (tester) async {
    final h = Harness({
      'GET /api/v1/versions': json({'error': 'nope'}, 500)
    });
    await pumpVersions(tester, h);
    expect(find.text('nope'), findsOneWidget);
  });
}
