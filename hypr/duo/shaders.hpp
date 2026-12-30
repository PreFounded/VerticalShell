#pragma once
#include <string>

namespace duo {

inline const std::string VERT = R"#(#version 320 es
in vec2 pos;
uniform vec4 uRect; // x0 y0 x1 y1, clip space: only the part of the screen that can change
void main() { gl_Position = vec4(mix(uRect.xy, uRect.zw, pos), 0.0, 1.0); }
)#";

// The monitor is the device. The screen plane (z = 0) never moves: no zoom, no camera swing. Only a
// leaf leaves it, hinged at the spine, towards the viewer. "Book space": origin at the centre of the
// screen, x across the spine, y along it, z towards the viewer, in physical pixels. On a portrait
// screen x is the screen's vertical axis, so the page folds like a flip phone.
inline const std::string COMMON = R"#(#version 320 es
precision highp float;
precision highp sampler2D;

uniform mat3  uToBook;   // framebuffer pixel -> book space
uniform mat3  uToUV;     // book space -> texture
uniform vec2  uHalf;     // half size of the device
uniform float uDist;     // eye to screen

layout(location = 0) out vec4 o;

const float PI = 3.14159265;

vec2  here() { return (uToBook * vec3(gl_FragCoord.xy, 1.0)).xy; }
float cover(float d, float w) { return clamp(0.5 - d / max(w, 1e-4), 0.0, 1.0); }
float noise(vec2 p) { return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715)))); }
float dither() { return (noise(gl_FragCoord.xy) + noise(gl_FragCoord.yx + 47.0) - 1.0) / 255.0; } // two dice: dark ramps don't band
vec3  page(sampler2D t, vec2 b, float lod) { return textureLod(t, (uToUV * vec3(b, 1.0)).xy, lod).rgb; }
)#";

// pass 1: an open page, exactly where it is when nothing moves. The live page is already on screen,
// so for that one only the leaf's shadow is laid over it.
inline const std::string FRAG_BASE = COMMON + R"#(
uniform sampler2D uPage;
uniform float     uShadowOnly;
uniform float     uThetas[8];
uniform int       uLeaves;

// how much light a point on the open page still gets past a leaf standing at the spine
float skylight(float x, float th) {
    float a = x > 0.0 ? th : PI - th;
    x = abs(x);
    return atan(uHalf.x * sin(a) + 1e-3, uHalf.x * cos(a) - x) / PI;
}

void main() {
    vec2  p = here();
    float sky = 1.0;
    for (int i = 0; i < uLeaves; i++) sky = min(sky, skylight(p.x, uThetas[i]));
    float light = mix(0.45, 1.0, smoothstep(0.0, 0.5, sky));
    o = uShadowOnly > 0.5 ? vec4(0.0, 0.0, 0.0, 1.0 - light) : vec4(page(uPage, p, 0.0) * light, 1.0);
}
)#";

// ---- what a face looks like at s (0 spine, 1 free edge) while its leaf is `open` (0 flat, 1 standing)
inline const std::string LOOK = R"#(
uniform sampler2D uPage;
uniform float     uBend;   // half size of the bend at the spine, in half widths. 0 = a sharp fold

// one mip level through a cubic B-spline (4 taps): as smooth as a wide blur, without its cost
vec3 soft(vec2 uv, float level) {
    vec2 size = max(vec2(textureSize(uPage, int(level))), vec2(1.0));
    vec2 st = uv * size - 0.5, f = fract(st);
    st -= f;
    vec2 f2 = f * f, f3 = f2 * f;
    vec2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0, w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0, w3 = f3 / 6.0;
    vec2 w2 = 1.0 - w0 - w1 - w3;
    vec2 g0 = max(w0 + w1, vec2(1e-4)), g1 = max(w2 + w3, vec2(1e-4));
    vec2 a = (st - 0.5 + w1 / g0) / size, b = (st + 1.5 + w3 / g1) / size;
    return (textureLod(uPage, a, level).rgb * g0.x + textureLod(uPage, vec2(b.x, a.y), level).rgb * g1.x) * g0.y +
           (textureLod(uPage, vec2(a.x, b.y), level).rgb * g0.x + textureLod(uPage, b, level).rgb * g1.x) * g1.y;
}

// focus pull: rad is the size of the blur disc in pixels
vec3 pageBlur(vec2 b, float rad) {
    vec2 uv = (uToUV * vec3(b, 1.0)).xy;
    if (rad < 0.25) return textureLod(uPage, uv, 0.0).rgb;
    ivec2 baseSize = textureSize(uPage, 0);
    float maxLod = max(0.0, floor(log2(max(float(max(baseSize.x, baseSize.y)), 1.0))));
    float lod = clamp(log2(rad * 0.605), -8.0, maxLod);
    if (lod <= 0.0) return mix(textureLod(uPage, uv, 0.0).rgb, soft(uv, 0.0), smoothstep(0.25, 1.65, rad));
    float l = min(floor(lod), maxLod);
    float l1 = min(l + 1.0, maxLod);
    return mix(soft(uv, l), soft(uv, l1), lod - l);
}

