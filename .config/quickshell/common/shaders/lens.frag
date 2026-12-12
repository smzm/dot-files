#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix; float qt_Opacity;
    float radius; vec2 res;
};
layout(binding = 1) uniform sampler2D source;

const float VIGNETTE = 0.75;   // 0 = off, 1 = black corners

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 px = uv * res;
    // 0 in the middle of the sky, 1 at the border
    float k = smoothstep(0.25, 1.15, length((uv - vec2(0.5, 0.42)) * vec2(2.0, 1.7)));

    vec3 col = vec3(0.0);
    for (int i = 0; i < 32; i++) {                 // golden-angle disc blur
        float r = sqrt((float(i) + 0.5) / 32.0) * k * 9.0;
        float a = float(i) * 2.39996;
        col += texture(source, clamp(uv + vec2(cos(a), sin(a)) * r / res, 0.0, 1.0)).rgb;
    }
    col /= 32.0;

    // lift the centre; darken the border, but leave the bottom blend alone
    float bottom = smoothstep(res.y - 30.0, res.y - 4.0, px.y);
    vec3 centre = col * 1.12 + vec3(0.035, 0.05, 0.085) * (1.0 - k);
    col = mix(centre * (1.0 - 0.58 * k), col, bottom);

    // oval vignette: strongest in the corners, fading out before the bottom blend
    float v = smoothstep(0.5, 1.3, length((uv - vec2(0.5, 0.45)) * vec2(1.75, 1.6)));
    col *= 1.0 - VIGNETTE * v * (1.0 - bottom);

    vec2 c = vec2(max(radius - px.x, px.x - (res.x - radius)), radius - px.y);
    float alpha = 1.0 - smoothstep(radius - 0.7, radius + 0.7, length(max(c, 0.0)));
    fragColor = vec4(col, 1.0) * alpha * qt_Opacity;
}
