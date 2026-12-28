import 'dart:async';

/// Paces one viewer's Dart frame callbacks on the browser animation timeline.
class WebFramePacer {
  int _lastDispatchFps = 0;
  double? _lastDispatchMs;
  double _nextDeadlineMs = 0;
  bool _renderInProgress = false;

  /// Returns true if this browser frame started a render for this viewer.
  ///
  /// A request-frame hook can still be running when the browser asks for
  /// another frame. Skip that frame so the same hook cannot run twice at
  /// once. The next browser callback supplies its own timestamp.
  bool tryDispatchFrame(
    double timestampMs,
    int targetFps,
    Future<void> Function() render, {
    required void Function(Object, StackTrace) onError,
  }) {
    if (_renderInProgress || !shouldDispatchFrame(timestampMs, targetFps)) {
      return false;
    }
    _renderInProgress = true;
    unawaited(_renderFrame(render, onError));
    return true;
  }

  Future<void> _renderFrame(
    Future<void> Function() render,
    void Function(Object, StackTrace) onError,
  ) async {
    try {
      await render();
    } catch (error, stack) {
      onError(error, stack);
    } finally {
      _renderInProgress = false;
    }
  }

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
