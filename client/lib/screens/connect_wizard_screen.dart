import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/motion.dart';

enum _Option { tailscale, tunnel, wifi }

/// A guided "Connect from anywhere" flow: pick a way to connect, then follow a
/// checklist that ticks itself off as the server reports progress.
class ConnectWizardScreen extends StatefulWidget {
  const ConnectWizardScreen({
    super.key,
    required this.api,
    this.copyText,
    this.pollInterval = const Duration(seconds: 2),
  });

  final PocketNasApi api;

  /// Replaces the system clipboard in tests.
  final Future<void> Function(String text)? copyText;

  /// How often the server is asked for progress while this screen is open.
  final Duration pollInterval;

  @override
  State<ConnectWizardScreen> createState() => _ConnectWizardScreenState();
}

class _ConnectWizardScreenState extends State<ConnectWizardScreen> {
  Timer? _timer;
  bool _polling = false;

  /// Bumped by every start/stop so a slow poll cannot overwrite a newer answer.
  int _mutations = 0;

  ConnectInfo? _info;
  String? _loadError;
  TunnelState? _tunnel;

  /// Null until known; false when the server has no tunnel endpoints (404).
  bool? _tunnelSupported;

  _Option? _selected;
  _Option? _step2;

  bool _phoneDone = false;
  bool _understood = false;
  bool _busy = false;
  String? _actionError;
  final Set<String> _copied = {};

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(widget.pollInterval, (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    final seen = _mutations;
    try {
      final info = await widget.api.connectInfo();
      var tunnel = info.tunnel;
      var supported = _tunnelSupported;
      if (tunnel != null) {
        supported = true;
      } else if (supported != false) {
        try {
          tunnel = await widget.api.tunnelStatus();
          supported = true;
        } on PocketNasApiException catch (e) {
          if (e.statusCode == 404) supported = false;
        }
      }
      if (!mounted) return;
      setState(() {
        _info = info;
        _loadError = null;
        _tunnelSupported = supported;
        if (seen == _mutations && tunnel != null) _tunnel = tunnel;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() => _loadError = e.message);
    } finally {
      _polling = false;
    }
  }

  Future<void> _copy(String text) async {
    try {
      final copy =
          widget.copyText ?? (t) => Clipboard.setData(ClipboardData(text: t));
      await copy(text);
      if (!mounted) return;
      setState(() => _copied.add(text));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Copied.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not copy to clipboard.')),
      );
    }
  }

  Future<void> _runTunnel(
      Future<TunnelState> Function() call, String adminMessage) async {
    setState(() {
      _busy = true;
      _actionError = null;
      _mutations++;
    });
    try {
      final result = await call();
      if (!mounted) return;
      setState(() {
        _tunnel = result;
        _tunnelSupported = true;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (e.statusCode == 403) {
          _actionError = adminMessage;
        } else if (e.statusCode == 404) {
          _tunnelSupported = false;
          _actionError = 'Update the server to use this.';
        } else {
          _actionError = e.message;
        }
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _mutations++;
        });
      }
    }
  }

  void _startTunnel() =>
      _runTunnel(widget.api.startTunnel, 'Only an admin can turn this on.');

  void _stopTunnel() =>
      _runTunnel(widget.api.stopTunnel, 'Only an admin can turn this off.');

  Duration _dur() =>
      PocketNasMotion.reduced(context) ? Duration.zero : PocketNasMotion.medium;

  // ---- addresses -----------------------------------------------------------

  String? _tailscaleAddress(ConnectInfo info) {
    final ts = info.tailscale;
    if (ts.url != null && ts.url!.isNotEmpty) return ts.url;
    if (ts.ip != null && ts.ip!.isNotEmpty) {
      return 'http://${ts.ip}:${info.port}';
    }
    return null;
  }

