import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/housekeeping_screen.dart';

import 'fakes.dart';

Map<String, Object?> dupFile(String path,
        {int share = 1, String modified = '2026-03-01T00:00:00Z'}) =>
    {
      'share_id': share,
      'share_name': 'Media',
      'path': path,
      'name': path.split('/').last,
      'modified_at': modified,
    };

Map<String, Object?> report(
        {bool scanning = false,
        int done = 0,
        int total = 0,
        String? scannedAt = '2026-12-16T10:00:00Z',
        List<Object?>? groups}) =>
    {
      'scanning': scanning,
      'done': done,
      'total': total,
      'scanned_at': scannedAt,
      'wasted_bytes': 4096,
      'groups': groups ??
          [
            {
              'size': 2048,
              'wasted': 2048,
              'files': [
                dupFile('keep/new.bin', modified: '2026-05-01T00:00:00Z'),
                dupFile('old/old.bin')
              ]
            },
            {
              'size': 1024,
              'wasted': 2048,
              'files': [
                dupFile('x/a.bin'),
                dupFile('y/b.bin'),
                dupFile('z/c.bin', share: 2)
              ]
            },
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
      'folders': [
        {'name': 'Photos', 'files': 1, 'bytes': 300},
      ],
    },
  ],
};

const emptySummaryJson = {'files': 0, 'bytes': 0, 'by_kind': [], 'shares': []};

Map<String, Object?> hit(String name,
        {int size = 2000000, String modified = '2020-01-01T00:00:00Z'}) =>
    {
      'share_id': 1,
      'share_name': 'Media',
      'path': name,
      'name': name,
      'is_dir': false,
      'size': size,
      'modified_at': modified,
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
        {
          'share_id': 1,
          'share_name': 'Media',
          'path': '.DS_Store',
          'name': '.DS_Store',
          'is_dir': false,
          'size': 7
        },
        {
          'share_id': 1,
          'share_name': 'Media',
          'path': 'Docs/Thumbs.db',
          'name': 'Thumbs.db',
          'is_dir': false,
          'size': 3
        },
      ],
      'total_bytes': 10,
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
          'path': 'EmptyDir',
          'name': 'EmptyDir',
          'is_dir': true,
          'size': 0
        },
      ],
      'total_bytes': 0,
      'truncated': true,
    },
  ],
};

const noJunkJson = {'groups': []};

class Calls {
  final searches = <Map<String, dynamic>>[];
  final cleaned = <Object?>[];
  var dupGets = 0;
  FakeResponse Function(Map<String, dynamic>) search =
      (_) => const FakeResponse(200, {'results': [], 'has_more': false});
  FakeResponse Function(int) dup =
      (_) => FakeResponse(200, report(scannedAt: null, groups: []));
  FakeResponse Function() summary = () => const FakeResponse(200, summaryJson);
  FakeResponse Function() junk = () => const FakeResponse(200, junkJson);
  FakeResponse Function() clean =
      () => const FakeResponse(200, {'trashed': 2, 'failed': []});
}

Harness harness(Calls c) => Harness({
      'GET /api/v1/housekeeping/summary': (_) => c.summary(),
      'GET /api/v1/housekeeping/junk': (_) => c.junk(),
      'GET /api/v1/housekeeping/duplicates': (_) => c.dup(c.dupGets++),
      'POST /api/v1/housekeeping/duplicates/scan':
          json({'scanning': true}, 202),
      'POST /api/v1/index/rescan':
          json({'files': 8, 'scanned_at': null, 'scanning': false}),
      'GET /api/v1/search': (RequestOptions o) {
        c.searches.add(Map<String, dynamic>.from(o.queryParameters));
        return c.search(o.queryParameters);
      },
      'POST /api/v1/housekeeping/clean': (RequestOptions o) {
        c.cleaned.add(o.data);
        return c.clean();
      },
    });

Future<void> pumpTidy(WidgetTester tester, Harness h,
    {Size? size, bool dark = false, double textScale = 1}) async {
  if (size == null) {
    phoneSize(tester);
  } else {
    desktopSize(tester, size.width, size.height);
  }
  reduceMotion(tester);
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  await tester.pumpWidget(app(
      HousekeepingScreen(
          api: h.api, pollInterval: const Duration(milliseconds: 5)),
      dark: dark));
  await tester.pumpAndSettle();
}
