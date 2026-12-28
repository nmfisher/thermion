// Each entry is (world X, world Z, timestamp). The soft rim is displaced
// outwards as the tread compresses the snow beneath it.
vec3 snowPrint(vec2 p) {
    vec3 result = vec3(0);
    for (int i = 0; i < 12; i++) {
        vec3 stamp = materialParams.footprints[i];
        vec2 q = p - stamp.xy;
        float age = (materialParams.time - stamp.z) / materialParams.lifetime;
        if (age < 0.0 || age >= 1.0 || dot(q,q) > .16) continue;
        float side = mod(float(i),2.0) * 2.0 - 1.0;
        q.x += side * q.y * .14;
        vec2 toe = (q+vec2(0,.094))*vec2(1.0,.70);
        vec2 heel = abs(q-vec2(0,.148))-vec2(.045,.028);
        float d = min(length(toe)-.114, length(max(heel,0.0))-.046);
        float sole = 1.0 - smoothstep(-.025,.018,d);
        float rim = 1.0 - smoothstep(.002,.071,abs(d-.033));
        float tread = smoothstep(-.2,.34,cos((q.y-.46*abs(q.x))*125.0));
        float load = 1.0 - smoothstep(.12,1.0,age);
        result = max(result,vec3(sole,rim,sole*tread)*load);
    }
    return result;
}

float snowHeight(vec2 p, vec3 shape) {
    float drift = .036*sin(p.x*3.1+sin(p.y*2.1)) + .023*sin(p.y*4.2+p.x*1.7);
    return drift + materialParams.depth * (.022*shape.y - .068*shape.x);
}
