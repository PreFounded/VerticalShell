#version 440
// Notebook hardcover board: book cloth (fine weave + mottling), rounded outer corners and square
// spine corners, a wallpaper-coloured sheen where light catches the board edge (a falloff, never
// a line), the hinge groove a little in from the spine, and a soft top light. Premultiplied.
// Build (from this dir):
//   /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o board-N.qsb board.frag
// then bump N in notebook/Board.qml.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;        // px
    vec4 base;        // cloth colour
    vec4 tint;        // wallpaper sheen colour
    float radius;     // outer corner radius px
    float spineSide;  // -1: spine on the left edge, +1: on the right
    float sheen;      // 0..1 edge light strength
    float groove;     // 0..1 hinge groove strength
    float seed;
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

float sdRound(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
    vec2 p = qt_TexCoord0 * size;
    vec2 h = size * 0.5;

    // spine-side corners nearly square, outer corners rounded
    bool spineHalf = spineSide < 0.0 ? (p.x < h.x) : (p.x >= h.x);
    float r = spineHalf ? 2.0 : radius;
    float d = sdRound(p - h, h, r);
    float alpha = clamp(0.5 - d, 0.0, 1.0);
    float inside = max(-d, 0.0);

    // cloth: fine weave + slow mottling
    float weave = (sin(p.x * 2.4) * sin(p.y * 2.4)) * 0.5 + 0.5;
    float mott = vnoise(p / 60.0 + seed) * 0.65 + vnoise(p / 13.0 + seed * 2.3) * 0.35;
    float tooth = hash(floor(p) + seed);
    vec3 col = base.rgb * (1.0 + (weave - 0.5) * 0.06 + (mott - 0.5) * 0.16 + (tooth - 0.5) * 0.06);

    // light from above
    col *= 1.06 - 0.12 * (p.y / size.y);

    // spine side: board curves into the hinge; groove then a lit ridge
    float sx = spineSide < 0.0 ? p.x : size.x - p.x;
    col *= 1.0 - 0.30 * exp(-sx / 9.0);
    col *= 1.0 - groove * 0.38 * exp(-pow((sx - 17.0) / 3.2, 2.0));
    col += tint.rgb * groove * 0.05 * exp(-pow((sx - 21.5) / 2.6, 2.0));

    // edge sheen in the wallpaper colour (skipped along the spine edge itself)
    float edgeFade = spineHalf ? smoothstep(2.0, 18.0, sx) : 1.0;
    // (rises over the first px so the very edge is not a bright rim, then falls off slowly)
    float rise = 1.0 - exp(-inside / 1.5);
    col += tint.rgb * sheen * edgeFade * rise * (exp(-inside / 7.0) * 0.10 + exp(-inside / 26.0) * 0.045);
    // the board's edge itself rolls away from the light
    col *= 1.0 - 0.35 * exp(-inside / 2.0);

    fragColor = vec4(col * alpha, alpha) * qt_Opacity;
}
