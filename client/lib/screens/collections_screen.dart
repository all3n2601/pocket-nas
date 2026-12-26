import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pocket_nas_api.dart';
import '../services/pocket_nas_api_error.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/responsive.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/file_thumb.dart';
import '../widgets/motion.dart';

/// An item opened from an album or playlist; the Files screen navigates to its folder.
typedef CollectionTarget = ({
  int shareId,
  String shareName,
  String path,
  String name
});

/// Albums (photos) and playlists (music) with create and delete, plus item lists.
class CollectionsScreen extends StatefulWidget {
  const CollectionsScreen({super.key, required this.api});

  final PocketNasApi api;

  @override
  State<CollectionsScreen> createState() => _CollectionsScreenState();
}

class _CollectionsScreenState extends State<CollectionsScreen> {
  bool _albumsTab = true;
  List<Album>? _albums;
  List<Playlist>? _playlists;
  String? _error;

  // When set, the screen shows one collection's items instead of the list.
  bool _detailAlbums = true;
  String? _detailTitle;
  int? _detailId;
  List<CollectionTarget>? _detailItems;
  String? _detailError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _albums = null;
      _playlists = null;
    });
    try {
      final results = await Future.wait<Object>(
          [widget.api.listAlbums(), widget.api.listPlaylists()]);
      if (!mounted) return;
      setState(() {
        _albums = results[0] as List<Album>;
        _playlists = results[1] as List<Playlist>;
      });
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _albums ??= [];
        _playlists ??= [];
        _error = e.message;
      });
    }
  }

  void _switchTab(bool albums) {
    setState(() {
      _albumsTab = albums;
      _clearDetail();
    });
  }

  void _clearDetail() {
    _detailTitle = null;
    _detailId = null;
    _detailItems = null;
    _detailError = null;
  }

  Future<void> _openAlbum(Album album) async {
    setState(() {
      _detailAlbums = true;
      _detailTitle = album.name;
      _detailId = album.id;
      _detailItems = null;
      _detailError = null;
    });
    try {
      final items = await widget.api.listAlbumItems(album.id);
      if (!mounted || _detailId != album.id) return;
      setState(() {
        _detailItems = [
          for (final item in items)
            (
              shareId: item.shareId,
              shareName: item.shareName,
              path: item.path,
              name: item.name.isEmpty ? item.path.split('/').last : item.name
            ),
        ];
      });
    } on PocketNasApiException catch (e) {
      if (!mounted || _detailId != album.id) return;
      setState(() {
        _detailItems = [];
        _detailError = e.message;
      });
    }
  }

  Future<void> _openPlaylist(Playlist playlist) async {
    setState(() {
      _detailAlbums = false;
      _detailTitle = playlist.name;
      _detailId = playlist.id;
      _detailItems = null;
      _detailError = null;
    });
    try {
      final items = await widget.api.listPlaylistItems(playlist.id);
      if (!mounted || _detailId != playlist.id) return;
      setState(() {
        _detailItems = [
          for (final item in items)
            (
              shareId: item.shareId,
              shareName: item.shareName,
              path: item.path,
              name: item.name.isEmpty ? item.path.split('/').last : item.name
            ),
        ];
      });
    } on PocketNasApiException catch (e) {
      if (!mounted || _detailId != playlist.id) return;
      setState(() {
        _detailItems = [];
        _detailError = e.message;
      });
    }
  }

  Future<void> _createAlbum() async {
    final name = TextEditingController();
    final description = TextEditingController();
    final result = await showDialog<({String name, String description})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New album'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              maxLength: 80,
              decoration: const InputDecoration(hintText: 'Album name'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: description,
              decoration:
                  const InputDecoration(hintText: 'Description (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx,
                (name: name.text.trim(), description: description.text.trim())),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (result == null || result.name.isEmpty || !mounted) return;
    try {
      final album = await widget.api
          .createAlbum(result.name, description: result.description);
      if (!mounted) return;
      setState(() {
        _albums = [
          ...?_albums,
          album
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      });
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Created album “${album.name}”.')));
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _createPlaylist() async {
    final name = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New playlist'),
        content: TextField(
          controller: name,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(hintText: 'Playlist name'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, name.text.trim()),
              child: const Text('Create')),
        ],
      ),
    );
    if (result == null || result.isEmpty || !mounted) return;
    try {
      final playlist = await widget.api.createPlaylist(result);
      if (!mounted) return;
      setState(() {
        _playlists = [
          ...?_playlists,
          playlist
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      });
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Created playlist “${playlist.name}”.')));
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _deleteAlbum(Album album) async {
    final ok = await confirmAction(context,
        title: 'Delete album',
        message: 'Delete “${album.name}”?',
        confirmLabel: 'Delete');
    if (!ok || !mounted) return;
    try {
      await widget.api.deleteAlbum(album.id);
      if (!mounted) return;
      setState(() {
        _albums = [...?_albums]..removeWhere((a) => a.id == album.id);
      });
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deleted album “${album.name}”.')));
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _deletePlaylist(Playlist playlist) async {
    final ok = await confirmAction(context,
        title: 'Delete playlist',
        message: 'Delete “${playlist.name}”?',
        confirmLabel: 'Delete');
    if (!ok || !mounted) return;
    try {
      await widget.api.deletePlaylist(playlist.id);
      if (!mounted) return;
      setState(() {
        _playlists = [...?_playlists]..removeWhere((p) => p.id == playlist.id);
      });
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deleted playlist “${playlist.name}”.')));
    } on PocketNasApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final loading = _albums == null || _playlists == null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Collections'),
        actions: [
          IconButton(
              tooltip: 'Refresh collections',
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded)),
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
                    avatar: Icon(Icons.photo_library_outlined,
                        size: 16,
                        color: _albumsTab ? palette.onAccent : palette.accent),
                    label: Text('Albums ${_albums?.length ?? 0}'),
                    selected: _albumsTab,
                    showCheckmark: false,
                    selectedColor: palette.accent,
                    backgroundColor: palette.surface,
                    side: BorderSide(
                        color: _albumsTab ? Colors.transparent : palette.line),
                    shape: const StadiumBorder(),
                    labelStyle: TextStyle(
                        color: _albumsTab ? palette.onAccent : palette.text,
                        fontWeight: FontWeight.w600),
                    onSelected: (_) => _switchTab(true),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(Icons.queue_music_rounded,
                        size: 16,
                        color: !_albumsTab ? palette.onAccent : palette.accent),
                    label: Text('Playlists ${_playlists?.length ?? 0}'),
                    selected: !_albumsTab,
                    showCheckmark: false,
                    selectedColor: palette.accent,
                    backgroundColor: palette.surface,
                    side: BorderSide(
                        color: !_albumsTab ? Colors.transparent : palette.line),
                    shape: const StadiumBorder(),
                    labelStyle: TextStyle(
                        color: !_albumsTab ? palette.onAccent : palette.text,
                        fontWeight: FontWeight.w600),
                    onSelected: (_) => _switchTab(false),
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
          if (_detailTitle != null)
            _detailHeader(palette)
          else
            _listHeader(palette),
          Expanded(
              child: loading
                  ? _skeleton()
                  : _detailTitle != null
                      ? _detailBody(palette)
                      : _listBody(palette)),
        ],
      )),
    );
  }

  Widget _listHeader(PocketNasPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _albumsTab ? 'Albums' : 'Playlists',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          TextButton.icon(
            onPressed: _albumsTab ? _createAlbum : _createPlaylist,
            icon: const Icon(Icons.add_rounded),
            label: Text(_albumsTab ? 'New album' : 'New playlist'),
          ),
        ],
      ),
    );
  }

  Widget _detailHeader(PocketNasPalette palette) {
    final backLabel = _detailAlbums ? 'Back to albums' : 'Back to playlists';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      child: Row(
        children: [
          IconButton(
            tooltip: backLabel,
            onPressed: () => setState(_clearDetail),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          Expanded(
            child: Text(
              _detailTitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          if (_detailItems != null)
            Text(
              '${_detailItems!.length} ${_detailItems!.length == 1 ? 'item' : 'items'}',
              style: TextStyle(color: palette.muted, fontSize: 13),
            ),
        ],
      ),
    );
  }

  Widget _skeleton() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (var i = 0; i < 3; i++)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Skeleton(height: 64, radius: PocketNasRadius.md),
          ),
      ],
    );
  }

  Widget _listBody(PocketNasPalette palette) {
    if (_albumsTab) {
      final albums = _albums ?? <Album>[];
      if (albums.isEmpty) {
        return const Center(
          child: SingleChildScrollView(
            child: EmptyState(
                kind: EmptyKind.folder,
                message:
                    'No albums yet. Create one and add photos from Files.',
                hint:
                    'An album is a hand-picked set of photos. Nothing is copied or moved.'),
          ),
        );
      }
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
        itemCount: albums.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, i) {
          final album = albums[i];
          final meta = [
            if (album.description.isNotEmpty) album.description,
            '${album.count} ${album.count == 1 ? 'item' : 'items'}',
          ].join(' · ');
          return _collectionRow(
            icon: Icons.photo_library_outlined,
            title: album.name,
            subtitle: meta,
            deleteTooltip: 'Delete album ${album.name}',
            onTap: () => _openAlbum(album),
            onDelete: () => _deleteAlbum(album),
          );
        },
      );
    }
    final playlists = _playlists ?? <Playlist>[];
    if (playlists.isEmpty) {
      return const Center(
        child: SingleChildScrollView(
          child: EmptyState(
              kind: EmptyKind.folder,
              message:
                  'No playlists yet. Create one and add music from Files.',
              hint:
                  'A playlist is a hand-picked list of songs. Nothing is copied or moved.'),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
      itemCount: playlists.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final playlist = playlists[i];
        return _collectionRow(
          icon: Icons.queue_music_rounded,
          title: playlist.name,
          subtitle:
              '${playlist.count} ${playlist.count == 1 ? 'track' : 'tracks'}',
          deleteTooltip: 'Delete playlist ${playlist.name}',
          onTap: () => _openPlaylist(playlist),
          onDelete: () => _deletePlaylist(playlist),
        );
      },
    );
  }

  Widget _collectionRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required String deleteTooltip,
    required VoidCallback onTap,
    required VoidCallback onDelete,
  }) {
    final palette = PocketNasScope.of(context);
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PocketNasRadius.md),
          side: BorderSide(color: palette.line)),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
              color: palette.raised,
              borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
          child: Icon(icon, color: palette.accent, size: 22),
        ),
        title: Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: subtitle.isEmpty
            ? null
            : Text(subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.muted, fontSize: 12)),
        trailing: IconButton(
          tooltip: deleteTooltip,
          onPressed: onDelete,
          icon: const Icon(Icons.delete_outline),
        ),
      ),
    );
  }

  Widget _detailBody(PocketNasPalette palette) {
    if (_detailItems == null) {
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          for (var i = 0; i < 3; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Skeleton(height: 56, radius: PocketNasRadius.md),
            ),
        ],
      );
    }
    if (_detailError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_detailError!,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.danger)),
        ),
      );
    }
    final items = _detailItems!;
    if (items.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: EmptyState(
            kind: EmptyKind.folder,
            message: _detailAlbums
                ? 'This album is empty.'
                : 'This playlist is empty.',
            hint: _detailAlbums
                ? 'In Files, open a photo’s actions and choose Add to album.'
                : 'In Files, open a song’s actions and choose Add to playlist.',
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final item = items[i];
        final kind = fileKindOf(item.name);
        final slash = item.path.lastIndexOf('/');
        final dir = slash < 0 ? '' : item.path.substring(0, slash);
        final location =
            dir.isEmpty ? item.shareName : '${item.shareName} / $dir';
        return Material(
          color: palette.surface,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(PocketNasRadius.md),
              side: BorderSide(color: palette.line)),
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
            subtitle: Text(location,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.muted, fontSize: 12)),
            trailing: const Icon(Icons.chevron_right_rounded),
          ),
        );
      },
    );
  }
}
