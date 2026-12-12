// Signed distance along Z is positive offshore. Both planes evaluate the
// same contour and swash, including the smaller fingers of the run-up.
float shoreZ(float x) {
    return 1.2 + .35 * sin(x * .6 + 1.0) + .15 * sin(x * 1.7);
}

float runUp(float x, float t) {
    float surge = sin(2.87 + .16 * x - t * 1.5);
    float fingers = surfaceFbm(vec2(x * 2.1, t * .38));
    return .53 + .35 * surge + .42 * (fingers - .5);
}
