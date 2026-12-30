#version 440
// Tide: the bottom frame as black liquid that the music pushes up.
// The surface is a kernel-smoothed line through 48 band heights (stereo, bass in the middle).
// Below it: pitch black, same as the frame it grows out of. On its edge: a thin rim of light
// in the wallpaper's colours (an eclipse rim), a lit lip just inside, and a soft additive bloom
// above that breathes with the overall energy. Output is premultiplied; light carries ~no
// alpha, so it adds onto the wallpaper instead of painting over it.
// Build (from this dir):
//   /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o tide-N.qsb tide.frag
// then bump N in DesktopVisualizer.qml and delete the old .qsb: a running shell caches shaders
// by URL, so a hot reload with the same file name keeps the old shader. GLSL 100 rules apply
// (NVIDIA picks that variant): no local array assignment, no implicit int/float casts.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 l0; vec4 l1; vec4 l2; vec4 l3; vec4 l4; vec4 l5;
    vec4 l6; vec4 l7; vec4 l8; vec4 l9; vec4 l10; vec4 l11;
    vec4 colA;        // centre (bass)
    vec4 colB;        // middle
    vec4 colC;        // outer (treble)
    vec2 size;        // item size, px
    float base;       // frame thickness at the bottom, px (the surface rests here)
    float reach;      // max rise above the frame, px
    float energy;     // 0..1 smoothed loudness
    float open;       // 0..1 entrance spring (may overshoot a little)
    float time;       // seconds
};

const int N = 48;

// band i (0..47) out of the 12 packed vec4s; no local arrays (GLSL 100 can't assign them)
float band(int i) {
    int q = i / 4;
    int r = i - q * 4;
    vec4 v = q < 6
        ? (q < 3 ? (q == 0 ? l0 : q == 1 ? l1 : l2) : (q == 3 ? l3 : q == 4 ? l4 : l5))
        : (q < 9 ? (q == 6 ? l6 : q == 7 ? l7 : l8) : (q == 9 ? l9 : q == 10 ? l10 : l11));
    return r == 0 ? v.x : r == 1 ? v.y : r == 2 ? v.z : v.w;
}

// band height at x in [0,1]: gaussian-weighted average of nearby bands (no overshoot, liquid
// round tops), tapered to nothing at both ends so it melts into the frame's corners
float level(float x) {
    float f = x * float(N - 1);
    float cf = floor(f + 0.5);
    float frac = f - cf;
    // exp(-0.55 * (frac - k)^2) = exp(-0.55 * frac^2) * exp(1.1 * frac)^k * exp(-0.55 * k^2);
    // the common exp(-0.55 * frac^2) cancels in s / w, so one exp() replaces seven.
    float r1 = exp(1.1 * frac);
    float r2 = r1 * r1;
    float r3 = r2 * r1;
    float i1 = 1.0 / r1;
    float i2 = i1 * i1;
    float i3 = i2 * i1;
    float maxI = float(N - 1);
    float gm3 = 0.00708341 * i3;
    float gm2 = 0.11080316 * i2;
    float gm1 = 0.57694981 * i1;
    float gp1 = 0.57694981 * r1;
    float gp2 = 0.11080316 * r2;
    float gp3 = 0.00708341 * r3;
    float s = band(int(clamp(cf - 3.0, 0.0, maxI))) * gm3
            + band(int(clamp(cf - 2.0, 0.0, maxI))) * gm2
            + band(int(clamp(cf - 1.0, 0.0, maxI))) * gm1
            + band(int(clamp(cf,       0.0, maxI)))
            + band(int(clamp(cf + 1.0, 0.0, maxI))) * gp1
            + band(int(clamp(cf + 2.0, 0.0, maxI))) * gp2
            + band(int(clamp(cf + 3.0, 0.0, maxI))) * gp3;
    float w = gm3 + gm2 + gm1 + 1.0 + gp1 + gp2 + gp3;
    float edge = smoothstep(0.0, 0.16, x) * smoothstep(0.0, 0.16, 1.0 - x);
    return max(0.0, s / w) * edge;
}

vec3 hue(float x) {
    float m = abs(x - 0.5) * 2.0;          // 0 centre .. 1 ends
    vec3 c = mix(colA.rgb, colB.rgb, smoothstep(0.05, 0.55, m));
    return mix(c, colC.rgb, smoothstep(0.5, 1.0, m));
}

void main() {
    vec2 p = vec2(qt_TexCoord0.x * size.x, (1.0 - qt_TexCoord0.y) * size.y);   // y up, px
    float x = qt_TexCoord0.x;
    float dx = 1.5 / size.x;

    float lv = level(x);
    float o = max(open, 0.0);
    float rise = lv * reach * o;
    float surf = base + rise;
    float slope = (level(x + dx) - level(x - dx)) * reach * o / (2.0 * dx * size.x);
    float d = (p.y - surf) / sqrt(1.0 + slope * slope);   // signed distance to the surface, px

    // body: solid black below the surface, 1px antialiased
    float body = 1.0 - smoothstep(-0.6, 0.6, d);

    vec3 col = hue(x);
    float hot = clamp(lv * 1.25, 0.0, 1.0);
    vec3 rimCol = mix(col, vec3(1.0), 0.18 + 0.45 * hot * hot);
    // a faint highlight that drifts along the edge, so a steady tone still feels alive
    float drift = 0.88 + 0.12 * sin(x * 23.0 - time * 1.3) * sin(x * 7.0 + time * 0.7);

    // rim strength: an ember line along the whole frame while playing, full where it swells
    float lift = smoothstep(0.0, 34.0, rise);
    // the light fades out before both ends: the strip stops where the frame's corner fillets
    // begin, so a line running to the very end would break off there instead of joining them
    float ends = smoothstep(0.0, 0.07, x) * smoothstep(0.0, 0.07, 1.0 - x);
    float rimAmt = (0.22 + 0.78 * lift) * min(o, 1.0) * drift * ends;

    float rim = exp(-d * d / (1.2 + 1.6 * hot)) * rimAmt;                         // the light line
    float lip = (d < 0.0 ? exp(d / 3.5) : 0.0) * 0.45 * rimAmt;    // lit just inside the edge
    float spread = 12.0 + 40.0 * energy + 36.0 * lv;
    // the strip window is only `size.y` tall: fade the glow out over its top half so the tail
    // reaches zero before the window edge (a hard horizontal cut showed on dark wallpapers)
    float top = 1.0 - smoothstep(size.y * 0.45, size.y - 1.0, p.y);
    float bloom = (d > 0.0 ? exp(-d / spread) : 0.0) * (0.10 + 0.55 * lift + 0.30 * energy) * min(o, 1.0) * ends * top;

    vec3 light = rimCol * (rim * 1.15 + lip) + col * bloom * 0.7;
    // a breath of shade under the bloom so the light reads on bright wallpapers too
    float shade = (d > 0.0 ? exp(-d / (spread * 1.6)) : 0.0) * 0.16 * lift * min(o, 1.0) * top;

    float a = max(body, shade);
    fragColor = vec4(light, a) * qt_Opacity;
}
