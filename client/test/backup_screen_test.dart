import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/backup/backup_runner.dart';
import 'package:pocket_nas/photo/photo_roll_scanner.dart';
import 'package:pocket_nas/screens/backup_screen.dart';
import 'package:pocket_nas/services/app_preferences.dart';
import 'package:pocket_nas/widgets/backup_ring.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

Future<void> pumpStatus(WidgetTester tester, {BackupProgress? progress, bool running = false}) async {
  phoneSize(tester);
  reduceMotion(tester);
  await tester.pumpWidget(app(Scaffold(body: BackupStatusCard(progress: progress, running: running))));
  await tester.pumpAndSettle();
}

String? ringValue(WidgetTester tester) => tester.getSemantics(find.byType(BackupRing)).value;

void main() {
  testWidgets('idle: invites the first run', (tester) async {
    await pumpStatus(tester);
    expect(find.text('Ready when you are.'), findsOneWidget);
    expect(find.byType(BackupRing), findsOneWidget);
  });

  testWidgets('running without numbers yet is indeterminate', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpStatus(tester, running: true);
    expect(ringValue(tester), 'In progress');
    expect(find.text('Preparing…'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('running shows counts, file name and ring progress', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpStatus(
      tester,
      running: true,
      progress: const BackupProgress(completed: 3, total: 10, currentFilename: 'IMG_0001.HEIC'),
    );
    expect(find.text('3 of 10 uploaded'), findsOneWidget);
    expect(find.text('IMG_0001.HEIC'), findsOneWidget);
    expect(ringValue(tester), '30%');
    handle.dispose();
  });

  testWidgets('finished with nothing new says so', (tester) async {
    await pumpStatus(tester, progress: const BackupProgress(completed: 0, total: 0, finished: true));
    expect(find.text('Everything is already backed up.'), findsOneWidget);
  });

  testWidgets('finished run fills the ring', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpStatus(tester, progress: const BackupProgress(completed: 10, total: 10, finished: true));
    expect(find.text('10 of 10 uploaded'), findsOneWidget);
    expect(ringValue(tester), '100%');
    handle.dispose();
  });

  testWidgets('a blocked run explains why', (tester) async {
    await pumpStatus(
      tester,
      progress: const BackupProgress(completed: 0, total: 0, finished: true, blockedMessage: 'Connect to Wi-Fi to back up.'),
    );
    expect(find.text('Connect to Wi-Fi to back up.'), findsOneWidget);
  });

  testWidgets('the last error is shown', (tester) async {
    await pumpStatus(
      tester,
      progress: const BackupProgress(completed: 2, total: 5, lastError: 'disk full'),
    );
    expect(find.text('Last error: disk full'), findsOneWidget);
  });

  testWidgets('the screen has the run button, the Wi-Fi switch and the device name', (tester) async {
    // The screen is a lazy ListView. At 800 px the run button sits at the edge of the
    // build extent and is only built on some hosts (it failed on Linux CI), so use a
    // viewport tall enough to build every row everywhere.
    phoneSize(tester, height: 1400);
    // The controls are only enabled where a camera roll exists (not on a Linux CI host).
    photoRollSupportedOverride = true;
    addTearDown(() => photoRollSupportedOverride = null);
    reduceMotion(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await AppPreferences.load();
    final h = Harness({});
    await tester.pumpWidget(app(Scaffold(body: BackupScreen(api: h.api, preferences: prefs))));
    await tester.pumpAndSettle();
    // Off-stage matches count: on a desktop without a camera roll an extra paragraph pushes the
    // button below the phone-sized viewport, where the lazy list has not built it.
    expect(find.text('Run backup now', skipOffstage: false), findsOneWidget);
    expect(find.text('Wi‑Fi only'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Device name'), findsOneWidget);
    expect(prefs.wifiOnly, isTrue);
    // Without a camera roll (Linux desktop) the switch is disabled by design.
    if (!photoRollSupported) return;
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(prefs.wifiOnly, isFalse);
  });
}
