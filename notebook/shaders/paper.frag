#version 440
// Notebook paper: warm dark sheet with grain (cloud mottling, tooth, fibres), a faint dot grid
// that keeps clear of the margins, soft shading into the gutter and a faint wallpaper-tinted
// glow on the fore-edge. Also used for the endpaper (grid in the tint colour, finer pitch).
// Opaque. No lines anywhere: every edge is a falloff.
// Build (from this dir):
//   /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o paper-N.qsb paper.frag
// then bump N in notebook/Paper.qml (a running shell caches shaders by URL).
// Colour uniforms arrive premultiplied (Qt does that for `color` properties): dotColor is
// unpremultiplied before use, its alpha is the dot strength.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;        // px
    vec4 paper;       // base colour
    vec4 dotColor;    // grid dot colour, .a = strength
    vec4 tint;        // wallpaper glow for the fore-edge
    float gutter;     // +1: spine on the right edge, -1: on the left, 0: none
    float grid;       // dot pitch in px (0 = no grid)
    float grain;      // 0..1
    float seed;
    float dotR;       // dot radius px
};

float hash(vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash(i);
    float b = hash(i + vec2(1.0, 0.0));
    float c = hash(i + vec2(0.0, 1.0));
    float d = hash(i + vec2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void main() {
    vec2 p = qt_TexCoord0 * size;
    vec3 col = paper.rgb;

    // grain: big soft clouds, fine tooth, fibres running along the sheet
    float cloud = vnoise(p / 90.0 + seed) * 0.6 + vnoise(p / 28.0 + seed * 1.7) * 0.4;
    float tooth = hash(floor(p) + seed);
    float fibre = vnoise(vec2(p.x / 9.0, p.y / 1.4) + seed * 3.1);
    col *= 1.0 + grain * ((cloud - 0.5) * 0.12 + (tooth - 0.5) * 0.08 + (fibre - 0.5) * 0.05);

    // distances to the spine and to the outer (fore) edge
    float big = 10000.0;
    float dSpine = gutter > 0.5 ? size.x - p.x : (gutter < -0.5 ? p.x : big);
    float dFore = gutter > 0.5 ? p.x : (gutter < -0.5 ? size.x - p.x : big);
    float dEdgeY = min(p.y, size.y - p.y);

    // dot grid, faded out near every edge (a margin, not a frame)
    if (grid > 0.5) {
        vec2 g = mod(p - vec2(grid * 0.5), vec2(grid)) - vec2(grid * 0.5);
        float r = length(g);
        float dotA = 1.0 - smoothstep(dotR * 0.45, dotR * 1.25, r);
        float m = min(min(p.x, size.x - p.x), dEdgeY);
        float margin = smoothstep(grid * 0.9, grid * 2.2, m);
        vec3 dotRgb = dotColor.rgb / max(dotColor.a, 0.0001);
        col = mix(col, dotRgb, dotA * dotColor.a * margin);
    }

    // gutter: the sheet curves down into the binding
    float sh = exp(-dSpine / 16.0) * 0.55 + exp(-dSpine / 75.0) * 0.20;
    col *= 1.0 - sh;
    // a faint lift where the curve catches the light, just off the gutter
    col *= 1.0 + 0.05 * exp(-pow((dSpine - 34.0) / 18.0, 2.0));

    // fore-edge: wallpaper glow bleeding in, slight darkening at the very edges (page thickness)
    col += tint.rgb * exp(-dFore / 12.0) * 0.06;
    col *= 1.0 - exp(-dEdgeY / 5.0) * 0.10 - exp(-dFore / 4.0) * 0.10;

    fragColor = vec4(col, 1.0) * qt_Opacity;
}
