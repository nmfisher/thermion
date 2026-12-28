import 'package:logging/logging.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/src/frame_profile.dart';

void main() {
  test('nearest-rank windows reset after each 120 samples', () {
    final samples = FrameTimingWindow();
    for (final offset in [0, 120]) {
      for (int i = 120; i > 1; --i) {
        expect(samples.add(offset + i), isNull);
      }
      expect(samples.add(offset + 1), (p50: offset + 60, p95: offset + 114, p99: offset + 119));
    }
  });

  test('input is consumed once and only by the matching app', () {
    final a = FrameProfiler.of(Object());
    final b = FrameProfiler.of(Object());
    a.recordInputEvent();
    expect(b.consumeInputTimestamp(), isNull);
    expect(a.consumeInputTimestamp(), isNotNull);
    expect(a.consumeInputTimestamp(), isNull);
  });

  group('stage reports', () {
    late FrameProfiler profile;
    late List<String> messages;

    setUp(() {
      profile = FrameProfiler.of(Object());
      messages = [];
      final subscription = Logger.root.onRecord
          .where((event) => event.loggerName == 'FrameProfiler')
          .listen((event) => messages.add(event.message));
      addTearDown(subscription.cancel);
    });

    test('transient hooks cannot displace built-in stages or another hook', () {
      for (var i = 0; i < 80; i++) {
        profile.recordHook(() async => i, 10);
      }
      Future<void> activeHook() async {}
      for (var i = 0; i < 120; i++) {
        profile.recordHook(activeHook, 5);
        profile.record('input-to-render-request', 20);
      }
      expect(messages, hasLength(2));
      expect(messages.first, startsWith('hook.'));
      expect(messages.first, endsWith('p50=5 p95=5 p99=5'));
      expect(messages.last, 'input-to-render-request (us) p50=20 p95=20 p99=20');
    });

    test('pausing excludes the idle gap and preserves completed intervals', () {
      for (var i = 0; i < 120; i++) {
        profile.recordFrameDispatch(i * 10000, i * 10000 + 42);
      }
      expect(messages, ['vsync-to-Dart (us) p50=42 p95=42 p99=42']);
      profile.resetInterval();
      profile.recordFrameDispatch(9000000, 9000042);
      expect(messages, hasLength(1));
      profile.recordFrameDispatch(9010000, 9010042);
      expect(messages.last, 'frame-interval (us) p50=10000 p95=10000 p99=10000');
    });
  });
}
