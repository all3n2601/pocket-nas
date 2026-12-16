class HearthUser {
  const HearthUser({required this.id, required this.username});

  factory HearthUser.fromJson(Map<String, dynamic> json) {
    return HearthUser(
      id: json['id'] as int,
      username: json['username'] as String,
    );
  }

  final int id;
  final String username;
}

class AuthResult {
  const AuthResult({required this.token, required this.user});

  factory AuthResult.fromJson(Map<String, dynamic> json) {
    return AuthResult(
      token: json['token'] as String,
      user: HearthUser.fromJson(json['user'] as Map<String, dynamic>),
    );
  }

  final String token;
  final HearthUser user;
}

class HearthShare {
  const HearthShare({
    required this.id,
    required this.name,
    required this.path,
    required this.writable,
    required this.online,
  });

  factory HearthShare.fromJson(Map<String, dynamic> json) {
    return HearthShare(
      id: json['id'] as int,
      name: json['name'] as String,
      path: json['path'] as String,
      writable: json['writable'] as bool,
      online: json['online'] as bool,
    );
  }

  final int id;
  final String name;
  final String path;
  final bool writable;
  final bool online;
}

class FileEntry {
  const FileEntry({
    required this.name,
    required this.path,
    required this.isDir,
    required this.size,
    required this.modifiedAt,
  });

  factory FileEntry.fromJson(Map<String, dynamic> json) {
    return FileEntry(
      name: json['name'] as String,
      path: json['path'] as String,
      isDir: json['is_dir'] as bool,
      size: json['size'] as int,
      modifiedAt: json['modified_at'] as String,
    );
  }

  final String name;
  final String path;
  final bool isDir;
  final int size;
  final String modifiedAt;
}

class HearthDisk {
  const HearthDisk({
    required this.name,
    required this.path,
    required this.totalBytes,
    required this.freeBytes,
    required this.kind,
    required this.online,
  });

  factory HearthDisk.fromJson(Map<String, dynamic> json) {
    return HearthDisk(
      name: json['name'] as String,
      path: json['path'] as String,
      totalBytes: (json['total_bytes'] as num).toInt(),
      freeBytes: (json['free_bytes'] as num).toInt(),
      kind: json['kind'] as String,
      online: json['online'] as bool,
    );
  }

  final String name;
  final String path;
  final int totalBytes;
  final int freeBytes;
  final String kind;
  final bool online;
}

class FileListResult {
  const FileListResult({required this.path, required this.entries});

