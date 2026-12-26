import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import '../models/models.dart';

/// Lets tests pretend to run on a platform that has a camera roll. Null in the app.
@visibleForTesting
bool? photoRollSupportedOverride;

bool get photoRollSupported {
  final override = photoRollSupportedOverride;
  if (override != null) {
    return override;
  }
  return Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
}

class PhotoPermissionResult {
  const PhotoPermissionResult({required this.granted, this.message});

  final bool granted;
  final String? message;
}

Future<PhotoPermissionResult> requestPhotoPermission() async {
  if (!photoRollSupported) {
    return const PhotoPermissionResult(
      granted: false,
      message: 'Camera roll is not available on this device.',
    );
  }
  final state = await PhotoManager.requestPermissionExtend();
  if (state.hasAccess) {
    return const PhotoPermissionResult(granted: true);
  }
  return const PhotoPermissionResult(
    granted: false,
    message:
        'Photo access is required to back up your camera roll to your Pocket NAS server. '
        'Enable it in system settings.',
  );
}

Future<List<ScannedAsset>> scanCameraRoll() async {
  if (!photoRollSupported) {
    return [];
  }
  final paths = await PhotoManager.getAssetPathList(
    type: RequestType.common,
    onlyAll: true,
  );
  if (paths.isEmpty) {
    return [];
  }
  final all = paths.first;
  final count = await all.assetCountAsync;
  if (count == 0) {
    return [];
  }
  final assets = await all.getAssetListRange(start: 0, end: count);
  final out = <ScannedAsset>[];
  for (final asset in assets) {
    final file = await asset.originFile;
    if (file == null) {
      continue;
    }
    final size = await file.length();
    final takenAt = formatTakenAtUtc(asset.createDateTime);
    out.add(
      ScannedAsset(
        assetId: asset.id,
        filename: _filenameFor(asset, file.path),
        size: size,
        takenAt: takenAt,
        filePath: file.path,
      ),
    );
  }
  return out;
}

String _filenameFor(AssetEntity asset, String fallbackPath) {
  final title = asset.title;
  if (title != null && title.trim().isNotEmpty) {
    return title.trim();
  }
  final segments = fallbackPath.split(Platform.pathSeparator);
  return segments.isNotEmpty ? segments.last : 'asset_${asset.id}';
}

String formatTakenAtUtc(DateTime dateTime) {
  final utc = dateTime.toUtc();
  final y = utc.year.toString().padLeft(4, '0');
  final m = utc.month.toString().padLeft(2, '0');
  final d = utc.day.toString().padLeft(2, '0');
  final h = utc.hour.toString().padLeft(2, '0');
  final min = utc.minute.toString().padLeft(2, '0');
  final s = utc.second.toString().padLeft(2, '0');
  return '$y-$m-${d}T$h:$min:${s}Z';
}