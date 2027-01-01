#pragma once

#include <cstdint>

namespace dino {

// Ability bitmask defining each role's capabilities.
enum Ability : uint32_t {
    kRun      = 1u << 0,
    kJump     = 1u << 1,
    kSwim     = 1u << 2,
    kFlipGrav = 1u << 3,
    kStomp    = 1u << 4,
    kCarry    = 1u << 5  // Break masonry bricks on head-bonk
};

struct RoleDef {
    const char* name;
    const char* displayName;
    const char* subtitle;
    uint32_t    abil;
    float       walkSpeed;
    float       runSpeed;
    float       waterSpeed;
    float       waterBoostSpeed;
    float       jumpSpeed;
    float       gravScale;
    float       breathMax;
    uint8_t     styleId;
};

constexpr RoleDef kRoles[3] = {
    {
        "classic", "REX-CLASSIC", "RUN + HIGH JUMP + BONK",
        kRun | kJump | kStomp | kCarry,
        100.0f, 190.0f, 75.0f, 75.0f, 360.0f, 1.00f, 0.0f, 0
    },
    {
        "diver", "AQUA-DIVER", "SWIM + HYDRO-BOOST + 60S O2",
        kRun | kJump | kSwim | kStomp,
        90.0f, 152.0f, 80.0f, 148.0f, 310.0f, 0.25f, 60.0f, 1
    },
    {
        "antiGrav", "ASTRO-GRAV", "ANYTIME FLIP + SPIKE WALK",
        kRun | kJump | kFlipGrav | kStomp,
        95.0f, 160.0f, 75.0f, 75.0f, 345.0f, 1.00f, 0.0f, 2
    }
};

constexpr inline bool HasAbility(const RoleDef& r, uint32_t mask) noexcept {
    return (r.abil & mask) == mask;
}

} // namespace dino
