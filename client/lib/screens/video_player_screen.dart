import 'dart:async';

import 'package:flutter/material.dart';

import '../services/pocket_nas_api.dart';
import '../services/video_backend.dart';
import '../services/video_conversion.dart';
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
    this.pollInterval = const Duration(seconds: 1),
  });

  final PocketNasApi api;
  final int shareId;
  final String path;
  final String name;
  final Future<void> Function() onDownload;

  /// Whether the server can convert formats the native player can't decode.
  final bool transcodingAvailable;
  final VideoBackendFactory? backendFactory;

  /// How often the conversion status is asked for while a video converts.
  final Duration pollInterval;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final List<Uri> _candidates;

  /// Index in [_candidates] of the server-converted stream, which is only opened once the
  /// background conversion has finished; null when conversion is not available.
  int? _convertedIndex;
  VideoBackend? _backend;
  VideoConversion? _conversion;
  final ValueNotifier<VideoState> _noVideo = ValueNotifier(const VideoState());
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
      _convertedIndex = widget.transcodingAvailable ? 0 : null;
    } else {
      _candidates = widget.transcodingAvailable ? [direct, converted] : [direct];
      _convertedIndex = widget.transcodingAvailable ? 1 : null;
    }
    _openAttempt(0);
  }

  void _openAttempt(int index) {
    final generation = ++_generation;
    _attempt = index;
    _initFailed = false;
    if (index == _convertedIndex) {
      _beginConversion(generation);
    } else {
      _openBackend(generation, index);
    }
  }

  void _beginConversion(int generation) {
    _conversion?.dispose();
    final conversion = VideoConversion(
      api: widget.api,
      shareId: widget.shareId,
      path: widget.path,
      pollInterval: widget.pollInterval,
    );
    _conversion = conversion;
    conversion.addListener(() => _onConversion(generation, conversion));
    unawaited(conversion.start());
  }

  void _onConversion(int generation, VideoConversion conversion) {
    if (!mounted || generation != _generation || conversion != _conversion) return;
    if (conversion.phase == ConversionPhase.ready && _backend == null) {
      // Converted: start playing it right away.
      setState(() => _openBackend(generation, _attempt));
    }
  }

  void _openBackend(int generation, int index) {
    final factory = widget.backendFactory ?? videoPlayerBackend;
    final backend = factory(_candidates[index], widget.api.streamHeaders);
    _backend = backend;
    backend.addListener(() => _onBackendValue(generation, backend));
    _start(generation, backend);
  }

  void _onBackendValue(int generation, VideoBackend backend) {
    if (!mounted || generation != _generation) return;
    if (backend.value.error == null) return;
    // Let the notification finish before disposing and replacing the backend.
    scheduleMicrotask(() {
      if (!mounted || generation != _generation) return;
      if (backend.value.error != null) _fallback(generation);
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
      _backend?.dispose();
      _backend = null;
      _openAttempt(next);
    });
  }

  @override
  void dispose() {
    _generation++;
    _backend?.dispose();
    // Closing the player stops a conversion that is still running.
    _conversion?.dispose();
    _noVideo.dispose();
    super.dispose();
  }

  /// True while the converted file is being made (or failed to be), before any video plays.
  bool get _showingConversion {
    final conversion = _conversion;
    return conversion != null &&
        _backend == null &&
        _attempt == _convertedIndex &&
        conversion.phase != ConversionPhase.ready;
  }

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final reduced = PocketNasMotion.reduced(context);
    final converting = _showingConversion;
    return Scaffold(
      backgroundColor: Colors.black,
      body: ValueListenableBuilder<VideoState>(
        valueListenable: _backend ?? _noVideo,
        builder: (context, state, _) {
          final failed = _initFailed || state.error != null;
          return Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _controlsVisible = !_controlsVisible),
                child: Center(
                  child: failed || converting
                      ? const SizedBox.shrink()
                      : state.initialized
                          ? AspectRatio(aspectRatio: state.aspectRatio, child: _backend!.buildView())
                          : const CircularProgressIndicator(),
                ),
              ),
              if (converting)
                Center(
                  child: _ConversionPanel(
                    conversion: _conversion!,
                    palette: palette,
                    reduced: reduced,
                    onDownload: widget.onDownload,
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
                  opacity: _controlsVisible || failed || converting ? 1 : 0,
                  duration: reduced ? Duration.zero : const Duration(milliseconds: 180),
                  child: IgnorePointer(
                    ignoring: !_controlsVisible && !failed && !converting,
                    child: Column(
                      children: [
                        _topBar(context),
                        const Spacer(),
                        if (!failed && !converting && state.initialized) _bottomBar(state, palette),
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
            onPressed: () => state.playing ? _backend?.pause() : _backend?.play(),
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
                    await _backend?.seekTo(Duration(milliseconds: v.round()));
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

/// Progress, cancel and the failure fallback while the server converts a video.
class _ConversionPanel extends StatelessWidget {
  const _ConversionPanel({
    required this.conversion,
    required this.palette,
    required this.reduced,
    required this.onDownload,
  });

  final VideoConversion conversion;
  final PocketNasPalette palette;
  final bool reduced;
  final Future<void> Function() onDownload;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: conversion,
      builder: (context, _) {
        final phase = conversion.phase;
        final stopped = phase == ConversionPhase.failed || phase == ConversionPhase.cancelled;
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: stopped ? _stopped(phase) : _working(phase),
          ),
        );
      },
    );
  }

  Widget _working(ConversionPhase phase) {
    final status = conversion.status;
    final percent = status?.percent;
    final label = phase == ConversionPhase.starting ? 'Preparing to convert…' : conversionLabel(status);
    // An unknown length is a sliding bar, or a calm full bar when motion is reduced.
    final Widget bar = percent == null && reduced
        ? Opacity(
            opacity: 0.45,
            child: LinearProgressIndicator(
              value: 1,
              color: palette.accent,
              backgroundColor: Colors.white24,
              minHeight: 8,
              borderRadius: BorderRadius.circular(8),
              semanticsLabel: 'Conversion progress',
            ),
          )
        : LinearProgressIndicator(
            key: const Key('conversion-progress'),
            value: percent == null ? null : percent / 100,
            color: palette.accent,
            backgroundColor: Colors.white24,
            minHeight: 8,
            borderRadius: BorderRadius.circular(8),
            semanticsLabel: 'Conversion progress',
            semanticsValue: percent == null ? null : '$percent%',
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
        const SizedBox(height: 16),
        bar,
        const SizedBox(height: 20),
        OutlinedButton(
          onPressed: conversion.cancel,
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: const BorderSide(color: Colors.white54),
            minimumSize: const Size(120, 44),
          ),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _stopped(ConversionPhase phase) {
    final cancelled = phase == ConversionPhase.cancelled;
    final message = cancelled ? 'Conversion cancelled.' : 'Could not convert this video. ${conversion.error ?? ''}'.trim();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.videocam_off_rounded, color: Colors.white70, size: 40),
        const SizedBox(height: 12),
        Text(message, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            if (!conversion.unsupported)
              OutlinedButton(
                onPressed: conversion.retry,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white54),
                  minimumSize: const Size(120, 44),
                ),
                child: const Text('Try again'),
              ),
            FilledButton(
              onPressed: () => onDownload(),
              style: FilledButton.styleFrom(minimumSize: const Size(120, 44)),
              child: const Text('Download original instead'),
            ),
          ],
        ),
      ],
    );
  }
}
