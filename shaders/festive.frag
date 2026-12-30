#version 440
// Festive writing (FestiveText.qml): white letters colored by a rainbow that drifts across them, a little
// lighter at the top, with a glint going by now and then
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float slant; // height over width
};
layout(binding = 1) uniform sampler2D source;

void main() {
    vec4 letter = texture(source, qt_TexCoord0);
    float along = qt_TexCoord0.x + qt_TexCoord0.y * slant * 0.45;
    vec3 rainbow = 0.62 + 0.42 * cos(6.2832 * (along * 0.85 - time * 0.16 + vec3(0.0, 0.36, 0.64)));
    rainbow = mix(rainbow, vec3(1.0), 0.28 * (1.0 - qt_TexCoord0.y));
    float glint = 1.0 - smoothstep(0.0, 0.07, abs(along - fract(time * 0.3) * 1.8 + 0.25));
    fragColor = vec4(mix(rainbow, vec3(1.0), glint * 0.8), 1.0) * letter.a * qt_Opacity;
}
