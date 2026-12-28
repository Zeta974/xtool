#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;
#include "Shapes.h"

/// Colors that move, for SwiftUI's `colorEffect`
[[stitchable]] half4 waves(float2 position, half4 color, float2 size, float time) {
    float2 place = (position - size / 2) / size.y;
    float height = ripple(place, time);
    half3 result = mix(half3(0.0, 0.35, 0.72), half3(0.4, 0.9, 1.0), half(height * 0.5 + 0.5));
    return half4(result, 1) * color.a;
}

/// Bends what's drawn, for SwiftUI's `layerEffect`
[[stitchable]] half4 wobble(float2 position, SwiftUI::Layer layer, float time) {
    return layer.sample(position + float2(0, sin(position.x / 12 + time * 3) * 4));
}
