import 'dart:async';

/// Paces one viewer on the shared browser animation-frame timeline.
class WebFramePacer {
  bool _inFlight = false;

  /// Drop ticks while this viewer's previous hooks or submission are pending.
  /// The next browser tick supplies a fresh timestamp, with no catch-up queue.
  bool dispatch(double timestampMs, int fps, Future<void> Function() render) {
    if (_inFlight || !shouldRender(timestampMs, fps)) return false;
    _inFlight = true;
    unawaited(_run(render));
    return true;
  }

  Future<void> _run(Future<void> Function() render) async {
    try {
      await render();
    } finally {
      _inFlight = false;
    }
  }

  int _pacedFps = 0;
  double? _nextRenderDeadlineMs;

  bool shouldRender(double timestampMs, int targetFps) {
    final normalizedFps = targetFps > 0 ? targetFps : 0;
    if (normalizedFps == 0) {
      _pacedFps = 0;
      _nextRenderDeadlineMs = null;
      return true;
    }

    if (_pacedFps != normalizedFps || _nextRenderDeadlineMs == null) {
      _pacedFps = normalizedFps;
      _nextRenderDeadlineMs = timestampMs;
    }

    const toleranceMs = 1.0;
    final deadline = _nextRenderDeadlineMs!;
    if (deadline - timestampMs > toleranceMs) {
      return false;
    }

    final intervalMs = 1000.0 / normalizedFps;
    if (deadline <= timestampMs) {
      final missedIntervals =
          ((timestampMs - deadline) / intervalMs).floor() + 1;
      _nextRenderDeadlineMs = deadline + missedIntervals * intervalMs;
    } else {
      _nextRenderDeadlineMs = deadline + intervalMs;
    }
    return true;
  }
}
