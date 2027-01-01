#include "boss/boss_ai.hpp"
#include "boss/boss_net_weights_data.hpp"
#include "math/math_util.hpp"
#include <cmath>
#include <cstring>
#if defined(_M_X64) || defined(_M_AMD64) || defined(__SSE2__)
#include <emmintrin.h>
#define DINO_BOSS_SSE2 1
#else
#define DINO_BOSS_SSE2 0
#endif

namespace dino {

// Legacy Markov Boss baseline weights.
const BossAiWeights kLegacyBossWeights = {
    // baseScore[8]: SHOCK, ANTI_AIR, DEPTH, CEIL, DASH, METEOR, SUMMON, LOCKDOWN
    { 0.85f, 0.88f, 1.25f, 1.48f, 0.85f, 0.85f, 1.22f, 1.05f },
    2.15f, // waterCounterBoost
    3.35f, // ceilCounterBoost
    1.00f, // approachBoost
    1.00f, // retreatBoost
    2.65f, // repeatPenalty
    1.50f, // entropyReg
    1.05f, // jitterAmp
    0.50f, // telegraphSec
    0.96f, // recoverBaseSec
    0.68f  // idleBaseSec
};

// Hybrid Boss cadence and short-window anti-repeat weights.
const BossAiWeights kTunedBossWeights = {
    // baseScore[8]: SHOCK, ANTI_AIR, DEPTH, CEIL, DASH, METEOR, SUMMON, LOCKDOWN
    { 0.85f, 1.05f, 1.20f, 1.35f, 0.88f, 0.95f, 1.10f, 1.15f },
    2.15f, // waterCounterBoost
    3.35f, // ceilCounterBoost
    1.00f, // approachBoost
    1.00f, // retreatBoost
    2.85f, // repeatPenalty
    0.18f, // entropyReg
    0.45f, // jitterAmp
    0.42f, // telegraphSec
    0.78f, // recoverBaseSec
    0.48f  // idleBaseSec
};

namespace {

constexpr float kIntentWeights[4][6] = {
    //  dDist   vyG    wall   edge   water  behind
    { -2.4f,  0.1f, -0.3f,  0.1f, -0.2f, -0.4f }, // INTENT_APPROACH
    { +2.5f,  0.1f, +0.9f, -0.1f,  0.0f, -0.5f }, // INTENT_RETREAT
    { -0.2f, -2.6f,  0.2f, +1.1f, -0.8f,  0.2f }, // INTENT_PREPARE_JUMP
    { -0.3f, -0.2f, -0.4f, +0.4f, +1.3f, +2.3f }  // INTENT_FLANK
};

constexpr float kIntentBias[4] = {0.25f, 0.0f, 0.15f, 0.05f};

constexpr float kCos16Deg = 0.9612617f;
constexpr float kSin16Deg = 0.2756374f;
constexpr float kComboShortTelegraphSec = 0.22f;

inline float HardSigmoid(float x) noexcept {
    return Clamp(x * 0.25f + 0.5f, 0.0f, 1.0f);
}

inline float HardTanh(float x) noexcept {
    return Clamp(x, -1.0f, 1.0f);
}

inline float ReLU(float x) noexcept {
    return (x > 0.0f) ? x : 0.0f;
}

int CountArenaMinions(const EntityPool& entities, const uint8_t* entityOwners, uint8_t selfOwnerId) noexcept {
    int n = 0;
    for (uint16_t i = 0; i < entities.activeCount; ++i) {
        uint16_t id = entities.denseList[i];
        if (!entities.IsEnemy(id) || (entities.flags[id] & EFLAG_SQUASHED)) continue;
        if (entityOwners && entityOwners[id] != selfOwnerId) continue;
        ++n;
    }
    return n;
}

inline bool IsThreatEntity(
    const EntityPool& entities,
    uint16_t id,
    const uint8_t* entityOwners,
    uint8_t selfOwnerId
) noexcept {
    uint8_t k = entities.kind[id];
    if (entities.flags[id] & EFLAG_SQUASHED) return false;
    if (!entityOwners) {
        return (k == ENT_PLAYER_SHOT);
    }
    if (entityOwners[id] == selfOwnerId) return false;
    return (k == ENT_BOSS_SHOT || k == ENT_PLAYER_SHOT || entities.IsEnemy(id));
}

// Mirrored post-gravity-flip landing intercept for kFlipGrav targets.
Vec2 ComputeMirroredFlipTarget(
    const BossState& boss,
    const PlayerState& target,
    float leadSec,
    int8_t& outMirrorGrav
) noexcept {
    float tCx = target.pos.x + target.w * 0.5f;
    float arenaMinX = boss.arenaLeftX + 18.0f;
    float arenaMaxX = boss.arenaRightX + boss.w - 18.0f;
    float predX = Clamp(tCx + target.vel.x * leadSec * 0.85f, arenaMinX, arenaMaxX);
    if (target.gravDir > 0) {
        outMirrorGrav = -1;
        return {predX, boss.ceilingY + 14.0f};
    }
    outMirrorGrav = +1;
    return {predX, boss.floorY - 12.0f};
}

// Stack-only shadow state for 12-beat single/combo rollouts (~260 B).
struct SimShot {
    float   x = 0.0f, y = 0.0f;
    float   vx = 0.0f, vy = 0.0f;
    float   w = 10.0f, h = 10.0f;
    float   age = 0.0f;
    float   hitCd = 0.0f;
    uint8_t flags = 0;
    bool    active = false;
};

struct SimThreat {
    float   x = 0.0f, y = 0.0f;
    float   vx = 0.0f, vy = 0.0f;
    float   w = 10.0f, h = 10.0f;
    float   age = 0.0f;
    uint8_t flags = 0;
    bool    active = false;
};

struct SimSnap {
    static constexpr int MAX_SIM_SHOTS = 6;
    float    bx, by, bvx, bvy, bw, bh;
    int8_t   bFacing;
    float    ox, oy, ovx, ovy, ow, oh;
    int8_t   oGrav;
    bool     oInWater;
    bool     oOnGround;
    uint32_t oAbil;
    float    oJumpSpd;
    float    oMoveSpd;
    SimShot  shots[MAX_SIM_SHOTS];
    int      shotCount;
    SimThreat threats[2];
    int      threatCount;
};

inline bool OverlapsRect(float ax, float ay, float aw, float ah, float bx, float by, float bw, float bh) noexcept {
    return (ax < bx + bw) && (ax + aw > bx) && (ay < by + bh) && (ay + ah > by);
}

inline float RectGapDistSq(float ax, float ay, float aw, float ah, float bx, float by, float bw, float bh) noexcept {
    float dx = 0.0f;
    if (ax + aw < bx) dx = bx - (ax + aw);
    else if (bx + bw < ax) dx = ax - (bx + bw);
    float dy = 0.0f;
    if (ay + ah < by) dy = by - (ay + ah);
    else if (by + bh < ay) dy = ay - (by + bh);
    return dx * dx + dy * dy;
}

// 1-ULP-safe exact threshold checks on squared distance (skips ~95% of std::sqrt calls while bit-exact on boundaries).
inline bool GapDistLe(float d2, float thresh) noexcept {
    const float t2 = thresh * thresh;
    if (d2 < t2 - 1e-3f) return true;
    if (d2 > t2 + 1e-3f) return false;
    return std::sqrt(d2) <= thresh;
}

inline bool GapDistLt(float d2, float thresh) noexcept {
    const float t2 = thresh * thresh;
    if (d2 < t2 - 1e-3f) return true;
    if (d2 > t2 + 1e-3f) return false;
    return std::sqrt(d2) < thresh;
}

// Stack-only pre-baked bitmask for the 30x17 Boss Arena (2 KB stack, 0 B static RAM; eliminates ~2300 TileMap queries/decision).
struct SimTileGrid {
    static constexpr int MAX_W = 64;
    static constexpr int MAX_H = 32;
    const TileMap* map  = nullptr;
    uint32_t       abil = 0u;
    int            w    = 0;
    int            h    = 0;
    bool           baked = false;
    uint8_t        flags[MAX_W * MAX_H]; // bit0: solid(abil), bit1: water(abil), bit2: oneWay, bit3: solid(kSwim)

    void Bake(const TileMap& m, uint32_t oppAbil) noexcept {
        map  = &m;
        abil = oppAbil;
        w    = m.width;
        h    = m.height;
        if (w <= 0 || h <= 0 || w > MAX_W || h > MAX_H) {
            baked = false;
            return;
        }
        baked = true;
        for (int ty = 0; ty < h; ++ty) {
            const int row = ty * w;
            for (int tx = 0; tx < w; ++tx) {
                uint8_t f = 0u;
                if (m.IsSolidFor(tx, ty, oppAbil, 1)) f |= 1u;
                if (m.IsWater(tx, ty, oppAbil))       f |= 2u;
                if (m.IsOneWay(tx, ty))               f |= 4u;
                if (m.IsSolidFor(tx, ty, kSwim, 1))   f |= 8u;
                flags[row + tx] = f;
            }
        }
    }

    inline bool InBounds(int tx, int ty) const noexcept {
        return static_cast<unsigned>(tx) < static_cast<unsigned>(w) &&
               static_cast<unsigned>(ty) < static_cast<unsigned>(h);
    }
    inline bool IsSolidOpp(int tx, int ty) const noexcept {
        if (!baked) return map->IsSolidFor(tx, ty, abil, 1);
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(w)) return true;
        if (static_cast<unsigned>(ty) >= static_cast<unsigned>(h)) return false;
        return (flags[ty * w + tx] & 1u) != 0u;
    }
    inline bool IsWaterOpp(int tx, int ty) const noexcept {
        if (!baked) return map->IsWater(tx, ty, abil);
        if (!InBounds(tx, ty)) return false;
        return (flags[ty * w + tx] & 2u) != 0u;
    }
    inline bool IsOneWay(int tx, int ty) const noexcept {
        if (!baked) return map->IsOneWay(tx, ty);
        if (!InBounds(tx, ty)) return false;
        return (flags[ty * w + tx] & 4u) != 0u;
    }
    inline bool IsSolidSwim(int tx, int ty) const noexcept {
        if (!baked) return map->IsSolidFor(tx, ty, kSwim, 1);
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(w)) return true;
        if (static_cast<unsigned>(ty) >= static_cast<unsigned>(h)) return false;
        return (flags[ty * w + tx] & 8u) != 0u;
    }
};

// Compile-time CSR sparse GRU + vertical-SSE2 transposed MLP/heads built directly from kCalibratedBossNet (.rodata only, 0 B static RAM!).
#ifdef _MSC_VER
#pragma warning(push)
#pragma warning(disable: 4324)
#endif
struct CalibratedFastNet {
    uint16_t wzOff[BossNetQuantized::GRU_H + 1];
    uint16_t wrOff[BossNetQuantized::GRU_H + 1];
    uint16_t wgxOff[BossNetQuantized::GRU_H + 1];
    uint16_t wghOff[BossNetQuantized::GRU_H + 1];
    uint8_t  wzIdx[BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT];
    int8_t   wzVal[BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT];
    uint8_t  wrIdx[BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT];
    int8_t   wrVal[BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT];
    uint8_t  wgxIdx[BossNetQuantized::GRU_H * BossNetQuantized::IN_DIM];
    int8_t   wgxVal[BossNetQuantized::GRU_H * BossNetQuantized::IN_DIM];
    uint8_t  wghIdx[BossNetQuantized::GRU_H * BossNetQuantized::GRU_H];
    int8_t   wghVal[BossNetQuantized::GRU_H * BossNetQuantized::GRU_H];

    alignas(16) float mlpB[BossNetQuantized::MLP_H];
    alignas(16) float mlpT[BossNetQuantized::MLP_IN][BossNetQuantized::MLP_H];
    alignas(16) float posB[4];
    alignas(16) float posT[BossNetQuantized::MLP_H][4];
    alignas(16) float actB[12];
    alignas(16) float actT[BossNetQuantized::MLP_H][12];

    static constexpr CalibratedFastNet Build(const BossNetQuantized& n) noexcept {
        CalibratedFastNet out{};
        uint16_t cz = 0, cr = 0, cgx = 0, cgh = 0;
        for (int i = 0; i < BossNetQuantized::GRU_H; ++i) {
            out.wzOff[i]  = cz;
            out.wrOff[i]  = cr;
            out.wgxOff[i] = cgx;
            out.wghOff[i] = cgh;
            for (int j = 0; j < BossNetQuantized::GRU_CAT; ++j) {
                if (n.gruWz[i][j] != 0) {
                    out.wzIdx[cz] = static_cast<uint8_t>(j);
                    out.wzVal[cz] = n.gruWz[i][j];
                    ++cz;
                }
                if (n.gruWr[i][j] != 0) {
                    out.wrIdx[cr] = static_cast<uint8_t>(j);
                    out.wrVal[cr] = n.gruWr[i][j];
                    ++cr;
                }
            }
            for (int j = 0; j < BossNetQuantized::IN_DIM; ++j) {
                if (n.gruWg[i][j] != 0) {
                    out.wgxIdx[cgx] = static_cast<uint8_t>(j);
                    out.wgxVal[cgx] = n.gruWg[i][j];
                    ++cgx;
                }
            }
            for (int j = 0; j < BossNetQuantized::GRU_H; ++j) {
                int8_t v = n.gruWg[i][BossNetQuantized::IN_DIM + j];
                if (v != 0) {
                    out.wghIdx[cgh] = static_cast<uint8_t>(j);
                    out.wghVal[cgh] = v;
                    ++cgh;
                }
            }
        }
        out.wzOff[BossNetQuantized::GRU_H]  = cz;
        out.wrOff[BossNetQuantized::GRU_H]  = cr;
        out.wgxOff[BossNetQuantized::GRU_H] = cgx;
        out.wghOff[BossNetQuantized::GRU_H] = cgh;

        for (int h = 0; h < BossNetQuantized::MLP_H; ++h) {
            out.mlpB[h] = static_cast<float>(n.mlpB[h]);
            for (int j = 0; j < BossNetQuantized::MLP_IN; ++j) {
                out.mlpT[j][h] = static_cast<float>(n.mlpW[h][j]);
            }
            for (int o = 0; o < BossNetQuantized::POS_OUT; ++o) {
                out.posT[h][o] = static_cast<float>(n.posW[o][h]);
            }
            out.posT[h][3] = 0.0f;
            for (int o = 0; o < BossNetQuantized::ACT_OUT; ++o) {
                out.actT[h][o] = static_cast<float>(n.actW[o][h]);
            }
            out.actT[h][10] = 0.0f;
            out.actT[h][11] = 0.0f;
        }
        for (int o = 0; o < BossNetQuantized::POS_OUT; ++o) out.posB[o] = static_cast<float>(n.posB[o]);
        out.posB[3] = 0.0f;
        for (int o = 0; o < BossNetQuantized::ACT_OUT; ++o) out.actB[o] = static_cast<float>(n.actB[o]);
        out.actB[10] = 0.0f;
        out.actB[11] = 0.0f;
        return out;
    }
};
#ifdef _MSC_VER
#pragma warning(pop)
#endif

constexpr CalibratedFastNet kFastBossNet = CalibratedFastNet::Build(kCalibratedBossNet);

