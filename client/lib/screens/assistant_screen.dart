import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';

class _ChatMessage {
  _ChatMessage({
    required this.role,
    required this.text,
    this.matches = const [],
    this.proposals = const [],
    this.summary = '',
  });

  final String role; // 'user' | 'assistant'
  final String text;
  final List<AiMatch> matches;
  final List<AiProposedOp> proposals;

  /// The prompt that produced [proposals]; used as the batch summary.
  final String summary;

  String? batchId;
  bool canUndo = false;
  bool applied = false;
  bool undone = false;
  bool busy = false;
}

/// Chat with the server-side assistant, plus provider/key settings.
///
/// A stored API key is never shown: the settings sheet only ever displays
/// whether one exists, and the key field starts blank.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key, required this.api});

  final PocketNasApi api;

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final _prompt = TextEditingController();
  final _scroll = ScrollController();
  List<PocketNasShare> _shares = const [];
  AiSettings? _settings;
  String? _error;
  bool _sending = false;

  /// Only an owner or admin may change the provider, base URL or key.
  bool _isAdmin = false;
  final List<_ChatMessage> _messages = [
    _ChatMessage(
      role: 'assistant',
      text:
          'Ask me to find files, summarize what\'s in your enabled shares, or suggest how to organize folders. Every share starts disabled until you opt it in AI settings.',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _prompt.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait<dynamic>([
        widget.api.listShares(),
        widget.api.aiSettings(),
      ]);
      var isAdmin = false;
      try {
        isAdmin = (await widget.api.me()).isAdmin;
      } on PocketNasApiException {
        // Unknown role: leave the editor hidden. The server enforces it anyway.
      }
      if (!mounted) return;
      setState(() {
        _shares = results[0] as List<PocketNasShare>;
        _settings = results[1] as AiSettings;
        _isAdmin = isAdmin;
        _error = null;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    }
  }

  void _say(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _send() async {
    final q = _prompt.text.trim();
    if (q.isEmpty || _sending) return;
    setState(() {
      _messages.add(_ChatMessage(role: 'user', text: q));
      _sending = true;
    });
    _prompt.clear();
    _scrollToBottom();
    try {
      final res = await widget.api.aiChat(q);
      if (!mounted) return;
      setState(() {
        _messages.add(_ChatMessage(
          role: 'assistant',
          text: res.reply,
          matches: res.matches,
          proposals: res.proposals,
          summary: q,
        ));
        _sending = false;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _messages.add(_ChatMessage(role: 'assistant', text: e.message));
        _sending = false;
      });
    }
    _scrollToBottom();
  }

  Future<void> _approve(_ChatMessage message) async {
    setState(() => message.busy = true);
    try {
      final result = await widget.api.applyAiBatch(
        summary:
            message.summary.isNotEmpty ? message.summary : 'Assistant proposal',
        ops: message.proposals,
      );
      if (!mounted) return;
      setState(() {
        message.batchId = result.id;
        message.canUndo = result.canUndo;
        message.applied = true;
      });
      _say('Applied ${result.executed.length} '
          '${result.executed.length == 1 ? 'change' : 'changes'}.');
    } on PocketNasApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => message.busy = false);
    }
  }

  Future<void> _undo(_ChatMessage message) async {
    final id = message.batchId;
    if (id == null) return;
    setState(() => message.busy = true);
    try {
      await widget.api.undoAiBatch(id);
      if (!mounted) return;
      setState(() => message.undone = true);
      _say('Batch undone.');
    } on PocketNasApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => message.busy = false);
    }
  }

  Future<void> _openSettings() async {
    final settings = _settings;
    if (settings == null) {
      await _load();
      if (!mounted || _settings == null) return;
    }
    final notice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AiSettingsSheet(
        api: widget.api,
        shares: _shares,
        settings: _settings!,
      ),
    );
    if (!mounted) return;
    if (notice != null) _say(notice);
    await _load();
  }

  String _shareName(int id) {
    for (final s in _shares) {
      if (s.id == id) return s.name;
    }
    return 'Share $id';
  }

  String _opText(AiProposedOp op) {
    final share = _shareName(op.shareId);
    switch (op.op) {
      case 'mkdir':
        return 'Create folder: $share/${op.path}';
      case 'rename':
        return 'Rename: $share/${op.path} → ${op.to ?? ''}';
      case 'trash':
        return 'Move to trash: $share/${op.path}';
      default:
        final to = op.to;
        return to == null || to.isEmpty
            ? '${op.op}: $share/${op.path}'
            : '${op.op}: $share/${op.path} → $to';
    }
  }

  IconData _opIcon(String op) {
    switch (op) {
      case 'mkdir':
        return Icons.create_new_folder_outlined;
      case 'rename':
        return Icons.drive_file_rename_outline;
      case 'trash':
        return Icons.delete_outline;
      default:
        return Icons.swap_horiz_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Assistant'),
        actions: [
          if (_isAdmin)
            IconButton(
              tooltip: 'AI settings',
              onPressed: _openSettings,
              icon: const Icon(Icons.tune_rounded),
            ),
        ],
      ),
      body: ContentFrame(child: Column(
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child:
                        Text(_error!, style: TextStyle(color: palette.danger)),
                  ),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            ),
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              children: [
                for (final m in _messages) _bubble(m),
                if (_sending)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('Thinking…',
                        style: TextStyle(color: palette.muted)),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(top: BorderSide(color: palette.line)),
              ),
              padding: EdgeInsets.fromLTRB(
                  12, 10, 12, 10 + MediaQuery.of(context).viewInsets.bottom),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('ai-prompt'),
                      controller: _prompt,
                      textInputAction: TextInputAction.send,
                      decoration: const InputDecoration(
                        hintText:
                            'Find my 2026 tax PDFs or summarize recent docs…',
                      ),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed:
                        _sending || _prompt.text.trim().isEmpty ? null : _send,
                    child: Text(_sending ? 'Thinking…' : 'Ask'),
                  ),
                ],
              ),
            ),
          ),
        ],
      )),
    );
  }

  Widget _bubble(_ChatMessage m) {
    final palette = PocketNasScope.of(context);
    final isUser = m.role == 'user';
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.88),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isUser ? palette.accent : palette.surface,
          borderRadius: BorderRadius.circular(PocketNasRadius.md),
          border: isUser ? null : Border.all(color: palette.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              m.text,
              style: TextStyle(color: isUser ? palette.onAccent : palette.text),
            ),
            if (!isUser && m.matches.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final hit in m.matches.take(6))
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text('${hit.shareName}/${hit.name}'),
                    ),
                ],
              ),
            ],
            if (!isUser && m.proposals.isNotEmpty) _proposals(m, palette),
          ],
        ),
      ),
    );
  }

  Widget _proposals(_ChatMessage m, PocketNasPalette palette) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(color: palette.line, height: 1),
          const SizedBox(height: 8),
          Text(
            'Proposed changes (${m.proposals.length})',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          for (final op in m.proposals)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(_opIcon(op.op), size: 18, color: palette.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(_opText(op)),
                        if (op.reason.isNotEmpty)
                          Text(op.reason,
                              style: TextStyle(
                                  color: palette.muted, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          if (m.undone)
            Text('Undone', style: TextStyle(color: palette.muted))
          else if (m.applied) ...[
            Text('Applied',
                style: TextStyle(
                    color: palette.success, fontWeight: FontWeight.w700)),
            if (m.canUndo)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: OutlinedButton(
                  onPressed: m.busy ? null : () => _undo(m),
                  child: m.busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Undo'),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('This batch cannot be undone.',
                    style: TextStyle(color: palette.muted, fontSize: 12)),
              ),
          ] else
            FilledButton(
              onPressed: m.busy ? null : () => _approve(m),
              child: m.busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Approve'),
            ),
        ],
      ),
    );
  }
}

