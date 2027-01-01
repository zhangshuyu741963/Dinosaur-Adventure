#pragma once

#include <cmath>

namespace dino {

struct Vec2 {
    float x = 0.0f;
    float y = 0.0f;

    constexpr Vec2() noexcept = default;
    constexpr Vec2(float px, float py) noexcept : x(px), y(py) {}

    constexpr Vec2 operator+(const Vec2& o) const noexcept { return {x + o.x, y + o.y}; }
    constexpr Vec2 operator-(const Vec2& o) const noexcept { return {x - o.x, y - o.y}; }
    constexpr Vec2 operator*(float s) const noexcept       { return {x * s, y * s}; }

    inline Vec2& operator+=(const Vec2& o) noexcept { x += o.x; y += o.y; return *this; }
    inline Vec2& operator-=(const Vec2& o) noexcept { x -= o.x; y -= o.y; return *this; }
};

} // namespace dino
