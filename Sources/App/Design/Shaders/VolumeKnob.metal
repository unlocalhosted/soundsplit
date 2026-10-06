// The volume knob's lit body: a raised frosted-glass cylinder seen from slightly above-left.
// Rendered once per state into a cached image (VolumeKnobCache), never per frame; the pointer and
// grip ridges turn on top of it as a layer transform, so the light and shadow never rotate.
#include <metal_stdlib>
using namespace metal;

static float knobHash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

/// position: points in the frame. wall = (cx, cy, r) of the cylinder's footprint; cap = (cx, cy, r)
/// of its top face (up-left of the footprint: the side wall shows as a ring, thick at the bottom-right).
/// tint: the app's accent (premultiplied); glow 0…1 backlights the cap from within; frost 0…1 milks it;
/// dark 0/1 appearance; flat 1 = disabled (no specular, no lift); scale = pixels per point.
[[ stitchable ]] half4 volumeKnob(float2 position, half4 color, float3 wall, float3 cap, half4 tint,
                                  float glow, float frost, float dark, float flat, float scale) {
    const float3 L = normalize(float3(-0.55, -0.70, 0.75));   // top-left light (y grows down)
    const float3 V = float3(0, 0, 1);
    const float3 H = normalize(L + V);
    float aa = 1.0 / (wall.z * scale);

    float2 pw = (position - wall.xy) / wall.z;
    float dw = length(pw);
    float wallMask = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, dw);
    if (wallMask <= 0.0) return half4(0);

    float2 pc = (position - cap.xy) / cap.z;
    float dc = length(pc);
    float capMask = 1.0 - smoothstep(1.0 - aa * wall.z / cap.z, 1.0 + aa * wall.z / cap.z, dc);

    // Frosted glass albedo: bright milky in light, smoky in dark; muted / disabled pull it greyer.
    float3 albedo = mix(float3(0.90, 0.91, 0.93), float3(0.44, 0.45, 0.50), dark);
    albedo = mix(albedo, float3(tint.rgb) / max(float(tint.a), 0.001), 0.22 * glow);
    float grain = (knobHash(floor(position * scale)) - 0.5) * 0.035 * (0.4 + frost);

    // Side wall: a vertical cylinder; normal points outward and slightly up.
    float2 dirW = dw > 0.0001 ? pw / dw : float2(0, 1);
    float3 nW = normalize(float3(dirW * 1.0, 0.30));
    float lamW = max(dot(nW, L), 0.0);
    float3 wallCol = albedo * (0.58 + 0.50 * lamW) * mix(0.93, 0.80, dark);
    wallCol *= 1.0 - 0.20 * smoothstep(0.86, 1.0, dw);            // occlusion toward the footing
    wallCol += float3(pow(max(dot(nW, H), 0.0), 18.0)) * 0.22 * (1.0 - flat);

    // Cap: a soft dome with a chamfer at the rim.
    float slope = mix(0.38, 2.4, smoothstep(0.80, 1.0, dc));
    float3 nC = normalize(float3(pc * slope, 1.0));
    float lamC = max(dot(nC, L), 0.0);
    float spec = pow(max(dot(nC, H), 0.0), mix(60.0, 24.0, frost)) * mix(0.85, 0.35, frost);
    float bevel = smoothstep(0.80, 0.93, dc) * (1.0 - smoothstep(0.95, 1.0, dc));
    float rimLight = bevel * pow(max(dot(normalize(float3(pc, 0.15)), L), 0.0), 3.0) * 0.75;
    float3 capCol = albedo * (0.50 + 0.52 * lamC) + grain;
    // Backlight: the accent glows up through the frost, strongest at the centre.
    capCol += float3(tint.rgb) * glow * 0.45 * (1.0 - 0.55 * dc * dc);
    capCol += float3(spec + rimLight) * (1.0 - flat);
    // A dark hairline where the chamfer meets the wall, heavier at the bottom-right.
    float seam = smoothstep(0.90, 1.0, dc) * (0.25 + 0.35 * max(dot(pc, normalize(float2(0.7, 0.7))), 0.0));
    capCol *= 1.0 - seam * 0.55;

    if (flat > 0.5) {   // disabled: no relief, low contrast
        float g = dot(capCol, float3(0.333));
        capCol = mix(capCol, float3(g), 0.6);
        wallCol = mix(wallCol, float3(g * 0.9), 0.6);
    }

    float3 rgb = mix(wallCol, capCol, capMask);
    float alpha = wallMask;
    return half4(half3(clamp(rgb, 0.0, 1.0) * alpha), half(alpha));
}
