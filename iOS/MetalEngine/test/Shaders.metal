#include <metal_stdlib>
using namespace metal;

struct Corner {
    float4 position [[position]];
    float2 place;
};

vertex Corner corner(uint id [[vertex_id]]) {
    float2 place = float2(id & 1, id >> 1);
    return {float4(place * 2 - 1, 0, 1), place};
}

fragment half4 waves(Corner in [[stage_in]], constant float &time [[buffer(0)]]) {
    float value = sin(in.place.x * 10 + time) * cos(in.place.y * 10 - time);
    return half4(half3(value * 0.5 + 0.5), 1);
}

[[stitchable]] half4 tint(float2 position, half4 color, float amount) {
    return mix(color, half4(1, 0, 0, 1), half(saturate(amount * position.x)));
}

kernel void doubled(device float *values [[buffer(0)]], uint index [[thread_position_in_grid]]) {
    values[index] *= 2;
}
