import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/group_card.dart';
import '../widgets/motion.dart';

const _adminOnlyMessage = 'Only an admin can add or remove users.';

/// Plain-language text for a failed call: a 403 means a member tried an admin action.
String _messageFor(PocketNasApiException e) =>
    e.statusCode == 403 ? _adminOnlyMessage : e.message;

String _roleLabel(String role) =>
    role.isEmpty ? 'Member' : '${role[0].toUpperCase()}${role.substring(1)}';

/// Lists accounts and adds or removes them. Adding and removing needs an admin;
/// members can see the list but those actions are refused.
class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key, required this.api, this.currentUsername});

  final PocketNasApi api;

  /// The signed-in account, shown as “You” with no delete button.
  final String? currentUsername;

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  List<UserAccount>? _users;
  String? _error;
  String? _formError;
  String _role = 'member';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _users = null;
    });
    try {
      final users = await widget.api.listUsers();
      if (!mounted) return;
      setState(() => _users = users);
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _users = [];
        _error = _messageFor(e);
      });
    }
  }

  void _say(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _addUser() async {
    final username = _username.text.trim();
    final password = _password.text;
    final problem = username.isEmpty
        ? 'Enter a username.'
        : username.length > 64
            ? 'Username must be 64 characters or fewer.'
            : password.length < 8
                ? 'Password must be at least 8 characters.'
                : null;
    if (problem != null) {
      setState(() => _formError = problem);
      return;
    }
    setState(() {
      _formError = null;
      _busy = true;
    });
    try {
      final created =
          await widget.api.createUser(username, password, role: _role);
      if (!mounted) return;
      setState(() {
        _users = [...?_users, created];
        _busy = false;
      });
      _username.clear();
      _password.clear();
      setState(() => _role = 'member');
      _say('Added account “${created.username}”.');
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _say(_messageFor(e));
    }
  }

  Future<void> _delete(UserAccount user) async {
    final ok = await confirmAction(
      context,
      title: 'Delete user',
      message: 'Delete “${user.username}”? They will be signed out.',
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.deleteUser(user.id);
      if (!mounted) return;
      setState(() {
        _users = [...?_users]..removeWhere((u) => u.id == user.id);
        _busy = false;
      });
      _say('Deleted account “${user.username}”.');
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _say(_messageFor(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final users = _users;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Users'),
        actions: [
          IconButton(
              tooltip: 'Refresh users',
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: ContentFrame(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(_error!, style: TextStyle(color: palette.danger)),
            ),
          Expanded(
            child: users == null
                ? ListView(
                    padding: const EdgeInsets.all(12),
                    children: [
                      for (var i = 0; i < 4; i++)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 10),
                          child:
                              Skeleton(height: 68, radius: PocketNasRadius.md),
                        ),
                    ],
                  )
                : users.isEmpty
                    ? const Center(
                        child: SingleChildScrollView(
                          child: EmptyState(
                            kind: EmptyKind.folder,
                            message: 'No accounts yet.',
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                        itemCount: users.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, i) => _row(users[i]),
                      ),
          ),
          _form(palette),
        ],
      )),
    );
  }

  Widget _row(UserAccount user) {
    final palette = PocketNasScope.of(context);
    final meta = [
      'Role: ${_roleLabel(user.role)}',
      if (user.createdAt.isNotEmpty) 'Added ${timeAgo(user.createdAt)}',
    ].join(' · ');
    final isYou = user.username == widget.currentUsername;
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PocketNasRadius.md),
        side: BorderSide(color: palette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
              color: palette.raised,
              borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
          child: Icon(
            Icons.person_outline,
            color: palette.accent,
            size: 22,
          ),
        ),
        title: Text(user.username,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(meta,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.muted, fontSize: 12)),
        trailing: isYou
            ? StatusChip(label: 'You', color: palette.success)
            : IconButton(
                tooltip: 'Delete ${user.username}',
                onPressed: _busy ? null : () => _delete(user),
                color: palette.danger,
                icon: const Icon(Icons.delete_outline),
              ),
      ),
    );
  }

  Widget _form(PocketNasPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Material(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PocketNasRadius.md),
          side: BorderSide(color: palette.line),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Add account',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 10),
              TextField(
                controller: _username,
                decoration: const InputDecoration(labelText: 'Username'),
                textInputAction: TextInputAction.next,
                autocorrect: false,
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _password,
                decoration: const InputDecoration(labelText: 'Password'),
                obscureText: true,
                onSubmitted: (_) => _busy ? null : _addUser(),
              ),
              const SizedBox(height: 10),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'member', label: Text('Member')),
                  ButtonSegment(value: 'admin', label: Text('Admin')),
                ],
                selected: {_role},
                onSelectionChanged: _busy
                    ? null
                    : (selection) => setState(() => _role = selection.single),
              ),
              if (_formError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_formError!,
                      style: TextStyle(color: palette.danger)),
                ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _busy ? null : _addUser,
                child: _busy
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: palette.onAccent),
                      )
                    : const Text('Add user'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
