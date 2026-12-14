import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hearth/main.dart';
import 'package:hearth/services/app_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows login when no server URL is saved', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await AppPreferences.load();

    await tester.pumpWidget(HearthApp(preferences: preferences));
    await tester.pumpAndSettle();

    expect(find.text('Hearth'), findsOneWidget);
  });
}