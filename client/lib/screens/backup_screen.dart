import 'package:flutter/material.dart';

import '../backup/android_background.dart';
import '../backup/backup_runner.dart';
import '../photo/photo_roll_scanner.dart';
import '../services/app_preferences.dart';
import '../services/hearth_api.dart';
import '../theme/hearth_theme.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({
    super.key,
    required this.api,
    required this.preferences,
  });

  final HearthApi api;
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
    final supported = photoRollSupported;
    final progress = _progress;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: HearthScope.of(context).card,
            borderRadius: BorderRadius.circular(18),
          ),
          child: const Text(
            'Backup copies new photos and videos from your camera roll into the '
            'backup folder on your Hearth server. Your originals stay on this device. '
            'Nothing is uploaded until you run a backup (or the scheduled Android task runs).',
            style: TextStyle(color: HearthColors.muted, height: 1.45),
          ),
        ),
        const SizedBox(height: 20),
        if (!supported)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'The camera roll is not available on this desktop. '
                'Use the mobile or macOS app to back up photos.',
                style: TextStyle(color: HearthColors.muted),
              ),
            ),
          ),
        SwitchListTile(
          title: const Text('Wi‑Fi only'),
          subtitle: const Text(
            'When on, backup runs only on Wi‑Fi or Ethernet.',
            style: TextStyle(color: HearthColors.muted),
          ),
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
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Run backup now'),
        ),
        if (progress != null) ...[
          const SizedBox(height: 24),
          if (progress.blockedMessage != null)
            Text(
              progress.blockedMessage!,
              style: const TextStyle(color: HearthColors.danger),
            )
          else if (progress.total > 0) ...[
            Text(
              '${progress.completed} of ${progress.total} uploaded',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (progress.currentFilename != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  progress.currentFilename!,
                  style: const TextStyle(color: HearthColors.muted),
                ),
              ),
          ] else if (progress.finished)
            const Text(
              'Everything is already backed up.',
              style: TextStyle(color: HearthColors.muted),
            ),
          if (progress.lastError != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Last error: ${progress.lastError}',
                style: const TextStyle(color: HearthColors.danger),
              ),
            ),
        ],
      ],
    );
  }
}