class PocketNasUser {
  const PocketNasUser({
    required this.id,
    required this.username,
    this.role = 'owner',
  });

  factory PocketNasUser.fromJson(Map<String, dynamic> json) {
    return PocketNasUser(
      id: json['id'] as int,
      username: json['username'] as String,
      // Servers from before roles were reported only had owners.
      role: json['role'] as String? ?? 'owner',
    );
  }

  final int id;
  final String username;

  /// `owner`, `admin` or `member`.
  final String role;

  /// Owners and admins may change server-wide settings.
  bool get isAdmin => role == 'owner' || role == 'admin';
}

class AuthResult {
  const AuthResult({required this.token, required this.user});

  factory AuthResult.fromJson(Map<String, dynamic> json) {
    return AuthResult(
      token: json['token'] as String,
      user: PocketNasUser.fromJson(json['user'] as Map<String, dynamic>),
    );
  }

  final String token;
  final PocketNasUser user;
}

class Capabilities {
  const Capabilities({required this.videoTranscoding});

  factory Capabilities.fromJson(Map<String, dynamic> json) {
    return Capabilities(
      videoTranscoding: json['video_transcoding'] as bool? ?? false,
    );
  }

  final bool videoTranscoding;
}

/// Where the server's background conversion of one video stands.
enum ConvertState { idle, queued, converting, ready, failed, unsupported }

class ConvertStatus {
  const ConvertStatus({required this.state, this.percent, this.etaSeconds, this.error});

  factory ConvertStatus.fromJson(Map<String, dynamic> json) {
    final name = json['state'] as String? ?? 'idle';
    return ConvertStatus(
      state: ConvertState.values.firstWhere((s) => s.name == name, orElse: () => ConvertState.idle),
      percent: (json['percent'] as num?)?.toInt(),
      etaSeconds: (json['eta_seconds'] as num?)?.toInt(),
      error: json['error'] as String?,
    );
  }

  final ConvertState state;

  /// 0 to 100, or null while the length of the video is unknown.
  final int? percent;
  final int? etaSeconds;
  final String? error;
}

class PocketNasShare {
  const PocketNasShare({
    required this.id,
    required this.name,
    required this.path,
    required this.writable,
    required this.online,
  });

