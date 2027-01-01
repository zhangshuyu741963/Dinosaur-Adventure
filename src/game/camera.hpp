#pragma once

#include "core/types.hpp"
#include "math/vec2.hpp"
#include "math/math_util.hpp"
#include "world/tilemap.hpp"

namespace dino {

struct Camera {
    Vec2  pos          = {0.0f, 0.0f};
    Vec2  prevPos      = {0.0f, 0.0f};
    float deadX        = 220.0f;
    float deadY        = 114.0f;
    float deadW        = 40.0f;
    float deadH        = 42.0f;
    int   viewW        = LOGIC_W;
    int   viewH        = LOGIC_H;
    float showcaseBias = 0.0f;
    float gravBiasY    = 0.0f;

    void SetViewport(int vw, int vh) noexcept {
        viewW = Clamp(vw, LOGIC_W, MAX_VIEW_W);
        viewH = Clamp(vh, LOGIC_H, MAX_VIEW_H);
        deadX = (static_cast<float>(viewW) - deadW) * 0.5f;
        deadY = (static_cast<float>(viewH) - deadH) * 0.5f;
    }

    void SnapTo(Vec2 targetCenter, const TileMap& map, int8_t gravDir = 1) noexcept {
        gravBiasY = (gravDir < 0) ? -48.0f : 12.0f;
        pos.x = targetCenter.x - static_cast<float>(viewW) * 0.5f;
        pos.y = (targetCenter.y + gravBiasY) - static_cast<float>(viewH) * 0.5f;
        ClampToBounds(map);
        prevPos = pos;
        showcaseBias = 0.0f;
    }

    void Update(Vec2 targetCenter, int8_t facing, bool inShowcase, const TileMap& map, float dt, int8_t gravDir = 1) noexcept {
        prevPos = pos;

        // Smooth directional lookahead (exceeds half-deadzone by 16px normal / 32px showcase) without turnaround snap.
        float wantBias = inShowcase ? (static_cast<float>(facing) * 52.0f) : (static_cast<float>(facing) * 36.0f);
        showcaseBias += (wantBias - showcaseBias) * MinVal(1.0f, dt * 4.0f);

        // Gravity-aware vertical lookahead: immediately pans upward to reveal ceilings when AntiGrav flips inverted.
        float wantBiasY = (gravDir < 0) ? -48.0f : 12.0f;
        float biasRateY = (gravDir < 0) ? 8.0f : 7.0f;
        gravBiasY += (wantBiasY - gravBiasY) * MinVal(1.0f, dt * biasRateY);

        float focusX = targetCenter.x + showcaseBias;
        float focusY = targetCenter.y + gravBiasY;

        float leftEdge  = pos.x + deadX;
        float rightEdge = pos.x + deadX + deadW;
        float topEdge   = pos.y + deadY;
        float botEdge   = pos.y + deadY + deadH;

        float desiredX = pos.x;
        float desiredY = pos.y;

        if (focusX < leftEdge)       desiredX = focusX - deadX;
        else if (focusX > rightEdge) desiredX = focusX - (deadX + deadW);

        if (focusY < topEdge)        desiredY = focusY - deadY;
        else if (focusY > botEdge)   desiredY = focusY - (deadY + deadH);

        float sx = MinVal(1.0f, dt * 13.0f);
        float sy = MinVal(1.0f, dt * ((gravDir < 0) ? 15.0f : 12.0f));
        pos.x += (desiredX - pos.x) * sx;
        pos.y += (desiredY - pos.y) * sy;

        ClampToBounds(map);
    }

    void ClampToBounds(const TileMap& map) noexcept {
        float mapW = static_cast<float>(map.width * TILE_SIZE);
        float mapH = static_cast<float>(map.height * TILE_SIZE);
        float vw   = static_cast<float>(viewW);
        float vh   = static_cast<float>(viewH);
        if (mapW >= vw) {
            pos.x = Clamp(pos.x, 0.0f, mapW - vw);
        } else {
            pos.x = (mapW - vw) * 0.5f;
        }
        if (mapH >= vh) {
            pos.y = Clamp(pos.y, 0.0f, mapH - vh);
        } else {
            pos.y = (mapH - vh) * 0.5f;
        }
    }

    Vec2 Interpolated(float alpha) const noexcept {
        return LerpVec2(prevPos, pos, alpha);
    }
};

} // namespace dino
