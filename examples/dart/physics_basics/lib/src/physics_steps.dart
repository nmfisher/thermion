/// Run every simulation step, sampling only the two poses needed to interpolate.
/// With one step the previous frame's current pose is already the first sample.
double advancePhysics(
  double remaining,
  double step,
  void Function(double) update,
  void Function() sample,
) {
  while (remaining >= step) {
    update(step);
    remaining -= step;
    // Use the same subtraction as the loop so rounding at a step boundary
    // cannot discard a pose that the interpolator still needs.
    if (remaining - step < step) sample();
  }
  return remaining;
}
