#pragma once

#include <cstdint>
#include "math/vec2.hpp"

namespace dino {

template <typename T>
constexpr inline T Clamp(T v, T lo, T hi) noexcept {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

template <typename T>
constexpr inline T MinVal(T a, T b) noexcept {
    return (a < b) ? a : b;
}

template <typename T>
constexpr inline T MaxVal(T a, T b) noexcept {
    return (a > b) ? a : b;
}

constexpr inline float AbsF(float v) noexcept {
    return (v < 0.0f) ? -v : v;
}

constexpr inline float Lerp(float a, float b, float t) noexcept {
    return a + (b - a) * t;
}

constexpr inline Vec2 LerpVec2(Vec2 a, Vec2 b, float t) noexcept {
    return {Lerp(a.x, b.x, t), Lerp(a.y, b.y, t)};
}

// Fast floor to int (handles negatives properly, no std::floor call overhead)
constexpr inline int FastFloor(float x) noexcept {
    int i = static_cast<int>(x);
    return (x < static_cast<float>(i)) ? (i - 1) : i;
}

// 64-entry fixed-point sine LUT in [-127, 127] (64 bytes total!).
// Used for O(1) dinosaur tail wagging, water ripples, floating gems, and flying enemies
// with ZERO transcendental math calls per frame.
constexpr int8_t kSin64[64] = {
      0,  12,  25,  37,  49,  60,  71,  81,
     90,  98, 106, 112, 117, 122, 125, 126,
    127, 126, 125, 122, 117, 112, 106,  98,
     90,  81,  71,  60,  49,  37,  25,  12,
      0, -12, -25, -37, -49, -60, -71, -81,
    -90, -98,-106,-112,-117,-122,-125,-126,
   -127,-126,-125,-122,-117,-112,-106, -98,
    -90, -81, -71, -60, -49, -37, -25, -12
};

constexpr inline int8_t FastSin64(uint32_t phase) noexcept {
    return kSin64[phase & 63u];
}

constexpr inline int8_t FastCos64(uint32_t phase) noexcept {
    return kSin64[(phase + 16u) & 63u];
}

} // namespace dino
