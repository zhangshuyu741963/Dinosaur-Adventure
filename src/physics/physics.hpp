#pragma once

#include "core/types.hpp"
#include "core/input.hpp"
#include "math/vec2.hpp"
#include "math/aabb.hpp"
#include "ability/ability.hpp"
#include "world/tilemap.hpp"
#include "entity/entity_pool.hpp"

namespace dino {

namespace PhysConst {
    constexpr float GRAV_RISE        = 1000.0f;
    constexpr float GRAV_FALL        = 1400.0f;
    constexpr float MAX_FALL_SPEED   = 440.0f;
    constexpr float JUMP_CUT_MULT    = 0.40f;
    constexpr float COYOTE_TIME      = 0.08f;
    constexpr float JUMP_BUFFER_TIME = 0.12f;
    constexpr float GROUND_ACCEL     = 700.0f;
    constexpr float AIR_ACCEL        = 560.0f;
    constexpr float GROUND_FRICTION  = 1200.0f;
    constexpr float AIR_DRAG         = 240.0f;
    constexpr float WATER_THRUST_UP  = 1200.0f;
    constexpr float WATER_BOOST_UP   = 1650.0f;
    constexpr float WATER_DRAG_TICK  = 0.85f;
    constexpr float FLIP_COOLDOWN      = 0.25f;
    constexpr float WEAPON_COOLDOWN    = 1.00f;
    constexpr float ROLE_SWAP_COOLDOWN = 1.50f;
    constexpr float INVULN_TIME      = 1.50f;
    constexpr float SUFFOCATE_PERIOD = 2.00f;
    constexpr float STOMP_BOUNCE_1   = 280.0f;
    constexpr float STOMP_BOUNCE_2   = 360.0f;
    constexpr float STOMP_TOLERANCE  = 4.0f;
    constexpr float PLAYER_W         = 12.0f;
    constexpr float PLAYER_H         = 14.0f;
}

struct PlayerState {
    Vec2   pos               = {32.0f, 160.0f};
    Vec2   prevPos           = {32.0f, 160.0f};
    Vec2   vel               = {0.0f, 0.0f};
    float  w                 = PhysConst::PLAYER_W;
    float  h                 = PhysConst::PLAYER_H;

    int8_t gravDir           = 1; // +1 down, -1 inverted
    int8_t facing            = 1; // +1 right, -1 left

    bool   onGround          = false;
    bool   inWater           = false;
    bool   wasInWater        = false;
    bool   waterBoosting     = false;
    bool   onFlipPad         = false;
    bool   airFlipReady      = true;
    bool   jumpCutApplied    = false;
    bool   headBonkLatched   = false;
    bool   alive             = true;

    bool   hasWeapon         = false;
    float  weaponCooldown    = 0.0f;
    float  cooldownWarnTimer = 0.0f;

    float  coyoteTimer       = 0.0f;
    float  jumpBufferTimer   = 0.0f;
    float  flipCooldown      = 0.0f;
    float  invulnTimer       = 0.0f;
    float  breath            = 60.0f;
    float  suffocateTimer    = 0.0f;
    float  speedBoostTimer   = 0.0f;

    int    hp                = 3;
    int    maxHp             = 3;
    int    stompCombo        = 0;

    uint16_t walkPhase       = 0;
    uint16_t tailPhase       = 0;
    uint8_t  tailExcite      = 0;

    inline AABB Box() const noexcept { return {pos.x, pos.y, w, h}; }

