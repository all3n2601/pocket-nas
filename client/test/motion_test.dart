import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/models/models.dart';
import 'package:pocket_nas/widgets/file_thumb.dart';
import 'package:pocket_nas/widgets/motion.dart';

import 'support/fakes.dart';

class _Counter extends StatefulWidget {
  const _Counter();
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;
  @override
  Widget build(BuildContext context) =>
      GestureDetector(onTap: () => setState(() => taps++), child: Text('taps $taps'));
}

double opacityOf(WidgetTester tester) => tester.widget<Opacity>(find.byType(Opacity).first).opacity;

void main() {
  testWidgets('StaggerIn starts hidden and finishes visible', (tester) async {
    await tester.pumpWidget(app(const Scaffold(body: StaggerIn(index: 2, child: Text('hi')))));
    expect(opacityOf(tester), lessThan(1));
    await tester.pump(const Duration(seconds: 2));
    expect(opacityOf(tester), 1);
  });

  testWidgets('StaggerIn(enabled: false) is fully visible on the first frame', (tester) async {
    await tester.pumpWidget(app(const Scaffold(body: StaggerIn(index: 8, enabled: false, child: Text('hi')))));
    expect(opacityOf(tester), 1);
  });

  testWidgets('turning the stagger off keeps the child state', (tester) async {
    Widget build(bool enabled) =>
        app(Scaffold(body: StaggerIn(index: 0, enabled: enabled, child: const _Counter())));
    await tester.pumpWidget(build(true));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('taps 0'));
    await tester.pump();
    expect(find.text('taps 1'), findsOneWidget);
    await tester.pumpWidget(build(false));
    expect(find.text('taps 1'), findsOneWidget);
  });

  testWidgets('a preview that cannot be decoded falls back to the file icon', (tester) async {
    phoneSize(tester);
    reduceMotion(tester);
    final h = Harness({'GET /api/v1/shares/1/download': (_) => const FakeResponse(200, 'definitely not a png')});
    const entry = FileEntry(name: 'broken.png', path: 'broken.png', isDir: false, size: 3, modifiedAt: '2026-03-05T10:00:00Z');
    await tester.pumpWidget(app(Scaffold(body: SizedBox(width: 150, height: 150, child: FileThumb(api: h.api, shareId: 1, entry: entry)))));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byIcon(kindIcon(FileKind.image)), findsOneWidget);
    expect(find.byType(Skeleton), findsNothing);
  });
}
