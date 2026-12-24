import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/services/token_storage.dart';

void main() {
  test('the default storage avoids the data-protection keychain, which needs a signing team', () {
    // An unsigned or ad-hoc signed macOS build fails with -34018 (missing entitlement) otherwise.
    final storage = TokenStorage.defaultStorage();
    expect(storage.mOptions.toMap()['useDataProtectionKeyChain'], 'false');
  });
}