  List<String> _wifiAddresses(ConnectInfo info) {
    final found = <String>[
      for (final u in info.urls)
        if ((u.kind == 'lan' || u.kind == 'mdns') && u.url.isNotEmpty) u.url,
    ];
    if (found.isNotEmpty) return found;
    return [
      if (info.lanIp != null && info.lanIp!.isNotEmpty)
        'http://${info.lanIp}:${info.port}',
      if (info.mdns.isNotEmpty) 'http://${info.mdns}:${info.port}',
      if (info.lanIp == null && info.mdns.isEmpty) info.primaryUrl,
    ];
  }

  // ---- build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final step2 = _step2;
    return PopScope(
      canPop: step2 == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _step2 = null);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Connect from anywhere'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const BackButtonIcon(),
            onPressed: () {
              if (step2 != null) {
                setState(() => _step2 = null);
              } else {
                Navigator.maybePop(context);
              }
            },
          ),
        ),
        body: ContentFrame(child: AnimatedSwitcher(
          duration: _dur(),
          child: step2 == null
              ? KeyedSubtree(
                  key: const ValueKey('step1'), child: _buildChooser(context))
              : KeyedSubtree(
                  key: ValueKey('step2-${step2.name}'),
                  child: _buildFlow(context, step2)),
        )),
      ),
    );
  }

  Widget _buildChooser(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final tunnelOff = _tunnelSupported == false;
    final options = [
      (
        _Option.tailscale,
        'tailscale',
        Icons.shield_outlined,
        'Private with Tailscale',
        'Works anywhere and only your own devices can connect. Free for personal use.',
        'Recommended',
        null as String?,
      ),
      (
        _Option.tunnel,
        'tunnel',
        Icons.public_rounded,
        'One-click public link',
        'A temporary https link anyone can open, made with a Cloudflare quick tunnel.',
        null as String?,
        tunnelOff ? 'Update the server to use this' : null,
      ),
      (
        _Option.wifi,
        'wifi',
        Icons.wifi_rounded,
        'Just on my Wi-Fi',
        'The simplest choice. Only works when your phone is on the same network.',
        null as String?,
        null as String?,
      ),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        Text('How do you want to connect?',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text('Pick one. You can change your mind later.',
            style: TextStyle(color: palette.muted)),
        const SizedBox(height: 16),
        for (var i = 0; i < options.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: StaggerIn(
              index: i,
              child: _OptionCard(
                key: Key('option-${options[i].$2}'),
                ringKey: Key('option-${options[i].$2}-ring'),
                icon: options[i].$3,
                title: options[i].$4,
                description: options[i].$5,
                badge: options[i].$6,
                disabledNote: options[i].$7,
                selected: _selected == options[i].$1,
                onTap: options[i].$7 != null
                    ? null
                    : () => setState(() => _selected = options[i].$1),
              ),
            ),
          ),
        if (_info == null && _loadError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_loadError!, style: TextStyle(color: palette.danger)),
          ),
        const SizedBox(height: 4),
        FilledButton(
          onPressed: _selected == null
              ? null
              : () => setState(() => _step2 = _selected),
          child: const Text('Continue'),
        ),
      ],
    );
  }

  Widget _buildFlow(BuildContext context, _Option option) {
    final palette = PocketNasScope.of(context);
    final info = _info;
    final Widget body;
    if (info == null) {
      body = _loadError != null
          ? Text(_loadError!, style: TextStyle(color: palette.danger))
          : const Skeleton(height: 120, radius: PocketNasRadius.md);
    } else {
      body = switch (option) {
        _Option.tailscale => _tailscaleFlow(context, info),
        _Option.tunnel => _tunnelFlow(context, info),
        _Option.wifi => _wifiFlow(context, info),
      };
    }
    final title = switch (option) {
      _Option.tailscale => 'Private with Tailscale',
      _Option.tunnel => 'One-click public link',
      _Option.wifi => 'Just on my Wi-Fi',
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 14),
        AnimatedSwitcher(duration: _dur(), child: body),
      ],
    );
  }

  Widget _tailscaleFlow(BuildContext context, ConnectInfo info) {
    final palette = PocketNasScope.of(context);
    final address = _tailscaleAddress(info);
    final installed = info.tailscale.installed || address != null;
    final signedIn = address != null;
    if (installed && signedIn && _phoneDone) {
      return _SuccessPanel(
        key: const ValueKey('tailscale-done'),
        steps: _Checklist(steps: [
          _StepData('Install Tailscale on this computer', done: true),
          _StepData('Sign in on this computer', done: true),
          _StepData('Set up your phone', done: true),
        ]),
        address: address,
        copied: _copied.contains(address),
        onCopy: _copy,
        note: 'Enter this address in the Pocket NAS app on your phone while '
            'Tailscale is on.',
        onFinish: () => Navigator.maybePop(context),
      );
    }
    return _Checklist(
      key: const ValueKey('tailscale-steps'),
      steps: [
        _StepData(
          'Install Tailscale on this computer',
          done: installed,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _noteText(palette,
                  'Run the command for the computer that runs Pocket NAS.'),
              const SizedBox(height: 8),
              _CopyRow(
                  label: 'macOS',
                  value: 'brew install --cask tailscale',
                  tooltip: 'Copy macOS command',
                  copied: _copied,
                  onCopy: _copy),
              _CopyRow(
                  label: 'Windows',
                  value: 'winget install Tailscale.Tailscale',
                  tooltip: 'Copy Windows command',
                  copied: _copied,
                  onCopy: _copy),
              _CopyRow(
                  label: 'Linux',
                  value: 'curl -fsSL https://tailscale.com/install.sh | sh',
                  tooltip: 'Copy Linux command',
                  copied: _copied,
                  onCopy: _copy),
            ],
          ),
        ),
        _StepData(
          'Sign in on this computer',
          done: signedIn,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _noteText(palette,
                  'Run this in a terminal and sign in when the browser opens.'),
              const SizedBox(height: 8),
              _CopyRow(
                  value: 'tailscale up',
                  tooltip: 'Copy sign-in command',
                  copied: _copied,
                  onCopy: _copy),
            ],
          ),
        ),
        _StepData(
          'Set up your phone',
          done: _phoneDone,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _noteText(palette,
                  'Install Tailscale on this phone (App Store or Google Play) and sign in with the same account you used on your computer.'),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () => setState(() => _phoneDone = true),
                child: const Text("I've done this"),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tunnelFlow(BuildContext context, ConnectInfo info) {
    final palette = PocketNasScope.of(context);
    final tunnel = _tunnel ?? info.tunnel ?? const TunnelState();
    if (tunnel.isOn) {
      final url = tunnel.url!;
      return _SuccessPanel(
        key: const ValueKey('tunnel-done'),
        steps: null,
        address: url,
        copied: _copied.contains(url),
        onCopy: _copy,
        note: 'Anyone with this link can reach your login page. Turn it off '
            'when you are done.',
        error: _actionError,
        footer: OutlinedButton(
          onPressed: _busy ? null : _stopTunnel,
          child: const Text('Turn off'),
        ),
        onFinish: () => Navigator.maybePop(context),
      );
    }
    final understood = _understood || tunnel.isStarting;
    final installed = info.cloudflared.installed || tunnel.cloudflaredInstalled;
    final failure = tunnel.isError
        ? (tunnel.error ?? 'The public link could not start.')
        : _actionError;
    final starting = tunnel.isStarting || _busy;
    return _Checklist(
      key: const ValueKey('tunnel-steps'),
      steps: [
        _StepData(
          'Understand the risk',
          done: understood,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: palette.dangerSoft,
                  borderRadius: BorderRadius.circular(PocketNasRadius.sm),
                  border: Border.all(color: palette.line),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.warning_amber_rounded, color: palette.danger),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'This exposes your login page to the internet. Anyone with the link can try to sign in, so a strong password is recommended.',
                        style: TextStyle(color: palette.text, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _understood,
                onChanged: (v) => setState(() => _understood = v ?? false),
                title: const Text('I understand'),
              ),
            ],
          ),
        ),
        _StepData(
          'Install cloudflared on this computer',
          done: installed,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _noteText(palette,
                  'Run the command for your computer. This page notices when it is installed.'),
              const SizedBox(height: 8),
              _CopyRow(
                  label: 'macOS',
                  value: 'brew install cloudflared',
                  tooltip: 'Copy macOS command',
                  copied: _copied,
                  onCopy: _copy),
              _CopyRow(
                  label: 'Windows',
                  value: 'winget install Cloudflare.cloudflared',
                  tooltip: 'Copy Windows command',
                  copied: _copied,
                  onCopy: _copy),
              const SizedBox(height: 4),
              _noteText(palette, 'Waiting for cloudflared…'),
            ],
          ),
        ),
        _StepData(
          'Turn on the public link',
          done: false,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (starting) ...[
                const Row(
                  children: [
                    _PulseDot(),
                    SizedBox(width: 10),
                    Expanded(child: Text('Starting the public link…')),
                  ],
                ),
                const SizedBox(height: 8),
                if (!PocketNasMotion.reduced(context))
                  const LinearProgressIndicator(),
              ] else ...[
                if (failure != null) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline_rounded,
                          color: palette.danger, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(failure,
                            style: TextStyle(color: palette.danger)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton(
                  onPressed: _startTunnel,
                  child:
                      Text(failure != null ? 'Retry' : 'Turn on public link'),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _wifiFlow(BuildContext context, ConnectInfo info) {
    final addresses = _wifiAddresses(info);
    final main = addresses.first;
    final palette = PocketNasScope.of(context);
    return _SuccessPanel(
      key: const ValueKey('wifi-done'),
      steps: null,
      address: main,
      copied: _copied.contains(main),
      onCopy: _copy,
      note: 'Your phone must be on the same Wi-Fi as this computer.',
      footer: addresses.length > 1
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _noteText(palette, 'Other addresses that work at home:'),
                const SizedBox(height: 6),
                for (final a in addresses.skip(1))
                  _CopyRow(
                      value: a,
                      tooltip: 'Copy $a',
                      copied: _copied,
                      onCopy: _copy),
              ],
            )
          : null,
      onFinish: () => Navigator.maybePop(context),
    );
  }
}

Widget _noteText(PocketNasPalette palette, String text) =>
    Text(text, style: TextStyle(color: palette.muted, fontSize: 13));

// ---- option card -------------------------------------------------------------

class _OptionCard extends StatelessWidget {
  const _OptionCard({
    super.key,
    required this.ringKey,
    required this.icon,
    required this.title,
    required this.description,
    required this.selected,
    required this.onTap,
    this.badge,
    this.disabledNote,
  });

  final Key ringKey;
  final IconData icon;
  final String title;
  final String description;
  final String? badge;
  final String? disabledNote;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final reduced = PocketNasMotion.reduced(context);
    final disabled = onTap == null;
    return Semantics(
      button: true,
      selected: selected,
      enabled: !disabled,
      label: title,
      child: ExcludeSemantics(
        child: Opacity(
          opacity: disabled ? 0.6 : 1,
          child: Pressable(
            onTap: onTap,
            borderRadius: PocketNasRadius.lg,
            child: AnimatedContainer(
              key: ringKey,
              duration: reduced ? Duration.zero : PocketNasMotion.medium,
              curve: PocketNasMotion.curve,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: selected ? palette.accentSoft : palette.surface,
                borderRadius: BorderRadius.circular(PocketNasRadius.lg),
                border: Border.all(
                  color: selected ? palette.accent : palette.line,
                  width: selected ? 2.5 : 1,
                ),
                boxShadow: palette.shadow,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: palette.accentSoft,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(icon, color: palette.accent, size: 26),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 16)),
                        if (badge != null) ...[
                          const SizedBox(height: 4),
                          _Badge(label: badge!),
                        ],
                        const SizedBox(height: 4),
                        Text(description,
                            style:
                                TextStyle(color: palette.muted, fontSize: 13)),
                        if (disabledNote != null) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Icon(Icons.info_outline,
                                  size: 14, color: palette.muted),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(disabledNote!,
                                    style: TextStyle(
                                        color: palette.muted,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700)),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedSwitcher(
                    duration: reduced ? Duration.zero : PocketNasMotion.fast,
                    transitionBuilder: (child, anim) =>
                        ScaleTransition(scale: anim, child: child),
                    child: selected
                        ? Icon(Icons.check_circle_rounded,
                            key: const ValueKey('on'),
                            color: palette.accent,
                            size: 26)
                        : Icon(Icons.radio_button_unchecked,
                            key: const ValueKey('off'),
                            color: palette.muted,
                            size: 26),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
          color: palette.accentSoft, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: 14, color: palette.accent),
          const SizedBox(width: 4),
          Text(label,
              style: TextStyle(
                  color: palette.accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

// ---- checklist ---------------------------------------------------------------

class _StepData {
  _StepData(this.title, {required this.done, this.body});
  final String title;
  final bool done;
  final Widget? body;
}

/// Vertical list of steps. The first step that is not done is "current": it
/// shows its details and a pulsing dot; finished steps show an animated check.
class _Checklist extends StatelessWidget {
  const _Checklist({super.key, required this.steps});
  final List<_StepData> steps;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final current = steps.indexWhere((s) => !s.done);
    final reduced = PocketNasMotion.reduced(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(PocketNasRadius.lg),
        border: Border.all(color: palette.line),
        boxShadow: palette.shadow,
      ),
      // Own Material so list tiles inside a step show ink above the card colour.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _StepMark(
                        index: i, done: steps[i].done, active: i == current),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(steps[i].title,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 15)),
                          Text(
                            steps[i].done
                                ? 'Done'
                                : i == current
                                    ? 'Waiting…'
                                    : 'Up next',
                            style: TextStyle(
                                color: steps[i].done
                                    ? palette.success
                                    : palette.muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w700),
                          ),
                          _grow(
                            reduced,
                            i == current && steps[i].body != null
                                ? Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: steps[i].body,
                                  )
                                : const SizedBox(width: double.infinity),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Animates a step's details opening and closing. AnimatedSize cannot take a
/// zero duration, so reduced motion swaps the child in at once instead.
Widget _grow(bool reduced, Widget child) => reduced
    ? child
    : AnimatedSize(
        duration: PocketNasMotion.medium,
        curve: PocketNasMotion.curve,
        alignment: Alignment.topCenter,
        child: child,
      );

/// The round marker for one step: a pulsing dot (waiting) or a check (done).
class _StepMark extends StatelessWidget {
  const _StepMark(
      {required this.index, required this.done, required this.active});
  final int index;
  final bool done;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final reduced = PocketNasMotion.reduced(context);
    final Widget mark = done
        ? TweenAnimationBuilder<double>(
            key: Key('step-$index-done'),
            tween: Tween(begin: 0.4, end: 1),
            duration: reduced ? Duration.zero : PocketNasMotion.medium,
            curve: Curves.easeOutBack,
            builder: (context, t, child) =>
                Transform.scale(scale: t, child: child),
            child: Container(
              width: 28,
              height: 28,
              decoration:
                  BoxDecoration(color: palette.success, shape: BoxShape.circle),
              child:
                  Icon(Icons.check_rounded, size: 18, color: palette.onAccent),
            ),
          )
        : Container(
            key: Key('step-$index-pending'),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                  color: active ? palette.accent : palette.muted, width: 2),
            ),
            alignment: Alignment.center,
            child: active
                ? const _PulseDot()
                : Icon(Icons.more_horiz_rounded,
                    size: 16, color: palette.muted),
          );
    return Semantics(
      label: done ? 'Done' : (active ? 'Waiting' : 'Up next'),
      child: ExcludeSemantics(
        child: AnimatedSwitcher(
          duration: reduced ? Duration.zero : PocketNasMotion.medium,
          child: mark,
        ),
      ),
    );
  }
}

/// A dot that pulses to say "waiting"; static under reduced motion.
class _PulseDot extends StatefulWidget {
  const _PulseDot();

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PocketNasMotion.reduced(context)) {
      _pulse.stop();
      _pulse.value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final size = 8 + 6 * _pulse.value;
        return Container(
          width: size,
          height: size,
          decoration:
              BoxDecoration(color: palette.accent, shape: BoxShape.circle),
        );
      },
    );
  }
}

