// Renders the Tidy up screen in every state to PNG files so the design can be looked at.
//
//   TIDY_SHOTS_DIR=/tmp/tidy-shots flutter test test/tidy_screenshots_test.dart
//
// Without TIDY_SHOTS_DIR the tests are skipped, so the normal suite is unaffected.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/housekeeping_screen.dart';
import 'package:pocket_nas/theme/pocket_nas_theme.dart';
import 'package:pocket_nas/widgets/responsive.dart';

import 'support/fakes.dart';
import 'support/tidy_fakes.dart';

const gb = 1024 * 1024 * 1024;
const mb = 1024 * 1024;

Map<String, Object?> media(String path, int size,
        {String modified = '2021-04-12T09:00:00Z', String kind = 'video'}) =>
    {
      'share_id': 1,
      'share_name': 'Media',
      'path': path,
      'name': path.split('/').last,
      'is_dir': false,
      'size': size,
      'modified_at': modified,
      'kind': kind,
      'snippet': null,
    };

Map<String, Object?> dupGroup(int size, List<String> paths) => {
      'size': size,
      'wasted': size * (paths.length - 1),
      'files': [
        for (var i = 0; i < paths.length; i++)
          dupFile(paths[i], modified: '2026-0${5 - i}-1${i}T10:00:00Z'),
      ],
    };

Calls richCalls() {
  final c = Calls();
  c.dup = (_) => FakeResponse(200, {
        'scanning': false,
        'done': 120,
        'total': 120,
        'scanned_at': '2026-12-20T10:00:00Z',
        'wasted_bytes': 2 * gb + 430 * mb,
        'groups': [
          dupGroup(1 * gb + 200 * mb,
              ['Movies/Holiday 2024.mov', 'Backup/Holiday 2024 copy.mov']),
          dupGroup(480 * mb, [
            'Photos/2024/IMG_2231.heic',
            'Photos/Export/IMG_2231.heic',
            'Desktop/IMG_2231.heic'
          ]),
          dupGroup(96 * mb,
              ['Documents/Taxes/2023-return.pdf', 'Downloads/2023-return.pdf']),
        ],
      });
  c.summary = () => const FakeResponse(200, {
        'files': 18432,
        'bytes': 412 * gb,
        'by_kind': [
          {'kind': 'video', 'files': 812, 'bytes': 240 * gb},
          {'kind': 'image', 'files': 12000, 'bytes': 96 * gb},
          {'kind': 'archive', 'files': 90, 'bytes': 38 * gb},
          {'kind': 'doc', 'files': 3200, 'bytes': 22 * gb},
          {'kind': 'other', 'files': 2330, 'bytes': 16 * gb},
        ],
        'shares': [
          {
            'share_id': 1,
            'share_name': 'Media',
            'files': 18432,
            'bytes': 412 * gb,
            'folders': [
              {'name': 'Movies', 'files': 300, 'bytes': 180 * gb},
              {'name': 'Photos', 'files': 12000, 'bytes': 96 * gb},
              {'name': 'Backups', 'files': 90, 'bytes': 38 * gb},
              {'name': 'Documents', 'files': 3200, 'bytes': 22 * gb},
            ],
          },
        ],
      });
  c.search = (q) => q['sort'] == 'size'
      ? FakeResponse(200, {
          'results': [
            media('Movies/Wedding-raw-footage.mov', 14 * gb,
                modified: '2024-08-02T09:00:00Z'),
            media('Backups/laptop-2022.zip', 9 * gb + 300 * mb,
                modified: '2022-11-30T09:00:00Z', kind: 'archive'),
            media('Movies/Concert.mkv', 4 * gb + 100 * mb,
                modified: '2023-06-18T09:00:00Z'),
            media('Downloads/ubuntu-24.04.iso', 3 * gb,
                modified: '2024-05-01T09:00:00Z', kind: 'other'),
            media('Movies/Trip to Lisbon.mp4', 1 * gb + 200 * mb,
                modified: '2025-01-09T09:00:00Z'),
          ],
          'has_more': true,
        })
      : FakeResponse(200, {
          'results': [
            media('Documents/Old taxes/2016.pdf', 18 * mb,
                modified: '2016-04-02T09:00:00Z', kind: 'doc'),
            media('Music/Mixtape 2015.mp3', 90 * mb,
                modified: '2015-07-20T09:00:00Z', kind: 'audio'),
            media('Photos/2017/DSC_0042.jpg', 6 * mb,
                modified: '2017-09-11T09:00:00Z', kind: 'image'),
          ],
          'has_more': false,
        });
  c.junk = () => const FakeResponse(200, {
        'groups': [
          {
            'id': 'os-junk',
            'label': 'System clutter',
            'description': 'Hidden files macOS and Windows leave behind.',
            'items': [
              {
                'share_id': 1,
                'share_name': 'Media',
                'path': '.DS_Store',
                'name': '.DS_Store',
                'is_dir': false,
                'size': 8196
              },
              {
                'share_id': 1,
                'share_name': 'Media',
                'path': 'Photos/.DS_Store',
                'name': '.DS_Store',
                'is_dir': false,
                'size': 6148
              },
              {
                'share_id': 1,
                'share_name': 'Media',
                'path': 'Docs/Thumbs.db',
                'name': 'Thumbs.db',
                'is_dir': false,
                'size': 41984
              },
            ],
            'total_bytes': 56328,
            'truncated': false,
          },
          {
            'id': 'temp',
            'label': 'Temporary files',
            'description': 'Lock files and half-finished downloads.',
            'items': [
              {
                'share_id': 1,
                'share_name': 'Media',
                'path': 'Downloads/movie.mkv.part',
                'name': 'movie.mkv.part',
                'is_dir': false,
                'size': 412 * mb
              },
              {
                'share_id': 1,
                'share_name': 'Media',
                'path': 'Docs/~\$report.docx',
                'name': '~\$report.docx',
                'is_dir': false,
                'size': 162
              },
            ],
            'total_bytes': 412 * mb + 162,
            'truncated': false,
          },
          {
            'id': 'empty-folders',
            'label': 'Empty folders',
            'description': 'Folders with nothing inside.',
            'items': [
              {
                'share_id': 1,
                'share_name': 'Media',
                'path': 'Old/Empty',
                'name': 'Empty',
                'is_dir': true,
                'size': 0
              },
            ],
            'total_bytes': 0,
            'truncated': false,
          },
        ],
      });
  return c;
}

