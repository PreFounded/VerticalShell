#version 440
// Eye break ink: ONE field for the whole mass, so the corner bodies and the thickening frame strips
// melt together (smooth union) instead of stacking. Same maths as the Shape version it replaced:
//   corners: polar blobs r(th) = 1000 * (1 + sum a*sin(h*th + ph) + sum A*max(0, sin(n*th + ph))^p),
//            scaled / turned / squashed around each corner; three layers (back tint, smoke, black)
//   strips:  the water overlay's Wave edge, y = reach + sum a*sin(2*pi*h*x/tile + ph), slid by shift
// Each layer's fields are joined with a polynomial smooth-min whose blend radius `k` grows over the
// last stretch of the fill, so where two bodies meet a soft neck forms and thickens: no seams.
// One thin highlight sits on the outer edge of the combined black only. Output is premultiplied.
// Build (from this dir):
//   /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o ink-N.qsb ink.frag
// then bump N in EyeBreak.qml (a running shell caches shaders by URL).

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;        // px
    float p;          // fill progress 0..1
    float t;          // motion clock, s
    float wobble;     // 0..1
    float gloss;      // 0..1 outer rim strength
    float reach;      // strip edge distance from its side, px
    float k;          // smooth-union blend radius, px
    vec4 sEnd;        // per corner: scale at p = 1 (tl, tr, br, bl)
    vec4 accent;
};

const float PI = 3.14159265;

float smin(float a, float b, float kk) {
    float h = max(kk - abs(a - b), 0.0) / kk;
    return min(a, b) - h * h * kk * 0.25;
}

float wv(float th, float h, float a, float ph) { return a * sin(h * th + ph); }
float sp(float th, float n, float a, float ph, int pw) {
    float x = max(0.0, sin(n * th + ph));
    float x2 = x * x;
    float x4 = x2 * x2;
    float x8 = x4 * x4;
    float r = pw == 6 ? (x4 * x2)
            : pw == 8 ? x8
            : pw == 9 ? (x8 * x)
            : pw == 10 ? (x8 * x2)
            : pw == 12 ? (x8 * x4)
            : (x8 * x4 * x2);
    return a * r;
}

// layer: 0 back, 1 mid, 2 front
float radius(int layer, float th, float c) {
    float r = 1.0;
    if (layer == 0) {
        r += wv(th, 3.0, 0.05, c) + wv(th, 5.0, 0.035, c * 2.1 + 0.7) + wv(th, 9.0, 0.015, c + 2.0);
        r += sp(th, 7.0, 0.20, c * 1.7 + 0.3, 12) + sp(th, 4.0, 0.10, c + 1.1, 6);
    } else if (layer == 1) {
        r += wv(th, 3.0, 0.045, c + 1.9) + wv(th, 6.0, 0.03, c * 1.3) + wv(th, 11.0, 0.012, c + 0.4);
        r += sp(th, 6.0, 0.16, c * 0.9 + 2.2, 10) + sp(th, 10.0, 0.06, c + 0.5, 8);
    } else {
        r += wv(th, 2.0, 0.05, c + 0.6) + wv(th, 5.0, 0.03, c * 1.9 + 1.3) + wv(th, 13.0, 0.01, c);
        r += sp(th, 5.0, 0.13, c * 1.1 + 1.6, 14) + sp(th, 9.0, 0.07, c * 0.7 + 0.2, 9);
    }
    return r * 1000.0;
}

// distance-like field of one corner body (negative inside), px
float corner(int layer, vec2 v, float c, float se) {
    float bx = 1.0 + 0.035 * wobble * sin(t * 1.7 + c * 3.0);
    float by = 1.0 + 0.035 * wobble * cos(t * 1.3 + c * 2.0);
    float s, ang, sx, sy;
    if (layer == 0) { s = se * p * 1.07 + 0.03 * p; ang = c * 57.0 + t * 9.0 + p * 26.0; sx = by; sy = bx; }
    else if (layer == 1) { s = se * p * 1.035; ang = c * 31.0 - t * 7.0 - p * 18.0; sx = bx; sy = by; }
    else { s = se * p; ang = c * 13.0 + t * 4.0 + p * 34.0; sx = bx; sy = by; }
    if (s < 0.0005) return 1.0e4;
    // undo Rotation(ang) then Scale(s*sx, s*sy) (Qt: clockwise degrees, y down)
    float a = radians(ang);
    float ca = cos(a), sa = sin(a);
    vec2 u = vec2(v.x * ca + v.y * sa, -v.x * sa + v.y * ca);
    vec2 q = u / vec2(s * sx, s * sy);
    float th = atan(q.y, q.x);
    return (length(q) - radius(layer, th, c)) * s;
}

