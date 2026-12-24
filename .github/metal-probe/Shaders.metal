#include <metal_stdlib>
#include <simd/simd.h>
using namespace metal;
struct VertexOut { float4 position [[position]]; float2 uv; };
vertex VertexOut corner(uint id [[vertex_id]]) {
    VertexOut out; out.uv = float2(id & 1, id >> 1);
    out.position = float4(out.uv * 2 - 1, 0, 1); return out;
}
fragment half4 wave(VertexOut in [[stage_in]], constant float &time [[buffer(0)]]) {
    return half4(half3(sin(in.uv.xyx * 10 + time)), 1);
}
kernel void twice(device float *data [[buffer(0)]], uint i [[thread_position_in_grid]]) { data[i] *= 2; }
[[ stitchable ]] half4 tint(float2 position, half4 color, float amount) { return color * half(amount); }
