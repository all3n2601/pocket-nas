import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/home_screen.dart';

import 'support/fakes.dart';

Future<void> pumpHome(WidgetTester tester, double width, {bool extras = true}) async {
  desktopSize(tester, width, 900);
  reduceMotion(tester);
  final h = Harness({
    'GET /api/v1/disks': json([disk('A', 1000, 500), disk('B', 1000, 500), disk('C', 1000, 500)]),
  });
  await tester.pumpWidget(app(HomeScreen(
    api: h.api,
    username: 'ada',
    onOpenFiles: () {},
    onOpenBackup: () {},
    onOpenSearch: extras ? () {} : null,
    onOpenTrash: extras ? () {} : null,
  )));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a phone keeps two quick actions side by side', (tester) async {
    phoneSize(tester);
    reduceMotion(tester);
    final h = Harness({'GET /api/v1/disks': json([disk('A', 1000, 500)])});
    await tester.pumpWidget(app(HomeScreen(
      api: h.api,
      username: 'ada',
      onOpenFiles: () {},
      onOpenBackup: () {},
      onOpenSearch: () {},
      onOpenTrash: () {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('Files'), findsOneWidget);
    expect(find.text('Backup'), findsOneWidget);
    expect(find.text('Search'), findsNothing);
    expect(find.text('Trash'), findsNothing);
  });

  testWidgets('a wide window shows a grid of quick actions and three disks across', (tester) async {
    await pumpHome(tester, 1200);
    for (final t in ['Files', 'Backup', 'Search', 'Trash']) {
      expect(find.text(t), findsOneWidget);
    }
    expect(tester.getTopLeft(find.text('Files')).dy, tester.getTopLeft(find.text('Search')).dy, reason: 'one row of four');
    final tops = {for (final n in ['A', 'B', 'C']) tester.getTopLeft(find.text(n)).dy};
    expect(tops, hasLength(1), reason: 'three storage cards in one row');
  });
}
