#version 440
// The notch's light (bar/shaders/rim.frag) for every other surface: same hairline, wash and spill,
// on four silhouettes. Light, not an outline: it pools at one place on the edge and thins out away
// from it, and on surfaces that grow out of the frame it is gone before it gets there.
// Build: /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o edge-N.qsb edge.frag
//   kind 0  corner pocket (Pocket.qml), drawn for the top-right corner, mirrored by `flip`
//             geoA: body left, moving edge, frame line, side frame line
//             geoB: radii of the bend on the frame, of the free corner   geoC: of the bend on the side strip
//   kind 1  panel out of the left strip (WsDial.qml)
//             geoA: centre y, half height, frame line, moving edge        geoB: rr, rx
//   kind 2  disc with two fillets (DialShape, AmbientDialShape)
//             geoA: centre, radius, fillet radius    geoB: fillet centres
//             geoC: angle of the pool, reach to either fillet (rad)       geoD: how far each fillet turns
//   kind 3  free card
//             geoA: x, y, w, h    geoB: radius, -, pool x, y
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float kind;
    vec2 size;
    vec4 geoA;
    vec4 geoB;
    vec4 geoC;
    vec4 geoD;
    vec4 tintA;
    vec4 tintB;
    vec4 lamp;      // a second pool that follows something (pointer, selection): x, y, reach, strength
    vec2 flip;      // 1 = mirrored
    float energyA;
    float energyB;
    float sweep;
    float glint;
    float charge;
    float motion;
    float low;      // light left at the far end of the edge, as a share of the pool's
};

const float PI = 3.14159265;

float sdEll(vec2 q, vec2 r) {
    float k0 = length(q / r), k1 = length(q / (r * r));
    return k1 < 1e-5 ? -min(r.x, r.y) : k0 * (k0 - 1.0) / k1;
}
float gauss(float x) { return exp(-x * x); }