float pullOf(float open) {
    float t = 1.0 - clamp((open - 0.004) / 0.996, 0.0, 1.0);
    float t2 = t * t;
    return 1.0 - t2 * t2;
}

// focus leaves from the free edge inwards ahead of the movement, and is the last thing to return.
// With a bend the frost starts inside the curve, so the glass turns milky as it turns.
float frost(float s, float open) {
    float pull = pullOf(open);
    float f = uBend > 0.0 ? smoothstep(mix(0.70, -uBend, pull), mix(1.12, 0.80, pull), s) : smoothstep(mix(0.70, 0.02, pull), 1.12, s);
    return uHalf.y * 0.15 * pull * f;
}

// the panel falls dark with viewing angle, from the free edge inwards; the glass left over is grey.
// at the spine it keeps the light of the page it is joined to, until it all but stands
vec3 light(vec3 c, float s, float open) {
    float up   = smoothstep(0.70, 1.0, open);
    float near = uBend > 0.0 ? smoothstep(-uBend, mix(0.45, 0.16, up), s) : mix(smoothstep(0.0, 0.40, s), 1.0, up);
    float dim  = pullOf(open) * smoothstep(mix(0.45, -0.35, open), 1.05, s);
    bool frosted = uBend > 0.0; // frosted glass lets the colours through
    c *= 1.0 - (frosted ? 0.66 : 0.90) * dim * near;
    c *= mix(1.0, frosted ? 0.62 : 0.30, smoothstep(0.45, 1.0, open) * near);
    return c + vec3(0.150, 0.152, 0.160) * (frosted ? 0.55 : 1.0) * smoothstep(0.50, 1.0, open) * near * mix(0.55, 1.0, max(s, 0.0));
}

// bent glass is a lens: just past the bend the picture is drawn out, and catches up towards the edge
float lens(float s, float open) {
    if (uBend <= 0.0 || s <= 0.0) return s;
    float k = s * (1.0 - s);
    return s - 2.6 * smoothstep(0.0, 0.7, open) * k * k;
}
)#";

// pass 2, once per leaf: the turning half of the screen.
// The leaf is a thin wedge, sharp at the spine: both glass faces start exactly on the hinge line, so
// the picture runs across it without a gap, a jump or a rim showing through. The metal edge is only at the free end.
inline const std::string FRAG_LEAF = COMMON + LOOK + R"#(
uniform float     uSide;   // which face that is: 1 front, -1 back, 0 neither (leaf points at the eye)
uniform float     uTheta;
uniform float     uWedge;  // half thickness per unit of width
uniform float     uRadius;

float sdLeaf(vec2 p) {
    vec2 q = vec2(p.x, abs(p.y)) - uHalf + uRadius;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - uRadius;
}

float away(float d) { return abs(d) < 1e-6 ? 1e-6 : d; }