void SpawnSimMoveShots(
    SimSnap& s,
    const BossState& boss,
    BossMove move,
    Vec2 aimTarget,
    int8_t lockdownGravOverride = 0,
    bool forceWaterSummon = false
) noexcept {
    float bCx = s.bx + s.bw * 0.5f;
    float bCy = s.by + s.bh * 0.5f;
    float oCx = s.ox + s.ow * 0.5f;
    float arenaMinX = boss.arenaLeftX + 16.0f;
    float arenaMaxX = boss.arenaRightX + boss.w - 16.0f;

    auto addShot = [&](float x, float y, float w, float h, float vx, float vy, uint8_t flg) {
        int slot = s.shotCount;
        if (slot >= SimSnap::MAX_SIM_SHOTS) {
            // Reuse oldest inactive slot if available
            slot = -1;
            for (int i = 0; i < SimSnap::MAX_SIM_SHOTS; ++i) {
                if (!s.shots[i].active) { slot = i; break; }
            }
            if (slot < 0) return;
        } else {
            ++s.shotCount;
        }
        s.shots[slot] = {x, y, vx, vy, w, h, 0.0f, 0.0f, flg, true};
    };

    switch (move) {
        case BM_SHOCKWAVE:
            addShot(bCx - 16.0f, boss.floorY - 12.0f, 12.0f, 12.0f, -162.0f, 0.0f, EFLAG_BOSS_WAVE);
            addShot(bCx + 4.0f,  boss.floorY - 12.0f, 12.0f, 12.0f, +162.0f, 0.0f, EFLAG_BOSS_WAVE);
            break;

        case BM_ANTI_AIR_ARC: {
            float tx = aimTarget.x - bCx;
            float ty = aimTarget.y - (bCy - 6.0f);
            float len = std::sqrt(tx * tx + ty * ty);
            if (len < 1.0f) len = 1.0f;
            float ux = tx / len;
            float uy = ty / len;
            float spd = (boss.arenaPhase >= 3) ? 182.0f : 166.0f;
            uint8_t flg = (s.oInWater || aimTarget.y >= boss.waterLineY - 4.0f) ? EFLAG_BOSS_DEPTH : EFLAG_NONE;
            addShot(bCx - 5.0f, bCy - 10.0f, 10.0f, 10.0f, ux * spd, uy * spd, flg);
            // Phase 2/3: 3-bolt fan spread (main aim + +-16 deg).
            if (boss.arenaPhase >= 2 && boss.aiMode == BOSS_AI_HYBRID_NN) {
                float uxP = ux * kCos16Deg - uy * kSin16Deg;
                float uyP = ux * kSin16Deg + uy * kCos16Deg;
                float uxM = ux * kCos16Deg + uy * kSin16Deg;
                float uyM = -ux * kSin16Deg + uy * kCos16Deg;
                addShot(bCx - 5.0f, bCy - 10.0f, 10.0f, 10.0f, uxP * spd, uyP * spd, flg);
                addShot(bCx - 5.0f, bCy - 10.0f, 10.0f, 10.0f, uxM * spd, uyM * spd, flg);
            }
            break;
        }

        case BM_DEPTH_CHARGE: {
            float targetX = Clamp(aimTarget.x, arenaMinX + 20.0f, arenaMaxX - 20.0f);
            float spawnY  = boss.waterLineY + 4.0f;
            float vxHome  = Clamp((oCx - targetX) * 0.65f, -42.0f, 42.0f);
            addShot(Clamp(targetX - 24.0f, arenaMinX, arenaMaxX - 12.0f), spawnY, 11.0f, 11.0f, vxHome - 24.0f, 16.0f, EFLAG_BOSS_DEPTH);
            addShot(Clamp(targetX + 16.0f, arenaMinX, arenaMaxX - 12.0f), spawnY, 11.0f, 11.0f, vxHome + 24.0f, 16.0f, EFLAG_BOSS_DEPTH);
            float sweepX  = (oCx > (arenaMinX + arenaMaxX) * 0.5f) ? (arenaMinX + 8.0f) : (arenaMaxX - 18.0f);
            float sweepVx = (oCx > (arenaMinX + arenaMaxX) * 0.5f) ? 118.0f : -118.0f;
            addShot(sweepX, boss.waterLineY + 26.0f, 12.0f, 10.0f, sweepVx, -12.0f, EFLAG_BOSS_DEPTH);
            break;
        }

        case BM_CEILING_BEAM: {
            float leadSpan = (boss.arenaPhase >= 2) ? 32.0f : 24.0f;
            float lead = (s.ovx >= 0.0f) ? leadSpan : -leadSpan;
            float tx0 = Clamp(aimTarget.x - 5.0f, arenaMinX, arenaMaxX - 12.0f);
            float tx1 = Clamp(aimTarget.x + lead - 5.0f, arenaMinX, arenaMaxX - 12.0f);
            addShot(tx0, boss.ceilingY + 2.0f, 10.0f, 12.0f, 0.0f, 174.0f, EFLAG_BOSS_BEAM);
            addShot(tx1, boss.ceilingY + 2.0f, 10.0f, 12.0f, 0.0f, 174.0f, EFLAG_BOSS_BEAM);
            if (boss.arenaPhase >= 3) {
                float tx2 = Clamp(aimTarget.x - lead - 5.0f, arenaMinX, arenaMaxX - 12.0f);
                addShot(tx2, boss.ceilingY + 2.0f, 10.0f, 12.0f, 0.0f, 192.0f, EFLAG_BOSS_BEAM);
            }
            break;
        }

        case BM_DASH_CHARGE:
            s.bvx = static_cast<float>(s.bFacing) * (boss.arenaPhase >= 3 ? 204.0f : 184.0f);
            break;

        case BM_METEOR_LEAP: {
            float dirX = Clamp((aimTarget.x - bCx) * 1.45f, -180.0f, 180.0f);
            s.bvx = dirX;
            s.bvy = -345.0f;
            break;
        }

        case BM_SUMMON_MINIONS: {
            // Model dry-land kSwim 50% water-minion branch via forceWaterSummon.
            if (s.oInWater || forceWaterSummon) {
                float sx = Clamp(aimTarget.x + ((oCx > bCx) ? -42.0f : 42.0f), arenaMinX + 16.0f, arenaMaxX - 24.0f);
                float svx = (oCx >= sx) ? 54.0f : -54.0f;
                addShot(sx, boss.waterLineY + 18.0f, 14.0f, 12.0f, svx, 0.0f, EFLAG_BOSS_DEPTH);
            } else {
                float minBX = boss.arenaLeftX + 56.0f;
                float maxBX = boss.arenaRightX - 56.0f;
                float sx = Clamp(bCx + static_cast<float>(s.bFacing) * 28.0f, minBX, maxBX);
                float svx = static_cast<float>(s.bFacing) * 58.0f;
                addShot(sx, boss.floorY - 14.0f, 14.0f, 14.0f, svx, 0.0f, EFLAG_BOSS_WAVE);
            }
            break;
        }

        case BM_ARENA_LOCKDOWN: {
            float flankDir = (oCx >= bCx) ? 1.0f : -1.0f;
            float bx = Clamp(aimTarget.x + flankDir * 22.0f - 7.0f, arenaMinX + 24.0f, arenaMaxX - 32.0f);
            int8_t effGrav = (lockdownGravOverride != 0) ? lockdownGravOverride : s.oGrav;
            if (s.oInWater) {
                addShot(bx, boss.waterLineY + 2.0f, 14.0f, 58.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
            } else if (effGrav < 0) {
                addShot(bx, boss.ceilingY, 14.0f, 68.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
            } else {
                addShot(bx, boss.floorY - 64.0f, 14.0f, 64.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
            }
            break;
        }

        default: break;
    }
}

void StepSimOpponent(
    SimSnap& s,
    const BossState& boss,
    const SimTileGrid& tg,
    float dt,
    bool evasive,
    bool moveFired,
    BossMove activeTeleMove
) noexcept {
    if (evasive) {
        float oCx = s.ox + s.ow * 0.5f;
        float oCy = s.oy + s.oh * 0.5f;
        float bestD = 999.0f;
        float threatX = s.bx + s.bw * 0.5f;
        float threatY = s.by + s.bh * 0.5f;
        for (int i = 0; i < s.shotCount; ++i) {
            if (!s.shots[i].active) continue;
            float sx = s.shots[i].x + s.shots[i].w * 0.5f;
            float sy = s.shots[i].y + s.shots[i].h * 0.5f;
            float d = AbsF(sx - oCx) + AbsF(sy - oCy);
            if (d < bestD) { bestD = d; threatX = sx; threatY = sy; }
        }

        // Model telegraph-reactive gravity flips for AntiGrav targets.
        if (!s.oInWater && (s.oAbil & kFlipGrav)) {
            bool groundTele = (activeTeleMove == BM_SHOCKWAVE || activeTeleMove == BM_DASH_CHARGE || activeTeleMove == BM_METEOR_LEAP);
            bool ceilTele   = (activeTeleMove == BM_CEILING_BEAM);
            if (s.oGrav > 0 && s.oOnGround && groundTele) {
                s.oGrav = -1;
                s.ovy = -110.0f;
                s.oOnGround = false;
            } else if (s.oGrav < 0 && (ceilTele || (moveFired && bestD < 95.0f && threatY < oCy + 16.0f))) {
                s.oGrav = +1;
                s.ovy = +110.0f;
                s.oOnGround = false;
            }
        }

        if (moveFired && (bestD < 130.0f || AbsF(s.bvx) > 120.0f)) {
            float awayDir = (oCx < threatX) ? -1.0f : 1.0f;
            float evAccel = (activeTeleMove == BM_CEILING_BEAM) ? 320.0f : 260.0f;
            s.ovx = Clamp(s.ovx + awayDir * evAccel * dt, -s.oMoveSpd, s.oMoveSpd);
            if (s.oInWater) {
                float awayY = (oCy < threatY) ? -115.0f : 115.0f;
                s.ovy = Clamp(s.ovy + awayY * dt * 4.0f, -140.0f, 140.0f);
            } else if (s.oOnGround && (threatY >= oCy - 20.0f || activeTeleMove == BM_SHOCKWAVE) && !(s.oAbil & kFlipGrav)) {
                s.ovy = -static_cast<float>(s.oGrav) * s.oJumpSpd * 0.85f;
                s.oOnGround = false;
            }
        }
    } else {
        // Habitual Markov-predicted intent continuation
        if (!s.oInWater && (s.oAbil & kFlipGrav) && boss.predNextAct == PA_FLIP && boss.predNextProb > 0.25f) {
            s.oGrav = static_cast<int8_t>(-s.oGrav);
            s.ovy = static_cast<float>(s.oGrav) * 110.0f;
            s.oOnGround = false;
        } else if (!s.oInWater && s.oOnGround && boss.predNextAct == PA_JUMP && boss.predNextProb > 0.28f) {
            s.ovy = -static_cast<float>(s.oGrav) * s.oJumpSpd * 0.80f;
            s.oOnGround = false;
        }
    }

    // Swept TileMap collisions prevent macro-beat tunneling through 16px bridges.
    constexpr float kInvTile = 1.0f / static_cast<float>(TILE_SIZE);
    int cTx = FastFloor((s.ox + s.ow * 0.5f) * kInvTile);
    int cTy = FastFloor((s.oy + s.oh * 0.5f) * kInvTile);
    s.oInWater = tg.IsWaterOpp(cTx, cTy);

    if (s.oInWater) {
        s.ovy = (s.ovy + PhysConst::GRAV_FALL * 0.35f * dt) * 0.72f;
        s.ovx *= 0.90f;
    } else {
        s.ovy = Clamp(s.ovy + static_cast<float>(s.oGrav) * PhysConst::GRAV_FALL * dt,
                      -PhysConst::MAX_FALL_SPEED, PhysConst::MAX_FALL_SPEED);
    }

    float nx = Clamp(s.ox + s.ovx * dt, boss.arenaLeftX + 4.0f, boss.arenaRightX + boss.w - s.ow - 4.0f);
    int txH = FastFloor(((s.ovx >= 0.0f) ? (nx + s.ow - 0.5f) : (nx + 0.5f)) * kInvTile);
    int tyM = FastFloor((s.oy + s.oh * 0.5f) * kInvTile);
    if (!tg.IsSolidOpp(txH, tyM)) {
        s.ox = nx;
    } else {
        s.ovx = 0.0f;
    }

    float prevTop    = s.oy;
    float prevBottom = s.oy + s.oh;
    float ny = Clamp(s.oy + s.ovy * dt, boss.ceilingY, boss.waterLineY + 62.0f);
    s.oOnGround = false;
    int txC = FastFloor((s.ox + s.ow * 0.5f) * kInvTile);
    if (s.ovy > 0.0f) {
        int ty0 = FastFloor((prevBottom - 0.5f) * kInvTile);
        int ty1 = FastFloor((ny + s.oh - 0.5f) * kInvTile);
        for (int ty = ty0; ty <= ty1; ++ty) {
            bool hitSolid = tg.IsSolidOpp(txC, ty) ||
                            (s.oGrav > 0 && tg.IsOneWay(txC, ty) && prevBottom <= static_cast<float>(ty * TILE_SIZE) + 4.0f);
            if (hitSolid) {
                ny = static_cast<float>(ty * TILE_SIZE) - s.oh;
                s.ovy = 0.0f;
                if (s.oGrav > 0) s.oOnGround = true;
                break;
            }
        }
    } else if (s.ovy < 0.0f) {
        int ty0 = FastFloor((prevTop + 0.5f) * kInvTile);
        int ty1 = FastFloor((ny + 0.5f) * kInvTile);
        for (int ty = ty0; ty >= ty1; --ty) {
            if (tg.IsSolidOpp(txC, ty)) {
                ny = static_cast<float>((ty + 1) * TILE_SIZE);
                s.ovy = 0.0f;
                if (s.oGrav < 0) s.oOnGround = true;
                break;
            }
        }
    }
    s.oy = ny;
}

void StepSimProjectilesAndThreats(
    SimSnap& s,
    const BossState& boss,
    const SimTileGrid& tg,
    float dt,
    bool checkBodyMove,
    bool& ioBossWasHit,
    int& ioHitCount,
    float& ioMinShotDistSq,
    float& ioLanePressure,
    float& ioBodyHitCd
) noexcept {
    (void)boss;
    constexpr float kInvTile = 1.0f / static_cast<float>(TILE_SIZE);
    // Incoming threat projectiles against Boss
    for (int i = 0; i < s.threatCount; ++i) {
        SimThreat& th = s.threats[i];
        if (!th.active) continue;
        th.age += dt;
        if (th.flags & EFLAG_BOSS_BARRIER) {
            if (th.age >= 0.55f && OverlapsRect(s.bx, s.by, s.bw, s.bh, th.x, th.y, th.w, th.h)) {
                ioBossWasHit = true;
            }
            continue;
        }
        th.x += th.vx * dt;
        th.y += th.vy * dt;
        int ttx = FastFloor((th.x + th.w * 0.5f) * kInvTile);
        int tty = FastFloor((th.y + th.h * 0.5f) * kInvTile);
        if (!tg.InBounds(ttx, tty) ||
            (!(th.flags & (EFLAG_BOSS_WAVE | EFLAG_BOSS_DEPTH)) && tg.IsSolidSwim(ttx, tty))) {
            th.active = false;
            continue;
        }
        if (OverlapsRect(s.bx, s.by, s.bw, s.bh, th.x, th.y, th.w, th.h)) {
            ioBossWasHit = true;
            th.active = false;
        }
    }

    if (ioBodyHitCd > 0.0f) ioBodyHitCd = MaxVal(0.0f, ioBodyHitCd - dt);
    if (checkBodyMove) {
        const float d2Body = RectGapDistSq(s.bx, s.by, s.bw, s.bh, s.ox, s.oy, s.ow, s.oh);
        if (d2Body < ioMinShotDistSq) ioMinShotDistSq = d2Body;
        // Respect player invulnerability window so continuous overlap counts once per contact.
        if (GapDistLe(d2Body, 1.0f) && ioBodyHitCd <= 0.0f) {
            ++ioHitCount;
            ioBodyHitCd = PhysConst::INVULN_TIME;
        }
    }

    for (int i = 0; i < s.shotCount; ++i) {
        SimShot& sh = s.shots[i];
        if (!sh.active) continue;
        sh.age += dt;
        if (sh.hitCd > 0.0f) sh.hitCd = MaxVal(0.0f, sh.hitCd - dt);

        if (sh.flags & EFLAG_BOSS_BARRIER) {
            const float d2Bar = RectGapDistSq(sh.x, sh.y, sh.w, sh.h, s.ox, s.oy, s.ow, s.oh);
            if (GapDistLt(d2Bar, 38.0f)) ioLanePressure += 0.16f;
            if (sh.age >= 0.55f) {
                if (d2Bar < ioMinShotDistSq) ioMinShotDistSq = d2Bar;
                if (GapDistLe(d2Bar, 1.0f) && sh.hitCd <= 0.0f) {
                    ++ioHitCount;
                    sh.hitCd = PhysConst::INVULN_TIME;
                }
            }
            continue;
        }

        if ((sh.flags & EFLAG_BOSS_DEPTH) && sh.vy < 78.0f) {
            sh.vy = MinVal(sh.vy + 95.0f * dt, 78.0f);
        }
        sh.x += sh.vx * dt;
        sh.y += sh.vy * dt;
        int stx = FastFloor((sh.x + sh.w * 0.5f) * kInvTile);
        int sty = FastFloor((sh.y + sh.h * 0.5f) * kInvTile);
        bool hitWall = false;
        if (!tg.InBounds(stx, sty)) hitWall = true;
        else if (sh.flags & EFLAG_BOSS_WAVE)  hitWall = (stx <= 0 || stx >= tg.w - 1);
        else if (sh.flags & EFLAG_BOSS_DEPTH) hitWall = (stx <= 0 || stx >= tg.w - 1 || sty >= tg.h - 1);
        else                                  hitWall = tg.IsSolidSwim(stx, sty);

        if (hitWall) {
            sh.active = false;
            continue;
        }

        const float d2 = RectGapDistSq(sh.x, sh.y, sh.w, sh.h, s.ox, s.oy, s.ow, s.oh);
        if (d2 < ioMinShotDistSq) ioMinShotDistSq = d2;
        if (GapDistLt(d2, 44.0f)) ioLanePressure += 0.08f;
        if (GapDistLe(d2, 1.0f)) {
            ++ioHitCount;
            sh.active = false;
        }
    }
}

SimSnap BuildInitialSimSnap(
    const BossState& boss,
    const PlayerState& target,
    const RoleDef& role,
    const EntityPool& entities,
    const uint8_t* entityOwners,
    uint8_t selfOwnerId
) noexcept {
    SimSnap snap{};
    snap.bx = boss.pos.x; snap.by = boss.pos.y;
    snap.bvx = boss.vel.x; snap.bvy = boss.vel.y;
    snap.bw = boss.w; snap.bh = boss.h;
    snap.bFacing = ((target.pos.x + target.w * 0.5f) < (boss.pos.x + boss.w * 0.5f)) ? -1 : 1;

    snap.ox = target.pos.x; snap.oy = target.pos.y;
    snap.ovx = target.vel.x; snap.ovy = target.vel.y;
    snap.ow = target.w; snap.oh = target.h;
    snap.oGrav = target.gravDir;
    snap.oInWater = target.inWater;
    snap.oOnGround = target.onGround;
    snap.oAbil = role.abil;
    snap.oJumpSpd = role.jumpSpeed;
    snap.oMoveSpd = role.runSpeed;
    snap.shotCount = 0;
    snap.threatCount = 0;

    float bCx = boss.pos.x + boss.w * 0.5f;
    float bCy = boss.pos.y + boss.h * 0.5f;
    for (uint16_t i = 0; i < entities.activeCount && snap.threatCount < 2; ++i) {
        uint16_t id = entities.denseList[i];
        if (!entities.active[id] || !IsThreatEntity(entities, id, entityOwners, selfOwnerId)) continue;
        float ddx = (entities.posX[id] + entities.w[id] * 0.5f) - bCx;
        float ddy = (entities.posY[id] + entities.h[id] * 0.5f) - bCy;
        if (AbsF(ddx) < 180.0f && AbsF(ddy) < 96.0f) {
            SimThreat& th = snap.threats[snap.threatCount++];
            th = {entities.posX[id], entities.posY[id], entities.velX[id], entities.velY[id],
                  entities.w[id], entities.h[id], entities.timer[id], entities.flags[id], true};
        }
    }
    return snap;
}

float RunRolloutTrajectory12(
    const SimSnap& initSnap,
    const BossState& boss,
    const SimTileGrid& tg,
    const BossNetQuantized& net,
    BossMove candMove,
    Vec2 candAimTarget,
    int8_t lockdownGravOverride,
    float telegraphSec,
    bool evasive,
    bool forceWaterSummon = false
) noexcept {
    SimSnap s = initSnap;

    // 12 macro-beats: 4 telegraph + 8 execution/flight (~1.05s horizon).
    const float teleBeatDt = MaxVal(0.04f, telegraphSec * 0.25f);
    const float execBeatDt = 5.0f * FIXED_DT;

    bool  fired = false;
    bool  bossWasHit = false;
    int   hitCount = 0;
    float minShotDistSq = 260.0f * 260.0f;
    float lanePressure = 0.0f;
    float bodyHitCd = 0.0f;
    float minBX = boss.arenaLeftX + 48.0f;
    float maxBX = boss.arenaRightX - 48.0f;

    for (int beat = 0; beat < 12; ++beat) {
        float dt = (beat < 4) ? teleBeatDt : execBeatDt;

        if (beat == 4 && !fired) {
            fired = true;
            SpawnSimMoveShots(s, boss, candMove, candAimTarget, lockdownGravOverride, forceWaterSummon);
        }

        if (!fired) {
            s.bvx *= 0.72f;
        } else if (candMove == BM_DASH_CHARGE && beat >= 10) {
            s.bvx *= 0.45f;
        }
        s.bvy = MinVal(s.bvy + PhysConst::GRAV_FALL * dt, PhysConst::MAX_FALL_SPEED);
        s.bx = Clamp(s.bx + s.bvx * dt, minBX, maxBX);
        s.by += s.bvy * dt;
        if (s.by + s.bh > boss.floorY) {
            s.by = boss.floorY - s.bh;
            s.bvy = 0.0f;
        }

        StepSimOpponent(s, boss, tg, dt, evasive, fired, candMove);
        bool bodyMove = fired && (candMove == BM_DASH_CHARGE || candMove == BM_METEOR_LEAP);
        StepSimProjectilesAndThreats(s, boss, tg, dt, bodyMove, bossWasHit, hitCount, minShotDistSq, lanePressure, bodyHitCd);
    }

    float hitVal = (hitCount > 0) ? (3.2f + MinVal(0.6f, static_cast<float>(hitCount - 1) * 0.3f))
                                  : (1.75f / (1.0f + std::sqrt(minShotDistSq) / 28.0f));
    float zoneVal = MinVal(lanePressure, 1.5f);
    if (candMove == BM_SUMMON_MINIONS) zoneVal += 0.70f;

    float risk = bossWasHit ? 2.1f : 0.0f;
    float oCx = s.ox + s.ow * 0.5f;
    float bCx = s.bx + s.bw * 0.5f;
    if (AbsF(oCx - bCx) < 26.0f && s.oy + s.oh <= s.by + 8.0f && s.ovy >= 0.0f) {
        risk += 1.35f;
    }
    if (candMove == BM_DEPTH_CHARGE && !s.oInWater && (s.oy + s.oh) < boss.waterLineY - 12.0f) {
        hitVal *= 0.15f;
        zoneVal *= 0.20f;
    }

    return net.wSoftHit * hitVal + net.wLaneZone * zoneVal - net.wBossRisk * risk;
}

// Phase 3 joint 12-beat combo rollout: beats 0..2 tele Move 1, beat 3 fire Move 1,
// beats 3..6 flight + 0.22s combo tele, beat 7 fire Move 2 at post-evasion intercept, beats 7..11 resolve.
float RunJointComboRollout12(
    const SimSnap& initSnap,
    const BossState& boss,
    const SimTileGrid& tg,
    const BossNetQuantized& net,
    BossMove move1,
    Vec2 aim1,
    int8_t lockGrav1,
    BossMove move2,
    float tele1Sec,
    bool evasive,
    Vec2& outAim2,
    int8_t& outLockGrav2,
    bool forceWaterSummon = false
) noexcept {
    SimSnap s = initSnap;
    const float tele1Dt = MaxVal(0.05f, tele1Sec / 3.0f);
    const float midDt   = 5.0f * FIXED_DT; // 0.0833s -> 4 beats = 0.333s (exec1 + 0.22s combo telegraph)

    bool  fired1 = false, fired2 = false;
    bool  bossWasHit = false;
    int   hitCount = 0;
    float minShotDistSq = 260.0f * 260.0f;
    float lanePressure = 0.0f;
    float bodyHitCd = 0.0f;
    float minBX = boss.arenaLeftX + 48.0f;
    float maxBX = boss.arenaRightX - 48.0f;

    for (int beat = 0; beat < 12; ++beat) {
        float dt = (beat < 3) ? tele1Dt : midDt;
        BossMove curTele = (!fired1) ? move1 : ((!fired2) ? move2 : move2);

        if (beat == 3 && !fired1) {
            fired1 = true;
            SpawnSimMoveShots(s, boss, move1, aim1, lockGrav1, forceWaterSummon);
        } else if (beat == 7 && !fired2) {
            fired2 = true;
            s.bFacing = ((s.ox + s.ow * 0.5f) < (s.bx + s.bw * 0.5f)) ? -1 : 1;
            // Aim Move 2 at opponent's post-Move-1 evasive position.
            float arenaMinX = boss.arenaLeftX + 18.0f;
            float arenaMaxX = boss.arenaRightX + boss.w - 18.0f;
            Vec2 aim2 = {
                Clamp(s.ox + s.ow * 0.5f + s.ovx * 0.28f, arenaMinX, arenaMaxX),
                Clamp(s.oy + s.oh * 0.5f + s.ovy * 0.14f, boss.ceilingY + 8.0f, boss.waterLineY + 56.0f)
            };
            outAim2 = aim2;
            outLockGrav2 = s.oGrav;
            SpawnSimMoveShots(s, boss, move2, aim2, s.oGrav, forceWaterSummon);
        }

        if (!fired1 || (beat >= 5 && !fired2)) {
            s.bvx *= 0.72f;
        } else if (fired2 && move2 == BM_DASH_CHARGE && beat >= 10) {
            // Match live execution deceleration on late-beat Dash Charge in combo slot 2.
            s.bvx *= 0.45f;
        }
        s.bvy = MinVal(s.bvy + PhysConst::GRAV_FALL * dt, PhysConst::MAX_FALL_SPEED);
        s.bx = Clamp(s.bx + s.bvx * dt, minBX, maxBX);
        s.by += s.bvy * dt;
        if (s.by + s.bh > boss.floorY) {
            s.by = boss.floorY - s.bh;
            s.bvy = 0.0f;
        }

        StepSimOpponent(s, boss, tg, dt, evasive, fired1, curTele);
        bool bodyMove = (fired1 && !fired2 && (move1 == BM_DASH_CHARGE || move1 == BM_METEOR_LEAP)) ||
                        (fired2 && (move2 == BM_DASH_CHARGE || move2 == BM_METEOR_LEAP));
        StepSimProjectilesAndThreats(s, boss, tg, dt, bodyMove, bossWasHit, hitCount, minShotDistSq, lanePressure, bodyHitCd);
    }

    float hitVal = (hitCount >= 2) ? 4.35f : ((hitCount == 1) ? 3.35f : (1.85f / (1.0f + std::sqrt(minShotDistSq) / 28.0f)));
    float zoneVal = MinVal(lanePressure, 2.0f);
    if (move1 == BM_SUMMON_MINIONS || move2 == BM_SUMMON_MINIONS) zoneVal += 0.65f;

    float risk = bossWasHit ? 2.1f : 0.0f;
    float oCx = s.ox + s.ow * 0.5f;
    float bCx = s.bx + s.bw * 0.5f;
    if (AbsF(oCx - bCx) < 26.0f && s.oy + s.oh <= s.by + 8.0f && s.ovy >= 0.0f) {
        risk += 1.35f;
    }
    if ((move1 == BM_DEPTH_CHARGE || move2 == BM_DEPTH_CHARGE) && !s.oInWater && (s.oy + s.oh) < boss.waterLineY - 12.0f) {
        hitVal *= 0.35f;
    }
    return net.wSoftHit * hitVal + net.wLaneZone * zoneVal - net.wBossRisk * risk;
}

const BossNetQuantized& GetActiveBossNet(const BossNetQuantized* customNet) noexcept {
    if (customNet) return *customNet;
    if (kHasCalibratedBossNet) return kCalibratedBossNet;
    static BossNetQuantized s_warmNet;
    static bool s_init = false;
    if (!s_init) {
        BuildWarmStartBossNet(s_warmNet);
        s_init = true;
    }
    return s_warmNet;
}

} // namespace

const BossNetQuantized kDefaultBossNet = []() {
    if (kHasCalibratedBossNet) return kCalibratedBossNet;
    BossNetQuantized n{};
    BuildWarmStartBossNet(n);
    return n;
}();

void BuildWarmStartBossNet(BossNetQuantized& out) noexcept {
    std::memset(&out, 0, sizeof(out));
    out.sDw  = 1.0f / 64.0f;
    out.sPw  = 1.0f / 64.0f;
    out.sGru = 1.0f / 64.0f;
    out.sMlp = 1.0f / 64.0f;
    out.sPos = 1.0f / 64.0f;
    out.sAct = 1.0f / 64.0f;

    out.wNetPrior    = 1.00f;
    out.wRollout     = 1.45f;
    out.wSoftHit     = 1.30f;
    out.wLaneZone    = 0.70f;
    out.wBossRisk    = 1.15f;
    out.wDodgeThresh = 0.42f;

    const int8_t kCenterFocus[9] = { 4, 8, 4,  8, 20, 8,  4, 8, 4 };
    const int8_t kHorizGrad[9]   = { -8, 0, 8, -14, 0, 14, -8, 0, 8 };
    const int8_t kVertGrad[9]    = { -8, -14, -8, 0, 0, 0, 8, 14, 8 };
    for (int i = 0; i < 9; ++i) {
        out.dwW[0][i] = kCenterFocus[i];
        out.dwW[1][i] = kCenterFocus[i];
        out.dwW[2][i] = kVertGrad[i];
        out.dwW[3][i] = kHorizGrad[i];
    }

    for (int oc = 0; oc < 4; ++oc) out.pwW[oc][oc] = 48;
    out.pwW[4][3] = 56; out.pwW[4][0] = -16;
    out.pwW[5][1] = 48; out.pwW[5][3] = 24;
    out.pwW[6][2] = 52; out.pwW[6][3] = 28;
    out.pwW[7][0] = 44; out.pwW[7][2] = 24;

    for (int i = 0; i < BossNetQuantized::GRU_H; ++i) {
        out.gruBz[i] = -32;
        out.gruBr[i] = +32;
        out.gruWg[i][i + 8] = 52;
        if (i < 8) {
            out.gruWg[i][i]      = 24;
            out.gruWg[i][24 + i] = 28;
        }
    }

    for (int h = 0; h < 16; ++h) {
        out.mlpW[h][h]      = 42;
        out.mlpW[h][16 + h] = 36;
    }
    for (int h = 16; h < 24; ++h) {
        int src = h - 16;
        out.mlpW[h][src]      = -42;
        out.mlpW[h][16 + src] = -36;
    }

    // Positioning & proactive dodge head (mlp[9] = weaponReadiness, mlp[11] = threatLow)
    out.posW[0][0]  = +36;
    out.posW[0][16] = -36;
    out.posW[0][4]  = -44;
    out.posW[0][20] = +44;
    out.posW[0][10] = -28;
    out.posW[1][11] = +78;
    out.posW[1][9]  = +46;
    out.posW[1][10] = +18;
    out.posB[1]     = -10;

    // Move prior & aiming head
    out.actW[BM_SHOCKWAVE][12]      = +44;
    out.actW[BM_SHOCKWAVE][15]      = +32;
    out.actW[BM_SHOCKWAVE][7]       = -48;
    out.actW[BM_ANTI_AIR_ARC][13]   = +46;
    out.actW[BM_ANTI_AIR_ARC][14]   = +58;
    out.actW[BM_ANTI_AIR_ARC][8]    = +54;
    out.actW[BM_ANTI_AIR_ARC][6]    = +32;
    out.actW[BM_DEPTH_CHARGE][7]    = +96;
    out.actW[BM_DEPTH_CHARGE][15]   = +22;
    out.actW[BM_DEPTH_CHARGE][11]   = -24;
    out.actB[BM_DEPTH_CHARGE]       = -18;
    out.actW[BM_CEILING_BEAM][8]    = +92;
    out.actW[BM_CEILING_BEAM][14]   = +34;
    out.actW[BM_CEILING_BEAM][0]    = +16;
    out.actW[BM_DASH_CHARGE][12]    = +36;
    out.actW[BM_DASH_CHARGE][13]    = +38;
    out.actW[BM_DASH_CHARGE][11]    = -30;
    out.actW[BM_METEOR_LEAP][11]    = +56;
    out.actW[BM_METEOR_LEAP][9]     = +58;
    out.actW[BM_METEOR_LEAP][13]    = +34;
    out.actW[BM_SUMMON_MINIONS][7]  = +36;
    out.actW[BM_SUMMON_MINIONS][13] = +32;
    out.actW[BM_SUMMON_MINIONS][6]  = +24;
    out.actW[BM_ARENA_LOCKDOWN][15] = +52;
    out.actW[BM_ARENA_LOCKDOWN][7]  = +32;
    out.actW[BM_ARENA_LOCKDOWN][8]  = +44;
    out.actW[BM_ARENA_LOCKDOWN][6]  = +28;

    out.actW[8][2]  = +28;
    out.actW[8][18] = +28;
    out.actW[9][3]  = +24;
    out.actW[9][19] = -24;
}

void BossState::Reset(float spawnX, float spawnY, const TileMap& map, BossAiMode mode) noexcept {
    active = map.isBossArena;
    defeated = false;
    aiMode = mode;
    pos = {spawnX, spawnY};
    prevPos = pos;
    vel = {0.0f, 0.0f};
    w = 34.0f;
    h = 34.0f;
    facing = -1;
    hp = DEFAULT_MAX_HP;
    maxHp = DEFAULT_MAX_HP;
    arenaPhase = 1;
    hurtTimer = 0.0f;
    invulnTimer = 0.0f;

    arenaLeftX  = 24.0f;
    arenaRightX = static_cast<float>((map.width - 2) * TILE_SIZE) - w;
    ceilingY    = 2.0f * TILE_SIZE;
    floorRow    = MaxVal(6, map.height - 6);
    waterRow    = MaxVal(floorRow + 1, map.height - 5);
    floorY      = static_cast<float>(floorRow * TILE_SIZE);
    waterLineY  = static_cast<float>(waterRow * TILE_SIZE);

    int midX = map.width / 2;
    bool foundFloor = false;
    bool foundWater = false;
    for (int y = 2; y < map.height - 1; ++y) {
        uint8_t t = map.GetBase(midX, y);
        if (!foundFloor && (t == TILE_SOLID || t == TILE_GRASS)) {
            floorRow = y;
            floorY = static_cast<float>(y * TILE_SIZE);
            foundFloor = true;
        }
        if (!foundWater && IsTileWaterBase(t)) {
            waterRow = y;
            waterLineY = static_cast<float>(y * TILE_SIZE);
            foundWater = true;
        }
    }

    phase = BPHASE_IDLE;
    currentMove = BM_SHOCKWAVE;
    lastMove = BM_COUNT;
    prevMove2 = BM_COUNT;
    comboStep = 0;
    queuedComboMove = BM_COUNT;
    queuedComboAim = {spawnX - 100.0f, spawnY};
    activeLockdownGrav = 1;
    queuedLockdownGrav = 1;
    aimMirrorFlip = false;
    phaseTimer = (mode == BOSS_AI_HYBRID_NN) ? 0.48f : 0.65f;
    moveFired = false;
    tailPhase = 0;

    std::memset(trans, 0, sizeof(trans));
    std::memset(recentActs, PA_STOP, sizeof(recentActs));
    recentHead = 0;
    sampleDiv = 0;
    prevAct = PA_STOP;
    predNextAct = PA_STOP;
    predNextProb = 0.125f;

    prevDistToPlayer = 150.0f;
    intent = INTENT_APPROACH;
    std::memset(intentScores, 0, sizeof(intentScores));
    predictedTarget = {spawnX - 100.0f, spawnY};

    std::memset(moveUsage, 0, sizeof(moveUsage));
    totalMovesUsed = 0;

    nnTickDiv = 0;
    lastScoredMove = BM_COUNT;
    convMapVer = 0xFFFFFFFFu;
    dodgeCooldown = 0.0f;
    moveEvalTimer = 0.0f;
    navVelCmd = 0.0f;
    navDodgeCmd = 0.0f;
    navAggroCmd = 0.5f;
    aimLeadScale = 1.0f;
    aimOffsetY = 0.0f;
    lastRolloutScore = 0.0f;
    std::memset(gruH, 0, sizeof(gruH));
    std::memset(convFeat, 0, sizeof(convFeat));
    std::memset(moveHitEma, 0, sizeof(moveHitEma));
}

bool BossState::TakeDamage(int dmg) noexcept {
    if (!active || defeated || invulnTimer > 0.0f) return false;
    hp -= dmg;
    hurtTimer = 0.22f;
    invulnTimer = 0.25f;
    if (lastScoredMove < BM_COUNT && moveEvalTimer > 0.0f) {
        moveHitEma[lastScoredMove] = Clamp(moveHitEma[lastScoredMove] - 0.28f, -1.0f, 1.0f);
    }
    if (hp <= 0) {
        hp = 0;
        defeated = true;
        active = false;
    }
    return true;
}

void NotifyBossMoveHit(BossState& boss, float reward) noexcept {
    // Credit hits only inside the active evaluation window matching TakeDamage().
    if (boss.lastScoredMove < BM_COUNT && boss.moveEvalTimer > 0.0f) {
        boss.moveHitEma[boss.lastScoredMove] =
            Clamp(boss.moveHitEma[boss.lastScoredMove] * 0.65f + reward * 0.45f, -1.0f, 1.0f);
    }
}

float BossState::ComputeMoveEntropy() const noexcept {
    if (totalMovesUsed == 0) return 0.0f;
    float H = 0.0f;
    float invN = 1.0f / static_cast<float>(totalMovesUsed);
    for (int m = 0; m < BM_COUNT; ++m) {
        if (moveUsage[m] > 0) {
            float p = static_cast<float>(moveUsage[m]) * invN;
            H -= p * std::log2(p);
        }
    }
    return H;
}

void ApplyBossArenaPhase(BossState& boss, TileMap& map, BossEvents& ev) noexcept {
    if (!boss.active || boss.defeated || !map.isBossArena) return;
    int midX = map.width / 2;
    int fRow = boss.floorRow;
    int wRow = boss.waterRow;

    if (boss.arenaPhase < 2 && boss.hp <= (boss.maxHp * 2) / 3) {
        boss.arenaPhase = 2;
        ev.didShiftPhase2 = true;
        for (int dx = -4; dx <= -3; ++dx) map.SetBaseTile(midX + dx, fRow, TILE_ONEWAY);
        for (int dx = +3; dx <= +4; ++dx) map.SetBaseTile(midX + dx, fRow, TILE_ONEWAY);
        map.SetBaseTile(midX - 5, fRow - 3, TILE_ONEWAY);
        map.SetBaseTile(midX - 4, fRow - 3, TILE_ONEWAY);
        map.SetBaseTile(midX + 4, fRow - 3, TILE_ONEWAY);
        map.SetBaseTile(midX + 5, fRow - 3, TILE_ONEWAY);
        if (wRow < map.height - 1) {
            for (int x = 3; x < midX; ++x) {
                if (map.GetBase(x, wRow) == TILE_WATER) map.SetBaseTile(x, wRow, TILE_CURRENT_L);
            }
            for (int x = midX; x < map.width - 3; ++x) {
                if (map.GetBase(x, wRow) == TILE_WATER) map.SetBaseTile(x, wRow, TILE_CURRENT_R);
            }
        }
    }

    if (boss.arenaPhase < 3 && boss.hp <= boss.maxHp / 3) {
        boss.arenaPhase = 3;
        ev.didShiftPhase3 = true;
        for (int dx = -6; dx <= -4; ++dx) map.SetBaseTile(midX + dx, 4, TILE_SPIKE_UP);
        for (int dx = +4; dx <= +6; ++dx) map.SetBaseTile(midX + dx, 4, TILE_SPIKE_UP);
        if (fRow > 5) {
            map.SetBaseTile(midX - 1, fRow - 5, TILE_SPIKE_DOWN);
            map.SetBaseTile(midX,     fRow - 5, TILE_SPIKE_DOWN);
        } else if (fRow > 4) {
            map.SetBaseTile(midX - 1, fRow - 4, TILE_SPIKE_DOWN);
            map.SetBaseTile(midX,     fRow - 4, TILE_SPIKE_DOWN);
        }
    }
}

PlayerAction8 DiscretizePlayerAction(const PlayerState& player, const InputState& input) noexcept {
    if (input.IsPressed(ACT_FLIP))                        return PA_FLIP;
    if (input.IsPressed(ACT_SHOOT) && player.hasWeapon)   return PA_SHOOT;
    if (input.IsPressed(ACT_JUMP))                        return PA_JUMP;
    if (player.inWater)                                   return PA_DIVE;
    if (input.IsHeld(ACT_RUN) && (input.IsHeld(ACT_LEFT) || input.IsHeld(ACT_RIGHT))) return PA_SPRINT;
    if (input.IsHeld(ACT_LEFT))                           return PA_LEFT;
    if (input.IsHeld(ACT_RIGHT))                          return PA_RIGHT;
    return PA_STOP;
}

void UpdateBossMarkov(BossState& boss, PlayerAction8 act) noexcept {
    boss.recentActs[boss.recentHead] = static_cast<uint8_t>(act);
    boss.recentHead = static_cast<uint8_t>((boss.recentHead + 1) % 10);

    if (act != boss.prevAct || ++boss.sampleDiv >= 6) {
        boss.sampleDiv = 0;
        if (boss.trans[boss.prevAct][act] < 60000u) {
            ++boss.trans[boss.prevAct][act];
        }
        boss.prevAct = static_cast<uint8_t>(act);
    }

    uint32_t rowSum = 0;
    for (int k = 0; k < PA_COUNT; ++k) {
        rowSum += static_cast<uint32_t>(boss.trans[act][k]) + 1u;
    }
    uint8_t winCounts[PA_COUNT] = {};
    for (int i = 0; i < 10; ++i) ++winCounts[boss.recentActs[i]];

    int bestK = PA_STOP;
    float bestProb = -1.0f;
    for (int k = 0; k < PA_COUNT; ++k) {
        float pMarkov = static_cast<float>(boss.trans[act][k] + 1u) / static_cast<float>(rowSum);
        float pRecent = static_cast<float>(winCounts[k] + 1u) / 18.0f;
        float score = 0.72f * pMarkov + 0.28f * pRecent;
        if (score > bestProb) {
            bestProb = score;
            bestK = k;
        }
    }
    boss.predNextAct  = static_cast<uint8_t>(bestK);
    boss.predNextProb = bestProb;
}

PlayerIntent ClassifyPlayerIntent(
    BossState& boss,
    const PlayerState& player,
    const TileMap& map,
    float dt
) noexcept {
    float pCx = player.pos.x + player.w * 0.5f;
    float pCy = player.pos.y + player.h * 0.5f;
    float bCx = boss.pos.x + boss.w * 0.5f;
    float bCy = boss.pos.y + boss.h * 0.5f;
    float dx = pCx - bCx;
    float dy = pCy - bCy;
    float dist = std::sqrt(dx * dx + dy * dy);

    float dDistDt = (dt > 0.0001f) ? ((dist - boss.prevDistToPlayer) / dt) : 0.0f;
    boss.prevDistToPlayer = dist;
    float f0 = Clamp(dDistDt / 180.0f, -1.0f, 1.0f);
    float f1 = Clamp((player.vel.y * static_cast<float>(player.gravDir)) / 360.0f, -1.0f, 1.0f);
    float f2 = (pCx < boss.arenaLeftX + 24.0f || pCx > boss.arenaRightX + boss.w - 24.0f) ? 1.0f : 0.0f;

    int frontTx = FastFloor((pCx + static_cast<float>(player.facing) * 14.0f) / static_cast<float>(TILE_SIZE));
    float supportProbeY = (player.gravDir > 0) ? (player.pos.y + player.h + 4.0f) : (player.pos.y - 4.0f);
    int belowTy = FastFloor(supportProbeY / static_cast<float>(TILE_SIZE));
    bool edgeAhead = player.onGround && !map.IsSolidFor(frontTx, belowTy, 0u, player.gravDir) && !map.IsOneWay(frontTx, belowTy);
    float f3 = (edgeAhead || AbsF(pCy - boss.waterLineY) < 20.0f) ? 1.0f : 0.0f;
    float f4 = player.inWater ? 1.0f : 0.0f;

    bool behind = (dx * static_cast<float>(boss.facing) < -4.0f);
    bool overhead = (player.gravDir < 0) || (pCy < bCy - 48.0f && AbsF(dx) < 60.0f);
    float f5 = (behind || overhead) ? 1.0f : 0.0f;

    const float feat[6] = {f0, f1, f2, f3, f4, f5};

    int bestClass = 0;
    float bestScore = -1e9f;
    for (int c = 0; c < 4; ++c) {
        float s = kIntentBias[c];
        for (int j = 0; j < 6; ++j) s += kIntentWeights[c][j] * feat[j];
        if (c == INTENT_PREPARE_JUMP && boss.predNextAct == PA_JUMP) s += 0.45f;
        if (c == INTENT_FLANK && (boss.predNextAct == PA_FLIP || boss.predNextAct == PA_DIVE)) s += 0.45f;
        boss.intentScores[c] = s;
        if (s > bestScore) {
            bestScore = s;
            bestClass = c;
        }
    }
    boss.intent = static_cast<PlayerIntent>(bestClass);
    return boss.intent;
}

Vec2 PredictPlayerPosition3Role(
    const BossState& boss,
    const PlayerState& player,
    const RoleDef& role,
    float leadTimeSec
) noexcept {
    float x = player.pos.x + player.w * 0.5f;
    float y = player.pos.y + player.h * 0.5f;
    float vx = player.vel.x;
    float vy = player.vel.y;

    if (player.inWater || ((role.abil & kSwim) && boss.predNextAct == PA_DIVE)) {
        int ticks = Clamp(static_cast<int>(leadTimeSec * 60.0f), 1, 36);
        float simY = y;
        float simVy = vy;
        float gravW = PhysConst::GRAV_FALL * role.gravScale;
        for (int t = 0; t < ticks; ++t) {
            simVy = (simVy + gravW * FIXED_DT) * PhysConst::WATER_DRAG_TICK;
            simY += simVy * FIXED_DT;
            if (simY < boss.waterLineY) {
                simY = boss.waterLineY - 8.0f;
                break;
            }
        }
        float simX = Clamp(x + vx * leadTimeSec * 0.90f, boss.arenaLeftX, boss.arenaRightX + boss.w);
        return {simX, Clamp(simY, boss.ceilingY, boss.waterLineY + 64.0f)};
    }

    int8_t predG = player.gravDir;
    if ((role.abil & kFlipGrav) && boss.predNextAct == PA_FLIP && boss.predNextProb > 0.25f) {
        predG = static_cast<int8_t>(-player.gravDir);
        vy = 0.0f;
    }
    if (predG < 0) {
        float simX = Clamp(x + vx * leadTimeSec, boss.arenaLeftX, boss.arenaRightX + boss.w);
        float simY = y + vy * leadTimeSec - 0.5f * PhysConst::GRAV_FALL * leadTimeSec * leadTimeSec;
        simY = Clamp(simY, boss.ceilingY + 8.0f, boss.floorY);
        return {simX, simY};
    }

    if (player.onGround && boss.predNextAct == PA_JUMP && boss.predNextProb > 0.26f) {
        vy = -role.jumpSpeed * 0.85f;
    }
    float g = (vy < 0.0f) ? PhysConst::GRAV_RISE : PhysConst::GRAV_FALL;
    float simX = Clamp(x + vx * leadTimeSec, boss.arenaLeftX, boss.arenaRightX + boss.w);
    float simY = y + vy * leadTimeSec + 0.5f * g * leadTimeSec * leadTimeSec;
    simY = Clamp(simY, boss.ceilingY + 8.0f, boss.floorY);
    return {simX, simY};
}

void ComputeBossLocalConv(
    const BossState& boss,
    const PlayerState& target,
    const TileMap& map,
    const EntityPool& entities,
    const BossNetQuantized& net,
    float outFeat[BossNetQuantized::CONV_OUT_C],
    Vec2& outThreatDelta,
    bool& outThreatLow,
    bool& outHasThreat,
    const uint8_t* entityOwners,
    uint8_t selfOwnerId
) noexcept {
    constexpr float kInvTile = 1.0f / static_cast<float>(TILE_SIZE);
    float bCx = boss.pos.x + boss.w * 0.5f;
    float bCy = boss.pos.y + boss.h * 0.5f;
    float tCx = target.pos.x + target.w * 0.5f;
    float tCy = target.pos.y + target.h * 0.5f;

    int cTx = FastFloor(((bCx + tCx) * 0.5f) * kInvTile);
    int cTy = FastFloor(((bCy + tCy) * 0.5f) * kInvTile);
    if (map.width >= 9)  cTx = Clamp(cTx, 4, map.width - 5);
    if (map.height >= 7) cTy = Clamp(cTy, 3, map.height - 4);
    int x0 = cTx - 4;
    int y0 = cTy - 3;

    int8_t patch[4][7][9];
    std::memset(patch, 0, sizeof(patch));

    const int mapW = map.width;
    const int mapH = map.height;
    const uint8_t* const basePtr = map.baseTiles;
    for (int gy = 0; gy < 7; ++gy) {
        const int ty = y0 + gy;
        if (static_cast<unsigned>(ty) >= static_cast<unsigned>(mapH)) {
            for (int gx = 0; gx < 9; ++gx) patch[0][gy][gx] = 2;
            continue;
        }
        const int rowOff = ty * mapW;
        for (int gx = 0; gx < 9; ++gx) {
            const int tx = x0 + gx;
            if (static_cast<unsigned>(tx) >= static_cast<unsigned>(mapW)) {
                patch[0][gy][gx] = 2;
                continue;
            }
            const uint8_t b = basePtr[rowOff + tx];
            if (b == TILE_EMPTY) continue;
            if (b == TILE_SOLID || b == TILE_GRASS || b == TILE_BOUNDARY) {
                patch[0][gy][gx] = 2;
                continue;
            }
            if (b == TILE_WATER) {
                patch[1][gy][gx] = 2;
                continue;
            }
            if (b == TILE_CURRENT_R) { patch[1][gy][gx] = 3; continue; }
            if (b == TILE_CURRENT_L) { patch[1][gy][gx] = 1; continue; }
            if (b == TILE_SPIKE_UP)  { patch[0][gy][gx] = 2; patch[2][gy][gx] = +2; continue; }
            if (b == TILE_SPIKE_DOWN){ patch[0][gy][gx] = 2; patch[2][gy][gx] = -2; continue; }
            if (b == TILE_ONEWAY) {
                patch[0][gy][gx] = 1;
            } else if (map.IsSolidFor(tx, ty, 0u, 1)) {
                patch[0][gy][gx] = 2;
            }
            if (map.IsWater(tx, ty, kSwim)) patch[1][gy][gx] = 2;
        }
    }

    int tgx = FastFloor(tCx * kInvTile) - x0;
    int tgy = FastFloor(tCy * kInvTile) - y0;
    if (tgx >= 0 && tgx < 9 && tgy >= 0 && tgy < 7) patch[3][tgy][tgx] = 3;

    int bgx = FastFloor(bCx * kInvTile) - x0;
    int bgy = FastFloor(bCy * kInvTile) - y0;
    if (bgx >= 0 && bgx < 9 && bgy >= 0 && bgy < 7) patch[3][bgy][bgx] = -3;

    outThreatDelta = {0.0f, 0.0f};
    outThreatLow = false;
    outHasThreat = false;
    float bestThreatDist = 9999.0f;

    for (uint16_t i = 0; i < entities.activeCount; ++i) {
        uint16_t id = entities.denseList[i];
        if (!entities.active[id] || (entities.flags[id] & EFLAG_SQUASHED)) continue;

        float ex = entities.posX[id] + entities.w[id] * 0.5f;
        float ey = entities.posY[id] + entities.h[id] * 0.5f;
        int egx = FastFloor(ex * kInvTile) - x0;
        int egy = FastFloor(ey * kInvTile) - y0;

        bool isThreat = IsThreatEntity(entities, id, entityOwners, selfOwnerId);
        if (entities.kind[id] == ENT_BOSS_SHOT && (entities.flags[id] & EFLAG_BOSS_BARRIER)) {
            if (egx >= 0 && egx < 9) {
                int yStartRaw = FastFloor(entities.posY[id] * kInvTile) - y0;
                int yEndRaw   = FastFloor((entities.posY[id] + entities.h[id]) * kInvTile) - y0;
                if (yEndRaw >= 0 && yStartRaw <= 6) {
                    int yStart = Clamp(yStartRaw, 0, 6);
                    int yEnd   = Clamp(yEndRaw, 0, 6);
                    for (int gy = yStart; gy <= yEnd; ++gy) patch[2][gy][egx] = 3;
                }
            }
        }
        if (egx >= 0 && egx < 9 && egy >= 0 && egy < 7) {
            int cur = patch[3][egy][egx] + (isThreat ? 2 : -1);
            patch[3][egy][egx] = static_cast<int8_t>(Clamp(cur, -4, 4));
        }

        if (isThreat) {
            float ddx = ex - bCx;
            float ddy = ey - bCy;
            bool isBar = (entities.kind[id] == ENT_BOSS_SHOT && (entities.flags[id] & EFLAG_BOSS_BARRIER));
            bool approaching = isBar
                ? (AbsF(ddx) < 42.0f && AbsF(ddy) < 56.0f)
                : (AbsF(ddx) < 155.0f && AbsF(ddy) < 68.0f && (ddx * entities.velX[id] < 24.0f));
            if (approaching) {
                float d = AbsF(ddx) + AbsF(ddy) * 0.7f;
                if (d < bestThreatDist) {
                    bestThreatDist = d;
                    outHasThreat = true;
                    outThreatDelta = {ddx, ddy};
                    outThreatLow = (!isBar && ey >= bCy - 14.0f && ey <= boss.floorY + 8.0f && AbsF(entities.velX[id]) > 25.0f);
                }
            }
        }
    }

    float dw[4][5][7];
    const float sDw = net.sDw;
#if DINO_BOSS_SSE2
    if (sDw >= 0.0f) {
        const __m128i vZero16 = _mm_setzero_si128();
        const __m128  vScale  = _mm_set1_ps(sDw);
        alignas(16) int16_t p16[7][16];
        for (int c = 0; c < 4; ++c) {
            const int8_t* kw = net.dwW[c];
            const __m128i vKb = _mm_set1_epi16(static_cast<int16_t>(net.dwB[c]));
            const __m128i vK0 = _mm_set1_epi16(static_cast<int16_t>(kw[0]));
            const __m128i vK1 = _mm_set1_epi16(static_cast<int16_t>(kw[1]));
            const __m128i vK2 = _mm_set1_epi16(static_cast<int16_t>(kw[2]));
            const __m128i vK3 = _mm_set1_epi16(static_cast<int16_t>(kw[3]));
            const __m128i vK4 = _mm_set1_epi16(static_cast<int16_t>(kw[4]));
            const __m128i vK5 = _mm_set1_epi16(static_cast<int16_t>(kw[5]));
            const __m128i vK6 = _mm_set1_epi16(static_cast<int16_t>(kw[6]));
            const __m128i vK7 = _mm_set1_epi16(static_cast<int16_t>(kw[7]));
            const __m128i vK8 = _mm_set1_epi16(static_cast<int16_t>(kw[8]));
            for (int ry = 0; ry < 7; ++ry) {
                for (int rx = 0; rx < 9; ++rx) p16[ry][rx] = static_cast<int16_t>(patch[c][ry][rx]);
                p16[ry][9] = 0;
            }
            for (int y = 0; y < 5; ++y) {
                __m128i acc = vKb;
                acc = _mm_add_epi16(acc, _mm_mullo_epi16(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p16[y + 0] + 0)), vK0));
                acc = _mm_add_epi16(acc, _mm_mullo_epi16(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p16[y + 0] + 1)), vK1));
                acc = _mm_add_epi16(acc, _mm_mullo_epi16(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p16[y + 0] + 2)), vK2));
                acc = _mm_add_epi16(acc, _mm_mullo_epi16(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p16[y + 1] + 0)), vK3));
                acc = _mm_add_epi16(acc, _mm_mullo_epi16(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p16[y + 1] + 1)), vK4));
                acc = _mm_add_epi16(acc, _mm_mullo_epi16(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p16[y + 1] + 2)), vK5));
                acc = _mm_add_epi16(acc, _mm_mullo_epi16(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p16[y + 2] + 0)), vK6));
                acc = _mm_add_epi16(acc, _mm_mullo_epi16(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p16[y + 2] + 1)), vK7));
                acc = _mm_add_epi16(acc, _mm_mullo_epi16(_mm_loadu_si128(reinterpret_cast<const __m128i*>(p16[y + 2] + 2)), vK8));
                acc = _mm_max_epi16(acc, vZero16);
                const __m128 fLo = _mm_mul_ps(_mm_cvtepi32_ps(_mm_unpacklo_epi16(acc, vZero16)), vScale);
                const __m128 fHi = _mm_mul_ps(_mm_cvtepi32_ps(_mm_unpackhi_epi16(acc, vZero16)), vScale);
                alignas(16) float tmp[8];
                _mm_store_ps(tmp,     fLo);
                _mm_store_ps(tmp + 4, fHi);
                std::memcpy(dw[c][y], tmp, 7 * sizeof(float));
            }
        }
    } else
