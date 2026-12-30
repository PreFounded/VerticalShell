#version 440
// Dawn sky for the wake gate (day/Dawn.qml). One pass: night-to-sunrise gradient, stars, the sun rising from
// behind the hill, soft rays, a light sweep on the press, the hill with a warm rim, and a late-morning mute.
//   rise   0 pre-dawn (deep indigo, plum glow on the horizon) .. 1 sunrise (soft blue, peach, gold)
//   mute   0 .. 1: a hazy, dimmer, still warm sunrise (a late press: the sun comes up anyway, quietly)
//   sweep  0 .. 1: a band of light rising from the horizon (the press moment), with its strength in `bloom`
//   settle 0 .. 1: the sky darkens into the gate's own black (handoff to the morning list)
// Output is premultiplied (opaque). Dithered against banding.
// Build (from this dir):
//   /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o sky-N.qsb sky.frag
// then bump N in Dawn.qml (a running shell caches shaders by URL).

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;       // px
    float rise;
    float mute;
    float t;         // seconds, slow drift
    float sweep;
    float bloom;
    float settle;
    float sunX;      // 0..1 across
    float horizon;   // 0..1 from the top
    float treeX;     // 0..1, centre of the hill mound
    float mound;     // mound height, fraction of the height
};

float hash(vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

// the hill line (fraction from the top) at x; must match Dawn.qml groundY()
float groundY(float x, float aspect) {
    float m = (x - treeX) * aspect / 0.42;
    return horizon + 0.010 * sin(x * 5.3 + 1.1) + 0.014 * sin(x * 2.1 + 0.4) - mound * exp(-m * m);
}

void main() {
    vec2 uv = qt_TexCoord0;
    float aspect = size.x / size.y;
    float r = clamp(rise, 0.0, 1.0);
    float h = horizon;
    float side = exp(-pow((uv.x - sunX) * aspect * 0.9, 2.0));
    vec2 sunPos = vec2(sunX, h + 0.07 - r * 0.33);
    vec2 d = (uv - sunPos) * vec2(aspect, 1.0);
    float dist = length(d);
    float vis = smoothstep(0.0, 0.3, r);
    vec3 sunCol = vec3(1.0, 0.80, 0.52);

    // early-out below the hill line: skip all sky, star, sun core/corona, and ray math
    float gy = groundY(uv.x, aspect);
    vec3 col;
    if (uv.y > gy) {
        float depth = clamp((uv.y - gy) / (1.0 - gy), 0.0, 1.0);
        vec3 gN = mix(vec3(0.020, 0.020, 0.045), vec3(0.008, 0.008, 0.020), depth);
        vec3 gS = mix(vec3(0.120, 0.075, 0.060), vec3(0.050, 0.030, 0.028), depth);
        vec3 g = mix(gN, gS, smoothstep(0.1, 0.9, r));
        // a warm rim along the hill line, strongest near the sun
        float rim = exp(-(uv.y - gy) * size.y / 3.0) * (0.25 + 0.75 * side);
        g += vec3(1.0, 0.70, 0.45) * rim * (0.10 + 0.55 * r);
        g += sunCol * exp(-dist * 7.0) * 0.22 * vis * (1.0 - mute * 0.4);
        col = g;
    } else {
        float yy = clamp((h - uv.y) / h, 0.0, 1.0);   // 0 at the horizon, 1 at the top

        vec3 nTop = vec3(0.022, 0.028, 0.080);
        vec3 nMid = vec3(0.085, 0.085, 0.215);
        vec3 nHor = vec3(0.470, 0.270, 0.360);
        vec3 sTop = vec3(0.500, 0.660, 0.840);
        vec3 sMid = vec3(0.940, 0.660, 0.540);
        vec3 sHor = vec3(0.980, 0.740, 0.500);

        vec3 top = mix(nTop, sTop, smoothstep(0.10, 1.0, r));
        vec3 mid = mix(nMid, sMid, smoothstep(0.04, 0.85, r));
        vec3 hor = mix(nHor, sHor, smoothstep(0.0, 0.65, r));
        // pre-dawn: the horizon glow sits low and to the sun side
        hor = mix(mix(nMid, hor, 0.55 + 0.45 * side), hor, smoothstep(0.0, 0.5, r));

        col = mix(hor, mid, smoothstep(0.0, 0.5, yy));
        col = mix(col, top, smoothstep(0.22, 1.0, yy));

        // stars, fading with the light
        if (r < 0.45 && yy > 0.25) {
            vec2 sg = uv * vec2(aspect, 1.0) * 140.0;
            vec2 cell = floor(sg);
            float star = hash(cell);
            vec2 sp = fract(sg) - 0.5 - (vec2(hash(cell + 3.1), hash(cell + 7.7)) - 0.5) * 0.7;
            float tw = 0.65 + 0.35 * sin(t * (1.0 + star * 2.5) + star * 40.0);
            float sv = step(0.982, star) * smoothstep(0.11, 0.0, length(sp)) * tw;
            col += vec3(0.85, 0.88, 1.0) * sv * smoothstep(0.25, 0.7, yy) * (1.0 - smoothstep(0.05, 0.45, r)) * 0.9;
        }

        // a late morning: a warm haze over the sky (never grey), applied before the sun so the sun stays warm
        float lum0 = dot(col, vec3(0.299, 0.587, 0.114));
        col = mix(col, lum0 * vec3(1.10, 0.93, 0.74) + vec3(0.06, 0.035, 0.015), mute * 0.62);
        col *= 1.0 - mute * 0.10;

        // the sun, in HDR (the shoulder below rolls it off): below the hill before, up behind the trunk after.
        // A hot core with limb darkening, a tight corona, a wide bloom into the gradient and rays from its centre.
        float R = 0.047 + 0.006 * mute;                       // a hazy sun reads a touch larger and softer
        float edge = mix(0.0035, 0.016, mute);
        float core = smoothstep(R + edge, R - edge, dist);
        float limb = pow(1.0 - clamp(dist / R, 0.0, 1.0), 0.45);
        vec3 coreCol = mix(vec3(1.0, 0.70, 0.40), vec3(1.0, 0.98, 0.93), limb) * mix(3.4, 1.9, mute);
        float outside = max(dist - R, 0.0);
        float corona = exp(-outside * mix(40.0, 18.0, mute)) * 0.75;
        float bloomS = exp(-dist * mix(10.0, 6.0, mute)) * 0.38 + exp(-dist * 3.0) * 0.16 + exp(-dist * 1.0) * 0.04;
        float rays = 0.0;
        if (r > 0.30 && dist > R * 0.9) {
            float ang = atan(d.y, d.x);
            rays = noise(vec2(ang * 7.0, t * 0.06)) * noise(vec2(ang * 15.0 + 3.0, -t * 0.09));
            rays = pow(rays, 1.5) * exp(-dist * 2.0) * smoothstep(R * 0.9, R * 2.6, dist) * 0.40 * (1.0 - mute * 0.75);
        }
        vec3 sunLight = sunCol * (corona * 1.25 + bloomS + rays * smoothstep(0.3, 0.95, r)) * vis * (1.0 - mute * 0.3);
        col += sunLight;
        col = mix(col, coreCol, core * vis);

        // the press: a band of light rising from the horizon
        float band = exp(-pow((yy - sweep) * 5.0, 2.0)) * bloom;
        col += vec3(1.0, 0.86, 0.66) * band * 0.45;

        // haze sitting on the hill
        col += vec3(1.0, 0.80, 0.60) * exp(-(gy - uv.y) * 22.0) * 0.12 * r;
    }

    // highlight shoulder: linear to 0.75, then a soft roll-off to white. The core (HDR ~3) lands at white and
    // the bloom around it stays just under, so the disc is the brightest thing and blends into the sky.
    vec3 over = max(col - 0.75, 0.0);
    col = min(col, 0.75) + 0.25 * (1.0 - exp(-over / 0.25));

    // handoff: darken into the gate's black
    col = mix(col, vec3(0.0), clamp(settle, 0.0, 1.0));

    col += (hash(uv * size + t) - 0.5) / 255.0;
    fragColor = vec4(col, 1.0) * qt_Opacity;
}
