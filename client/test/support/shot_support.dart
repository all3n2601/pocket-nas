// Helpers for tests that render screens to PNG files with the real fonts, so a person can look
// at the result. Used by the env-gated screenshot tests.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/theme/pocket_nas_theme.dart';
import 'package:pocket_nas/widgets/responsive.dart';

import 'fakes.dart';

Future<void> loadShotFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final dir = Directory('$root/bin/cache/artifacts/material_fonts');
  final loader = FontLoader('Roboto');
  for (final name in ['Regular', 'Medium', 'Bold', 'Black']) {
    final bytes = File('${dir.path}/Roboto-$name.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(
        File('${dir.path}/MaterialIcons-Regular.otf').readAsBytesSync())));
  await icons.load();
}

/// Texts the theme styles without naming a family fall back to the test font; name Roboto for them.
ThemeData shotTheme(bool dark) {
  final t = buildPocketNasTheme(dark: dark);
  TextStyle? roboto(TextStyle? s) => s?.copyWith(fontFamily: 'Roboto');
  ButtonStyle withFont(ButtonStyle? b) => (b ?? const ButtonStyle()).copyWith(
      textStyle: const WidgetStatePropertyAll(
          TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w700)));
  return t.copyWith(
    textTheme: t.textTheme.apply(fontFamily: 'Roboto'),
    appBarTheme: t.appBarTheme
        .copyWith(titleTextStyle: roboto(t.appBarTheme.titleTextStyle)),
    filledButtonTheme:
        FilledButtonThemeData(style: withFont(t.filledButtonTheme.style)),
    textButtonTheme:
        TextButtonThemeData(style: withFont(t.textButtonTheme.style)),
    segmentedButtonTheme:
        SegmentedButtonThemeData(style: withFont(t.segmentedButtonTheme.style)),
    outlinedButtonTheme:
        OutlinedButtonThemeData(style: withFont(t.outlinedButtonTheme.style)),
  );
}

/// Pumps [home] inside a repaint boundary that [shoot] can capture.
class ShotRig {
  ShotRig(this.outDir);

  final String outDir;
  final GlobalKey key = GlobalKey();

  Future<void> shoot(WidgetTester tester, String name) async {
    // Let anything that was just mounted (thumbnail loads) finish before the picture is taken.
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(outDir).createSync(recursive: true);
      File('$outDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Future<void> open(WidgetTester tester, Widget home, Size size,
      {required bool dark, double textScale = 1, bool reduced = true}) async {
    desktopSize(tester, size.width, size.height);
    if (reduced) reduceMotion(tester);
    if (textScale != 1) {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: PocketNasScope(
        palette: dark ? PocketNasPalette.night : PocketNasPalette.light,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: shotTheme(dark),
          builder: (context, child) => DesktopChrome(child: child!),
          home: home,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }
}
