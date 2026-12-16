import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

/// What the player screen needs to know about a video. Kept free of any plugin types so
/// screens can be tested with a fake backend.
@immutable
class VideoState {
  const VideoState({
    this.initialized = false,
    this.playing = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.error,
    this.aspectRatio = 16 / 9,
  });

  final bool initialized;
  final bool playing;
  final Duration position;
  final Duration duration;
  final String? error;
  final double aspectRatio;

  VideoState copyWith({bool? initialized, bool? playing, Duration? position, Duration? duration, String? error, double? aspectRatio}) {
    return VideoState(
      initialized: initialized ?? this.initialized,
      playing: playing ?? this.playing,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      error: error ?? this.error,
      aspectRatio: aspectRatio ?? this.aspectRatio,
    );
  }
}

abstract class VideoBackend implements ValueListenable<VideoState> {
  Future<void> initialize();
  Future<void> play();
  Future<void> pause();
  Future<void> seekTo(Duration position);
  Widget buildView();
  void dispose();
}

typedef VideoBackendFactory = VideoBackend Function(Uri url, Map<String, String> headers);

/// The real player, backed by the `video_player` plugin (Android, iOS, macOS).
VideoBackend videoPlayerBackend(Uri url, Map<String, String> headers) => _PluginBackend(url, headers);

class _PluginBackend extends ValueNotifier<VideoState> implements VideoBackend {
  _PluginBackend(Uri url, Map<String, String> headers)
      : _controller = VideoPlayerController.networkUrl(url, httpHeaders: headers),
        super(const VideoState()) {
    _controller.addListener(_sync);
  }

  final VideoPlayerController _controller;

  void _sync() {
    final v = _controller.value;
    value = VideoState(
      initialized: v.isInitialized,
      playing: v.isPlaying,
      position: v.position,
      duration: v.duration,
      error: v.hasError ? (v.errorDescription ?? 'playback failed') : null,
      aspectRatio: v.isInitialized && v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
    );
  }

  @override
  Future<void> initialize() async {
    await _controller.initialize();
    _sync();
  }

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> seekTo(Duration position) => _controller.seekTo(position);

  @override
  Widget buildView() => VideoPlayer(_controller);

  @override
  void dispose() {
    _controller.removeListener(_sync);
    _controller.dispose();
    super.dispose();
  }
}
