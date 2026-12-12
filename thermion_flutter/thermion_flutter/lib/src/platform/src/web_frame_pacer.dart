/// Paces one viewer on the shared browser animation-frame timeline.
class WebFramePacer {
  int _pacedFps = 0;
  double? _nextRenderDeadlineMs;

  /// Timestamp of the last admitted frame; null when there was none and
  /// after the cap was removed.
  double? _lastRenderedMs;

  bool shouldRender(double timestampMs, int targetFps) {
    final normalizedFps = targetFps > 0 ? targetFps : 0;
    if (normalizedFps == 0) {
      _pacedFps = 0;
      _nextRenderDeadlineMs = null;
      _lastRenderedMs = null;
      return true;
    }

    if (_pacedFps != normalizedFps || _nextRenderDeadlineMs == null) {
      _pacedFps = normalizedFps;
      // Keep pacing anchored to the last rendered frame: a frame is never
      // admitted sooner than one new interval after it. Otherwise a
      // tightened cap would be broken once, and a caller changing the cap
      // on every tick would bypass pacing entirely.
      final lastRenderedMs = _lastRenderedMs;
      _nextRenderDeadlineMs = lastRenderedMs == null
          ? timestampMs
          : lastRenderedMs + 1000.0 / normalizedFps;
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
    _lastRenderedMs = timestampMs;
    return true;
  }
}
