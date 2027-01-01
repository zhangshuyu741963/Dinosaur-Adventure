#pragma once

#include "core/types.hpp"
#include "core/input.hpp"
#include <cstdint>
#include <cstring>

namespace dino {

// Fixed-size deterministic input replay buffer (7200 ticks @ 60 Hz).
// Packs action bits [0..9] and (directRolePick + 1) in bits [12..13].
struct ReplayRecord {
    uint32_t seed       = 1337u;
    uint8_t  startRole  = 0;
    uint8_t  levelIdx   = 0;
    uint16_t tickCount  = 0;
    uint16_t frames[MAX_REPLAY_TICKS];

    void Reset(uint32_t s, uint8_t role, uint8_t lv) noexcept {
        seed = s;
        startRole = role;
        levelIdx = lv;
        tickCount = 0;
    }

    inline void RecordTick(uint16_t heldMask, int8_t directRolePick = -1) noexcept {
        if (tickCount < MAX_REPLAY_TICKS) {
            uint16_t packed = static_cast<uint16_t>(heldMask & 0x0FFFu);
            uint16_t rCode  = (directRolePick >= 0 && directRolePick < 3)
                ? static_cast<uint16_t>(directRolePick + 1) : 0u;
            packed |= static_cast<uint16_t>(rCode << 12);
            frames[tickCount++] = packed;
        }
    }

    inline bool ReadTick(uint16_t tick, uint16_t& outHeld, int8_t& outDirectRole) const noexcept {
        if (tick >= tickCount) return false;
        uint16_t packed = frames[tick];
        outHeld = static_cast<uint16_t>(packed & 0x0FFFu);
        uint16_t rCode = static_cast<uint16_t>((packed >> 12) & 0x3u);
        outDirectRole = (rCode > 0) ? static_cast<int8_t>(rCode - 1) : -1;
        return true;
    }
};

} // namespace dino
