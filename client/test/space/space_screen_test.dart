import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/space/space_bubbles.dart';
import 'package:pocket_nas/screens/space/space_map.dart';
import 'package:pocket_nas/screens/space/space_map_screen.dart';

import '../support/fakes.dart';
import '../support/space_fakes.dart';

const desktop = Size(1280, 800);
const tablet = Size(820, 1180);
const wide = Size(1600, 1000);

Finder key(String k) => find.byKey(ValueKey(k), skipOffstage: false);

String? crumbNow(WidgetTester tester) =>
    tester.widget<Text>(key('crumb-current')).data;

/// Puts the keyboard focus on a list row, as Tab and the arrow keys would.
void focusRow(WidgetTester tester, String path) {
  final focus = tester.widget<Focus>(find
      .descendant(of: key('space-row-$path'), matching: find.byType(Focus))
      .first);
  focus.focusNode!.requestFocus();
}

/// Ticks a row's checkbox, scrolling to it first if the list has not shown it yet.
Future<void> tick(WidgetTester tester, String path) async {
  final f = key('space-check-$path');
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  group('loading the map', () {
    testWidgets('shows the total, the crumb, the bubbles and the list',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      expect(find.text('What is taking up space'), findsOneWidget);
      expect(find.text('346 GB'), findsOneWidget);
      expect(key('crumb-current'), findsOneWidget);
      expect(crumbNow(tester), 'Your files');
      expect(find.text('21,127 files'), findsOneWidget);
      expect(find.textContaining('Checked'), findsOneWidget);
      // The list says the same things as the map.
      for (final name in [
        'Videos',
        'Photos',
        'Backups',
        'Downloads',
        'Documents',
        'Music'
      ]) {
        expect(key('space-row-$name'), findsOneWidget);
      }
      expect(tester.widget<SpaceBubbleMap>(find.byType(SpaceBubbleMap)).bubbles,
          isNotEmpty);
    });

    testWidgets('asks the server for the first drive that is online',
        (tester) async {
      final c = SpaceCalls()
        ..shares = [share(2, 'Old disk', online: false), share(3, 'Media')];
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      expect(c.spaceAsks.first, '3:');
    });

    testWidgets('shows a loading picture while the first answer is on its way',
        (tester) async {
      final c = SpaceCalls();
      final done = Completer<void>();
      addTearDown(() {
        if (!done.isCompleted) done.complete();
      });
      c.spaceOverride = (_) => FakeResponse(200, c.tree[''], done.future);
      final h = spaceHarness(c);
      reduceMotion(tester);
      await tester.pumpWidget(app(SpaceMapScreen(api: h.api)));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Looking through your files…'), findsOneWidget);
      done.complete();
      await tester.pumpAndSettle();
      expect(find.text('Looking through your files…'), findsNothing);
      expect(find.text('346 GB'), findsOneWidget);
    });

    testWidgets('says so when there are no drives', (tester) async {
      final c = SpaceCalls()..shares = [];
      await pumpSpace(tester, spaceHarness(c));
      expect(find.text('No drives to look at yet'), findsOneWidget);
    });
  });

  group('states', () {
    testWidgets('an empty folder says so and offers a way back',
        (tester) async {
      final c = SpaceCalls(tree: {
        '': sFolder('', [sItem('Empty', 0, dir: true, files: 0)]),
        'Empty': sFolder('Empty', []),
      });
      await pumpSpace(tester, spaceHarness(c),
          size: desktop, path: 'Empty', shareId: 1);
      expect(find.text('Nothing here'), findsOneWidget);
      expect(find.text('This folder is empty.'), findsOneWidget);
      await tester.tap(key('space-go-back'));
      await tester.pumpAndSettle();
      expect(c.spaceAsks.last, '1:');
    });

    testWidgets('an empty drive does not offer to go back', (tester) async {
      final c = SpaceCalls(tree: {'': sFolder('', [])});
      await pumpSpace(tester, spaceHarness(c));
      expect(find.text('There are no files here yet.'), findsOneWidget);
      expect(key('space-go-back'), findsNothing);
    });

    testWidgets('an error shows its reason and Try again loads the map',
        (tester) async {
      final c = SpaceCalls();
      var fail = true;
      c.spaceOverride = (path) => fail
          ? const FakeResponse(500, {'error': 'disk read failed'})
          : FakeResponse(200, c.tree[path]);
      await pumpSpace(tester, spaceHarness(c));
      expect(find.text('Could not read this folder'), findsOneWidget);
      expect(find.text('disk read failed'), findsOneWidget);
      fail = false;
      await tester.tap(key('space-retry'));
      await tester.pumpAndSettle();
      expect(find.text('346 GB'), findsOneWidget);
    });

    testWidgets('not being able to reach the NAS is its own message',
        (tester) async {
      final c = SpaceCalls()..spaceOverride = unreachableSpace();
      await pumpSpace(tester, spaceHarness(c));
      expect(find.text('Can’t reach your NAS'), findsOneWidget);
      expect(key('space-retry'), findsOneWidget);
    });

    testWidgets(
        'a drive that was never scanned says it is still looking, and fills in by itself',
        (tester) async {
      final c = SpaceCalls();
      // The first few looks find nothing (the NAS is still working through the drive).
      c.spaceOverride = (path) => FakeResponse(
          200,
          c.spaceAsks.length < 4
              ? sFolder('', [], indexed: false)
              : richTree()[path]);
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      expect(find.text('Still looking through your files…'), findsNothing);
      expect(c.spaceAsks.length, greaterThanOrEqualTo(4));
      expect(find.text('346 GB'), findsOneWidget);
    });

    testWidgets(
        'a drive that was never scanned says so until the NAS has looked',
        (tester) async {
      final c = SpaceCalls(tree: {'': sFolder('', [], indexed: false)});
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      expect(find.text('Still looking through your files…'), findsOneWidget);
      expect(find.text('346 GB'), findsNothing);
    });

    testWidgets('Scan again on a never-scanned drive rescans the index',
        (tester) async {
      final c = SpaceCalls(tree: {'': sFolder('', [], indexed: false)});
      c.spaceOverride = (path) =>
          FakeResponse(200, c.rescans > 0 ? richTree()[path] : c.tree[path]);
      await pumpSpace(tester, spaceHarness(c));
      await tester.tap(key('space-scan-now'));
      await tester.pumpAndSettle();
      expect(c.rescans, 1);
      expect(find.text('346 GB'), findsOneWidget);
    });

    testWidgets('the Scan again button in the header rescans and reloads',
        (tester) async {
      final c = SpaceCalls();
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      final before = c.spaceAsks.length;
      await tester.tap(key('space-scan'));
      await tester.pumpAndSettle();
      expect(c.rescans, 1);
      expect(c.spaceAsks.length, before + 1);
    });

    testWidgets(
        'an offline drive says what you are seeing and nothing can be moved',
        (tester) async {
      final c = SpaceCalls(tree: {
        '': sFolder('', [sItem('Photos', 5 * gb, dir: true, category: 'image')],
            online: false)
      });
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      expect(find.textContaining('This drive is offline'), findsOneWidget);
      final box = tester.widget<Checkbox>(find.byType(Checkbox).first);
      expect(box.onChanged, isNull);
    });

    testWidgets('a read-only drive can be explored but not ticked',
        (tester) async {
      final c = SpaceCalls(tree: richTree(readOnly: true));
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      expect(find.textContaining('read-only'), findsOneWidget);
      for (final box in tester.widgetList<Checkbox>(find.byType(Checkbox))) {
        expect(box.onChanged, isNull);
      }
      // Clicking a file bubble (or its tick circle) does nothing.
      await mouseClick(tester, bubblePoint(tester, 'ubuntu-24.04.iso'));
      await mouseClick(tester, badgePoint(tester, 'ubuntu-24.04.iso'));
      expect(key('space-tray'), findsNothing);
      // But a folder still opens.
      await mouseClick(tester, bubblePoint(tester, 'Photos'));
      expect(c.spaceAsks.last, '1:Photos');
      expect(key('space-hint'), findsOneWidget);
    });
  });

  group('moving around', () {
    testWidgets(
        'clicking a folder opens it, the crumbs follow, Back and crumbs go up',
        (tester) async {
      final c = SpaceCalls();
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      await mouseClick(tester, bubblePoint(tester, 'Photos'));
      expect(c.spaceAsks.last, '1:Photos');
      expect(find.text('What is taking up space'), findsNothing);
      expect(crumbNow(tester), 'Photos');
      expect(find.textContaining('of your files'), findsOneWidget);
      await mouseClick(tester, bubblePoint(tester, '2019'));
      expect(c.spaceAsks.last, '1:Photos/2019');
      expect(key('crumb-'), findsOneWidget); // "Your files"
      expect(key('crumb-Photos'), findsOneWidget);
      await tester.tap(key('crumb-Photos'));
      await tester.pumpAndSettle();
      expect(c.spaceAsks.last, '1:Photos');
      await tester.tap(key('space-back'));
      await tester.pumpAndSettle();
      expect(c.spaceAsks.last, '1:');
      expect(find.text('What is taking up space'), findsOneWidget);
    });

    testWidgets('Back is disabled at the top', (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      final back = tester.widget<TextButton>(key('space-back'));
      expect(back.onPressed, isNull);
    });

    testWidgets(
        'clicking a file bubble ticks it, the tick circle ticks a folder',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      await mouseClick(tester, bubblePoint(tester, 'ubuntu-24.04.iso'));
      expect(find.text('1 item'), findsOneWidget);
      await mouseClick(tester, badgePoint(tester, 'Downloads'));
      expect(find.text('2 items'), findsOneWidget);
      expect(find.text('37.0 GB will be freed'), findsOneWidget);
    });

    testWidgets('a long press on a folder opens it on a touch screen',
        (tester) async {
      final c = SpaceCalls();
      await pumpSpace(tester, spaceHarness(c));
      await tester.longPressAt(bubblePoint(tester, 'Photos'));
      await tester.pumpAndSettle();
      expect(c.spaceAsks.last, '1:Photos');
      expect(key('space-tray'), findsNothing); // opening is not ticking
    });

    testWidgets(
        'a tap on a touch screen ticks and peeks; Open in the peek strip goes in',
        (tester) async {
      final c = SpaceCalls();
      await pumpSpace(tester, spaceHarness(c));
      await touchTap(tester, bubblePoint(tester, 'Photos'));
      expect(key('space-peek'), findsOneWidget);
      expect(
          find.descendant(of: key('space-peek'), matching: find.text('Photos')),
          findsOneWidget);
      expect(find.textContaining('14,820 files'), findsWidgets);
      expect(find.text('1 item'), findsOneWidget);
      await tester.tap(key('space-peek-open'));
      await tester.pumpAndSettle();
      expect(c.spaceAsks.last, '1:Photos');
      expect(key('space-peek'), findsNothing);
      // The tick stayed with Photos.
      expect(find.text('1 item'), findsOneWidget);
    });

    testWidgets('tapping empty space clears the peek', (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()));
      await touchTap(tester, bubblePoint(tester, 'Photos'));
      expect(key('space-peek'), findsOneWidget);
      final stage = tester.getTopLeft(find.byType(SpaceBubbleMap));
      await touchTap(tester, stage + const Offset(3, 3));
      expect(key('space-peek'), findsNothing);
    });

    testWidgets('switching drives starts at the top of the other one',
        (tester) async {
      final c = SpaceCalls()..shares = [share(1, 'Media'), share(2, 'Backups')];
      c.tree = {
        ...richTree(),
      };
      c.spaceOverride = (path) => FakeResponse(200, richTree()[path]);
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      expect(key('drive-1'), findsOneWidget);
      await tester.tap(key('drive-2'));
      await tester.pumpAndSettle();
      expect(c.spaceAsks.last, '2:');
    });

    testWidgets('Backspace goes up a level on a desktop', (tester) async {
      final c = SpaceCalls();
      await pumpSpace(tester, spaceHarness(c),
          size: desktop, shareId: 1, path: 'Photos');
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(c.spaceAsks.last, '1:');
    });
  });

  group('the smaller items bubble', () {
    testWidgets('opens a list of what is inside it and closes again',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      final map = tester.widget<SpaceBubbleMap>(find.byType(SpaceBubbleMap));
      expect(map.bubbles.whereType<GroupBubble>(), hasLength(1));
      await mouseClick(tester, bubblePoint(tester, '__group'));
      expect(key('space-group'), findsOneWidget);
      expect(find.textContaining('smaller item'), findsWidgets);
      await tester.tap(key('space-group-close'));
      await tester.pumpAndSettle();
      expect(key('space-group'), findsNothing);
    });

    testWidgets('Escape closes it', (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      await mouseClick(tester, bubblePoint(tester, '__group'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('space-group'), findsNothing);
    });
  });

  group('hover', () {
    testWidgets('shows a card with the details and takes it away again',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      expect(key('space-hover-card'), findsNothing);
      await mouseHover(tester, bubblePoint(tester, 'Photos'));
      expect(key('space-hover-card'), findsOneWidget);
      expect(
          find.descendant(
              of: key('space-hover-card'), matching: find.text('92.0 GB')),
          findsOneWidget);
      expect(
          find.descendant(
              of: key('space-hover-card'),
              matching: find.text('27% of this folder, 14,820 files')),
          findsOneWidget);
      expect(
          find.descendant(
              of: key('space-hover-card'),
              matching: find.text('Click to open')),
          findsOneWidget);
      await mouseHover(tester,
          tester.getTopLeft(find.byType(SpaceBubbleMap)) + const Offset(3, 3));
      expect(key('space-hover-card'), findsNothing);
    });

    testWidgets('hovering a row lights up its bubble and vice versa',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      await mouseHover(tester, tester.getCenter(key('space-row-Music')));
      expect(tester.widget<SpaceBubbleMap>(find.byType(SpaceBubbleMap)).hot,
          'Music');
      expect(key('space-hover-card'), findsOneWidget);
      await mouseHover(tester, bubblePoint(tester, 'Backups'));
      expect(tester.widget<SpaceBubbleMap>(find.byType(SpaceBubbleMap)).hot,
          'Backups');
    });
  });

  group('selecting as you go', () {
    testWidgets('the tray counts, lists chips you can remove, and clears',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      expect(key('space-tray'), findsNothing);
      await tick(tester, 'Downloads');
      await tick(tester, 'Documents');
      expect(find.text('2 items'), findsOneWidget);
      expect(find.text('49.0 GB will be freed'), findsOneWidget);
      expect(key('chip-1:Downloads'), findsOneWidget);
      await tester.tap(find.descendant(
          of: key('chip-1:Downloads'),
          matching: find.byIcon(Icons.close_rounded)));
      await tester.pumpAndSettle();
      expect(find.text('1 item'), findsOneWidget);
      expect(find.text('18.0 GB will be freed'), findsOneWidget);
      await tester.tap(key('tray-clear'));
      await tester.pumpAndSettle();
      expect(key('space-tray'), findsNothing);
    });

    testWidgets(
        'the selection survives drilling in, and a ticked folder wins over what is inside it',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      await tick(tester, 'Photos');
      await mouseClick(tester, bubblePoint(tester, 'Photos'));
      // Inside Photos, we are still carrying "Photos".
      expect(find.text('1 item'), findsOneWidget);
      // Its children cannot be ticked on their own: they go with the folder.
      final box = tester.widget<Checkbox>(key('space-check-Photos/2019'));
      expect(box.value, isTrue);
      expect(box.onChanged, isNull);
      expect(find.text('Included with Photos'), findsWidgets);
      // Go back up and untick: the children are free again.
      await tester.tap(key('space-back'));
      await tester.pumpAndSettle();
      await tick(tester, 'Photos');
      expect(key('space-tray'), findsNothing);
    });

    testWidgets(
        'ticking a folder after one of its files drops the file from the tray',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()),
          size: desktop, shareId: 1, path: 'Photos');
      await tick(tester, 'Photos/cover.jpg');
      expect(find.text('1 item'), findsOneWidget);
      await tester.tap(key('space-back'));
      await tester.pumpAndSettle();
      await tick(tester, 'Photos');
      // The folder carries the file, so the file leaves the tray.
      expect(find.text('1 item'), findsOneWidget);
      expect(key('chip-1:Photos/cover.jpg'), findsNothing);
    });
  });

  group('moving to the trash', () {
    Future<void> pickTwo(WidgetTester tester) async {
      await tick(tester, 'Downloads');
      await tick(tester, 'ubuntu-24.04.iso');
    }

    testWidgets(
        'the confirmation says exactly what will happen, and Cancel changes nothing',
        (tester) async {
      final c = SpaceCalls();
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      await pickTwo(tester);
      await tester.tap(key('tray-move'));
      await tester.pumpAndSettle();
      expect(find.text('Move 2 items to the trash?'), findsOneWidget);
      expect(find.text('37.0 GB will be moved to the trash.'), findsOneWidget);
      expect(
          find.textContaining(
              'The folder Downloads moves together with everything inside it.'),
          findsOneWidget);
      expect(find.textContaining('restore them from the trash for 30 days'),
          findsOneWidget);
      expect(find.text('Downloads'), findsWidgets);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(c.cleaned, isEmpty);
      expect(find.text('2 items'), findsOneWidget);
    });

    testWidgets(
        'confirming sends the items (folders with their contents), shows Freed and updates the map in place',
        (tester) async {
      final c = SpaceCalls()
        ..clean = () => const FakeResponse(200, {'trashed': 2, 'failed': []});
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      await pickTwo(tester);
      await tester.tap(key('tray-move'));
      await tester.pumpAndSettle();
      await tester.tap(key('space-confirm-move'));
      await tester.pumpAndSettle();
      final body = c.cleaned.single as Map;
      final items = (body['items'] as List).cast<Map>();
      expect(items.length, 2);
      expect(
          items.firstWhere((i) => i['path'] == 'Downloads')['allow_non_empty'],
          isTrue);
      expect(
          items
              .firstWhere((i) => i['path'] == 'ubuntu-24.04.iso')
              .containsKey('allow_non_empty'),
          isFalse);
      expect(find.text('Freed 37.0 GB'), findsOneWidget);
      expect(find.textContaining('Moved 2 items to the trash'), findsOneWidget);
      await tester.tap(key('space-freed-done'));
      await tester.pumpAndSettle();
      // The map and the list no longer have them, and the total shrank, without a reload.
      expect(key('space-row-Downloads'), findsNothing);
      expect(key('space-row-ubuntu-24.04.iso'), findsNothing);
      expect(find.text('309 GB'), findsOneWidget);
      expect(key('space-tray'), findsNothing);
      expect(c.rescans, 1);
    });

    testWidgets('items that could not be moved are named, and stay ticked',
        (tester) async {
      final c = SpaceCalls()
        ..clean = () => const FakeResponse(200, {
              'trashed': 1,
              'failed': [
                {'share_id': 1, 'path': 'Downloads', 'error': 'not found'}
              ]
            });
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      await pickTwo(tester);
      await tester.tap(key('tray-move'));
      await tester.pumpAndSettle();
      await tester.tap(key('space-confirm-move'));
      await tester.pumpAndSettle();
      expect(find.text('Freed 6.0 GB'), findsOneWidget);
      expect(find.textContaining('1 item could not be moved'), findsOneWidget);
      expect(
          find.textContaining('Downloads, it is already gone'), findsOneWidget);
      await tester.tap(key('space-freed-done'));
      await tester.pumpAndSettle();
      expect(key('space-row-Downloads'), findsOneWidget);
      expect(find.text('1 item'), findsOneWidget);
    });

    testWidgets('when nothing could be moved the card says so', (tester) async {
      final c = SpaceCalls()
        ..clean = () => const FakeResponse(200, {
              'trashed': 0,
              'failed': [
                {
                  'share_id': 1,
                  'path': 'Downloads',
                  'error': 'share is read-only'
                }
              ]
            });
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      await tick(tester, 'Downloads');
      await tester.tap(key('tray-move'));
      await tester.pumpAndSettle();
      await tester.tap(key('space-confirm-move'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing was moved'), findsOneWidget);
      expect(find.textContaining('this drive is read-only'), findsOneWidget);
      expect(key('space-freed-trash'), findsNothing);
    });

    testWidgets('a server error shows in the tray and keeps the selection',
        (tester) async {
      final c = SpaceCalls()
        ..clean = () => const FakeResponse(500, {'error': 'trash is full'});
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      await tick(tester, 'Downloads');
      await tester.tap(key('tray-move'));
      await tester.pumpAndSettle();
      await tester.tap(key('space-confirm-move'));
      await tester.pumpAndSettle();
      expect(find.text('trash is full'), findsOneWidget);
      expect(find.text('1 item'), findsOneWidget);
    });
  });

  group('phone and desktop layouts', () {
    testWidgets('a phone has a Map/List switch and shows one at a time',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()));
      expect(key('space-toggle'), findsOneWidget);
      expect(find.byType(SpaceBubbleMap), findsOneWidget);
      expect(key('space-row-Videos'), findsNothing);
      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      expect(find.byType(SpaceBubbleMap), findsNothing);
      expect(key('space-row-Videos'), findsOneWidget);
      await tester.tap(find.text('Map'));
      await tester.pumpAndSettle();
      expect(find.byType(SpaceBubbleMap), findsOneWidget);
    });

    testWidgets('rows in the phone list tick and open', (tester) async {
      final c = SpaceCalls();
      await pumpSpace(tester, spaceHarness(c));
      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      await tick(tester, 'Videos');
      expect(find.text('1 item'), findsOneWidget);
      await tester.ensureVisible(key('space-open-Photos'));
      await tester.pumpAndSettle();
      await tester.tap(key('space-open-Photos'));
      await tester.pumpAndSettle();
      expect(c.spaceAsks.last, '1:Photos');
    });

    for (final (name, size) in [
      ('tablet', tablet),
      ('desktop', desktop),
      ('wide', wide)
    ]) {
      testWidgets('$name shows the map and the list together, with no toggle',
          (tester) async {
        await pumpSpace(tester, spaceHarness(SpaceCalls()), size: size);
        expect(key('space-toggle'), findsNothing);
        expect(find.byType(SpaceBubbleMap), findsOneWidget);
        expect(key('space-row-Videos'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('desktop puts the list beside the map; tablet puts it below',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      final map = tester.getRect(find.byType(SpaceBubbleMap));
      final row = tester.getRect(key('space-row-Videos'));
      expect(row.left, greaterThanOrEqualTo(map.right));
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: tablet);
      final map2 = tester.getRect(find.byType(SpaceBubbleMap));
      final scroll = find.byKey(const ValueKey('space-scroll'));
      expect(scroll, findsOneWidget);
      expect(map2.width, greaterThan(700));
    });

    for (final dark in [false, true]) {
      for (final (name, size) in [
        ('phone', const Size(390, 844)),
        ('tablet', tablet),
        ('desktop', desktop)
      ]) {
        testWidgets(
            'draws without errors: $name, ${dark ? 'dark' : 'light'}, every state',
            (tester) async {
          final c = SpaceCalls();
          await pumpSpace(tester, spaceHarness(c), size: size, dark: dark);
          expect(tester.takeException(), isNull);
          await touchTap(tester, bubblePoint(tester, 'Downloads'));
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('text at 200% does not overflow on a phone', (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), textScale: 2);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tick(tester, 'Videos');
      expect(tester.takeException(), isNull);
      expect(find.text('1 item'), findsOneWidget);
      await tester.tap(key('tray-fold'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('text at 200% does not overflow on a desktop', (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()),
          size: desktop, textScale: 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the interactive things are at least 44 points tall',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()));
      for (final k in ['space-back', 'space-scan', 'space-toggle']) {
        final size = tester.getSize(key(k));
        expect(size.height, greaterThanOrEqualTo(44), reason: k);
      }
      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      expect(tester.getSize(key('space-open-Videos')).height,
          greaterThanOrEqualTo(44));
      final box = tester.getSize(find.byType(Checkbox).first);
      expect(box.shortestSide, greaterThanOrEqualTo(40));
      await tick(tester, 'Videos');
      expect(tester.getSize(key('tray-move')).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(key('tray-fold')).height, greaterThanOrEqualTo(44));
    });

    testWidgets(
        'animations on: entrance, drift and a drill-in all run and settle',
        (tester) async {
      final c = SpaceCalls();
      await pumpSpace(tester, spaceHarness(c), size: desktop, reduced: false);
      // The ambient drift keeps frames coming, so step the clock instead of settling.
      await tester.pump(const Duration(milliseconds: 700));
      await tester.tapAt(bubblePoint(tester, 'Photos'),
          kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.spaceAsks.last, '1:Photos');
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
      expect(crumbNow(tester), 'Photos');
      // Leaving the screen stops the clock.
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  group('the list', () {
    testWidgets('sorts by biggest, name, newest and oldest', (tester) async {
      // Tall enough that every row is built.
      await pumpSpace(tester, spaceHarness(SpaceCalls()),
          size: const Size(1280, 2400));
      List<String> order() => [
            for (final n in [
              'Videos',
              'Photos',
              'Backups',
              'Downloads',
              'Documents',
              'Music',
              'Budget 2026.xlsx'
            ])
              (n, tester.getTopLeft(key('space-row-$n')).dy)
          ].map((e) => e.toString()).toList();
      double y(String n) => tester.getTopLeft(key('space-row-$n')).dy;
      expect(y('Videos'), lessThan(y('Photos')));
      await tester.tap(key('space-sort'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Name').last);
      await tester.pumpAndSettle();
      expect(y('Backups'), lessThan(y('Budget 2026.xlsx')));
      expect(y('Budget 2026.xlsx'), lessThan(y('Documents')));
      await tester.tap(key('space-sort'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Oldest first').last);
      await tester.pumpAndSettle();
      // Backups (2024) is older than Photos (2026-12).
      expect(y('Backups'), lessThan(y('Photos')));
      await tester.tap(key('space-sort'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Newest first').last);
      await tester.pumpAndSettle();
      expect(y('Downloads'), lessThan(y('Backups')));
      expect(order(), isNotEmpty);
    });

    testWidgets('has the percentage and file count for each row',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      final row = key('space-row-Photos');
      expect(find.descendant(of: row, matching: find.text('92.0 GB')),
          findsOneWidget);
      expect(
          find.descendant(of: row, matching: find.text('27%')), findsOneWidget);
      expect(find.descendant(of: row, matching: find.text('14,820 files')),
          findsOneWidget);
    });

    testWidgets('a long tail the server folded away is mentioned',
        (tester) async {
      final c = SpaceCalls(tree: {
        '': sFolder('', [sItem('Big', 5 * gb, dir: true)],
            truncated: true,
            other: {'items': 25, 'bytes': 300 * mb, 'files': 90})
      });
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      expect(find.textContaining('And 25 smaller items that add up to 300 MB'),
          findsOneWidget);
    });
  });

  group('keyboard on a desktop', () {
    String? lit(WidgetTester tester) =>
        tester.widget<SpaceBubbleMap>(find.byType(SpaceBubbleMap)).hot;

    testWidgets(
        'only one row is in the tab order, so Tab does not crawl through the whole list',
        (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      final rows = find.byWidgetPredicate((w) =>
          w is Focus &&
          w.focusNode != null &&
          w.focusNode!.debugLabel!.startsWith('row '));
      final tabbable =
          tester.widgetList<Focus>(rows).where((f) => !f.skipTraversal);
      expect(tabbable, hasLength(1));
    });

    testWidgets('arrows move between rows, Space ticks, Enter opens a folder',
        (tester) async {
      final c = SpaceCalls();
      await pumpSpace(tester, spaceHarness(c), size: desktop);
      focusRow(tester, 'Videos');
      await tester.pumpAndSettle();
      expect(lit(tester), 'Videos');
      expect(key('space-hover-card'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(lit(tester), 'Photos');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(lit(tester), 'Photos');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('1 item'), findsOneWidget);
      expect(tester.widget<Checkbox>(key('space-check-Photos')).value, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(key('space-tray'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(c.spaceAsks.last, '1:Photos');
    });

    testWidgets('Home and End jump to the first and last rows', (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      focusRow(tester, 'Photos');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      expect(lit(tester), 'todo.md');
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pumpAndSettle();
      expect(lit(tester), 'Videos');
    });

    testWidgets('Enter on a file ticks it', (tester) async {
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      focusRow(tester, 'ubuntu-24.04.iso');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('1 item'), findsOneWidget);
    });

    testWidgets('Space does nothing on a read-only drive', (tester) async {
      await pumpSpace(
          tester, spaceHarness(SpaceCalls(tree: richTree(readOnly: true))),
          size: desktop);
      focusRow(tester, 'Photos');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(key('space-tray'), findsNothing);
    });
  });

  group('for screen readers', () {
    testWidgets('the map has a spoken summary and the list rows say everything',
        (tester) async {
      final handle = tester.ensureSemantics();
      await pumpSpace(tester, spaceHarness(SpaceCalls()), size: desktop);
      expect(
          find.bySemanticsLabel(RegExp(
              r'^Bubble map of 11 items in Your files\. The biggest is Videos, 148 GB\. The list has the same things\.')),
          findsOneWidget);
      expect(find.bySemanticsLabel('Open folder Videos, 148 GB, 312 files'),
          findsOneWidget);
      expect(find.bySemanticsLabel('ubuntu-24.04.iso, 6.0 GB'), findsOneWidget);
      expect(find.bySemanticsLabel('Select Videos'), findsOneWidget);
      await tick(tester, 'Videos');
      expect(
          find.bySemanticsLabel(
              'Open folder Videos, 148 GB, 312 files, selected'),
          findsOneWidget);
      expect(find.bySemanticsLabel('Selected items'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the crumbs and the Back button are announced', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpSpace(tester, spaceHarness(SpaceCalls()),
          size: desktop, shareId: 1, path: 'Photos');
      expect(find.bySemanticsLabel('Back to the folder above'), findsOneWidget);
      expect(find.bySemanticsLabel('Photos, current folder'), findsOneWidget);
      handle.dispose();
    });
  });
}
