import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TokenStorage {
  TokenStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? defaultStorage();

  /// macOS: the default "data protection" keychain needs a keychain-access-groups entitlement,
  /// which only a signed build with a team has; without it every read and write fails with
  /// error -34018. The regular login keychain needs no entitlement and is still encrypted.
  static FlutterSecureStorage defaultStorage() => const FlutterSecureStorage(
      mOptions: MacOsOptions(useDataProtectionKeyChain: false));

  static const _key = 'pocket_nas_bearer_token';

  /// Keys used before the renames, newest first.
  static const _legacyKeys = ['hearth_bearer_token', 'nas_bearer_token'];

  final FlutterSecureStorage _storage;

  Future<String?> read() async {
    final token = await _storage.read(key: _key);
    if (token != null && token.isNotEmpty) {
      return token;
    }
    String? found;
    for (final key in _legacyKeys) {
      final value = await _storage.read(key: key);
      if (found == null && value != null && value.isNotEmpty) {
        found = value;
      }
    }
    if (found != null) {
      await _storage.write(key: _key, value: found);
      for (final key in _legacyKeys) {
        await _storage.delete(key: key);
      }
    }
    return found;
  }

  Future<void> write(String token) => _storage.write(key: _key, value: token);

  Future<void> delete() async {
    await _storage.delete(key: _key);
    for (final key in _legacyKeys) {
      await _storage.delete(key: key);
    }
  }
}