  factory FileListResult.fromJson(Map<String, dynamic> json) {
    final raw = json['entries'] as List<dynamic>;
    return FileListResult(
      path: json['path'] as String? ?? '',
      entries: raw
          .map((e) => FileEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  final String path;
  final List<FileEntry> entries;
}

class StoredFile {
  const StoredFile({
    required this.name,
    required this.path,
    required this.size,
  });

  factory StoredFile.fromJson(Map<String, dynamic> json) {
    return StoredFile(
      name: json['name'] as String,
      path: json['path'] as String,
      size: json['size'] as int,
    );
  }

  final String name;
  final String path;
  final int size;
}

class BackupCheckItem {
  const BackupCheckItem({
    required this.assetId,
    required this.filename,
    required this.size,
    required this.takenAt,
  });

  final String assetId;
  final String filename;
  final int size;
  final String takenAt;

  Map<String, dynamic> toJson() => {
        'asset_id': assetId,
        'filename': filename,
        'size': size,
        'taken_at': takenAt,
      };
}

class ScannedAsset {
  const ScannedAsset({
    required this.assetId,
    required this.filename,
    required this.size,
    required this.takenAt,
    required this.filePath,
  });

  final String assetId;
  final String filename;
  final int size;
  final String takenAt;
  final String filePath;
}

class SessionInfo {
  const SessionInfo({
    required this.id,
    required this.deviceName,
    required this.ip,
    required this.createdAt,
    required this.lastSeenAt,
    required this.current,
  });

  factory SessionInfo.fromJson(Map<String, dynamic> json) {
    return SessionInfo(
      id: json['id'] as String,
      deviceName: json['device_name'] as String,
      ip: json['ip'] as String? ?? '',
      createdAt: json['created_at'] as String,
      lastSeenAt: json['last_seen_at'] as String,
      current: json['current'] as bool? ?? false,
    );
  }

  final String id;
  final String deviceName;
  final String ip;
  final String createdAt;
  final String lastSeenAt;
  final bool current;
}

class BackupDevice {
  const BackupDevice({
    required this.deviceId,
    required this.deviceName,
    required this.photos,
    required this.bytes,
    required this.lastBackupAt,
  });

  factory BackupDevice.fromJson(Map<String, dynamic> json) {
    return BackupDevice(
      deviceId: json['device_id'] as String,
      deviceName: json['device_name'] as String,
      photos: (json['photos'] as num).toInt(),
      bytes: (json['bytes'] as num).toInt(),
      lastBackupAt: json['last_backup_at'] as String,
    );
  }

  final String deviceId;
  final String deviceName;
  final int photos;
  final int bytes;
  final String lastBackupAt;
}

class TrashItem {
  const TrashItem({
    required this.id,
    required this.shareId,
    required this.shareName,
    required this.name,
    required this.originalPath,
    required this.isDir,
    required this.size,
    required this.deletedAt,
    required this.expiresAt,
  });

  factory TrashItem.fromJson(Map<String, dynamic> json) {
    return TrashItem(
      id: json['id'] as String,
      shareId: (json['share_id'] as num).toInt(),
      shareName: json['share_name'] as String,
      name: json['name'] as String,
      originalPath: json['original_path'] as String,
      isDir: json['is_dir'] as bool,
      size: (json['size'] as num).toInt(),
      deletedAt: json['deleted_at'] as String,
      expiresAt: json['expires_at'] as String,
    );
  }

  final String id;
  final int shareId;
  final String shareName;
  final String name;
  final String originalPath;
  final bool isDir;
  final int size;
  final String deletedAt;
  final String expiresAt;
}

class TrashList {
  const TrashList({required this.retentionDays, required this.items});

  factory TrashList.fromJson(Map<String, dynamic> json) {
    return TrashList(
      retentionDays: (json['retention_days'] as num).toInt(),
      items: (json['items'] as List<dynamic>).map((e) => TrashItem.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }

  final int retentionDays;
  final List<TrashItem> items;
}

class SearchResult {
  const SearchResult({
    required this.shareId,
    required this.shareName,
    required this.path,
    required this.name,
    required this.isDir,
    required this.size,
    required this.modifiedAt,
    required this.kind,
    required this.snippet,
  });

  factory SearchResult.fromJson(Map<String, dynamic> json) {
    return SearchResult(
      shareId: (json['share_id'] as num).toInt(),
      shareName: json['share_name'] as String,
      path: json['path'] as String,
      name: json['name'] as String,
      isDir: json['is_dir'] as bool,
      size: (json['size'] as num).toInt(),
      modifiedAt: json['modified_at'] as String,
      kind: json['kind'] as String,
      snippet: json['snippet'] as String?,
    );
  }

  final int shareId;
  final String shareName;
  final String path;
  final String name;
  final bool isDir;
  final int size;
  final String modifiedAt;
  final String kind;

  /// Matched text with U+0002 before and U+0003 after each match, or null.
  final String? snippet;

  /// The folder this entry sits in ('' for the share root).
  String get parentPath {
    final slash = path.lastIndexOf('/');
    return slash < 0 ? '' : path.substring(0, slash);
  }
}

class SearchPage {
  const SearchPage({required this.results, required this.hasMore});

  factory SearchPage.fromJson(Map<String, dynamic> json) {
    return SearchPage(
      results: (json['results'] as List<dynamic>).map((e) => SearchResult.fromJson(e as Map<String, dynamic>)).toList(),
      hasMore: json['has_more'] as bool,
    );
  }

  final List<SearchResult> results;
  final bool hasMore;
}

class IndexStatus {
  const IndexStatus({required this.files, required this.scannedAt, required this.scanning});

  factory IndexStatus.fromJson(Map<String, dynamic> json) {
    return IndexStatus(
      files: (json['files'] as num).toInt(),
      scannedAt: json['scanned_at'] as String?,
      scanning: json['scanning'] as bool,
    );
  }

  final int files;
  final String? scannedAt;
  final bool scanning;
}
