#version 440
// Water in a rounded tank. `level` is how full it is, `swell` how high the waves are in px.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float level;
    float swell;
    float time;
    float radius;
    vec2 size;
    vec4 tint;
};

float wave(float x, float shift, float speed) {
    return sin(x * 0.052 + shift + time * speed) * 0.65 + sin(x * 0.021 - shift - time * speed * 0.7) * 0.35;
}

void main() {
    vec2 p = qt_TexCoord0 * size;
    float px = fwidth(p.y);

    vec2 q = abs(p - size * 0.5) - size * 0.5 + radius;
    float tank = smoothstep(0.5, -0.5, (length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius) / px);

    float top = size.y * (1.0 - level);
    float back = smoothstep(-0.5, 0.5, (p.y - top - swell * wave(p.x, 2.1, 1.7)) / px);
    float front = smoothstep(-0.5, 0.5, (p.y - top - swell * wave(p.x, 0.0, -2.3)) / px);
    float depth = clamp((p.y - top) / max(size.y - top, 1.0), 0.0, 1.0);

    vec3 body = mix(tint.rgb * 1.16, tint.rgb * 0.80, depth);
    // A thin bright line where the water meets the air
    float crest = front * smoothstep(5.0, 0.0, p.y - top - swell * wave(p.x, 0.0, -2.3));
    body += crest * 0.16;

    float alpha = max(front, back * 0.45) * tint.a * tank * step(0.001, level) * qt_Opacity;
    fragColor = vec4(clamp(body, 0.0, 1.0) * alpha, alpha);
}