#endif
    {
        for (int c = 0; c < 4; ++c) {
            const int8_t* kw = net.dwW[c];
            const int kb = static_cast<int>(net.dwB[c]);
            for (int y = 0; y < 5; ++y) {
                for (int x = 0; x < 7; ++x) {
                    int acc = kb
                        + patch[c][y + 0][x + 0] * kw[0] + patch[c][y + 0][x + 1] * kw[1] + patch[c][y + 0][x + 2] * kw[2]
                        + patch[c][y + 1][x + 0] * kw[3] + patch[c][y + 1][x + 1] * kw[4] + patch[c][y + 1][x + 2] * kw[5]
                        + patch[c][y + 2][x + 0] * kw[6] + patch[c][y + 2][x + 1] * kw[7] + patch[c][y + 2][x + 2] * kw[8];
                    dw[c][y][x] = ReLU(static_cast<float>(acc) * sDw);
                }
            }
        }
    }

    const float sPw = net.sPw;
    for (int oc = 0; oc < BossNetQuantized::CONV_OUT_C; ++oc) {
        const float w[4] = {
            static_cast<float>(net.pwW[oc][0]) * sPw,
            static_cast<float>(net.pwW[oc][1]) * sPw,
            static_cast<float>(net.pwW[oc][2]) * sPw,
            static_cast<float>(net.pwW[oc][3]) * sPw
        };
        int nzIdx[4];
        int nzCnt = 0;
        for (int c = 0; c < 4; ++c) {
            if (net.pwW[oc][c] != 0) nzIdx[nzCnt++] = c;
        }
        const float b = static_cast<float>(net.pwB[oc]) * sPw;

        auto evalCell = [&](int y, int x) noexcept -> float {
            float v = b;
            for (int k = 0; k < nzCnt; ++k) {
                int c = nzIdx[k];
                v += dw[c][y][x] * w[c];
            }
            return (v > 0.0f) ? v : 0.0f;
        };

        float sum = 0.0f;
        if (oc < 4) {
            for (int y = 0; y < 5; ++y) {
                for (int x = 0; x < 7; ++x) sum += evalCell(y, x);
            }
            outFeat[oc] = HardTanh(sum * (1.0f / 35.0f));
        } else if (oc < 6) {
            for (int y = 0; y < 5; ++y) {
                for (int x = 0; x <= 2; ++x) sum -= evalCell(y, x);
                for (int x = 4; x < 7; ++x)  sum += evalCell(y, x);
            }
            outFeat[oc] = HardTanh(sum * (1.0f / 15.0f));
        } else {
            for (int y = 0; y <= 1; ++y) {
                for (int x = 0; x < 7; ++x) sum += evalCell(y, x);
            }
            for (int y = 3; y < 5; ++y) {
                for (int x = 0; x < 7; ++x) sum -= evalCell(y, x);
            }
            outFeat[oc] = HardTanh(sum * (1.0f / 14.0f));
        }
    }
}