Future<void> loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final dir = Directory('$root/bin/cache/artifacts/material_fonts');
  final loader = FontLoader('Roboto');
  for (final name in ['Regular', 'Medium', 'Bold', 'Black']) {
    final bytes = File('${dir.path}/Roboto-$name.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(
        File('${dir.path}/MaterialIcons-Regular.otf').readAsBytesSync())));
  await icons.load();
}

/// Texts the theme styles without naming a family fall back to the test font; name Roboto for them.
ThemeData shotTheme(bool dark) {
  final t = buildPocketNasTheme(dark: dark);
  TextStyle? roboto(TextStyle? s) => s?.copyWith(fontFamily: 'Roboto');
  ButtonStyle withFont(ButtonStyle? b) => (b ?? const ButtonStyle()).copyWith(
      textStyle: const WidgetStatePropertyAll(
          TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w700)));
  return t.copyWith(
    textTheme: t.textTheme.apply(fontFamily: 'Roboto'),
    appBarTheme: t.appBarTheme
        .copyWith(titleTextStyle: roboto(t.appBarTheme.titleTextStyle)),
    filledButtonTheme:
        FilledButtonThemeData(style: withFont(t.filledButtonTheme.style)),
    textButtonTheme:
        TextButtonThemeData(style: withFont(t.textButtonTheme.style)),
    outlinedButtonTheme:
        OutlinedButtonThemeData(style: withFont(t.outlinedButtonTheme.style)),
  );
}

