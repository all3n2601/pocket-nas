import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/services/pocket_nas_api.dart';
import 'package:pocket_nas/services/token_storage.dart';
import 'package:pocket_nas/theme/pocket_nas_theme.dart';
import 'package:pocket_nas/widgets/responsive.dart';

class FakeResponse {
  const FakeResponse(this.status, [this.body, this.gate]);
  final int status;
  final Object? body;

  /// When set, the adapter waits for this before answering (to test slow responses).
  final Future<void>? gate;
}

/// Answers Dio requests from a route table keyed by "METHOD /path".
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.routes);

  final Map<String, FakeResponse Function(RequestOptions)> routes;
  final List<String> requests = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = '${options.method} ${options.uri.path}';
    requests.add(key);
    final handler = routes[key];
    final res = handler?.call(options) ?? const FakeResponse(404, {'error': 'not found'});
    await res.gate;
    if (res.body is List<int>) {
      return ResponseBody.fromBytes(
        res.body as List<int>,
        res.status,
        headers: {
          Headers.contentTypeHeader: ['application/zip'],
        },
      );
    }
    final text = res.body == null ? '' : jsonEncode(res.body);
    return ResponseBody.fromString(
      text,
      res.status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class MemoryTokenStorage extends TokenStorage {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String token) async => value = token;

  @override
  Future<void> delete() async => value = null;
}

class Harness {
  Harness(Map<String, FakeResponse Function(RequestOptions)> routes)
      : adapter = FakeAdapter(routes),
        tokens = MemoryTokenStorage() {
    api = PocketNasApi(
      baseUrl: 'http://pocket-nas.test',
      token: 'tok',
      dio: Dio()..httpClientAdapter = adapter,
      tokenStorage: tokens,
    );
  }

  final FakeAdapter adapter;
  final MemoryTokenStorage tokens;
  late final PocketNasApi api;

  /// Builds an api for an arbitrary base URL that shares this harness's routes.
  PocketNasApi apiFor(String baseUrl) => PocketNasApi(
        baseUrl: baseUrl,
        dio: Dio()..httpClientAdapter = adapter,
        tokenStorage: tokens,
      );
}

FakeResponse Function(RequestOptions) json(Object? body, [int status = 200]) => (_) => FakeResponse(status, body);

Map<String, Object?> disk(String name, int total, int free, {String kind = 'internal'}) => {
      'name': name,
      'path': '/$name',
      'total_bytes': total,
      'free_bytes': free,
      'kind': kind,
      'online': true,
    };

Map<String, Object?> share(int id, String name, {bool writable = true, bool online = true}) => {
      'id': id,
      'name': name,
      'path': '/$name',
      'writable': writable,
      'online': online,
    };

Map<String, Object?> entry(String name, {bool dir = false, int size = 2048}) => {
      'name': name,
      'path': name,
      'is_dir': dir,
      'size': size,
      'modified_at': '2026-03-05T10:00:00Z',
    };

/// Wraps [child] with the palette scope and a phone-sized, opaque theme.
Widget app(Widget child, {bool dark = false}) {
  return PocketNasScope(
    palette: dark ? PocketNasPalette.night : PocketNasPalette.light,
    child: MaterialApp(
      theme: buildPocketNasTheme(dark: dark),
      builder: (context, child) => DesktopChrome(child: child!),
      home: child,
    ),
  );
}

void phoneSize(WidgetTester tester, {double height = 800}) {
  tester.view.physicalSize = Size(360, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// A desktop-sized window, for the sidebar, rail and wide-screen layouts.
void desktopSize(WidgetTester tester, double width, [double height = 800]) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void reduceMotion(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}
