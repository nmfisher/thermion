import 'package:logging/logging.dart';

/// Enable Dart sampling with --dart-define=THERMION_PROFILE_FRAMES=true.
/// Native sampling uses the thermion_dart build hook's profile_frames flag.
const profileFrames = bool.fromEnvironment('THERMION_PROFILE_FRAMES');

int frameBudgetUs(double displayHz, int targetFps) {
  final hz = displayHz.isFinite && displayHz > 0 ? displayHz : 60.0;
  return (1000000 / (targetFps > 0 && targetFps < hz ? targetFps : hz)).round();
}

class FrameSamples {
  final _samples = <int>[];

  ({int p50, int p95, int p99})? add(int us) {
    _samples.add(us);
    if (_samples.length < 120) return null;
    _samples.sort();
    int percentile(int p) => _samples[(_samples.length * p / 100).ceil() - 1];
    final result = (p50: percentile(50), p95: percentile(95), p99: percentile(99));
    _samples.clear();
    return result;
  }
}

class FrameProfile {
  static final _log = Logger('FrameProfile');
  static final _profiles = Expando<FrameProfile>();
  static FrameProfile of(Object owner) => _profiles[owner] ??= FrameProfile();
  static final _clock = Stopwatch()..start();
  static int get now => _clock.elapsedMicroseconds;

  final _windows = <String, FrameSamples>{};
  int? _input;
  int? _lastFrame;

  void input() => _input = now;

  // Input arriving while a hook awaits belongs to the next request.
  int? takeInput() {
    final input = _input;
    _input = null;
    return input;
  }

  void resetInterval() => _lastFrame = null;

  void dispatch(int frameUs, int receivedUs) {
    final last = _lastFrame;
    if (last != null && frameUs >= last) record('interval', frameUs - last);
    _lastFrame = frameUs;
    record('vsync-to-Dart', receivedUs - frameUs);
  }

  void record(String stage, int us) {
    if (_windows.length >= 64 && !_windows.containsKey(stage)) return;
    final values = (_windows[stage] ??= FrameSamples()).add(us);
    if (values != null) {
      _log.info('$stage (us) p50=${values.p50} p95=${values.p95} p99=${values.p99}');
    }
  }
}