void main() {
  final out = Platform.environment['TIDY_SHOTS_DIR'];
  if (out == null) {
    test('screenshots are skipped without TIDY_SHOTS_DIR', () {}, skip: true);
    return;
  }
  setUpAll(loadFonts);

  final key = GlobalKey();

  Future<void> shoot(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(out).createSync(recursive: true);
      File('$out/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Future<void> open(WidgetTester tester, Harness h, Size size,
      {required bool dark, double textScale = 1}) async {
    desktopSize(tester, size.width, size.height);
    reduceMotion(tester);
    if (textScale != 1) {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: PocketNasScope(
        palette: dark ? PocketNasPalette.night : PocketNasPalette.light,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: shotTheme(dark),
          builder: (context, child) => DesktopChrome(child: child!),
          home: HousekeepingScreen(
              api: h.api, pollInterval: const Duration(milliseconds: 5)),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  const sizes = {
    'phone': Size(390, 844),
    'tablet': Size(820, 1180),
    'desktop': Size(1280, 800),
    'wide': Size(1600, 1000)
  };

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    for (final entry in sizes.entries) {
      final tag = '${entry.key}-$theme';
      final compact = entry.key == 'phone';

      testWidgets('idle $tag', (tester) async {
        final c = Calls()
          ..summary = () => const FakeResponse(200,
              {'files': 18432, 'bytes': 412 * gb, 'by_kind': [], 'shares': []});
        await open(tester, harness(c), entry.value, dark: dark);
        await shoot(tester, '01-idle-$tag');
      });

      testWidgets('scanning $tag', (tester) async {
        final c = Calls()
          ..dup = ((n) => n == 0
              ? FakeResponse(200, report(scannedAt: null, groups: []))
              : FakeResponse(
                  200,
                  report(
                      scanning: true,
                      done: 47,
                      total: 120,
                      scannedAt: null,
                      groups: [])));
        final h = harness(c);
        await open(tester, h, entry.value, dark: dark);
        await tester.tap(find.text('Scan my files'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        await shoot(tester, '02-scanning-$tag');
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('results $tag', (tester) async {
        await open(tester, harness(richCalls()), entry.value, dark: dark);
        await shoot(tester, '03-results-$tag');
      });

      testWidgets('review duplicates $tag', (tester) async {
        await open(tester, harness(richCalls()), entry.value, dark: dark);
        await tester
            .ensureVisible(find.byKey(const ValueKey('tidy-card-duplicates')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tidy-card-duplicates')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Keep newest of each'));
        await tester.pumpAndSettle();
        await shoot(tester, '04-review-duplicates-$tag');
        if (compact) {
          // nothing more
        }
      });

      testWidgets('review large $tag', (tester) async {
        await open(tester, harness(richCalls()), entry.value, dark: dark);
        await tester
            .ensureVisible(find.byKey(const ValueKey('tidy-card-large')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tidy-card-large')));
        await tester.pumpAndSettle();
        await shoot(tester, '05-review-large-$tag');
      });

      testWidgets('confirm $tag', (tester) async {
        await open(tester, harness(richCalls()), entry.value, dark: dark);
        await tester
            .ensureVisible(find.byKey(const ValueKey('tidy-card-junk')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tidy-card-junk')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Move 6 items to trash'));
        await tester.pumpAndSettle();
        await shoot(tester, '06-confirm-$tag');
      });

      testWidgets('success $tag', (tester) async {
        final c = richCalls()
          ..clean = () => const FakeResponse(200, {'trashed': 6, 'failed': []});
        await open(tester, harness(c), entry.value, dark: dark);
        await tester
            .ensureVisible(find.byKey(const ValueKey('tidy-card-junk')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tidy-card-junk')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Move 6 items to trash'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Move to trash'));
        await tester.pumpAndSettle();
        await shoot(tester, '07-success-$tag');
      });

      testWidgets('clean $tag', (tester) async {
        final c = Calls()
          ..dup = ((_) => FakeResponse(200, report(groups: [])))
          ..junk = (() => const FakeResponse(200, noJunkJson));
        await open(tester, harness(c), entry.value, dark: dark);
        await shoot(tester, '08-clean-$tag');
      });

      testWidgets('error $tag', (tester) async {
        final h = Harness({
          'GET /api/v1/housekeeping/duplicates':
              json({'error': 'The server could not be reached.'}, 500)
        });
        await open(tester, h, entry.value, dark: dark);
        await shoot(tester, '09-error-$tag');
      });
    }
  }

  testWidgets('results at 200% text on a phone', (tester) async {
    await open(tester, harness(richCalls()), sizes['phone']!,
        dark: false, textScale: 2);
    await shoot(tester, '10-results-phone-200pct');
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('tidy-card-duplicates')), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tidy-card-duplicates')));
    await tester.pumpAndSettle();
    await shoot(tester, '11-review-phone-200pct');
  });
}
