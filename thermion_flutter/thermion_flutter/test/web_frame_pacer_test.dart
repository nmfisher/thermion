import 'package:flutter_test/flutter_test.dart';
import 'package:thermion_flutter/src/platform/src/web_frame_pacer.dart';

void main() {
  for (final rates in [
    [30, 60],
    [60, 30],
    [0, 24],
  ]) {
    test('viewers at $rates have independent deadlines on a 60 Hz display', () {
      final pacers = [WebFramePacer(), WebFramePacer()];
      final counts = [0, 0];
      for (var frame = 0; frame < 60; frame++) {
        for (var i = 0; i < pacers.length; i++) {
          if (pacers[i].shouldRender(frame * 1000 / 60, rates[i])) {
            counts[i]++;
          }
        }
      }
      expect(counts, [for (final rate in rates) rate == 0 ? 60 : rate]);
    });
  }

  test('changing or replacing one viewer leaves the other deadline alone', () {
    final first = WebFramePacer();
    final second = WebFramePacer();
    expect(first.shouldRender(0, 30), isTrue);
    expect(second.shouldRender(0, 30), isTrue);
    expect(first.shouldRender(8, 60), isFalse);
    expect(first.shouldRender(16, 60), isTrue);
    expect(second.shouldRender(8, 30), isFalse);
    expect(first.shouldRender(16, 0), isTrue);
    expect(WebFramePacer().shouldRender(16, 30), isTrue);
    expect(second.shouldRender(16, 30), isFalse);
    expect(second.shouldRender(33, 30), isTrue);
  });

  test('tightening the cap right after a frame keeps the new interval', () {
    final pacer = WebFramePacer();
    expect(pacer.shouldRender(0, 30), isTrue);
    // 30 -> 15 fps: the deadline becomes 0 + 66.67 ms, not the tick the
    // change landed on. On a 60 Hz display that skips three ticks.
    final renderedFrames = [
      for (var frame = 1; frame <= 5; frame++)
        if (pacer.shouldRender(frame * 1000 / 60, 15)) frame,
    ];
    expect(renderedFrames, [4]);
  });

  test('loosening the cap right after a frame keeps the new interval', () {
    final pacer = WebFramePacer();
    expect(pacer.shouldRender(0, 30), isTrue);
    // 30 -> 60 fps at +8 ms: too early for a 60 Hz frame (0 + 16.67 ms)...
    expect(pacer.shouldRender(8, 60), isFalse);
    // ...but the next 60 Hz tick at +16 ms is within the 1 ms tolerance.
    expect(pacer.shouldRender(16, 60), isTrue);
  });

  test(
    'a cap that changes on every tick still spaces frames by the interval',
    () {
      final pacer = WebFramePacer();
      final renderedAt = <double>[];
      for (var frame = 0; frame < 60; frame++) {
        final timestampMs = frame * 1000 / 60;
        // Alternate so that every tick looks like a fresh cap.
        if (pacer.shouldRender(timestampMs, frame.isEven ? 30 : 31)) {
          renderedAt.add(timestampMs);
        }
      }
      // Every other 60 Hz tick, not every tick.
      expect(renderedAt, hasLength(30));
      // Both caps imply at least 1000 / 31 ms between frames, less the
      // 1 ms tolerance.
      for (var i = 1; i < renderedAt.length; i++) {
        expect(
          renderedAt[i] - renderedAt[i - 1],
          greaterThanOrEqualTo(1000 / 31 - 1),
        );
      }
    },
  );

  test('the first paced frame is admitted immediately', () {
    expect(WebFramePacer().shouldRender(1234.5, 30), isTrue);
  });

  test('the first frame after the cap is removed and re-applied is admitted '
      'immediately', () {
    final pacer = WebFramePacer();
    expect(pacer.shouldRender(0, 30), isTrue);
    expect(pacer.shouldRender(16, 0), isTrue);
    expect(pacer.shouldRender(17, 30), isTrue);
  });
}
