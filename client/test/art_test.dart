
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/theme/pocket_nas_theme.dart';
import 'package:pocket_nas/widgets/backup_ring.dart';
import 'package:pocket_nas/widgets/empty_state.dart';
import 'package:pocket_nas/widgets/pocket_nas_art.dart';

Widget host(Widget child, {bool reduced = false, bool dark = false}) {
  return MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: PocketNasScope(
      palette: dark ? PocketNasPalette.night : PocketNasPalette.light,
      child: MaterialApp(
        theme: buildPocketNasTheme(dark: dark),
        home: Scaffold(body: Center(child: child)),
      ),
    ),
  );
}

void main() {
  group('ringPercent', () {
    test('computes and clamps', () {
      expect(ringPercent(50, 100), 50);
      expect(ringPercent(0, 0), 0);
      expect(ringPercent(150, 100), 100);
      expect(ringPercent(-1, 100), 0);
      expect(ringPercent(double.nan, 100), 0);
      expect(ringPercent(5, double.infinity), 0);
    });
  });

  group('StorageRing', () {
    testWidgets('shows percent and a semantic label after animating', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(const StorageRing(used: 50, total: 100, label: 'D:')));
      await tester.pumpAndSettle();
      expect(find.text('50%'), findsOneWidget);
      expect(find.bySemanticsLabel('D:: 50% used'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('shows its value on the first frame when animations are disabled', (tester) async {
      await tester.pumpWidget(host(const StorageRing(used: 50, total: 100, label: 'D:'), reduced: true));
      expect(find.text('50%'), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('a zero-byte disk reads 0% without throwing', (tester) async {
      await tester.pumpWidget(host(const StorageRing(used: 3, total: 0, label: 'Odd')));
      await tester.pumpAndSettle();
      expect(find.text('0%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an overfull disk is clamped to 100%', (tester) async {
      await tester.pumpWidget(host(const StorageRing(used: 500, total: 100, label: 'Big')));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
    });
  });

  group('BackupRing', () {
    testWidgets('exposes determinate progress', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(const BackupRing(value: 0.4), reduced: true));
      expect(tester.getSemantics(find.byType(BackupRing)).value, '40%');
      handle.dispose();
    });

    testWidgets('clamps out-of-range values', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(const BackupRing(value: 3), reduced: true));
      expect(tester.getSemantics(find.byType(BackupRing)).value, '100%');
      handle.dispose();
    });

    testWidgets('indeterminate spins unless animations are disabled', (tester) async {
      await tester.pumpWidget(host(const BackupRing(value: null)));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpWidget(host(const BackupRing(value: null), reduced: true));
      await tester.pump(const Duration(seconds: 1)); // let the theme cross-fade finish
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('renders its centre child', (tester) async {
      await tester.pumpWidget(host(const BackupRing(value: 0.5, child: Text('half')), reduced: true));
      expect(find.text('half'), findsOneWidget);
    });
  });

  group('EmptyState', () {
    for (final kind in EmptyKind.values) {
      testWidgets('$kind shows its message', (tester) async {
        await tester.pumpWidget(host(EmptyState(kind: kind, message: 'Nothing here'), reduced: true));
        expect(find.text('Nothing here'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('floats a few times and then rests', (tester) async {
      await tester.pumpWidget(host(const EmptyState(kind: EmptyKind.folder, message: 'x')));
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 30));
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('PocketNasMark', () {
    testWidgets('flickers while animated', (tester) async {
      await tester.pumpWidget(host(const PocketNasMark(animated: true)));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('is still when animations are disabled or not requested', (tester) async {
      await tester.pumpWidget(host(const PocketNasMark(animated: true), reduced: true));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(host(const PocketNasMark()));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}
