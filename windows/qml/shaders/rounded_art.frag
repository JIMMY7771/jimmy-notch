#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float w;
    float h;
    float r;
} ubuf;

layout(binding = 1) uniform sampler2D source;

void main() {
    vec2 sz = max(vec2(ubuf.w, ubuf.h), vec2(1.0));
    vec2 p = qt_TexCoord0 * sz;
    vec2 halfS = sz * 0.5;
    float rad = min(ubuf.r, min(halfS.x, halfS.y));

    vec2 q = abs(p - halfS) - (halfS - vec2(rad));
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rad;
    float alpha = clamp(0.5 - d * 1.35, 0.0, 1.0);
    if (alpha <= 0.001) {
        fragColor = vec4(0.0);
        return;
    }

    // 4-tap rotated-grid supersampling for crisp downscaled album art on 1x displays
    vec2 px = 1.0 / sz;
    vec4 c = (
        texture(source, qt_TexCoord0 + vec2( 0.18, -0.32) * px) +
        texture(source, qt_TexCoord0 + vec2( 0.32,  0.18) * px) +
        texture(source, qt_TexCoord0 + vec2(-0.18,  0.32) * px) +
        texture(source, qt_TexCoord0 + vec2(-0.32, -0.18) * px)
    ) * 0.25;

    fragColor = vec4(c.rgb * alpha, c.a * alpha) * ubuf.qt_Opacity;
}
