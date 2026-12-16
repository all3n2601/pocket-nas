import 'package:flutter/material.dart';

import '../services/app_preferences.dart';
import '../services/hearth_api.dart';
import '../services/hearth_api_error.dart';
import '../theme/hearth_theme.dart';
import '../widgets/hearth_art.dart';
import 'backup_screen.dart';
import 'devices_screen.dart';
import 'files_screen.dart';
import 'home_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.api,
    required this.preferences,
    required this.username,
    required this.onLoggedOut,
    required this.dark,
    required this.onToggleTheme,
  });

  final HearthApi api;
  final AppPreferences preferences;
  final String username;
  final VoidCallback onLoggedOut;
  final bool dark;
  final VoidCallback onToggleTheme;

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
    } on HearthApiException {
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
      DevicesScreen(api: widget.api, active: _index == 3),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HearthMark(size: 28),
            SizedBox(width: 10),
            Flexible(child: Text('Hearth', maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: widget.dark ? 'Light mode' : 'Dark mode',
            onPressed: widget.onToggleTheme,
            icon: Icon(widget.dark ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined),
          ),
          TextButton(
            // Signed-in name lives in the Home greeting; the app bar stays narrow-phone safe.
            onPressed: _loggingOut ? null : _logout,
            child: _loggingOut
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Sign out'),
          ),
        ],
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
            icon: Icon(Icons.devices_outlined),
            selectedIcon: Icon(Icons.devices),
            label: 'Devices',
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
  late final AnimationController _fade = AnimationController(vsync: this, duration: HearthMotion.medium, value: 1);

  @override
  void didUpdateWidget(_FadeOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index && !HearthMotion.reduced(context)) {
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
      opacity: CurvedAnimation(parent: _fade, curve: HearthMotion.curve),
      child: widget.child,
    );
  }
}
