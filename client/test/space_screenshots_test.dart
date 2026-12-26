// Renders the Space map in every state to PNG files so the design can be looked at.
//
//   SPACE_SHOTS_DIR=/tmp/space-shots flutter test test/space_screenshots_test.dart
//
// Without SPACE_SHOTS_DIR the tests are skipped, so the normal suite is unaffected.
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/housekeeping_screen.dart';
import 'package:pocket_nas/screens/space/space_map_screen.dart';

import 'support/fakes.dart';
import 'support/shot_support.dart';
import 'support/space_fakes.dart';
import 'support/tidy_fakes.dart' as tidy;

void main() {
  final out = Platform.environment['SPACE_SHOTS_DIR'];
  if (out == null) {
    test('screenshots are skipped without SPACE_SHOTS_DIR', () {}, skip: true);
    return;
  }
  setUpAll(loadShotFonts);
  final rig = ShotRig(out);

  const sizes = {
    'phone': Size(390, 844),
    'tablet': Size(820, 1180),
    'desktop': Size(1280, 800),
    'wide': Size(1600, 1000),
  };

  Widget screen(Harness h) =>
      SpaceMapScreen(api: h.api, pollInterval: const Duration(milliseconds: 5));

  Future<void> hoverOn(WidgetTester tester, String name) async {
    final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: const Offset(4, 4));
    await tester.pump();
    addTearDown(g.removePointer);
    await g.moveTo(bubblePoint(tester, name));
    await tester.pumpAndSettle();
  }

  Future<void> pickTwo(WidgetTester tester, bool phone) async {
    final kind = phone ? PointerDeviceKind.touch : PointerDeviceKind.mouse;
    await tester.tapAt(
        phone
            ? bubblePoint(tester, 'Downloads')
            : badgePoint(tester, 'Downloads'),
        kind: kind);
    await tester.pumpAndSettle();
    await tester.tapAt(
        phone
            ? bubblePoint(tester, 'Documents')
            : badgePoint(tester, 'Documents'),
        kind: kind);
    await tester.pumpAndSettle();
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    for (final entry in sizes.entries) {
      final tag = '${entry.key}-$theme';
      final phone = entry.key == 'phone';
      final size = entry.value;

      testWidgets('root $tag', (tester) async {
        final h = spaceHarness(SpaceCalls());
        await rig.open(tester, screen(h), size, dark: dark);
        await rig.shoot(tester, '01-root-$tag');
      });

      testWidgets('drilled $tag', (tester) async {
        final h = spaceHarness(SpaceCalls());
        await rig.open(tester, screen(h), size, dark: dark);
        for (final name in ['Photos', '2019']) {
          if (phone) {
            await tester.tapAt(bubblePoint(tester, name));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(const ValueKey('space-peek-open')));
          } else {
            await tester.tapAt(bubblePoint(tester, name),
                kind: PointerDeviceKind.mouse);
          }
          await tester.pumpAndSettle();
        }
        await rig.shoot(tester, '02-drilled-$tag');
      });

      testWidgets('list $tag', (tester) async {
        final h = spaceHarness(SpaceCalls());
        await rig.open(tester, screen(h), size, dark: dark);
        if (phone) {
          await tester.tap(find.text('List'));
          await tester.pumpAndSettle();
        }
        await rig.shoot(tester, '03-list-$tag');
      });

      testWidgets('selected $tag', (tester) async {
        final h = spaceHarness(SpaceCalls());
        await rig.open(tester, screen(h), size, dark: dark);
        await pickTwo(tester, phone);
        await rig.shoot(tester, '04-selected-$tag');
      });

      testWidgets('confirm $tag', (tester) async {
        final h = spaceHarness(SpaceCalls());
        await rig.open(tester, screen(h), size, dark: dark);
        await pickTwo(tester, phone);
        await tester.tap(find.byKey(const ValueKey('tray-move')));
        await tester.pumpAndSettle();
        await rig.shoot(tester, '05-confirm-$tag');
      });

      testWidgets('success $tag', (tester) async {
        final c = SpaceCalls()
          ..clean = () => const FakeResponse(200, {'trashed': 2, 'failed': []});
        final h = spaceHarness(c);
        await rig.open(tester, screen(h), size, dark: dark);
        await pickTwo(tester, phone);
        await tester.tap(find.byKey(const ValueKey('tray-move')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('space-confirm-move')));
        await tester.pumpAndSettle();
        await rig.shoot(tester, '06-success-$tag');
      });

      if (!phone) {
        testWidgets('hover $tag', (tester) async {
          final h = spaceHarness(SpaceCalls());
          await rig.open(tester, screen(h), size, dark: dark);
          await hoverOn(tester, 'Photos');
          await rig.shoot(tester, '07-hover-$tag');
        });
      }

      testWidgets('group $tag', (tester) async {
        final h = spaceHarness(SpaceCalls());
        await rig.open(tester, screen(h), size, dark: dark);
        await tester.tapAt(bubblePoint(tester, '__group'));
        await tester.pumpAndSettle();
        await rig.shoot(tester, '08-group-$tag');
      });

      testWidgets('empty $tag', (tester) async {
        final c = SpaceCalls(tree: {'': sFolder('', [])});
        await rig.open(tester, screen(spaceHarness(c)), size, dark: dark);
        await rig.shoot(tester, '09-empty-$tag');
      });

      testWidgets('error $tag', (tester) async {
        final c = SpaceCalls()
          ..spaceOverride =
              (_) => const FakeResponse(500, {'error': 'disk read failed'});
        await rig.open(tester, screen(spaceHarness(c)), size, dark: dark);
        await rig.shoot(tester, '10-error-$tag');
      });

      testWidgets('unreachable $tag', (tester) async {
        final c = SpaceCalls()
          ..sharesOverride = () => const FakeResponse(
              502, {'error': 'The server could not be reached.'});
        await rig.open(tester, screen(spaceHarness(c)), size, dark: dark);
        await rig.shoot(tester, '11-error-shares-$tag');
      });

      testWidgets('read-only $tag', (tester) async {
        final c = SpaceCalls(tree: richTree(readOnly: true));
        await rig.open(tester, screen(spaceHarness(c)), size, dark: dark);
        await rig.shoot(tester, '12-readonly-$tag');
      });

      testWidgets('looking $tag', (tester) async {
        final c = SpaceCalls(tree: {'': sFolder('', [], indexed: false)});
        await rig.open(tester, screen(spaceHarness(c)), size, dark: dark);
        await rig.shoot(tester, '13-looking-$tag');
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('offline drive $tag', (tester) async {
        final c = SpaceCalls(tree: {
          ...richTree(),
          '': sFolder(
              '',
              [
                sItem('Videos', 148 * gb,
                    dir: true, files: 312, category: 'video'),
                sItem('Photos', 92 * gb,
                    dir: true, files: 14820, category: 'image'),
                sItem('Documents', 18 * gb,
                    dir: true, files: 3200, category: 'doc'),
              ],
              online: false),
        });
        await rig.open(tester, screen(spaceHarness(c)), size, dark: dark);
        await rig.shoot(tester, '14-drive-offline-$tag');
      });

      testWidgets('tidy hub $tag', (tester) async {
        final h = tidy.harness(tidy.Calls());
        await rig.open(
            tester,
            HousekeepingScreen(
                api: h.api, pollInterval: const Duration(milliseconds: 5)),
            size,
            dark: dark);
        await rig.shoot(tester, '15-tidy-hub-$tag');
      });
    }
  }

  testWidgets('loading', (tester) async {
    final c = SpaceCalls();
    final done = Completer<void>();
    addTearDown(() {
      if (!done.isCompleted) done.complete();
    });
    c.spaceOverride = (_) => FakeResponse(200, c.tree[''], done.future);
    final h = spaceHarness(c);
    desktopSize(tester, 390, 844);
    reduceMotion(tester);
    await tester.pumpWidget(RepaintBoundary(
      key: rig.key,
      child: app(screen(h)),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    await rig.shoot(tester, '16-loading-phone-light');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone at 200% text', (tester) async {
    final h = spaceHarness(SpaceCalls());
    await rig.open(tester, screen(h), sizes['phone']!,
        dark: false, textScale: 2);
    await rig.shoot(tester, '17-root-phone-200pct');
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    await rig.shoot(tester, '18-list-phone-200pct');
  });
}
