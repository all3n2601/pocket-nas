import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/group_card.dart';
import '../widgets/responsive.dart';
import 'activity_screen.dart';
import 'assistant_screen.dart';
import 'connect_screen.dart';
import 'devices_screen.dart';
import 'users_screen.dart';
import 'disk_health_screen.dart';

Widget _wideAlign(BuildContext context, Widget child) =>
    context.isWideWindow ? Align(alignment: Alignment.centerLeft, child: child) : child;

/// Account, appearance, folders and devices in one place. Folders are read-only here; they are
/// added, renamed and removed from the web page on the computer that hosts them.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.api,
    required this.username,
    required this.dark,
    required this.onToggleTheme,
    required this.showIntro,
    required this.onToggleIntro,
    required this.onSignOut,
    required this.signingOut,
    required this.active,
  });

  final PocketNasApi api;
  final String username;
  final bool dark;
  final VoidCallback onToggleTheme;

  /// Whether the launch intro animation is on, and how to flip it.
  final bool showIntro;
  final VoidCallback onToggleIntro;
  final VoidCallback onSignOut;
  final bool signingOut;

  /// True while this tab is showing; the lists reload each time it becomes true.
  final bool active;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<PocketNasShare>? _shares;
  String? _sharesError;
  final _devicesKey = GlobalKey<DevicesSectionState>();

  @override
  void initState() {
    super.initState();
    _loadShares();
  }

  @override
  void didUpdateWidget(SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) _loadShares();
  }

  Future<void> _loadShares() async {
    try {
      final shares = await widget.api.listShares();
      if (!mounted) return;
      setState(() {
        _shares = shares;
        _sharesError = null;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _shares ??= [];
        _sharesError = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final titleStyle = Theme.of(context).textTheme.titleLarge;
    final initial = widget.username.isEmpty
        ? '?'
        : widget.username.substring(0, 1).toUpperCase();
    final shares = _shares;
    return RefreshIndicator(
      onRefresh: () => Future.wait([
        _loadShares(),
        _devicesKey.currentState?.reload() ?? Future<void>.value()
      ]),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          GroupCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: palette.accent,
                          child: Text(initial,
                              style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(widget.username,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 18)),
                              Text(widget.api.baseUrl,
                                  style: TextStyle(
                                      color: palette.muted, fontSize: 13)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (widget.signingOut)
                      const Center(
                          child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2)))
                    else
                      // Stretched on a phone; a natural-width button on a wide window.
                      _wideAlign(
                          context,
                          OutlinedButton(
                              onPressed: widget.onSignOut,
                              child: const Text('Sign out'))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text('Appearance', style: titleStyle),
          const SizedBox(height: 10),
          GroupCard(
            children: [
              SwitchListTile(
                title: const Text('Dark mode'),
                value: widget.dark,
                onChanged: (_) => widget.onToggleTheme(),
              ),
              SwitchListTile(
                title: const Text('Show intro animation'),
                subtitle: const Text('Plays when the app opens'),
                value: widget.showIntro,
                onChanged: (_) => widget.onToggleIntro(),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text('System', style: titleStyle),
          const SizedBox(height: 10),
          GroupCard(
            children: [
              ListTile(
                leading: const Icon(Icons.health_and_safety_outlined),
                title: const Text('Disk health'),
                subtitle: const Text('Storage, alerts, and snapshot status'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => DiskHealthScreen(api: widget.api),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text('Folders', style: titleStyle),
          const SizedBox(height: 10),
          if (_sharesError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('Could not load folders: $_sharesError',
                  style: TextStyle(color: palette.danger)),
            ),
          if (shares == null)
            const LinearProgressIndicator()
          else if (shares.isEmpty)
            Text(
                _sharesError == null
                    ? 'No folders yet. Add one from the web page.'
                    : '',
                style: TextStyle(color: palette.muted))
          else
            GroupCard(
              children: [
                for (final share in shares)
                  GroupRow(
                    icon: Icons.folder_outlined,
                    title: share.name,
                    subtitle: share.path,
                    subtitleMaxLines: null,
                    trailing: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StatusChip(
                            label: share.online ? 'Online' : 'Offline',
                            color: share.online
                                ? palette.success
                                : palette.danger),
                        const SizedBox(height: 4),
                        Text(share.writable ? 'Can edit' : 'Read only',
                            style:
                                TextStyle(color: palette.muted, fontSize: 12)),
                      ],
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 24),
          Text('People & safety', style: titleStyle),
          const SizedBox(height: 10),
          GroupCard(
            children: [
              ListTile(
                leading: Icon(Icons.people_outline, color: palette.accent),
                title: const Text('Users'),
                subtitle: Text('Accounts and roles',
                    style: TextStyle(color: palette.muted, fontSize: 13)),
                trailing: Icon(Icons.chevron_right, color: palette.muted),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => UsersScreen(
                        api: widget.api, currentUsername: widget.username))),
              ),
              ListTile(
                leading:
                    Icon(Icons.receipt_long_outlined, color: palette.accent),
                title: const Text('Activity log'),
                subtitle: Text('Recent account and file activity',
                    style: TextStyle(color: palette.muted, fontSize: 13)),
                trailing: Icon(Icons.chevron_right, color: palette.muted),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => ActivityScreen(api: widget.api))),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text('Connect & assistant', style: titleStyle),
          const SizedBox(height: 10),
          GroupCard(
            children: [
              InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => ConnectScreen(api: widget.api)),
                ),
                child: const GroupRow(
                  icon: Icons.link_rounded,
                  title: 'Connect',
                  subtitle: 'Server addresses for other devices',
                  trailing: Icon(Icons.chevron_right_rounded),
                ),
              ),
              InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => AssistantScreen(api: widget.api)),
                ),
                child: const GroupRow(
                  icon: Icons.auto_awesome_outlined,
                  title: 'Assistant',
                  subtitle: 'Ask about your files, with your own AI key',
                  trailing: Icon(Icons.chevron_right_rounded),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          DevicesSection(
              key: _devicesKey, api: widget.api, active: widget.active),
        ],
      ),
    );
  }
}
