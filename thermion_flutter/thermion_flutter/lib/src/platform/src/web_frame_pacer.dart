/// Paces one viewer's Dart frame callbacks on the browser animation timeline.
class WebFramePacer {
  int _lastDispatchFps = 0;
  double? _lastDispatchMs;
  double _nextDeadlineMs = 0;

  /// Returns true and advances the schedule when this viewer is due.
  bool shouldDispatchFrame(double timestampMs, int targetFps) {
    if (targetFps <= 0) {
      _lastDispatchFps = 0;
      _lastDispatchMs = null;
      return true;
    }

    const toleranceMs = 1.0;
    final intervalMs = 1000.0 / targetFps;
    if (targetFps != _lastDispatchFps) {
      // A cap change must still respect the interval since the last dispatch.
      final last = _lastDispatchMs;
      if (last != null && last + intervalMs - timestampMs > toleranceMs) {
        return false;
      }
      // On main-thread web, FrameRateGate sees the new cap on this tick.
      // Start both schedules here, even if the browser tick arrived late.
      _lastDispatchFps = targetFps;
      _nextDeadlineMs = timestampMs + intervalMs;
    } else {
      if (_nextDeadlineMs - timestampMs > toleranceMs) return false;

      // Keep the cadence across late ticks without dispatching catch-up frames.
      final elapsedMs = timestampMs - _nextDeadlineMs;
      final intervals = elapsedMs > 0
          ? (elapsedMs / intervalMs).floor() + 1
          : 1;
      _nextDeadlineMs += intervals * intervalMs;
    }
    _lastDispatchMs = timestampMs;
    return true;
  }
}
