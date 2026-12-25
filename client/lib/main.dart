import 'package:flutter/material.dart';

import 'backup/android_background.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'services/app_preferences.dart';
import 'services/pocket_nas_api.dart';
import 'services/pocket_nas_api_error.dart';
import 'theme/pocket_nas_theme.dart';
import 'widgets/responsive.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await AppPreferences.load();
  await initAndroidBackgroundBackup();
  runApp(PocketNasApp(preferences: preferences));
}

class PocketNasApp extends StatefulWidget {
  const PocketNasApp({super.key, required this.preferences});

  final AppPreferences preferences;

  @override
  State<PocketNasApp> createState() => _PocketNasAppState();
}

class _PocketNasAppState extends State<PocketNasApp> {
  PocketNasApi? _api;
  String? _username;
  bool _bootstrapping = true;
  late bool _dark;

  @override
  void initState() {
    super.initState();
    _dark = widget.preferences.darkMode;
    _restoreSession();
  }

  Future<void> _toggleTheme() async {
    final next = !_dark;
    setState(() => _dark = next);
    await widget.preferences.setDarkMode(next);
  }

  Future<void> _restoreSession() async {
    final url = widget.preferences.serverUrl;
    if (url == null || url.isEmpty) {
      setState(() => _bootstrapping = false);
      return;
    }
    final api = PocketNasApi(baseUrl: url);
    await api.loadTokenFromStorage();
    if (api.token == null) {
      setState(() => _bootstrapping = false);
      return;
    }
    try {
      final user = await api.me();
      setState(() {
        _api = api;
        _username = user.username;
        _bootstrapping = false;
      });
    } on PocketNasApiException {
      await api.persistToken(null);
      setState(() => _bootstrapping = false);
    }
  }

  void _onLoggedIn(PocketNasApi api, String username) {
    setState(() {
      _api = api;
      _username = username;
    });
  }

  void _onLoggedOut() {
    setState(() {
      _api = null;
      _username = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = _dark ? PocketNasPalette.night : PocketNasPalette.light;
    return PocketNasScope(
      palette: palette,
      child: MaterialApp(
        title: 'Pocket NAS',
        theme: buildPocketNasTheme(dark: _dark),
        builder: (context, child) => DesktopChrome(child: child!),
        home: _bootstrapping
            ? const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              )
            : _api != null && _username != null
                ? HomeShell(
                    api: _api!,
                    preferences: widget.preferences,
                    username: _username!,
                    onLoggedOut: _onLoggedOut,
                    dark: _dark,
                    onToggleTheme: _toggleTheme,
                  )
                : LoginScreen(
                    preferences: widget.preferences,
                    onLoggedIn: _onLoggedIn,
                    dark: _dark,
                    onToggleTheme: _toggleTheme,
                  ),
      ),
    );
  }
}