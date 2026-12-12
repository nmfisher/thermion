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
    expect(first.shouldRender(8, 60), isTrue);
    expect(second.shouldRender(8, 30), isFalse);
    expect(first.shouldRender(16, 0), isTrue);
    expect(WebFramePacer().shouldRender(16, 30), isTrue);
    expect(second.shouldRender(16, 30), isFalse);
    expect(second.shouldRender(33, 30), isTrue);
  });
}
