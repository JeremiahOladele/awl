#version 440
// The cloth of dots (ClothField.qml), moved on the GPU. The mesh has one vertex per dot (and a ring
// outside the edge); each is moved by:
//  - the pull: the dot held, `pull` px away from its place `grab`, drags the ones around it, less
//    the further they are (wider the harder it pulls)
//  - a slow current rocking every dot, as if under water
//  - the cursor hovering, pushing the dots near it aside
// The edge dots stay put.
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec2 node;    // where in the grid, in dots (0 .. grid)
layout(location = 1) out float strain; // how far it was pulled, 0 .. 1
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
    vec4 ink;
    vec4 hot;
};
out gl_PerVertex { vec4 gl_Position; };

void main() {
    node = qt_MultiTexCoord0 * (grid + 2.0) - 1.0;
    vec2 p = qt_Vertex.xy;
    float edge = clamp(min(min(node.x, node.y), min(grid.x - node.x, grid.y - node.y)) / 1.5, 0.0, 1.0);
    edge = edge * edge * (3.0 - 2.0 * edge);

    float reach = gap * 2.2 + length(pull) * 0.4;
    vec2 d = p - grab;
    float w = exp(-dot(d, d) / (2.0 * reach * reach));
    vec2 move = pull * w;

    move += vec2(sin(time * 0.55 + p.y * 0.028 + p.x * 0.011), 0.8 * cos(time * 0.43 + p.x * 0.031)) * sway;

    vec2 c = p - cursor;
    float cd = length(c), near = gap * 3.0;
    if (hover > 0.0 && cd < near && cd > 0.01) move += c / cd * (1.0 - cd / near) * (1.0 - cd / near) * gap * 0.45 * hover;

    strain = clamp(length(pull * w) * edge / 40.0, 0.0, 1.0);
    gl_Position = qt_Matrix * vec4(p + move * edge, 0.0, 1.0);
}
