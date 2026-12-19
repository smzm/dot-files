#version 440
// The VPN status box backdrop: the exit country's flag as a big, soft,
// colour-graded picture behind the text, the way a travel app would show it,
// not a sticker stuck on the right.
//
//   glow     the flag blurred and poured over the whole box, so the box takes
//            on the colours of the country
//   flag     the flag itself, larger than the box (cropped top, bottom and
//            right, never stretched), feathered into the box on its left, and
//            dimmer toward the bottom. It is blended into a blue-to-navy
//            gradient, so white turns icy and red turns deep, and it sways a
//            little like cloth, lit like folds
//   light    a slanted pane of light across the top right, a soft light from
//            above, a shade at the foot, and a glint that glides across now
//            and then
//
// Rounded corners are cut here too, so nothing else has to mask it.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 res;        // size of the box, px
    vec4 base;       // the box's own colour
    float radius;    // corner radius, px
    float aspect;    // flag width / height
    float phase;     // 0..1, one full loop of the sway
    float sheen;     // position of the glint; below -1 = off
    float intro;     // 0..1, how far the flag has arrived
};
layout(binding = 1) uniform sampler2D source;

const float TAU = 6.2831853;

float roundBox(vec2 p, vec2 hs, float r) {
    vec2 q = abs(p) - hs + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 px = uv * res;
    float ph = phase * TAU;
    float arrive = smoothstep(0.0, 1.0, intro);

    // --- the box
    float cover = clamp(0.5 - roundBox(px - res * 0.5, res * 0.5, radius), 0.0, 1.0);
    vec3 col = base.rgb;

    // 0 in the middle, 1 at the edges
    float vig = smoothstep(0.35, 1.05, length((uv - 0.5) * 2.0 * vec2(0.92, 1.0)));

    // The colour grade: azure at the top, deep navy at the foot.
    vec3 grade = mix(vec3(0.05, 0.14, 0.34), vec3(0.04, 0.50, 1.00), smoothstep(1.0, 0.0, uv.y));

    // --- where the flag goes: bigger than the box, bleeding off the right
    float fh = res.y * 1.30;
    float fw = fh * aspect;
    float slide = (1.0 - arrive) * 26.0;
    vec2 fc = vec2(res.x + 6.0 - fw * 0.5 + slide, res.y * 0.5);
    vec2 local = (px - fc) / vec2(fw, fh) + 0.5;      // 0..1 over the flag, before the sway

    // --- cloth: nearly still at the left, gently alive toward the free end
    float pole = smoothstep(0.0, 0.9, local.x);
    float a1 = local.x * 5.0 - ph;
    float a2 = local.x * 9.0 + local.y * 2.0 - 2.0 * ph;
    float wave = (sin(a1) + 0.30 * sin(a2)) * pole;
    float slope = (5.0 * cos(a1) + 0.30 * 9.0 * cos(a2)) * pole;
    vec2 p = vec2(local.x + 0.010 * pole * cos(a1) * arrive,
                  local.y - wave * 0.028 * (0.25 + 0.75 * arrive));
    float shade = clamp(1.0 + slope * 0.020 * (0.3 + 0.7 * pole), 0.84, 1.18);

    // --- glow: the flag, heavily blurred (a coarse mip level plus a wide disc of
    // taps, so no streaks), poured over the whole box
    vec3 glow = vec3(0.0);
    for (int i = 0; i < 24; i++) {
        float r = sqrt((float(i) + 0.5) / 24.0) * 0.22;
        float a = float(i) * 2.39996;
        glow += texture(source, clamp(uv + vec2(cos(a) * 0.8, sin(a)) * r, 0.0, 1.0), 3.0).rgb;
    }
    glow /= 24.0;
    float glowAmt = (0.10 + 0.34 * smoothstep(0.05, 0.95, uv.x)) * (1.0 - 0.55 * vig) * arrive;
    col = mix(col, mix(glow, grade, 0.30) * 0.74, glowAmt);

    // --- the flag itself, blended into the grade
    vec3 fcol = texture(source, clamp(p, 0.0, 1.0)).rgb;
    float luma = dot(fcol, vec3(0.299, 0.587, 0.114));
    fcol = mix(fcol, grade * (0.50 + 0.95 * luma), 0.24) * shade;
    fcol *= 0.88;                                                         // keep bright flags off the text
    fcol += vec3(0.06) * smoothstep(0.55, 0.0, local.y);                  // light from above
    float band = (local.x + local.y * 0.35 - sheen) / 0.10;
    fcol += vec3(0.16) * exp(-band * band) * step(-1.0, sheen);           // the glint

    float feather = smoothstep(0.0, 0.62, local.x);                       // melts into the box on its left
    float foot = mix(1.0, 0.50, smoothstep(0.40, 1.0, uv.y));             // dimmer toward the bottom
    float fa = feather * foot * 0.84 * arrive;
    col = mix(col, fcol, fa);

    // --- light and shade over everything
    float slant = (px.x + px.y * 0.9) / res.x;                            // a slanted pane of light, top right
    col += vec3(0.055) * smoothstep(0.60, 0.64, slant) * (1.0 - smoothstep(0.0, 1.0, uv.y)) * arrive;
    col *= 1.0 - 0.30 * smoothstep(0.50, 1.0, uv.y) * arrive;             // shade at the foot
    col *= 1.0 - 0.14 * vig * arrive;                                     // softly into the corners

    fragColor = vec4(col, 1.0) * cover * qt_Opacity;
}
