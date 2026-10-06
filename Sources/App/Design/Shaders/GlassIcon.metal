// Glass icon effects. All are colorEffect / distortionEffect (no layer sampling), so each costs
// one cheap per-pixel function on an icon-sized surface, and only while the view redraws.
// SwiftUI colours are premultiplied; light is always added from the top-left.
#include <metal_stdlib>
using namespace metal;

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

/// Arrival glint: a soft specular band sweeping across the glass along the light's diagonal.
/// pos 0…1 across the icon; fromTrailing flips the direction (sound came from the right).
[[ stitchable ]] half4 glassGlint(float2 position, half4 color, float2 size, float pos, float fromTrailing, float strength) {
    if (color.a < 0.004) return color;
    float2 uv = position / size;
    float x = mix(uv.x, 1.0 - uv.x, fromTrailing) + (uv.y - 0.5) * 0.45;   // tilted toward the top-left light
    float d = (x - (pos * 1.3 - 0.15)) / 0.09;
    float band = exp(-d * d) * strength * sin(clamp(pos, 0.0, 1.0) * M_PI_F);
    half3 add = half3(band) * color.a * (0.55h + 0.45h * dot(color.rgb, half3(0.333h)));
    return half4(min(color.rgb + add, half3(color.a)), color.a);
}

/// Backlight front: while the accent flows in behind the frost, its leading edge glows a little
/// brighter, the way light bleeds at the edge of a frosted pane.
[[ stitchable ]] half4 glassFillFront(float2 position, half4 color, float2 size, float fill, float fromTrailing, float strength, half4 accent) {
    if (color.a < 0.004) return color;
    float x = mix(position.x / size.x, 1.0 - position.x / size.x, fromTrailing);
    float d = (x - fill) / 0.06;
    float glow = exp(-d * d) * strength;
    half3 lit = mix(color.rgb, accent.rgb * color.a, half(glow * 0.35)) + half3(glow * 0.12) * color.a;
    return half4(min(lit, half3(color.a)), color.a);
}

/// Sand-blasted micro texture: the frost you see up close. Denser frost, stronger grain.
/// Only applied at 32 pt and above, where it reads as material rather than noise.
[[ stitchable ]] half4 glassFrostGrain(float2 position, half4 color, float amount) {
    if (color.a < 0.004) return color;
    float n = hash21(floor(position * 2.0)) - 0.5;
    half k = half(n * 0.10 * amount);
    return half4(clamp(color.rgb + k * color.a, half3(0), half3(color.a)), color.a);
}

/// Lens ripple on a level peak: a ring travelling outward from the source displaces what is
/// behind it, like a disturbed lens. Displacement stays under `maxSampleOffset`.
[[ stitchable ]] float2 glassRipple(float2 position, float2 center, float radius, float amplitude, float width) {
    float2 v = position - center;
    float r = length(v);
    if (r < 0.001) return position;
    float d = (r - radius) / width;
    return position - (v / r) * amplitude * exp(-d * d);
}
