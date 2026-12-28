// The sky dome and the ocean sample the same sunset and moving cloud layer.
vec3 oceanSky(vec3 ray, vec3 sun, vec3 sky) {
    float height = max(ray.y, 0.0);
    float haze = exp(-height * 10.0);
    float solarDistance = length(ray - sun);
    vec3 color = sky * mix(vec3(.025, .09, .28), vec3(.68, .52, .42), haze);
    color += vec3(.74, .17, .018) * sqrt(haze) * exp(-solarDistance * 3.0);
    color += vec3(1.25, .34, .062) * exp(-solarDistance * 19.0);
    return color;
}

float oceanClouds(vec3 ray, float time) {
    vec2 uv = ray.xz / max(.05, ray.y + .08);
    uv.x += time * .024;
    float clouds = surfaceFbm(uv * vec2(1.1, 1.95));
    float detail = surfaceFbm(uv * 6.0 + clouds * 1.4);
    return smoothstep(.36, .73, clouds * .68 + detail * .32) * smoothstep(.0, .09, ray.y);
}

vec3 cloudLight(vec3 ray, vec3 sun, vec3 sky, float density) {
    vec3 lining = vec3(.85, .30, .064) * exp(-length(ray - sun) * 3.2);
    vec3 cloudColor = vec3(.014, .022, .055) + lining * (1.25 - density);
    return mix(sky, cloudColor, density * .86);
}
