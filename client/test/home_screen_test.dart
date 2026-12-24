import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/home_screen.dart';
import 'package:pocket_nas/widgets/pocket_nas_art.dart';
import 'package:pocket_nas/widgets/motion.dart';

import 'support/fakes.dart';

Future<void> pumpHome(WidgetTester tester, Harness h, {VoidCallback? onFiles, VoidCallback? onBackup}) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(Scaffold(
    body: HomeScreen(api: h.api, username: 'ada', onOpenFiles: onFiles ?? () {}, onOpenBackup: onBackup ?? () {}),
  )));
}

void main() {
  test('greeting follows the hour', () {
    expect(greeting(0), 'Good morning');
    expect(greeting(11), 'Good morning');
    expect(greeting(12), 'Good afternoon');
    expect(greeting(17), 'Good afternoon');
    expect(greeting(18), 'Good evening');
    expect(greeting(23), 'Good evening');
  });

  testWidgets('shows one storage ring per disk', (tester) async {
    final h = Harness({
      'GET /api/v1/disks': json([disk('Main', 1000, 600), disk('Spare', 1000, 900, kind: 'external')]),
    });
    await pumpHome(tester, h);
    await tester.pumpAndSettle();
    expect(find.byType(StorageRing), findsNWidgets(2));
    expect(find.text('40%'), findsOneWidget);
    expect(find.text('10%'), findsOneWidget);
    expect(find.text('Main'), findsOneWidget);
  });

  testWidgets('a zero-byte disk reads 0% without errors', (tester) async {
    final h = Harness({'GET /api/v1/disks': json([disk('Odd', 0, 0)])});
    await pumpHome(tester, h);
    await tester.pumpAndSettle();
    expect(find.text('0%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows skeletons while loading and a message on failure', (tester) async {
    final h = Harness({'GET /api/v1/disks': json({'error': 'boom'}, 500)});
    await pumpHome(tester, h);
    expect(find.byType(Skeleton), findsWidgets);
    await tester.pumpAndSettle();
    expect(find.text('Could not load storage.'), findsOneWidget);
  });

  testWidgets('tiles open Files and Backup', (tester) async {
    final h = Harness({'GET /api/v1/disks': json(<Object>[])});
    var files = 0, backup = 0;
    await pumpHome(tester, h, onFiles: () => files++, onBackup: () => backup++);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files'));
    await tester.tap(find.text('Backup'));
    expect([files, backup], [1, 1]);
  });
}
