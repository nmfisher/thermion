// Continuous value noise and its analytic gradient. Keep the hash in high
// precision so the fractional bits survive on mobile GPUs.
float surfaceHash(highp vec2 cell) {
    highp vec3 p = fract(cell.xyx * vec3(.1031, .1030, .0973));
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

vec3 surfaceNoise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    float a = surfaceHash(i);
    float b = surfaceHash(i + vec2(1, 0));
    float c = surfaceHash(i + vec2(0, 1));
    float d = surfaceHash(i + 1.0);
    vec2 u = f * f * (3.0 - 2.0 * f);
    vec2 slope = vec2(b - a, c - a) + (a - b - c + d) * u.yx;
    return vec3(mix(mix(a, b, u.x), mix(c, d, u.x), u.y),
                6.0 * f * (1.0 - f) * slope);
}

float surfaceFbm(vec2 p) {
    // Rotate each octave to break up the square lattice.
    const mat2 octave = mat2(1.64, 1.23, -1.23, 1.64);
    float v = .56 * surfaceNoise(p).x;
    p = octave * p + 17.3;
    v += .29 * surfaceNoise(p).x;
    return v + .15 * surfaceNoise(octave * p + 4.2).x;
}
