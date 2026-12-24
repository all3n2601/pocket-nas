import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../services/app_preferences.dart';
import '../services/pocket_nas_api.dart';
import '../services/token_storage.dart';
import 'backup_runner.dart';

const pocketNasBackupTaskName = 'pocketNasBackupPeriodic';

@pragma('vm:entry-point')
void pocketNasBackupCallbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    if (!Platform.isAndroid) {
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    final appPrefs = AppPreferences(prefs);
    final baseUrl = appPrefs.serverUrl;
    if (baseUrl == null || baseUrl.isEmpty) {
      return false;
    }
    final storage = TokenStorage();
    final token = await storage.read();
    if (token == null || token.isEmpty) {
      return false;
    }
    final api = PocketNasApi(baseUrl: baseUrl, token: token, tokenStorage: storage);
    final runner = BackupRunner(api: api, preferences: appPrefs);
    final result = await runner.run();
    return result.blockedMessage == null && result.lastError == null;
  });
}

Future<void> initAndroidBackgroundBackup() async {
  if (!Platform.isAndroid) {
    return;
  }
  final prefs = await AppPreferences.load();
  final wifiOnly = prefs.wifiOnly;
  await Workmanager().initialize(pocketNasBackupCallbackDispatcher);
  await Workmanager().registerPeriodicTask(
    'pocket-nas-backup-periodic',
    pocketNasBackupTaskName,
    frequency: const Duration(hours: 6),
    constraints: Constraints(
      networkType:
          wifiOnly ? NetworkType.unmetered : NetworkType.connected,
    ),
  );
}

Future<void> refreshAndroidBackgroundConstraints(bool wifiOnly) async {
  if (!Platform.isAndroid) {
    return;
  }
  await Workmanager().cancelByUniqueName('pocket-nas-backup-periodic');
  await Workmanager().registerPeriodicTask(
    'pocket-nas-backup-periodic',
    pocketNasBackupTaskName,
    frequency: const Duration(hours: 6),
    constraints: Constraints(
      networkType:
          wifiOnly ? NetworkType.unmetered : NetworkType.connected,
    ),
  );
}