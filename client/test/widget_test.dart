import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hearth/main.dart';
import 'package:hearth/services/app_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows login when no server URL is saved', (WidgetTester tester) async {
    // The sign-in screen runs a looping float animation; with animations
    // disabled by the platform it stops, so pumpAndSettle can finish.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    SharedPreferences.setMockInitialValues({});
    final preferences = await AppPreferences.load();

    await tester.pumpWidget(HearthApp(preferences: preferences));
    await tester.pumpAndSettle();

    expect(find.text('Hearth'), findsOneWidget);
  });
}