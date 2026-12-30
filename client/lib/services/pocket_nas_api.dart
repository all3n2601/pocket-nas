import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../models/models.dart';
import 'pocket_nas_api_error.dart';
import 'token_storage.dart';

const defaultPort = 8787;

/// Cleans up a typed server address. A bare host or IP gets `http://` and the
/// default port; an explicit scheme is respected and gets no port added.
String normalizeBaseUrl(String raw) {
  var url = raw.trim();
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  if (url.isEmpty) {
    return url;
  }
  if (!url.contains('://')) {
    final hasPort = RegExp(r':\d+$').hasMatch(url);
    url = 'http://$url${hasPort ? '' : ':$defaultPort'}';
  }
  return url;
}

class PocketNasApi {
  PocketNasApi({
    required this.baseUrl,
    String? token,
    Dio? dio,
    TokenStorage? tokenStorage,
  })  : _token = token,
        _dio = dio ?? Dio(),
        _tokenStorage = tokenStorage ?? TokenStorage() {
    _dio.options.connectTimeout = const Duration(seconds: 10);
    _dio.options.receiveTimeout = const Duration(minutes: 30);
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final t = _token;
          if (t != null && t.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $t';
          }
          handler.next(options);
        },
        onError: (error, handler) {
          final path = error.requestOptions.uri.path;
          // A refused sign-in or sign-out is not an ended session; anything else answering 401 is.
          if (error.response?.statusCode == 401 &&
              !path.endsWith('/login') &&
              !path.endsWith('/logout')) {
            onUnauthorized?.call();
          }
          handler.next(error);
        },
      ),
    );
  }

  final Dio _dio;
  final TokenStorage _tokenStorage;
  String baseUrl;

  /// Called when a request is refused with 401 while signed in (the session ended, for example
  /// because it was signed out from another device).
  void Function()? onUnauthorized;
  String? _token;

  String? get token => _token;

  Future<void> loadTokenFromStorage() async {
    _token = await _tokenStorage.read();
  }

  Future<void> persistToken(String? token) async {
    _token = token;
    if (token == null || token.isEmpty) {
      await _tokenStorage.delete();
    } else {
      await _tokenStorage.write(token);
    }
  }

  Future<AuthResult> login(String username, String password,
      {String? deviceName}) async {
    final name = deviceName?.trim();
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/login',
        data: {
          'username': username,
          'password': password,
          if (name != null && name.isNotEmpty) 'device_name': name,
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      final auth = AuthResult.fromJson(response.data!);
      await persistToken(auth.token);
      return auth;
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> logout() async {
    try {
      await _dio.post<void>(
        '$baseUrl/api/v1/logout',
        options: Options(
          validateStatus: (code) => code != null && code >= 200 && code < 300,
        ),
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    } finally {
      await persistToken(null);
    }
  }

  Future<PocketNasUser> me() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/me',
      );
      return PocketNasUser.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<PocketNasDisk>> listDisks() async {
    try {
      final response = await _dio.get<List<dynamic>>(
        '$baseUrl/api/v1/disks',
      );
      return response.data!
          .map((e) => PocketNasDisk.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<PocketNasShare>> listShares() async {
    try {
      final response = await _dio.get<List<dynamic>>(
        '$baseUrl/api/v1/shares',
      );
      return response.data!
          .map((e) => PocketNasShare.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<FileListResult> listFiles(int shareId, {String path = ''}) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/shares/$shareId/files',
        queryParameters: {'path': path},
      );
      return FileListResult.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<StoredFile> uploadFile({
    required int shareId,
    required String directory,
    required String filePath,
    required String filename,
    void Function(int sent, int total)? onProgress,
  }) async {
    try {
      final form = FormData.fromMap({
        'file': await MultipartFile.fromFile(filePath, filename: filename),
      });
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/shares/$shareId/upload',
        data: form,
        queryParameters: {'path': directory},
        onSendProgress: onProgress,
      );
      return StoredFile.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  static const resumableThreshold = 8 * 1024 * 1024;
  static const chunkSize = 4 * 1024 * 1024;

  Future<StoredFile> uploadFileResumable({
    required int shareId,
    required String directory,
    required String filePath,
    required String filename,
    required int totalSize,
    void Function(int sent, int total)? onProgress,
  }) async {
    try {
      final created = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/uploads',
        data: {
          'share_id': shareId,
          'directory': directory,
          'filename': filename,
          'total_size': totalSize,
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      final uploadId = created.data!['id'] as String;
      var offset = created.data!['offset'] as int? ?? 0;

      // Read one chunk at a time. Reading the whole file first needed about one and a half times
      // the file's size in memory, which stalled or killed the app on big videos.
      final file = await File(filePath).open();
      try {
        while (offset < totalSize) {
          final want =
              totalSize - offset < chunkSize ? totalSize - offset : chunkSize;
          await file.setPosition(offset);
          final chunk = await file.read(want);
          if (chunk.length != want) {
            throw const FileSystemException(
                'The file changed while it was being uploaded');
          }
          offset = await _sendChunk(uploadId, offset, chunk);
          onProgress?.call(offset, totalSize);
        }
      } finally {
        await file.close();
      }

      final completed = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/uploads/$uploadId/complete',
      );
      return StoredFile.fromJson(completed.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Sends one chunk and returns the new offset. A dropped connection is retried a few times. If
  /// the retry is answered with an offset mismatch, the first try had arrived and only its answer
  /// was lost, so the upload carries on from the end of this chunk.
  Future<int> _sendChunk(String uploadId, int offset, Uint8List chunk) async {
    const attempts = 4;
    for (var attempt = 1;; attempt++) {
      try {
        final patched = await _dio.patch<Map<String, dynamic>>(
          '$baseUrl/api/v1/uploads/$uploadId',
          data: chunk,
          options: Options(
            headers: {
              'Upload-Offset': offset.toString(),
              Headers.contentTypeHeader: 'application/octet-stream',
            },
            contentType: 'application/octet-stream',
          ),
        );
        return patched.data!['offset'] as int;
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        if (status == 409 && attempt > 1) {
          return offset + chunk.length;
        }
        final dropped = status == null &&
            e.type != DioExceptionType.cancel &&
            e.type != DioExceptionType.badCertificate;
        if (!dropped || attempt >= attempts) {
          rethrow;
        }
        await Future<void>.delayed(Duration(seconds: attempt * 2));
      }
    }
  }

  /// Edge lengths the server builds thumbnails in. Any other `size` is rejected.
  static const thumbSizes = [128, 256, 512];

  /// Smallest thumbnail size that fills a square of [logicalPx] logical pixels on a
  /// screen with [devicePixelRatio]; the largest size when none is big enough.
  static int thumbSizeFor(double logicalPx, double devicePixelRatio) {
    final ratio = devicePixelRatio.isFinite && devicePixelRatio > 1
        ? devicePixelRatio
        : 1.0;
    final need = (logicalPx.isFinite ? logicalPx : 0) * ratio;
    return thumbSizes.firstWhere((s) => s >= need,
        orElse: () => thumbSizes.last);
  }

  /// Decoded thumbnails, least recently used first, capped by total bytes.
  final LinkedHashMap<String, Uint8List> _thumbCache = LinkedHashMap();
  int _thumbCacheBytes = 0;
  static const _thumbCacheMaxBytes = 32 * 1024 * 1024;
  final Map<String, Future<Uint8List>> _thumbInFlight = {};

  /// Files the server said it cannot thumbnail (`413`, `415`, `422`), so they are asked for once.
  final Set<String> _thumbRefused = {};

  /// A small square thumbnail of an image, from `GET /shares/{id}/thumb`. Kept in
  /// memory, and requests for the same picture at the same time share one download.
  /// Throws [PocketNasApiException] when the server cannot make one (HEIC, RAW, damaged or
  /// huge files); callers show the file-type icon then. [version] (such as the modified
  /// time) is ignored by the server and only keeps a replaced file from reusing a stale entry.
  Future<Uint8List> fetchThumb({
    required int shareId,
    required String path,
    required int size,
    String? version,
  }) {
    final file = '$shareId:$path:${version ?? ''}';
    if (_thumbRefused.contains(file)) {
      return Future.error(
          PocketNasApiException('Cannot make a thumbnail', statusCode: 415));
    }
    final key = '$file:$size';
    final cached = _thumbCache.remove(key);
    if (cached != null) {
      _thumbCache[key] = cached; // most recently used goes last
      return Future.value(cached);
    }
    return _thumbInFlight[key] ??=
        _downloadThumb(file, key, shareId, path, size, version)
            .whenComplete(() {
      // A block body: returning the removed future would make this wait for itself.
      _thumbInFlight.remove(key);
    });
  }

  Future<Uint8List> _downloadThumb(String file, String key, int shareId,
      String path, int size, String? version) async {
    try {
      final response = await _dio.get<List<int>>(
        '$baseUrl/api/v1/shares/$shareId/thumb',
        queryParameters: {
          'path': path,
          'size': size,
          if (version != null && version.isNotEmpty) 'v': version,
        },
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = Uint8List.fromList(response.data ?? const []);
      _rememberThumb(key, bytes);
      return bytes;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 413 || status == 415 || status == 422) {
        _thumbRefused.add(file);
      }
      throw PocketNasApiException.fromDio(e);
    }
  }

  void _rememberThumb(String key, Uint8List bytes) {
    _thumbCache[key] = bytes;
    _thumbCacheBytes += bytes.length;
    while (_thumbCacheBytes > _thumbCacheMaxBytes && _thumbCache.length > 1) {
      final oldest = _thumbCache.keys.first;
      _thumbCacheBytes -= _thumbCache.remove(oldest)!.length;
    }
  }

  final Map<String, Uint8List> _previewCache = {};

  Future<Uint8List> fetchPreview({
    required int shareId,
    required String path,
  }) async {
    final key = '$shareId:$path';
    final cached = _previewCache[key];
    if (cached != null) {
      return cached;
    }
    try {
      final response = await _dio.get<List<int>>(
        '$baseUrl/api/v1/shares/$shareId/download',
        queryParameters: {'path': path, 'inline': true},
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = Uint8List.fromList(response.data ?? const []);
      if (_previewCache.length > 80) {
        _previewCache.clear();
      }
      _previewCache[key] = bytes;
      return bytes;
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Address a player can stream a file from (the server answers byte ranges).
  Uri streamUri(int shareId, String path) =>
      Uri.parse('$baseUrl/api/v1/shares/$shareId/download')
          .replace(queryParameters: {'path': path, 'inline': 'true'});

  /// Address of the server-converted MP4 stream for formats the player can't decode.
  Uri convertedStreamUri(int shareId, String path) =>
      Uri.parse('$baseUrl/api/v1/shares/$shareId/stream')
          .replace(queryParameters: {'path': path});

  /// What optional features this server offers (such as video conversion).
  Future<Capabilities> capabilities() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/system/capabilities',
      );
      return Capabilities.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Starts converting a video in the background (or joins the running conversion).
  /// Answers at once with the current status.
  Future<ConvertStatus> startConvert(int shareId, String path) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/shares/$shareId/convert',
        queryParameters: {'path': path},
      );
      return ConvertStatus.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Where the conversion of a video stands. Asking also keeps a running conversion alive.
  Future<ConvertStatus> convertStatus(int shareId, String path) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/shares/$shareId/convert-status',
        queryParameters: {'path': path},
      );
      return ConvertStatus.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Stops the conversion and removes its partial output.
  Future<ConvertStatus> cancelConvert(int shareId, String path) async {
    try {
      final response = await _dio.delete<Map<String, dynamic>>(
        '$baseUrl/api/v1/shares/$shareId/convert',
        queryParameters: {'path': path},
      );
      return ConvertStatus.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Headers a native player must send, since it does not share this client's interceptors.
  Map<String, String> get streamHeaders {
    final t = _token;
    return t == null || t.isEmpty ? const {} : {'Authorization': 'Bearer $t'};
  }

  Future<String> downloadFile({
    required int shareId,
    required String path,
    required String savePath,
    void Function(int received, int total)? onProgress,
  }) async {
    try {
      await _dio.download(
        '$baseUrl/api/v1/shares/$shareId/download',
        savePath,
        queryParameters: {'path': path},
        onReceiveProgress: onProgress,
      );
      return savePath;
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<String> mkdir(int shareId, String path) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/shares/$shareId/mkdir',
        data: {'path': path},
        options: Options(contentType: Headers.jsonContentType),
      );
      return response.data!['path'] as String;
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> rename(int shareId, String from, String to) async {
    try {
      await _dio.post<void>(
        '$baseUrl/api/v1/shares/$shareId/rename',
        data: {'from': from, 'to': to},
        options: Options(contentType: Headers.jsonContentType),
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> deletePath(int shareId, String path) async {
    try {
      await _dio.delete<void>(
        '$baseUrl/api/v1/shares/$shareId/files',
        queryParameters: {'path': path},
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<BulkDeleteResult> bulkDelete(int shareId, List<String> paths) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/shares/$shareId/bulk-delete',
        data: {'paths': paths},
        options: Options(contentType: Headers.jsonContentType),
      );
      return BulkDeleteResult.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<BulkTransferResult> bulkMove(
    int shareId,
    List<String> paths, {
    required int destShareId,
    required String destDir,
  }) =>
      _bulkTransfer('move', shareId, paths, destShareId, destDir);

  Future<BulkTransferResult> bulkCopy(
    int shareId,
    List<String> paths, {
    required int destShareId,
    required String destDir,
  }) =>
      _bulkTransfer('copy', shareId, paths, destShareId, destDir);

  Future<BulkTransferResult> _bulkTransfer(
    String mode,
    int shareId,
    List<String> paths,
    int destShareId,
    String destDir,
  ) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/shares/$shareId/$mode',
        data: {
          'paths': paths,
          'dest_share_id': destShareId,
          'dest_dir': destDir,
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      return BulkTransferResult.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// The zip archive bytes for a selection of paths (or a single folder).
  Future<Uint8List> zipPayload({
    required int shareId,
    required List<String> paths,
    String? name,
  }) async {
    try {
      final response = await _dio.post<List<int>>(
        '$baseUrl/api/v1/shares/$shareId/zip',
        data: {
          'paths': paths,
          if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
        },
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.bytes,
        ),
      );
      return Uint8List.fromList(response.data ?? const []);
    } on DioException catch (e) {
      throw _bytesError(e);
    }
  }

  /// Saves the zip archive of [paths] to [savePath] and returns that path.
  Future<String> downloadZip({
    required int shareId,
    required List<String> paths,
    required String savePath,
    String? name,
  }) async {
    final bytes = await zipPayload(shareId: shareId, paths: paths, name: name);
    await File(savePath).writeAsBytes(bytes, flush: true);
    return savePath;
  }

  /// A bytes response hides the JSON error body from Dio, so read it back.
  PocketNasApiException _bytesError(DioException e) {
    final data = e.response?.data;
    if (data is List<int>) {
      try {
        final decoded = jsonDecode(utf8.decode(data));
        if (decoded is Map && decoded['error'] != null) {
          return PocketNasApiException(decoded['error'].toString(),
              statusCode: e.response?.statusCode);
        }
      } catch (_) {}
    }
    return PocketNasApiException.fromDio(e);
  }

  Future<List<FavoriteItem>> listFavorites() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/favorites');
      return (response.data!['items'] as List<dynamic>)
          .map((e) => FavoriteItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> addFavorite(int shareId, String path) async {
    try {
      await _dio.post<void>(
        '$baseUrl/api/v1/favorites',
        data: {'share_id': shareId, 'path': path},
        options: Options(contentType: Headers.jsonContentType),
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> removeFavorite(int shareId, String path) async {
    try {
      await _dio.delete<void>(
        '$baseUrl/api/v1/favorites',
        queryParameters: {'share_id': shareId, 'path': path},
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<Tag>> listTags() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/tags');
      return (response.data!['tags'] as List<dynamic>)
          .map((e) => Tag.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<Tag> createTag(String name, {String color = 'cobalt'}) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/tags',
        data: {'name': name, 'color': color},
        options: Options(contentType: Headers.jsonContentType),
      );
      return Tag.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<Tag> updateTag(int id, {String? name, String? color}) async {
    try {
      final response = await _dio.patch<Map<String, dynamic>>(
        '$baseUrl/api/v1/tags/$id',
        data: {
          if (name != null) 'name': name,
          if (color != null) 'color': color,
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      return Tag.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> deleteTag(int id) async {
    try {
      await _dio.delete<void>('$baseUrl/api/v1/tags/$id');
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<TagItems> listTagItems(int id) async {
    try {
      final response = await _dio
          .get<Map<String, dynamic>>('$baseUrl/api/v1/tags/$id/items');
      return TagItems.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> addTagItem(int tagId, int shareId, String path) async {
    try {
      await _dio.post<void>(
        '$baseUrl/api/v1/tags/$tagId/items',
        data: {'share_id': shareId, 'path': path},
        options: Options(contentType: Headers.jsonContentType),
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> removeTagItem(int tagId, int shareId, String path) async {
    try {
      await _dio.delete<void>(
        '$baseUrl/api/v1/tags/$tagId/items',
        queryParameters: {'share_id': shareId, 'path': path},
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<FolderMeta> folderMeta(
      {required int shareId, String directory = ''}) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/organize/folder',
        queryParameters: {'share_id': shareId, 'directory': directory},
      );
      return FolderMeta.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<ShareLink>> listShareLinks() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/share-links');
      return (response.data!['links'] as List<dynamic>)
          .map((e) => ShareLink.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<ShareLink> createShareLink({
    required int shareId,
    required String path,
    String mode = 'download',
    String? password,
    int? expiresInHours,
  }) async {
    if (expiresInHours != null && expiresInHours <= 0) {
      throw ArgumentError.value(
          expiresInHours, 'expiresInHours', 'must be positive');
    }
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/share-links',
        data: {
          'share_id': shareId,
          'path': path,
          'mode': mode,
          if (password != null && password.trim().isNotEmpty)
            'password': password.trim(),
          if (expiresInHours != null) 'expires_in_hours': expiresInHours,
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      return ShareLink.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> deleteShareLink(String token) async {
    try {
      await _dio.delete<void>(
          '$baseUrl/api/v1/share-links/${Uri.encodeComponent(token)}');
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  String publicLinkUrl(ShareLink link) =>
      '$baseUrl/api/v1/public/links/${link.token}/${link.isUpload ? 'upload' : 'download'}';

  /// The most recent activity events, newest first (the server returns at most 100).
  Future<List<ActivityEvent>> listActivity() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/activity');
      return (response.data!['events'] as List<dynamic>)
          .map((e) => ActivityEvent.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<UserAccount>> listUsers() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/users');
      return (response.data!['users'] as List<dynamic>)
          .map((e) => UserAccount.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Creates an account. Only an admin's request is accepted (403 otherwise).
  Future<UserAccount> createUser(String username, String password,
      {String role = 'member'}) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/users',
        data: {'username': username, 'password': password, 'role': role},
        options: Options(contentType: Headers.jsonContentType),
      );
      return UserAccount.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> deleteUser(int id) async {
    try {
      await _dio.delete<void>('$baseUrl/api/v1/users/$id');
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<Album>> listAlbums() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/albums');
      return (response.data!['albums'] as List<dynamic>)
          .map((e) => Album.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<Album> createAlbum(String name, {String description = ''}) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/albums',
        data: {'name': name, 'description': description},
        options: Options(contentType: Headers.jsonContentType),
      );
      return Album.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> deleteAlbum(int id) async {
    try {
      await _dio.delete<void>('$baseUrl/api/v1/albums/$id');
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<AlbumItem>> listAlbumItems(int id) async {
    try {
      final response = await _dio
          .get<Map<String, dynamic>>('$baseUrl/api/v1/albums/$id/items');
      return (response.data!['items'] as List<dynamic>)
          .map((e) => AlbumItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> addAlbumItem(int albumId, int shareId, String path) async {
    try {
      await _dio.post<void>(
        '$baseUrl/api/v1/albums/$albumId/items',
        data: {'share_id': shareId, 'path': path},
        options: Options(contentType: Headers.jsonContentType),
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<Playlist>> listPlaylists() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/playlists');
      return (response.data!['playlists'] as List<dynamic>)
          .map((e) => Playlist.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<Playlist> createPlaylist(String name) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/playlists',
        data: {'name': name},
        options: Options(contentType: Headers.jsonContentType),
      );
      return Playlist.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> deletePlaylist(int id) async {
    try {
      await _dio.delete<void>('$baseUrl/api/v1/playlists/$id');
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<PlaylistItem>> listPlaylistItems(int id) async {
    try {
      final response = await _dio
          .get<Map<String, dynamic>>('$baseUrl/api/v1/playlists/$id/items');
      return (response.data!['items'] as List<dynamic>)
          .map((e) => PlaylistItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> addPlaylistItem(int playlistId, int shareId, String path) async {
    try {
      await _dio.post<void>(
        '$baseUrl/api/v1/playlists/$playlistId/items',
        data: {'share_id': shareId, 'path': path},
        options: Options(contentType: Headers.jsonContentType),
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<TextPreview> previewText(
      {required int shareId, required String path}) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/preview/text',
        queryParameters: {'share_id': shareId, 'path': path},
      );
      return TextPreview.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<SessionInfo>> listSessions() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/sessions');
      final raw = response.data!['sessions'] as List<dynamic>;
      return raw
          .map((e) => SessionInfo.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> revokeSession(String id) async {
    try {
      await _dio
          .delete<void>('$baseUrl/api/v1/sessions/${Uri.encodeComponent(id)}');
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<int> revokeOtherSessions() async {
    try {
      final response = await _dio
          .post<Map<String, dynamic>>('$baseUrl/api/v1/sessions/revoke-others');
      return (response.data!['revoked'] as num).toInt();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<BackupDevice>> listBackupDevices() async {
    try {
      final response = await _dio
          .get<Map<String, dynamic>>('$baseUrl/api/v1/backup/devices');
      final raw = response.data!['devices'] as List<dynamic>;
      return raw
          .map((e) => BackupDevice.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<TrashList> listTrash() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/trash');
      return TrashList.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Returns the path the item was restored to.
  Future<String> restoreTrash(String id) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
          '$baseUrl/api/v1/trash/${Uri.encodeComponent(id)}/restore');
      return response.data!['path'] as String;
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> deleteTrashItem(String id) async {
    try {
      await _dio
          .delete<void>('$baseUrl/api/v1/trash/${Uri.encodeComponent(id)}');
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Returns how many items were permanently removed.
  Future<int> emptyTrash() async {
    try {
      final response =
          await _dio.delete<Map<String, dynamic>>('$baseUrl/api/v1/trash');
      return (response.data!['deleted'] as num).toInt();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<HealthReport> systemHealth() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/system/health',
      );
      return HealthReport.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<FileVersion>> listVersions(int shareId, String path) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/versions',
        queryParameters: {'share_id': shareId, 'path': path},
      );
      return (response.data!['versions'] as List<dynamic>)
          .map((e) => FileVersion.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<FileVersion> createVersion(int shareId, String path,
      {String note = ''}) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/versions',
        data: {'share_id': shareId, 'path': path, 'note': note},
        options: Options(contentType: Headers.jsonContentType),
      );
      return FileVersion.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> restoreVersion(String id) async {
    try {
      await _dio.post<void>(
        '$baseUrl/api/v1/versions/${Uri.encodeComponent(id)}/restore',
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Searches names and indexed text. Only filters that are set are sent.
  Future<SearchPage> search({
    String q = '',
    String type = 'all',
    String? after,
    int? shareId,
    int offset = 0,
    String sort = 'modified',
    int? minSize,
    String? before,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/search',
        queryParameters: {
          if (q.trim().isNotEmpty) 'q': q.trim(),
          if (type != 'all') 'type': type,
          if (after != null) 'after': after,
          if (shareId != null) 'share_id': shareId,
          if (offset > 0) 'offset': offset,
          if (sort != 'modified') 'sort': sort,
          if (minSize != null) 'min_size': minSize,
          if (before != null) 'before': before,
        },
      );
      return SearchPage.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<StorageSummary> storageSummary() async {
    try {
      final response = await _dio
          .get<Map<String, dynamic>>('$baseUrl/api/v1/housekeeping/summary');
      return StorageSummary.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<JunkGroup>> junk() async {
    try {
      final response = await _dio
          .get<Map<String, dynamic>>('$baseUrl/api/v1/housekeeping/junk');
      return (response.data!['groups'] as List<dynamic>)
          .map((e) => JunkGroup.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<DuplicateReport> duplicates() async {
    try {
      final response = await _dio
          .get<Map<String, dynamic>>('$baseUrl/api/v1/housekeeping/duplicates');
      return DuplicateReport.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// One folder of a share with the size of everything in it, for the Space map.
  Future<SpaceFolder> spaceFolder(int shareId, {String path = ''}) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/housekeeping/space',
        queryParameters: {
          'share_id': shareId,
          if (path.isNotEmpty) 'path': path
        },
      );
      return SpaceFolder.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> startDuplicateScan() async {
    try {
      await _dio.post<void>('$baseUrl/api/v1/housekeeping/duplicates/scan');
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Moves the items to the trash. Items that could not be moved come back in `failed`.
  /// [allowNonEmpty] holds the `"<share>:<path>"` keys of folders that may be trashed with their contents.
  Future<CleanResult> cleanItems(List<({int shareId, String path})> items,
      {Set<String> allowNonEmpty = const {}}) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/housekeeping/clean',
        data: {
          'items': [
            for (final item in items)
              {
                'share_id': item.shareId,
                'path': item.path,
                if (allowNonEmpty.contains('${item.shareId}:${item.path}'))
                  'allow_non_empty': true,
              },
          ],
        },
      );
      return CleanResult.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<IndexStatus> indexStatus() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('$baseUrl/api/v1/index/status');
      return IndexStatus.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Scans every share now and waits for it to finish.
  Future<IndexStatus> rescanIndex() async {
    try {
      final response =
          await _dio.post<Map<String, dynamic>>('$baseUrl/api/v1/index/rescan');
      return IndexStatus.fromJson(response.data!);
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<List<String>> backupCheck({
    required String deviceId,
    required String deviceName,
    required List<BackupCheckItem> items,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/backup/check',
        data: {
          'device_id': deviceId,
          'device_name': deviceName,
          'items': items.map((e) => e.toJson()).toList(),
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      final missing = response.data!['missing'] as List<dynamic>;
      return missing.map((e) => e as String).toList();
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<Map<String, dynamic>> backupUpload({
    required String assetId,
    required String deviceId,
    required String deviceName,
    required String filename,
    required String takenAt,
    required String filePath,
    void Function(int sent, int total)? onProgress,
  }) async {
    try {
      final form = FormData.fromMap({
        'asset_id': assetId,
        'device_id': deviceId,
        'device_name': deviceName,
        'filename': filename,
        'taken_at': takenAt,
        'file': await MultipartFile.fromFile(filePath, filename: filename),
      });
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/backup/upload',
        data: form,
        onSendProgress: onProgress,
      );
      return response.data!;
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Addresses other devices can use to reach this server.
  Future<ConnectInfo> connectInfo() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/system/connect',
      );
      return ConnectInfo.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Current state of the one-click public link. A server without the
  /// feature answers 404, which surfaces as a [PocketNasApiException].
  Future<TunnelState> tunnelStatus() => _tunnelCall('GET', 'tunnel');

  /// Starts the one-click public link (admin only).
  Future<TunnelState> startTunnel() => _tunnelCall('POST', 'tunnel/start');

  /// Stops the one-click public link (admin only).
  Future<TunnelState> stopTunnel() => _tunnelCall('POST', 'tunnel/stop');

  Future<TunnelState> _tunnelCall(String method, String path) async {
    try {
      final response = await _dio.request<Map<String, dynamic>>(
        '$baseUrl/api/v1/system/$path',
        options: Options(method: method),
      );
      return TunnelState.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Runtime diagnostics for this server (version, counts, data directory).
  Future<SystemInfo> systemInfo() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/system/info',
      );
      return SystemInfo.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Assistant settings. The response never contains a stored API key.
  Future<AiSettings> aiSettings() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/api/v1/ai/settings',
      );
      return AiSettings.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Saves assistant settings. A blank [apiKey] keeps the stored key; [clearKey]
  /// removes it without sending a replacement.
  Future<void> putAiSettings({
    required String provider,
    required String model,
    required String baseUrl,
    String? apiKey,
    required List<int> allowedShareIds,
    bool clearKey = false,
  }) async {
    try {
      await _dio.put<void>(
        '${this.baseUrl}/api/v1/ai/settings',
        data: {
          'provider': provider,
          'model': model,
          'base_url': baseUrl,
          if (!clearKey && apiKey != null && apiKey.trim().isNotEmpty)
            'api_key': apiKey.trim(),
          'allowed_share_ids': allowedShareIds,
          if (clearKey) 'clear_key': true,
        },
        options: Options(contentType: Headers.jsonContentType),
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<AiChatResponse> aiChat(String prompt) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/ai/chat',
        data: {'prompt': prompt},
        options: Options(contentType: Headers.jsonContentType),
      );
      return AiChatResponse.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  /// Runs a set of proposed operations the user approved, as one batch.
  Future<AiBatchResult> applyAiBatch({
    required String summary,
    required List<AiProposedOp> ops,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/v1/ai/batches/apply',
        data: {
          'summary': summary,
          'ops': ops.map((e) => e.toJson()).toList(),
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      return AiBatchResult.fromJson(response.data ?? const {});
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }

  Future<void> undoAiBatch(String id) async {
    try {
      await _dio.post<void>(
        '$baseUrl/api/v1/ai/batches/${Uri.encodeComponent(id)}/undo',
      );
    } on DioException catch (e) {
      throw PocketNasApiException.fromDio(e);
    }
  }
}
