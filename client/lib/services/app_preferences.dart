import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

abstract final class PrefsKeys {
  static const serverUrl = 'server_url';
  static const wifiOnly = 'wifi_only';
  static const deviceId = 'device_id';
  static const deviceName = 'device_name';
  static const darkMode = 'dark_mode';
  static const showIntro = 'show_intro';
}

class AppPreferences {
  AppPreferences(this._prefs);

  final SharedPreferences _prefs;

  static Future<AppPreferences> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppPreferences(prefs);
  }

  String? get serverUrl => _prefs.getString(PrefsKeys.serverUrl);

  Future<void> setServerUrl(String url) =>
      _prefs.setString(PrefsKeys.serverUrl, url);

  bool get darkMode => _prefs.getBool(PrefsKeys.darkMode) ?? false;

  Future<void> setDarkMode(bool value) => _prefs.setBool(PrefsKeys.darkMode, value);

  /// Whether the launch intro animation plays. On unless turned off.
  bool get showIntro => _prefs.getBool(PrefsKeys.showIntro) ?? true;

  Future<void> setShowIntro(bool value) => _prefs.setBool(PrefsKeys.showIntro, value);

  bool get wifiOnly => _prefs.getBool(PrefsKeys.wifiOnly) ?? true;

  Future<void> setWifiOnly(bool value) =>
      _prefs.setBool(PrefsKeys.wifiOnly, value);

  Future<String> getOrCreateDeviceId() async {
    final existing = _prefs.getString(PrefsKeys.deviceId);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    const uuid = Uuid();
    final id = uuid.v4();
    await _prefs.setString(PrefsKeys.deviceId, id);
    return id;
  }

  String get deviceName => _prefs.getString(PrefsKeys.deviceName) ?? 'Phone';

  Future<void> setDeviceName(String name) =>
      _prefs.setString(PrefsKeys.deviceName, name);
}