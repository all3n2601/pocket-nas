import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/app_preferences.dart';
import '../services/hearth_api.dart';
import '../services/hearth_api_error.dart';
import '../theme/hearth_theme.dart';
import '../widgets/hearth_art.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.preferences,
    required this.onLoggedIn,
    required this.dark,
    required this.onToggleTheme,
  });

  final AppPreferences preferences;
  final void Function(HearthApi api, String username) onLoggedIn;
  final bool dark;
  final VoidCallback onToggleTheme;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with SingleTickerProviderStateMixin {
  final _urlController = TextEditingController();
  final _userController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _loading = false;
  String? _error;
  late final AnimationController _float;

  @override
  void initState() {
    super.initState();
    _float = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
    final saved = widget.preferences.serverUrl;
    if (saved != null) {
      _urlController.text = saved;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _float.stop();
    } else if (!_float.isAnimating) {
      _float.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _float.dispose();
    _urlController.dispose();
    _userController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final baseUrl = normalizeBaseUrl(_urlController.text);
      if (baseUrl.isEmpty) {
        throw HearthApiException('Enter a server address');
      }
      await widget.preferences.setServerUrl(baseUrl);
      final api = HearthApi(baseUrl: baseUrl);
      final auth = await api.login(
        _userController.text.trim(),
        _passwordController.text,
      );
      if (!mounted) {
        return;
      }
      widget.onLoggedIn(api, auth.user.username);
    } on HearthApiException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Stack(
          children: [
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                tooltip: widget.dark ? 'Light mode' : 'Dark mode',
                onPressed: widget.onToggleTheme,
                icon: Icon(widget.dark ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined),
              ),
            ),
            Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: HearthScope.of(context).card,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x141C2430),
                      blurRadius: 24,
                      offset: Offset(0, 10),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 28, 22, 22),
                  child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedBuilder(
                    animation: _float,
                    builder: (context, child) {
                      final dy = MediaQuery.disableAnimationsOf(context)
                          ? 0.0
                          : math.sin(_float.value * math.pi) * -4;
                      return Transform.translate(offset: Offset(0, dy), child: child);
                    },
                    child: const HearthMark(size: 42, animated: true),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Hearth',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Sign in to this home server',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: HearthColors.muted),
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _urlController,
                    decoration: const InputDecoration(
                      labelText: 'Server URL',
                      hintText: 'http://192.168.1.20:8787',
                    ),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _userController,
                    decoration: const InputDecoration(labelText: 'Username'),
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    decoration: const InputDecoration(labelText: 'Password'),
                    obscureText: true,
                    onSubmitted: (_) => _submit(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: const TextStyle(color: HearthColors.danger),
                    ),
                  ],
                  const SizedBox(height: 24),
                  ElevatedButton(
                    onPressed: _loading ? null : _submit,
                    child: _loading
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Sign in'),
                  ),
                ],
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