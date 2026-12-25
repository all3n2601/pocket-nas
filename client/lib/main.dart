import 'package:flutter/material.dart';

import 'backup/android_background.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'services/app_preferences.dart';
import 'services/pocket_nas_api.dart';
import 'services/pocket_nas_api_error.dart';
import 'theme/pocket_nas_theme.dart';
import 'widgets/intro_splash.dart';
import 'widgets/responsive.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await AppPreferences.load();
  await initAndroidBackgroundBackup();
  runApp(PocketNasApp(preferences: preferences));
}

class PocketNasApp extends StatefulWidget {
  const PocketNasApp({super.key, required this.preferences, this.playIntro = true});

  final AppPreferences preferences;

  /// Whether this launch may play the intro (it still honours the user's
  /// setting and reduced motion). Tests that pump the app turn it off.
  final bool playIntro;

  @override
  State<PocketNasApp> createState() => _PocketNasAppState();
}

class _PocketNasAppState extends State<PocketNasApp> {
  PocketNasApi? _api;
  String? _username;
  bool _bootstrapping = true;
  late bool _dark;
  late bool _showIntro;

  @override
  void initState() {
    super.initState();
    _dark = widget.preferences.darkMode;
    _showIntro = widget.preferences.showIntro;
    _restoreSession();
  }

  Future<void> _toggleTheme() async {
    final next = !_dark;
    setState(() => _dark = next);
    await widget.preferences.setDarkMode(next);
  }

  /// Takes effect from the next launch; a run that is already playing is left alone.
  Future<void> _toggleIntro() async {
    final next = !_showIntro;
    setState(() => _showIntro = next);
    await widget.preferences.setShowIntro(next);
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
        // The intro sits over the navigator, so the session check keeps running
        // underneath it and the first screen is ready when the intro lifts.
        builder: (context, child) => IntroSplash(
          enabled: widget.playIntro && widget.preferences.showIntro,
          ready: !_bootstrapping,
          child: DesktopChrome(child: child ?? const SizedBox.shrink()),
        ),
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
                    showIntro: _showIntro,
                    onToggleIntro: _toggleIntro,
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