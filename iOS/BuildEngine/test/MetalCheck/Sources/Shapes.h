// Shared by the shaders, so it has to be found while they compile.
#pragma once

inline float ripple(float2 place, float time) {
    float distance = length(place);
    return sin(distance * 18 - time * 4) / (1 + distance * 6);
}
