import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/text_preview_screen.dart';

import 'support/fakes.dart';

Future<void> pumpPreview(WidgetTester tester, Harness h) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(TextPreviewScreen(
      api: h.api, shareId: 1, path: 'Docs/notes.md', name: 'notes.md')));
  await tester.pumpAndSettle();
}

Map<String, Object?> previewJson({bool truncated = false}) => {
      'name': 'notes.md',
      'path': 'Docs/notes.md',
      'size': 12,
      'truncated': truncated,
      'content': '# Title\nline two',
    };

void main() {
  testWidgets('shows the file content and asks for the right path',
      (tester) async {
    Map<String, dynamic>? query;
    final h = Harness({
      'GET /api/v1/preview/text': (o) {
        query = o.queryParameters;
        return FakeResponse(200, previewJson());
      },
    });
    await pumpPreview(tester, h);
    expect(query, {'share_id': 1, 'path': 'Docs/notes.md'});
    expect(find.text('notes.md'), findsOneWidget);
    expect(find.textContaining('line two', findRichText: true), findsOneWidget);
    expect(find.textContaining('first 256 KB'), findsNothing);
  });

  testWidgets('a truncated preview says so', (tester) async {
    final h = Harness({
      'GET /api/v1/preview/text': json(previewJson(truncated: true)),
    });
    await pumpPreview(tester, h);
    expect(find.text('Showing the first 256 KB of this file.'), findsOneWidget);
  });

  testWidgets('an error shows its message and Try again reloads',
      (tester) async {
    var fail = true;
    final h = Harness({
      'GET /api/v1/preview/text': (_) => fail
          ? const FakeResponse(
              400, {'error': 'binary file cannot be previewed as text'})
          : FakeResponse(200, previewJson()),
    });
    await pumpPreview(tester, h);
    expect(
        find.text('binary file cannot be previewed as text'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('line two', findRichText: true), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });
}
