import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/motion.dart';

/// Lists share and upload links with copy and revoke actions.
class ShareLinksScreen extends StatefulWidget {
  const ShareLinksScreen({super.key, required this.api, this.copyText});

  final PocketNasApi api;

  /// Replaces the system clipboard in tests.
  final Future<void> Function(String text)? copyText;

  @override
  State<ShareLinksScreen> createState() => _ShareLinksScreenState();
}

class _ShareLinksScreenState extends State<ShareLinksScreen> {
  List<ShareLink>? _links;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _links = null;
    });
    try {
      final links = await widget.api.listShareLinks();
      if (!mounted) return;
      setState(() => _links = links);
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _links = [];
        _error = e.message;
      });
    }
  }

  Future<void> _copy(ShareLink link) async {
    final url = widget.api.publicLinkUrl(link);
    try {
      final copy = widget.copyText ??
          (text) => Clipboard.setData(ClipboardData(text: text));
      await copy(url);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Copied link.')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Could not copy link.')));
    }
  }

  Future<void> _revoke(ShareLink link) async {
    final ok = await confirmAction(
      context,
      title: 'Revoke link',
      message:
          'Revoke the link for “${link.path.isEmpty ? link.shareName : link.path}”?',
      confirmLabel: 'Revoke',
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.deleteShareLink(link.token);
      if (!mounted) return;
      setState(() {
        _links = [...?_links]..removeWhere((l) => l.token == link.token);
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Revoked link.')));
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final links = _links;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Share links'),
        actions: [
          IconButton(
              tooltip: 'Refresh links',
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: ContentFrame(child: links == null
          ? ListView(
              padding: const EdgeInsets.all(12),
              children: [
                for (var i = 0; i < 4; i++)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Skeleton(height: 68, radius: PocketNasRadius.md),
                  ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child:
                        Text(_error!, style: TextStyle(color: palette.danger)),
                  ),
                Expanded(
                  child: links.isEmpty
                      ? const Center(
                          child: SingleChildScrollView(
                            child: EmptyState(
                              kind: EmptyKind.folder,
                              message:
                                  'No share links yet. Open a file or folder’s actions and tap Share link.',
                              hint:
                                  'A link lets someone without an account download it. You choose when it expires, and you can switch it off here at any time.',
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                          itemCount: links.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, i) => _row(links[i]),
                        ),
                ),
              ],
            )),
    );
  }

  Widget _row(ShareLink link) {
    final palette = PocketNasScope.of(context);
    final meta = [
      link.isUpload ? 'upload' : 'download',
      if (link.hasPassword) 'password',
      '${link.downloads} downloads',
      if (link.createdAt.isNotEmpty) timeAgo(link.createdAt),
      if (link.expiresAt != null && link.expiresAt!.isNotEmpty)
        'expires in ${daysLeft(link.expiresAt!)}d',
    ].join(' · ');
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
            link.isUpload ? Icons.upload_file_rounded : Icons.download_rounded,
            color: palette.accent,
            size: 22,
          ),
        ),
        title: Text(link.target,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(meta,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.muted, fontSize: 12)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () => _copy(link),
              child: const Text('Copy'),
            ),
            IconButton(
              tooltip: 'Revoke link for ${link.target}',
              onPressed: () => _revoke(link),
              color: palette.danger,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ),
    );
  }
}
