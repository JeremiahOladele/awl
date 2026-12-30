#version 440
// The cloth of dots (ClothField.qml): a dot at every point of the grid and a faint thread between
// neighbours, drawn where the vertex shader moved them. Its color stands out from the wallpaper right
// behind: light over dark spots, dark over bright ones, and leaning to the opposite hue. Each dot also
// has a soft rim of the other tone, for busy spots in between. Pulled dots grow and get more color.
layout(location = 0) in vec2 node;
layout(location = 1) in float strain;
layout(location = 2) in vec2 behind;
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
    float hasWall;
    vec4 ink;
    vec4 glass;
    vec4 spot;
};
layout(binding = 1) uniform sampler2D wall; // the wallpaper, tiny, so already blurred

const vec3 seen = vec3(0.2126, 0.7152, 0.0722); // how bright each color looks

void main() {
    vec2 per = max(fwidth(node), vec2(1e-5)); // dots per pixel, each way
    vec2 f = node - floor(node + 0.5);          // from the nearest dot, in dots
    vec2 off = f / per;                         // the same, in px
    bool inside = all(greaterThanEqual(node, vec2(-0.5))) && all(lessThanEqual(node, grid + 0.5));
    bool onGrid = all(greaterThanEqual(node, vec2(-0.02))) && all(lessThanEqual(node, grid + 0.02));

    float r = 1.7 + strain * 1.5;
    // the way back to the screen, so a dot is round in px however the cloth is stretched or skewed
    vec2 dx = dFdx(node), dy = dFdy(node);
    float det = dx.x * dy.y - dy.x * dx.y;
    vec2 px = abs(det) > 1e-9 ? vec2(dy.y * f.x - dy.x * f.y, -dx.y * f.x + dx.x * f.y) / det : off;
    float far = length(px);
    float dotA = inside ? smoothstep(r + 0.7, r - 0.7, far) : 0.0;
    float rimA = inside ? smoothstep(r + 2.6, r, far) : 0.0;
    float threadA = onGrid ? max(smoothstep(1.0, 0.0, abs(off.x)), smoothstep(1.0, 0.0, abs(off.y))) : 0.0;

    // what is behind this spot, through the glass
    vec3 back = mix(texture(wall, clamp(behind, 0.0, 1.0)).rgb, glass.rgb, glass.a);
    float bright = dot(pow(back, vec3(2.2)), seen);
    float dark = smoothstep(0.23, 0.29, bright); // 1: a bright spot, so dark ink
    // the opposite hue, as strong as the wallpaper's own
    vec3 lean = dot(back, vec3(1.0 / 3.0)) - back;
    float most = max(max(abs(lean.r), abs(lean.g)), abs(lean.b));
    lean *= min(1.0, 0.3 / max(most, 1e-3)); // never garish
    vec3 pale = clamp(vec3(0.93) + lean * (0.95 + strain * 0.5), 0.0, 1.0);
    vec3 deep = clamp(vec3(0.09) + lean * (0.5 + strain * 0.5), 0.0, 1.0);
    vec3 own = mix(ink.rgb, mix(pale, deep, dark), hasWall);
    vec3 other = mix(vec3(0.0), vec3(1.0), hasWall * dark);

    float a = max(dotA * (0.62 + strain * 0.38), threadA * (0.17 + strain * 0.2));
    float rim = rimA * (0.16 + strain * 0.1) * (1.0 - a);
    fragColor = vec4(own * a + other * rim, a + rim) * qt_Opacity;
}
