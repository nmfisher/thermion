// Import into a thermion_dart or thermion_flutter app. Sample a running renderer.
import 'package:thermion_dart/thermion_dart.dart';

class GpuSamples {
  final _ms = <int, double>{};
  bool _reading = false;
  int? _after;

  // Call after warm-up, before each fixed-duration test pass.
  Future<void> begin(FilamentApp app) async {
    final recent = await app.getFrameInfoHistory(count: 1);
    _after = recent.isEmpty ? null : recent.first.frameId;
    _ms.clear();
  }

  // Poll periodically during the pass. Await the last poll before reporting.
  Future<void> poll(FilamentApp app) async {
    if (_reading) return;
    _reading = true;
    try {
      for (final frame in await app.getFrameInfoHistory(count: 8)) {
        final nanos = frame.gpuFrameDurationInNanos;
        if (nanos == null || (_after != null && frame.frameId <= _after!)) {
          continue;
        }
        _ms[frame.frameId] = nanos / 1e6;
      }
    } finally {
      _reading = false;
    }
  }

  String report() {
    final times = _ms.values.toList()..sort();
    if (times.isEmpty) return 'No GPU timing samples available';
    String percentile(double fraction) =>
        times[(times.length * fraction).ceil() - 1].toStringAsFixed(2);
    return '${times.length} GPU samples, p50 ${percentile(.50)} ms, '
        'p95 ${percentile(.95)} ms';
  }
}
