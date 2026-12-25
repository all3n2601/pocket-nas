import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/services/app_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the intro animation is on by default', () async {
    SharedPreferences.setMockInitialValues({});
    expect((await AppPreferences.load()).showIntro, isTrue);
  });

  test('turning the intro off persists across loads, and back on', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await AppPreferences.load();
    await prefs.setShowIntro(false);
    expect(prefs.showIntro, isFalse);
    expect((await AppPreferences.load()).showIntro, isFalse);
    await prefs.setShowIntro(true);
    expect((await AppPreferences.load()).showIntro, isTrue);
  });
}
