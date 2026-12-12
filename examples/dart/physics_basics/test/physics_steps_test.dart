import '../lib/src/physics_steps.dart';

void main() {
  const step = 1 / 60;
  for (final dt in [
    0.0,
    step / 2,
    step,
    2 * step,
    3 * step,
    0.1,
    0.1 + step / 2,
  ]) {
    var remaining = dt;
    var expected = 0;
    while (remaining >= step) {
      remaining -= step;
      expected++;
    }
    var ticks = 0;
    final poses = <int>[];
    final actual = advancePhysics(
      dt,
      step,
      (_) => ticks++,
      () => poses.add(ticks),
    );
    if (ticks != expected ||
        actual != remaining ||
        poses.length != expected.clamp(0, 2) ||
        (expected > 0 && poses.last != expected) ||
        (expected > 1 && poses.first != expected - 1)) {
      throw StateError(
        'Unexpected steps or samples for $dt seconds: $ticks, $poses, $actual',
      );
    }
  }
}
