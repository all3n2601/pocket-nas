import 'package:flutter/material.dart';

import '../services/app_preferences.dart';
import '../services/hearth_api.dart';
import '../services/hearth_api_error.dart';
import 'backup_screen.dart';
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
    ];

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Hearth'),
        actions: [
          IconButton(
            tooltip: widget.dark ? 'Light mode' : 'Dark mode',
            onPressed: widget.onToggleTheme,
            icon: Icon(widget.dark ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              child: Text(
                widget.username,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          TextButton(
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
      body: IndexedStack(
        index: _index,
        children: pages,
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
        ],
      ),
    );
  }
}