// a frame strip in its own frame: lx along the side, ly inward from it (negative inside the ink)
float strip(int layer, float lx, float ly, float seed) {
    if (layer == 1) {
        float tile = 1300.0;
        float px = lx + mod(-t * 40.0 + seed * 170.0, tile);
        float e = reach + 10.0 * wobble
            + 16.0 * wobble * sin(2.0 * PI * 2.0 * px / tile + seed + 2.2)
            + 7.0 * wobble * sin(2.0 * PI * 3.0 * px / tile + seed + 0.4);
        return ly - e;
    }
    float tile = 1400.0;
    float px = lx + mod(t * 52.0 + seed * 90.0, tile);
    float e = reach
        + 12.0 * wobble * sin(2.0 * PI * 2.0 * px / tile + seed)
        + 8.0 * wobble * sin(2.0 * PI * 3.0 * px / tile + seed + 1.7)
        + 2.5 * wobble * sin(2.0 * PI * 7.0 * px / tile + seed + 0.9);
    return ly - e;
}

float field(int layer, vec2 x) {
    float W = size.x, H = size.y;
    float f = 1.0e4;
    if (layer > 0) {
        f = strip(layer, x.x, x.y, 0.0);                    // top
        f = smin(f, strip(layer, W - x.x, H - x.y, 1.3), k); // bottom
        f = smin(f, strip(layer, x.y, W - x.x, 2.6), k);     // right
        f = smin(f, strip(layer, H - x.y, x.x, 3.9), k);     // left
    }
    f = smin(f, corner(layer, x, 0.4, sEnd.x), k);
    f = smin(f, corner(layer, x - vec2(W, 0.0), 1.9, sEnd.y), k);
    f = smin(f, corner(layer, x - vec2(W, H), 3.1, sEnd.z), k);
    f = smin(f, corner(layer, x - vec2(0.0, H), 4.6, sEnd.w), k);
    return f;
}

void main() {
    vec2 x = qt_TexCoord0 * size;

    float ff = field(2, x);
    // field units are close to px but not exact: normalise by the screen-space slope
    float df = ff / max(fwidth(ff), 1.0e-3);
    // fully occluded by opaque black (guard at -2.2 so 2x2 quad neighbors stay valid for fwidth below)
    if (df < -2.2) {
        fragColor = vec4(0.0, 0.0, 0.0, qt_Opacity);
        return;
    }

    float fb = field(0, x);
    float fm = field(1, x);

    float db = fb / max(fwidth(fb), 1.0e-3);
    float dm = fm / max(fwidth(fm), 1.0e-3);

    float cb = clamp(0.5 - db, 0.0, 1.0);
    float cm = clamp(0.5 - dm, 0.0, 1.0);
    float cf = clamp(0.5 - df, 0.0, 1.0);

    // back to front, premultiplied; short-circuit when fully opaque black so any lane
    // straddling the early-out contour cannot bleed NaN through (1.0 - ink.a) * col
    vec4 col;
    if (cf >= 1.0) {
        col = vec4(0.0, 0.0, 0.0, 1.0);
    } else {
        col = vec4(accent.rgb * vec3(0.22, 0.06, 0.16), 1.0) * (0.55 * min(1.0, p * 5.0) * cb);
        vec4 smoke = vec4(0.02, 0.01, 0.02, 1.0) * (0.78 * cm);
        col = smoke + col * (1.0 - smoke.a);
        vec4 ink = vec4(0.0, 0.0, 0.0, cf);
        col = ink + col * (1.0 - ink.a);
    }

    // one thin highlight on the outer edge of the combined black body
    float rim = (1.0 - smoothstep(0.0, 1.1, abs(df))) * 0.5 * gloss;
    vec4 hl = vec4(1.0, 0.9, 0.94, 1.0) * rim;
    col = hl + col * (1.0 - hl.a);

    fragColor = col * qt_Opacity;
}