    void ResetAt(float px, float py, int8_t gDir, const RoleDef& role, bool keepWeapon = false) noexcept {
        pos = {px, py};
        prevPos = pos;
        vel = {0.0f, 0.0f};
        w = PhysConst::PLAYER_W;
        h = PhysConst::PLAYER_H;
        gravDir = gDir;
        facing = 1;
        onGround = false;
        inWater = false;
        wasInWater = false;
        waterBoosting = false;
        onFlipPad = false;
        airFlipReady = true;
        jumpCutApplied = false;
        headBonkLatched = false;
        alive = true;
        if (!keepWeapon) hasWeapon = false;
        weaponCooldown = 0.0f;
        cooldownWarnTimer = 0.0f;
        coyoteTimer = 0.0f;
        jumpBufferTimer = 0.0f;
        flipCooldown = 0.0f;
        invulnTimer = 0.0f;
        breath = (role.breathMax > 0.0f) ? role.breathMax : 60.0f;
        suffocateTimer = 0.0f;
        speedBoostTimer = 0.0f;
        hp = 3;
        maxHp = 3;
        stompCombo = 0;
        walkPhase = 0;
        tailPhase = 0;
        tailExcite = 0;
    }
};

struct StepEvents {
    bool didJump              = false;
    bool didLand              = false;
    bool didFlip              = false;
    bool didEnterWater        = false;
    bool didExitWater         = false;
    bool hitWaterReset        = false; // Non-diver entered water
    bool didRefillBubble      = false;
    bool didSuffocateDmg      = false;
    bool hitLethalSpike       = false;
    bool fellOutOfWorld       = false;
    bool didShoot             = false;
    bool didShootCooldownWarn = false;
    bool didBonkTile          = false;
    int  bonkTileX            = -1;
    int  bonkTileY            = -1;
    bool didTouchCeilSw       = false;
    int  ceilSwX              = -1;
    int  ceilSwY              = -1;
    bool didStepDelayPad      = false;
    int  delayPadX            = -1;
    int  delayPadY            = -1;
};

struct PlayerStepResult {
    PlayerState state;
    StepEvents  events;
};

struct MoveResult {
    Vec2 pos;
    Vec2 vel;
    bool hitX        = false;
    bool onGround    = false;
    bool hitHead     = false;
    bool hitSpikeTip = false; // Hit pointed face of TILE_SPIKE_DOWN from below or TILE_SPIKE_UP from above
    int  headTileX   = -1;
    int  headTileY   = -1;
};

MoveResult MoveAndCollide(
    Vec2 pos,
    Vec2 vel,
    float w,
    float h,
    Vec2 delta,
    int8_t gravDir,
    uint32_t actorAbil,
    const TileMap& map
) noexcept;

PlayerStepResult StepPlayerPhysics(
    const PlayerState& in,
    const InputState& input,
    const RoleDef& role,
    const TileMap& map,
    float dt
) noexcept;

struct ProjectileHit {
    int tx = -1;
    int ty = -1;
};

int StepEntitiesPhysics(
    EntityPool& pool,
    const TileMap& map,
    float dt,
    ProjectileHit* outHits = nullptr,
    int maxHits = 0,
    const PlayerState* target = nullptr
) noexcept;

inline void StepEnemiesPhysics(EntityPool& pool, const TileMap& map, float dt) noexcept {
    StepEntitiesPhysics(pool, map, dt, nullptr, 0);
}

bool IsStompContact(
    const PlayerState& player,
    const AABB& enemyBox,
    const RoleDef& role,
    const TileMap& map
) noexcept;

enum RoleSwapDenyReason : uint8_t {
    SWAP_OK = 0,
    SWAP_DENY_SAME_ROLE,
    SWAP_DENY_COOLDOWN,
    SWAP_DENY_MIDAIR,
    SWAP_DENY_IN_WATER,
    SWAP_DENY_INVERTED_GRAV
};

RoleSwapDenyReason EvaluateRoleSwap(
    const PlayerState& player,
    const TileMap& map,
    int curRoleIdx,
    int targetRoleIdx,
    float swapCooldownSec
) noexcept;

// Requires goal entry from the upper surface of (tx, ty+1) so an inverted player underneath cannot trigger it.
inline bool CanTriggerGoalTile(
    const PlayerState& player,
    uint32_t roleAbil,
    const TileMap& map,
    int tx,
    int ty
) noexcept {
    const float platTopY = static_cast<float>((ty + 1) * TILE_SIZE);
    const float pCx = player.pos.x + player.w * 0.5f;
    const float pCy = player.pos.y + player.h * 0.5f;
    const bool hasPlatBelow = map.IsOneWay(tx, ty + 1) || map.IsSolidFor(tx, ty + 1, roleAbil, 1);
    const bool onUpperSide = (player.pos.y + player.h <= platTopY + 1.0f) &&
                             (pCy >= static_cast<float>(ty * TILE_SIZE) - 12.0f) && (pCy <= platTopY - 2.0f) &&
                             (pCx >= static_cast<float>(tx * TILE_SIZE) + 1.0f) && (pCx <= static_cast<float>((tx + 1) * TILE_SIZE) - 1.0f);
    const bool underPlatBlocked = hasPlatBelow &&
                                  ((player.pos.y >= platTopY - 1.0f) ||
                                   (player.gravDir < 0 && player.prevPos.y >= platTopY - 1.0f));
    return onUpperSide && !underPlatBlocked;
}

} // namespace dino