// ---- shared bits -------------------------------------------------------------

/// A command or value on a raised strip, with an optional label and a copy button.
class _CopyRow extends StatelessWidget {
  const _CopyRow({
    required this.value,
    required this.tooltip,
    required this.copied,
    required this.onCopy,
    this.label,
  });

  final String? label;
  final String value;
  final String tooltip;
  final Set<String> copied;
  final Future<void> Function(String) onCopy;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final done = copied.contains(value);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
        decoration: BoxDecoration(
          color: palette.raised,
          borderRadius: BorderRadius.circular(PocketNasRadius.sm),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (label != null)
                    Text(label!,
                        style: TextStyle(
                            color: palette.muted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700)),
                  SelectableText(value, style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
            IconButton(
              tooltip: tooltip,
              visualDensity: VisualDensity.compact,
              onPressed: () => onCopy(value),
              icon: Icon(done ? Icons.check_rounded : Icons.copy_rounded,
                  size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

/// The last screen of every route: a success mark, the address to use, Copy
/// and a QR code of it.
class _SuccessPanel extends StatelessWidget {
  const _SuccessPanel({
    super.key,
    required this.steps,
    required this.address,
    required this.copied,
    required this.onCopy,
    required this.note,
    required this.onFinish,
    this.footer,
    this.error,
  });

  final Widget? steps;
  final String address;
  final bool copied;
  final Future<void> Function(String) onCopy;
  final String note;
  final Widget? footer;
  final String? error;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final reduced = PocketNasMotion.reduced(context);
    // The QR code is always dark on light so every scanner can read it.
    const qrPalette = PocketNasPalette.light;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (steps != null) ...[steps!, const SizedBox(height: 16)],
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(PocketNasRadius.lg),
            border: Border.all(color: palette.line),
            boxShadow: palette.shadow,
          ),
          child: Column(
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: reduced ? Duration.zero : PocketNasMotion.slow,
                curve: Curves.elasticOut,
                builder: (context, t, child) =>
                    Transform.scale(scale: t.clamp(0.0, 1.4), child: child),
                child: Semantics(
                  label: 'Success',
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                        color: palette.success, shape: BoxShape.circle),
                    child: Icon(Icons.check_rounded,
                        size: 34, color: palette.onAccent),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text("You're all set",
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text('Use this address in the Pocket NAS app on your phone.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: palette.muted, fontSize: 13)),
              const SizedBox(height: 14),
              SelectableText(
                address,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => onCopy(address),
                icon: Icon(copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 16),
                label: Text(copied ? 'Copied!' : 'Copy'),
              ).withTooltip('Copy address'),
              const SizedBox(height: 16),
              Semantics(
                image: true,
                label: 'QR code for $address',
                child: ExcludeSemantics(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: qrPalette.surface,
                      borderRadius: BorderRadius.circular(PocketNasRadius.sm),
                      border: Border.all(color: palette.line),
                    ),
                    child: QrImageView(
                      data: address,
                      size: 180,
                      padding: EdgeInsets.zero,
                      backgroundColor: qrPalette.surface,
                      eyeStyle: QrEyeStyle(
                          eyeShape: QrEyeShape.square, color: qrPalette.text),
                      dataModuleStyle: QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: qrPalette.text),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(note,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: palette.muted, fontSize: 13)),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(error!, style: TextStyle(color: palette.danger)),
              ],
              if (footer != null) ...[
                const SizedBox(height: 14),
                footer!,
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(onPressed: onFinish, child: const Text('Finish')),
      ],
    );
  }
}

extension on Widget {
  Widget withTooltip(String message) => Tooltip(message: message, child: this);
}
