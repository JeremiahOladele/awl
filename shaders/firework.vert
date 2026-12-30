#version 440
// One burst of a firework (NewYearShow.qml), all on the GPU. The mesh is one row of cells: every other
// cell is a spark's square, the ones between only join them and aren't drawn (firework.frag). Each spark
// has its own direction and speed, slows down, falls and goes out; copies of it a little behind in time
// are its tail.
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out float which; // which square: a whole number inside one
layout(location = 1) out vec2 spot;   // where in it, -1 .. 1
layout(location = 2) out float glow;  // how bright, 0 .. 1
layout(location = 3) out float mixed; // 0 .. 1, which of the two colors
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;   // seconds since it burst
    float squares; // sparks times tail
    float tail;   // squares a spark has
    float seed;
    float size;   // how far it reaches, px
    float dot_;   // a spark's size, px
    float two;    // 1: half of them in the other color
    vec2 middle;  // px
    vec4 color1;
    vec4 color2;
};
out gl_PerVertex { vec4 gl_Position; };

float chance(float n) { return fract(sin(n * 12.9898 + seed * 78.233) * 43758.5453); }

void main() {
    float column = floor(qt_MultiTexCoord0.x * (squares * 2.0 - 1.0) + 0.5);
    float square = floor(column / 2.0);
    vec2 corner = vec2(mod(column, 2.0), step(0.5, qt_MultiTexCoord0.y)) * 2.0 - 1.0;
    float spark = floor(square / tail), behind = mod(square, tail);

    // out in every direction, as a ball seen from the side
    float up = chance(spark + 1.0) * 2.0 - 1.0, turn = chance(spark + 41.0) * 6.2832;
    vec2 way = vec2(cos(turn) * sqrt(1.0 - up * up), up) * (0.8 + 0.25 * chance(spark + 83.0));
    float life = 1.7 + 0.8 * chance(spark + 127.0);
    float t = time - behind * 0.035;
    float age = clamp(t / life, 0.0, 1.0);
    vec2 at = middle + way * size * (1.0 - exp(-2.3 * max(t, 0.0))) + vec2(0.0, size * 0.13 * t * t);

    float fade = behind / tail;
    float r = dot_ * (1.0 - 0.6 * age) * (1.0 - 0.65 * fade);
    // twinkling as they go out
    float twinkle = mix(1.0, 0.55 + 0.45 * sin(time * 34.0 + spark * 7.0), smoothstep(0.55, 0.8, age));
    glow = t <= 0.0 ? 0.0 : (1.0 - age * age) * (1.0 - fade) * (1.0 - 0.45 * step(0.5, behind)) * twinkle;
    if (glow <= 0.0) r = 0.0;
    which = square;
    spot = corner;
    mixed = two * step(0.5, chance(spark + 211.0));
    gl_Position = qt_Matrix * vec4(at + corner * r, 0.0, 1.0);
}
