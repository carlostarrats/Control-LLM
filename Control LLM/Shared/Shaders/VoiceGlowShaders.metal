//
//  VoiceGlowShaders.metal
//  Control LLM
//
//  The Siri-style glow around the avatar screen during a voice conversation
//  (VoiceGlow), drawn in one GPU pass. Positions are in points; `size` is the
//  view's. Returns transparent early away from the edge, so most pixels cost
//  almost nothing.
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// MARK: - Noise

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float noise2(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i + float2(1, 0)), u.x),
               mix(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), u.x), u.y);
}

// MARK: - Voice glow around the screen

/// Siri-style edge light: a thin bright rim right at the screen's edge with a
/// soft bloom inward. Colors flow around the edge; the bloom swells in lumps
/// that travel, and grows with `level` (your voice) and `intensity`.
/// Noise is sampled around a circle, so the edge has no seam.
/// The glow's color (rgb) and lump size (a) at an angle around the edge.
/// Noise is sampled around a circle, so there's no seam where the angle wraps.
static float4 siriEdge(float ang, float time) {
    float2 circ = float2(cos(ang), sin(ang));
    float u = fract(ang / 6.2831853 + time * 0.045 + 0.18 * noise2(circ * 1.8 + time * 0.2));
    const float3 pal[5] = { float3(0.74, 0.51, 0.95), float3(0.96, 0.73, 0.92), float3(0.55, 0.62, 1.00),
                            float3(1.00, 0.40, 0.47), float3(1.00, 0.73, 0.44) };
    float s = u * 5.0;
    int i0 = int(floor(s)) % 5;
    float3 col = mix(pal[i0], pal[(i0 + 1) % 5], smoothstep(0.0, 1.0, fract(s)));
    float lump = noise2(circ * 2.2 + float2(time * 0.55, -time * 0.35));
    return float4(col, lump * lump * (3.0 - 2.0 * lump));
}

[[ stitchable ]] half4 siriGlow(float2 position, half4 color, float2 size, float time,
                                float intensity, float level, float cornerRadius) {
    if (intensity <= 0.001) return half4(0);
    float2 h = size * 0.5;
    float2 rel = position - h;
    float2 q = abs(rel) - (h - cornerRadius);
    float sd = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - cornerRadius;
    // Past the curve (only the very corners): treat as on the edge, so the
    // rim hugs whatever the display's real corner is.
    float d = max(-sd, 0.0);                    // distance in from the edge
    float reach = 30.0 + 40.0 * (intensity + level);
    if (d > reach * 3.5) return half4(0);

    // Where along the edge this pixel is: the nearest point on a side, so
    // color and lumps stay the same all the way in (no rays from the center).
    // Near a corner both sides are near, so the two are blended (no seam).
    float gapX = h.x - abs(rel.x), gapY = h.y - abs(rel.y);
    float2 ex = float2(sign(rel.x) * h.x, rel.y);
    float2 ey = float2(rel.x, sign(rel.y) * h.y);
    float4 sx = siriEdge(atan2(ex.y / h.y, ex.x / h.x), time);
    float4 sy = siriEdge(atan2(ey.y / h.y, ey.x / h.x), time);
    float4 e = mix(sx, sy, smoothstep(-40.0, 40.0, gapX - gapY));
    // Soft color: the palette pulled 60% toward its own grey.
    float3 col = mix(e.rgb, float3(dot(e.rgb, float3(0.299, 0.587, 0.114))), 0.6);
    // Lit all the way around, thicker where the lumps pass (Siri's edge is
    // never dark; the lumps only swell it).
    float width = mix(18.0, 34.0, e.a) * (0.7 + 0.3 * intensity + 0.8 * level);

    float rim = exp(-d / 2.5);
    float inner = exp(-d / (width * 0.35));
    float bloom = exp(-d / width);
    float a = (rim * 0.8 + inner * 0.7 + bloom * 0.5) * intensity * 0.23;   // softened at Carlos's request (0.82 → 0.41 → 0.33 → 0.23)
    // Colored light added over the screen, with only a touch of white at the rim.
    float3 rgb = col * a + float3(1.0) * rim * 0.034 * intensity;
    // A faint per-pixel grain (about one step of 8-bit color) so the soft
    // falloff doesn't show as bands.
    float grain = (hash21(position + fract(time) * 61.0) - 0.5) / 255.0 * 1.5;
    rgb = max(rgb + grain, 0.0);
    a = clamp(a + grain, 0.0, 1.0);
    return half4(half3(min(rgb, float3(a))), half(a));
}
