#version 440
// 磨砂玻璃：按片元在窗口中的位置采样“已模糊的壁纸”，裁成抗锯齿圆角矩形，
// 叠加色调、提亮饱和度、边缘高光（上亮下暗）与细颗粒。面板移动/缩放时自动跟随，无需知道坐标。
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 viewport;       // 窗口物理像素尺寸
    vec2 itemSize;       // 本项逻辑尺寸
    float radius;        // 圆角（逻辑像素）
    float flipY;         // OpenGL 帧缓冲 y 轴向上时为 1
    vec4 tint;           // 叠加色（含透明度）
    float sat;           // 饱和度增益
    float edge;          // 描边高光强度
    float dpr;
};
layout(binding = 1) uniform sampler2D frost;

float sdRoundRect(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// 交错梯度噪声：不用 sin，只是乘加和 fract，移动端 GPU 上很便宜
float hash(vec2 p) { return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715)))); }

void main() {
    vec2 px = qt_TexCoord0 * itemSize;
    vec2 half_ = itemSize * 0.5;
    float d = sdRoundRect(px - half_, half_, min(radius, min(half_.x, half_.y)));
    float aa = 1.0 / dpr;
    float mask = 1.0 - smoothstep(-aa, aa, d);
    if (mask <= 0.0) { fragColor = vec4(0.0); return; }

    vec2 fc = gl_FragCoord.xy / viewport;
    if (flipY > 0.5) fc.y = 1.0 - fc.y;
    vec3 bg = texture(frost, fc).rgb;
    float l = dot(bg, vec3(0.299, 0.587, 0.114));
    bg = mix(vec3(l), bg, sat);                       // 提饱和，玻璃更“透亮”
    vec3 col = mix(bg, tint.rgb, tint.a);

    // 边缘高光：1px 描边，顶部更亮
    float ring = 1.0 - smoothstep(0.0, 1.2, abs(d + 0.6));
    float topLight = mix(1.0, 0.25, qt_TexCoord0.y);
    col += vec3(1.0) * ring * edge * topLight;
    // 顶部内发光
    col += vec3(1.0) * 0.05 * (1.0 - smoothstep(0.0, 0.35, qt_TexCoord0.y));
    // 细颗粒，消除色带
    col += (hash(gl_FragCoord.xy) - 0.5) * 0.018;

    fragColor = vec4(col, 1.0) * mask * qt_Opacity;
}
