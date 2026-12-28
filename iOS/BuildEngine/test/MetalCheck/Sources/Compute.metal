#include <metal_stdlib>
using namespace metal;

constant int offset [[function_constant(0)]];

kernel void multiply(device const float *first [[buffer(0)]], device const float *second [[buffer(1)]],
                     device float *result [[buffer(2)]], uint index [[thread_position_in_grid]]) {
    result[index] = fma(first[index], second[index], float(offset));
}
