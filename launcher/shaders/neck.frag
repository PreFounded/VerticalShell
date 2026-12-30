#version 440
// Fluid liquid-droplet detachment bridge between the top notch and the descending launcher pill.
// Uses a tight, graceful SDF smooth-union (smin) with a subtle WallPalette meniscus sheen.
// Build:
//   /usr/lib/qt6/bin/qsb --glsl "100 es,120,150,330" --hlsl 50 --msl 12 -o neck-2.qsb neck.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;
    vec4 notchRect;
    vec4 pillRect;
    vec4 glowColor;
    float notchRadius;
    float pillRadius;
    float blendK;
    float glowAmt;
};

float sdRoundBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

float smin(float a, float b, float k) {
    float kk = max(k, 0.0001);
    float h = max(kk - abs(a - b), 0.0) / kk;
    return min(a, b) - h * h * kk * 0.25;
}

void main() {
    if (blendK <= 0.25) {
        fragColor = vec4(0.0);
        return;
    }

    vec2 p = qt_TexCoord0 * size;

    // Slight vertical trim on top of notchRect so bridge only forms below the top bezel
    vec2 nHalf = max(notchRect.zw * 0.5, vec2(1.0));
    float nRad = clamp(notchRadius, 0.0, min(nHalf.x, nHalf.y));
    float dNotch = sdRoundBox(p - (notchRect.xy + nHalf), nHalf, nRad);

    vec2 pHalf = max(pillRect.zw * 0.5, vec2(1.0));
    float pRad = clamp(pillRadius, 0.0, min(pHalf.x, pHalf.y));
    float dPill = sdRoundBox(p - (pillRect.xy + pHalf), pHalf, pRad);

    // Tight, graceful droplet neck: kEff directly controlled by blendK (0..44px)
    float d = smin(dNotch, dPill, blendK);
    float dUnion = min(dNotch, dPill);

    // Only draw the liquid meniscus/bridge (avoid covering pill interior content)
    float fillA = 1.0 - smoothstep(-0.6, 0.6, d);
    float outsidePill = smoothstep(-2.0, -0.3, dPill);
    float outsideNotch = smoothstep(-2.0, -0.3, dNotch);
    float bridgeMask = outsidePill * outsideNotch;

    // Only keep pixels where smin actually pulled the two shapes together
    float pull = clamp((dUnion - d) / max(blendK * 0.22, 1.0), 0.0, 1.0);
    float neckA = fillA * bridgeMask * smoothstep(0.01, 0.12, pull);

    // Subtle wallpaper-tinted meniscus rim sheen along the stretched bridge
    float rim = exp(-abs(d) * 1.1) * smoothstep(0.08, 0.55, pull) * clamp(glowAmt, 0.0, 1.0);
    float sheen = rim * 0.28 * bridgeMask;

    vec3 col = glowColor.rgb * sheen;
    float alpha = clamp(neckA + sheen * 0.45, 0.0, 1.0);
    fragColor = vec4(col, alpha) * qt_Opacity;
}
