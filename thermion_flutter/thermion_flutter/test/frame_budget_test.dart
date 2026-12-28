import 'package:flutter_test/flutter_test.dart';
import 'package:thermion_flutter/src/platform/src/frame_scheduler.dart';

void main() {
  test('an uncapped handler gets one display period', () {
    expect(frameBudgetUs(120, 0), 8333);
    expect(frameBudgetUs(59.94, -1), 16683);
  });

  test('a cap only extends the budget if it is below the display rate', () {
    expect(frameBudgetUs(120, 30), 33333);
    expect(frameBudgetUs(90, 120), 11111);
  });

  test('invalid display rates fall back to 60 Hz before applying the cap', () {
    for (final hz in [double.nan, double.infinity, 0.0, -1.0]) {
      expect(frameBudgetUs(hz, 0), 16667);
      expect(frameBudgetUs(hz, 30), 33333);
    }
  });
}