const _fallbackProviders = <AiProviderOption>[
  AiProviderOption(id: 'openai', label: 'OpenAI', defaultModel: 'gpt-4o-mini'),
  AiProviderOption(
      id: 'anthropic',
      label: 'Anthropic',
      defaultModel: 'claude-3-5-sonnet-latest'),
  AiProviderOption(
      id: 'gemini', label: 'Google Gemini', defaultModel: 'gemini-2.0-flash'),
  AiProviderOption(
      id: 'compatible',
      label: 'OpenAI-compatible (Ollama / LM Studio)',
      defaultModel: 'llama3.2'),
];

/// Provider, key and per-share opt-in sheet. Pops with a notice string on success.
class _AiSettingsSheet extends StatefulWidget {
  const _AiSettingsSheet({
    required this.api,
    required this.shares,
    required this.settings,
  });

  final PocketNasApi api;
  final List<PocketNasShare> shares;
  final AiSettings settings;

  @override
  State<_AiSettingsSheet> createState() => _AiSettingsSheetState();
}

class _AiSettingsSheetState extends State<_AiSettingsSheet> {
  late String _provider;
  late final TextEditingController _model;
  late final TextEditingController _baseUrl;
  final _apiKey = TextEditingController();
  late Set<int> _allowed;
  bool _saving = false;

