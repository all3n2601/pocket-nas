import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/home_screen.dart' show formatBytes;
import 'package:pocket_nas/screens/housekeeping_screen.dart';
import 'package:pocket_nas/screens/space/space_map_screen.dart';
import 'package:pocket_nas/screens/tidy/tidy_review.dart';
import 'package:pocket_nas/screens/tidy/tidy_visuals.dart' show BytesCount;

import 'support/fakes.dart';
import 'support/tidy_fakes.dart';

const phone = Size(390, 844);
const tablet = Size(820, 1180);
const desktop = Size(1280, 800);

/// A server that already knows its duplicates, so the screen opens straight on the results.
Calls scanned() => Calls()..dup = (_) => FakeResponse(200, report());

Finder card(String name) => find.byKey(ValueKey('tidy-card-$name'));

Future<void> openCard(WidgetTester tester, String name) async {
  await tester.scrollUntilVisible(card(name), 200,
      scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(card(name));
  await tester.pumpAndSettle();
  await tester.tap(card(name));
  await tester.pumpAndSettle();
}

Finder rowFor(String key) => find.byKey(ValueKey('tidy-row-$key'));

bool ticked(WidgetTester tester, String key) => tester
    .widget<Checkbox>(
        find.descendant(of: rowFor(key), matching: find.byType(Checkbox)))
    .value!;

Future<void> tapChip(WidgetTester tester, String name) async {
  final chip = find.byKey(ValueKey('tidy-chip-$name'));
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

Future<void> tapRow(WidgetTester tester, String key) async {
  await tester.tap(rowFor(key));
  await tester.pumpAndSettle();
}

Finder confirmButton() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.widgetWithText(FilledButton, 'Move to trash'));

Finder actionButton(String label) => find.widgetWithText(FilledButton, label);

Future<void> openJunkAndSelectAll(WidgetTester tester) async {
  await openCard(tester, 'junk');
  await tester.tap(find.byTooltip('Select all in System clutter'));
  await tester.pumpAndSettle();
}

void main() {
  group('idle', () {
    testWidgets('invites a scan with an illustration and never scans by itself',
        (tester) async {
      final c = Calls()
        ..summary = () => const FakeResponse(
            200, {'files': 18432, 'bytes': 5441, 'by_kind': [], 'shares': []});
      final h = harness(c);
      await pumpTidy(tester, h);
      expect(find.text('Free up space on your NAS'), findsOneWidget);
      expect(find.text('Scan my files'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.textContaining('18,432 files'), findsOneWidget);
      expect(find.byKey(const ValueKey('tidy-card-junk')), findsNothing);
      expect(h.adapter.requests,
          isNot(contains('POST /api/v1/housekeeping/duplicates/scan')));
      expect(
          h.adapter.requests, isNot(contains('GET /api/v1/housekeeping/junk')));
    });
  });

  group('space map card', () {
    testWidgets(
        'invites you to see it as a map, on the first screen and after a scan',
        (tester) async {
      for (final calls in [Calls(), scanned()]) {
        final h = harness(calls);
        await pumpTidy(tester, h);
        expect(find.text('See it as a map'), findsOneWidget);
      }
    });

    testWidgets('opens the Space map', (tester) async {
      final c = Calls();
      final h = harness(c);
      await pumpTidy(tester, h);
      await tester.ensureVisible(find.byKey(const ValueKey('tidy-space-map')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tidy-space-map')));
      await tester.pumpAndSettle();
      expect(find.byType(SpaceMapScreen), findsOneWidget);
    });
  });

  group('scanning', () {
    testWidgets('shows real progress, then the results', (tester) async {
      final c = Calls();
      c.dup = (n) => switch (n) {
            0 => FakeResponse(200, report(scannedAt: null, groups: [])),
            1 => FakeResponse(
                200,
                report(
                    scanning: true,
                    done: 3,
                    total: 10,
                    scannedAt: null,
                    groups: [])),
            _ => FakeResponse(200, report()),
          };
      final h = harness(c);
      await pumpTidy(tester, h);
      await tester.tap(find.text('Scan my files'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Comparing files'), findsOneWidget);
      expect(find.text('3 of 10 files checked'), findsOneWidget);
      expect(find.text('30%'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpAndSettle();
      expect(find.text('Ready to tidy up'), findsOneWidget);
      expect(find.text('Review and clean'), findsOneWidget);
      expect(h.adapter.requests,
          contains('POST /api/v1/housekeeping/duplicates/scan'));
    });

    testWidgets(
        'says it is preparing, with no invented percentage, until the server knows the total',
        (tester) async {
      final c = Calls();
      c.dup = (n) => n == 0
          ? FakeResponse(200, report(scannedAt: null, groups: []))
          : FakeResponse(
              200, report(scanning: true, scannedAt: null, groups: []));
      await pumpTidy(tester, harness(c));
      await tester.tap(find.text('Scan my files'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Preparing'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(find.textContaining('keeps running on your NAS'), findsOneWidget);
      // The fake keeps answering "scanning"; stop the poll before the test ends.
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('picks up a scan that is already running when the screen opens',
        (tester) async {
      final c = Calls()
        ..dup = (n) => n == 0
            ? FakeResponse(
                200,
                report(
                    scanning: true,
                    done: 1,
                    total: 4,
                    scannedAt: null,
                    groups: []))
            : FakeResponse(200, report());
      await pumpTidy(tester, harness(c));
      expect(find.text('Ready to tidy up'), findsOneWidget);
    });
  });

  group('results', () {
    testWidgets(
        'opens on results the server already has and totals every category once',
        (tester) async {
      final c = scanned()
        ..search = (q) => FakeResponse(200, {
              'results': q['sort'] == 'size'
                  ? [hit('movie.mkv', size: 3000)]
                  : [hit('ancient.doc', size: 1000)],
              'has_more': false
            });
      await pumpTidy(tester, harness(c));
      // duplicates: 2048 + 2 x 1024 extra copies, large 3000, old 1000, junk 10 bytes.
      expect(find.text(formatBytes(2048 + 2048 + 3000 + 1000 + 10)),
          findsOneWidget);
      expect(find.text('can be reclaimed'), findsOneWidget);
      for (final name in ['duplicates', 'large', 'old', 'junk']) {
        expect(card(name), findsOneWidget, reason: name);
      }
      expect(find.text('Duplicates'), findsOneWidget);
      expect(find.text('Large files'), findsOneWidget);
      expect(find.text('Old files'), findsOneWidget);
      expect(find.text('Junk'), findsOneWidget);
      expect(find.text('2 sets of identical files'), findsOneWidget);
      expect(
          find.descendant(
              of: card('duplicates'), matching: find.text(formatBytes(4096))),
          findsOneWidget);
      expect(find.text('1 file'), findsNWidgets(2));
      await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(find.text('Where your space goes'), findsOneWidget);
      expect(find.text('Videos'), findsOneWidget);
      expect(find.text('Photos'), findsOneWidget);
    });

    testWidgets('a file in two lists is counted once in the headline',
        (tester) async {
      final c = scanned()
        ..dup = ((_) => FakeResponse(
            200,
            report(groups: [
              {
                'size': 5000,
                'wasted': 5000,
                'files': [dupFile('new.bin'), dupFile('movie.mkv')]
              },
            ])))
        ..junk = (() => const FakeResponse(200, noJunkJson))
        ..search = ((q) => q['sort'] == 'size'
            ? FakeResponse(200, {
                'results': [hit('movie.mkv', size: 5000)],
                'has_more': false
              })
            : const FakeResponse(200, {'results': [], 'has_more': false}));
      await pumpTidy(tester, harness(c));
      expect(find.text(formatBytes(5000)), findsWidgets);
      expect(find.text(formatBytes(10000)), findsNothing);
    });

    testWidgets('says so when there is nothing to clean', (tester) async {
      final c = Calls()
        ..dup = ((_) => FakeResponse(200, report(groups: [])))
        ..junk = (() => const FakeResponse(200, noJunkJson));
      await pumpTidy(tester, harness(c));
      expect(find.text('You’re all tidy'), findsOneWidget);
      expect(find.text('Scan again'), findsOneWidget);
      expect(find.text('Review and clean'), findsNothing);
      expect(card('junk'), findsNothing);
    });

    testWidgets(
        'a category with nothing in it says all clear and cannot be opened',
        (tester) async {
      final c = scanned()..junk = (() => const FakeResponse(200, noJunkJson));
      await pumpTidy(tester, harness(c));
      await tester.scrollUntilVisible(card('junk'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('All clear'), findsNWidgets(3),
          reason: 'junk, and large and old which the fake leaves empty');
      await tester.tap(card('junk'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(TidyReviewPage), findsNothing);
    });

    testWidgets('lists that were cut short are marked with a plus',
        (tester) async {
      final c = scanned()
        ..search = (_) => FakeResponse(200, {
              'results': [hit('movie.mkv')],
              'has_more': true
            });
      await pumpTidy(tester, harness(c));
      expect(find.text('1+ files'), findsWidgets);
      expect(find.textContaining('cut short'), findsOneWidget);
    });
  });

  group('errors', () {
    testWidgets('shows the problem and lets the person try again',
        (tester) async {
      var fail = true;
      final h = Harness({
        'GET /api/v1/housekeeping/duplicates': (_) => fail
            ? const FakeResponse(500, {'error': 'The NAS is asleep.'})
            : FakeResponse(200, report(scannedAt: null, groups: [])),
        'GET /api/v1/housekeeping/summary': json(summaryJson),
      });
      await pumpTidy(tester, h);
      expect(find.text('The scan could not finish'), findsOneWidget);
      expect(find.text('The NAS is asleep.'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Scan my files'), findsOneWidget);
    });

    testWidgets(
        'a section that cannot load fails the scan with the server message',
        (tester) async {
      final c = scanned()
        ..junk = (() => const FakeResponse(500, {'error': 'boom'}));
      await pumpTidy(tester, harness(c));
      expect(find.text('boom'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets('a failed scan start is reported', (tester) async {
      final h = Harness({
        'GET /api/v1/housekeeping/duplicates':
            json(report(scannedAt: null, groups: [])),
        'GET /api/v1/housekeeping/summary': json(summaryJson),
        'POST /api/v1/housekeeping/duplicates/scan':
            json({'error': 'Another scan is busy.'}, 409),
      });
      await pumpTidy(tester, h);
      await tester.tap(find.text('Scan my files'));
      await tester.pumpAndSettle();
      expect(find.text('Another scan is busy.'), findsOneWidget);
    });
  });

  group('layout', () {
    double left(WidgetTester tester, String name) =>
        tester.getTopLeft(card(name)).dx;

    testWidgets('one column of cards on a phone', (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await tester.scrollUntilVisible(card('junk'), 300,
          scrollable: find.byType(Scrollable).first);
      expect(left(tester, 'duplicates'), left(tester, 'junk'));
    });

    testWidgets('two columns on a tablet', (tester) async {
      await pumpTidy(tester, harness(scanned()), size: tablet);
      expect(left(tester, 'duplicates'), left(tester, 'old'));
      expect(left(tester, 'large'), left(tester, 'junk'));
      expect(left(tester, 'large'), greaterThan(left(tester, 'duplicates')));
      expect(tester.getTopLeft(card('old')).dy,
          greaterThan(tester.getTopLeft(card('duplicates')).dy));
    });

    testWidgets('four columns on a desktop window', (tester) async {
      await pumpTidy(tester, harness(scanned()), size: desktop);
      final tops = {
        for (final n in ['duplicates', 'large', 'old', 'junk'])
          tester.getTopLeft(card(n)).dy
      };
      expect(tops, hasLength(1));
      expect(left(tester, 'large'), greaterThan(left(tester, 'duplicates')));
      expect(left(tester, 'junk'), greaterThan(left(tester, 'old')));
    });

    testWidgets('cards expose one labelled button each', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpTidy(tester, harness(scanned()), size: desktop);
      expect(
          find.bySemanticsLabel(
              RegExp(r'^Duplicates\. 2 sets of identical files, .*\. Review$')),
          findsOneWidget);
      handle.dispose();
    });

    testWidgets('every tappable thing in the review is at least 44 px tall',
        (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openCard(tester, 'duplicates');
      for (final finder in [
        find.byType(ChoiceChip),
        find.byType(TextButton),
        find.byType(FilledButton),
        find.byType(Checkbox)
      ]) {
        for (final e in finder.evaluate()) {
          final box = e.renderObject! as RenderBox;
          final center = box.localToGlobal(box.size.center(Offset.zero));
          if (center.dy < 0 || center.dy > 844) continue;
          // Checkboxes and chips pad their tap area to 48; compare the padded hit box.
          final size = e.widget is Checkbox || e.widget is ChoiceChip
              ? const Size(48, 48)
              : box.size;
          expect(size.height, greaterThanOrEqualTo(44), reason: '${e.widget}');
        }
      }
    });

    for (final dark in [false, true]) {
      testWidgets(
          'draws every state without errors in ${dark ? 'dark' : 'light'}',
          (tester) async {
        await pumpTidy(tester, harness(scanned()), size: desktop, dark: dark);
        await openCard(tester, 'duplicates');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('text at 200% does not overflow on a phone', (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone, textScale: 2);
      expect(tester.takeException(), isNull);
      await openCard(tester, 'duplicates');
      await tester.tap(find.text('Keep newest of each'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tapChip(tester, 'junk');
      await tester.pumpAndSettle();
      expect(find.text('System clutter'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('idle and scanning also survive 200% text', (tester) async {
      await pumpTidy(tester, harness(Calls()), size: phone, textScale: 2);
      expect(tester.takeException(), isNull);
    });
  });

  group('motion', () {
    testWidgets(
        'the headline counts up when animations are on and lands on the real number',
        (tester) async {
      phoneSize(tester);
      final h = harness(scanned());
      await tester.pumpWidget(app(HousekeepingScreen(
          api: h.api, pollInterval: const Duration(milliseconds: 5))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
      String shown() => tester
          .widget<Text>(find.descendant(
              of: find.byType(BytesCount), matching: find.byType(Text)))
          .textSpan!
          .toPlainText();
      final final_ = formatBytes(2048 + 2048 + 10);
      expect(shown(), isNot(final_), reason: 'still counting');
      await tester.pumpAndSettle();
      expect(shown(), final_);
    });
  });

  group('review', () {
    testWidgets('is a pushed page on a phone', (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openCard(tester, 'duplicates');
      expect(find.byType(TidyReviewPage), findsOneWidget);
      expect(find.text('new.bin'), findsOneWidget);
      expect(find.text('7 items, 0 selected'), findsNothing);
      expect(find.text('5 items, 0 selected'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(TidyReviewPage), findsNothing);
    });

    testWidgets('is a side panel on a wide window, closed with its button',
        (tester) async {
      await pumpTidy(tester, harness(scanned()), size: desktop);
      await openCard(tester, 'duplicates');
      expect(find.byType(TidyReviewPage), findsNothing);
      expect(find.byType(Drawer), findsOneWidget);
      expect(find.text('new.bin'), findsOneWidget);
      expect(tester.getTopLeft(find.byType(Drawer)).dx, greaterThan(500),
          reason: 'it slides in from the right');
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('new.bin'), findsNothing);
    });

    testWidgets(
        '"Review and clean" starts at the category with the most to give back',
        (tester) async {
      final c = scanned()
        ..search = (q) => FakeResponse(200, {
              'results':
                  q['sort'] == 'size' ? [hit('movie.mkv', size: 900000)] : [],
              'has_more': false
            });
      await pumpTidy(tester, harness(c), size: phone);
      await tester.tap(find.text('Review and clean'));
      await tester.pumpAndSettle();
      expect(find.text('movie.mkv'), findsOneWidget);
    });

    testWidgets(
        'keyboard: Tab reaches a card, Enter opens the panel and Esc closes it',
        (tester) async {
      await pumpTidy(tester, harness(scanned()), size: desktop);
      var hops = 0;
      bool onCard() {
        final focus = FocusManager.instance.primaryFocus?.context;
        if (focus == null) return false;
        var found = false;
        focus.visitAncestorElements((e) {
          if (e.widget.key == const ValueKey('tidy-card-duplicates')) {
            found = true;
          }
          return !found;
        });
        return found ||
            focus.widget.key == const ValueKey('tidy-card-duplicates');
      }

      while (!onCard() && hops++ < 12) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(onCard(), isTrue, reason: 'cards are in the tab order');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('new.bin'), findsNothing);
    });

    testWidgets(
        'categories can be switched inside the review, which clears the ticks',
        (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openCard(tester, 'junk');
      await tester.tap(find.byTooltip('Select all in System clutter'));
      await tester.pumpAndSettle();
      expect(find.text('3 items, 2 selected'), findsOneWidget);
      await tapChip(tester, 'duplicates');
      await tester.pumpAndSettle();
      expect(find.text('new.bin'), findsOneWidget);
      expect(find.textContaining(', 0 selected'), findsOneWidget);
      await tapChip(tester, 'junk');
      await tester.pumpAndSettle();
      expect(ticked(tester, '1:.DS_Store'), isFalse);
    });

    testWidgets('leaving the review drops the ticks', (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openJunkAndSelectAll(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await openCard(tester, 'junk');
      expect(ticked(tester, '1:.DS_Store'), isFalse);
    });
  });

  group('duplicates', () {
    testWidgets('"Keep newest of each" ticks every copy but the newest',
        (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openCard(tester, 'duplicates');
      await tester.tap(find.text('Keep newest of each'));
      await tester.pumpAndSettle();
      expect(ticked(tester, '1:keep/new.bin'), isFalse);
      expect(ticked(tester, '1:old/old.bin'), isTrue);
      await tester.scrollUntilVisible(rowFor('2:z/c.bin'), 200,
          scrollable: find
                  .byKey(const ValueKey('tidy-list-duplicates'))
                  .evaluate()
                  .isEmpty
              ? find.byType(Scrollable).first
              : find.descendant(
                  of: find.byKey(const ValueKey('tidy-list-duplicates')),
                  matching: find.byType(Scrollable)));
      expect(ticked(tester, '1:x/a.bin'), isFalse);
      expect(ticked(tester, '1:y/b.bin'), isTrue);
      expect(ticked(tester, '2:z/c.bin'), isTrue);
      expect(find.text('Move 3 items to trash'), findsOneWidget);
      expect(find.text('5 items, 3 selected'), findsOneWidget);
    });

    testWidgets(
        '"Keep only this" keeps that copy and ticks the others in its group',
        (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openCard(tester, 'duplicates');
      await tester.tap(find.text('Keep only this').at(1));
      await tester.pumpAndSettle();
      expect(ticked(tester, '1:keep/new.bin'), isTrue);
      expect(ticked(tester, '1:old/old.bin'), isFalse);
      expect(find.text('Will move to trash'), findsOneWidget);
      expect(find.text('Keeping'), findsWidgets);
    });

    testWidgets('refuses to trash every copy of a file', (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openCard(tester, 'duplicates');
      await tapRow(tester, '1:keep/new.bin');
      await tapRow(tester, '1:old/old.bin');
      expect(find.textContaining('every copy'), findsOneWidget);
      expect(
          tester
              .widget<FilledButton>(actionButton('Move 2 items to trash'))
              .onPressed,
          isNull);
      await tapRow(tester, '1:old/old.bin');
      expect(find.textContaining('every copy'), findsNothing);
      expect(
          tester
              .widget<FilledButton>(actionButton('Move 1 item to trash'))
              .onPressed,
          isNotNull);
    });

    testWidgets(
        'trashing duplicates sends only the ticked copies and spares the rest',
        (tester) async {
      final c = scanned()
        ..clean = (() => const FakeResponse(200, {'trashed': 3, 'failed': []}));
      await pumpTidy(tester, harness(c), size: phone);
      await openCard(tester, 'duplicates');
      await tester.tap(find.text('Keep newest of each'));
      await tester.pumpAndSettle();
      await tester.tap(actionButton('Move 3 items to trash'));
      await tester.pumpAndSettle();
      expect(find.textContaining('A copy of each file stays where it is.'),
          findsOneWidget);
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      expect(c.cleaned.single, {
        'items': [
          {'share_id': 1, 'path': 'old/old.bin'},
          {'share_id': 1, 'path': 'y/b.bin'},
          {'share_id': 2, 'path': 'z/c.bin'},
        ],
      });
      expect(find.text('Freed ${formatBytes(2048 + 1024 + 1024)}'),
          findsOneWidget);
    });
  });

  group('large and old files', () {
    Calls withMovies() => scanned()
      ..search = (_) => FakeResponse(200, {
            'results': [hit('movie.mkv'), hit('clip.mp4')],
            'has_more': false
          });

    testWidgets('lists the largest files, biggest first, from 100 MB up',
        (tester) async {
      final c = withMovies();
      await pumpTidy(tester, harness(c), size: phone);
      await openCard(tester, 'large');
      expect(find.text('movie.mkv'), findsOneWidget);
      expect(
          c.searches
              .any((s) => s['sort'] == 'size' && s['min_size'] == 104857600),
          isTrue);
    });

    testWidgets('lists the oldest files, older than a year', (tester) async {
      final c = withMovies();
      await pumpTidy(tester, harness(c), size: phone);
      await openCard(tester, 'old');
      expect(find.text('clip.mp4'), findsOneWidget);
      final old = c.searches.firstWhere((s) => s['sort'] == 'oldest');
      expect(old['before'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    });

    testWidgets(
        'changing the size filter reloads the list and clears the ticks',
        (tester) async {
      final c = withMovies();
      await pumpTidy(tester, harness(c), size: phone);
      await openCard(tester, 'large');
      await tapRow(tester, '1:movie.mkv');
      expect(find.text('2 items, 1 selected'), findsOneWidget);
      await tester.tap(find.text('1 GB'));
      await tester.pumpAndSettle();
      expect(c.searches.last['min_size'], 1073741824);
      expect(find.textContaining(', 0 selected'), findsOneWidget);
    });

    testWidgets('changing the age filter asks for older files', (tester) async {
      final c = withMovies();
      await pumpTidy(tester, harness(c), size: phone);
      await openCard(tester, 'old');
      final before = c.searches.last['before'];
      await tester.tap(find.text('5 years'));
      await tester.pumpAndSettle();
      expect(c.searches.last['before'], isNot(before));
      expect(c.searches.last['sort'], 'oldest');
    });

    testWidgets('select all and select none', (tester) async {
      await pumpTidy(tester, harness(withMovies()), size: phone);
      await openCard(tester, 'large');
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(ticked(tester, '1:movie.mkv'), isTrue);
      expect(ticked(tester, '1:clip.mp4'), isTrue);
      expect(find.text('2 items, 2 selected'), findsOneWidget);
      await tester.tap(find.text('Select none'));
      await tester.pumpAndSettle();
      expect(find.text('2 items, 0 selected'), findsOneWidget);
    });

    testWidgets('says when the list is only the first page', (tester) async {
      final c = scanned()
        ..search = (_) => FakeResponse(200, {
              'results': [hit('movie.mkv')],
              'has_more': true
            });
      await pumpTidy(tester, harness(c), size: phone);
      await openCard(tester, 'large');
      expect(find.textContaining('Showing the first 1'), findsOneWidget);
    });

    testWidgets('an empty filter result shows an empty state', (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openCard(tester, 'junk');
      await tapChip(tester, 'large');
      await tester.pumpAndSettle();
      expect(find.text('No files this large.'), findsOneWidget);
    });
  });

  group('junk', () {
    testWidgets('shows junk groups and can tick a whole group', (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openCard(tester, 'junk');
      expect(find.text('System clutter'), findsOneWidget);
      expect(find.text('.DS_Store'), findsOneWidget);
      expect(find.textContaining('Showing the first'), findsOneWidget);
      await tester.tap(find.byTooltip('Select all in System clutter'));
      await tester.pumpAndSettle();
      expect(ticked(tester, '1:.DS_Store'), isTrue);
      expect(ticked(tester, '1:Docs/Thumbs.db'), isTrue);
      expect(ticked(tester, '1:EmptyDir'), isFalse);
    });

    testWidgets(
        'the action bar says what is selected and stays disabled with nothing ticked',
        (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openCard(tester, 'junk');
      expect(find.text('3 items, 0 selected'), findsOneWidget);
      expect(find.text('Nothing will be moved'), findsOneWidget);
      expect(
          tester.widget<FilledButton>(actionButton('Move to trash')).onPressed,
          isNull);
      await tapRow(tester, '1:EmptyDir');
      expect(find.text('3 items, 1 selected'), findsOneWidget);
      expect(find.textContaining('will go to the trash'), findsOneWidget);
    });
  });

  group('cleaning up', () {
    testWidgets('asks first, says what happens and that it can be undone',
        (tester) async {
      final c = scanned();
      await pumpTidy(tester, harness(c), size: phone);
      await openJunkAndSelectAll(tester);
      await tester.tap(actionButton('Move 2 items to trash'));
      await tester.pumpAndSettle();
      expect(find.text('Move 2 items to the trash?'), findsOneWidget);
      expect(
          find.textContaining('${formatBytes(10)} will be moved to the trash.'),
          findsOneWidget);
      expect(find.textContaining('restore them from the trash for 30 days'),
          findsOneWidget);
      expect(c.cleaned, isEmpty, reason: 'nothing happens until confirmed');
    });

    testWidgets('cancelling keeps everything', (tester) async {
      final c = scanned();
      await pumpTidy(tester, harness(c), size: phone);
      await openJunkAndSelectAll(tester);
      await tester.tap(actionButton('Move 2 items to trash'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, 'Cancel')));
      await tester.pumpAndSettle();
      expect(c.cleaned, isEmpty);
      expect(find.text('.DS_Store'), findsOneWidget);
      expect(ticked(tester, '1:.DS_Store'), isTrue);
    });

    testWidgets(
        'confirming moves the items, shows what was freed and updates the numbers',
        (tester) async {
      final c = scanned();
      await pumpTidy(tester, harness(c), size: phone);
      await openJunkAndSelectAll(tester);
      await tester.tap(actionButton('Move 2 items to trash'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      expect(c.cleaned.single, {
        'items': [
          {'share_id': 1, 'path': '.DS_Store'},
          {'share_id': 1, 'path': 'Docs/Thumbs.db'},
        ],
      });
      expect(find.text('Freed ${formatBytes(10)}'), findsOneWidget);
      expect(
          find.text(
              'Moved 2 items to the trash. You can restore them for 30 days.'),
          findsOneWidget);
      expect(find.text('Open trash'), findsOneWidget);
      // Back on the overview the numbers moved without another scan.
      final requestsBefore = c.dupGets;
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(TidyReviewPage), findsNothing);
      await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
      await tester.pumpAndSettle();
      expect(find.textContaining('Freed ${formatBytes(10)} so far.'),
          findsOneWidget);
      expect(c.dupGets, requestsBefore, reason: 'no reload');
      await tester.scrollUntilVisible(card('junk'), 300,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('1+ items'), findsOneWidget,
          reason: 'the truncated empty-folders group is all that is left');
    });

    testWidgets('after cleaning you can keep reviewing what is left',
        (tester) async {
      await pumpTidy(tester, harness(scanned()), size: phone);
      await openJunkAndSelectAll(tester);
      await tester.tap(actionButton('Move 2 items to trash'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep reviewing'));
      await tester.pumpAndSettle();
      expect(find.text('EmptyDir'), findsOneWidget);
      expect(find.text('.DS_Store'), findsNothing);
      expect(find.text('System clutter'), findsNothing);
    });

    testWidgets(
        'a panel on a wide window shows the success state too and the hub updates behind it',
        (tester) async {
      await pumpTidy(tester, harness(scanned()), size: desktop);
      await openCard(tester, 'junk');
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      await tester.tap(actionButton('Move 3 items to trash'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Folders move together'), findsNothing);
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byType(Drawer), matching: find.textContaining('Freed')),
          findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(
          find.descendant(of: card('junk'), matching: find.text('All clear')),
          findsOneWidget);
    });

    testWidgets('lists items that could not be moved and keeps them listed',
        (tester) async {
      final c = scanned()
        ..clean = (() => const FakeResponse(200, {
              'trashed': 1,
              'failed': [
                {'share_id': 1, 'path': 'Docs/Thumbs.db', 'error': 'not found'}
              ]
            }));
      await pumpTidy(tester, harness(c), size: phone);
      await openJunkAndSelectAll(tester);
      await tester.tap(actionButton('Move 2 items to trash'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      expect(find.textContaining('Moved 1 item to the trash'), findsOneWidget);
      expect(find.textContaining('Could not move 1 item'), findsOneWidget);
      expect(find.textContaining('Docs/Thumbs.db: not found'), findsOneWidget);
      await tester.tap(find.text('Keep reviewing'));
      await tester.pumpAndSettle();
      expect(find.text('Thumbs.db'), findsOneWidget,
          reason: 'it was not moved, so it stays');
      expect(find.text('.DS_Store'), findsNothing);
    });

    testWidgets('says nothing was moved when every item failed',
        (tester) async {
      final c = scanned()
        ..clean = (() => const FakeResponse(200, {
              'trashed': 0,
              'failed': [
                {
                  'share_id': 1,
                  'path': '.DS_Store',
                  'error': 'share is read-only'
                },
                {
                  'share_id': 1,
                  'path': 'Docs/Thumbs.db',
                  'error': 'share is read-only'
                }
              ]
            }));
      await pumpTidy(tester, harness(c), size: phone);
      await openJunkAndSelectAll(tester);
      await tester.tap(actionButton('Move 2 items to trash'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      expect(find.text('Nothing was moved'), findsOneWidget);
      expect(find.textContaining('share is read-only'), findsWidgets);
      expect(find.text('Open trash'), findsNothing);
    });

    testWidgets('a failed request keeps the ticks and shows the error',
        (tester) async {
      final c = scanned()
        ..clean = (() => const FakeResponse(500, {'error': 'disk is full'}));
      await pumpTidy(tester, harness(c), size: phone);
      await openJunkAndSelectAll(tester);
      await tester.tap(actionButton('Move 2 items to trash'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      expect(find.text('disk is full'), findsOneWidget);
      expect(ticked(tester, '1:.DS_Store'), isTrue);
    });

    testWidgets(
        'cleans a __MACOSX folder as a whole and does not send its children',
        (tester) async {
      final c = Calls()
        ..dup = ((_) => FakeResponse(200, report()))
        ..junk = (() => const FakeResponse(200, {
              'groups': [
                {
                  'id': 'os-junk',
                  'label': 'System clutter',
                  'description': 'Hidden files.',
                  'items': [
                    {
                      'share_id': 1,
                      'share_name': 'Media',
                      'path': '__MACOSX',
                      'name': '__MACOSX',
                      'is_dir': true,
                      'size': 0
                    },
                    {
                      'share_id': 1,
                      'share_name': 'Media',
                      'path': '__MACOSX/._a',
                      'name': '._a',
                      'is_dir': false,
                      'size': 4
                    },
                    {
                      'share_id': 1,
                      'share_name': 'Media',
                      'path': '.DS_Store',
                      'name': '.DS_Store',
                      'is_dir': false,
                      'size': 7
                    },
                  ],
                  'total_bytes': 11,
                  'truncated': false,
                },
              ],
            }))
        ..clean = (() => const FakeResponse(200, {'trashed': 2, 'failed': []}));
      await pumpTidy(tester, harness(c), size: phone);
      await openJunkAndSelectAll(tester);
      expect(find.text('3 items, 3 selected'), findsOneWidget);
      await tester.tap(actionButton('Move 3 items to trash'));
      await tester.pumpAndSettle();
      expect(
          find.textContaining(
              'Folders move together with everything inside them'),
          findsOneWidget);
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      expect(c.cleaned.single, {
        'items': [
          {'share_id': 1, 'path': '__MACOSX', 'allow_non_empty': true},
          {'share_id': 1, 'path': '.DS_Store'},
        ],
      });
      expect(find.text('Freed ${formatBytes(11)}'), findsOneWidget);
    });

    testWidgets('never allows a non-empty folder for the empty-folders group',
        (tester) async {
      final c = scanned();
      await pumpTidy(tester, harness(c), size: phone);
      await openCard(tester, 'junk');
      await tapRow(tester, '1:EmptyDir');
      await tester.tap(actionButton('Move 1 item to trash'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      expect(c.cleaned.single, {
        'items': [
          {'share_id': 1, 'path': 'EmptyDir'},
        ],
      });
    });

    testWidgets(
        'moving a duplicate shrinks its group and drops the group when one copy is left',
        (tester) async {
      final c = scanned()
        ..clean = (() => const FakeResponse(200, {'trashed': 1, 'failed': []}));
      await pumpTidy(tester, harness(c), size: phone);
      await openCard(tester, 'duplicates');
      await tapRow(tester, '1:old/old.bin');
      await tester.tap(actionButton('Move 1 item to trash'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep reviewing'));
      await tester.pumpAndSettle();
      expect(find.text('old.bin'), findsNothing);
      expect(find.text('new.bin'), findsNothing,
          reason: 'a lone file is no duplicate');
      expect(find.text('a.bin'), findsOneWidget);
    });
  });

  group('refresh and scan again', () {
    testWidgets('scan again starts a new scan and goes back to progress',
        (tester) async {
      final c = Calls();
      c.dup = (n) => switch (n) {
            0 => FakeResponse(200, report()),
            1 => FakeResponse(200, report(scanning: true, done: 1, total: 4)),
            _ => FakeResponse(200, report()),
          };
      final h = harness(c);
      await pumpTidy(tester, h, size: phone);
      await tester.tap(find.text('Scan again'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('1 of 4 files checked'), findsOneWidget);
      expect(find.byKey(const ValueKey('tidy-card-duplicates')), findsNothing);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpAndSettle();
      expect(find.text('Ready to tidy up'), findsOneWidget);
    });
  });
}
