import 'package:flutter/material.dart';

import '../services/pocket_nas_api.dart';
import '../services/video_backend.dart';
import '../theme/pocket_nas_theme.dart';
import 'video_player_screen.dart' show formatClock;

/// Plays an audio file with the shared media backend and a simple transport bar.
class AudioPlayerScreen extends StatefulWidget {
  const AudioPlayerScreen({
    super.key,
    required this.api,
    required this.shareId,
    required this.path,
    required this.name,
    required this.onDownload,
    this.backendFactory,
  });

  final PocketNasApi api;
  final int shareId;
  final String path;
  final String name;
  final Future<void> Function() onDownload;
  final VideoBackendFactory? backendFactory;

  @override
  State<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends State<AudioPlayerScreen> {
  late final VideoBackend _backend;
  bool _initFailed = false;
  double? _dragMs;

  @override
  void initState() {
    super.initState();
    final factory = widget.backendFactory ?? videoPlayerBackend;
    _backend = factory(widget.api.streamUri(widget.shareId, widget.path),
        widget.api.streamHeaders);
    _start();
  }

  Future<void> _start() async {
    try {
      await _backend.initialize();
      if (!mounted) return;
      await _backend.play();
    } catch (_) {
      if (mounted) setState(() => _initFailed = true);
    }
  }

  @override
  void dispose() {
    _backend.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: ValueListenableBuilder<VideoState>(
        valueListenable: _backend,
        builder: (context, state, _) {
          final failed = _initFailed || state.error != null;
          if (failed) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.music_off_rounded,
                        color: palette.muted, size: 44),
                    const SizedBox(height: 12),
                    Text("This audio can't be played here.",
                        textAlign: TextAlign.center,
                        style: TextStyle(color: palette.text)),
                    const SizedBox(height: 16),
                    FilledButton(
                        onPressed: () => widget.onDownload(),
                        child: const Text('Download instead')),
                  ],
                ),
              ),
            );
          }
          if (!state.initialized) {
            return const Center(child: CircularProgressIndicator());
          }
          final totalMs = state.duration.inMilliseconds < 1
              ? 1
              : state.duration.inMilliseconds;
          final current = (_dragMs ?? state.position.inMilliseconds.toDouble())
              .clamp(0, totalMs)
              .toDouble();
          return Column(
            children: [
              const Spacer(),
              Container(
                width: 160,
                height: 160,
                decoration: BoxDecoration(
                    color: palette.accentSoft, shape: BoxShape.circle),
                child: Icon(Icons.music_note_rounded,
                    size: 76, color: palette.accent),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  widget.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 16, 16),
                child: Column(
                  children: [
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: palette.accent,
                        thumbColor: palette.accent,
                        inactiveTrackColor: palette.line,
                      ),
                      child: Slider(
                        value: current,
                        max: totalMs.toDouble(),
                        onChanged: (v) => setState(() => _dragMs = v),
                        onChangeEnd: (v) async {
                          try {
                            await _backend
                                .seekTo(Duration(milliseconds: v.round()));
                          } finally {
                            if (mounted) setState(() => _dragMs = null);
                          }
                        },
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          tooltip: state.playing ? 'Pause' : 'Play',
                          icon: Icon(
                              state.playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 36),
                          onPressed: () => state.playing
                              ? _backend.pause()
                              : _backend.play(),
                        ),
                        const Spacer(),
                        Text(
                          '${formatClock(Duration(milliseconds: current.round()))} / ${formatClock(state.duration)}',
                          style: TextStyle(
                              color: palette.muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ]),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
