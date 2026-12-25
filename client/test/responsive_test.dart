import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/theme/pocket_nas_theme.dart';
import 'package:pocket_nas/widgets/responsive.dart';

import 'support/fakes.dart';

void main() {
  test('size classes follow the window width', () {
    expect(screenSizeForWidth(360), ScreenSize.compact);
    expect(screenSizeForWidth(639.9), ScreenSize.compact);
    expect(screenSizeForWidth(640), ScreenSize.medium);
    expect(screenSizeForWidth(999), ScreenSize.medium);
    expect(screenSizeForWidth(1000), ScreenSize.expanded);
    expect(screenSizeForWidth(1600), ScreenSize.expanded);
  });

  testWidgets('ContentFrame caps and centres wide content', (tester) async {
    desktopSize(tester, 1600, 900);
    await tester.pumpWidget(app(const ContentFrame(maxWidth: 960, child: SizedBox.expand(key: Key('body')))));
    final box = tester.getRect(find.byKey(const Key('body')));
    expect(box.width, 960);
    expect(box.height, 900 - 0, reason: 'the height stays as tight as before');
    expect(box.center.dx, 800);
  });

  testWidgets('ContentFrame leaves narrow windows alone', (tester) async {
    phoneSize(tester);
    await tester.pumpWidget(app(const ContentFrame(maxWidth: 960, child: SizedBox.expand(key: Key('body')))));
    expect(tester.getSize(find.byKey(const Key('body'))).width, 360);
    expect(find.byType(SizedBox).evaluate().where((e) => (e.widget as SizedBox).width == 960), isEmpty);
  });

  testWidgets('dialogs are capped at 560 px on a wide window', (tester) async {
    desktopSize(tester, 1600, 900);
    await tester.pumpWidget(app(Builder(
      builder: (context) => TextButton(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(title: Text('Hello'), content: SizedBox(width: 2000, height: 40)),
        ),
        child: const Text('open'),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first).width, lessThanOrEqualTo(560));
  });

  testWidgets('bottom sheets are capped on a wide window', (tester) async {
    desktopSize(tester, 1600, 900);
    await tester.pumpWidget(app(Builder(
      builder: (context) => TextButton(
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          builder: (_) => const SizedBox(height: 100, width: double.infinity, child: Text('sheet')),
        ),
        child: const Text('open'),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.descendant(of: find.byType(BottomSheet), matching: find.byType(Material)).first).width, lessThanOrEqualTo(560));
  });

  testWidgets('Esc goes back from a pushed screen on a wide window', (tester) async {
    desktopSize(tester, 1200, 800);
    await tester.pumpWidget(PocketNasScope(
      palette: PocketNasPalette.light,
      child: MaterialApp(
        theme: buildPocketNasTheme(dark: false),
        builder: (context, child) => DesktopChrome(child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Focus(autofocus: true, child: Text('pushed'))),
              )),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('pushed'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('pushed'), findsNothing);
    expect(find.text('go'), findsOneWidget);
  });

  testWidgets('DesktopChrome left-aligns app bar titles only on wide windows', (tester) async {
    Future<bool?> centered(double width) async {
      desktopSize(tester, width, 800);
      late bool? result;
      await tester.pumpWidget(PocketNasScope(
        palette: PocketNasPalette.light,
        child: MaterialApp(
          theme: buildPocketNasTheme(dark: false),
          builder: (context, child) => DesktopChrome(child: child!),
          home: Builder(builder: (context) {
            result = Theme.of(context).appBarTheme.centerTitle;
            return const SizedBox();
          }),
        ),
      ));
      return result;
    }

    expect(await centered(360), isNull);
    expect(await centered(1200), isFalse);
  });
}
