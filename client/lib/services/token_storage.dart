import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TokenStorage {
  TokenStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? defaultStorage();

  /// macOS: the default "data protection" keychain needs a keychain-access-groups entitlement,
  /// which only a signed build with a team has; without it every read and write fails with
  /// error -34018. The regular login keychain needs no entitlement and is still encrypted.
  static FlutterSecureStorage defaultStorage() =>
      const FlutterSecureStorage(mOptions: MacOsOptions(useDataProtectionKeyChain: false));

  static const _key = 'pocket_nas_bearer_token';
  static const _legacyKey = 'nas_bearer_token';

  final FlutterSecureStorage _storage;

  Future<String?> read() async {
    final token = await _storage.read(key: _key);
    if (token != null && token.isNotEmpty) {
      return token;
    }
    final legacy = await _storage.read(key: _legacyKey);
    if (legacy != null && legacy.isNotEmpty) {
      await _storage.write(key: _key, value: legacy);
      await _storage.delete(key: _legacyKey);
    }
    return legacy;
  }

  Future<void> write(String token) => _storage.write(key: _key, value: token);

  Future<void> delete() async {
    await _storage.delete(key: _key);
    await _storage.delete(key: _legacyKey);
  }
}