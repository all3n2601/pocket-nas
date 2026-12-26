import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/empty_state.dart';
import '../widgets/motion.dart';

/// The server's activity log: who did what, newest first.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key, required this.api});

  final PocketNasApi api;

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  List<ActivityEvent>? _events;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _events = null;
    });
    try {
      final events = await widget.api.listActivity();
      if (!mounted) return;
      setState(() => _events = events);
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _events = [];
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final events = _events;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Activity log'),
        actions: [
          IconButton(
              tooltip: 'Refresh activity',
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: ContentFrame(child: events == null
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
                  child: events.isEmpty
                      ? const Center(
                          child: SingleChildScrollView(
                            child: EmptyState(
                              kind: EmptyKind.folder,
                              message:
                                  'No events logged yet. File moves, share links, and user actions appear here.',
                              hint:
                                  'Move a file or create a share link and it shows up in this list.',
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                          itemCount: events.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, i) => _row(events[i]),
                        ),
                ),
              ],
            )),
    );
  }

  Widget _row(ActivityEvent event) {
    final palette = PocketNasScope.of(context);
    final subtitle = [
      if (event.target.isNotEmpty) event.target,
      if (event.detail.isNotEmpty) event.detail,
    ].join(' — ');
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
            Icons.receipt_long_outlined,
            color: palette.accent,
            size: 22,
          ),
        ),
        title: Text('${event.actor} · ${event.action}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: subtitle.isEmpty
            ? null
            : Text(subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.muted, fontSize: 12)),
        trailing: event.createdAt.isEmpty
            ? null
            : Text(timeAgo(event.createdAt),
                style: TextStyle(color: palette.muted, fontSize: 12)),
      ),
    );
  }
}
