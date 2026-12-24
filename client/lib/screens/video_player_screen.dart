import 'dart:async';

import 'package:flutter/material.dart';

import '../services/pocket_nas_api.dart';
import '../services/video_backend.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/file_thumb.dart';

/// "2:05", or "1:02:03" past an hour.
String formatClock(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({
    super.key,
    required this.api,
    required this.shareId,
    required this.path,
    required this.name,
    required this.onDownload,
    this.transcodingAvailable = false,
    this.backendFactory,
  });

  final PocketNasApi api;
  final int shareId;
  final String path;
  final String name;
  final Future<void> Function() onDownload;

  /// Whether the server can convert formats the native player can't decode.
  final bool transcodingAvailable;
  final VideoBackendFactory? backendFactory;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final List<Uri> _candidates;
  late VideoBackend _backend;
  int _attempt = 0;
  int _generation = 0;
  bool _initFailed = false;
  bool _controlsVisible = true;
  double? _dragMs;

  @override
  void initState() {
    super.initState();
    final direct = widget.api.streamUri(widget.shareId, widget.path);
    final converted = widget.api.convertedStreamUri(widget.shareId, widget.path);
    if (isConvertibleVideo(widget.name)) {
      // MKV/AVI only play through the converted stream; FilesScreen only opens
      // them when the capability is on.
      _candidates = widget.transcodingAvailable ? [converted] : [direct];
    } else {
      _candidates = widget.transcodingAvailable ? [direct, converted] : [direct];
    }
    _openAttempt(0);
  }

  void _openAttempt(int index) {
    final generation = ++_generation;
    _attempt = index;
    _initFailed = false;
    final factory = widget.backendFactory ?? videoPlayerBackend;
    final backend = factory(_candidates[index], widget.api.streamHeaders);
    _backend = backend;
    backend.addListener(() => _onBackendValue(generation));
    _start(generation, backend);
  }

  void _onBackendValue(int generation) {
    if (!mounted || generation != _generation) return;
    if (_backend.value.error == null) return;
    // Let the notification finish before disposing and replacing the backend.
    scheduleMicrotask(() {
      if (!mounted || generation != _generation) return;
      if (_backend.value.error != null) _fallback(generation);
    });
  }

  /// Loads the video and starts it; failures try the next candidate URL, then
  /// end in the error state.
  Future<void> _start(int generation, VideoBackend backend) async {
    try {
      await backend.initialize();
      if (!mounted || generation != _generation) return;
      await backend.play();
    } catch (_) {
      if (!mounted || generation != _generation) return;
      _fallback(generation);
    }
  }

  void _fallback(int generation) {
    if (!mounted || generation != _generation) return;
    final next = _attempt + 1;
    if (next >= _candidates.length) {
      setState(() => _initFailed = true);
      return;
    }
    setState(() {
      _backend.dispose();
      _openAttempt(next);
    });
  }

  @override
  void dispose() {
    _generation++;
    _backend.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final reduced = PocketNasMotion.reduced(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: ValueListenableBuilder<VideoState>(
        valueListenable: _backend,
        builder: (context, state, _) {
          final failed = _initFailed || state.error != null;
          return Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _controlsVisible = !_controlsVisible),
                child: Center(
                  child: failed
                      ? const SizedBox.shrink()
                      : state.initialized
                          ? AspectRatio(aspectRatio: state.aspectRatio, child: _backend.buildView())
                          : const CircularProgressIndicator(),
                ),
              ),
              if (failed)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.videocam_off_rounded, color: Colors.white70, size: 40),
                        const SizedBox(height: 12),
                        const Text("This video can't be played here.", style: TextStyle(color: Colors.white), textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(onPressed: () => widget.onDownload(), child: const Text('Download instead')),
                      ],
                    ),
                  ),
                ),
              SafeArea(
                child: AnimatedOpacity(
                  opacity: _controlsVisible || failed ? 1 : 0,
                  duration: reduced ? Duration.zero : const Duration(milliseconds: 180),
                  child: IgnorePointer(
                    ignoring: !_controlsVisible && !failed,
                    child: Column(
                      children: [
                        _topBar(context),
                        const Spacer(),
                        if (!failed && state.initialized) _bottomBar(state, palette),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            color: Colors.white,
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _bottomBar(VideoState state, PocketNasPalette palette) {
    final totalMs = state.duration.inMilliseconds < 1 ? 1 : state.duration.inMilliseconds;
    final current = (_dragMs ?? state.position.inMilliseconds.toDouble()).clamp(0, totalMs).toDouble();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 16, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: state.playing ? 'Pause' : 'Play',
            color: Colors.white,
            icon: Icon(state.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 32),
            onPressed: () => state.playing ? _backend.pause() : _backend.play(),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(activeTrackColor: palette.accent, thumbColor: palette.accent, inactiveTrackColor: Colors.white24),
              child: Slider(
                value: current,
                max: totalMs.toDouble(),
                onChanged: (v) => setState(() => _dragMs = v),
                onChangeEnd: (v) async {
                  // Hold the thumb where it was dropped until the player reports the new position.
                  try {
                    await _backend.seekTo(Duration(milliseconds: v.round()));
                  } finally {
                    if (mounted) setState(() => _dragMs = null);
                  }
                },
              ),
            ),
          ),
          Text(
            '${formatClock(Duration(milliseconds: current.round()))} / ${formatClock(state.duration)}',
            style: const TextStyle(color: Colors.white70, fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ],
      ),
    );
  }
}