namespace {

inline float EvaluateCandidateWithSnap(
    const SimSnap& snap,
    const BossState& boss,
    const PlayerState& target,
    const RoleDef& role,
    const SimTileGrid& tg,
    const BossNetQuantized& net,
    BossMove candMove,
    Vec2 candAimTarget,
    int8_t lockdownGravOverride
) noexcept {
    float teleSec = (boss.arenaPhase >= 3) ? (kTunedBossWeights.telegraphSec * 0.80f) : kTunedBossWeights.telegraphSec;
    bool drySwimmer = (!target.inWater && ((role.abil & kSwim) != 0));
    float sHabit = RunRolloutTrajectory12(snap, boss, tg, net, candMove, candAimTarget, lockdownGravOverride, teleSec, false, false);
    float sEvade = RunRolloutTrajectory12(snap, boss, tg, net, candMove, candAimTarget, lockdownGravOverride, teleSec, true, drySwimmer);
    return 0.55f * sHabit + 0.45f * sEvade;
}

inline float EvaluateComboWithSnap(
    const SimSnap& snap,
    const BossState& boss,
    const PlayerState& target,
    const RoleDef& role,
    const SimTileGrid& tg,
    const BossNetQuantized& net,
    BossMove move1,
    Vec2 aim1,
    int8_t lockGrav1,
    BossMove move2,
    Vec2& outAim2,
    int8_t& outLockGrav2
) noexcept {
    float teleSec = kTunedBossWeights.telegraphSec * 0.80f;
    bool drySwimmer = (!target.inWater && ((role.abil & kSwim) != 0));
    Vec2 a2Hab{}, a2Ev{};
    int8_t lgHab = target.gravDir, lgEv = target.gravDir;
    float sHabit = RunJointComboRollout12(snap, boss, tg, net, move1, aim1, lockGrav1, move2, teleSec, false, a2Hab, lgHab, false);
    float sEvade = RunJointComboRollout12(snap, boss, tg, net, move1, aim1, lockGrav1, move2, teleSec, true,  a2Ev,  lgEv, drySwimmer);
    outAim2      = a2Ev;
    outLockGrav2 = lgEv;
    return 0.50f * sHabit + 0.50f * sEvade;
}

} // namespace

