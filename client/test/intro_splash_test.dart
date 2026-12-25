import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/widgets/intro_splash.dart';

import 'support/fakes.dart';

class _Probe extends StatefulWidget {
  const _Probe();
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  int taps = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ElevatedButton(onPressed: () => setState(() => taps++), child: Text('home $taps')),
        ),
      );
}

final overlay = find.byKey(IntroSplash.overlayKey);

Widget host({bool ready = true, bool enabled = true, bool dark = false}) =>
    app(IntroSplash(ready: ready, enabled: enabled, child: const _Probe()), dark: dark);

/// The exit fade starts on the frame after the entrance ends, then runs 350 ms.
Future<void> finishExit(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 16));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('plays the intro over the child, then reveals the child', (tester) async {
    phoneSize(tester, height: 640);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(host());
    expect(overlay, findsOneWidget);
    expect(find.text('Your files, at home.'), findsOneWidget);
    expect(find.bySemanticsLabel('Pocket NAS'), findsOneWidget);
    // The screen underneath is hidden from screen readers while the intro covers it.
    expect(find.bySemanticsLabel('home 0'), findsNothing);
    // The child already exists underneath (the real app keeps booting there).
    expect(find.text('home 0', skipOffstage: false), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 900));
    expect(overlay, findsOneWidget);

    // Ready from the start: the intro still plays out, in about 1.8 s.
    await tester.pump(const Duration(milliseconds: 600));
    expect(overlay, findsOneWidget);
    await finishExit(tester);
    expect(overlay, findsNothing);
    expect(find.text('home 0'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('tap anywhere skips the intro without reaching the child', (tester) async {
    phoneSize(tester, height: 640);
    await tester.pumpWidget(host());
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byType(ElevatedButton, skipOffstage: false), warnIfMissed: false);
    await finishExit(tester);
    expect(overlay, findsNothing);
    expect(find.text('home 0'), findsOneWidget);
    // Now it is the child's again.
    await tester.tap(find.byType(ElevatedButton));
    await tester.pump();
    expect(find.text('home 1'), findsOneWidget);
  });

  testWidgets('turned off in settings: no intro at all', (tester) async {
    phoneSize(tester, height: 640);
    await tester.pumpWidget(host(enabled: false));
    expect(overlay, findsNothing);
    expect(find.text('home 0'), findsOneWidget);
  });

  testWidgets('reduced motion skips the intro and the state stays readable', (tester) async {
    phoneSize(tester, height: 640);
    reduceMotion(tester);
    await tester.pumpWidget(host());
    expect(overlay, findsNothing);
    expect(find.text('home 0'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(overlay, findsNothing);
  });

  testWidgets('a slow start holds the finished intro, then leaves quickly once ready', (tester) async {
    phoneSize(tester, height: 640);
    await tester.pumpWidget(host(ready: false));
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 1500));
    // Animation is long done but the app is not ready: the held frame stays readable.
    expect(overlay, findsOneWidget);
    expect(find.text('Your files, at home.'), findsOneWidget);

    await tester.pumpWidget(host(ready: true));
    await finishExit(tester);
    expect(overlay, findsNothing);
  });

  testWidgets('ready early never extends the animation', (tester) async {
    phoneSize(tester, height: 640);
    await tester.pumpWidget(host(ready: false));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(host(ready: true));
    // Still inside the entrance: keeps playing.
    await tester.pump(const Duration(milliseconds: 500));
    expect(overlay, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    await finishExit(tester);
    expect(overlay, findsNothing);
  });

  testWidgets('plays once: a rebuild or a flip of ready never replays it', (tester) async {
    phoneSize(tester, height: 640);
    await tester.pumpWidget(host());
    await tester.pump(const Duration(milliseconds: 1500));
    await finishExit(tester);
    expect(overlay, findsNothing);

    await tester.pumpWidget(host(ready: false));
    await tester.pump();
    expect(overlay, findsNothing);
    await tester.pumpWidget(host(ready: true, dark: true));
    await tester.pump();
    expect(overlay, findsNothing);
    expect(find.text('home 0'), findsOneWidget);
  });

  testWidgets('turning the setting off mid-run does not cut or replay the intro', (tester) async {
    phoneSize(tester, height: 640);
    await tester.pumpWidget(host());
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(host(enabled: false));
    await tester.pump(const Duration(milliseconds: 300));
    expect(overlay, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 900));
    await finishExit(tester);
    expect(overlay, findsNothing);
  });

  for (final dark in [false, true]) {
    testWidgets('renders without errors on a small ${dark ? 'dark' : 'light'} screen', (tester) async {
      phoneSize(tester, height: 400);
      await tester.pumpWidget(host(dark: dark));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
      }
      expect(overlay, findsNothing);
    });
  }
}
