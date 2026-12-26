import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/app_preferences.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/desktop_nav.dart';
import '../widgets/pocket_nas_art.dart';
import '../widgets/responsive.dart';
import 'assistant_screen.dart';
import 'backup_screen.dart';
import 'collections_screen.dart';
import 'connect_screen.dart';
import 'favorites_screen.dart';
import 'files_screen.dart';
import 'home_screen.dart';
import 'housekeeping_screen.dart';
import 'search_screen.dart';
import 'space/space_map_screen.dart';
import 'settings_screen.dart';
import 'share_links_screen.dart';
import 'trash_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.api,
    required this.preferences,
    required this.username,
    required this.onLoggedOut,
    required this.dark,
    required this.onToggleTheme,
    required this.showIntro,
    required this.onToggleIntro,
    this.initialIndex = 0,
  });

  final PocketNasApi api;
  final AppPreferences preferences;
  final String username;
  final VoidCallback onLoggedOut;
  final bool dark;
  final VoidCallback onToggleTheme;
  final bool showIntro;
  final VoidCallback onToggleIntro;

  /// The tab shown first.
  final int initialIndex;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late int _index = widget.initialIndex;
  bool _loggingOut = false;
  bool _sessionEndedHandled = false;
  final _files = FilesController();

  // Keyed so the pages keep their state when the window crosses a layout breakpoint.
  final List<GlobalKey> _pageKeys = List.generate(_tabs.length, (_) => GlobalKey());

  static const _tabs = [
    NavTab(label: 'Home', icon: Icons.home_outlined, selectedIcon: Icons.home),
    NavTab(label: 'Files', icon: Icons.folder_outlined, selectedIcon: Icons.folder),
    NavTab(label: 'Backup', icon: Icons.photo_outlined, selectedIcon: Icons.photo),
    NavTab(label: 'Settings', icon: Icons.tune_outlined, selectedIcon: Icons.tune),
  ];

  // How wide each tab's content may grow on a big window.
  static const _frameWidths = [ContentWidth.wide, ContentWidth.wide, ContentWidth.reading, ContentWidth.reading];

  @override
  void initState() {
    super.initState();
    widget.api.onUnauthorized = _sessionEnded;
  }

  @override
  void dispose() {
    if (identical(widget.api.onUnauthorized, _sessionEnded)) {
      widget.api.onUnauthorized = null;
    }
    super.dispose();
  }

  /// The server no longer knows this session (signed out elsewhere or expired): forget the
  /// token and go back to sign-in rather than leaving screens full of errors.
  Future<void> _sessionEnded() async {
    if (_sessionEndedHandled || _loggingOut) return;
    _sessionEndedHandled = true;
    await widget.api.persistToken(null);
    if (mounted) widget.onLoggedOut();
  }

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    try {
      await widget.api.logout();
    } on PocketNasApiException {
      await widget.api.persistToken(null);
    } finally {
      if (mounted) {
        widget.onLoggedOut();
      }
    }
  }

  void _select(int i) => setState(() => _index = i);

  /// Cmd+R: reload what is showing. Backup keeps running work in its screen, so it is left alone.
  void _refresh() {
    if (_index == 1) {
      _files.refresh();
    } else if (_index != 2) {
      setState(() => _pageKeys[_index] = GlobalKey());
    }
  }

  /// Opens a screen on top of the shell. A result that names a folder is shown in Files.
  Future<void> _push<T extends Object?>(Widget screen, {String? Function(T result)? reveal}) async {
    final result = await Navigator.of(context).push<T>(MaterialPageRoute<T>(builder: (_) => screen));
    if (!mounted) return;
    final target = result == null ? null : reveal?.call(result);
    if (target != null) setState(() => _index = 1);
    await _files.refresh();
  }

  Future<void> _openSearch() => _push<SearchResult>(
        SearchScreen(api: widget.api),
        reveal: (r) {
          _files.reveal(r.shareId, r.isDir ? r.path : r.parentPath);
          return r.path;
        },
      );

  List<NavTool> _tools() => [
        NavTool(
          label: 'Favorites',
          icon: Icons.star_border_rounded,
          onOpen: () => _push<FavoriteItem>(FavoritesScreen(api: widget.api), reveal: (r) {
            _files.reveal(r.shareId, r.isDir ? r.path : r.parentPath);
            return r.path;
          }),
        ),
        NavTool(label: 'Search', icon: Icons.search_rounded, shortcut: '${shortcutPrefix}F', onOpen: _openSearch),
        NavTool(
          label: 'Tidy up',
          icon: Icons.cleaning_services_outlined,
          onOpen: () => _push<void>(HousekeepingScreen(api: widget.api)),
        ),
        NavTool(
          label: 'Space map',
          icon: Icons.bubble_chart_outlined,
          onOpen: () => _push<void>(SpaceMapScreen(api: widget.api)),
        ),
        NavTool(label: 'Trash', icon: Icons.delete_outline, onOpen: () => _push<void>(TrashScreen(api: widget.api))),
        NavTool(
          label: 'Collections',
          icon: Icons.collections_bookmark_outlined,
          onOpen: () => _push<CollectionTarget>(CollectionsScreen(api: widget.api), reveal: (r) {
            final slash = r.path.lastIndexOf('/');
            _files.reveal(r.shareId, slash < 0 ? '' : r.path.substring(0, slash));
            return r.path;
          }),
        ),
        NavTool(
          label: 'Share links',
          icon: Icons.link_rounded,
          onOpen: () => _push<void>(ShareLinksScreen(api: widget.api)),
        ),
        NavTool(
          label: 'Assistant',
          icon: Icons.auto_awesome_outlined,
          onOpen: () => _push<void>(AssistantScreen(api: widget.api)),
        ),
        NavTool(label: 'Connect', icon: Icons.cast_connected_outlined, onOpen: () => _push<void>(ConnectScreen(api: widget.api))),
      ];

  Map<ShortcutActivator, VoidCallback> _bindings() {
    final bindings = <ShortcutActivator, VoidCallback>{};
    for (final modifier in [(meta: true, control: false), (meta: false, control: true)]) {
      SingleActivator key(LogicalKeyboardKey k) => SingleActivator(k, meta: modifier.meta, control: modifier.control);
      bindings[key(LogicalKeyboardKey.digit1)] = () => _select(0);
      bindings[key(LogicalKeyboardKey.digit2)] = () => _select(1);
      bindings[key(LogicalKeyboardKey.digit3)] = () => _select(2);
      bindings[key(LogicalKeyboardKey.digit4)] = () => _select(3);
      bindings[key(LogicalKeyboardKey.keyF)] = _openSearch;
      bindings[key(LogicalKeyboardKey.keyR)] = _refresh;
    }
    return bindings;
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(
        api: widget.api,
        username: widget.username,
        onOpenFiles: () => setState(() => _index = 1),
        onOpenBackup: () => setState(() => _index = 2),
        onOpenSearch: _openSearch,
        onOpenTrash: () => _push<void>(TrashScreen(api: widget.api)),
      ),
      FilesScreen(api: widget.api, controller: _files),
      BackupScreen(api: widget.api, preferences: widget.preferences),
      SettingsScreen(
        api: widget.api,
        username: widget.username,
        dark: widget.dark,
        onToggleTheme: widget.onToggleTheme,
        showIntro: widget.showIntro,
        onToggleIntro: widget.onToggleIntro,
        onSignOut: _logout,
        signingOut: _loggingOut,
        active: _index == 3,
      ),
    ];
    final keyed = [for (var i = 0; i < pages.length; i++) KeyedSubtree(key: _pageKeys[i], child: pages[i])];

    final size = context.screenSize;
    // The shortcuts sit above the focus node so they fire even when nothing else is focused.
    return CallbackShortcuts(
      bindings: _bindings(),
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: size == ScreenSize.compact ? _compact(keyed) : _wide(keyed, size),
      ),
    );
  }

  Widget _compact(List<Widget> pages) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PocketNasMark(size: 28),
            SizedBox(width: 10),
            Flexible(child: Text('Pocket NAS', maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
      body: _FadeOnChange(
        index: _index,
        child: IndexedStack(index: _index, children: pages),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: [
          for (final tab in _tabs)
            NavigationDestination(icon: Icon(tab.icon), selectedIcon: Icon(tab.selectedIcon), label: tab.label),
        ],
      ),
    );
  }

  Widget _wide(List<Widget> pages, ScreenSize size) {
    final palette = PocketNasScope.of(context);
    final tools = _tools();
    final nav = size == ScreenSize.expanded
        ? DesktopSidebar(
            key: const Key('desktop-sidebar'),
            tabs: _tabs,
            selectedIndex: _index,
            onSelect: _select,
            tools: tools,
            username: widget.username,
            onSignOut: _logout,
            signingOut: _loggingOut,
          )
        : DesktopRail(
            key: const Key('desktop-rail'),
            tabs: _tabs,
            selectedIndex: _index,
            onSelect: _select,
            tools: tools,
            username: widget.username,
            onSignOut: _logout,
            signingOut: _loggingOut,
          );
    return Scaffold(
      body: Row(
        children: [
          nav,
          Expanded(
            child: Column(
              children: [
                ContentFrame(
                  maxWidth: _frameWidths[_index],
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(32, 24, 24, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _tabs[_index].label,
                            key: const Key('page-title'),
                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 30),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Refresh  ${shortcutPrefix}R',
                          icon: Icon(Icons.refresh_rounded, color: palette.muted),
                          mouseCursor: SystemMouseCursors.click,
                          onPressed: _refresh,
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _FadeOnChange(
                    index: _index,
                    child: IndexedStack(
                      index: _index,
                      children: [
                        for (var i = 0; i < pages.length; i++)
                          ContentFrame(
                            maxWidth: _frameWidths[i],
                            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: pages[i]),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Fades its child in whenever [index] changes, without rebuilding the pages.
class _FadeOnChange extends StatefulWidget {
  const _FadeOnChange({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<_FadeOnChange> createState() => _FadeOnChangeState();
}

class _FadeOnChangeState extends State<_FadeOnChange> with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(vsync: this, duration: PocketNasMotion.medium, value: 1);

  @override
  void didUpdateWidget(_FadeOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index && !PocketNasMotion.reduced(context)) {
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: CurvedAnimation(parent: _fade, curve: PocketNasMotion.curve),
      child: widget.child,
    );
  }
}