  List<AiProviderOption> get _providers => widget.settings.providers.isEmpty
      ? _fallbackProviders
      : widget.settings.providers;

  @override
  void initState() {
    super.initState();
    _provider = widget.settings.provider;
    _model = TextEditingController(text: widget.settings.model);
    _baseUrl = TextEditingController(text: widget.settings.baseUrl);
    _allowed = widget.settings.allowedShareIds.toSet();
  }

  @override
  void dispose() {
    _model.dispose();
    _baseUrl.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  void _onProviderChanged(String? value) {
    if (value == null) return;
    setState(() {
      _provider = value;
      for (final p in _providers) {
        if (p.id == value) _model.text = p.defaultModel;
      }
    });
  }

  Future<void> _save({bool clearKey = false}) async {
    // The saved key is tied to the provider and base URL it was saved for, so changing either
    // needs a fresh key (or removing the old one): the old key never goes to a new place.
    final settings = widget.settings;
    final baseUrl = _provider == 'compatible' ? _baseUrl.text.trim() : '';
    final targetChanged =
        _provider != settings.provider || baseUrl != settings.baseUrl;
    if (!clearKey &&
        settings.hasApiKey &&
        targetChanged &&
        _apiKey.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('You changed the provider or base URL. Enter a new API '
            'key, or remove the saved key.'),
      ));
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.api.putAiSettings(
        provider: _provider,
        model: _model.text.trim(),
        baseUrl: _baseUrl.text.trim(),
        apiKey: clearKey ? null : _apiKey.text,
        allowedShareIds: _allowed.toList()..sort(),
        clearKey: clearKey,
      );
      if (!mounted) return;
      Navigator.of(context).pop(clearKey
          ? 'Saved API key removed.'
          : 'AI settings saved. Keys are stored encrypted on this server and never sent back.');
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final settings = widget.settings;
    if (!_providers.any((p) => p.id == _provider) && _providers.isNotEmpty) {
      _provider = _providers.first.id;
    }
    return ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            16, 12, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.line,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text('Provider & privacy',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Keys are encrypted locally on disk and never logged or echoed.',
              style: TextStyle(color: palette.muted),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _provider,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Provider'),
              items: [
                for (final p in _providers)
                  DropdownMenuItem(
                      value: p.id,
                      child: Text(p.label,
                          maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _saving ? null : _onProviderChanged,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('ai-model'),
              controller: _model,
              decoration: const InputDecoration(labelText: 'Model'),
            ),
            if (_provider == 'compatible') ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('ai-base-url'),
                controller: _baseUrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Base URL',
                  hintText: 'http://127.0.0.1:11434/v1',
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const Key('ai-api-key'),
              controller: _apiKey,
              obscureText: true,
              decoration: InputDecoration(
                labelText: settings.hasApiKey
                    ? 'Replace API key (leave blank to keep)'
                    : 'API key',
                hintText: settings.hasApiKey ? '••••••••••••' : 'sk-…',
                helperText:
                    'Stored encrypted on the server; never sent back to this app.',
              ),
            ),
            const SizedBox(height: 14),
            Text('Allowed shares (all off by default)',
                style: TextStyle(color: palette.muted)),
            if (widget.shares.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Add a share in Settings first.',
                    style: TextStyle(color: palette.muted)),
              )
            else
              for (final share in widget.shares)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(share.name),
                  value: _allowed.contains(share.id),
                  onChanged: _saving
                      ? null
                      : (on) => setState(() {
                            if (on) {
                              _allowed.add(share.id);
                            } else {
                              _allowed.remove(share.id);
                            }
                          }),
                ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _saving ? null : () => _save(),
              child: Text(_saving ? 'Saving…' : 'Save AI settings'),
            ),
            if (settings.hasApiKey) ...[
              const SizedBox(height: 4),
              TextButton(
                onPressed: _saving ? null : () => _save(clearKey: true),
                style: TextButton.styleFrom(foregroundColor: palette.danger),
                child: const Text('Remove saved API key'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
