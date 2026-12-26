import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/space/space_bubbles.dart';
import 'package:pocket_nas/screens/space/space_map.dart';
import 'package:pocket_nas/screens/space/space_map_screen.dart';

import 'fakes.dart';

const kb = 1024;
const mb = 1024 * 1024;
const gb = 1024 * 1024 * 1024;

Map<String, Object?> sItem(
  String path,
  int size, {
  bool dir = false,
  int? files,
  String category = 'other',
  String modified = '2026-03-05T10:00:00Z',
}) =>
    {
      'name': path.split('/').last,
      'path': path,
      'is_dir': dir,
      'size': size,
      'files': files ?? (dir ? 12 : 1),
      'category': category,
      'modified_at': modified,
    };

Map<String, Object?> sFolder(
  String path,
  List<Map<String, Object?>> items, {
  int shareId = 1,
  String name = 'Media',
  String? parent,
  bool readOnly = false,
  bool online = true,
  bool indexed = true,
  bool truncated = false,
  Map<String, Object?>? other,
  int? totalBytes,
  int? totalFiles,
}) {
  final parentValue = path.isEmpty
      ? null
      : (parent ??
          (path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : ''));
  return {
    'share_id': shareId,
    'share_name': name,
    'path': path,
    'parent': parentValue,
    'total_bytes': totalBytes ??
        items.fold<int>(0, (n, i) => n + (i['size'] as int)) +
            ((other?['bytes'] as int?) ?? 0),
    'total_files':
        totalFiles ?? items.fold<int>(0, (n, i) => n + (i['files'] as int)),
    'items': items,
    'truncated': truncated,
    'other': other ?? {'items': 0, 'bytes': 0, 'files': 0},
    'read_only': readOnly,
    'online': online,
    'indexed': indexed,
    'scanned_at': indexed ? '2026-12-26T10:00:00Z' : null,
  };
}

/// A believable family NAS: nested Photos, Videos, Documents, Downloads, with a few big things
/// and a long tail of small ones.
Map<String, Map<String, Object?>> richTree({bool readOnly = false}) => {
      '': sFolder(
          '',
          [
            sItem('Videos', 148 * gb,
                dir: true,
                files: 312,
                category: 'video',
                modified: '2026-11-02T10:00:00Z'),
            sItem('Photos', 92 * gb,
                dir: true,
                files: 14820,
                category: 'image',
                modified: '2026-12-01T10:00:00Z'),
            sItem('Backups', 38 * gb,
                dir: true,
                files: 64,
                category: 'archive',
                modified: '2024-02-10T10:00:00Z'),
            sItem('Downloads', 31 * gb,
                dir: true,
                files: 540,
                category: 'other',
                modified: '2026-12-20T10:00:00Z'),
            sItem('Documents', 18 * gb,
                dir: true,
                files: 3200,
                category: 'doc',
                modified: '2026-10-11T10:00:00Z'),
            sItem('Music', 12 * gb,
                dir: true,
                files: 2100,
                category: 'audio',
                modified: '2025-05-05T10:00:00Z'),
            sItem('Budget 2026.xlsx', 4 * mb,
                category: 'sheet', modified: '2026-11-30T10:00:00Z'),
            sItem('ubuntu-24.04.iso', 6 * gb,
                category: 'archive', modified: '2025-04-30T10:00:00Z'),
            sItem('scripts', 900 * mb, dir: true, files: 87, category: 'code'),
            sItem('notes.txt', 12 * kb, category: 'doc'),
            sItem('todo.md', 3 * kb, category: 'doc'),
          ],
          readOnly: readOnly),
      'Photos': sFolder(
          'Photos',
          [
            sItem('Photos/2019', 22 * gb,
                dir: true,
                files: 3100,
                category: 'image',
                modified: '2019-12-31T10:00:00Z'),
            sItem('Photos/2023', 21 * gb,
                dir: true,
                files: 3400,
                category: 'image',
                modified: '2023-12-31T10:00:00Z'),
            sItem('Photos/2024', 19 * gb,
                dir: true,
                files: 3600,
                category: 'image',
                modified: '2024-12-31T10:00:00Z'),
            sItem('Photos/2022', 14 * gb,
                dir: true,
                files: 2300,
                category: 'image',
                modified: '2022-12-31T10:00:00Z'),
            sItem('Photos/Screenshots', 9 * gb,
                dir: true, files: 1900, category: 'image'),
            sItem('Photos/Wedding.mov', 3 * gb, category: 'video'),
            sItem('Photos/cover.jpg', 4 * mb, category: 'image'),
          ],
          readOnly: readOnly),
      'Photos/2019': sFolder(
          'Photos/2019',
          [
            sItem('Photos/2019/Trip to Lisbon', 11 * gb,
                dir: true, files: 1400, category: 'image'),
            sItem('Photos/2019/Family reunion', 7 * gb,
                dir: true, files: 900, category: 'image'),
            sItem('Photos/2019/IMG_2231.heic', 480 * mb, category: 'image'),
            sItem('Photos/2019/IMG_2232.heic', 12 * mb, category: 'image'),
            sItem('Photos/2019/DSC_0042.jpg', 6 * mb, category: 'image'),
          ],
          readOnly: readOnly),
      'Videos': sFolder(
          'Videos',
          [
            sItem('Videos/Wedding-raw-footage.mov', 14 * gb, category: 'video'),
            sItem('Videos/Concert.mkv', 4 * gb, category: 'video'),
            sItem('Videos/Holidays', 90 * gb,
                dir: true, files: 60, category: 'video'),
            sItem('Videos/Kids', 40 * gb,
                dir: true, files: 200, category: 'video'),
          ],
          readOnly: readOnly),
    };

