// Wind ripples at progressively smaller scales. The gradients are analytic,
// so a layer costs one noise sample. Filter before the ripples become subpixel.
vec3 rippleNormal(vec3 n, vec2 p, float t, float strength) {
    float footprint = length(fwidth(p));
    const mat2 wind = mat2(.8, .6, -.6, .8);
    vec2 swell = surfaceNoise(p * vec2(1.4, 2.6) - vec2(.21, .47) * t).yz;
    vec2 chop = surfaceNoise(wind * p * vec2(5.0, 10.5) + vec2(.38, -.92) * t).yz;
    vec2 fine = surfaceNoise(p * vec2(19.0, 29.0) + vec2(-.72, 1.3) * t).yz;
    vec2 slope = swell * vec2(.09, .14);
    slope += (chop * wind) * vec2(.125, .13) * (1.0 - smoothstep(.035, .11, footprint));
    slope += fine * vec2(.115, .14) * (1.0 - smoothstep(.012, .045, footprint));
    return normalize(n + vec3(slope.x, 0.0, slope.y) * strength);
}

// A warped network of thin films with larger clearings and small bubbles.
// Coverage controls both the density and the thickness of the films.
float seaFoam(vec2 p, float coverage) {
    float footprint = length(fwidth(p));
    float patches = surfaceFbm(p * 4.3);
    vec2 uv = p * 18.0 + vec2(patches, surfaceNoise(p * 5.0).x) * 3.0;
    float lace = abs(surfaceNoise(uv).x - .5);
    float pores = surfaceNoise(uv * 2.7).x;
    float edge = coverage + (patches - .5) * .94;
    float film = 1.0 - smoothstep(.0, .07 + .12 * max(edge, 0.0), lace);
    film = mix(film, .5, smoothstep(.02, .07, footprint));
    float bubbles = mix(smoothstep(.2, .61, pores), .6, smoothstep(.008, .035, footprint));
    return smoothstep(.12, .65, edge) *
           mix(film * (.22 + .78 * bubbles), .29 + .71 * bubbles, smoothstep(.58, 1.3, edge));
}
