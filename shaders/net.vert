#version 440
// The cloth of dots (ClothField.qml), moved on the GPU. The mesh has one vertex per dot (and a ring
// outside the edge); each is moved by:
//  - the pull: the dot held, `pull` px away from its place `grab`, drags the ones around it, less
//    the further they are (wider the harder it pulls), down to nothing at the edge
//  - a slow current rocking every dot, as if under water
//  - the cursor hovering, pushing the dots near it aside
// The edge dots stay put.
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec2 node;    // where in the grid, in dots (0 .. grid)
layout(location = 1) out float strain; // how far it was pulled, 0 .. 1
layout(location = 2) out vec2 behind;  // the spot of the wallpaper it is over now, 0 .. 1
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 grid;   // dots across and down, less one
    vec2 grab;   // the held dot's place, px
    vec2 pull;   // how far it is from there, px
    vec2 cursor; // px
    float hover; // 0 .. 1
    float time;
    float gap;   // px between dots
    float sway;  // px the current rocks them
    float hasWall; // 1: there is a wallpaper picture to go by
    vec4 ink;    // the color without one
    vec4 glass;  // what lies between the wallpaper and the cloth
    vec4 spot;   // where the cloth is on the wallpaper: x, y, and its size per px
};
out gl_PerVertex { vec4 gl_Position; };

float soft(float x) { x = clamp(x, 0.0, 1.0); return x * x * (3.0 - 2.0 * x); }
float inward(vec2 n) { return min(min(n.x, n.y), min(grid.x - n.x, grid.y - n.y)); } // dots from the edge

void main() {
    node = qt_MultiTexCoord0 * (grid + 2.0) - 1.0;
    vec2 p = qt_Vertex.xy;
    float in_ = inward(node);
    float edge = soft(in_ / 1.5);

    // the pull fades out over all the cloth between the held dot and the edge, so it stretches evenly
    float slack = clamp(inward(grab / gap - 1.0), 1.0, 7.0);
    float reach = gap * 2.2 + length(pull) * 0.45;
    vec2 d = p - grab;
    float w = exp(-dot(d, d) / (2.0 * reach * reach)) * clamp(in_ / slack, 0.0, 1.0);
    vec2 move = pull * w;

    vec2 rock = vec2(sin(time * 0.55 + p.y * 0.028 + p.x * 0.011), 0.8 * cos(time * 0.43 + p.x * 0.031)) * sway;

    vec2 c = p - cursor;
    float cd = length(c), near = gap * 3.0;
    if (hover > 0.0 && cd < near && cd > 0.01) rock += c / cd * (1.0 - cd / near) * (1.0 - cd / near) * gap * 0.45 * hover;

    strain = clamp(length(move) / 60.0, 0.0, 1.0);
    vec2 at = p + move + rock * edge;
    behind = spot.xy + at * spot.zw;
    gl_Position = qt_Matrix * vec4(at, 0.0, 1.0);
}
