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