import 'package:logging/logging.dart';

/// Enables Dart timings at compile time. Native probes use the independent
/// profile_frames build hook setting. See FRAME_PROFILING.md.
const profileFrames = bool.fromEnvironment('THERMION_PROFILE_FRAMES');

/// Non-overlapping batches of 120 observations in microseconds.
class FrameTimingWindow {
  final _samples = <int>[];

  /// Returns nearest-rank percentiles once per full batch, then starts over.
  ({int p50, int p95, int p99})? add(int elapsedUs) {
    _samples.add(elapsedUs);
    if (_samples.length < 120) return null;
    _samples.sort();
    int percentile(int p) => _samples[(_samples.length * p / 100).ceil() - 1];
    final result = (p50: percentile(50), p95: percentile(95), p99: percentile(99));
    _samples.clear();
    return result;
  }
}

/// Keeps each scheduler or app's observations separate without retaining it.
class FrameProfiler {
  static final _log = Logger('FrameProfiler');
  static final _profiles = Expando<FrameProfiler>();
  static FrameProfiler of(Object owner) => _profiles[owner] ??= FrameProfiler();

  /// Use only for differences between Dart timestamps. Vsync measurements
  /// use the scheduler's steady clock for both endpoints.
  static final _clock = Stopwatch()..start();
  static int get nowUs => _clock.elapsedMicroseconds;

  final _stages = <String, FrameTimingWindow>{};
  // Hook identities are weak keys. A removed hook cannot occupy a permanent
  // stage slot or keep its captured objects alive through the profiler.
  final _hooks = Expando<FrameTimingWindow>();
  int? _latestInputUs;
  int? _lastFrameUs;

  void recordInputEvent() => _latestInputUs = nowUs;

  /// Snapshot before awaiting hooks. New input belongs to the next request.
  int? consumeInputTimestamp() {
    final input = _latestInputUs;
    _latestInputUs = null;
    return input;
  }

  /// Keep completed samples but exclude the gap across a pause or stop.
  void resetInterval() => _lastFrameUs = null;

  /// Both timestamps are on the native steady clock, in microseconds.
  void recordFrameDispatch(int frameUs, int receivedUs) {
    final last = _lastFrameUs;
    if (last != null && frameUs >= last) record('frame-interval', frameUs - last);
    _lastFrameUs = frameUs;
    record('vsync-to-Dart', receivedUs - frameUs);
  }

  /// Record a fixed stage name. Use [recordHook] for dynamic callbacks.
  void record(String stage, int elapsedUs) {
    final values = (_stages[stage] ??= FrameTimingWindow()).add(elapsedUs);
    if (values != null) _report(stage, values);
  }

  /// Resolve the hook label only when reporting a completed batch.
  void recordHook(Future Function() hook, int elapsedUs) {
    final values = (_hooks[hook] ??= FrameTimingWindow()).add(elapsedUs);
    if (values != null) _report('hook.${identityHashCode(hook)} $hook', values);
  }

  void _report(String stage, ({int p50, int p95, int p99}) values) {
    _log.info('$stage (us) p50=${values.p50} p95=${values.p95} p99=${values.p99}');
  }
}
