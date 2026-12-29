#version 440
// The desktop lyrics as the inverse of what is behind them (DesktopLyrics.qml): `source` is the
// words, `behind` what the screen shows there. A middle grey's inverse is that same grey, so where
// the two would be too close the words are pushed on, lighter or darker, until they can be read.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
};
layout(binding = 1) uniform sampler2D source;
layout(binding = 2) uniform sampler2D behind;

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

void main() {
    float a = texture(source, qt_TexCoord0).a;
    vec3 back = texture(behind, qt_TexCoord0).rgb;
    vec3 ink = 1.0 - back;
    float gap = luma(ink) - luma(back);
    float push = max(0.0, 0.45 - abs(gap));
    ink = clamp(ink + (gap >= 0.0 ? push : -push), 0.0, 1.0);
    fragColor = vec4(ink * a, a) * qt_Opacity;
}