class SpaceCalls {
  SpaceCalls({Map<String, Map<String, Object?>>? tree})
      : tree = tree ?? richTree();

  Map<String, Map<String, Object?>> tree;
  List<Object?> shares = [share(1, 'Media')];
  final cleaned = <Object?>[];
  final spaceAsks = <String>[];
  var rescans = 0;
  FakeResponse Function() clean =
      () => const FakeResponse(200, {'trashed': 2, 'failed': []});
  FakeResponse Function(String path)? spaceOverride;
  FakeResponse Function()? sharesOverride;

  /// Like the real NAS: whatever was moved to the trash is gone from the next look at the folder.
  void forget(Object? request, FakeResponse res) {
    if (res.status != 200) return;
    final body = res.body as Map?;
    final failed = {
      for (final f in (body?['failed'] as List? ?? const [])) (f as Map)['path']
    };
    final gone = {
      for (final i in ((request as Map)['items'] as List).cast<Map>())
        if (!failed.contains(i['path'])) i['path'] as String
    };
    tree = {
      for (final e in tree.entries)
        e.key: {
          ...e.value,
          'items': [
            for (final i
                in (e.value['items'] as List).cast<Map<String, Object?>>())
              if (!gone.contains(i['path'])) i
          ],
        }
    };
    for (final f in tree.values) {
      final items = (f['items'] as List).cast<Map<String, Object?>>();
      f['total_bytes'] = items.fold<int>(0, (n, i) => n + (i['size'] as int));
      f['total_files'] = items.fold<int>(0, (n, i) => n + (i['files'] as int));
    }
  }
}

Harness spaceHarness(SpaceCalls c) => Harness({
      'GET /api/v1/shares': (_) =>
          c.sharesOverride?.call() ?? FakeResponse(200, c.shares),
      'GET /api/v1/housekeeping/space': (RequestOptions o) {
        final path = (o.queryParameters['path'] as String?) ?? '';
        c.spaceAsks.add('${o.queryParameters['share_id']}:$path');
        final override = c.spaceOverride;
        if (override != null) return override(path);
        final folder = c.tree[path];
        return folder == null
            ? const FakeResponse(404, {'error': 'not found'})
            : FakeResponse(200, folder);
      },
      'POST /api/v1/housekeeping/clean': (RequestOptions o) {
        c.cleaned.add(o.data);
        final res = c.clean();
        c.forget(o.data, res);
        return res;
      },
      'POST /api/v1/index/rescan': (_) {
        c.rescans++;
        return const FakeResponse(
            200, {'files': 8, 'scanned_at': null, 'scanning': false});
      },
    });

/// Opens the Space map on a phone or desktop-sized window.
Future<void> pumpSpace(
  WidgetTester tester,
  Harness h, {
  Size? size,
  bool dark = false,
  double textScale = 1,
  bool reduced = true,
  int? shareId,
  String path = '',
}) async {
  if (size == null) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  } else {
    desktopSize(tester, size.width, size.height);
  }
  if (reduced) reduceMotion(tester);
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  await tester.pumpWidget(app(
      SpaceMapScreen(
          api: h.api,
          pollInterval: const Duration(milliseconds: 5),
          initialShareId: shareId,
          initialPath: path),
      dark: dark));
  if (reduced) {
    await tester.pumpAndSettle();
  } else {
    // The map drifts forever once it is alive, so it never "settles": step the clock instead.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

/// The centre of the bubble named [name], in global coordinates.
Offset bubblePoint(WidgetTester tester, String name) {
  final map = tester.widget<SpaceBubbleMap>(find.byType(SpaceBubbleMap));
  final b = map.bubbles.firstWhere(
      (b) => b is ItemBubble ? b.item.name == name : name == '__group',
      orElse: () => throw StateError('no bubble named $name'));
  final origin = tester.getTopLeft(find.byType(SpaceBubbleMap));
  return origin + Offset(b.x, b.y);
}

/// Where the tick circle of a bubble sits.
Offset badgePoint(WidgetTester tester, String name) {
  final map = tester.widget<SpaceBubbleMap>(find.byType(SpaceBubbleMap));
  final b = map.bubbles
      .whereType<ItemBubble>()
      .firstWhere((b) => b.item.name == name);
  return tester.getTopLeft(find.byType(SpaceBubbleMap)) + badgeCentre(b);
}

/// A request that never reaches the NAS (no answer at all), like a dropped connection.
FakeResponse Function(String) unreachableSpace() =>
    (_) => throw DioException.connectionError(
        requestOptions: RequestOptions(path: '/api/v1/housekeeping/space'),
        reason: 'offline');

final _mice = Expando<TestGesture>('mouse');

/// Moves the mouse over [at]. One mouse per test, like a real desk.
Future<void> mouseHover(WidgetTester tester, Offset at) async {
  var g = _mice[tester];
  if (g == null) {
    g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: const Offset(2, 2));
    addTearDown(g.removePointer);
    await tester.pump();
    _mice[tester] = g;
  }
  await g.moveTo(at);
  await tester.pumpAndSettle();
}

Future<void> mouseClick(WidgetTester tester, Offset at) async {
  await tester.tapAt(at, kind: PointerDeviceKind.mouse);
  await tester.pumpAndSettle();
}

Future<void> touchTap(WidgetTester tester, Offset at) async {
  await tester.tapAt(at);
  await tester.pumpAndSettle();
}

String? lastBody(SpaceCalls c) =>
    c.cleaned.isEmpty ? null : c.cleaned.last.toString();
