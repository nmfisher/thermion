import 'package:test/test.dart';
import 'package:thermion_dart/src/frame_profile.dart';

void main() {
  test('nearest-rank windows reset after each 120 samples', () {
    final samples = FrameSamples();
    for (final offset in [0, 120]) {
      for (int i = 120; i > 1; --i) {
        expect(samples.add(offset + i), isNull);
      }
      expect(samples.add(offset + 1), (p50: offset + 60, p95: offset + 114, p99: offset + 119));
    }
  });

  test('budgets account for the display, invalid rates and FPS caps', () {
    expect(frameBudgetUs(120, 0), 8333);
    expect(frameBudgetUs(120, 30), 33333);
    expect(frameBudgetUs(90, 120), 11111);
    expect(frameBudgetUs(double.nan, 0), 16667);
    expect(frameBudgetUs(0, 30), 33333);
  });

  test('input is consumed once and only by the matching app', () {
    final a = FrameProfile.of(Object());
    final b = FrameProfile.of(Object());
    a.input();
    expect(b.takeInput(), isNull);
    expect(a.takeInput(), isNotNull);
    expect(a.takeInput(), isNull);
  });
}
