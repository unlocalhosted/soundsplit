// The volume thumbwheel's static picture: a slot cut into the panel and the front arc of a cylinder
// (axis horizontal) sunk in it, lit from the one fixed top-left light.
// Rendered once per state into a cached image (VolumeWheelCache), never per frame; the knurled ridges
// roll over it as Core Animation layers, so the light, the shading and the slot never move.
#include <metal_stdlib>
using namespace metal;

static float wheelHash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float wheelRoundRect(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

/// position: points in the frame. slot = (cx, cy, half width, half height) of the opening.
/// shape = (corner radius, gap between the wheel and the slot wall, cylinder radius, pixels per point).
/// tint: the app's accent; glow 0…1 backlights the wheel from inside the wall (and lights the gap);
/// frost 0…1 milks the face and softens the specular; dark 0/1 appearance; flat 1 = disabled.
[[ stitchable ]] half4 volumeWheel(float2 position, half4 color, float4 slot, float4 shape, half4 tint,
                                   float glow, float frost, float dark, float flat) {
    // The one top-left light. On a horizontal-axis cylinder only its vertical part shades the face, and
    // it peaks where the normal meets it — a little above centre.
    const float3 L = normalize(float3(-0.55, -0.45, 0.85));   // y grows down
    const float3 H = normalize(L + float3(0, 0, 1));
    const float2 L2 = normalize(float2(-0.55, -0.70));
    float px = 1.0 / shape.w;
    float radius = shape.x, gap = shape.y, R = shape.z;
    float2 p = position - slot.xy;
    float d = wheelRoundRect(p, slot.zw, radius);

    // Outward normal of the slot outline (for the lips).
    float e = 0.25;
    float2 n2 = normalize(float2(wheelRoundRect(p + float2(e, 0), slot.zw, radius) - wheelRoundRect(p - float2(e, 0), slot.zw, radius),
                                 wheelRoundRect(p + float2(0, e), slot.zw, radius) - wheelRoundRect(p - float2(0, e), slot.zw, radius)) + 1e-5);

    // --- Lips (on the panel, just outside the cut) ---
    // The bottom-right lip faces the light: a hairline highlight. The top-left lip turns away: a faint shade.
    float lipBand = exp(-(d * d) / (0.55 * 0.55)) * step(0.0, d);
    float faceLight = saturate(dot(n2, -L2));      // outline normal pointing down-right faces the light
    float faceAway = saturate(dot(n2, L2));
    float hiA = saturate(lipBand * faceLight * 1.4) * mix(0.95, 0.38, dark) * (1.0 - 0.6 * flat);
    float shA = lipBand * faceAway * mix(0.22, 0.45, dark) * (1.0 - 0.5 * flat);
    float3 lip = float3(1.0) * hiA;                 // premultiplied
    float lipA = hiA + shA * (1.0 - hiA);

    // --- Inside the slot ---
    float inside = smoothstep(px * 0.5, -px * 0.5, d);
    // Cavity: the dark gap between the wheel and the wall; the backlight leaks through it.
    float3 cavity = mix(float3(0.46, 0.47, 0.50), float3(0.04, 0.04, 0.05), dark);
    cavity = mix(cavity, float3(tint.rgb) * mix(0.9, 1.1, dark), glow * 0.75);

    // Wheel face: the visible arc of the cylinder.
    float2 wb = slot.zw - gap;
    float dW = wheelRoundRect(p, wb, max(radius - gap, 0.5));
    float wheel = smoothstep(px * 0.5, -px * 0.5, dW);
    float v = clamp(p.y / R, -0.999, 0.999);
    float nz = sqrt(1.0 - v * v);
    float3 n = float3(0, v, nz);
    float diff = saturate(dot(n, L));
    float spec = pow(saturate(dot(n, H)), mix(70.0, 16.0, frost)) * (1.0 - flat) * mix(0.95, 0.22, frost);

    float3 albedo = mix(float3(0.86, 0.87, 0.89), float3(0.40, 0.41, 0.44), dark);
    albedo = mix(albedo, float3(tint.rgb), glow * 0.55);
    // Frost scatters the light: denser frost, a flatter, milkier face.
    float3 face = albedo * (mix(0.22, 0.45, frost) + mix(0.88, 0.55, frost) * diff);
    face += float3(tint.rgb) * glow * 0.45 * nz * (1.0 - frost);   // backlit from within (not through dense frost)
    face += float3(1.0) * spec * mix(0.85, 0.65, dark);
    // The face curves away into the wall at the top and bottom: it falls into darkness there.
    face *= mix(0.06, 1.0, smoothstep(0.12, 0.92, nz));
    // Its left and right rims (where the wheel meets its axle housing) roll off a touch.
    face *= 1.0 - 0.28 * smoothstep(wb.x - 0.9, wb.x, abs(p.x));
    // Frost grain.
    face += (wheelHash(floor(position * shape.w)) - 0.5) * 0.035 * frost;

    float3 col = mix(cavity, face, wheel);
    // The top-left lips shade the inside: a point is in shadow when stepping toward the light leaves the hole.
    float occl = smoothstep(-0.7, 0.7, wheelRoundRect(p + L2 * 1.7, slot.zw, radius));
    col *= 1.0 - occl * mix(0.62, 0.72, dark);
    // Disabled: no relief and no glow — a flat, dim fill.
    float flatGrey = mix(0.62, 0.30, dark);
    col = mix(col, float3(flatGrey) * mix(0.75, 1.0, wheel), flat * 0.75);

    float3 outRGB = col * inside + lip * (1.0 - inside);
    float outA = inside + lipA * (1.0 - inside);
    return half4(half3(outRGB), half(outA));
}
