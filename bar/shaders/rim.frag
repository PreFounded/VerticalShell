#version 440
// Light on the notch's edge. Not a border: a hairline that takes the colour of what the notch is
// saying, runs along the silhouette (ears, sides, corners, lip) and dies where it meets the frame.
//   tintA -> tintB   the new colour is carried in by a front that sweeps from the leading side
//   charge 0..1      how much of the rim is lit, from the ends towards the middle of the lip
//   motion 0..1      neutral light the edge catches only while the shape is moving
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;      // item size in px
    vec4 box;       // island: left, width, height, frame line (px, item space)
    vec4 radii;     // ear radius, corner radius, sin and cos of how far both arcs turn
    vec4 tintA;
    vec4 tintB;
    float energyA;  // brightness that goes with each tint
    float energyB;
    float sweep;    // 0..1 front position
    float glint;    // 0..1 brightness of the front itself
    float charge;
    float motion;
    float spill;    // light falling outside the edge
};

void main() {
    vec2 p = qt_TexCoord0 * size;
    float hw = box.y * 0.5;
    float cx = box.x + hw;
    float sx = p.x - cx;
    float q = abs(sx);
    float H = box.z;
    float t = box.w;
    float er = radii.x, br = radii.y;
    if (q < hw - br - 28.0 && p.y > t + 28.0 && p.y < H - 28.0) {
        fragColor = vec4(0.0);
        return;
    }
    float turn = atan(radii.z, radii.w);         // 0 flat .. pi/2 full quarter

    // signed distance (inside < 0) and position along the edge from the middle of the lip.
    // Ear and corner are circles that touch at M, or with a straight side between them.
    float drop = 1.0 - radii.w;
    vec2 E = vec2(hw + er * radii.z, t + er);
    vec2 C = vec2(hw - br * radii.z, H - br);
    float earY = t + er * drop, corY = H - br * drop;
    float bottom = C.x;
    float corner = br * turn;
    float side = max(0.0, corY - earY);
    float ear = er * turn;
    float total = bottom + corner + side + ear;
    vec2 along2 = vec2(radii.w, -radii.z);       // tangent where they touch, towards the frame
    vec2 P = vec2(q, p.y);
    float d, s;
    if (q >= E.x) {
        d = p.y - t;
        s = total + (q - E.x);
    } else if (q <= C.x) {
        d = p.y - H;
        s = q;
    } else if (dot(P - vec2(hw, earY), along2) > 0.0) {
        vec2 e = E - P;
        d = er - length(e);
        s = total - er * clamp(atan(e.x, max(e.y, 1e-3)), 0.0, turn);
    } else if (dot(P - vec2(hw, corY), along2) < 0.0) {
        vec2 e = P - C;
        d = length(e) - br;
        s = bottom + br * clamp(atan(e.x, max(e.y, 1e-3)), 0.0, turn);
    } else {
        d = q - hw;
        s = bottom + corner + clamp(corY - p.y, 0.0, side);
    }
    if (d < -28.0 || d > 28.0) {
        fragColor = vec4(0.0);
        return;
    }
    float u = s / total;                         // 0 middle of the lip .. 1 frame

    // melts into the frame along the ear
    float melt = 1.0 - smoothstep(1.0 - (ear + 0.6 * side) / total, 0.995, u);

    // sweep front, leading side to trailing side, over the whole edge
    float along = 0.5 + 0.5 * sign(sx) * min(u, 1.0);
    float front = sweep * 1.5 - 0.25;
    float behind = 1.0 - smoothstep(front - 0.10, front + 0.10, along);
    float head = exp(-pow((along - front) / 0.085, 2.0)) * glint;

    vec3 col = mix(tintA.rgb, tintB.rgb, behind);
    float energy = mix(energyA, energyB, behind);

    // charge: the light retreats from the frame towards the middle of the lip
    // (the end of the line is a short taper; the glow around it rounds off with distance)
    float aa = (3.0 + 2.2 * abs(d)) / total;
    float lit = mix(0.22, 1.0, 1.0 - smoothstep(charge - aa, charge + aa, min(u, 0.999)));
    lit = charge >= 0.999 ? 1.0 : lit;
    energy *= lit;

    // the line itself sits just inside the silhouette; a soft wash behind it; spill outside
    float line = smoothstep(-1.75, -0.75, d) * (1.0 - smoothstep(-0.35, 0.45, d));
    float wash = d < 0.0 ? exp(d / 5.0) : 0.0;
    float halo = d > 0.0 ? exp(-d / 7.0) : 0.0;

    // light pools a little in the corners, like it does on a real bevel
    float bend = exp(-pow((s - bottom - corner * 0.5) / (corner * 0.8 + 1.0), 2.0));
    float shape = 0.86 + 0.28 * bend;

    float e = energy * shape * melt;
    float h = head * melt;
    float a = line * (0.50 * e + 0.80 * h) + wash * (0.10 * e + 0.18 * h) + halo * spill * (0.10 * e + 0.32 * h);
    vec3 hot = mix(mix(col, tintB.rgb, min(1.0, h * 1.6)), vec3(1.0), 0.45 * h);
    vec3 rgb = hot * a;

    // neutral light while moving
    float m = motion * melt * shape * (line * 0.34 + wash * 0.05) * (1.0 - 0.7 * clamp(e + h, 0.0, 1.0));
    rgb += vec3(0.93, 0.95, 1.0) * m;
    a = clamp(a + m, 0.0, 1.0);

    fragColor = vec4(min(rgb, vec3(a)), a) * qt_Opacity;
}
