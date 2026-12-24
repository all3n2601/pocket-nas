import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/screens/search_screen.dart';
import 'package:pocket_nas/widgets/empty_state.dart';

import 'support/fakes.dart';

Map<String, Object?> hit(String name, {String path = '', bool dir = false, String? snippet, int shareId = 1}) => {
      'share_id': shareId,
      'share_name': 'Media',
      'path': path.isEmpty ? name : path,
      'name': name,
      'is_dir': dir,
      'size': 2048,
      'modified_at': DateTime.now().toUtc().subtract(const Duration(hours: 2)).toIso8601String(),
      'kind': dir ? 'folder' : 'doc',
      'snippet': snippet,
    };

class Searches {
  final queries = <Map<String, dynamic>>[];
  FakeResponse Function(Map<String, dynamic>) answer = (_) => const FakeResponse(200, {'results': [], 'has_more': false});
}

Harness harness(Searches s, {Map<String, FakeResponse Function(RequestOptions)> extra = const {}}) => Harness({
      'GET /api/v1/search': (RequestOptions o) {
        s.queries.add(Map<String, dynamic>.from(o.queryParameters));
        return s.answer(o.queryParameters);
      },
      'GET /api/v1/index/status': json({'files': 1234, 'scanned_at': DateTime.now().toUtc().subtract(const Duration(minutes: 2)).toIso8601String(), 'scanning': false}),
      ...extra,
    });

Future<void> pumpSearch(WidgetTester tester, Harness h, {void Function(SearchResult?)? onResult}) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(
    app(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                final result = await Navigator.of(context).push<SearchResult>(MaterialPageRoute(builder: (_) => SearchScreen(api: h.api)));
                onResult?.call(result);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> typeQuery(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump(const Duration(milliseconds: 400)); // past the debounce
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows recent files when the query is empty', (tester) async {
    final s = Searches()..answer = (_) => FakeResponse(200, {'results': [hit('latest.txt'), hit('older.txt')], 'has_more': false});
    await pumpSearch(tester, harness(s));
    expect(find.text('Recent files'), findsOneWidget);
    expect(find.text('latest.txt'), findsOneWidget);
    expect(find.text('older.txt'), findsOneWidget);
    expect(s.queries.first.containsKey('q'), isFalse);
  });

  testWidgets('typing searches after a short pause and highlights the match', (tester) async {
    final s = Searches()
      ..answer = (q) => q['q'] == 'budg'
          ? FakeResponse(200, {'results': [hit('ideas.md', path: 'Notes/ideas.md', snippet: 'the \u0002quarterly\u0003 budget review')], 'has_more': false})
          : const FakeResponse(200, {'results': [], 'has_more': false});
    await pumpSearch(tester, harness(s));
    await typeQuery(tester, 'budg');
    expect(find.text('ideas.md'), findsOneWidget);
    expect(s.queries.last['q'], 'budg');
    expect(find.text('Recent files'), findsNothing);

    final rich = tester.widgetList<RichText>(find.byType(RichText)).firstWhere((w) => w.text.toPlainText() == 'the quarterly budget review');
    final marked = <String>[];
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.text != null && span.style?.fontWeight == FontWeight.w700) marked.add(span.text!);
      return true;
    });
    expect(marked, ['quarterly']);
  });

  testWidgets('a burst of typing sends one request', (tester) async {
    final s = Searches();
    await pumpSearch(tester, harness(s));
    final before = s.queries.length;
    await tester.enterText(find.byType(TextField), 'b');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'bu');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'bud');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(s.queries.length, before + 1);
    expect(s.queries.last['q'], 'bud');
  });

  testWidgets('kind chips set the type', (tester) async {
    final s = Searches();
    await pumpSearch(tester, harness(s));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Images'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(s.queries.last['type'], 'image');
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Images')).selected, isTrue);
  });

  testWidgets('the date filter sets after', (tester) async {
    final s = Searches();
    await pumpSearch(tester, harness(s));
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Past week').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(s.queries.last['after'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
  });

  testWidgets('says when nothing matches', (tester) async {
    final s = Searches();
    await pumpSearch(tester, harness(s));
    await typeQuery(tester, 'zzz');
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text('No files match “zzz”.'), findsOneWidget);
  });

  testWidgets('shows an error and retries', (tester) async {
    final s = Searches()..answer = (_) => const FakeResponse(500, {'error': 'boom'});
    await pumpSearch(tester, harness(s));
    expect(find.text('boom'), findsOneWidget);
    s.answer = (_) => FakeResponse(200, {'results': [hit('ok.txt')], 'has_more': false});
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('ok.txt'), findsOneWidget);
    expect(find.text('boom'), findsNothing);
  });

  testWidgets('show more appends the next page', (tester) async {
    final s = Searches()
      ..answer = (q) => q.containsKey('offset')
          ? FakeResponse(200, {'results': [hit('c.txt')], 'has_more': false})
          : FakeResponse(200, {'results': [hit('a.txt'), hit('b.txt')], 'has_more': true});
    await pumpSearch(tester, harness(s));
    await tester.scrollUntilVisible(find.text('Show more'), 200, scrollable: find.descendant(of: find.byKey(const Key('results')), matching: find.byType(Scrollable)).first);
    await tester.tap(find.text('Show more'));
    await tester.pumpAndSettle();
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('c.txt'), findsOneWidget);
    expect(s.queries.last['offset'], 2);
    expect(find.text('Show more'), findsNothing);
  });

  testWidgets('a slow Show more cannot overwrite a newer search', (tester) async {
    final gate = Completer<void>();
    final s = Searches()
      ..answer = (q) {
        if (q.containsKey('offset')) {
          return FakeResponse(200, {'results': [hit('stale.txt')], 'has_more': false}, gate.future);
        }
        if (q['q'] == 'new') return FakeResponse(200, {'results': [hit('fresh.txt')], 'has_more': false});
        return FakeResponse(200, {'results': [hit('a.txt'), hit('b.txt')], 'has_more': true});
      };
    await pumpSearch(tester, harness(s));
    await tester.scrollUntilVisible(find.text('Show more'), 200, scrollable: find.descendant(of: find.byKey(const Key('results')), matching: find.byType(Scrollable)).first);
    await tester.tap(find.text('Show more'));
    await tester.pump();
    await typeQuery(tester, 'new');
    expect(find.text('fresh.txt'), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('stale.txt'), findsNothing);
    expect(find.text('fresh.txt'), findsOneWidget);
  });

  testWidgets('tapping a result returns it', (tester) async {
    final s = Searches()..answer = (_) => FakeResponse(200, {'results': [hit('Reports', dir: true, shareId: 2)], 'has_more': false});
    SearchResult? picked;
    await pumpSearch(tester, harness(s), onResult: (r) => picked = r);
    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    expect(picked?.name, 'Reports');
    expect(picked?.shareId, 2);
    expect(picked?.isDir, isTrue);
  });

  testWidgets('shows the index size and rescans', (tester) async {
    final s = Searches();
    final h = harness(s, extra: {'POST /api/v1/index/rescan': json({'files': 1300, 'scanned_at': DateTime.now().toUtc().toIso8601String(), 'scanning': false})});
    await pumpSearch(tester, h);
    expect(find.textContaining('Indexed 1,234 files'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Rescan now'), 200, scrollable: find.descendant(of: find.byKey(const Key('results')), matching: find.byType(Scrollable)).first);
    await tester.tap(find.text('Rescan now'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Indexed 1,300 files'), findsOneWidget);
    expect(h.adapter.requests, contains('POST /api/v1/index/rescan'));
  });
}
