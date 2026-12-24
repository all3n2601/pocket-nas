import 'package:flutter/material.dart';

import '../backup/android_background.dart';
import '../backup/backup_runner.dart';
import '../photo/photo_roll_scanner.dart';
import '../services/app_preferences.dart';
import '../services/pocket_nas_api.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/backup_ring.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({
    super.key,
    required this.api,
    required this.preferences,
  });

  final PocketNasApi api;
  final AppPreferences preferences;

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  late bool _wifiOnly;
  late TextEditingController _deviceNameController;
  BackupProgress? _progress;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _wifiOnly = widget.preferences.wifiOnly;
    _deviceNameController =
        TextEditingController(text: widget.preferences.deviceName);
  }

  @override
  void dispose() {
    _deviceNameController.dispose();
    super.dispose();
  }

  Future<void> _toggleWifi(bool value) async {
    setState(() => _wifiOnly = value);
    await widget.preferences.setWifiOnly(value);
    await refreshAndroidBackgroundConstraints(value);
  }

  Future<void> _saveDeviceName() async {
    await widget.preferences.setDeviceName(_deviceNameController.text.trim());
  }

  Future<void> _runBackup() async {
    await _saveDeviceName();
    setState(() {
      _running = true;
      _progress = null;
    });
    final runner = BackupRunner(api: widget.api, preferences: widget.preferences);
    final result = await runner.run(
      onProgress: (p) {
        if (mounted) {
          setState(() => _progress = p);
        }
      },
    );
    if (mounted) {
      setState(() {
        _progress = result;
        _running = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final supported = photoRollSupported;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        BackupStatusCard(progress: _progress, running: _running),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(PocketNasRadius.lg),
            border: Border.all(color: palette.line),
          ),
          child: Text(
            'Backup copies new photos and videos from your camera roll into the '
            'backup folder on your Pocket NAS server. Your originals stay on this device. '
            'Nothing is uploaded until you run a backup (or the scheduled Android task runs).',
            style: TextStyle(color: palette.muted, height: 1.45),
          ),
        ),
        const SizedBox(height: 16),
        if (!supported)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'The camera roll is not available on this desktop. Use the mobile or macOS app to back up photos.',
              style: TextStyle(color: palette.muted),
            ),
          ),
        SwitchListTile(
          title: const Text('Wi‑Fi only'),
          subtitle: Text('When on, backup runs only on Wi‑Fi or Ethernet.', style: TextStyle(color: palette.muted)),
          value: _wifiOnly,
          onChanged: supported ? _toggleWifi : null,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _deviceNameController,
          enabled: supported,
          decoration: const InputDecoration(
            labelText: 'Device name',
            helperText: 'Used for folder names on the server',
          ),
          onSubmitted: (_) => _saveDeviceName(),
        ),
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: !supported || _running ? null : _runBackup,
          child: _running
              ? SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2, color: palette.onAccent),
                )
              : const Text('Run backup now'),
        ),
      ],
    );
  }
}

/// Shows where a backup run stands: a ring plus one or two lines of detail.
class BackupStatusCard extends StatelessWidget {
  const BackupStatusCard({super.key, required this.progress, required this.running});

  final BackupProgress? progress;
  final bool running;

  double? get _ringValue {
    final p = progress;
    if (p == null) return running ? null : 0;
    if (p.total > 0) return p.completed / p.total;
    return p.finished ? 1 : (running ? null : 0);
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final p = progress;
    final value = _ringValue;

    final lines = <Widget>[];
    void line(String text, {Color? color, bool strong = false}) {
      lines.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: color ?? palette.muted, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, fontSize: strong ? 17 : 14),
        ),
      ));
    }

    if (p == null) {
      line(running ? 'Preparing…' : 'Ready when you are.', color: palette.text, strong: true);
    } else if (p.blockedMessage != null) {
      line(p.blockedMessage!, color: palette.danger);
    } else if (p.total > 0) {
      line('${p.completed} of ${p.total} uploaded', color: palette.text, strong: true);
      if (p.currentFilename != null) line(p.currentFilename!);
    } else if (p.finished) {
      line('Everything is already backed up.', color: palette.text, strong: true);
    } else {
      line('Preparing…', color: palette.text, strong: true);
    }
    if (p?.lastError != null) line('Last error: ${p!.lastError}', color: palette.danger);

    final done = value != null && value >= 1;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(PocketNasRadius.lg),
        border: Border.all(color: palette.line),
        boxShadow: palette.shadow,
      ),
      child: Row(
        children: [
          BackupRing(
            value: value,
            size: 104,
            child: Icon(
              done ? Icons.check_rounded : Icons.cloud_upload_outlined,
              color: done ? palette.success : palette.muted,
              size: 32,
            ),
          ),
          const SizedBox(width: 18),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: lines)),
        ],
      ),
    );
  }
}
