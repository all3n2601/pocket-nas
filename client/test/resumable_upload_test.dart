import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/services/pocket_nas_api.dart';

/// A small stand-in for the server's resumable upload routes, with faults on request.
class _FakeUploadServer {
  late HttpServer server;
  final received = BytesBuilder(copy: false);
  int total = 0;
  int patchCalls = 0;
  int completeCalls = 0;

  /// 1-based number of the PATCH call to break, and whether the chunk is stored first.
  int? breakPatch;
  bool storeBeforeBreaking = false;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      if (request.method == 'POST' && path == '/api/v1/uploads') {
        final body = jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>;
        total = body['total_size'] as int;
        _json(request, 201, {'id': 'abc', 'offset': 0});
      } else if (request.method == 'PATCH' &&
          path == '/api/v1/uploads/abc') {
        patchCalls++;
        final chunk = BytesBuilder(copy: false);
        await for (final part in request) {
          chunk.add(part);
        }
        final offset = int.parse(request.headers.value('Upload-Offset')!);
        if (offset != received.length) {
          _json(request, 409, {'error': 'offset mismatch'});
          return;
        }
        if (patchCalls == breakPatch) {
          if (storeBeforeBreaking) {
            received.add(chunk.takeBytes());
          }
          final socket = await request.response.detachSocket();
          socket.destroy();
          return;
        }
        received.add(chunk.takeBytes());
        _json(request, 200, {'id': 'abc', 'offset': received.length});
      } else if (request.method == 'POST' &&
          path == '/api/v1/uploads/abc/complete') {
        completeCalls++;
        _json(request, 200, {
          'name': 'big.bin',
          'path': 'big.bin',
          'size': received.length,
        });
      } else {
        _json(request, 404, {'error': 'not found'});
      }
    });
  }

  void _json(HttpRequest request, int status, Map<String, dynamic> body) {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    request.response.close();
  }

  String get url => 'http://127.0.0.1:${server.port}';
  Future<void> stop() => server.close(force: true);
}

void main() {
  late Directory tmp;
  late File file;
  late Uint8List content;
  late _FakeUploadServer fake;
  late PocketNasApi api;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('resumable_upload_test');
    // Just over two chunks, with content that changes so a misplaced chunk is noticed.
    content = Uint8List(PocketNasApi.chunkSize * 2 + 12345);
    for (var i = 0; i < content.length; i++) {
      content[i] = (i * 31 + (i >> 12)) & 0xff;
    }
    file = File('${tmp.path}/big.bin')..writeAsBytesSync(content);
    fake = _FakeUploadServer();
    await fake.start();
    api = PocketNasApi(baseUrl: fake.url, token: 't');
  });

  tearDown(() async {
    await fake.stop();
    tmp.deleteSync(recursive: true);
  });

  Future<void> upload({List<int>? progress}) => api.uploadFileResumable(
        shareId: 1,
        directory: '',
        filePath: file.path,
        filename: 'big.bin',
        totalSize: content.length,
        onProgress: (sent, total) => progress?.add(sent),
      );

  test('sends the file in chunks, in order, and reports progress', () async {
    final progress = <int>[];
    await upload(progress: progress);
    expect(fake.received.takeBytes(), content);
    expect(fake.patchCalls, 3);
    expect(fake.completeCalls, 1);
    expect(progress, [
      PocketNasApi.chunkSize,
      PocketNasApi.chunkSize * 2,
      content.length,
    ]);
  });

  test('a dropped connection before the chunk arrives is retried', () async {
    fake.breakPatch = 2;
    await upload();
    expect(fake.received.takeBytes(), content);
    expect(fake.patchCalls, 4);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('a chunk that arrived but whose answer was lost is not sent twice',
      () async {
    fake.breakPatch = 2;
    fake.storeBeforeBreaking = true;
    await upload();
    expect(fake.received.takeBytes(), content);
    expect(fake.completeCalls, 1);
  }, timeout: const Timeout(Duration(seconds: 30)));
}
