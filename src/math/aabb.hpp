#pragma once

#include "math/vec2.hpp"

namespace dino {

struct AABB {
    float x = 0.0f;
    float y = 0.0f;
    float w = 0.0f;
    float h = 0.0f;

    constexpr AABB() noexcept = default;
    constexpr AABB(float px, float py, float pw, float ph) noexcept : x(px), y(py), w(pw), h(ph) {}

    constexpr float Left() const noexcept    { return x; }
    constexpr float Right() const noexcept   { return x + w; }
    constexpr float Top() const noexcept     { return y; }
    constexpr float Bottom() const noexcept  { return y + h; }
    constexpr float CenterX() const noexcept { return x + w * 0.5f; }
    constexpr float CenterY() const noexcept { return y + h * 0.5f; }

    constexpr bool Overlaps(const AABB& o) const noexcept {
        return Left() < o.Right() && Right() > o.Left() &&
               Top() < o.Bottom() && Bottom() > o.Top();
    }
};

} // namespace dino
