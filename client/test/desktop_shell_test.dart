import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/screens/home_shell.dart';
import 'package:pocket_nas/screens/search_screen.dart';
import 'package:pocket_nas/screens/space/space_map_screen.dart';
import 'package:pocket_nas/screens/trash_screen.dart';
import 'package:pocket_nas/services/app_preferences.dart';
import 'package:pocket_nas/widgets/desktop_nav.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

Future<(Harness, List<String>)> pumpShell(WidgetTester tester, double width, {double height = 900}) async {
  desktopSize(tester, width, height);
  reduceMotion(tester);
  SharedPreferences.setMockInitialValues({});
  final prefs = await AppPreferences.load();
  final h = Harness({
    'GET /api/v1/disks': json(<Object>[disk('Main', 1000000000, 400000000)]),
    'GET /api/v1/shares': json(<Object>[]),
    'GET /api/v1/trash': json(<Object>[]),
    'POST /api/v1/logout': (_) => const FakeResponse(204),
  });
  final events = <String>[];
  await tester.pumpWidget(app(HomeShell(
    api: h.api,
    preferences: prefs,
    username: 'ada',
    onLoggedOut: () => events.add('out'),
    dark: false,
    onToggleTheme: () => events.add('theme'),
    showIntro: true,
    onToggleIntro: () {},
  )));
  await tester.pumpAndSettle();
  return (h, events);
}

