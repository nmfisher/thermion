import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:thermion_flutter/src/platform/src/web_frame_pacer.dart';

void main() {
  test(
    'a slow hook only blocks its own viewer and skipped frames are discarded',
    () async {
      final first = WebFramePacer();
      final second = WebFramePacer();
      final release = Completer<void>();
      final calls = <int>[];

      bool tick(WebFramePacer viewer, int timeMs) => viewer.tryDispatchFrame(
        timeMs.toDouble(),
        30,
        () async {
          calls.add(timeMs);
          if (timeMs == 0) await release.future;
        },
        onError: (error, stack) => fail('Unexpected render failure: $error'),
      );

      expect(tick(first, 0), isTrue);
      expect(tick(first, 34), isFalse);
      expect(tick(second, 34), isTrue);
      expect(tick(first, 67), isFalse);
      release.complete();
      await Future<void>.delayed(Duration.zero);
      expect(calls, [0, 34]);

      // The skipped 67 ms frame must not postpone the next render to 100 ms.
      expect(tick(first, 83), isTrue);
      expect(calls, [0, 34, 83]);
    },
  );

  test(
    'a failed render reports the error and lets the next frame run',
    () async {
      final viewer = WebFramePacer();
      final failure = StateError('render failed');
      final errors = <Object>[];

      bool tick(double timeMs, Future<void> Function() render) =>
          viewer.tryDispatchFrame(
            timeMs,
            0,
            render,
            onError: (error, stack) => errors.add(error),
          );

      expect(tick(0, () => throw failure), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(tick(17, () async => throw failure), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(errors, [failure, failure]);
      expect(tick(34, () async {}), isTrue);
    },
  );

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
          if (pacers[i].shouldDispatchFrame(frame * 1000 / 60, rates[i])) {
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
    expect(first.shouldDispatchFrame(0, 30), isTrue);
    expect(second.shouldDispatchFrame(0, 30), isTrue);
    expect(first.shouldDispatchFrame(8, 60), isFalse);
    expect(first.shouldDispatchFrame(16, 60), isTrue);
    expect(second.shouldDispatchFrame(8, 30), isFalse);
    expect(first.shouldDispatchFrame(16, 0), isTrue);
    expect(WebFramePacer().shouldDispatchFrame(16, 30), isTrue);
    expect(second.shouldDispatchFrame(16, 30), isFalse);
    expect(second.shouldDispatchFrame(33, 30), isTrue);
  });

  test('tightening the cap right after a frame keeps the new interval', () {
    final pacer = WebFramePacer();
    expect(pacer.shouldDispatchFrame(0, 30), isTrue);
    // 30 -> 15 fps: the deadline becomes 0 + 66.67 ms, not the tick the
    // change landed on. On a 60 Hz display that skips three ticks.
    final renderedFrames = [
      for (var frame = 1; frame <= 5; frame++)
        if (pacer.shouldDispatchFrame(frame * 1000 / 60, 15)) frame,
    ];
    expect(renderedFrames, [4]);
  });

  test('a new cap starts its cadence on the first eligible display tick', () {
    final pacer = WebFramePacer();
    expect(pacer.shouldDispatchFrame(0, 60), isTrue);
    // At 24 FPS the first eligible tick is at 50 ms. The native gate then
    // expects the next frame at 91.67 ms, so the 83.33 ms tick is too early.
    final frames = [
      for (var i = 1; i <= 12; i++)
        if (pacer.shouldDispatchFrame(i * 1000 / 60, 24)) i,
    ];
    expect(frames, [3, 6, 8, 11]);
  });

  test('a cap never dispatched to the engine leaves its deadline intact', () {
    final pacer = WebFramePacer();
    expect(pacer.shouldDispatchFrame(0, 24), isTrue);
    expect(pacer.shouldDispatchFrame(50, 24), isTrue);
    expect(pacer.shouldDispatchFrame(66, 15), isFalse);
    // The 24 FPS schedule still has its third deadline at 83.33 ms.
    expect(pacer.shouldDispatchFrame(83, 24), isTrue);
  });

  test('loosening the cap right after a frame keeps the new interval', () {
    final pacer = WebFramePacer();
    expect(pacer.shouldDispatchFrame(0, 30), isTrue);
    // 30 -> 60 fps at +8 ms: too early for a 60 Hz frame (0 + 16.67 ms)...
    expect(pacer.shouldDispatchFrame(8, 60), isFalse);
    // ...but the next 60 Hz tick at +16 ms is within the 1 ms tolerance.
    expect(pacer.shouldDispatchFrame(16, 60), isTrue);
  });

  test(
    'a cap that changes on every tick still spaces frames by the interval',
    () {
      final pacer = WebFramePacer();
      final renderedAt = <double>[];
      for (var frame = 0; frame < 60; frame++) {
        final timestampMs = frame * 1000 / 60;
        // Alternate so that every tick looks like a fresh cap.
        if (pacer.shouldDispatchFrame(timestampMs, frame.isEven ? 30 : 31)) {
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
    expect(WebFramePacer().shouldDispatchFrame(1234.5, 30), isTrue);
  });

  test('the first frame after the cap is removed and re-applied is admitted '
      'immediately', () {
    final pacer = WebFramePacer();
    expect(pacer.shouldDispatchFrame(0, 30), isTrue);
    expect(pacer.shouldDispatchFrame(16, 0), isTrue);
    expect(pacer.shouldDispatchFrame(17, 30), isTrue);
  });
}