void main() {
    vec2 raw = qt_TexCoord0 * size;
    vec2 p = mix(raw, size - raw, flip);
    float d = 100.0;      // signed distance, inside < 0
    float u = 1.0;        // 0 at the pool .. 1 at the end of the edge
    float side = 1.0;     // which way round from the pool
    float bev = 0.0;      // light gathers in the bends
    float melt = 1.0;
    float facing = 1.0;   // cards: the side turned away from the light gets less of it
    float px = 100.0;     // length of the edge from pool to end

    if (kind < 0.5) {
        float bx = geoA.x, by = geoA.y, t = geoA.z, xr = geoA.w;
        vec2 er = geoB.xy, cr = geoB.zw, sr = geoC.xy;
        float ear = 0.785398 * (er.x + er.y), arc = 0.785398 * (cr.x + cr.y), end = 0.785398 * (sr.x + sr.y);
        float run = max(0.0, xr - sr.x - bx - cr.x), rise = max(0.0, by - cr.y - t - er.y);
        float L1 = 0.5 * arc + rise + ear, L2 = 0.5 * arc + run + end;
        float s;
        if (p.x >= xr - sr.x) {
            vec2 q = p - vec2(xr - sr.x, by + sr.y);
            if (q.y <= 0.0) { d = -sdEll(q, sr); s = -(0.5 * arc + run + end * 0.63662 * atan(q.x / sr.x, max(-q.y / sr.y, 1e-3))); }
            else { d = xr - p.x; s = -L2; }
        } else if (p.x >= bx + cr.x) {
            d = p.y - by; s = -(0.5 * arc + p.x - bx - cr.x);
        } else if (p.x <= bx - er.x) {
            d = p.y - t; s = L1;
        } else if (p.y < t + er.y) {
            vec2 q = p - vec2(bx - er.x, t + er.y);
            d = -sdEll(q, er);
            s = 0.5 * arc + rise + ear * 0.63662 * atan(-q.y / er.y, max(q.x / er.x, 1e-3));
        } else if (p.y > by - cr.y) {
            vec2 q = p - vec2(bx + cr.x, by - cr.y);
            d = sdEll(q, cr);
            s = arc * (0.63662 * atan(-q.x / cr.x, max(q.y / cr.y, 1e-3)) - 0.5);
        } else {
            d = bx - p.x; s = 0.5 * arc + by - cr.y - p.y;
        }
        side = s >= 0.0 ? 1.0 : -1.0;
        px = s >= 0.0 ? L1 : L2;
        u = clamp(abs(s) / px, 0.0, 1.0);
        bev = gauss(s / (0.55 * arc + 1.0));
        melt = 1.0 - smoothstep(1.0 - 1.5 * (s >= 0.0 ? ear : end) / px, 0.99, u);
    } else if (kind < 1.5) {
        float hw = geoA.y, t = geoA.z, H = geoA.w, rr = geoB.x, rx = geoB.y;
        float y = p.y - geoA.x, q = abs(y), dep = p.x;
        float arc = 0.785398 * (rr + rx);
        float flat_ = max(0.0, hw - rr), str = max(0.0, H - rx - t - rx);
        float s;
        px = flat_ + arc + str + arc;
        if (q >= hw + rr) { d = dep - t; s = px; }
        else if (q <= hw - rr) { d = dep - H; s = q; }
        else if (dep < t + rx) {
            vec2 e = vec2(hw + rr - q, t + rx - dep);
            d = -sdEll(e, vec2(rr, rx));
            s = flat_ + arc + str + arc * 0.63662 * atan(e.y / rx, max(e.x / rr, 1e-3));
        } else if (dep > H - rx) {
            vec2 e = vec2(q - hw + rr, dep - H + rx);
            d = sdEll(e, vec2(rr, rx));
            s = flat_ + arc * 0.63662 * atan(e.x / rr, max(e.y / rx, 1e-3));
        } else { d = q - hw; s = flat_ + arc + clamp(H - rx - dep, 0.0, str); }
        side = y >= 0.0 ? 1.0 : -1.0;
        u = clamp(s / px, 0.0, 1.0);
        bev = gauss((s - flat_ - 0.5 * arc) / (0.8 * arc + 1.0));
        melt = 1.0 - smoothstep(1.0 - (arc + 0.6 * str) / px, 0.99, u);
    } else if (kind < 2.5) {
        vec2 v = p - geoA.xy;
        float R = geoA.z, f = geoA.w;
        float a = atan(v.y, v.x) - geoC.x;
        a -= 2.0 * PI * floor((a + PI) / (2.0 * PI));
        side = a >= 0.0 ? 1.0 : -1.0;
        float reach = a >= 0.0 ? geoC.z : geoC.y;
        float turn = a >= 0.0 ? geoD.y : geoD.x;
        px = R * reach + f * turn;
        float s;
        if (abs(a) <= reach) { d = length(v) - R; s = abs(a) * R; }
        else {
            vec2 F = a >= 0.0 ? geoB.zw : geoB.xy;
            vec2 e = p - F, n = normalize(geoA.xy - F);
            float g = acos(clamp(dot(normalize(e + vec2(1e-4)), n), -1.0, 1.0));
            d = g <= turn ? f - length(e) : 100.0;
            s = R * reach + f * g;
        }
        u = clamp(s / px, 0.0, 1.0);
        melt = 1.0 - smoothstep(1.0 - 2.2 * f / px, 0.99, u);
    } else {
        vec2 h = geoA.zw * 0.5, c = geoA.xy + h;
        float r = min(geoB.x, min(h.x, h.y));
        vec2 q = abs(p - c) - h + r;
        d = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
        vec2 far = max(abs(geoB.zw - geoA.xy), abs(geoA.xy + geoA.zw - geoB.zw));
        vec2 n = (q.x > 0.0 && q.y > 0.0) ? normalize(q + 1e-4) : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
        vec2 toward = (geoB.zw - c) / h;
        facing = 0.3 + 0.7 * smoothstep(-0.9, 0.6, dot(n * sign(p - c), toward / max(length(toward), 1e-3)));
        px = max(1.0, length(far));
        u = clamp(length(p - geoB.zw) / px, 0.0, 1.0);
        bev = gauss(length(max(vec2(r) * 0.7 - max(q, vec2(0.0)), vec2(0.0))) / (0.5 * r + 1.0));
    }
    if (d < -28.0 || d > 28.0) { fragColor = vec4(0.0); return; }

    // the pool, and the lamp on top of it
    float fall = 1.0 - smoothstep(0.0, 0.95, u);
    float pool = facing * low + (1.0 - low) * facing * fall * mix(fall, 1.0, 0.5);
    float near = lamp.w * gauss(length(p - mix(lamp.xy, size - lamp.xy, flip)) / max(lamp.z, 1.0));

    // sweep front: round the edge from one frame end to the other, left to right on cards
    float along = kind > 2.5 ? (raw.x - geoA.x) / geoA.z : 0.5 + 0.5 * side * u;
    float front = sweep * 1.5 - 0.25;
    float behind = 1.0 - smoothstep(front - 0.05, front + 0.03, along);
    // a comet: sharp in front, a long tail over what it has already lit
    float off = along - front;
    float head = (off > 0.0 ? gauss(off / 0.035) : exp(off / 0.13)) * glint;
    vec3 col = mix(tintA.rgb, tintB.rgb, behind);
    float energy = mix(energyA, energyB, behind);

    // charge: drains from the frame towards the pool
    float aa = (3.0 + 2.2 * abs(d)) / px;
    float lit = charge >= 0.999 ? 1.0 : mix(0.12, 1.0, 1.0 - smoothstep(charge - aa, charge + aa, min(u, 0.999)));

    float line = smoothstep(-1.75, -0.75, d) * (1.0 - smoothstep(-0.35, 0.45, d));
    float wash = d < 0.0 ? exp(d / 5.0) : 0.0;
    float halo = d > 0.0 ? exp(-d / 7.0) : 0.0;
    float shape = 0.86 + 0.28 * bev;

    // a value being carried has to be readable: the pool flattens out while there is one
    float carried = 1.0 - smoothstep(0.97, 1.0, charge);
    float e = energy * lit * shape * melt * clamp(mix(pool, 0.85, 0.7 * carried) + near, 0.0, 1.25);
    float h = head * melt * (0.8 + 0.2 * pool);
    float a = line * (0.92 * e + 1.0 * h) + wash * (0.20 * e + 0.34 * h) + halo * (0.30 * e + 0.62 * h);
    vec3 hot = mix(mix(col, tintB.rgb, min(1.0, h * 1.6)), vec3(1.0), 0.45 * h);
    vec3 rgb = hot * a;

    // neutral light while the shape moves
    float m = motion * melt * shape * (0.3 + 0.7 * pool) * (line * 0.34 + wash * 0.05) * (1.0 - 0.7 * clamp(e + h, 0.0, 1.0));
    rgb += vec3(0.93, 0.95, 1.0) * m;
    a = clamp(a + m, 0.0, 1.0);
    fragColor = vec4(min(rgb, vec3(a)), a) * qt_Opacity;
}
