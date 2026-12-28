//
//  ChatTextShaders.metal
//  Control LLM
//
//  Effects on the chat page text (see ChatEffects.swift).
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Bends the text around a touch: pixels near the finger are drawn from a
/// little closer to it (a slight swell) with a gentle sideways ripple. Fades
/// out with distance. Offsets stay under 16pt (the Swift side's maxSampleOffset).
[[ stitchable ]] float2 controlBend(float2 position, float2 touch, float strength, float radius) {
    if (strength <= 0.0) return position;
    float2 d = position - touch;
    float f = exp(-dot(d, d) / (radius * radius)) * strength;
    float2 source = position - d * 0.10 * f;
    source.x += sin(d.y * 0.09) * 5.0 * f;
    return source;
}

/// Drags pixels along the direction of travel: a short red/blue split and a
/// fading trail behind the text. Everything scales smoothly with amount (no
/// stepped pixel sizes, which read as stutter). direction is +1 when
/// the text moves up (trail below it) and -1 when it moves down.
/// Reaches 110pt vertically and 8pt sideways (the Swift side's maxSampleOffset).
[[ stitchable ]] half4 controlSmear(float2 position, SwiftUI::Layer layer, float amount, float direction) {
    float a = clamp(amount, 0.0, 1.0);
    if (a <= 0.0) return layer.sample(position);
    float2 p = position;

    float split = a * 3.5;
    half4 base = layer.sample(p);
    half4 right = layer.sample(p + float2(split, 0.0));
    half4 left = layer.sample(p - float2(split, 0.0));
    half4 color = half4(right.r, base.g, left.b, max(base.a, max(right.a, left.a)));

    half4 trail = half4(0.0);
    const int steps = 28;
    float length = a * 100.0;
    for (int i = 1; i <= steps; i++) {
        float t = float(i) / float(steps);
        half4 s = layer.sample(p - float2(0.0, direction * length * t));
        trail = max(trail, s * half(pow(1.0 - t, 1.5) * 0.85));
    }
    return max(color, trail);
}