float EvaluateBossCandidateRollout12(
    const BossState& boss,
    const PlayerState& target,
    const RoleDef& role,
    const TileMap& map,
    const EntityPool& entities,
    const BossNetQuantized& net,
    BossMove candMove,
    Vec2 candAimTarget,
    const uint8_t* entityOwners,
    uint8_t selfOwnerId,
    int8_t lockdownGravOverride
) noexcept {
    SimSnap snap = BuildInitialSimSnap(boss, target, role, entities, entityOwners, selfOwnerId);
    SimTileGrid tg;
    tg.Bake(map, role.abil);
    return EvaluateCandidateWithSnap(snap, boss, target, role, tg, net, candMove, candAimTarget, lockdownGravOverride);
}

float EvaluateBossComboRollout12(
    const BossState& boss,
    const PlayerState& target,
    const RoleDef& role,
    const TileMap& map,
    const EntityPool& entities,
    const BossNetQuantized& net,
    BossMove move1,
    Vec2 aim1,
    int8_t lockGrav1,
    BossMove move2,
    Vec2& outAim2,
    int8_t& outLockGrav2,
    const uint8_t* entityOwners,
    uint8_t selfOwnerId
) noexcept {
    SimSnap snap = BuildInitialSimSnap(boss, target, role, entities, entityOwners, selfOwnerId);
    SimTileGrid tg;
    tg.Bake(map, role.abil);
    return EvaluateComboWithSnap(snap, boss, target, role, tg, net, move1, aim1, lockGrav1, move2, outAim2, outLockGrav2);
}

