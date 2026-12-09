#version 440
// 极光：域扭曲分形噪声，三束光带随时间缓慢流动
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float aspect;
    float energy;      // 0..1：算力岛忙碌时光带更亮更快
    vec4 base0;        // 顶部底色
    vec4 base1;        // 底部底色
    vec4 c0;
    vec4 c1;
    vec4 c2;
};

float hash(vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
               mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) {
        v += a * noise(p);
        p = p * 2.03 + vec2(17.1, 9.2);
        a *= 0.5;
    }
    return v;
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 p = vec2(uv.x * aspect, uv.y);
    float t = time * (0.03 + 0.04 * energy);

    vec2 q = vec2(fbm(p * 1.2 + vec2(0.0, t)), fbm(p * 1.2 + vec2(5.2, -t)));
    vec2 r = vec2(fbm(p * 1.6 + 3.0 * q + vec2(1.7, 9.2) + t * 0.6),
                  fbm(p * 1.6 + 3.0 * q + vec2(8.3, 2.8) - t * 0.5));
    float f = fbm(p * 1.1 + 2.4 * r);

    vec3 col = mix(base0.rgb, base1.rgb, smoothstep(0.0, 1.0, uv.y));
    float glow = 0.9 + 0.5 * energy;
    col += c0.rgb * pow(clamp(q.x * q.x * 1.7, 0.0, 1.0), 1.6) * 0.60 * (1.0 - uv.y * 0.45) * glow;
    col += c1.rgb * smoothstep(0.38, 0.95, r.y) * 0.42 * glow;
    col += c2.rgb * pow(smoothstep(0.30, 0.95, f), 2.0) * 0.38 * glow;

    // 极光帘幕：沿纵向拉长的亮纹
    float curtain = smoothstep(0.55, 1.0, fbm(vec2(p.x * 3.0 + r.x * 2.0, uv.y * 0.6 + t)));
    col += mix(c0.rgb, c2.rgb, uv.x) * curtain * (1.0 - uv.y) * 0.22 * glow;

    vec2 d = uv - vec2(0.5, 0.45);
    col *= 1.0 - dot(d, d) * 0.85;          // 暗角
    fragColor = vec4(col, 1.0) * qt_Opacity;
}