  factory PocketNasShare.fromJson(Map<String, dynamic> json) {
    return PocketNasShare(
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

class PocketNasDisk {
  const PocketNasDisk({
    required this.name,
    required this.path,
    required this.totalBytes,
    required this.freeBytes,
    required this.kind,
    required this.online,
  });

  factory PocketNasDisk.fromJson(Map<String, dynamic> json) {
    return PocketNasDisk(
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
      items: (json['items'] as List<dynamic>)
          .map((e) => TrashItem.fromJson(e as Map<String, dynamic>))
          .toList(),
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
      results: (json['results'] as List<dynamic>)
          .map((e) => SearchResult.fromJson(e as Map<String, dynamic>))
          .toList(),
      hasMore: json['has_more'] as bool,
    );
  }

  final List<SearchResult> results;
  final bool hasMore;
}

class IndexStatus {
  const IndexStatus(
      {required this.files, required this.scannedAt, required this.scanning});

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

class KindUsage {
  const KindUsage(
      {required this.kind, required this.files, required this.bytes});

  factory KindUsage.fromJson(Map<String, dynamic> json) => KindUsage(
      kind: json['kind'] as String,
      files: (json['files'] as num).toInt(),
      bytes: (json['bytes'] as num).toInt());

  final String kind;
  final int files;
  final int bytes;
}

class FolderUsage {
  const FolderUsage(
      {required this.name, required this.files, required this.bytes});

  factory FolderUsage.fromJson(Map<String, dynamic> json) => FolderUsage(
      name: json['name'] as String,
      files: (json['files'] as num).toInt(),
      bytes: (json['bytes'] as num).toInt());

  final String name;
  final int files;
  final int bytes;
}

class ShareUsage {
  const ShareUsage(
      {required this.shareId,
      required this.shareName,
      required this.files,
      required this.bytes,
      required this.folders});

  factory ShareUsage.fromJson(Map<String, dynamic> json) => ShareUsage(
        shareId: (json['share_id'] as num).toInt(),
        shareName: json['share_name'] as String,
        files: (json['files'] as num).toInt(),
        bytes: (json['bytes'] as num).toInt(),
        folders: (json['folders'] as List<dynamic>)
            .map((e) => FolderUsage.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final int shareId;
  final String shareName;
  final int files;
  final int bytes;
  final List<FolderUsage> folders;
}

class StorageSummary {
  const StorageSummary(
      {required this.files,
      required this.bytes,
      required this.byKind,
      required this.shares});

  factory StorageSummary.fromJson(Map<String, dynamic> json) => StorageSummary(
        files: (json['files'] as num).toInt(),
        bytes: (json['bytes'] as num).toInt(),
        byKind: (json['by_kind'] as List<dynamic>)
            .map((e) => KindUsage.fromJson(e as Map<String, dynamic>))
            .toList(),
        shares: (json['shares'] as List<dynamic>)
            .map((e) => ShareUsage.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final int files;
  final int bytes;
  final List<KindUsage> byKind;
  final List<ShareUsage> shares;
}

class JunkItem {
  const JunkItem(
      {required this.shareId,
      required this.shareName,
      required this.path,
      required this.name,
      required this.isDir,
      required this.size});

  factory JunkItem.fromJson(Map<String, dynamic> json) => JunkItem(
        shareId: (json['share_id'] as num).toInt(),
        shareName: json['share_name'] as String,
        path: json['path'] as String,
        name: json['name'] as String,
        isDir: json['is_dir'] as bool,
        size: (json['size'] as num).toInt(),
      );

  final int shareId;
  final String shareName;
  final String path;
  final String name;
  final bool isDir;
  final int size;
}

class JunkGroup {
  const JunkGroup(
      {required this.id,
      required this.label,
      required this.description,
      required this.items,
      required this.totalBytes,
      required this.truncated});

  factory JunkGroup.fromJson(Map<String, dynamic> json) => JunkGroup(
        id: json['id'] as String,
        label: json['label'] as String,
        description: json['description'] as String,
        items: (json['items'] as List<dynamic>)
            .map((e) => JunkItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        totalBytes: (json['total_bytes'] as num).toInt(),
        truncated: json['truncated'] as bool,
      );

  JunkGroup withItems(List<JunkItem> items) => JunkGroup(
        id: id,
        label: label,
        description: description,
        items: items,
        totalBytes: items.fold(0, (sum, i) => sum + i.size),
        truncated: truncated,
      );

  final String id;
  final String label;
  final String description;
  final List<JunkItem> items;
  final int totalBytes;
  final bool truncated;
}

class DuplicateFile {
  const DuplicateFile(
      {required this.shareId,
      required this.shareName,
      required this.path,
      required this.name,
      required this.modifiedAt});

  factory DuplicateFile.fromJson(Map<String, dynamic> json) => DuplicateFile(
        shareId: (json['share_id'] as num).toInt(),
        shareName: json['share_name'] as String,
        path: json['path'] as String,
        name: json['name'] as String,
        modifiedAt: json['modified_at'] as String,
      );

  final int shareId;
  final String shareName;
  final String path;
  final String name;
  final String modifiedAt;
}

class DuplicateGroup {
  const DuplicateGroup(
      {required this.size, required this.wasted, required this.files});

  factory DuplicateGroup.fromJson(Map<String, dynamic> json) => DuplicateGroup(
        size: (json['size'] as num).toInt(),
        wasted: (json['wasted'] as num).toInt(),
        files: (json['files'] as List<dynamic>)
            .map((e) => DuplicateFile.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final int size;
  final int wasted;

  /// Newest first.
  final List<DuplicateFile> files;
}

class DuplicateReport {
  const DuplicateReport(
      {required this.scanning,
      required this.done,
      required this.total,
      required this.scannedAt,
      required this.wastedBytes,
      required this.groups});

  factory DuplicateReport.fromJson(Map<String, dynamic> json) =>
      DuplicateReport(
        scanning: json['scanning'] as bool,
        done: (json['done'] as num).toInt(),
        total: (json['total'] as num).toInt(),
        scannedAt: json['scanned_at'] as String?,
        wastedBytes: (json['wasted_bytes'] as num).toInt(),
        groups: (json['groups'] as List<dynamic>)
            .map((e) => DuplicateGroup.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  DuplicateReport withGroups(List<DuplicateGroup> groups) => DuplicateReport(
        scanning: scanning,
        done: done,
        total: total,
        scannedAt: scannedAt,
        wastedBytes: groups.fold(0, (sum, g) => sum + g.wasted),
        groups: groups,
      );

  final bool scanning;
  final int done;
  final int total;
  final String? scannedAt;
  final int wastedBytes;
  final List<DuplicateGroup> groups;
}

class CleanFailure {
  const CleanFailure(
      {required this.shareId, required this.path, required this.error});

  factory CleanFailure.fromJson(Map<String, dynamic> json) => CleanFailure(
      shareId: (json['share_id'] as num).toInt(),
      path: json['path'] as String,
      error: json['error'] as String);

  final int shareId;
  final String path;
  final String error;
}

class CleanResult {
  const CleanResult({required this.trashed, required this.failed});

  factory CleanResult.fromJson(Map<String, dynamic> json) => CleanResult(
        trashed: (json['trashed'] as num).toInt(),
        failed: (json['failed'] as List<dynamic>)
            .map((e) => CleanFailure.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final int trashed;
  final List<CleanFailure> failed;
}

class PathFailure {
  const PathFailure({required this.path, required this.error});

  factory PathFailure.fromJson(Map<String, dynamic> json) =>
      PathFailure(path: json['path'] as String, error: json['error'] as String);

  final String path;
  final String error;
}

class BulkDeleteResult {
  const BulkDeleteResult({required this.trashed, required this.failed});

  factory BulkDeleteResult.fromJson(Map<String, dynamic> json) =>
      BulkDeleteResult(
        trashed: (json['trashed'] as num).toInt(),
        failed: (json['failed'] as List<dynamic>)
            .map((e) => PathFailure.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final int trashed;
  final List<PathFailure> failed;
}

class TransferSuccess {
  const TransferSuccess({required this.from, required this.to});

  factory TransferSuccess.fromJson(Map<String, dynamic> json) =>
      TransferSuccess(from: json['from'] as String, to: json['to'] as String);

  final String from;
  final String to;
}

class BulkTransferResult {
  const BulkTransferResult({required this.succeeded, required this.failed});

  factory BulkTransferResult.fromJson(Map<String, dynamic> json) =>
      BulkTransferResult(
        succeeded: (json['succeeded'] as List<dynamic>)
            .map((e) => TransferSuccess.fromJson(e as Map<String, dynamic>))
            .toList(),
        failed: (json['failed'] as List<dynamic>)
            .map((e) => PathFailure.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final List<TransferSuccess> succeeded;
  final List<PathFailure> failed;
}

class FavoriteItem {
  const FavoriteItem({
    required this.shareId,
    required this.shareName,
    required this.path,
    required this.name,
    required this.isDir,
    required this.size,
    required this.modifiedAt,
    required this.createdAt,
  });

  factory FavoriteItem.fromJson(Map<String, dynamic> json) => FavoriteItem(
        shareId: (json['share_id'] as num).toInt(),
        shareName: json['share_name'] as String,
        path: json['path'] as String,
        name: json['name'] as String,
        isDir: json['is_dir'] as bool? ?? false,
        size: (json['size'] as num?)?.toInt() ?? 0,
        modifiedAt: json['modified_at'] as String? ?? '',
        createdAt: json['created_at'] as String? ?? '',
      );

  final int shareId;
  final String shareName;
  final String path;
  final String name;
  final bool isDir;
  final int size;
  final String modifiedAt;
  final String createdAt;

  /// The folder this item sits in ('' for the share root).
  String get parentPath {
    final slash = path.lastIndexOf('/');
    return slash < 0 ? '' : path.substring(0, slash);
  }
}

class Tag {
  const Tag(
      {required this.id,
      required this.name,
      required this.color,
      required this.count});

  factory Tag.fromJson(Map<String, dynamic> json) => Tag(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        color: json['color'] as String? ?? 'cobalt',
        count: (json['count'] as num?)?.toInt() ?? 0,
      );

  final int id;
  final String name;
  final String color;
  final int count;

  Tag withCount(int value) =>
      Tag(id: id, name: name, color: color, count: value);
}

class ItemTag {
  const ItemTag({required this.id, required this.name, required this.color});

  factory ItemTag.fromJson(Map<String, dynamic> json) => ItemTag(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        color: json['color'] as String? ?? 'cobalt',
      );

  final int id;
  final String name;
  final String color;
}

class FolderMeta {
  const FolderMeta({required this.favorites, required this.itemTags});

  factory FolderMeta.fromJson(Map<String, dynamic> json) => FolderMeta(
        favorites: ((json['favorites'] as List<dynamic>?) ?? const [])
            .map((e) => e as String)
            .toSet(),
        itemTags: {
          for (final e
              in ((json['item_tags'] as Map<String, dynamic>?) ?? const {})
                  .entries)
            e.key: (e.value as List<dynamic>)
                .map((t) => ItemTag.fromJson(t as Map<String, dynamic>))
                .toList(),
        },
      );

  final Set<String> favorites;
  final Map<String, List<ItemTag>> itemTags;
}

class TagItems {
  const TagItems({required this.tag, required this.items});

  factory TagItems.fromJson(Map<String, dynamic> json) => TagItems(
        tag: Tag.fromJson(json['tag'] as Map<String, dynamic>),
        items: (json['items'] as List<dynamic>)
            .map((e) => FavoriteItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final Tag tag;
  final List<FavoriteItem> items;
}

class ShareLink {
  const ShareLink({
    required this.token,
    required this.shareId,
    required this.shareName,
    required this.path,
    required this.mode,
    required this.hasPassword,
    required this.expiresAt,
    required this.downloads,
    required this.createdAt,
  });

  factory ShareLink.fromJson(Map<String, dynamic> json) => ShareLink(
        token: json['token'] as String,
        shareId: (json['share_id'] as num).toInt(),
        shareName: json['share_name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        mode: json['mode'] as String? ?? 'download',
        hasPassword: json['has_password'] as bool? ?? false,
        expiresAt: json['expires_at'] as String?,
        downloads: (json['downloads'] as num?)?.toInt() ?? 0,
        createdAt: json['created_at'] as String? ?? '',
      );

  final String token;
  final int shareId;
  final String shareName;
  final String path;
  final String mode;
  final bool hasPassword;
  final String? expiresAt;
  final int downloads;
  final String createdAt;

  bool get isUpload => mode == 'upload';

  String get target => path.isEmpty ? '$shareName/(root)' : '$shareName/$path';
}

class UserAccount {
  const UserAccount({
    required this.id,
    required this.username,
    required this.role,
    required this.createdAt,
  });

  factory UserAccount.fromJson(Map<String, dynamic> json) => UserAccount(
        id: (json['id'] as num).toInt(),
        username: json['username'] as String,
        role: json['role'] as String? ?? 'member',
        createdAt: json['created_at'] as String? ?? '',
      );

  final int id;
  final String username;
  final String role;
  final String createdAt;
}

class ActivityEvent {
  const ActivityEvent({
    required this.id,
    required this.actor,
    required this.action,
    required this.target,
    required this.detail,
    required this.createdAt,
  });

  factory ActivityEvent.fromJson(Map<String, dynamic> json) => ActivityEvent(
        id: (json['id'] as num).toInt(),
        actor: json['actor'] as String? ?? '',
        action: json['action'] as String? ?? '',
        target: json['target'] as String? ?? '',
        detail: json['detail'] as String? ?? '',
        createdAt: json['created_at'] as String? ?? '',
      );

  final int id;
  final String actor;
  final String action;
  final String target;
  final String detail;
  final String createdAt;
}

class Album {
  const Album(
      {required this.id,
      required this.name,
      required this.description,
      required this.count,
      required this.createdAt});

  factory Album.fromJson(Map<String, dynamic> json) => Album(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        description: json['description'] as String? ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
        createdAt: json['created_at'] as String? ?? '',
      );

  final int id;
  final String name;
  final String description;
  final int count;
  final String createdAt;

  Album withCount(int value) => Album(
      id: id,
      name: name,
      description: description,
      count: value,
      createdAt: createdAt);
}

class AlbumItem {
  const AlbumItem(
      {required this.shareId,
      required this.shareName,
      required this.path,
      required this.name,
      required this.addedAt});

  factory AlbumItem.fromJson(Map<String, dynamic> json) => AlbumItem(
        shareId: (json['share_id'] as num).toInt(),
        shareName: json['share_name'] as String? ?? '',
        path: json['path'] as String,
        name: json['name'] as String? ?? '',
        addedAt: json['added_at'] as String? ?? '',
      );

  final int shareId;
  final String shareName;
  final String path;
  final String name;
  final String addedAt;
}

class Playlist {
  const Playlist(
      {required this.id,
      required this.name,
      required this.count,
      required this.createdAt});

  factory Playlist.fromJson(Map<String, dynamic> json) => Playlist(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String,
        count: (json['count'] as num?)?.toInt() ?? 0,
        createdAt: json['created_at'] as String? ?? '',
      );

  final int id;
  final String name;
  final int count;
  final String createdAt;

  Playlist withCount(int value) =>
      Playlist(id: id, name: name, count: value, createdAt: createdAt);
}

class PlaylistItem {
  const PlaylistItem({
    required this.id,
    required this.shareId,
    required this.shareName,
    required this.path,
    required this.name,
    required this.position,
  });

  factory PlaylistItem.fromJson(Map<String, dynamic> json) => PlaylistItem(
        id: (json['id'] as num).toInt(),
        shareId: (json['share_id'] as num).toInt(),
        shareName: json['share_name'] as String? ?? '',
        path: json['path'] as String,
        name: json['name'] as String? ?? '',
        position: (json['position'] as num?)?.toInt() ?? 0,
      );

  final int id;
  final int shareId;
  final String shareName;
  final String path;
  final String name;
  final int position;
}

class TextPreview {
  const TextPreview(
      {required this.name,
      required this.path,
      required this.size,
      required this.truncated,
      required this.content});

  factory TextPreview.fromJson(Map<String, dynamic> json) => TextPreview(
        name: json['name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        truncated: json['truncated'] as bool? ?? false,
        content: json['content'] as String? ?? '',
      );

  final String name;
  final String path;
  final int size;
  final bool truncated;
  final String content;
}

class ConnectUrl {
  const ConnectUrl(
      {required this.label, required this.kind, required this.url});

  factory ConnectUrl.fromJson(Map<String, dynamic> json) => ConnectUrl(
        label: json['label'] as String? ?? '',
        kind: json['kind'] as String? ?? '',
        url: json['url'] as String? ?? '',
      );

  final String label;
  final String kind;
  final String url;
}

class TailscaleInfo {
  const TailscaleInfo({required this.installed, this.ip, this.url});

  factory TailscaleInfo.fromJson(Map<String, dynamic> json) => TailscaleInfo(
        installed: json['installed'] as bool? ?? false,
        ip: json['ip'] as String?,
        url: json['url'] as String?,
      );

  final bool installed;
  final String? ip;
  final String? url;
}

class CloudflaredInfo {
  const CloudflaredInfo({this.installed = false});

  factory CloudflaredInfo.fromJson(Map<String, dynamic> json) =>
      CloudflaredInfo(installed: json['installed'] as bool? ?? false);

  final bool installed;
}

/// State of the one-click public link (a Cloudflare quick tunnel).
class TunnelState {
  const TunnelState({
    this.state = 'off',
    this.url,
    this.error,
    this.cloudflaredInstalled = false,
  });

  factory TunnelState.fromJson(Map<String, dynamic> json) => TunnelState(
        state: json['state'] as String? ?? 'off',
        url: json['url'] as String?,
        error: json['error'] as String?,
        cloudflaredInstalled: json['cloudflared_installed'] as bool? ?? false,
      );

  /// "off", "starting", "on" or "error".
  final String state;
  final String? url;
  final String? error;
  final bool cloudflaredInstalled;

  bool get isStarting => state == 'starting';
  bool get isError => state == 'error';
  bool get isOn => state == 'on' && (url?.isNotEmpty ?? false);
}

class ConnectInfo {
  const ConnectInfo({
    required this.primaryUrl,
    required this.port,
    required this.hostname,
    required this.mdns,
    this.lanIp,
    required this.tailscale,
    required this.shares,
    required this.urls,
    this.publicUrl,
    this.trustProxy = false,
    this.cloudflared = const CloudflaredInfo(),
    this.remoteWarnings = const [],
    this.tunnel,
  });

  factory ConnectInfo.fromJson(Map<String, dynamic> json) => ConnectInfo(
        primaryUrl: json['primary_url'] as String? ?? '',
        port: (json['port'] as num?)?.toInt() ?? 8787,
        hostname: json['hostname'] as String? ?? '',
        mdns: json['mdns'] as String? ?? '',
        lanIp: json['lan_ip'] as String?,
        tailscale: json['tailscale'] is Map<String, dynamic>
            ? TailscaleInfo.fromJson(json['tailscale'] as Map<String, dynamic>)
            : const TailscaleInfo(installed: false),
        shares: (json['shares'] as num?)?.toInt() ?? 0,
        urls: ((json['urls'] as List<dynamic>?) ?? const [])
            .map((e) => ConnectUrl.fromJson(e as Map<String, dynamic>))
            .toList(),
        // Remote-access fields are absent on older servers; default them.
        publicUrl: json['public_url'] as String?,
        trustProxy: json['trust_proxy'] as bool? ?? false,
        cloudflared: json['cloudflared'] is Map<String, dynamic>
            ? CloudflaredInfo.fromJson(
                json['cloudflared'] as Map<String, dynamic>)
            : const CloudflaredInfo(),
        remoteWarnings:
            ((json['remote_warnings'] as List<dynamic>?) ?? const [])
                .map((e) => e as String)
                .toList(),
        tunnel: json['tunnel'] is Map<String, dynamic>
            ? TunnelState.fromJson(json['tunnel'] as Map<String, dynamic>)
            : null,
      );

  final String primaryUrl;
  final int port;
  final String hostname;
  final String mdns;
  final String? lanIp;
  final TailscaleInfo tailscale;
  final int shares;
  final List<ConnectUrl> urls;
  final String? publicUrl;
  final bool trustProxy;
  final CloudflaredInfo cloudflared;
  final List<String> remoteWarnings;

  /// One-click public link state; null on servers that do not send it.
  final TunnelState? tunnel;
}

class SystemInfo {
  const SystemInfo({
    required this.version,
    required this.os,
    required this.arch,
    required this.dataDir,
    required this.dbBytes,
    required this.shares,
    required this.users,
    required this.indexedEntries,
    required this.trashItems,
  });

  factory SystemInfo.fromJson(Map<String, dynamic> json) => SystemInfo(
        version: json['version'] as String? ?? '',
        os: json['os'] as String? ?? '',
        arch: json['arch'] as String? ?? '',
        dataDir: json['data_dir'] as String? ?? '',
        dbBytes: (json['db_bytes'] as num?)?.toInt() ?? 0,
        shares: (json['shares'] as num?)?.toInt() ?? 0,
        users: (json['users'] as num?)?.toInt() ?? 0,
        indexedEntries: (json['indexed_entries'] as num?)?.toInt() ?? 0,
        trashItems: (json['trash_items'] as num?)?.toInt() ?? 0,
      );

  final String version;
  final String os;
  final String arch;
  final String dataDir;
  final int dbBytes;
  final int shares;
  final int users;
  final int indexedEntries;
  final int trashItems;
}

/// The server never returns a stored API key (only whether one exists), so there
/// is deliberately no key field here to display.
class AiSettings {
  const AiSettings({
    required this.provider,
    required this.model,
    required this.baseUrl,
    required this.hasApiKey,
    required this.allowedShareIds,
    required this.providers,
  });

  factory AiSettings.fromJson(Map<String, dynamic> json) => AiSettings(
        provider: json['provider'] as String? ?? 'openai',
        model: json['model'] as String? ?? '',
        baseUrl: json['base_url'] as String? ?? '',
        hasApiKey: json['has_api_key'] as bool? ?? false,
        allowedShareIds:
            ((json['allowed_share_ids'] as List<dynamic>?) ?? const [])
                .map((e) => (e as num).toInt())
                .toList(),
        providers: ((json['providers'] as List<dynamic>?) ?? const [])
            .map((e) => AiProviderOption.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  final String provider;
  final String model;
  final String baseUrl;
  final bool hasApiKey;
  final List<int> allowedShareIds;
  final List<AiProviderOption> providers;
}

class AiProviderOption {
  const AiProviderOption({
    required this.id,
    required this.label,
    required this.defaultModel,
  });

  factory AiProviderOption.fromJson(Map<String, dynamic> json) =>
      AiProviderOption(
        id: json['id'] as String? ?? '',
        label: json['label'] as String? ?? '',
        defaultModel: json['default_model'] as String? ?? '',
      );

  final String id;
  final String label;
  final String defaultModel;
}

class AiMatch {
  const AiMatch({
    required this.shareId,
    required this.shareName,
    required this.path,
    required this.name,
    required this.size,
    required this.kind,
    required this.isDir,
  });

  factory AiMatch.fromJson(Map<String, dynamic> json) => AiMatch(
        shareId: (json['share_id'] as num?)?.toInt() ?? 0,
        shareName: json['share_name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        name: json['name'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        kind: json['kind'] as String? ?? '',
        isDir: json['is_dir'] as bool? ?? false,
      );

  final int shareId;
  final String shareName;
  final String path;
  final String name;
  final int size;
  final String kind;
  final bool isDir;
}

/// One exact change the assistant proposes ("mkdir" | "rename" | "trash").
class AiProposedOp {
  const AiProposedOp({
    required this.op,
    required this.shareId,
    required this.path,
    this.to,
    this.reason = '',
  });

  factory AiProposedOp.fromJson(Map<String, dynamic> json) => AiProposedOp(
        op: json['op'] as String? ?? '',
        shareId: (json['share_id'] as num?)?.toInt() ?? 0,
        path: json['path'] as String? ?? '',
        to: json['to'] as String?,
        reason: json['reason'] as String? ?? '',
      );

  final String op;
  final int shareId;
  final String path;
  final String? to;
  final String reason;

  Map<String, dynamic> toJson() => {
        'op': op,
        'share_id': shareId,
        'path': path,
        if (to != null && to!.isNotEmpty) 'to': to,
        if (reason.isNotEmpty) 'reason': reason,
      };
}

class AiChatResponse {
  const AiChatResponse({
    required this.reply,
    required this.matches,
    required this.proposals,
    required this.provider,
  });

  factory AiChatResponse.fromJson(Map<String, dynamic> json) => AiChatResponse(
        reply: json['reply'] as String? ?? '',
        matches: ((json['matches'] as List<dynamic>?) ?? const [])
            .map((e) => AiMatch.fromJson(e as Map<String, dynamic>))
            .toList(),
        proposals: ((json['proposals'] as List<dynamic>?) ?? const [])
            .map((e) => AiProposedOp.fromJson(e as Map<String, dynamic>))
            .toList(),
        provider: json['provider'] as String? ?? '',
      );

  final String reply;
  final List<AiMatch> matches;
  final List<AiProposedOp> proposals;
  final String provider;
}

class AiExecutedOp {
  const AiExecutedOp({
    required this.op,
    required this.shareId,
    this.path,
    this.from,
    this.to,
  });

  factory AiExecutedOp.fromJson(Map<String, dynamic> json) => AiExecutedOp(
        op: json['op'] as String? ?? '',
        shareId: (json['share_id'] as num?)?.toInt() ?? 0,
        path: json['path'] as String?,
        from: json['from'] as String?,
        to: json['to'] as String?,
      );

  final String op;
  final int shareId;
  final String? path;
  final String? from;
  final String? to;
}

class AiBatchResult {
  const AiBatchResult({
    required this.id,
    required this.executed,
    required this.canUndo,
  });

  factory AiBatchResult.fromJson(Map<String, dynamic> json) => AiBatchResult(
        id: json['id'] as String? ?? '',
        executed: ((json['executed'] as List<dynamic>?) ?? const [])
            .map((e) => AiExecutedOp.fromJson(e as Map<String, dynamic>))
            .toList(),
        canUndo: json['can_undo'] as bool? ?? false,
      );

  final String id;
  final List<AiExecutedOp> executed;
  final bool canUndo;
}

class FileVersion {
  const FileVersion({
    required this.id,
    required this.shareId,
    required this.path,
    required this.size,
    required this.note,
    required this.createdAt,
  });

  factory FileVersion.fromJson(Map<String, dynamic> json) => FileVersion(
        id: json['id'] as String,
        shareId: (json['share_id'] as num).toInt(),
        path: json['path'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        note: json['note'] as String? ?? '',
        createdAt: json['created_at'] as String? ?? '',
      );

  final String id;
  final int shareId;
  final String path;
  final int size;
  final String note;
  final String createdAt;
}

class HealthAlert {
  const HealthAlert({
    required this.level,
    required this.kind,
    required this.title,
    required this.detail,
  });

  factory HealthAlert.fromJson(Map<String, dynamic> json) => HealthAlert(
        level: json['level'] as String? ?? 'info',
        kind: json['kind'] as String? ?? '',
        title: json['title'] as String? ?? '',
        detail: json['detail'] as String? ?? '',
      );

  final String level;
  final String kind;
  final String title;
  final String detail;
}

class HealthSummary {
  const HealthSummary({
    required this.disksTotal,
    required this.disksOnline,
    required this.sharesTotal,
    required this.sharesOnline,
    required this.trashItems,
    required this.trashBytes,
    required this.versionSnapshots,
  });

  factory HealthSummary.fromJson(Map<String, dynamic> json) => HealthSummary(
        disksTotal: (json['disks_total'] as num?)?.toInt() ?? 0,
        disksOnline: (json['disks_online'] as num?)?.toInt() ?? 0,
        sharesTotal: (json['shares_total'] as num?)?.toInt() ?? 0,
        sharesOnline: (json['shares_online'] as num?)?.toInt() ?? 0,
        trashItems: (json['trash_items'] as num?)?.toInt() ?? 0,
        trashBytes: (json['trash_bytes'] as num?)?.toInt() ?? 0,
        versionSnapshots: (json['version_snapshots'] as num?)?.toInt() ?? 0,
      );

  final int disksTotal;
  final int disksOnline;
  final int sharesTotal;
  final int sharesOnline;
  final int trashItems;
  final int trashBytes;
  final int versionSnapshots;
}

class HealthReport {
  const HealthReport({
    required this.status,
    required this.alerts,
    required this.summary,
  });

  factory HealthReport.fromJson(Map<String, dynamic> json) => HealthReport(
        status: json['status'] as String? ?? 'healthy',
        alerts: (json['alerts'] as List<dynamic>? ?? const [])
            .map((e) => HealthAlert.fromJson(e as Map<String, dynamic>))
            .toList(),
        summary: HealthSummary.fromJson(
            json['summary'] as Map<String, dynamic>? ?? const {}),
      );

  final String status;
  final List<HealthAlert> alerts;
  final HealthSummary summary;
}

/// One file or folder shown on the Space map.
class SpaceItem {
  const SpaceItem({
    required this.name,
    required this.path,
    required this.isDir,
    required this.size,
    required this.files,
    required this.category,
    required this.modifiedAt,
  });

  factory SpaceItem.fromJson(Map<String, dynamic> json) => SpaceItem(
        name: json['name'] as String,
        path: json['path'] as String,
        isDir: json['is_dir'] as bool? ?? false,
        size: (json['size'] as num?)?.toInt() ?? 0,
        files: (json['files'] as num?)?.toInt() ?? 1,
        category: json['category'] as String? ?? 'other',
        modifiedAt: json['modified_at'] as String? ?? '',
      );

  final String name;
  final String path;
  final bool isDir;
  final int size;

  /// Files inside a folder at any depth; 1 for a file.
  final int files;

  /// `image`, `video`, `audio`, `doc`, `sheet`, `archive`, `code` or `other` (anything else is read as `other`).
  final String category;
  final String modifiedAt;

  SpaceItem copyWith({int? size, int? files}) => SpaceItem(
        name: name,
        path: path,
        isDir: isDir,
        size: size ?? this.size,
        files: files ?? this.files,
        category: category,
        modifiedAt: modifiedAt,
      );
}

/// What the server folded away when a folder has more than 200 children.
class SpaceOther {
  const SpaceOther({this.items = 0, this.bytes = 0, this.files = 0});

  factory SpaceOther.fromJson(Map<String, dynamic>? json) => json == null
      ? const SpaceOther()
      : SpaceOther(
          items: (json['items'] as num?)?.toInt() ?? 0,
          bytes: (json['bytes'] as num?)?.toInt() ?? 0,
          files: (json['files'] as num?)?.toInt() ?? 0,
        );

  final int items;
  final int bytes;
  final int files;
}

/// One folder of a share: what is inside it and how big each part is
/// (`GET /housekeeping/space`).
class SpaceFolder {
  const SpaceFolder({
    required this.shareId,
    required this.shareName,
    required this.path,
    required this.parent,
    required this.totalBytes,
    required this.totalFiles,
    required this.items,
    required this.truncated,
    required this.other,
    required this.readOnly,
    required this.online,
    required this.indexed,
    required this.scannedAt,
  });

  factory SpaceFolder.fromJson(Map<String, dynamic> json) => SpaceFolder(
        shareId: (json['share_id'] as num).toInt(),
        shareName: json['share_name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        parent: json['parent'] as String?,
        totalBytes: (json['total_bytes'] as num?)?.toInt() ?? 0,
        totalFiles: (json['total_files'] as num?)?.toInt() ?? 0,
        items: (json['items'] as List<dynamic>? ?? const [])
            .map((e) => SpaceItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        truncated: json['truncated'] as bool? ?? false,
        other:
            SpaceOther.fromJson(json['other'] as Map<String, dynamic>?),
        readOnly: json['read_only'] as bool? ?? false,
        online: json['online'] as bool? ?? true,
        indexed: json['indexed'] as bool? ?? true,
        scannedAt: json['scanned_at'] as String?,
      );

  final int shareId;
  final String shareName;
  final String path;

  /// Null at the share root, `""` for a top-level folder, otherwise the folder above.
  final String? parent;
  final int totalBytes;
  final int totalFiles;
  final List<SpaceItem> items;
  final bool truncated;
  final SpaceOther other;
  final bool readOnly;
  final bool online;

  /// False while the share has never been scanned.
  final bool indexed;
  final String? scannedAt;

  SpaceFolder copyWith({
    List<SpaceItem>? items,
    SpaceOther? other,
    bool? truncated,
    int? totalBytes,
    int? totalFiles,
  }) =>
      SpaceFolder(
        shareId: shareId,
        shareName: shareName,
        path: path,
        parent: parent,
        totalBytes: totalBytes ?? this.totalBytes,
        totalFiles: totalFiles ?? this.totalFiles,
        items: items ?? this.items,
        truncated: truncated ?? this.truncated,
        other: other ?? this.other,
        readOnly: readOnly,
        online: online,
        indexed: indexed,
        scannedAt: scannedAt,
      );
}
