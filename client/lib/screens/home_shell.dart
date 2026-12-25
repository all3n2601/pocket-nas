import 'package:flutter/material.dart';

import '../services/app_preferences.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/pocket_nas_art.dart';
import 'backup_screen.dart';
import 'files_screen.dart';
import 'home_screen.dart';
import 'settings_screen.dart';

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
  });

  final PocketNasApi api;
  final AppPreferences preferences;
  final String username;
  final VoidCallback onLoggedOut;
  final bool dark;
  final VoidCallback onToggleTheme;
  final bool showIntro;
  final VoidCallback onToggleIntro;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  bool _loggingOut = false;
  bool _sessionEndedHandled = false;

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

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(
        api: widget.api,
        username: widget.username,
        onOpenFiles: () => setState(() => _index = 1),
        onOpenBackup: () => setState(() => _index = 2),
      ),
      FilesScreen(api: widget.api),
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
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder),
            label: 'Files',
          ),
          NavigationDestination(
            icon: Icon(Icons.photo_outlined),
            selectedIcon: Icon(Icons.photo),
            label: 'Backup',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune),
            label: 'Settings',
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
