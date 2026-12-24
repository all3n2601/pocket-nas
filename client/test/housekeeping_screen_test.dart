import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/home_screen.dart' show formatBytes;
import 'package:pocket_nas/screens/housekeeping_screen.dart';

import 'support/fakes.dart';

Map<String, Object?> dupFile(String path, {int share = 1, String modified = '2026-03-01T00:00:00Z'}) => {
      'share_id': share,
      'share_name': 'Media',
      'path': path,
      'name': path.split('/').last,
      'modified_at': modified,
    };

Map<String, Object?> report({bool scanning = false, int done = 0, int total = 0, String? scannedAt = '2026-12-16T10:00:00Z', List<Object?>? groups}) => {
      'scanning': scanning,
      'done': done,
      'total': total,
      'scanned_at': scannedAt,
      'wasted_bytes': 4096,
      'groups': groups ??
          [
            {'size': 2048, 'wasted': 2048, 'files': [dupFile('keep/new.bin', modified: '2026-05-01T00:00:00Z'), dupFile('old/old.bin')]},
            {'size': 1024, 'wasted': 2048, 'files': [dupFile('x/a.bin'), dupFile('y/b.bin'), dupFile('z/c.bin', share: 2)]},
          ],
    };

const summaryJson = {
  'files': 8,
  'bytes': 5441,
  'by_kind': [
    {'kind': 'video', 'files': 1, 'bytes': 5000},
    {'kind': 'image', 'files': 2, 'bytes': 400},
  ],
  'shares': [
    {
      'share_id': 1,
      'share_name': 'Media',
      'files': 8,
      'bytes': 5441,
      'folders': [{'name': 'Photos', 'files': 1, 'bytes': 300}],
    },
  ],
};

Map<String, Object?> hit(String name, {int size = 2000000}) => {
      'share_id': 1,
      'share_name': 'Media',
      'path': name,
      'name': name,
      'is_dir': false,
      'size': size,
      'modified_at': '2020-01-01T00:00:00Z',
      'kind': 'video',
      'snippet': null,
    };

const junkJson = {
  'groups': [
    {
      'id': 'os-junk',
      'label': 'System clutter',
      'description': 'Hidden files macOS and Windows leave behind.',
      'items': [
        {'share_id': 1, 'share_name': 'Media', 'path': '.DS_Store', 'name': '.DS_Store', 'is_dir': false, 'size': 7},
        {'share_id': 1, 'share_name': 'Media', 'path': 'Docs/Thumbs.db', 'name': 'Thumbs.db', 'is_dir': false, 'size': 3},
      ],
      'total_bytes': 10,
      'truncated': false,
    },
    {
      'id': 'empty-folders',
      'label': 'Empty folders',
      'description': 'Folders with nothing inside.',
      'items': [
        {'share_id': 1, 'share_name': 'Media', 'path': 'EmptyDir', 'name': 'EmptyDir', 'is_dir': true, 'size': 0},
      ],
      'total_bytes': 0,
      'truncated': true,
    },
  ],
};

class Calls {
  final searches = <Map<String, dynamic>>[];
  final cleaned = <Object?>[];
  var dupGets = 0;
  FakeResponse Function(Map<String, dynamic>) search = (_) => const FakeResponse(200, {'results': [], 'has_more': false});
  FakeResponse Function(int) dup = (_) => FakeResponse(200, report(scannedAt: null, groups: []));
  FakeResponse Function() summary = () => const FakeResponse(200, summaryJson);
  FakeResponse Function() clean = () => const FakeResponse(200, {'trashed': 2, 'failed': []});
}

Harness harness(Calls c) => Harness({
      'GET /api/v1/housekeeping/summary': (_) => c.summary(),
      'GET /api/v1/housekeeping/junk': json(junkJson),
      'GET /api/v1/housekeeping/duplicates': (_) => c.dup(c.dupGets++),
      'POST /api/v1/housekeeping/duplicates/scan': json({'scanning': true}, 202),
      'POST /api/v1/index/rescan': json({'files': 8, 'scanned_at': null, 'scanning': false}),
      'GET /api/v1/search': (RequestOptions o) {
        c.searches.add(Map<String, dynamic>.from(o.queryParameters));
        return c.search(o.queryParameters);
      },
      'POST /api/v1/housekeeping/clean': (RequestOptions o) {
        c.cleaned.add(o.data);
        return c.clean();
      },
    });

