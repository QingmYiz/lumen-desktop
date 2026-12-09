#version 440
// 流光壁纸：5 个柔和色团在深色底上缓慢漂移（网格渐变），加一道低频丝带光
// 干净、饱和、无噪点 —— 给磨砂玻璃提供漂亮的“底色”
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float aspect;
    float energy;
    vec4 base;
    vec4 c0;
    vec4 c1;
    vec4 c2;
    vec4 c3;
    vec4 c4;
};

vec3 blob(vec2 p, vec2 center, vec3 col, float r) {
    float d = length(p - center);
    return col * exp(-d * d / (r * r));
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 p = vec2(uv.x * aspect, uv.y);
    float t = time * (0.045 + 0.05 * energy);

    vec2 a = vec2(aspect * (0.18 + 0.10 * sin(t * 0.9)),        0.20 + 0.10 * cos(t * 0.7));
    vec2 b = vec2(aspect * (0.82 + 0.08 * cos(t * 0.6)),        0.28 + 0.12 * sin(t * 0.8 + 1.0));
    vec2 c = vec2(aspect * (0.55 + 0.16 * sin(t * 0.5 + 2.0)),  0.82 + 0.08 * cos(t * 0.9));
    vec2 d = vec2(aspect * (0.10 + 0.08 * cos(t * 0.7 + 3.0)),  0.88 + 0.06 * sin(t * 0.6));
    vec2 e = vec2(aspect * (0.95 + 0.05 * sin(t * 0.4 + 4.0)),  0.85 + 0.10 * cos(t * 0.5 + 2.0));

    vec3 col = base.rgb;
    col += blob(p, a, c0.rgb, 0.55);
    col += blob(p, b, c1.rgb, 0.60);
    col += blob(p, c, c2.rgb, 0.50);
    col += blob(p, d, c3.rgb, 0.42);
    col += blob(p, e, c4.rgb, 0.40);

    // 丝带：沿一条缓慢起伏的曲线的柔光
    float wave = 0.55 + 0.10 * sin(p.x * 2.2 + t * 1.3) + 0.05 * sin(p.x * 5.1 - t * 0.9);
    float ribbon = exp(-pow((uv.y - wave) * 9.0, 2.0));
    col += mix(c0.rgb, c2.rgb, uv.x) * ribbon * 0.22;

    // 柔和的色调映射，避免叠加过曝
    col = col / (1.0 + col * 0.55);
    // 暗角
    vec2 v = uv - 0.5;
    col *= 1.0 - dot(v, v) * 0.55;
    fragColor = vec4(col, 1.0) * qt_Opacity;
}
