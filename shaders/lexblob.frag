#version 440
// Lex's drop (LexPill.qml): a teardrop of water, point up. With your voice (`level`, 0 to 1) it
// stretches, its tip bends and sways and ripples run round its skin; quiet, it barely moves;
// thinking (`think` 1) it settles rounder and its light turns. Drawn in a square, with room for its glow.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float level;
    float think;
};

const float TAU = 6.2831853;

// distance to a teardrop: a round bottom (radius r1, at the origin) narrowing to a small round tip
// (radius r2) at height h, joined by straight sides. Negative inside. (Inigo Quilez's uneven capsule.)
float drop(vec2 p, float r1, float r2, float h) {
    p.x = abs(p.x);
    float b = (r1 - r2) / h;
    float a = sqrt(1.0 - b * b);
    float k = dot(p, vec2(-b, a));
    if (k < 0.0) return length(p) - r1;
    if (k > a * h) return length(p - vec2(0.0, h)) - r2;
    return dot(p, vec2(a, b)) - r1;
}

void main() {
    // y up, the bulb a little below the middle
    vec2 p = vec2(qt_TexCoord0.x * 2.0 - 1.0, 1.0 - qt_TexCoord0.y * 2.0);
    float t = time;
    float lv = level;
    vec2 q = p - vec2(0.0, -0.20);

    float r1 = 0.33 * (1.0 + lv * 0.10 + think * 0.06);
    float h = mix(0.60, 0.44, think) * (1.0 + lv * 0.18);
    // the tip leans and sways, more the higher up and the louder
    float up = clamp(q.y / h, 0.0, 1.2);
    float sway = sin(t * 1.6) * 0.05 + sin(t * 2.9 + 1.3) * 0.025;
    q.x -= sway * (0.35 + lv * 2.2) * up * up;
    // breathing: a little squash and stretch
    q.y *= 1.0 - sin(t * 2.2) * (0.015 + lv * 0.04);

    float d = drop(q, r1, 0.035, h);
    // ripples running round its skin
    float ang = atan(q.y, q.x);
    d -= (sin(ang * 3.0 - t * 2.4) * 0.45 + sin(ang * 5.0 + t * 3.3) * 0.35 + sin(ang * 8.0 - t * 5.1) * 0.2 * lv)
         * (0.004 + lv * 0.030);

    float aa = fwidth(d) * 1.2;
    float inside = 1.0 - smoothstep(-aa, aa, d);
    float depth = clamp(-d / r1, 0.0, 1.0); // 0 at the skin, 1 deep inside

    // water: clear blue going deeper towards the bottom, a slow shimmer of violet and pink
    float s = ang / TAU + t * mix(0.05, 0.16, think);
    vec3 deep = vec3(0.16, 0.42, 0.95);
    vec3 clear = vec3(0.55, 0.88, 1.00);
    vec3 shimmer = mix(vec3(0.55, 0.45, 1.0), vec3(1.0, 0.50, 0.85), 0.5 + 0.5 * sin(TAU * s));
    vec3 col = mix(clear, deep, smoothstep(0.35, -0.35, q.y));
    col = mix(col, shimmer, 0.28 + 0.12 * sin(TAU * s * 2.0));
    // seen through: lighter and fainter in the middle, a bright rim where the skin turns away
    float rim = 1.0 - smoothstep(0.0, 0.32, depth);
    col = mix(col, vec3(0.95, 0.98, 1.0), rim * 0.55);
    float body = mix(0.72, 1.0, rim);
    // light caught on the bulb, top left, and a small one low right
    float shine = smoothstep(0.11, 0.0, length(q - vec2(-0.13, 0.10) * (r1 / 0.33)));
    float shine2 = smoothstep(0.05, 0.0, length(q - vec2(0.15, -0.14) * (r1 / 0.33))) * 0.5;
    col += vec3(shine * 0.75 + shine2);
    body = max(body, shine);

    // the glow around it, stronger when you're loud, gone before the square's edge
    float glow = exp(-max(d, 0.0) * mix(10.0, 5.5, lv)) * (0.30 + lv * 0.50) * (1.0 - inside);
    glow *= 1.0 - smoothstep(0.70, 0.98, max(abs(p.x), abs(p.y)));
    vec3 glowCol = mix(vec3(0.35, 0.70, 1.0), shimmer, 0.4);

    vec3 rgb = col * inside * body + glowCol * glow;
    float alpha = inside * body + glow;
    fragColor = vec4(rgb, alpha) * qt_Opacity; // premultiplied
}