Future<void> pumpTidy(WidgetTester tester, Harness h) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(HousekeepingScreen(api: h.api, pollInterval: const Duration(milliseconds: 5))));
  await tester.pumpAndSettle();
}

Future<void> openTab(WidgetTester tester, String label) async {
  // The tab bar scrolls on a phone, so bring the tab into view first.
  await tester.ensureVisible(find.widgetWithText(Tab, label));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(Tab, label));
  await tester.pumpAndSettle();
}

CheckboxListTile row(WidgetTester tester, String name) => tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, name));

Finder confirmButton() => find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(TextButton, 'Move to trash'));

void main() {
  testWidgets('the overview shows where the space goes', (tester) async {
    await pumpTidy(tester, harness(Calls()));
    expect(find.text(formatBytes(5441)), findsWidgets);
    expect(find.textContaining('8 files'), findsWidgets);
    expect(find.text('Videos'), findsOneWidget);
    expect(find.text(formatBytes(5000)), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
  });

  testWidgets('offers to scan when nothing is indexed yet', (tester) async {
    final c = Calls();
    var calls = 0;
    c.summary = () => calls++ == 0 ? const FakeResponse(200, {'files': 0, 'bytes': 0, 'by_kind': [], 'shares': []}) : const FakeResponse(200, summaryJson);
    final h = harness(c);
    await pumpTidy(tester, h);
    expect(find.text('Nothing indexed yet.'), findsOneWidget);
    await tester.tap(find.text('Scan now'));
    await tester.pumpAndSettle();
    expect(h.adapter.requests, contains('POST /api/v1/index/rescan'));
    expect(find.text('Videos'), findsOneWidget);
  });

  testWidgets('finds duplicates, showing progress, then the groups', (tester) async {
    final c = Calls();
    c.dup = (n) => switch (n) {
          0 => FakeResponse(200, report(scannedAt: null, groups: [])),
          1 => FakeResponse(200, report(scanning: true, done: 3, total: 10, scannedAt: null, groups: [])),
          _ => FakeResponse(200, report()),
        };
    final h = harness(c);
    await pumpTidy(tester, h);
    await openTab(tester, 'Duplicates');
    await tester.tap(find.text('Find duplicates'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.textContaining('3 of 10'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpAndSettle();
    expect(find.text('new.bin'), findsOneWidget);
    expect(find.text('old.bin'), findsOneWidget);
    expect(find.textContaining('${formatBytes(4096)} wasted'), findsOneWidget);
    expect(h.adapter.requests, contains('POST /api/v1/housekeeping/duplicates/scan'));
  });

  Future<void> openDuplicates(WidgetTester tester) async {
    final c = Calls()..dup = (_) => FakeResponse(200, report());
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Duplicates');
  }

  testWidgets('selects every copy but the newest in each group', (tester) async {
    await openDuplicates(tester);
    await tester.tap(find.text('Select all but the newest'));
    await tester.pumpAndSettle();
    expect(row(tester, 'new.bin').value, isFalse);
    expect(row(tester, 'old.bin').value, isTrue);
    expect(row(tester, 'a.bin').value, isFalse);
    expect(row(tester, 'b.bin').value, isTrue);
    expect(row(tester, 'c.bin').value, isTrue);
    expect(find.text('Move 3 items to trash'), findsOneWidget);
  });

  testWidgets('refuses to trash every copy of a file', (tester) async {
    await openDuplicates(tester);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'new.bin'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'old.bin'));
    await tester.pumpAndSettle();
    expect(find.textContaining('every copy'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Move 2 items to trash'));
    expect(button.onPressed, isNull);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'old.bin'));
    await tester.pumpAndSettle();
    expect(find.textContaining('every copy'), findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Move 1 item to trash')).onPressed, isNotNull);
  });

  testWidgets('lists the largest files', (tester) async {
    final c = Calls()..search = (_) => FakeResponse(200, {'results': [hit('movie.mkv')], 'has_more': false});
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Large');
    expect(find.text('movie.mkv'), findsOneWidget);
    expect(c.searches.last['sort'], 'size');
    expect(c.searches.last['min_size'], 104857600);
  });

  testWidgets('lists the oldest files', (tester) async {
    final c = Calls()..search = (_) => FakeResponse(200, {'results': [hit('ancient.doc')], 'has_more': false});
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Old');
    expect(find.text('ancient.doc'), findsOneWidget);
    expect(c.searches.last['sort'], 'oldest');
    expect(c.searches.last['before'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
  });

  testWidgets('shows junk groups and can select a whole group', (tester) async {
    await pumpTidy(tester, harness(Calls()));
    await openTab(tester, 'Junk');
    expect(find.text('System clutter'), findsOneWidget);
    expect(find.text('.DS_Store'), findsOneWidget);
    expect(find.textContaining('Showing the first'), findsOneWidget);
    await tester.tap(find.byTooltip('Select all in System clutter'));
    await tester.pumpAndSettle();
    expect(row(tester, '.DS_Store').value, isTrue);
    expect(row(tester, 'Thumbs.db').value, isTrue);
    expect(row(tester, 'EmptyDir').value, isFalse);
  });

  testWidgets('moves the selection to the trash after confirming', (tester) async {
    final c = Calls();
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Junk');
    await tester.tap(find.byTooltip('Select all in System clutter'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 items selected'), findsOneWidget);
    await tester.tap(find.text('Move 2 items to trash'));
    await tester.pumpAndSettle();
    expect(c.cleaned, isEmpty, reason: 'nothing happens until confirmed');
    await tester.tap(confirmButton());
    await tester.pumpAndSettle();
    expect(c.cleaned.single, {
      'items': [
        {'share_id': 1, 'path': '.DS_Store'},
        {'share_id': 1, 'path': 'Docs/Thumbs.db'},
      ],
    });
    expect(find.textContaining('Moved 2 items to the trash'), findsOneWidget);
    expect(find.text('.DS_Store'), findsNothing);
    expect(find.text('System clutter'), findsNothing);
    expect(find.text('EmptyDir'), findsOneWidget);
  });

  testWidgets('cancelling the confirmation keeps everything', (tester) async {
    final c = Calls();
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Junk');
    await tester.tap(find.byTooltip('Select all in System clutter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move 2 items to trash'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(TextButton, 'Cancel')));
    await tester.pumpAndSettle();
    expect(c.cleaned, isEmpty);
    expect(find.text('.DS_Store'), findsOneWidget);
  });

  testWidgets('lists items that could not be moved and keeps them listed', (tester) async {
    final c = Calls()..clean = () => const FakeResponse(200, {'trashed': 1, 'failed': [{'share_id': 1, 'path': 'Docs/Thumbs.db', 'error': 'not found'}]});
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Junk');
    await tester.tap(find.byTooltip('Select all in System clutter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move 2 items to trash'));
    await tester.pumpAndSettle();
    await tester.tap(confirmButton());
    await tester.pumpAndSettle();
    expect(find.textContaining('Moved 1 item to the trash'), findsOneWidget);
    expect(find.textContaining('Could not move 1 item'), findsOneWidget);
    expect(find.textContaining('Docs/Thumbs.db: not found'), findsOneWidget);
    expect(find.text('Thumbs.db'), findsOneWidget, reason: 'it was not moved, so it stays');
    expect(find.text('.DS_Store'), findsNothing);
  });

  testWidgets('shows an error when a section cannot load', (tester) async {
    final h = Harness({
      'GET /api/v1/housekeeping/summary': json(summaryJson),
      'GET /api/v1/housekeeping/junk': json({'error': 'boom'}, 500),
    });
    await pumpTidy(tester, h);
    await openTab(tester, 'Junk');
    expect(find.text('boom'), findsOneWidget);
  });

  testWidgets('the action bar is hidden with nothing selected and a tab change clears the selection', (tester) async {
    await pumpTidy(tester, harness(Calls()));
    await openTab(tester, 'Junk');
    expect(find.textContaining('selected'), findsNothing);
    await tester.tap(find.byTooltip('Select all in System clutter'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 items selected'), findsOneWidget);
    await openTab(tester, 'Overview');
    expect(find.textContaining('selected'), findsNothing);
    await openTab(tester, 'Junk');
    expect(row(tester, '.DS_Store').value, isFalse);
  });

  testWidgets('changing a filter clears the selection', (tester) async {
    final c = Calls()..search = (_) => FakeResponse(200, {'results': [hit('movie.mkv'), hit('clip.mp4')], 'has_more': false});
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Large');
    await tester.tap(find.widgetWithText(CheckboxListTile, 'movie.mkv'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 item selected'), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 GB').last);
    await tester.pumpAndSettle();
    expect(c.searches.last['min_size'], 1073741824);
    expect(find.textContaining('selected'), findsNothing);
  });

  testWidgets('scanning again hides the old groups and clears the selection', (tester) async {
    final c = Calls();
    c.dup = (n) => switch (n) {
          0 => FakeResponse(200, report()),
          1 => FakeResponse(200, report(scanning: true, done: 1, total: 4)),
          _ => FakeResponse(200, report()),
        };
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Duplicates');
    await tester.tap(find.text('Select all but the newest'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 items selected'), findsOneWidget);
    await tester.tap(find.text('Scan again'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.textContaining('1 of 4'), findsOneWidget);
    expect(find.text('new.bin'), findsNothing);
    expect(find.textContaining('selected'), findsNothing);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpAndSettle();
    expect(find.text('new.bin'), findsOneWidget);
    expect(row(tester, 'old.bin').value, isFalse);
  });

  testWidgets('says it is preparing while the index refreshes before hashing', (tester) async {
    final c = Calls();
    c.dup = (n) => n == 0 ? FakeResponse(200, report(scannedAt: null, groups: [])) : FakeResponse(200, report(scanning: true, scannedAt: null, groups: []));
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Duplicates');
    await tester.tap(find.text('Find duplicates'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.textContaining('Preparing'), findsOneWidget);
    // The fake keeps answering "scanning"; stop the poll before the test ends.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('still shows groups after a server restart, when there is no scan time yet', (tester) async {
    final c = Calls()..dup = (_) => FakeResponse(200, report(scannedAt: null));
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Duplicates');
    expect(find.text('new.bin'), findsOneWidget);
    expect(find.textContaining('2 groups of identical files'), findsOneWidget);
    expect(find.text('Scan again'), findsOneWidget);
  });

  testWidgets('cleans a __MACOSX folder as a whole and does not send its children', (tester) async {
    final c = Calls();
    final h = Harness({
      'GET /api/v1/housekeeping/summary': json(summaryJson),
      'GET /api/v1/housekeeping/junk': json({
        'groups': [
          {
            'id': 'os-junk',
            'label': 'System clutter',
            'description': 'Hidden files.',
            'items': [
              {'share_id': 1, 'share_name': 'Media', 'path': '__MACOSX', 'name': '__MACOSX', 'is_dir': true, 'size': 0},
              {'share_id': 1, 'share_name': 'Media', 'path': '__MACOSX/._a', 'name': '._a', 'is_dir': false, 'size': 4},
              {'share_id': 1, 'share_name': 'Media', 'path': '.DS_Store', 'name': '.DS_Store', 'is_dir': false, 'size': 7},
            ],
            'total_bytes': 11,
            'truncated': false,
          },
        ],
      }),
      'POST /api/v1/housekeeping/clean': (RequestOptions o) {
        c.cleaned.add(o.data);
        return const FakeResponse(200, {'trashed': 2, 'failed': []});
      },
    });
    await pumpTidy(tester, h);
    await openTab(tester, 'Junk');
    await tester.tap(find.byTooltip('Select all in System clutter'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 items selected'), findsOneWidget);
    await tester.tap(find.text('Move 3 items to trash'));
    await tester.pumpAndSettle();
    await tester.tap(confirmButton());
    await tester.pumpAndSettle();
    expect(c.cleaned.single, {
      'items': [
        {'share_id': 1, 'path': '__MACOSX', 'allow_non_empty': true},
        {'share_id': 1, 'path': '.DS_Store'},
      ],
    });
    expect(find.text('._a'), findsNothing);
    expect(find.textContaining('Moved 2 items to the trash'), findsOneWidget);
  });

  testWidgets('never allows a non-empty folder for the empty-folders group', (tester) async {
    final c = Calls();
    await pumpTidy(tester, harness(c));
    await openTab(tester, 'Junk');
    await tester.tap(find.widgetWithText(CheckboxListTile, 'EmptyDir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move 1 item to trash'));
    await tester.pumpAndSettle();
    await tester.tap(confirmButton());
    await tester.pumpAndSettle();
    expect(c.cleaned.single, {
      'items': [
        {'share_id': 1, 'path': 'EmptyDir'},
      ],
    });
  });
}