namespace {

void RunHybridNetworkStep(
    BossState& boss,
    const PlayerState& target,
    const TileMap& map,
    const EntityPool& entities,
    const BossNetQuantized& net,
    bool updateMemory,
    bool computeMoveHead,
    float outMovePrior[BM_COUNT],
    Vec2& outThreatDelta,
    bool& outThreatLow,
    bool& outHasThreat,
    const uint8_t* entityOwners,
    uint8_t selfOwnerId
) noexcept {
    ComputeBossLocalConv(boss, target, map, entities, net, boss.convFeat,
                         outThreatDelta, outThreatLow, outHasThreat, entityOwners, selfOwnerId);

    float bCx = boss.pos.x + boss.w * 0.5f;
    float bCy = boss.pos.y + boss.h * 0.5f;
    float tCx = target.pos.x + target.w * 0.5f;
    float tCy = target.pos.y + target.h * 0.5f;
    float midArenaX = (boss.arenaLeftX + boss.arenaRightX + boss.w) * 0.5f;

    // 32-dim feature vector (x[17] encodes player weapon readiness).
    float x[BossNetQuantized::IN_DIM];
    for (int i = 0; i < 8; ++i) x[i] = boss.convFeat[i];
    x[8]  = Clamp((tCx - bCx) / 220.0f, -1.0f, 1.0f);
    x[9]  = Clamp((tCy - bCy) / 140.0f, -1.0f, 1.0f);
    x[10] = Clamp(target.vel.x / 200.0f, -1.0f, 1.0f);
    x[11] = Clamp(target.vel.y / 350.0f, -1.0f, 1.0f);
    x[12] = Clamp((bCx - midArenaX) / 180.0f, -1.0f, 1.0f);
    x[13] = Clamp(static_cast<float>(boss.hp) / static_cast<float>(MaxVal(1, boss.maxHp)), 0.0f, 1.0f);
    x[14] = static_cast<float>(boss.arenaPhase - 1) * 0.5f;
    x[15] = target.inWater ? 1.0f : 0.0f;
    x[16] = (target.gravDir < 0) ? 1.0f : 0.0f;
    x[17] = target.hasWeapon ? Clamp(1.0f - target.weaponCooldown, 0.0f, 1.0f) : -1.0f;
    x[18] = outHasThreat ? Clamp(outThreatDelta.x / 150.0f, -1.0f, 1.0f) : 0.0f;
    x[19] = outHasThreat ? (outThreatLow ? 1.0f : -1.0f) : 0.0f;
    for (int c = 0; c < 4; ++c) x[20 + c] = Clamp(boss.intentScores[c] * 0.35f, -1.0f, 1.0f);
    for (int m = 0; m < BM_COUNT; ++m) x[24 + m] = Clamp(boss.moveHitEma[m], -1.0f, 1.0f);

    const bool isFastCalibrated = (&net == &kCalibratedBossNet);
    if (updateMemory) {
        float cat[BossNetQuantized::GRU_CAT];
        for (int i = 0; i < BossNetQuantized::IN_DIM; ++i) cat[i] = x[i];
        for (int i = 0; i < BossNetQuantized::GRU_H;  ++i) cat[BossNetQuantized::IN_DIM + i] = boss.gruH[i];

        float newH[BossNetQuantized::GRU_H];
        const float sGru = net.sGru;
        if (isFastCalibrated) {
            // Compile-time CSR sparse GRU (168 MACs vs 2,304 MACs, ascending index order -> 100% IEEE-754 bit-exact).
            for (int i = 0; i < BossNetQuantized::GRU_H; ++i) {
                float az = static_cast<float>(net.gruBz[i]);
                for (uint16_t k = kFastBossNet.wzOff[i]; k < kFastBossNet.wzOff[i + 1]; ++k) {
                    az += static_cast<float>(kFastBossNet.wzVal[k]) * cat[kFastBossNet.wzIdx[k]];
                }
                float ar = static_cast<float>(net.gruBr[i]);
                for (uint16_t k = kFastBossNet.wrOff[i]; k < kFastBossNet.wrOff[i + 1]; ++k) {
                    ar += static_cast<float>(kFastBossNet.wrVal[k]) * cat[kFastBossNet.wrIdx[k]];
                }
                float z = HardSigmoid(az * sGru);
                float r = HardSigmoid(ar * sGru);

                float ag = static_cast<float>(net.gruBg[i]);
                for (uint16_t k = kFastBossNet.wgxOff[i]; k < kFastBossNet.wgxOff[i + 1]; ++k) {
                    ag += static_cast<float>(kFastBossNet.wgxVal[k]) * x[kFastBossNet.wgxIdx[k]];
                }
                for (uint16_t k = kFastBossNet.wghOff[i]; k < kFastBossNet.wghOff[i + 1]; ++k) {
                    ag += static_cast<float>(kFastBossNet.wghVal[k]) * (r * boss.gruH[kFastBossNet.wghIdx[k]]);
                }
                float g = HardTanh(ag * sGru);
                newH[i] = (1.0f - z) * boss.gruH[i] + z * g;
            }
        } else {
            for (int i = 0; i < BossNetQuantized::GRU_H; ++i) {
                float az = static_cast<float>(net.gruBz[i]);
                float ar = static_cast<float>(net.gruBr[i]);
                for (int j = 0; j < BossNetQuantized::GRU_CAT; ++j) {
                    az += static_cast<float>(net.gruWz[i][j]) * cat[j];
                    ar += static_cast<float>(net.gruWr[i][j]) * cat[j];
                }
                float z = HardSigmoid(az * sGru);
                float r = HardSigmoid(ar * sGru);

                float ag = static_cast<float>(net.gruBg[i]);
                for (int j = 0; j < BossNetQuantized::IN_DIM; ++j) {
                    ag += static_cast<float>(net.gruWg[i][j]) * x[j];
                }
                for (int j = 0; j < BossNetQuantized::GRU_H; ++j) {
                    ag += static_cast<float>(net.gruWg[i][BossNetQuantized::IN_DIM + j]) * (r * boss.gruH[j]);
                }
                float g = HardTanh(ag * sGru);
                newH[i] = (1.0f - z) * boss.gruH[i] + z * g;
            }
        }
        std::memcpy(boss.gruH, newH, sizeof(newH));
    }

    float mlpIn[BossNetQuantized::MLP_IN];
    for (int i = 0; i < 16; ++i) mlpIn[i] = boss.gruH[i];
    for (int i = 0; i < 16; ++i) mlpIn[16 + i] = x[8 + i];

    alignas(16) float hid[BossNetQuantized::MLP_H];
    const float sMlp = net.sMlp;
#if DINO_BOSS_SSE2
    if (isFastCalibrated) {
        // Vertical 4-row SSE2 (exact left-to-right j=0..31 IEEE-754 mulps+addps order, NO FMA -> 100% bit-exact!).
        __m128 acc0 = _mm_load_ps(kFastBossNet.mlpB + 0);
        __m128 acc1 = _mm_load_ps(kFastBossNet.mlpB + 4);
        __m128 acc2 = _mm_load_ps(kFastBossNet.mlpB + 8);
        __m128 acc3 = _mm_load_ps(kFastBossNet.mlpB + 12);
        __m128 acc4 = _mm_load_ps(kFastBossNet.mlpB + 16);
        __m128 acc5 = _mm_load_ps(kFastBossNet.mlpB + 20);
        for (int j = 0; j < BossNetQuantized::MLP_IN; ++j) {
            const __m128 vx = _mm_set1_ps(mlpIn[j]);
            const float* wj = kFastBossNet.mlpT[j];
            acc0 = _mm_add_ps(acc0, _mm_mul_ps(_mm_load_ps(wj + 0),  vx));
            acc1 = _mm_add_ps(acc1, _mm_mul_ps(_mm_load_ps(wj + 4),  vx));
            acc2 = _mm_add_ps(acc2, _mm_mul_ps(_mm_load_ps(wj + 8),  vx));
            acc3 = _mm_add_ps(acc3, _mm_mul_ps(_mm_load_ps(wj + 12), vx));
            acc4 = _mm_add_ps(acc4, _mm_mul_ps(_mm_load_ps(wj + 16), vx));
            acc5 = _mm_add_ps(acc5, _mm_mul_ps(_mm_load_ps(wj + 20), vx));
        }
        const __m128 vScale = _mm_set1_ps(sMlp);
        const __m128 vZero  = _mm_setzero_ps();
        _mm_store_ps(hid + 0,  _mm_max_ps(_mm_mul_ps(acc0, vScale), vZero));
        _mm_store_ps(hid + 4,  _mm_max_ps(_mm_mul_ps(acc1, vScale), vZero));
        _mm_store_ps(hid + 8,  _mm_max_ps(_mm_mul_ps(acc2, vScale), vZero));
        _mm_store_ps(hid + 12, _mm_max_ps(_mm_mul_ps(acc3, vScale), vZero));
        _mm_store_ps(hid + 16, _mm_max_ps(_mm_mul_ps(acc4, vScale), vZero));
        _mm_store_ps(hid + 20, _mm_max_ps(_mm_mul_ps(acc5, vScale), vZero));
    } else
#endif
    {
        for (int h = 0; h < BossNetQuantized::MLP_H; ++h) {
            float a = static_cast<float>(net.mlpB[h]);
            for (int j = 0; j < BossNetQuantized::MLP_IN; ++j) {
                a += static_cast<float>(net.mlpW[h][j]) * mlpIn[j];
            }
            hid[h] = ReLU(a * sMlp);
        }
    }

    alignas(16) float posOut[4];
    const float sPos = net.sPos;
#if DINO_BOSS_SSE2
    if (isFastCalibrated) {
        __m128 pAcc = _mm_load_ps(kFastBossNet.posB);
        for (int h = 0; h < BossNetQuantized::MLP_H; ++h) {
            pAcc = _mm_add_ps(pAcc, _mm_mul_ps(_mm_load_ps(kFastBossNet.posT[h]), _mm_set1_ps(hid[h])));
        }
        _mm_store_ps(posOut, _mm_mul_ps(pAcc, _mm_set1_ps(sPos)));
    } else
#endif
    {
        for (int o = 0; o < BossNetQuantized::POS_OUT; ++o) {
            float a = static_cast<float>(net.posB[o]);
            for (int h = 0; h < BossNetQuantized::MLP_H; ++h) a += static_cast<float>(net.posW[o][h]) * hid[h];
            posOut[o] = a * sPos;
        }
    }
    boss.navVelCmd   = HardTanh(posOut[0]) * (boss.arenaPhase >= 3 ? 98.0f : 82.0f);
    boss.navDodgeCmd = HardSigmoid(posOut[1]);
    boss.navAggroCmd = HardSigmoid(posOut[2]);

    if (computeMoveHead) {
        alignas(16) float actOut[12];
        const float sAct = net.sAct;
#if DINO_BOSS_SSE2
        if (isFastCalibrated) {
            __m128 a0 = _mm_load_ps(kFastBossNet.actB + 0);
            __m128 a1 = _mm_load_ps(kFastBossNet.actB + 4);
            __m128 a2 = _mm_load_ps(kFastBossNet.actB + 8);
            for (int h = 0; h < BossNetQuantized::MLP_H; ++h) {
                const __m128 vh = _mm_set1_ps(hid[h]);
                const float* wh = kFastBossNet.actT[h];
                a0 = _mm_add_ps(a0, _mm_mul_ps(_mm_load_ps(wh + 0), vh));
                a1 = _mm_add_ps(a1, _mm_mul_ps(_mm_load_ps(wh + 4), vh));
                a2 = _mm_add_ps(a2, _mm_mul_ps(_mm_load_ps(wh + 8), vh));
            }
            const __m128 vSa = _mm_set1_ps(sAct);
            _mm_store_ps(actOut + 0, _mm_mul_ps(a0, vSa));
            _mm_store_ps(actOut + 4, _mm_mul_ps(a1, vSa));
            _mm_store_ps(actOut + 8, _mm_mul_ps(a2, vSa));
        } else
#endif
        {
            for (int o = 0; o < BossNetQuantized::ACT_OUT; ++o) {
                float a = static_cast<float>(net.actB[o]);
                for (int h = 0; h < BossNetQuantized::MLP_H; ++h) a += static_cast<float>(net.actW[o][h]) * hid[h];
                actOut[o] = a * sAct;
            }
        }
        for (int m = 0; m < BM_COUNT; ++m) outMovePrior[m] = actOut[m];
        boss.aimLeadScale = Clamp(1.0f + HardTanh(actOut[8]) * 0.45f, 0.55f, 1.45f);
        boss.aimOffsetY   = HardTanh(actOut[9]) * 18.0f;
    }
}

// Picks 2 complementary follow-up moves for Move 1 during Phase 2/3 combos.
void GetComboFollowUps(BossMove move1, bool inWater, bool flipRole, int activeMinions, BossMove out2[2]) noexcept {
    if (inWater) {
        out2[0] = (move1 == BM_DEPTH_CHARGE) ? BM_ARENA_LOCKDOWN : BM_DEPTH_CHARGE;
        out2[1] = (move1 == BM_ANTI_AIR_ARC) ? BM_SUMMON_MINIONS : BM_ANTI_AIR_ARC;
        if (out2[1] == BM_SUMMON_MINIONS && activeMinions >= 3) out2[1] = BM_ARENA_LOCKDOWN;
        return;
    }
    if (flipRole) {
        switch (move1) {
            case BM_CEILING_BEAM:   out2[0] = BM_ANTI_AIR_ARC;  out2[1] = BM_DASH_CHARGE; break;
            case BM_SHOCKWAVE:      out2[0] = BM_ANTI_AIR_ARC;  out2[1] = BM_CEILING_BEAM; break;
            case BM_ARENA_LOCKDOWN: out2[0] = BM_ANTI_AIR_ARC;  out2[1] = BM_SHOCKWAVE; break;
            case BM_ANTI_AIR_ARC:   out2[0] = BM_CEILING_BEAM;  out2[1] = BM_ARENA_LOCKDOWN; break;
            case BM_METEOR_LEAP:    out2[0] = BM_ANTI_AIR_ARC;  out2[1] = BM_ARENA_LOCKDOWN; break;
            default:                out2[0] = BM_ANTI_AIR_ARC;  out2[1] = BM_CEILING_BEAM; break;
        }
        return;
    }
    switch (move1) {
        case BM_ARENA_LOCKDOWN: out2[0] = BM_SHOCKWAVE;     out2[1] = BM_ANTI_AIR_ARC; break;
        case BM_CEILING_BEAM:   out2[0] = BM_DASH_CHARGE;   out2[1] = BM_SHOCKWAVE; break;
        case BM_SHOCKWAVE:      out2[0] = BM_ANTI_AIR_ARC;  out2[1] = BM_METEOR_LEAP; break;
        case BM_DASH_CHARGE:    out2[0] = BM_SHOCKWAVE;     out2[1] = BM_ANTI_AIR_ARC; break;
        case BM_METEOR_LEAP:    out2[0] = BM_SHOCKWAVE;     out2[1] = BM_ARENA_LOCKDOWN; break;
        case BM_ANTI_AIR_ARC:   out2[0] = BM_DASH_CHARGE;   out2[1] = BM_ARENA_LOCKDOWN; break;
        default:                out2[0] = BM_ANTI_AIR_ARC;  out2[1] = BM_SHOCKWAVE; break;
    }
}

} // namespace