Future<void> settleSignOut(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

int stackIndex(WidgetTester tester) => tester.widget<IndexedStack>(find.byType(IndexedStack)).index ?? -1;

Finder inSidebar(Finder f) => find.descendant(of: find.byKey(const Key('desktop-sidebar')), matching: f);

void main() {
  group('layout by width', () {
    testWidgets('360 px keeps the bottom bar and nothing else', (tester) async {
      await pumpShell(tester, 360);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(DesktopSidebar), findsNothing);
      expect(find.byKey(const Key('page-title')), findsNothing);
    });

    testWidgets('639 px is still the phone layout', (tester) async {
      await pumpShell(tester, 639);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
    });

    testWidgets('800 px shows an icon rail and no bottom bar', (tester) async {
      await pumpShell(tester, 800);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(DesktopSidebar), findsNothing);
      expect(tester.getSize(find.byType(NavigationRail)).width, lessThan(100));
    });

    testWidgets('1200 px shows the labelled sidebar', (tester) async {
      await pumpShell(tester, 1200);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(DesktopSidebar), findsOneWidget);
      expect(tester.getSize(find.byType(DesktopSidebar)).width, DesktopSidebar.width);
      expect(inSidebar(find.text('Pocket NAS')), findsOneWidget);
      for (final label in ['Workspace'.toUpperCase(), 'Tools'.toUpperCase()]) {
        expect(inSidebar(find.text(label)), findsOneWidget);
      }
      for (final label in ['Home', 'Files', 'Backup', 'Settings', 'Favorites', 'Search', 'Tidy up', 'Space map', 'Trash', 'Collections', 'Connect']) {
        expect(inSidebar(find.text(label)), findsOneWidget, reason: label);
      }
    });
  });

  group('navigation', () {
    testWidgets('the rail switches pages', (tester) async {
      await pumpShell(tester, 800);
      expect(stackIndex(tester), 0);
      await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.byIcon(Icons.folder_outlined)));
      await tester.pumpAndSettle();
      expect(stackIndex(tester), 1);
      expect(tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex, 1);
      await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.byIcon(Icons.tune_outlined)));
      await tester.pumpAndSettle();
      expect(stackIndex(tester), 3);
    });

    testWidgets('the sidebar switches pages and marks the selected one', (tester) async {
      await pumpShell(tester, 1200);
      SidebarItem item(String label) => tester.widget<SidebarItem>(find.widgetWithText(SidebarItem, label));
      expect(item('Home').selected, isTrue);
      expect(item('Files').selected, isFalse);
      await tester.tap(find.widgetWithText(SidebarItem, 'Files'));
      await tester.pumpAndSettle();
      expect(stackIndex(tester), 1);
      expect(item('Files').selected, isTrue);
      expect(item('Home').selected, isFalse);
      expect(tester.widget<Text>(find.byKey(const Key('page-title'))).data, 'Files');
    });

    testWidgets('a sidebar tool opens its screen', (tester) async {
      await pumpShell(tester, 1200);
      await tester.tap(find.widgetWithText(SidebarItem, 'Trash'));
      await tester.pumpAndSettle();
      expect(find.byType(TrashScreen), findsOneWidget);
    });

    testWidgets('the Space map is one of the sidebar tools', (tester) async {
      await pumpShell(tester, 1200);
      await tester.tap(find.widgetWithText(SidebarItem, 'Space map'));
      await tester.pumpAndSettle();
      expect(find.byType(SpaceMapScreen), findsOneWidget);
    });

    testWidgets('the selected tab survives resizing across breakpoints', (tester) async {
      await pumpShell(tester, 1200);
      await tester.tap(find.widgetWithText(SidebarItem, 'Backup'));
      await tester.pumpAndSettle();
      desktopSize(tester, 360, 900);
      await tester.pumpAndSettle();
      expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 2);
      desktopSize(tester, 800, 900);
      await tester.pumpAndSettle();
      expect(tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex, 2);
    });

    testWidgets('the user chip shows the name and signs out', (tester) async {
      final (h, events) = await pumpShell(tester, 1200);
      expect(inSidebar(find.text('ada')), findsOneWidget);
      await tester.tap(find.byTooltip('Sign out'));
      await settleSignOut(tester);
      expect(h.adapter.requests, contains('POST /api/v1/logout'));
      expect(events, ['out']);
    });

    testWidgets('the rail signs out from the avatar', (tester) async {
      final (_, events) = await pumpShell(tester, 800);
      await tester.tap(find.byTooltip('Sign out (ada)'));
      await settleSignOut(tester);
      expect(events, ['out']);
    });

    testWidgets('the Space map is in the rail tools menu', (tester) async {
      await pumpShell(tester, 800);
      await tester.tap(find.byTooltip('Tools'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(PopupMenuItem<NavTool>), matching: find.text('Space map')));
      await tester.pumpAndSettle();
      expect(find.byType(SpaceMapScreen), findsOneWidget);
    });

    testWidgets('rail tools are in a menu', (tester) async {
      await pumpShell(tester, 800);
      await tester.tap(find.byTooltip('Tools'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(PopupMenuItem<NavTool>), matching: find.text('Trash')));
      await tester.pumpAndSettle();
      expect(find.byType(TrashScreen), findsOneWidget);
    });
  });

  group('keyboard', () {
    Future<void> chord(WidgetTester tester, LogicalKeyboardKey key, {bool meta = true}) async {
      await tester.sendKeyDownEvent(meta ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(meta ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('Cmd+1..4 switch tabs', (tester) async {
      await pumpShell(tester, 1200);
      await chord(tester, LogicalKeyboardKey.digit2);
      expect(stackIndex(tester), 1);
      await chord(tester, LogicalKeyboardKey.digit4);
      expect(stackIndex(tester), 3);
      await chord(tester, LogicalKeyboardKey.digit3);
      expect(stackIndex(tester), 2);
      await chord(tester, LogicalKeyboardKey.digit1);
      expect(stackIndex(tester), 0);
    });

    testWidgets('Ctrl works too, for other desktop platforms', (tester) async {
      await pumpShell(tester, 1200);
      await chord(tester, LogicalKeyboardKey.digit2, meta: false);
      expect(stackIndex(tester), 1);
    });

    testWidgets('Cmd+F opens search and Esc closes it again', (tester) async {
      await pumpShell(tester, 1200);
      await chord(tester, LogicalKeyboardKey.keyF);
      expect(find.byType(SearchScreen), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsNothing);
    });

    testWidgets('Cmd+R reloads the current screen', (tester) async {
      final (h, _) = await pumpShell(tester, 1200);
      int disks() => h.adapter.requests.where((r) => r == 'GET /api/v1/disks').length;
      final before = disks();
      await chord(tester, LogicalKeyboardKey.keyR);
      expect(disks(), before + 1);
    });

    testWidgets('the refresh button in the page header does the same', (tester) async {
      final (h, _) = await pumpShell(tester, 1200);
      final before = h.adapter.requests.where((r) => r == 'GET /api/v1/disks').length;
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pumpAndSettle();
      expect(h.adapter.requests.where((r) => r == 'GET /api/v1/disks').length, before + 1);
    });
  });

  group('content width', () {
    testWidgets('pages do not stretch edge to edge at 1600 px', (tester) async {
      await pumpShell(tester, 1600);
      final page = tester.getRect(find.byType(IndexedStack));
      expect(page.width, greaterThan(1300), reason: 'the stack fills the area next to the sidebar');
      final home = tester.getRect(find.text('Storage'));
      final main = tester.getRect(find.byType(IndexedStack));
      expect(home.left, greaterThan(main.left + 100), reason: 'content is centred inside the area, not pinned left');
    });
  });
}
