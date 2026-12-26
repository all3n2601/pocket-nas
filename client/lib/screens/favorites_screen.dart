import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/format.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/file_thumb.dart';
import '../widgets/motion.dart';
import '../widgets/tag_dot.dart';

/// Lists starred items and items grouped by tag. Tapping an item pops with that
/// item so the Files screen can open its folder.
class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({super.key, required this.api});

  final PocketNasApi api;

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  List<FavoriteItem>? _favorites;
  List<Tag>? _tags;
  int? _activeTagId;
  List<FavoriteItem>? _tagItems;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() {
      _error = null;
      _favorites = null;
      _tags = null;
    });
    try {
      final results = await Future.wait<Object>([
        widget.api.listFavorites(),
        widget.api.listTags(),
      ]);
      if (!mounted) return;
      setState(() {
        _favorites = results[0] as List<FavoriteItem>;
        _tags = results[1] as List<Tag>;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _favorites ??= [];
        _tags ??= [];
        _error = e.message;
      });
    }
  }

  Future<void> _selectTag(int? id) async {
    setState(() {
      _activeTagId = id;
      _tagItems = null;
      _error = null;
    });
    if (id == null) return;
    try {
      final result = await widget.api.listTagItems(id);
      if (!mounted || _activeTagId != id) return;
      setState(() => _tagItems = result.items);
    } on PocketNasApiException catch (e) {
      if (!mounted || _activeTagId != id) return;
      setState(() {
        _tagItems = [];
        _error = e.message;
      });
    }
  }

  Future<void> _createTag() async {
    final palette = PocketNasScope.of(context);
    final controller = TextEditingController();
    final created = await showDialog<({String name, String color})>(
      context: context,
      builder: (ctx) {
        var color = 'cobalt';
        return StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: const Text('New tag'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  maxLength: 40,
                  decoration: const InputDecoration(hintText: 'Tag name'),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final c in tagColorNames)
                      Tooltip(
                        message: 'Color $c',
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => setLocal(() => color = c),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: tagColor(c),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: color == c
                                    ? palette.text
                                    : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              TextButton(
                onPressed: () => Navigator.pop(
                    ctx, (name: controller.text.trim(), color: color)),
                child: const Text('Create'),
              ),
            ],
          ),
        );
      },
    );
    if (created == null || created.name.isEmpty) return;
    try {
      final tag =
          await widget.api.createTag(created.name, color: created.color);
      if (!mounted) return;
      setState(() {
        final next = [
          ...?_tags,
          tag
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        _tags = next;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Created tag “${tag.name}”.')));
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _deleteTag(Tag tag) async {
    final ok = await confirmAction(
      context,
      title: 'Delete tag',
      message: 'Delete tag “${tag.name}”?',
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.deleteTag(tag.id);
      if (!mounted) return;
      setState(() {
        _tags = [...?_tags]..removeWhere((t) => t.id == tag.id);
        if (_activeTagId == tag.id) {
          _activeTagId = null;
          _tagItems = null;
        }
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Deleted tag “${tag.name}”.')));
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _unstar(FavoriteItem item) async {
    try {
      await widget.api.removeFavorite(item.shareId, item.path);
      if (!mounted) return;
      setState(() {
        _favorites = [
          ...?_favorites
        ]..removeWhere((f) => f.shareId == item.shareId && f.path == item.path);
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _untag(FavoriteItem item) async {
    final tagId = _activeTagId;
    if (tagId == null) return;
    try {
      await widget.api.removeTagItem(tagId, item.shareId, item.path);
      if (!mounted) return;
      setState(() {
        _tagItems = [
          ...?_tagItems
        ]..removeWhere((f) => f.shareId == item.shareId && f.path == item.path);
        _tags = [
          for (final t in _tags ?? <Tag>[])
            t.id == tagId ? t.withCount(t.count > 0 ? t.count - 1 : 0) : t,
        ];
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  String _sizeLabel(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final activeTag = _tags?.where((t) => t.id == _activeTagId).firstOrNull;
    final shown = _activeTagId == null ? _favorites : _tagItems;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Favorites & tags'),
        actions: [
          IconButton(
            tooltip: 'New tag',
            onPressed: _createTag,
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: ContentFrame(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(Icons.star_rounded,
                        size: 16,
                        color: _activeTagId == null
                            ? palette.onAccent
                            : palette.accent),
                    label: Text('Starred ${_favorites?.length ?? 0}'),
                    selected: _activeTagId == null,
                    showCheckmark: false,
                    selectedColor: palette.accent,
                    backgroundColor: palette.surface,
                    side: BorderSide(
                        color: _activeTagId == null
                            ? Colors.transparent
                            : palette.line),
                    shape: const StadiumBorder(),
                    labelStyle: TextStyle(
                      color: _activeTagId == null
                          ? palette.onAccent
                          : palette.text,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => _selectTag(null),
                  ),
                ),
                for (final tag in _tags ?? <Tag>[])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      avatar: TagDot(color: tag.color, size: 10),
                      label: Text('${tag.name} ${tag.count}'),
                      selected: _activeTagId == tag.id,
                      showCheckmark: false,
                      selectedColor: palette.accent,
                      backgroundColor: palette.surface,
                      side: BorderSide(
                          color: _activeTagId == tag.id
                              ? Colors.transparent
                              : palette.line),
                      shape: const StadiumBorder(),
                      labelStyle: TextStyle(
                        color: _activeTagId == tag.id
                            ? palette.onAccent
                            : palette.text,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) => _selectTag(tag.id),
                    ),
                  ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(_error!, style: TextStyle(color: palette.danger)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
            child: Row(
              children: [
                if (activeTag != null) ...[
                  TagDot(color: activeTag.color, size: 12),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    activeTag?.name ?? 'Starred items',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                if (shown != null)
                  Text(
                    '${shown.length} ${shown.length == 1 ? 'item' : 'items'}',
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                if (activeTag != null)
                  IconButton(
                    tooltip: 'Delete tag',
                    onPressed: () => _deleteTag(activeTag),
                    color: palette.danger,
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
          ),
          Expanded(
            child: shown == null
                ? ListView(
                    padding: const EdgeInsets.all(12),
                    children: [
                      for (var i = 0; i < 4; i++)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 10),
                          child:
                              Skeleton(height: 60, radius: PocketNasRadius.md),
                        ),
                    ],
                  )
                : shown.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          child: EmptyState(
                            kind: EmptyKind.folder,
                            message: activeTag != null
                                ? 'No items tagged “${activeTag.name}”.'
                                : 'No favorites yet. Tap Star on any file in Files to pin it here.',
                            hint: activeTag != null
                                ? 'Open a file’s actions in Files and apply this tag.'
                                : 'Favorites keep your most-used files and folders one tap away.',
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                        itemCount: shown.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final item = shown[i];
                          return _row(item, activeTag);
                        },
                      ),
          ),
        ],
      )),
    );
  }

  Widget _row(FavoriteItem item, Tag? activeTag) {
    final palette = PocketNasScope.of(context);
    final kind = fileKindOf(item.name, isDir: item.isDir);
    final dir = item.parentPath;
    final location = dir.isEmpty ? item.shareName : '${item.shareName} / $dir';
    final meta = [
      item.isDir ? 'Folder' : _sizeLabel(item.size),
      if (item.modifiedAt.isNotEmpty) timeAgo(item.modifiedAt),
    ].join(' · ');
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PocketNasRadius.md),
        side: BorderSide(color: palette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: () => Navigator.of(context).pop(item),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
              color: palette.raised,
              borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
          child: Icon(kindIcon(kind), color: kindColor(kind), size: 22),
        ),
        title: Text(item.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text('$location\n$meta',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.muted, fontSize: 12)),
        trailing: IconButton(
          tooltip: activeTag != null
              ? 'Remove tag from ${item.name}'
              : 'Unstar ${item.name}',
          onPressed: () => activeTag != null ? _untag(item) : _unstar(item),
          icon: const Icon(Icons.close_rounded),
        ),
      ),
    );
  }
}
