import '../models/models.dart';
import '../photo/photo_roll_scanner.dart';
import '../services/app_preferences.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../services/network_policy.dart';
import 'ios_background_session.dart';

class BackupProgress {
  const BackupProgress({
    required this.completed,
    required this.total,
    this.currentFilename,
    this.lastError,
    this.finished = false,
    this.blockedMessage,
  });

  final int completed;
  final int total;
  final String? currentFilename;
  final String? lastError;
  final bool finished;
  final String? blockedMessage;
}

typedef BackupProgressCallback = void Function(BackupProgress progress);

class BackupRunner {
  BackupRunner({
    required this.api,
    required this.preferences,
    IosBackupBackgroundSession? iosBackground,
  }) : _iosBackground = iosBackground ?? IosBackupBackgroundSession();

  final PocketNasApi api;
  final AppPreferences preferences;
  final IosBackupBackgroundSession _iosBackground;

  Future<BackupProgress> run({BackupProgressCallback? onProgress}) async {
    void emit(BackupProgress p) => onProgress?.call(p);

    if (!photoRollSupported) {
      const blocked = BackupProgress(
        completed: 0,
        total: 0,
        finished: true,
        blockedMessage: 'Camera roll is not available on this desktop.',
      );
      emit(blocked);
      return blocked;
    }

    final network = await evaluateUploadNetwork(
      wifiOnly: preferences.wifiOnly,
    );
    if (network == UploadNetworkDecision.blockedMobile) {
      const blocked = BackupProgress(
        completed: 0,
        total: 0,
        finished: true,
        blockedMessage: 'Wi‑Fi only is on. Connect to Wi‑Fi or Ethernet.',
      );
      emit(blocked);
      return blocked;
    }
    if (network == UploadNetworkDecision.blockedUnknown) {
      const blocked = BackupProgress(
        completed: 0,
        total: 0,
        finished: true,
        blockedMessage:
            'Network type could not be determined. Backup did not start.',
      );
      emit(blocked);
      return blocked;
    }

    _iosBackground.recordBackgroundHandoffUnavailable();

    final permission = await requestPhotoPermission();
    if (!permission.granted) {
      final blocked = BackupProgress(
        completed: 0,
        total: 0,
        finished: true,
        blockedMessage: permission.message ?? 'Photo permission denied.',
      );
      emit(blocked);
      return blocked;
    }

    final assets = await scanCameraRoll();
    final deviceId = await preferences.getOrCreateDeviceId();
    final deviceName = preferences.deviceName;

    final missingIds = <String>{};
    for (var i = 0; i < assets.length; i += 100) {
      final end = (i + 100 < assets.length) ? i + 100 : assets.length;
      final batch = assets.sublist(i, end);
      final items = batch
          .map(
            (a) => BackupCheckItem(
              assetId: a.assetId,
              filename: a.filename,
              size: a.size,
              takenAt: a.takenAt,
            ),
          )
          .toList();
      try {
        final missing = await api.backupCheck(
          deviceId: deviceId,
          deviceName: deviceName,
          items: items,
        );
        missingIds.addAll(missing);
      } on PocketNasApiException catch (e) {
        final err = BackupProgress(
          completed: 0,
          total: assets.length,
          finished: true,
          lastError: e.message,
        );
        emit(err);
        return err;
      }
    }

    final toUpload =
        assets.where((a) => missingIds.contains(a.assetId)).toList();
    var completed = 0;
    String? lastError;

    for (final asset in toUpload) {
      emit(
        BackupProgress(
          completed: completed,
          total: toUpload.length,
          currentFilename: asset.filename,
        ),
      );
      try {
        await api.backupUpload(
          assetId: asset.assetId,
          deviceId: deviceId,
          deviceName: deviceName,
          filename: asset.filename,
          takenAt: asset.takenAt,
          filePath: asset.filePath,
        );
        completed++;
      } on PocketNasApiException catch (e) {
        lastError = e.message;
      }
      emit(
        BackupProgress(
          completed: completed,
          total: toUpload.length,
          currentFilename: asset.filename,
          lastError: lastError,
        ),
      );
    }

    final done = BackupProgress(
      completed: completed,
      total: toUpload.length,
      finished: true,
      lastError: lastError,
    );
    emit(done);
    return done;
  }
}