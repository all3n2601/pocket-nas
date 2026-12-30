import 'dart:io';

import 'package:path/path.dart' as p;

/// One file to send, with the folder it goes into, relative to the folder being uploaded to.
/// [remoteDir] uses `/` and is empty for the top level.
class UploadItem {
  const UploadItem({
    required this.localPath,
    required this.name,
    this.remoteDir = '',
  });

  final String localPath;
  final String name;
  final String remoteDir;
}

/// Everything an upload will do: the folders to create first, then the files to send.
class UploadPlan {
  const UploadPlan({required this.folders, required this.files});

  /// Folders to create, parents before children, relative to the folder being uploaded to.
  final List<String> folders;
  final List<UploadItem> files;

  bool get isEmpty => files.isEmpty && folders.isEmpty;
}

/// Names the operating system makes by itself. They are never worth uploading.
const _skippedNames = {'.DS_Store', 'Thumbs.db', 'desktop.ini'};

/// Turns what a person picked or dropped (files and folders) into a plan. A folder is kept as a
/// folder: its name and everything inside it, to any depth, is recreated on the server.
Future<UploadPlan> planUpload(List<String> paths) async {
  final folders = <String>{};
  final files = <UploadItem>[];
  for (final path in paths) {
    final type = FileSystemEntity.typeSync(path, followLinks: true);
    if (type == FileSystemEntityType.directory) {
      final root = p.basename(path);
      folders.add(root);
      await for (final entity
          in Directory(path).list(recursive: true, followLinks: false)) {
        final name = p.basename(entity.path);
        if (_skippedNames.contains(name)) {
          continue;
        }
        final relative = p.split(p.relative(entity.path, from: path));
        if (entity is Directory) {
          folders.add([root, ...relative].join('/'));
        } else if (entity is File) {
          files.add(UploadItem(
            localPath: entity.path,
            name: name,
            remoteDir: [root, ...relative.take(relative.length - 1)].join('/'),
          ));
        }
      }
    } else if (type == FileSystemEntityType.file) {
      final name = p.basename(path);
      if (!_skippedNames.contains(name)) {
        files.add(UploadItem(localPath: path, name: name));
      }
    }
  }
  final ordered = folders.toList()
    ..sort((a, b) {
      final depth = '/'.allMatches(a).length - '/'.allMatches(b).length;
      return depth != 0 ? depth : a.compareTo(b);
    });
  return UploadPlan(folders: ordered, files: files);
}

/// Joins a folder of the share and a relative folder with `/`, leaving out empty parts.
String joinRemote(String base, String relative) {
  if (base.isEmpty) return relative;
  if (relative.isEmpty) return base;
  return '$base/$relative';
}
