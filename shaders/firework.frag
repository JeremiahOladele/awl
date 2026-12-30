#version 440
// A spark: a white-hot middle in a glow of its color, added to what is below (see firework.vert)
layout(location = 0) in float which;
layout(location = 1) in vec2 spot;
layout(location = 2) in float glow;
layout(location = 3) in float mixed;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float squares;
    float tail;
    float seed;
    float size;
    float dot_;
    float two;
    vec2 middle;
    vec4 color1;
    vec4 color2;
};

void main() {
    if (abs(which - floor(which + 0.5)) > 0.0005) discard; // what joins two squares
    float d = length(spot);
    float halo = pow(max(1.0 - d, 0.0), 1.6), core = smoothstep(0.3, 0.05, d);
    vec3 c = mix(color1.rgb, color2.rgb, mixed) * halo * 1.25 + vec3(core * 0.45);
    fragColor = vec4(c, max(c.r, max(c.g, c.b)) * 0.45) * glow * qt_Opacity;
}
