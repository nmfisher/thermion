// Use the same horizon and solar aureole in the sky and the wave reflections.
vec3 oceanSky(vec3 ray, vec3 sun, vec3 sky) {
    float height = max(ray.y, 0.0);
    float haze = exp(-height * 15.0);
    float solarDistance = length(ray - sun);
    vec3 color = sky * mix(vec3(.045, .13, .29), vec3(.62, .58, .54), haze);
    color += vec3(.48, .123, .015) * sqrt(haze) * exp(-solarDistance * 5.2);
    color += vec3(1.6, .49, .07) * exp(-solarDistance * 25.0);
    return color;
}
