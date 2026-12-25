import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pocket_nas/main.dart';
import 'package:pocket_nas/services/app_preferences.dart';
import 'package:pocket_nas/widgets/intro_splash.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows login when no server URL is saved', (WidgetTester tester) async {
    // The sign-in screen runs a looping float animation; with animations
    // disabled by the platform it stops, so pumpAndSettle can finish.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    SharedPreferences.setMockInitialValues({});
    final preferences = await AppPreferences.load();

    await tester.pumpWidget(PocketNasApp(preferences: preferences, playIntro: false));
    await tester.pumpAndSettle();

    expect(find.text('Pocket NAS'), findsOneWidget);
  });

  Future<AppPreferences> prefsWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return AppPreferences.load();
  }

  testWidgets('the launch intro plays over the first screen once, then reveals it', (tester) async {
    final preferences = await prefsWith({});
    await tester.pumpWidget(PocketNasApp(preferences: preferences));
    await tester.pump();
    expect(find.byKey(IntroSplash.overlayKey), findsOneWidget);
    // The session check finished at once (no server saved) but the intro still plays out.
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.byKey(IntroSplash.overlayKey), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(IntroSplash.overlayKey), findsNothing);
    expect(find.text('Pocket NAS'), findsOneWidget);
  });

  testWidgets('the intro stays off when the setting is off', (tester) async {
    final preferences = await prefsWith({PrefsKeys.showIntro: false});
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(PocketNasApp(preferences: preferences));
    await tester.pump();
    expect(find.byKey(IntroSplash.overlayKey), findsNothing);
  });
}
