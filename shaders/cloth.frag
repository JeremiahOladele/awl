#version 440
// The cloth of dots (ClothField.qml): a dot at every point of the grid and a faint thread between
// neighbours, drawn where the vertex shader moved them. Pulled dots grow and lean toward `hot`.
layout(location = 0) in vec2 node;
layout(location = 1) in float strain;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 grid;
    vec2 grab;
    vec2 pull;
    vec2 cursor;
    float hover;
    float time;
    float gap;
    float sway;
    vec4 ink;
    vec4 hot;
};

void main() {
    vec2 per = max(fwidth(node), vec2(1e-5)); // dots per pixel, each way
    vec2 f = node - floor(node + 0.5);          // from the nearest dot, in dots
    vec2 off = f / per;                         // the same, in px
    bool inside = all(greaterThanEqual(node, vec2(-0.5))) && all(lessThanEqual(node, grid + 0.5));
    bool onGrid = all(greaterThanEqual(node, vec2(-0.02))) && all(lessThanEqual(node, grid + 0.02));

    float r = 1.6 + strain * 1.4;
    // the way back to the screen, so a dot is round in px however the cloth is stretched or skewed
    vec2 dx = dFdx(node), dy = dFdy(node);
    float det = dx.x * dy.y - dy.x * dx.y;
    vec2 px = abs(det) > 1e-9 ? vec2(dy.y * f.x - dy.x * f.y, -dx.y * f.x + dx.x * f.y) / det : off;
    float dotA = inside ? smoothstep(r + 0.7, r - 0.7, length(px)) : 0.0;
    float threadA = onGrid ? max(smoothstep(1.0, 0.0, abs(off.x)), smoothstep(1.0, 0.0, abs(off.y))) : 0.0;

    vec3 dotC = mix(ink.rgb, hot.rgb, clamp(strain * 1.6, 0.0, 0.9));
    float a = max(dotA * (0.28 + strain * 0.6), threadA * 0.07);
    vec3 col = dotA > threadA * 0.25 ? dotC : ink.rgb;
    fragColor = vec4(col * a, a) * qt_Opacity;
}
