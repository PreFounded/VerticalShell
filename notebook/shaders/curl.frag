#version 440
// Page turn: the leaf wraps round a cylinder whose axis sweeps from the fore-edge to the spine.
// Drawn over the whole spread; for each screen point we invert the curl to find which point of
// the leaf (if any) lands there, front or back, and shade it by how the paper faces the light.
// Where no leaf lands we draw only the shadows the lifted leaf casts.
//   frame: spine at q.x = 0, the turning leaf on q.x > 0 (mirrored when dir < 0), q.y from mid-height
//   n = curl normal (tilted by ang so the lower corner leads), d = dot(q, n) - c
//   d < 0           flat front, or the flipped-over flap lying on top (back side)
//   0 <= d < r      on the cylinder: top layer (back) at pi - asin(d/r), else bottom (front) at asin(d/r)
// Build (from this dir):
//   /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o curl-N.qsb curl.frag
// then bump N in notebook/Leaf.qml.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;      // quad px = (2 * pageW, pageH)
    float c;        // curl line distance from the spine, px
    float r;        // cylinder radius, px
    float ang;      // line tilt, rad
    float dir;      // +1: right leaf turns left, -1: left leaf turns right
    float edgeD;    // where the leaf's outer edge lands, in d units (for the flap's shadow)
    float amt;      // 0..1, sin(pi * progress): how lifted the leaf is (shadow strength)
};
layout(binding = 1) uniform sampler2D frontTex;
layout(binding = 2) uniform sampler2D backTex;

const float PI = 3.14159265;

// coverage of a page point (inside the sheet, antialiased on the three free edges)
float cover(vec2 P, float W, float H) {
    if (P.x < -0.5) return 0.0;
    float m = min(W - P.x, min(P.y, H - P.y));
    return clamp(m + 0.5, 0.0, 1.0);
}

void main() {
    float W = size.x * 0.5;
    float H = size.y;
    vec2 px = qt_TexCoord0 * size;
    vec2 q = vec2((px.x - W) * dir, px.y - H * 0.5);
    vec2 n = vec2(cos(ang), sin(ang));
    float d = dot(q, n) - c;

    vec4 outc = vec4(0.0);
    float got = 0.0;

    if (d < 0.0) {
        // flap lying on top: unrolled distance u = -d + pi r past the line
        vec2 Pb = q + n * (PI * r - 2.0 * d);
        Pb.y += H * 0.5;
        float cb = cover(Pb, W, H);
        if (cb > 0.0) {
            float u = Pb.x / W;
            vec2 uv = vec2(dir > 0.0 ? 1.0 - u : u, Pb.y / H);
            // darker close to the fold, where the paper is still turning toward the light
            float shade = 1.0 - 0.16 * amt * exp(d / (r * 0.8 + 6.0));
            outc = vec4(texture(backTex, uv).rgb * shade, 1.0) * cb;
            got = cb;
        }
        if (got < 1.0) {
            vec2 Pf = q;
            Pf.y += H * 0.5;
            float cf = cover(Pf, W, H);
            if (cf > 0.0) {
                float u = Pf.x / W;
                vec2 uv = vec2(dir > 0.0 ? u : 1.0 - u, Pf.y / H);
                // ambient occlusion where the sheet starts to lift
                float shade = 1.0 - 0.14 * amt * exp(d / 14.0);
                // the flap's shadow falling on the flat front just past its edge
                float fs = 0.0;
                if (edgeD < 0.0) fs = 0.30 * amt * exp(-max(edgeD - d, 0.0) / 20.0) * step(d, edgeD);
                vec4 f = vec4(texture(frontTex, uv).rgb * shade * (1.0 - fs), 1.0) * cf;
                outc = outc + f * (1.0 - got);
                got = got + cf * (1.0 - got);
            }
        }
    } else if (d < r) {
        float s = clamp(d / r, 0.0, 1.0);
        float t1 = asin(s);
        float t2 = PI - t1;
        // top layer: back side facing up as it rolls over
        vec2 P2 = q + n * (r * t2 - d);
        P2.y += H * 0.5;
        float c2 = cover(P2, W, H);
        if (c2 > 0.0) {
            float u = P2.x / W;
            vec2 uv = vec2(dir > 0.0 ? 1.0 - u : u, P2.y / H);
            float f = -cos(t2);   // 0 edge-on .. 1 facing up
            float sp = (f - 0.82) * 7.0;
            float spec = 0.12 * exp(-(sp * sp));
            float shade = 0.50 + 0.50 * f;
            outc = vec4(texture(backTex, uv).rgb * shade + vec3(spec), 1.0) * c2;
            got = c2;
        }
        if (got < 1.0) {
            vec2 P1 = q + n * (r * t1 - d);
            P1.y += H * 0.5;
            float c1 = cover(P1, W, H);
            if (c1 > 0.0) {
                float u = P1.x / W;
                vec2 uv = vec2(dir > 0.0 ? u : 1.0 - u, P1.y / H);
                float shade = 1.0 - 0.50 * s * s;
                vec4 f = vec4(texture(frontTex, uv).rgb * shade, 1.0) * c1;
                outc = outc + f * (1.0 - got);
                got = got + c1 * (1.0 - got);
            }
        }
    }

    if (got < 1.0) {
        // shadows on whatever lies underneath (only inside the spread)
        float inY = step(abs(q.y), H * 0.5);
        float sh = 0.0;
        // under the curl, on the page being uncovered
        if (d >= r && q.x >= 0.0) sh = 0.42 * amt * exp(-(d - r) / (10.0 + r * 0.45));
        // the flap's shadow ahead of it, on the opposite page
        if (q.x < 0.0 && q.x > -W && d < edgeD) sh = max(sh, 0.34 * amt * exp(-(edgeD - d) / 26.0));
        sh *= inY;
        outc = outc + vec4(0.0, 0.0, 0.0, sh) * (1.0 - got);
    }

    fragColor = outc * qt_Opacity;
}
