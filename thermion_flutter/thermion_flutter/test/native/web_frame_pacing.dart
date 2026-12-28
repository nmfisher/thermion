import 'dart:io';

// CTest runs this file with a standalone Dart SDK and no package config.
// ignore: avoid_relative_lib_imports
import '../../lib/src/platform/src/web_frame_pacer.dart';

void main(List<String> args) {
  for (final fps in [24, 25, 30, 40]) {
    final pacer = WebFramePacer()..shouldDispatchFrame(0, 60);
    final timestamps = <String>[];
    for (var frame = 1; frame <= 600; frame++) {
      final ms = frame * 1000 / 60;
      if (pacer.shouldDispatchFrame(ms, fps)) {
        // Match the microsecond rounding in the Flutter web frame loop.
        timestamps.add('${(ms * 1000).round() * 1000}');
      }
    }
    if ((timestamps.length - fps * 10).abs() > 1) {
      throw StateError('$fps FPS produced ${timestamps.length} calls in 10s');
    }
    final result = Process.runSync(args.single, ['$fps', ...timestamps]);
    if (result.exitCode != 0) throw StateError(result.stderr);
  }
}
