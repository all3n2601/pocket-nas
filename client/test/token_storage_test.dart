import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/services/token_storage.dart';

void main() {
  test(
      'the default storage avoids the data-protection keychain, which needs a signing team',
      () {
    // An unsigned or ad-hoc signed macOS build fails with -34018 (missing entitlement) otherwise.
    final storage = TokenStorage.defaultStorage();
    expect(storage.mOptions.toMap()['useDataProtectionKeyChain'], 'false');
  });

  group('legacy keys', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const storage = FlutterSecureStorage();

    test('a Hearth-era token is migrated and the old entry is removed',
        () async {
      FlutterSecureStorage.setMockInitialValues(
          {'hearth_bearer_token': 'old-hearth'});
      final tokens = TokenStorage(storage: storage);
      expect(await tokens.read(), 'old-hearth');
      expect(await storage.read(key: 'pocket_nas_bearer_token'), 'old-hearth');
      expect(await storage.read(key: 'hearth_bearer_token'), isNull);
    });

    test('the newest legacy key wins and every legacy key is cleared',
        () async {
      FlutterSecureStorage.setMockInitialValues(
          {'hearth_bearer_token': 'h', 'nas_bearer_token': 'n'});
      final tokens = TokenStorage(storage: storage);
      expect(await tokens.read(), 'h');
      expect(await storage.read(key: 'nas_bearer_token'), isNull);
      expect(await storage.read(key: 'hearth_bearer_token'), isNull);
    });

    test('delete removes the current and every legacy key', () async {
      FlutterSecureStorage.setMockInitialValues({
        'pocket_nas_bearer_token': 'p',
        'hearth_bearer_token': 'h',
        'nas_bearer_token': 'n',
      });
      await TokenStorage(storage: storage).delete();
      for (final key in [
        'pocket_nas_bearer_token',
        'hearth_bearer_token',
        'nas_bearer_token'
      ]) {
        expect(await storage.read(key: key), isNull, reason: key);
      }
    });
  });
}