BossEvents StepBossAI(
    BossState& boss,
    const PlayerState& player,
    const InputState& playerInput,
    const RoleDef& role,
    TileMap& map,
    EntityPool& entities,
    SeededRng& rng,
    float dt,
    const BossAiWeights* customWeights,
    const BossNetQuantized* customNet,
    const uint8_t* entityOwners,
    uint8_t selfOwnerId
) noexcept {
    BossEvents ev;
    if (!boss.active || boss.defeated) return ev;

    const bool useHybrid = (boss.aiMode == BOSS_AI_HYBRID_NN);
    const BossAiWeights& W = customWeights ? *customWeights : (useHybrid ? kTunedBossWeights : kLegacyBossWeights);
    const BossNetQuantized& net = GetActiveBossNet(customNet);

    ApplyBossArenaPhase(boss, map, ev);

    boss.prevPos = boss.pos;
    boss.tailPhase = static_cast<uint16_t>(boss.tailPhase + (boss.arenaPhase >= 3 ? 5u : 3u));
    if (boss.hurtTimer > 0.0f)     boss.hurtTimer     = MaxVal(0.0f, boss.hurtTimer - dt);
    if (boss.invulnTimer > 0.0f)   boss.invulnTimer   = MaxVal(0.0f, boss.invulnTimer - dt);
    if (boss.dodgeCooldown > 0.0f) boss.dodgeCooldown = MaxVal(0.0f, boss.dodgeCooldown - dt);
    if (boss.moveEvalTimer > 0.0f) {
        boss.moveEvalTimer = MaxVal(0.0f, boss.moveEvalTimer - dt);
        if (boss.lastScoredMove < BM_COUNT) {
            boss.moveHitEma[boss.lastScoredMove] *= 0.996f;
        }
    }

    PlayerAction8 act = DiscretizePlayerAction(player, playerInput);
    UpdateBossMarkov(boss, act);
    ClassifyPlayerIntent(boss, player, map, dt);

    const bool keepCommittedAim = (boss.phase == BPHASE_TELEGRAPH) ||
                                  (boss.phase == BPHASE_EXECUTE && !boss.moveFired);
    if (useHybrid && boss.aimMirrorFlip && (role.abil & kFlipGrav) && keepCommittedAim) {
        // Track mirrored intercept through telegraph and the exact execute firing tick.
        int8_t mg = boss.activeLockdownGrav;
        if (player.gravDir != boss.activeLockdownGrav) {
            boss.predictedTarget = ComputeMirroredFlipTarget(boss, player, 0.32f * boss.aimLeadScale, mg);
        } else {
            boss.predictedTarget = PredictPlayerPosition3Role(boss, player, role, 0.28f * boss.aimLeadScale);
        }
    } else if (useHybrid && keepCommittedAim && boss.comboStep > 0) {
        // Keep Rollout-computed queuedComboAim through the short telegraph and firing tick.
    } else {
        float leadTime = useHybrid ? (0.36f * boss.aimLeadScale) : 0.36f;
        boss.predictedTarget = PredictPlayerPosition3Role(boss, player, role, leadTime);
        if (useHybrid) {
            boss.predictedTarget.y = Clamp(boss.predictedTarget.y + boss.aimOffsetY,
                                           boss.ceilingY + 6.0f, boss.waterLineY + 60.0f);
        }
    }

    float pCx = player.pos.x + player.w * 0.5f;
    float pCy = player.pos.y + player.h * 0.5f;
    float bCx = boss.pos.x + boss.w * 0.5f;
    float bCy = boss.pos.y + boss.h * 0.5f;

    // Hybrid Conv/GRU step runs at 15 Hz plus imminent-shot wake.
    Vec2 threatDelta = {0.0f, 0.0f};
    bool threatLow = false;
    bool hasThreat = false;
    float unusedPrior[BM_COUNT] = {};
    const bool shotImminent = player.hasWeapon && (player.weaponCooldown <= 0.15f) &&
                              !player.inWater && AbsF(pCy - bCy) < 42.0f && AbsF(pCx - bCx) < 190.0f;

    if (useHybrid) {
        if (++boss.nnTickDiv >= 4 || boss.convMapVer != map.visualVersion) {
            boss.nnTickDiv = 0;
            boss.convMapVer = map.visualVersion;
            RunHybridNetworkStep(boss, player, map, entities, net, true, false, unusedPrior,
                                 threatDelta, threatLow, hasThreat, entityOwners, selfOwnerId);
        } else if (boss.phase == BPHASE_IDLE && boss.dodgeCooldown <= 0.0f) {
            for (uint16_t i = 0; i < entities.activeCount; ++i) {
                uint16_t id = entities.denseList[i];
                if (!entities.active[id] || !IsThreatEntity(entities, id, entityOwners, selfOwnerId)) continue;
                if (entities.kind[id] == ENT_BOSS_SHOT && (entities.flags[id] & EFLAG_BOSS_BARRIER)) continue;
                float ex = entities.posX[id] + entities.w[id] * 0.5f;
                float ey = entities.posY[id] + entities.h[id] * 0.5f;
                float ddx = ex - bCx;
                if (AbsF(ddx) < 106.0f && ddx * entities.velX[id] < 12.0f &&
                    ey >= bCy - 14.0f && ey <= boss.floorY + 6.0f && AbsF(entities.velX[id]) > 25.0f) {
                    hasThreat = true;
                    threatLow = true;
                    threatDelta = {ddx, ey - bCy};
                    RunHybridNetworkStep(boss, player, map, entities, net, false, false, unusedPrior,
                                         threatDelta, threatLow, hasThreat, entityOwners, selfOwnerId);
                    break;
                }
            }
        }
    }

    boss.vel.y = MinVal(boss.vel.y + PhysConst::GRAV_FALL * dt, PhysConst::MAX_FALL_SPEED);
    boss.pos.x += boss.vel.x * dt;
    boss.pos.y += boss.vel.y * dt;

    bool bossOnFloor = false;
    if (boss.pos.y + boss.h >= boss.floorY) {
        boss.pos.y = boss.floorY - boss.h;
        boss.vel.y = 0.0f;
        bossOnFloor = true;
    }
    float minBossX = boss.arenaLeftX + 48.0f;
    float maxBossX = boss.arenaRightX - 48.0f;
    if (boss.pos.x < minBossX) {
        boss.pos.x = minBossX;
        boss.vel.x = 0.0f;
    } else if (boss.pos.x > maxBossX) {
        boss.pos.x = maxBossX;
        boss.vel.x = 0.0f;
    }

    // State machine: Idle -> Telegraph -> Execute [-> Combo Telegraph -> Execute] -> Recover
    boss.phaseTimer -= dt;

    if (boss.phase == BPHASE_IDLE) {
        boss.facing = (pCx < bCx) ? -1 : 1;
        if (useHybrid) {
            float targetVx = boss.navVelCmd;
            if (AbsF(pCx - bCx) < 34.0f && (player.pos.y + player.h) < boss.pos.y + 4.0f) {
                targetVx = (pCx >= bCx) ? -96.0f : 96.0f;
            }
            boss.vel.x = boss.vel.x * 0.72f + targetVx * 0.28f;

            // Reactive micro-hop over actual approaching low shots + neural pre-hop on imminent fireballs.
            bool reactDodge = hasThreat && threatLow && AbsF(threatDelta.x) < 104.0f && boss.navDodgeCmd >= net.wDodgeThresh;
            bool preDodge   = shotImminent && boss.navDodgeCmd >= (net.wDodgeThresh * 0.85f);
            if (bossOnFloor && boss.dodgeCooldown <= 0.0f && (reactDodge || preDodge)) {
                boss.vel.y = -274.0f;
                boss.dodgeCooldown = 0.72f;
            }
        } else {
            float stalkDir = (AbsF(pCx - bCx) > 95.0f) ? static_cast<float>(boss.facing) : 0.0f;
            boss.vel.x = stalkDir * (boss.arenaPhase >= 3 ? 48.0f : 38.0f);
        }

        if (boss.phaseTimer <= 0.0f) {
            int activeMinions = CountArenaMinions(entities, entityOwners, selfOwnerId);
            float avgUse = (boss.totalMovesUsed > 0) ? (static_cast<float>(boss.totalMovesUsed) / BM_COUNT) : 0.0f;
            int bestM = 0;

            boss.comboStep = 0;
            boss.queuedComboMove = BM_COUNT;
            boss.activeLockdownGrav = player.gravDir;
            boss.queuedLockdownGrav = player.gravDir;
            boss.aimMirrorFlip = false;

            if (useHybrid) {
                float netPrior[BM_COUNT] = {};
                RunHybridNetworkStep(boss, player, map, entities, net, false, true, netPrior,
                                     threatDelta, threatLow, hasThreat, entityOwners, selfOwnerId);

                Vec2 baseAim = PredictPlayerPosition3Role(boss, player, role, 0.36f * boss.aimLeadScale);
                baseAim.y = Clamp(baseAim.y + boss.aimOffsetY, boss.ceilingY + 6.0f, boss.waterLineY + 60.0f);
                int8_t mirrorGrav = static_cast<int8_t>(-player.gravDir);
                Vec2 mirrorAim = ComputeMirroredFlipTarget(boss, player, 0.40f * boss.aimLeadScale, mirrorGrav);

                float preScores[BM_COUNT];
                for (int m = 0; m < BM_COUNT; ++m) {
                    float s = W.baseScore[m] * 0.45f + net.wNetPrior * netPrior[m] + boss.moveHitEma[m] * 0.70f;

                    if (player.hasWeapon && player.weaponCooldown <= 0.15f && !player.inWater && m == BM_METEOR_LEAP) {
                        s += 1.45f;
                    }
                    if (role.abil & kFlipGrav) {
                        if (m == BM_ANTI_AIR_ARC)   s += (boss.arenaPhase >= 2) ? 1.85f : 1.15f;
                        if (m == BM_CEILING_BEAM)   s += (player.gravDir < 0 || boss.predNextAct == PA_FLIP) ? 1.65f : 0.55f;
                        if (m == BM_ARENA_LOCKDOWN) s += 1.05f;
                    }
                    if (player.inWater || ((role.abil & kSwim) && boss.predNextAct == PA_DIVE)) {
                        if (m == BM_DEPTH_CHARGE)   s += 1.55f;
                        if (m == BM_ANTI_AIR_ARC)   s += 0.85f;
                    }
                    if (m == BM_SUMMON_MINIONS && activeMinions >= 3) s -= 4.5f;
                    if (m == BM_DEPTH_CHARGE && !player.inWater && (player.pos.y + player.h) < boss.waterLineY - 12.0f) {
                        s -= 2.8f;
                    }

                    if (m == boss.lastMove)       s -= W.repeatPenalty;
                    else if (m == boss.prevMove2) s -= 1.35f;
                    float overuse = static_cast<float>(boss.moveUsage[m]) - avgUse;
                    s -= overuse * W.entropyReg;
                    s += rng.NextFloat01() * W.jitterAmp;
                    preScores[m] = s;
                }

                // Prune to Top-4 candidate moves for 12-beat rollout evaluation
                int topCands[4] = {0, 1, 2, 3};
                for (int k = 0; k < 4; ++k) {
                    int bi = -1;
                    float bs = -1e9f;
                    for (int m = 0; m < BM_COUNT; ++m) {
                        bool used = false;
                        for (int p = 0; p < k; ++p) if (topCands[p] == m) used = true;
                        if (!used && preScores[m] > bs) { bs = preScores[m]; bi = m; }
                    }
                    topCands[k] = (bi >= 0) ? bi : k;
                }

                float bestFinal = -1e9f;
                Vec2 bestAim = baseAim;
                int8_t bestLockGrav = player.gravDir;
                bool bestMirror = false;
                BossMove bestCombo2 = BM_COUNT;
                Vec2 bestComboAim2 = baseAim;
                int8_t bestComboLG2 = player.gravDir;
                bestM = topCands[0];

                // Build shadow simulation snapshot & pre-baked 30x17 tile bitmask ONCE per decision.
                const SimSnap decisionSnap = BuildInitialSimSnap(boss, player, role, entities, entityOwners, selfOwnerId);
                SimTileGrid decisionTg;
                decisionTg.Bake(map, role.abil);

                if (boss.arenaPhase >= 2) {
                    // Phase 2/3: joint 12-beat evaluation of (Move 1 + Move 2) pairs across Top-4 openers.
                    for (int k = 0; k < 4; ++k) {
                        BossMove m1 = static_cast<BossMove>(topCands[k]);
                        Vec2 aim1 = baseAim;
                        int8_t lg1 = player.gravDir;
                        bool mir1 = false;
                        if ((role.abil & kFlipGrav) &&
                            (m1 == BM_ANTI_AIR_ARC || m1 == BM_CEILING_BEAM || m1 == BM_ARENA_LOCKDOWN)) {
                            float sDir = EvaluateCandidateWithSnap(decisionSnap, boss, player, role, decisionTg, net, m1, baseAim, player.gravDir);
                            float sMir = EvaluateCandidateWithSnap(decisionSnap, boss, player, role, decisionTg, net, m1, mirrorAim, mirrorGrav);
                            if (sMir > sDir) { aim1 = mirrorAim; lg1 = mirrorGrav; mir1 = true; }
                        }

                        BossMove fUps[2];
                        GetComboFollowUps(m1, player.inWater, (role.abil & kFlipGrav) != 0, activeMinions, fUps);
                        for (int j = 0; j < 2; ++j) {
                            BossMove m2 = fUps[j];
                            if (m2 == m1) continue;
                            Vec2 aim2{};
                            int8_t lg2 = player.gravDir;
                            float cScore = EvaluateComboWithSnap(
                                decisionSnap, boss, player, role, decisionTg, net,
                                m1, aim1, lg1, m2, aim2, lg2
                            );
                            float total = preScores[m1] + 0.35f * preScores[m2] + net.wRollout * cScore;
                            if (total > bestFinal) {
                                bestFinal = total;
                                bestM = static_cast<int>(m1);
                                bestAim = aim1;
                                bestLockGrav = lg1;
                                bestMirror = mir1;
                                bestCombo2 = m2;
                                bestComboAim2 = aim2;
                                bestComboLG2 = lg2;
                            }
                        }
                    }
                } else {
                    // Phase 1/2: Top-4 12-beat rollout + anti-flip mirrored intercept check.
                    for (int k = 0; k < 4; ++k) {
                        BossMove m = static_cast<BossMove>(topCands[k]);
                        float rScore = EvaluateCandidateWithSnap(
                            decisionSnap, boss, player, role, decisionTg, net, m, baseAim, player.gravDir
                        );
                        float total = preScores[m] + net.wRollout * rScore;
                        if (total > bestFinal) {
                            bestFinal = total;
                            bestM = static_cast<int>(m);
                            bestAim = baseAim;
                            bestLockGrav = player.gravDir;
                            bestMirror = false;
                        }

                        if ((role.abil & kFlipGrav) &&
                            (m == BM_ANTI_AIR_ARC || m == BM_CEILING_BEAM || m == BM_ARENA_LOCKDOWN)) {
                            float rMir = EvaluateCandidateWithSnap(
                                decisionSnap, boss, player, role, decisionTg, net, m, mirrorAim, mirrorGrav
                            );
                            float totalMir = preScores[m] + net.wRollout * rMir;
                            if (totalMir > bestFinal) {
                                bestFinal = totalMir;
                                bestM = static_cast<int>(m);
                                bestAim = mirrorAim;
                                bestLockGrav = mirrorGrav;
                                bestMirror = true;
                            }
                        } else if (k == 0 && (m == BM_ANTI_AIR_ARC || m == BM_CEILING_BEAM || m == BM_METEOR_LEAP)) {
                            Vec2 altAim = PredictPlayerPosition3Role(boss, player, role, 0.52f);
                            float rAlt = EvaluateCandidateWithSnap(
                                decisionSnap, boss, player, role, decisionTg, net, m, altAim, player.gravDir
                            );
                            float totalAlt = preScores[m] + net.wRollout * rAlt;
                            if (totalAlt > bestFinal) {
                                bestFinal = totalAlt;
                                bestM = static_cast<int>(m);
                                bestAim = altAim;
                                bestLockGrav = player.gravDir;
                                bestMirror = false;
                                boss.aimLeadScale = 1.44f;
                            }
                        }
                    }
                }

                boss.predictedTarget    = bestAim;
                boss.activeLockdownGrav = bestLockGrav;
                boss.aimMirrorFlip      = bestMirror;
                boss.queuedComboMove    = bestCombo2;
                boss.queuedComboAim     = bestComboAim2;
                boss.queuedLockdownGrav = bestComboLG2;
                boss.lastRolloutScore   = bestFinal;
            } else {
                // Legacy Markov + linear intent scoring.
                float moveScores[BM_COUNT];
                for (int m = 0; m < BM_COUNT; ++m) moveScores[m] = W.baseScore[m];
                if (activeMinions >= 3) moveScores[BM_SUMMON_MINIONS] -= 3.5f;

                if (player.inWater || boss.predNextAct == PA_DIVE) {
                    moveScores[BM_DEPTH_CHARGE]   += W.waterCounterBoost;
                    moveScores[BM_SUMMON_MINIONS] += W.waterCounterBoost * 0.65f;
                    moveScores[BM_ARENA_LOCKDOWN] += W.waterCounterBoost * 0.60f;
                    moveScores[BM_ANTI_AIR_ARC]   += W.waterCounterBoost * 0.55f;
                    moveScores[BM_SHOCKWAVE]      -= 0.9f;
                }
                if (player.gravDir < 0 || boss.predNextAct == PA_FLIP) {
                    moveScores[BM_CEILING_BEAM]   += W.ceilCounterBoost;
                    moveScores[BM_ANTI_AIR_ARC]   += W.ceilCounterBoost * 0.55f;
                    moveScores[BM_ARENA_LOCKDOWN] += W.ceilCounterBoost * 0.55f;
                }
                if (boss.intent == INTENT_APPROACH) {
                    moveScores[BM_SHOCKWAVE]      += W.approachBoost;
                    moveScores[BM_DASH_CHARGE]    += W.approachBoost * 0.90f;
                    moveScores[BM_ARENA_LOCKDOWN] += W.approachBoost * 0.65f;
                } else if (boss.intent == INTENT_RETREAT) {
                    moveScores[BM_DASH_CHARGE]    += W.retreatBoost;
                    moveScores[BM_ANTI_AIR_ARC]   += W.retreatBoost * 0.95f;
                    moveScores[BM_METEOR_LEAP]    += W.retreatBoost * 0.85f;
                    moveScores[BM_SUMMON_MINIONS] += W.retreatBoost * 0.55f;
                } else if (boss.intent == INTENT_PREPARE_JUMP || boss.predNextAct == PA_JUMP) {
                    moveScores[BM_ANTI_AIR_ARC]   += 1.85f;
                    moveScores[BM_METEOR_LEAP]    += 1.35f;
                    moveScores[BM_CEILING_BEAM]   += 0.90f;
                } else if (boss.intent == INTENT_FLANK) {
                    moveScores[BM_SHOCKWAVE]      += 1.45f;
                    moveScores[BM_ARENA_LOCKDOWN] += 1.45f;
                    moveScores[BM_DEPTH_CHARGE]   += 1.05f;
                }
                if (boss.predNextAct == PA_SHOOT) {
                    moveScores[BM_METEOR_LEAP]    += 1.40f;
                    moveScores[BM_ARENA_LOCKDOWN] += 0.90f;
                }
                if (boss.arenaPhase >= 2) {
                    moveScores[BM_ARENA_LOCKDOWN] += 0.45f;
                    moveScores[BM_SUMMON_MINIONS] += 0.35f;
                }

                for (int m = 0; m < BM_COUNT; ++m) {
                    if (m == boss.lastMove) moveScores[m] -= W.repeatPenalty;
                    float overuse = static_cast<float>(boss.moveUsage[m]) - avgUse;
                    moveScores[m] -= overuse * W.entropyReg;
                    moveScores[m] += rng.NextFloat01() * W.jitterAmp;
                }

                bestM = 0;
                for (int m = 1; m < BM_COUNT; ++m) {
                    if (moveScores[m] > moveScores[bestM]) bestM = m;
                }
            }

            boss.prevMove2      = boss.lastMove;
            boss.currentMove    = static_cast<BossMove>(bestM);
            boss.lastMove       = boss.currentMove;
            boss.lastScoredMove = static_cast<uint8_t>(bestM);
            boss.moveEvalTimer  = 1.35f;
            ++boss.moveUsage[bestM];
            ++boss.totalMovesUsed;

            boss.phase      = BPHASE_TELEGRAPH;
            float teleMult  = (boss.arenaPhase >= 3) ? (useHybrid ? 0.80f : 0.85f) : 1.0f;
            boss.phaseTimer = W.telegraphSec * teleMult;
            boss.moveFired  = false;
            boss.vel.x      = 0.0f;
            ev.didAttackTelegraph = true;
        }
    } else if (boss.phase == BPHASE_TELEGRAPH) {
        boss.facing = (pCx < bCx) ? -1 : 1;
        boss.vel.x *= 0.8f;
        if (boss.phaseTimer <= 0.0f) {
            boss.phase = BPHASE_EXECUTE;
            boss.moveFired = false;
            boss.phaseTimer = (boss.currentMove == BM_DASH_CHARGE || boss.currentMove == BM_METEOR_LEAP) ? 0.56f : 0.32f;
        }
    } else if (boss.phase == BPHASE_EXECUTE) {
        if (!boss.moveFired) {
            boss.moveFired = true;
            ev.didAttackFire = true;

            float arenaMinX = boss.arenaLeftX + 16.0f;
            float arenaMaxX = boss.arenaRightX + boss.w - 16.0f;

            switch (boss.currentMove) {
                case BM_SHOCKWAVE:
                    entities.Spawn(ENT_BOSS_SHOT, bCx - 16.0f, boss.floorY - 12.0f, 12.0f, 12.0f, -162.0f, 0.0f, EFLAG_BOSS_WAVE);
                    entities.Spawn(ENT_BOSS_SHOT, bCx + 4.0f,  boss.floorY - 12.0f, 12.0f, 12.0f, +162.0f, 0.0f, EFLAG_BOSS_WAVE);
                    break;

                case BM_ANTI_AIR_ARC: {
                    float tx = boss.predictedTarget.x - bCx;
                    float ty = boss.predictedTarget.y - (bCy - 6.0f);
                    float len = std::sqrt(tx * tx + ty * ty);
                    if (len < 1.0f) len = 1.0f;
                    float ux = tx / len;
                    float uy = ty / len;
                    float spd = (boss.arenaPhase >= 3) ? 182.0f : 166.0f;
                    uint8_t flg = (player.inWater || boss.predictedTarget.y >= boss.waterLineY - 4.0f) ? EFLAG_BOSS_DEPTH : EFLAG_NONE;
                    entities.Spawn(ENT_BOSS_SHOT, bCx - 5.0f, bCy - 10.0f, 10.0f, 10.0f, ux * spd, uy * spd, flg);
                    // Phase 2/3: 3-bolt fan spread (+-16 deg).
                    if (useHybrid && boss.arenaPhase >= 2) {
                        float uxP = ux * kCos16Deg - uy * kSin16Deg;
                        float uyP = ux * kSin16Deg + uy * kCos16Deg;
                        float uxM = ux * kCos16Deg + uy * kSin16Deg;
                        float uyM = -ux * kSin16Deg + uy * kCos16Deg;
                        entities.Spawn(ENT_BOSS_SHOT, bCx - 5.0f, bCy - 10.0f, 10.0f, 10.0f, uxP * spd, uyP * spd, flg);
                        entities.Spawn(ENT_BOSS_SHOT, bCx - 5.0f, bCy - 10.0f, 10.0f, 10.0f, uxM * spd, uyM * spd, flg);
                    }
                    break;
                }

                case BM_DEPTH_CHARGE: {
                    float targetX = Clamp(boss.predictedTarget.x, arenaMinX + 20.0f, arenaMaxX - 20.0f);
                    float spawnY  = boss.waterLineY + 4.0f;
                    float vxHome  = Clamp((pCx - targetX) * 0.65f, -42.0f, 42.0f);
                    entities.Spawn(ENT_BOSS_SHOT, Clamp(targetX - 24.0f, arenaMinX, arenaMaxX - 12.0f), spawnY, 11.0f, 11.0f, vxHome - 24.0f, 16.0f, EFLAG_BOSS_DEPTH);
                    entities.Spawn(ENT_BOSS_SHOT, Clamp(targetX + 16.0f, arenaMinX, arenaMaxX - 12.0f), spawnY, 11.0f, 11.0f, vxHome + 24.0f, 16.0f, EFLAG_BOSS_DEPTH);
                    float sweepX  = (pCx > (arenaMinX + arenaMaxX) * 0.5f) ? (arenaMinX + 8.0f) : (arenaMaxX - 18.0f);
                    float sweepVx = (pCx > (arenaMinX + arenaMaxX) * 0.5f) ? 118.0f : -118.0f;
                    entities.Spawn(ENT_BOSS_SHOT, sweepX, boss.waterLineY + 26.0f, 12.0f, 10.0f, sweepVx, -12.0f, EFLAG_BOSS_DEPTH);
                    break;
                }

                case BM_CEILING_BEAM: {
                    float leadSpan = (boss.arenaPhase >= 2) ? 32.0f : 24.0f;
                    float lead = (player.vel.x >= 0.0f) ? leadSpan : -leadSpan;
                    float tx0 = Clamp(boss.predictedTarget.x - 5.0f, arenaMinX, arenaMaxX - 12.0f);
                    float tx1 = Clamp(boss.predictedTarget.x + lead - 5.0f, arenaMinX, arenaMaxX - 12.0f);
                    entities.Spawn(ENT_BOSS_SHOT, tx0, boss.ceilingY + 2.0f, 10.0f, 12.0f, 0.0f, 174.0f, EFLAG_BOSS_BEAM);
                    entities.Spawn(ENT_BOSS_SHOT, tx1, boss.ceilingY + 2.0f, 10.0f, 12.0f, 0.0f, 174.0f, EFLAG_BOSS_BEAM);
                    if (boss.arenaPhase >= 3) {
                        float tx2 = Clamp(boss.predictedTarget.x - lead - 5.0f, arenaMinX, arenaMaxX - 12.0f);
                        entities.Spawn(ENT_BOSS_SHOT, tx2, boss.ceilingY + 2.0f, 10.0f, 12.0f, 0.0f, 192.0f, EFLAG_BOSS_BEAM);
                    }
                    break;
                }

                case BM_DASH_CHARGE:
                    boss.vel.x = static_cast<float>(boss.facing) * (boss.arenaPhase >= 3 ? 204.0f : 184.0f);
                    break;

                case BM_METEOR_LEAP: {
                    float dirX = Clamp((boss.predictedTarget.x - bCx) * 1.45f, -180.0f, 180.0f);
                    boss.vel.x = dirX;
                    boss.vel.y = -345.0f;
                    break;
                }

                case BM_SUMMON_MINIONS: {
                    int curM = CountArenaMinions(entities, entityOwners, selfOwnerId);
                    if (curM < 3) {
                        if (player.inWater || ((role.abil & kSwim) && rng.NextInt(2) == 0)) {
                            float sx = Clamp(boss.predictedTarget.x + ((pCx > bCx) ? -42.0f : 42.0f), arenaMinX + 16.0f, arenaMaxX - 24.0f);
                            float svx = (pCx >= sx) ? 54.0f : -54.0f;
                            entities.Spawn(ENT_SWIMMER, sx, boss.waterLineY + 18.0f, 14.0f, 12.0f, svx, 0.0f);
                        } else {
                            float sx = Clamp(bCx + static_cast<float>(boss.facing) * 28.0f, minBossX + 8.0f, maxBossX - 8.0f);
                            float svx = static_cast<float>(boss.facing) * 58.0f;
                            entities.Spawn(ENT_WALKER, sx, boss.floorY - 16.0f, 14.0f, 14.0f, svx, 0.0f);
                        }
                    }
                    break;
                }

                case BM_ARENA_LOCKDOWN: {
                    float flankDir = (pCx >= bCx) ? 1.0f : -1.0f;
                    float anchorX = useHybrid ? boss.predictedTarget.x : pCx;
                    float bx = Clamp(anchorX + flankDir * (useHybrid ? 22.0f : 34.0f) - 7.0f, arenaMinX + 24.0f, arenaMaxX - 32.0f);
                    int8_t effGrav = useHybrid ? boss.activeLockdownGrav : player.gravDir;
                    if (player.inWater) {
                        entities.Spawn(ENT_BOSS_SHOT, bx, boss.waterLineY + 2.0f, 14.0f, 58.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
                    } else if (effGrav < 0) {
                        entities.Spawn(ENT_BOSS_SHOT, bx, boss.ceilingY, 14.0f, 68.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
                    } else {
                        entities.Spawn(ENT_BOSS_SHOT, bx, boss.floorY - 64.0f, 14.0f, 64.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
                    }
                    break;
                }

                default: break;
            }
        }

        if (boss.phaseTimer <= 0.0f) {
            // Phase 2 (neural navAggroCmd gate) / Phase 3 (100%): chain a second move via 0.22s telegraph.
            bool doCombo = false;
            if (useHybrid && boss.comboStep == 0) {
                if (boss.arenaPhase >= 3)      doCombo = true;
                else if (boss.arenaPhase == 2) doCombo = (boss.navAggroCmd >= 0.44f);
            }

            if (doCombo) {
                BossMove nextM = boss.queuedComboMove;
                Vec2 nextAim = boss.queuedComboAim;
                int8_t nextLG = boss.queuedLockdownGrav;
                Vec2 liveAim = PredictPlayerPosition3Role(boss, player, role, 0.26f * boss.aimLeadScale);
                liveAim.y = Clamp(liveAim.y + boss.aimOffsetY * 0.65f, boss.ceilingY + 6.0f, boss.waterLineY + 60.0f);

                if (nextM >= BM_COUNT || nextM == boss.currentMove) {
                    int activeM = CountArenaMinions(entities, entityOwners, selfOwnerId);
                    BossMove fUps[2];
                    GetComboFollowUps(boss.currentMove, player.inWater, (role.abil & kFlipGrav) != 0, activeM, fUps);
                    float bestS = -1e9f;
                    nextM = fUps[0];
                    nextAim = liveAim;
                    nextLG = player.gravDir;
                    const SimSnap fbSnap = BuildInitialSimSnap(boss, player, role, entities, entityOwners, selfOwnerId);
                    SimTileGrid fbTg;
                    fbTg.Bake(map, role.abil);
                    for (int j = 0; j < 2; ++j) {
                        float sc = EvaluateCandidateWithSnap(fbSnap, boss, player, role, fbTg, net,
                                                             fUps[j], liveAim, player.gravDir);
                        if (sc > bestS) { bestS = sc; nextM = fUps[j]; }
                    }
                } else if (!boss.aimMirrorFlip) {
                    // Refresh Move 2 aim at combo transition so evasive post-Move-1 jukes are tracked live.
                    nextAim.x = liveAim.x * 0.65f + nextAim.x * 0.35f;
                    nextAim.y = liveAim.y * 0.65f + nextAim.y * 0.35f;
                    nextLG    = player.gravDir;
                }

                boss.comboStep = 1;
                boss.prevMove2 = boss.lastMove;
                boss.currentMove = nextM;
                boss.lastMove = nextM;
                boss.lastScoredMove = static_cast<uint8_t>(nextM);
                boss.moveEvalTimer = 1.35f;
                boss.predictedTarget = nextAim;
                boss.activeLockdownGrav = nextLG;
                boss.aimMirrorFlip = false;
                ++boss.moveUsage[nextM];
                ++boss.totalMovesUsed;

                boss.phase = BPHASE_TELEGRAPH;
                boss.phaseTimer = kComboShortTelegraphSec;
                boss.moveFired = false;
                boss.vel.x *= 0.25f;
                ev.didAttackTelegraph = true;
            } else {
                boss.comboStep = 0;
                boss.queuedComboMove = BM_COUNT;
                boss.aimMirrorFlip = false;
                boss.phase = BPHASE_RECOVER;
                boss.vel.x *= 0.25f;
                float phaseMult = (boss.arenaPhase >= 3) ? (useHybrid ? 0.80f : 0.78f)
                                                         : ((boss.arenaPhase == 2) ? 0.90f : 1.0f);
                boss.phaseTimer = W.recoverBaseSec * phaseMult;
            }
        }
    } else if (boss.phase == BPHASE_RECOVER) {
        boss.vel.x *= 0.85f;
        if (boss.phaseTimer <= 0.0f) {
            boss.phase = BPHASE_IDLE;
            float phaseMult = (boss.arenaPhase >= 3) ? (useHybrid ? 0.80f : 0.72f)
                                                     : ((boss.arenaPhase == 2) ? (useHybrid ? 0.88f : 0.86f) : 1.0f);
            boss.phaseTimer = W.idleBaseSec * phaseMult;
        }
    }

    return ev;
}

const char* Action8Name(PlayerAction8 a) noexcept {
    static constexpr const char* kNames[PA_COUNT] = {
        "LEFT", "RIGHT", "JUMP", "SPRINT", "STOP", "DIVE", "FLIP", "SHOOT"
    };
    return (a < PA_COUNT) ? kNames[a] : "?";
}

const char* IntentName(PlayerIntent i) noexcept {
    static constexpr const char* kNames[4] = {
        "APPROACH", "RETREAT", "PREP_JUMP", "FLANK"
    };
    return (i < 4) ? kNames[i] : "?";
}

const char* BossMoveName(BossMove m) noexcept {
    static constexpr const char* kNames[BM_COUNT] = {
        "SHOCKWAVE", "ANTI_AIR", "DEPTH_MINE", "CEIL_BEAM", "DASH", "METEOR", "SUMMON", "LOCKDOWN"
    };
    return (m < BM_COUNT) ? kNames[m] : "?";
}

const char* BossAiModeName(BossAiMode m) noexcept {
    return (m == BOSS_AI_HYBRID_NN) ? "HYB-CNN+GRU+12B" : "LEGACY-MARKOV";
}

} // namespace dino
