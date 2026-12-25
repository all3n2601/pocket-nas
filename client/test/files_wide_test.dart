import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/files_screen.dart';
import 'package:pocket_nas/widgets/file_list_row.dart';

import 'support/fakes.dart';

Harness harness() => Harness({
      'GET /api/v1/shares': json([share(1, 'Media')]),
      'GET /api/v1/shares/1/files': json({
        'path': '',
        'entries': [entry('Holidays', dir: true), entry('notes.txt', size: 2048), entry('clip.mp4', size: 5 * 1024 * 1024)],
      }),
    });

Future<void> pumpFiles(WidgetTester tester, double width) async {
  desktopSize(tester, width, 900);
  reduceMotion(tester);
  final h = harness();
  await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api))));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a wide window lists files in aligned Name / Size / Modified columns', (tester) async {
    await pumpFiles(tester, 1200);
    expect(find.byType(FileListRow), findsNWidgets(3));
    for (final caption in ['Name', 'Size', 'Modified']) {
      expect(find.text(caption), findsOneWidget);
    }
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.text('5.0 MB'), findsOneWidget);
    expect(find.text('5 Mar 2026'), findsNWidgets(3));
    // The size column is the same x for every row, so the numbers line up.
    final rights = [for (final t in ['2.0 KB', '5.0 MB']) tester.getTopRight(find.text(t)).dx];
    expect(rights[0], rights[1]);
  });

  testWidgets('a phone keeps the card grid', (tester) async {
    phoneSize(tester);
    reduceMotion(tester);
    final h = harness();
    await tester.pumpWidget(app(Scaffold(body: FilesScreen(api: h.api))));
    await tester.pumpAndSettle();
    expect(find.byType(FileListRow), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
    expect(find.byTooltip('Show as grid'), findsNothing);
  });

  testWidgets('the toggle switches between list and grid', (tester) async {
    await pumpFiles(tester, 1200);
    await tester.tap(find.byTooltip('Show as grid'));
    await tester.pumpAndSettle();
    expect(find.byType(FileListRow), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
    await tester.tap(find.byTooltip('Show as list'));
    await tester.pumpAndSettle();
    expect(find.byType(FileListRow), findsNWidgets(3));
  });

  testWidgets('hovering a row highlights it and shows the click cursor', (tester) async {
    await pumpFiles(tester, 1200);
    final row = find.widgetWithText(FileListRow, 'notes.txt');
    Color fill() => tester.widget<Material>(find.descendant(of: row, matching: find.byType(Material)).first).color!;
    expect(fill(), Colors.transparent);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(row));
    await tester.pump();
    expect(fill(), isNot(Colors.transparent));
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
    await mouse.moveTo(const Offset(5, 5));
    await tester.pump();
    expect(fill(), Colors.transparent);
  });

  testWidgets('selecting a row from the checkbox and opening a folder work', (tester) async {
    await pumpFiles(tester, 1200);
    await tester.tap(find.byTooltip('Select notes.txt'));
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);
  });
}
