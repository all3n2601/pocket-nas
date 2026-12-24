import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/app_preferences.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/pocket_nas_art.dart';
import '../widgets/motion.dart';

typedef PocketNasApiFactory = PocketNasApi Function(String baseUrl);

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.preferences,
    required this.onLoggedIn,
    required this.dark,
    required this.onToggleTheme,
    this.apiFactory,
  });

  final AppPreferences preferences;
  final void Function(PocketNasApi api, String username) onLoggedIn;
  final bool dark;
  final VoidCallback onToggleTheme;

  /// Builds the API client for a server address. Tests pass a fake.
  final PocketNasApiFactory? apiFactory;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with SingleTickerProviderStateMixin {
  final _urlController = TextEditingController();
  final _userController = TextEditingController();
  final _passwordController = TextEditingController();
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final saved = widget.preferences.serverUrl;
    if (saved != null) {
      _urlController.text = saved;
    }
  }

  @override
  void dispose() {
    _shake.dispose();
    _urlController.dispose();
    _userController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _fail(String message) {
    setState(() => _error = message);
    if (!PocketNasMotion.reduced(context)) {
      _shake.forward(from: 0);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final baseUrl = normalizeBaseUrl(_urlController.text);
      if (baseUrl.isEmpty) {
        throw PocketNasApiException('Enter a server address');
      }
      await widget.preferences.setServerUrl(baseUrl);
      final api = (widget.apiFactory ?? (url) => PocketNasApi(baseUrl: url))(baseUrl);
      final auth = await api.login(
        _userController.text.trim(),
        _passwordController.text,
        deviceName: widget.preferences.deviceName,
      );
      if (!mounted) {
        return;
      }
      widget.onLoggedIn(api, auth.user.username);
    } on PocketNasApiException catch (e) {
      if (mounted) _fail(e.statusCode == 429 ? lockoutMessage(e.retryAfterSeconds ?? 900) : e.message);
    } catch (e) {
      if (mounted) _fail(e.toString());
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.5, -1.1),
                    radius: 1.1,
                    colors: [palette.accent.withValues(alpha: palette.dark ? 0.2 : 0.16), Colors.transparent],
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                tooltip: widget.dark ? 'Light mode' : 'Dark mode',
                onPressed: widget.onToggleTheme,
                icon: Icon(widget.dark ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined),
              ),
            ),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: AnimatedBuilder(
                    animation: _shake,
                    builder: (context, child) {
                      final t = _shake.value;
                      final dx = math.sin(t * math.pi * 6) * 8 * (1 - t);
                      return Transform.translate(offset: Offset(dx, 0), child: child);
                    },
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(PocketNasRadius.lg),
                        border: Border.all(color: palette.line),
                        boxShadow: palette.shadow,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(22, 28, 22, 22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const StaggerIn(index: 0, child: Center(child: PocketNasMark(size: 56, animated: true))),
                            const SizedBox(height: 12),
                            StaggerIn(
                              index: 1,
                              child: Text(
                                'Pocket NAS',
                                style: Theme.of(context).textTheme.headlineSmall,
                                textAlign: TextAlign.center,
                              ),
                            ),
                            const SizedBox(height: 6),
                            StaggerIn(
                              index: 1,
                              child: Text(
                                'Sign in to this home server',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: palette.muted),
                              ),
                            ),
                            const SizedBox(height: 26),
                            StaggerIn(
                              index: 2,
                              child: TextField(
                                controller: _urlController,
                                decoration: const InputDecoration(
                                  labelText: 'Server URL',
                                  hintText: 'http://192.168.1.20:8787',
                                ),
                                keyboardType: TextInputType.url,
                                autocorrect: false,
                              ),
                            ),
                            const SizedBox(height: 12),
                            StaggerIn(
                              index: 3,
                              child: TextField(
                                controller: _userController,
                                decoration: const InputDecoration(labelText: 'Username'),
                                textInputAction: TextInputAction.next,
                                autocorrect: false,
                              ),
                            ),
                            const SizedBox(height: 12),
                            StaggerIn(
                              index: 4,
                              child: TextField(
                                controller: _passwordController,
                                decoration: const InputDecoration(labelText: 'Password'),
                                obscureText: true,
                                onSubmitted: (_) => _submit(),
                              ),
                            ),
                            AnimatedSize(
                              duration: PocketNasMotion.medium,
                              curve: PocketNasMotion.curve,
                              alignment: Alignment.topCenter,
                              child: _error == null
                                  ? const SizedBox(width: double.infinity)
                                  : Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: Text(_error!, style: TextStyle(color: palette.danger)),
                                    ),
                            ),
                            const SizedBox(height: 22),
                            StaggerIn(
                              index: 5,
                              child: ElevatedButton(
                                onPressed: _loading ? null : _submit,
                                child: _loading
                                    ? SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: palette.onAccent),
                                      )
                                    : const Text('Sign in'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
