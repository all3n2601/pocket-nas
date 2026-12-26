import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/files_screen.dart';
import 'package:pocket_nas/screens/search_screen.dart';
import 'package:pocket_nas/screens/trash_screen.dart';
import 'package:pocket_nas/widgets/empty_state.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('an empty state can carry a hint and a next-step button', (tester) async {
    var taps = 0;
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(
      body: EmptyState(kind: EmptyKind.folder, message: 'Nothing yet.', hint: 'Try this next.', actionLabel: 'Do it', onAction: () => taps++),
    )));
    expect(find.text('Nothing yet.'), findsOneWidget);
    expect(find.text('Try this next.'), findsOneWidget);
    await tester.tap(find.text('Do it'));
    expect(taps, 1);
  });

  testWidgets('without a hint or action it looks as before', (tester) async {
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(const Scaffold(body: EmptyState(kind: EmptyKind.folder, message: 'Just this.'))));
    expect(find.text('Just this.'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('Files with no shares says folders are not shared yet instead of an empty folder', (tester) async {
    final h = Harness({'GET /api/v1/shares': json([])});
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api))));
    await tester.pumpAndSettle();
    expect(find.text('No folders are shared yet.'), findsOneWidget);
    expect(find.textContaining('sample files'), findsOneWidget);
    expect(find.text('This folder is empty.'), findsNothing);
  });

  testWidgets('an empty folder on a writable share points at Upload', (tester) async {
    final h = Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({'path': '', 'entries': []}),
    });
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api))));
    await tester.pumpAndSettle();
    expect(find.text('This folder is empty.'), findsOneWidget);
    expect(find.textContaining('Use Upload'), findsOneWidget);
  });

  testWidgets('Search with nothing to show suggests what to do', (tester) async {
    final h = Harness({'GET /api/v1/search': json({'results': [], 'has_more': false})});
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(SearchScreen(api: h.api)));
    await tester.pumpAndSettle();
    expect(find.text('Nothing here yet.'), findsOneWidget);
    expect(find.textContaining('sample files'), findsOneWidget);
  });

  testWidgets('an empty trash says how long things wait', (tester) async {
    final h = Harness({'GET /api/v1/trash': json({'retention_days': 14, 'items': []})});
    phoneSize(tester);
    reduceMotion(tester);
    await tester.pumpWidget(app(TrashScreen(api: h.api)));
    await tester.pumpAndSettle();
    expect(find.text('Trash is empty.'), findsOneWidget);
    expect(find.textContaining('wait here for 14 days'), findsOneWidget);
  });
}
