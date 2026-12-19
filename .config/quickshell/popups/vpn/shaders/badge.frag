#version 440
// A small flag for the bar: true proportions, rounded corners, a little
// light from above so it reads as a badge and not a sticker.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 res;        // size of the badge, px
    float radius;    // corner radius, px
};
layout(binding = 1) uniform sampler2D source;

float roundBox(vec2 p, vec2 hs, float r) {
    vec2 q = abs(p) - hs + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 px = uv * res;
    float d = roundBox(px - res * 0.5, res * 0.5, radius);
    float cover = clamp(0.5 - d, 0.0, 1.0);
    vec3 col = texture(source, uv).rgb;
    col += vec3(0.10) * smoothstep(0.55, 0.0, uv.y);          // top light
    col *= 1.0 - 0.14 * smoothstep(0.55, 1.0, uv.y);          // bottom shade
    col = mix(col, vec3(1.0), 0.16 * (1.0 - smoothstep(0.0, 1.2, -d)));   // thin rim light
    fragColor = vec4(col, 1.0) * cover * qt_Opacity;
}
