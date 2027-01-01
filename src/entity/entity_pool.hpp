#pragma once

#include "core/types.hpp"
#include "math/aabb.hpp"
#include <cstdint>
#include <cstring>

namespace dino {

enum EntityKind : uint8_t {
    ENT_NONE         = 0,
    ENT_WALKER       = 1,
    ENT_FLYER        = 2,
    ENT_SWIMMER      = 3,
    ENT_HEART_PICKUP = 4,
    ENT_BERRY_PICKUP = 5,
    ENT_PLAYER_SHOT  = 6,
    ENT_BOSS_SHOT    = 7,
    ENT_FLOAT_RAFT   = 8, // Rises when flood valve opens
    ENT_CHASER       = 9,
    ENT_VEHICLE      = 10 // Rideable minecart / hover-skiff
};

enum EntityFlags : uint8_t {
    EFLAG_NONE         = 0,
    EFLAG_ON_GROUND    = 1u << 0,
    EFLAG_FACING_L     = 1u << 1,
    EFLAG_SQUASHED     = 1u << 2,
    EFLAG_BOSS_DEPTH   = 1u << 3, // Penetrates water
    EFLAG_BOSS_WAVE    = 1u << 4,
    EFLAG_BOSS_BEAM    = 1u << 5,
    EFLAG_BOSS_BARRIER = 1u << 6, // Stationary lane barrier (telegraphs before active)
    EFLAG_ACTIVE_MECH  = 1u << 7  // Activated vehicle or chaser
};

// Fixed-capacity SoA entity pool (zero heap allocations).
struct EntityPool {
    uint8_t  active[MAX_ENTITIES];
    uint8_t  kind[MAX_ENTITIES];
    uint8_t  flags[MAX_ENTITIES];
    int8_t   gravDir[MAX_ENTITIES];

    float    posX[MAX_ENTITIES];
    float    posY[MAX_ENTITIES];
    float    prevX[MAX_ENTITIES];
    float    prevY[MAX_ENTITIES];
    float    velX[MAX_ENTITIES];
    float    velY[MAX_ENTITIES];
    float    w[MAX_ENTITIES];
    float    h[MAX_ENTITIES];
    float    homeX[MAX_ENTITIES];
    float    homeY[MAX_ENTITIES];
    float    timer[MAX_ENTITIES];

    uint16_t freeNext[MAX_ENTITIES];
    uint16_t denseList[MAX_ENTITIES];
    uint16_t sparsePos[MAX_ENTITIES];
    uint16_t freeHead    = 0;
    uint16_t activeCount = 0;
    uint16_t kindCount[11];

    EntityPool() noexcept { Clear(); }

    void Clear() noexcept {
        std::memset(active, 0, sizeof(active));
        std::memset(kind, 0, sizeof(kind));
        std::memset(flags, 0, sizeof(flags));
        std::memset(kindCount, 0, sizeof(kindCount));
        for (uint16_t i = 0; i < MAX_ENTITIES; ++i) {
            freeNext[i] = static_cast<uint16_t>(i + 1);
            sparsePos[i] = INVALID_ENTITY;
        }
        freeNext[MAX_ENTITIES - 1] = INVALID_ENTITY;
        freeHead = 0;
        activeCount = 0;
    }

    uint16_t Spawn(EntityKind k, float x, float y, float bw, float bh, float vx = 0.0f, float vy = 0.0f, uint8_t flg = 0) noexcept {
        if (freeHead == INVALID_ENTITY) return INVALID_ENTITY;
        uint16_t id = freeHead;
        freeHead = freeNext[id];

        active[id]  = 1;
        kind[id]    = static_cast<uint8_t>(k);
        flags[id]   = flg | ((vx < 0.0f) ? EFLAG_FACING_L : EFLAG_NONE);
        gravDir[id] = 1;
        posX[id]    = x;
        posY[id]    = y;
        prevX[id]   = x;
        prevY[id]   = y;
        velX[id]    = vx;
        velY[id]    = vy;
        w[id]       = bw;
        h[id]       = bh;
        homeX[id]   = x;
        homeY[id]   = y;
        timer[id]   = 0.0f;

        sparsePos[id] = activeCount;
        denseList[activeCount++] = id;
        if (static_cast<uint8_t>(k) < 11u) ++kindCount[static_cast<uint8_t>(k)];
        return id;
    }

    void Despawn(uint16_t id) noexcept {
        if (id >= MAX_ENTITIES || !active[id]) return;
        const uint8_t prevK = kind[id];
        if (prevK < 11u && kindCount[prevK] > 0u) --kindCount[prevK];
        active[id] = 0;
        kind[id]   = ENT_NONE;

        uint16_t pos = sparsePos[id];
        uint16_t lastId = denseList[--activeCount];
        if (pos < activeCount) {
            denseList[pos] = lastId;
            sparsePos[lastId] = pos;
        }
        sparsePos[id] = INVALID_ENTITY;

        freeNext[id] = freeHead;
        freeHead = id;
    }

    inline AABB GetBox(uint16_t id) const noexcept {
        return {posX[id], posY[id], w[id], h[id]};
    }

    inline bool IsEnemy(uint16_t id) const noexcept {
        uint8_t k = kind[id];
        return k == ENT_WALKER || k == ENT_FLYER || k == ENT_SWIMMER;
    }
};

struct ParticlePool {
    float    x[MAX_PARTICLES];
    float    y[MAX_PARTICLES];
    float    vx[MAX_PARTICLES];
    float    vy[MAX_PARTICLES];
    float    life[MAX_PARTICLES];
    float    maxLife[MAX_PARTICLES];
    uint32_t color[MAX_PARTICLES];
    uint8_t  size[MAX_PARTICLES];
    uint8_t  grav[MAX_PARTICLES];
    int      count = 0;

    void Clear() noexcept { count = 0; }

    void Emit(float px, float py, float pvx, float pvy, float dur, uint32_t col, uint8_t sz = 2, uint8_t useGrav = 1) noexcept {
        int idx = (count < MAX_PARTICLES) ? count++ : (MAX_PARTICLES - 1);
        x[idx] = px; y[idx] = py;
        vx[idx] = pvx; vy[idx] = pvy;
        life[idx] = dur; maxLife[idx] = dur;
        color[idx] = col; size[idx] = sz; grav[idx] = useGrav;
    }

    void Update(float dt) noexcept {
        int i = 0;
        while (i < count) {
            life[i] -= dt;
            if (life[i] <= 0.0f) {
                --count;
                if (i < count) {
                    x[i] = x[count]; y[i] = y[count];
                    vx[i] = vx[count]; vy[i] = vy[count];
                    life[i] = life[count]; maxLife[i] = maxLife[count];
                    color[i] = color[count]; size[i] = size[count]; grav[i] = grav[count];
                }
            } else {
                if (grav[i]) vy[i] += 550.0f * dt;
                x[i] += vx[i] * dt;
                y[i] += vy[i] * dt;
                ++i;
            }
        }
    }
};

} // namespace dino