void main() {
    vec3 ro = vec3(0.0, 0.0, uDist);
    vec3 rd = normalize(vec3(here(), 0.0) - ro);

    float cs = cos(uTheta), sn = sin(uTheta);
    vec3  ax = vec3(cs, 0.0, sn), az = vec3(-sn, 0.0, cs);
    vec3  lo = vec3(dot(ro, ax), ro.y, dot(ro, az));
    vec3  ld = vec3(dot(rd, ax), rd.y, dot(rd, az));

    // the faces are the planes z = +-uWedge * x
    float tF = (uWedge * lo.x - lo.z) / away(ld.z - uWedge * ld.x);
    float tK = (-uWedge * lo.x - lo.z) / away(ld.z + uWedge * ld.x);
    float tA = 0.0, tB;
    if (uSide == 0.0) {
        tB = min(tF > 0.0 ? tF : 1e6, tK > 0.0 ? tK : 1e6);
    } else {
        tA = uSide > 0.0 ? tF : tK;
        tB = uSide > 0.0 ? tK : tF;
        if (tB < tA) tB = tA + 1e5;
    }
    vec2  pA = lo.xy + ld.xy * tA;
    vec2  pB = lo.xy + ld.xy * tB;

    float dA = sdLeaf(pA);
    float fw = clamp(fwidth(dA), 0.2, 60.0);
    float cA = uSide != 0.0 && tA > 0.0 && pA.x > 0.0 ? cover(dA, fw) : 0.0;
    vec4  res = vec4(0.0);

    // ---- the edge: walk the ray through the slab between its two faces
    if (cA < 1.0 && uWedge > 0.0 && max(pA.x, pB.x) > uHalf.x * 0.5) {
        vec2  dir = pB - pA;
        float f0 = 0.0, f1 = 1.0;
        vec2  loB = vec2(uHalf.x * 0.5, -uHalf.y - 2.0), hiB = uHalf + 2.0;
        for (int i = 0; i < 2; i++) {
            float dd = abs(dir[i]) < 1e-5 ? 1e-5 : dir[i];
            float a = (loB[i] - pA[i]) / dd, b = (hiB[i] - pA[i]) / dd;
            f0 = max(f0, min(a, b));
            f1 = min(f1, max(a, b));
        }
        if (f1 >= f0) {
            float best = 1e9, first = -1.0, prev = 1e9;
            for (int i = 0; i <= 14; i++) {
                float f = mix(f0, f1, float(i) / 14.0);
                float s = sdLeaf(pA + dir * f);
                best = min(best, s);
                if (s < 0.0 && first < 0.0)
                    first = i == 0 ? f : f - (f1 - f0) / 14.0 * clamp(-s / max(prev - s, 1e-4), 0.0, 1.0);
                prev = s;
            }
            if (first < 0.0) first = f0;
            float t  = mix(tA, tB, first);
            float cE = cover(best, clamp(t / uDist, 0.6, 2.0));
            if (cE > 0.0) {
                // dark titanium: satin across the band, one thin polished line at each lip
                float u  = clamp((lo.z + ld.z * t) / (uWedge * uHalf.x), -1.0, 1.0);
                float y  = (pA + dir * first).y / uHalf.y;
                float ed  = (abs(u) - 0.25) * 1.6;
                float sat = 0.115 + 0.085 * exp(-(ed * ed));
                sat *= 0.80 + 0.20 * cos(y * 1.7 + 0.5);
                float lip = smoothstep(0.70, 0.84, abs(u)) * smoothstep(1.0, 0.92, abs(u));
                res = vec4((vec3(0.98, 0.985, 1.0) * sat + vec3(0.30, 0.305, 0.32) * lip), 1.0) * cE;
            }
        }
    }

    // ---- the glass
    if (cA > 0.0) {
        float s    = clamp(pA.x / uHalf.x, 0.0, 1.0);
        float open = clamp((uSide > 0.0 ? uTheta : PI - uTheta) / (0.5 * PI), 0.0, 1.0);
        vec2  b    = vec2(lens(s, open) * uHalf.x * uSide, pA.y); // back side is mirrored: the left half of its page
        vec3  c    = light(pageBlur(b, frost(s, open)), s, open);
        res = mix(res, vec4(c + dither(), 1.0), cA);
    }
    o = res;
}
)#";

// pass 3, only with a bend: one page across the spine, where it curves from its left wing into its right one.
// The curve is a parabola whose tangents are the two wings, so it meets both without a kink, and the picture
// on it neither slips nor jumps.
inline const std::string FRAG_BEND = COMMON + LOOK + R"#(
uniform vec2 uWings; // angle of the left and of the right wing, 0 = flat on the right

void main() {
    vec2  p = here();
    float a = uBend * uHalf.x;
    vec2  A = a * vec2(cos(uWings.x), sin(uWings.x)), B = a * vec2(cos(uWings.y), sin(uWings.y));

    // the eye's ray, seen from above, against (1-u)^2 A + u^2 B
    vec2  n  = vec2(uDist, p.x);
    float nA = dot(n, A), nB = dot(n, B), q = nA + nB, r = nA - p.x * uDist;
    float disc = nA * nA - q * r;
    if (disc < 0.0) discard;
    float h  = nA + (nA < 0.0 ? -1.0 : 1.0) * sqrt(disc);
    float u1 = h / (abs(q) < 1e-3 ? 1e-3 : q), u2 = r / (abs(h) < 1e-3 ? 1e-3 : h);
    float z1 = u1 >= 0.0 && u1 <= 1.0 ? (1.0 - u1) * (1.0 - u1) * A.y + u1 * u1 * B.y : -1.0;
    float z2 = u2 >= 0.0 && u2 <= 1.0 ? (1.0 - u2) * (1.0 - u2) * A.y + u2 * u2 * B.y : -1.0;
    float z  = max(z1, z2);
    if (z < 0.0) discard;
    float u  = z1 > z2 ? u1 : u2;

    float s  = uBend * (2.0 * u - 1.0);                      // along the page, 0 at the spine
    float oL = clamp((PI - uWings.x) / (0.5 * PI), 0.0, 1.0), oR = clamp(uWings.y / (0.5 * PI), 0.0, 1.0);
    vec2  b  = vec2((s > 0.0 ? lens(s, oR) : -lens(-s, oL)) * uHalf.x, p.y * (1.0 - z / uDist));
    vec3  c  = pageBlur(b, max(frost(s, oR), frost(-s, oL)));
    c = light(light(c, s, oR), -s, oL);
    float deep = 1.0 - smoothstep(0.0, 0.5, (uWings.x - uWings.y) / PI), mid = 4.0 * u * (1.0 - u);
    c *= 1.0 - 0.55 * deep * mid * mid; // deep between two leaves it is dark, fading out where the curve meets them
    o = vec4(c + dither(), 1.0);
}
)#";

}
