#version 440
// style 0: flat color, 1: smooth frosted glass, 2: liquid glass.
// One signed-distance field for the whole screen: the border plus every display,
// joined with a round union so they flow into each other. d < 0 is glass.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float radius;      // inner corner radius of the border
    float rounding;    // corner radius of displays
    float goo;         // radius of the curve where shapes join
    float bevel;       // width of the bent rim
    float refraction;  // how far the rim bends the wallpaper, px
    float hasWallpaper;
    float style;
    float sample_;     // 1 = drawn on top of a picture in the same window
    float outward;     // 1 = the picture is the live screen, glass included: bend only what is beside it
    vec2 size;
    vec4 sides;        // border thickness: left, top, right, bottom
    vec4 tint;         // rgb + opacity of the body
    mat4 boxes0;       // one display per column: x, y, w, h
    mat4 boxes1;
    mat4 boxes2;
    mat4 rounds;       // corner radius of each display: column = which four, row = which of them; 0 = rounding
};
layout(binding = 1) uniform sampler2D wallpaper;

float roundBox(vec2 p, vec2 halfSize, float r) {
    r = min(r, min(halfSize.x, halfSize.y));
    vec2 q = abs(p) - halfSize + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float join(float a, float b) {
    vec2 u = max(vec2(goo - a, goo - b), 0.0);
    return max(goo, min(a, b)) - length(u);
}

float addBox(float d, vec2 p, vec4 box, float r) {
    if (box.z < 1.0 || box.w < 1.0) return d;
    return join(d, roundBox(p - box.xy - box.zw * 0.5, box.zw * 0.5, r > 0.0 ? r : rounding));
}

float field(vec2 p) {
    vec2 lo = sides.xy, hi = size - sides.zw;
    float d = -roundBox(p - (lo + hi) * 0.5, (hi - lo) * 0.5, radius);
    for (int i = 0; i < 4; i++) d = addBox(d, p, boxes0[i], rounds[0][i]);
    for (int i = 0; i < 4; i++) d = addBox(d, p, boxes1[i], rounds[1][i]);
    for (int i = 0; i < 4; i++) d = addBox(d, p, boxes2[i], rounds[2][i]);
    return d;
}

vec3 sampleWall(vec2 p) {
    return texture(wallpaper, clamp(p / size, 0.001, 0.999)).rgb;
}

void main() {
    vec2 p = qt_TexCoord0 * size;
    float px = fwidth(p.x);
    float d = field(p);

    if (d > 18.0) { fragColor = vec4(0.0); return; }

    // Soft shadow on the outside. Kept below Hyprland's ignore_alpha so it isn't blurred.
    // Clear glass has none: it blurs at any strength, so a shadow would show as a smudge.
    float shadow = (style > 1.5 ? 0.0 : 0.20) * exp(-max(d, 0.0) / 6.0) * smoothstep(18.0, 8.0, d);

    vec2 e = vec2(0.75, 0.0);
    vec2 g = vec2(field(p + e.xy) - field(p - e.xy), field(p + e.yx) - field(p - e.yx));
    vec2 n = g / max(length(g), 1e-4);

    float depth = max(-d, 0.0);
    float rim = 1.0 - clamp(depth / bevel, 0.0, 1.0);
    float bend = rim * rim;

    vec3 col = tint.rgb;
    float a = tint.a;

    // Rim acts as a lens: it shows the wallpaper from further inside, split slightly by colour.
    if (style > 1.5 && hasWallpaper > 0.5 && rim > 0.0) {
        vec2 off = -n * bend * refraction;
        vec2 at = p;
        if (outward > 0.5) {
            // Folds what is just outside the edge back over the rim, squeezed toward it: the outer
            // edge shows what touches it, the inner side of the rim what is a bit further out.
            at = p + n * (depth * 1.6 + 2.0);
            off = n * bend * refraction * 0.5;
        }
        vec3 lens = vec3(sampleWall(at + off * 0.88).r,
                         sampleWall(at + off).g,
                         sampleWall(at + off * 1.12).b);
        lens = lens * 1.05 + 0.015;
        float k = smoothstep(0.0, 0.7, rim) * 0.85;
        col = mix(col, lens, k);
        a = mix(a, 1.0, k);
    }

    if (style > 0.5 && style < 1.5) {
        // Even and matte: no bending, no light. Hyprland blurs what is behind (see awl_scale in
        // hyprland.lua); this adds the milky haze. Samples on top of a picture blur it themselves.
        vec3 milk = mix(tint.rgb, vec3(1.0), 0.16);
        col = milk;
        a = mix(tint.a, 1.0, 0.06);
        if (sample_ > 0.5 && hasWallpaper > 0.5) {
            vec3 behind = vec3(0.0);
            for (int i = 0; i < 48; i++) {
                float at = float(i) * 2.399963;
                behind += sampleWall(p + vec2(cos(at), sin(at)) * 16.0 * sqrt((float(i) + 0.5) / 48.0));
            }
            col = mix(behind / 48.0, milk, a);
            a = 1.0;
        }
    }
    if (style < 0.5) a = 1.0;

    // Light from the top left, with a weaker reflection on the opposite side.
    float facing = dot(n, normalize(vec2(-0.55, -0.83)));
    float glint = 0.22 + 0.78 * pow(max(facing, 0.0), 2.0) + 0.45 * pow(max(-facing, 0.0), 3.0);
    float line = exp(-pow((depth - 1.0) / 0.9, 2.0));
    float glow = bend * 0.16;
    float light = style > 1.5 ? clamp(line * glint * 0.85 + glow * glint, 0.0, 1.0) : 0.0;
    col = mix(col, vec3(1.0), light);
    a = max(a, light);

    float cover = clamp(0.5 - d / px, 0.0, 1.0);
    vec4 glass = vec4(col * a, a);
    vec4 outside = vec4(0.0, 0.0, 0.0, shadow);
    fragColor = mix(outside, glass, cover) * qt_Opacity;
}
