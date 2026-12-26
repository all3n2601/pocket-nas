import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'pocket_nas_api.dart';
import 'pocket_nas_api_error.dart';

enum ConversionPhase {
  /// Asking the server to start.
  starting,

  /// Queued or converting; see [VideoConversion.status].
  working,

  /// The converted file can be played.
  ready,

  /// Could not be converted; see [VideoConversion.error].
  failed,

  /// Stopped by the user, or by somebody else.
  cancelled,
}

/// Failed status checks in a row before giving up (the server may be restarting).
const maxPollFailures = 5;

/// Converts one video on the server and follows its progress, without any widgets, so it
/// can be tested with a fake server.
///
/// [start] begins (or joins) the conversion and then asks for the status every
/// [pollInterval] until the file is ready or it fails. [dispose] stops polling and cancels
/// a conversion that is still running; the server also stops one that nobody asks about.
class VideoConversion extends ChangeNotifier {
  VideoConversion({
    required this.api,
    required this.shareId,
    required this.path,
    this.pollInterval = const Duration(seconds: 1),
  });

  final PocketNasApi api;
  final int shareId;
  final String path;
  final Duration pollInterval;

  ConversionPhase _phase = ConversionPhase.starting;
  ConvertStatus? _status;
  String? _error;
  bool _unsupported = false;
  bool _disposed = false;
  bool _running = false;
  int _failures = 0;
  int _generation = 0;
  Timer? _timer;

  ConversionPhase get phase => _phase;
  ConvertStatus? get status => _status;
  String? get error => _error;

  /// True when the server cannot convert this file at all, so retrying is pointless.
  bool get unsupported => _unsupported;

  void _set(ConversionPhase phase) {
    _phase = phase;
    if (!_disposed) notifyListeners();
  }

  /// Returns true when there is nothing more to wait for.
  bool _apply(ConvertStatus next, {required bool started}) {
    _status = next;
    switch (next.state) {
      case ConvertState.ready:
        _running = false;
        _set(ConversionPhase.ready);
        return true;
      case ConvertState.failed:
        _running = false;
        _error = next.error ?? 'The video could not be converted.';
        _set(ConversionPhase.failed);
        return true;
      case ConvertState.unsupported:
        _running = false;
        _unsupported = true;
        _error = next.error ?? "This video can't be converted.";
        _set(ConversionPhase.failed);
        return true;
      case ConvertState.idle:
        // Only seen after we started it: somebody else cancelled it.
        if (started) {
          _running = false;
          _set(ConversionPhase.cancelled);
          return true;
        }
        return false;
      case ConvertState.queued:
      case ConvertState.converting:
        _set(ConversionPhase.working);
        return false;
    }
  }

  Future<void> start() async {
    final generation = ++_generation;
    _timer?.cancel();
    _failures = 0;
    _error = null;
    _unsupported = false;
    _status = null;
    // No notification on the very first start: the caller is still setting up.
    final changed = _phase != ConversionPhase.starting;
    _phase = ConversionPhase.starting;
    if (changed) notifyListeners();
    try {
      _running = true;
      final first = await api.startConvert(shareId, path);
      if (_disposed || generation != _generation) return;
      if (_apply(first, started: false)) return;
      _schedule(generation);
    } catch (e) {
      if (_disposed || generation != _generation) return;
      _running = false;
      _error = e is PocketNasApiException ? e.message : 'Could not reach the server.';
      _set(ConversionPhase.failed);
    }
  }

  void _schedule(int generation) {
    _timer = Timer(pollInterval, () => _poll(generation));
  }

  Future<void> _poll(int generation) async {
    if (_disposed || generation != _generation) return;
    try {
      final next = await api.convertStatus(shareId, path);
      if (_disposed || generation != _generation) return;
      _failures = 0;
      if (_apply(next, started: true)) return;
    } catch (e) {
      if (_disposed || generation != _generation) return;
      _failures++;
      final code = e is PocketNasApiException ? e.statusCode : null;
      final gone = code == 401 || code == 404;
      if (gone || _failures >= maxPollFailures) {
        _running = false;
        _error = gone && e is PocketNasApiException ? e.message : 'Lost contact with the server.';
        _set(ConversionPhase.failed);
        return;
      }
    }
    _schedule(generation);
  }

  /// The user pressed Cancel: stop on the server and remove the partial output.
  Future<void> cancel() async {
    _generation++;
    _timer?.cancel();
    final wasRunning = _running;
    _running = false;
    _set(ConversionPhase.cancelled);
    if (wasRunning) {
      try {
        await api.cancelConvert(shareId, path);
      } catch (_) {
        // The server stops a conversion nobody asks about anyway.
      }
    }
  }

  /// Starts again after a failure or a cancel.
  Future<void> retry() => start();

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    if (_running) {
      _running = false;
      unawaited(api.cancelConvert(shareId, path).then((_) {}, onError: (_) {}));
    }
    super.dispose();
  }
}

/// "about 1 min left", or null when there is no estimate.
String? formatEta(int? seconds) {
  if (seconds == null || seconds < 0) return null;
  if (seconds < 5) return 'a few seconds left';
  if (seconds < 60) return 'about ${((seconds + 4) ~/ 5) * 5} sec left';
  final minutes = (seconds + 59) ~/ 60;
  if (minutes < 60) return 'about $minutes min left';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? 'about $hours h left' : 'about $hours h $rest min left';
}

/// "Converting for playback… 42% (about 1 min left)".
String conversionLabel(ConvertStatus? status) {
  if (status?.state == ConvertState.queued) return 'Waiting for another conversion to finish…';
  final percent = status?.percent;
  if (percent == null) return 'Converting for playback…';
  final eta = formatEta(status?.etaSeconds);
  return 'Converting for playback… $percent%${eta == null ? '' : ' ($eta)'}';
}
