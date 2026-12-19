#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix; float qt_Opacity;
    float time; vec2 res; vec2 orb;
    float day; float dusk; float phase; float cloud; float rain;
    float snow; float fog; float storm; float wind; float radius;
    vec4 bg;
};


// Vignette: darkens only the left and right edges, so the centre of the sky
// (top and bottom included) stays clear and the day/night colour reads at a
// glance. 0 = off, 1 = black edges.
const float VIGNETTE = 0.6;
// How far in from the left / right edge it reaches, in pixels.
const float VIGNETTE_SIDE = 110.0;

float hash(vec2 p) {
    vec3 q = fract(vec3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}
float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x),
               mix(hash(i + vec2(0, 1)), hash(i + vec2(1)), f.x), f.y);
}
float fbm(vec2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 6; i++) { v += a * noise(p); p = p * 2.03 + 7.1; a *= 0.5; }
    return v;
}

float ridge(float x, float seed) {
    float v = 0.0, a = 0.55, f = 1.0;
    for (int i = 0; i < 6; i++) {
        v += a * (1.0 - abs(noise(vec2(x * f, seed)) * 2.0 - 1.0));
        f *= 2.1; a *= 0.47;
    }
    return v;
}

void main() {
    vec2 px = qt_TexCoord0 * res;
    vec2 uv = qt_TexCoord0;
    float horizon = res.y - 30.0;
    float h = clamp((horizon - px.y) / horizon, 0.0, 1.0);   // 0 horizon, 1 zenith
    float grey = clamp(max(cloud - 0.45, 0.0) * 1.7 + storm + rain * 0.4, 0.0, 1.0);
    float night = 1.0 - day;
    float d = length(px - orb);

    // atmosphere: deep zenith, pale hazy horizon, scattering around the sun
    vec3 zen = mix(vec3(0.004, 0.008, 0.03), vec3(0.035, 0.17, 0.48), day);
    vec3 hor = mix(vec3(0.045, 0.07, 0.15), vec3(0.50, 0.69, 0.86), day);
    zen = mix(zen, vec3(0.08, 0.09, 0.27), dusk * 0.75);
    hor = mix(hor, vec3(0.99, 0.45, 0.19), dusk * 0.9);
    zen = mix(zen, mix(vec3(0.02, 0.025, 0.04), vec3(0.16, 0.20, 0.27), day), grey);
    hor = mix(hor, mix(vec3(0.06, 0.07, 0.10), vec3(0.46, 0.50, 0.56), day), grey);
    vec3 sky = mix(hor, zen, pow(h, 0.55));
    vec3 mid = mix(vec3(1.0, 0.30, 0.22), sky, smoothstep(0.0, 0.3, abs(h - 0.3)));
    sky = mix(sky, mid, dusk * 0.35 * (1.0 - grey));
    float clear = (1.0 - grey * 0.96) * (1.0 - fog * 0.55);
    vec3 sunCol = mix(vec3(1.0, 0.93, 0.78), vec3(1.0, 0.55, 0.22), dusk);
    vec3 light = mix(vec3(0.45, 0.55, 0.80), sunCol, day);
    sky += light * (exp(-d / 90.0) * 0.22 + exp(-d / 28.0) * 0.28) * clear * mix(0.35, 1.0, day);
    vec3 col = sky;

    // stars of varied brightness and colour, plus a faint milky way
    if (day < 0.5) {
        float dark = night * clear * smoothstep(0.02, 0.35, h);
        float band = exp(-pow((uv.y - 0.75 + uv.x * 0.6) * 4.5, 2.0));
        col += vec3(0.20, 0.22, 0.34) * band * pow(fbm(px / 22.0), 2.0) * dark * 0.7;
        for (int i = 0; i < 2; i++) {
            float s = i == 0 ? 5.0 : 17.0;
            vec2 cell = floor(px / s);
            vec2 sp = (cell + 0.2 + 0.6 * vec2(hash(cell), hash(cell + 9.0))) * s;
            float mag = pow(hash(cell + 5.0), i == 0 ? 14.0 : 5.0);
            float tw = 0.75 + 0.25 * sin(time * (1.0 + 3.0 * hash(cell + 3.0)) + 40.0 * hash(cell));
            vec3 tint = mix(vec3(0.7, 0.8, 1.0), vec3(1.0, 0.85, 0.7), hash(cell + 17.0));
            col += tint * mag * tw * dark * exp(-dot(px - sp, px - sp) * (i == 0 ? 2.2 : 1.3));
        }
    }

    if (day >= 0.5) {   // sun: white-hot core inside a soft bloom
        col += sunCol * exp(-d * d / 420.0) * 0.55 * clear;
        col = mix(col, mix(vec3(1.0, 0.99, 0.95), sunCol, smoothstep(5.0, 12.0, d)),
                  smoothstep(12.5, 9.5, d) * clear);
    } else {            // moon: lit sphere with maria and craters
        vec2 m = (px - orb) / 13.0;
        float r2 = dot(m, m);
        vec3 n = vec3(m, sqrt(max(1.0 - r2, 0.0)));
        vec3 l = vec3(sin(phase * 6.28318), 0.0, -cos(phase * 6.28318));
        float lit = smoothstep(-0.08, 0.3, dot(n, l));
        float maria = smoothstep(0.42, 0.68, fbm(m * 2.2 + 4.0));
        float crater = fbm(m * 9.0) - 0.5;
        vec3 moon = vec3(0.92, 0.91, 0.87) * (1.0 - maria * 0.38 + crater * 0.35) * (0.65 + 0.35 * n.z);
        col = mix(col, moon * lit + sky * (1.0 - lit * 0.8), smoothstep(1.06, 0.93, sqrt(r2)) * clear);
    }

    // clouds on a perspective plane, self-shadowed towards the light
    if (cloud > 0.01) {
        float depth = 1.0 / (h + 0.22);
        vec2 p = vec2((px.x - res.x * 0.5) / 120.0 * depth, depth * 2.3);
        p.x -= time * (0.025 + wind * 0.22);
        vec2 warp = vec2(fbm(p * 1.3 + time * 0.012), fbm(p * 1.3 + 5.2)) * 0.9;
        vec2 toL = normalize(orb - px + 0.001) * 0.16;
        float n = fbm(p + warp);
        float n2 = fbm(p + warp + toL);
        float edge = 0.74 - cloud * 0.42;
        float dens = smoothstep(edge, edge + 0.28, n);
        float shade = clamp(0.55 + (n - n2) * 3.2, 0.0, 1.0);
        vec3 lit = mix(vec3(0.10, 0.13, 0.22), mix(vec3(1.0, 0.98, 0.96), vec3(1.0, 0.62, 0.40), dusk), day);
        vec3 dim = mix(vec3(0.025, 0.035, 0.07), mix(vec3(0.38, 0.45, 0.58), vec3(0.30, 0.18, 0.30), dusk), day);
        vec3 cc = mix(dim, lit, shade);
        cc = mix(cc, cc * 0.42, clamp(storm + rain * 0.55, 0.0, 1.0));
        cc += light * exp(-d / 40.0) * (1.0 - dens) * 0.8 * clear;   // silver lining
        cc = mix(hor, cc, smoothstep(0.0, 0.35, h));
        col = mix(col, cc, dens * 0.95);
    }

    // lightning: forked bolt lights the clouds
    float beat = floor(time / 4.0), f = fract(time / 4.0) * 4.0;
    float flash = (exp(-f * 12.0) + step(0.22, f) * exp(-(f - 0.22) * 9.0)) * storm;
    float bx = res.x * (0.5 + 0.4 * hash(vec2(beat, 1.0))) + (fbm(vec2(px.y / 16.0, beat)) - 0.5) * 70.0;
    float fork = bx + max(px.y - 45.0, 0.0) * 0.8 + (noise(vec2(px.y / 5.0, beat)) - 0.5) * 9.0;
    float bolt = exp(-abs(px.x - bx) * 1.6) + exp(-abs(px.x - fork) * 2.2) * step(45.0, px.y) * step(px.y, 85.0)
               + exp(-abs(px.x - bx) / 14.0) * 0.25;
    col += (vec3(0.22, 0.26, 0.45) * (0.4 + fbm(px / 40.0)) + vec3(0.9, 0.92, 1.0) * bolt) * flash;

    // three mountain ranges fading into haze
    for (int i = 0; i < 3; i++) {
        float k = float(i) / 2.0;
        float y = res.y - mix(20.0, -4.0, k) - ridge(px.x / mix(95.0, 190.0, k) + float(i) * 7.3, float(i) * 3.1 + 2.0)
                  * mix(38.0, 24.0, k);
        vec3 rock = mix(vec3(0.008, 0.012, 0.022), vec3(0.07, 0.11, 0.11), day);
        float snowcap = snow * smoothstep(14.0, 0.0, px.y - y + 9.0 * noise(px / 5.0));
        rock = mix(rock, vec3(0.75, 0.80, 0.90) * (0.2 + 0.8 * day), max(snowcap, snow * 0.3));
        rock *= 0.85 + 0.3 * fbm(px / vec2(5.0, 11.0));
        vec3 layer = mix(rock, hor, (1.0 - k) * 0.62 + fog * 0.3 * (1.0 - k));
        layer += sunCol * dusk * smoothstep(3.0, 0.0, px.y - y) * 0.2 * clear;
        col = mix(col, layer, smoothstep(y - 0.6, y + 0.6, px.y));
        float mist = fbm(vec2(px.x / 75.0 - time * 0.04 * (1.0 + k), px.y / 14.0 + float(i) * 4.0));
        vec3 haze = mix(hor, vec3(0.75, 0.78, 0.82) * (0.25 + 0.75 * day), fog);
        col = mix(col, haze, clamp(fog * (0.25 + mist * 0.75) * smoothstep(20.0, 90.0, px.y)
                  + 0.16 * mist * (1.0 - k) * smoothstep(horizon - 18.0, horizon + 8.0, px.y), 0.0, 0.92));
    }

    // wind: a few faint gust wisps
    float gust = fbm(vec2(px.x / 90.0 - time * 1.4, px.y / 5.0 + sin(px.x / 60.0)));
    col = mix(col, hor + 0.2, smoothstep(0.60, 0.85, gust) * wind * 0.3);

    // rain: far drizzle to near streaks, plus a grey veil
    col = mix(col, hor, rain * 0.18 * fbm(vec2(px.x / 40.0 + px.y / 120.0 - time * 0.6, 2.0)));
    for (int i = 0; i < 4; i++) {
        float s = 0.55 + float(i) * 0.38;
        vec2 r = vec2((px.x + px.y * (0.14 + wind * 0.5)) / (5.0 * s), px.y / (38.0 * s));
        float id = floor(r.x);
        r.y -= time * (7.0 - float(i) * 0.6) + hash(vec2(id, s)) * 13.0;
        float on = step(1.0 - rain * 0.55, hash(vec2(id, floor(r.y))));
        float off = 0.25 + 0.5 * hash(vec2(id, s + 2.0));
        float line = smoothstep(0.11, 0.0, abs(fract(r.x) - off))
                     * smoothstep(0.0, 0.8, fract(r.y)) * smoothstep(0.95, 0.8, fract(r.y));
        col = mix(col, hor * 0.6 + 0.35 * light + 0.15, on * line * (0.55 - float(i) * 0.07));
    }

    // snow: small sharp flakes far away, big soft ones up close
    for (int i = 0; i < 5; i++) {
        float fi = float(i), s = 9.0 + fi * 8.0;
        vec2 p = px + vec2(sin(time * 0.7 + px.y / (20.0 + fi * 6.0) + fi * 2.0) * (3.0 + fi * 2.0)
                           - time * wind * (30.0 + fi * 15.0), -time * (9.0 + fi * 8.0));
        vec2 id = floor(p / s) + fi * 31.0;
        vec2 o = (0.2 + 0.6 * vec2(hash(id + 1.3), hash(id + 4.7))) * s;
        float size = (0.6 + fi * 0.55) * (0.6 + 0.8 * hash(id + 8.0));
        float flake = smoothstep(size, size * fi * 0.1, length(mod(p, s) - o));
        col = mix(col, vec3(0.92, 0.95, 1.0) * (0.55 + 0.45 * day),
                  flake * step(1.0 - snow * 0.55, hash(id)) * (0.95 - fi * 0.11));
    }

    // vignette: left and right edges only
    float vig = 1.0 - smoothstep(0.0, VIGNETTE_SIDE, min(px.x, res.x - px.x));
    col *= 1.0 - VIGNETTE * vig;

    // melt into the card below
    col = mix(col, bg.rgb, smoothstep(res.y - 30.0, res.y - 1.0, px.y));
    col += (hash(px + fract(time)) - 0.5) / 110.0;

    // round the top corners to match the card (premultiplied alpha)
    vec2 cc = vec2(max(radius - px.x, px.x - (res.x - radius)), radius - px.y);
    float alpha = 1.0 - smoothstep(radius - 0.7, radius + 0.7, length(max(cc, 0.0)));

    fragColor = vec4(col, 1.0) * alpha * qt_Opacity;
}
