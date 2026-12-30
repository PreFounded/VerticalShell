#version 440
// Capture overlay dim: darkens the frozen frame everywhere except a rounded cutout (the
// selection). No outlines anywhere: the cutout's edge is just a brightness step, with a soft
// glow in the wallpaper colour bleeding out into the dim. Before a selection exists, the cursor
// gets a faint spotlight and a crosshair made of two hairline gaps in the dim (they stop short
// of the pointer). Output is premultiplied.
// Build (from this dir):
//   /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o dim-N.qsb dim.frag
// then bump N in CaptureOverlay.qml (a running shell caches shaders by URL).

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 sel;         // cutout x, y, w, h (px); w or h < 0.5 = no cutout
    vec4 glow;        // wallpaper colour for the edge glow
    vec2 size;        // px
    vec2 cursor;      // px
    float radius;     // cutout corner radius (px)
    float dim;        // 0..1 darkness outside the cutout
    float guides;     // 0..1 crosshair + spotlight strength
    float glowAmt;    // 0..1 edge glow strength
};

float sdRound(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
    vec2 p = qt_TexCoord0 * size;

    float d = 1.0e4;
    if (sel.z >= 0.5 && sel.w >= 0.5) {
        vec2 half_ = sel.zw * 0.5;
        float r = min(radius, min(half_.x, half_.y));
        d = sdRound(p - (sel.xy + half_), half_, r);
    }
    // 1 outside the cutout, 0 inside, antialiased over one pixel
    float outside = smoothstep(-0.5, 0.5, d);

    float a = dim * outside;

    // cursor guides: spotlight + two hairline gaps that stop short of the pointer
    if (guides > 0.001) {
        vec2 dc = p - cursor;
        float dist = length(dc);
        float spot = exp(-dist * dist / (2.0 * 150.0 * 150.0)) * 0.18;
        float gx = 1.0 - smoothstep(0.0, 1.0, abs(dc.x));
        float gy = 1.0 - smoothstep(0.0, 1.0, abs(dc.y));
        float clear = smoothstep(14.0, 28.0, dist);
        float hair = max(gx, gy) * clear * 0.55;
        a *= 1.0 - guides * max(spot, hair);
    }

    // soft glow outside the cutout edge, in the wallpaper colour (no line: a falloff)
    vec3 col = vec3(0.0);
    float ga = 0.0;
    if (d < 1.0e3 && glowAmt > 0.001) {
        // rises over the first few px, then falls off: a halo, never a hard edge line
        float dd = max(d, 0.0);
        float g = (1.0 - exp(-dd / 4.0)) * exp(-dd / 28.0) * glowAmt * 0.30;
        col = glow.rgb * g;
        ga = g * 0.5;
    }

    float alpha = clamp(a + ga, 0.0, 1.0);
    fragColor = vec4(col, alpha) * qt_Opacity;
}
