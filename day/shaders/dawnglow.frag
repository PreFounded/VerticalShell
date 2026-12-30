#version 440
// Dawn glow for the clean dawn (day/DawnClean.qml): a soft light pooling over a hairline horizon on the
// gate's black. Translucent, premultiplied, dithered against banding (8-bit black gradients band badly).
//   glow    0..1+ the light's strength (idle: grows as the deadline nears; the press blooms it)
//   warmth  0 cool, grey-blue (a late morning) .. 1 ember and peach
//   band    0..1 a thin bright seam just above the horizon (the press)
// Build (from this dir):
//   /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o dawnglow-N.qsb dawnglow.frag
// then bump N in DawnClean.qml (a running shell caches shaders by URL).

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;       // px
    float cx;        // px, centre of the light
    float hy;        // px, the horizon
    float glow;
    float warmth;
    float band;
};

float hash(vec2 p) {
    p = fract(p * vec2(443.897, 441.423));
    p += dot(p, p.yx + 19.19);
    return fract((p.x + p.y) * p.x);
}

void main() {
    vec2 px = qt_TexCoord0 * size;
    float dx = (px.x - cx) / size.x;
    float above = hy - px.y;                 // > 0 in the sky

    vec3 emberW = vec3(1.00, 0.46, 0.18);
    vec3 peachW = vec3(1.00, 0.72, 0.45);
    vec3 duskW  = vec3(0.30, 0.32, 0.62);
    vec3 emberC = vec3(0.55, 0.58, 0.66);
    vec3 peachC = vec3(0.70, 0.73, 0.80);
    vec3 duskC  = vec3(0.28, 0.31, 0.42);
    vec3 ember = mix(emberC, emberW, warmth);
    vec3 peach = mix(peachC, peachW, warmth);
    vec3 dusk  = mix(duskC, duskW, warmth);

    vec3 c = vec3(0.0);
    if (above > 0.0) {
        float u = above / size.y;
        // wide low pool, ember at the horizon, peach above it, a faint blue high up
        float wide = exp(-dx * dx * 5.5) * exp(-u * 5.0);
        float core = exp(-dx * dx * 26.0) * exp(-u * 11.0);
        float high = exp(-dx * dx * 2.2) * exp(-pow(u - 0.30, 2.0) * 9.0);
        c += ember * wide * 0.20 + peach * core * 0.22 + dusk * high * 0.045;
        // the seam: a thin bright line of light sitting on the horizon
        c += peach * band * exp(-above / 6.0) * exp(-dx * dx * 9.0) * 0.55;
        c += ember * band * exp(-above / 40.0) * exp(-dx * dx * 4.0) * 0.18;
    } else {
        // the ground keeps a faint reflection, falling off fast
        float u = -above / size.y;
        c += ember * exp(-dx * dx * 7.0) * exp(-u * 26.0) * 0.045;
    }
    c *= glow;
    c += (hash(px) - 0.5) / 255.0 * step(0.0005, glow);
    c = max(c, vec3(0.0));
    float a = clamp(max(c.r, max(c.g, c.b)), 0.0, 1.0);
    fragColor = vec4(c, a) * qt_Opacity;
}
