#pragma once

#include "core/types.hpp"
#include <cstdint>

namespace dino {

// Fixed-timestep clock accumulator.
struct FixedClock {
    double acc = 0.0;
    double lastTimeSec = 0.0;
    double frameDtSec = 0.0;
    float  smoothedFps = 60.0f;
    bool   initialized = false;

    void Reset(double nowSec) noexcept {
        acc = 0.0;
        lastTimeSec = nowSec;
        frameDtSec = 0.0;
        initialized = true;
    }

    int Advance(double nowSec) noexcept {
        if (!initialized) {
            Reset(nowSec);
            return 0;
        }
        double frame = nowSec - lastTimeSec;
        lastTimeSec = nowSec;
        if (frame < 0.0) frame = 0.0;
        if (frame > 0.25) frame = 0.25; // Clamp stall spikes (window drag / Alt+Tab)
        frameDtSec = frame;
        if (frame > 0.0001) {
            float instFps = static_cast<float>(1.0 / frame);
            if (instFps > 500.0f) instFps = 500.0f;
            smoothedFps = smoothedFps * 0.9f + instFps * 0.1f;
        }
        acc += frame;
        int steps = 0;
        while (acc >= FIXED_DT_D && steps < MAX_STEPS_PER_FRAME) {
            acc -= FIXED_DT_D;
            ++steps;
        }
        if (steps == MAX_STEPS_PER_FRAME && acc >= FIXED_DT_D) {
            acc = 0.0;
        }
        return steps;
    }

    float Alpha() const noexcept {
        float a = static_cast<float>(acc / FIXED_DT_D);
        if (a < 0.0f) return 0.0f;
        if (a > 1.0f) return 1.0f;
        return a;
    }
};

} // namespace dino
