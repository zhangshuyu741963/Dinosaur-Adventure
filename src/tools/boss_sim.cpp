#include "core/types.hpp"
#include "core/input.hpp"
#include "core/alloc_tracker.hpp"
#include "math/rng.hpp"
#include "math/math_util.hpp"
#include "ability/ability.hpp"
#include "world/tilemap.hpp"
#include "world/level_loader.hpp"
#include "entity/entity_pool.hpp"
#include "entity/spatial_grid.hpp"
#include "physics/physics.hpp"
#include "boss/boss_ai.hpp"
#include "boss/replay.hpp"
#include "platform/platform.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <thread>
#include <vector>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

void* operator new(std::size_t sz) {
    void* p = std::malloc(sz ? sz : 1);
    if (!p) throw std::bad_alloc();
    dino::AllocStats::OnAllocPtr(p, sz);
    return p;
}
void operator delete(void* p) noexcept { if (p) { dino::AllocStats::OnFreePtr(p); std::free(p); } }
void operator delete(void* p, std::size_t sz) noexcept { if (p) { dino::AllocStats::OnFreePtr(p, sz); std::free(p); } }

using namespace dino;

namespace {

enum BotTier : uint8_t {
    BOT_LEGACY      = 0,
    BOT_GRANDMASTER = 1
};

// Persistent per-match state for the Grandmaster MPC Bot (zero heap allocs).
struct GmBotMem {
    uint16_t prevHeld        = 0;
    uint16_t plannedMask0    = 0;
    uint16_t plannedMask1    = 0;
    int      planSwitchTick  = 0;
    int      planAge         = 99;
    int      lastBossPhase   = -1;
    uint16_t lastActiveCount = 0;
    bool     lastOnGround    = false;
    bool     lastInWater     = false;
    int8_t   lastGravDir     = 1;

    void Reset() noexcept {
        prevHeld = 0;
        plannedMask0 = 0;
        plannedMask1 = 0;
        planSwitchTick = 0;
        planAge = 99;
        lastBossPhase = -1;
        lastActiveCount = 0;
        lastOnGround = false;
        lastInWater = false;
        lastGravDir = 1;
    }
};

// Self-contained per-thread simulation workspace (static g_ws used in 0-alloc benchmarks).
struct SimWorkspace {
    TileMap     map;
    EntityPool  pool;
    SpatialGrid grid;
    uint8_t     duelOwners[MAX_ENTITIES];
    GmBotMem    botMem;
};

static SimWorkspace g_ws;
static ReplayRecord g_replay;
static char         g_arenaCache[8192] = {};
static bool         g_hasArenaCache    = false;

bool LoadArenaIntoCache(const char* arenaPath) noexcept {
    if (!arenaPath || !arenaPath[0]) return false;
    FILE* f = nullptr;
#ifdef _WIN32
    wchar_t wPath[560] = {};
    int wn = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, arenaPath, -1, wPath, 560);
    if (wn <= 0) wn = MultiByteToWideChar(CP_ACP, 0, arenaPath, -1, wPath, 560);
    if (wn > 0) f = _wfopen(wPath, L"rb");
#else
    f = std::fopen(arenaPath, "rb");
#endif
    if (!f) return false;
    size_t n = std::fread(g_arenaCache, 1, sizeof(g_arenaCache) - 1, f);
    std::fclose(f);
    if (n == 0) return false;
    g_arenaCache[n] = '\0';
    g_hasArenaCache = true;
    return true;
}

inline bool LoadArenaFast(const char* arenaPath, SimWorkspace& ws, uint32_t seed) noexcept {
    if (g_hasArenaCache) {
        return LoadLevelFromMemory(g_arenaCache, ws.map, ws.pool, seed);
    }
    return LoadLevelFromFile(arenaPath, ws.map, ws.pool, seed);
}

struct SimOutcome {
    bool     loadFailed      = false;
    bool     playerWon       = false;
    int      ticks           = 0;
    int      finalBossHp     = 0;
    int      finalPlyHp      = 0;
    int      bossDmgDealt    = 0;
    int      underwaterHits  = 0;
    int      stompHitsOnBoss = 0;
    uint8_t  maxPhaseReached = 1;
    uint32_t moveUsage[BM_COUNT] = {};
    uint32_t totalMoves      = 0;
};

// ============================================================================
// 1. LEGACY HEURISTIC BOT (Retained for direct A/B strength comparison)
// ============================================================================
uint16_t ComputeLegacyBotInput(
    int roleIdx,
    const PlayerState& p,
    const BossState& boss,
    const EntityPool& pool,
    SeededRng& botRng,
    int tick
) noexcept {
    uint16_t held = 0;
    float pCx = p.pos.x + p.w * 0.5f;
    float pCy = p.pos.y + p.h * 0.5f;
    float bCx = boss.pos.x + boss.w * 0.5f;
    float bCy = boss.pos.y + boss.h * 0.5f;
    float dx  = bCx - pCx;
    float distX = AbsF(dx);

    bool threatClose = false, threatLow = false, threatHigh = false;
    for (uint16_t i = 0; i < pool.activeCount; ++i) {
        uint16_t id = pool.denseList[i];
        uint8_t k = pool.kind[id];
        if (k != ENT_BOSS_SHOT && !pool.IsEnemy(id)) continue;
        if (pool.flags[id] & EFLAG_SQUASHED) continue;
        float sx = pool.posX[id] + pool.w[id] * 0.5f;
        float sy = pool.posY[id] + pool.h[id] * 0.5f;
        float ddx = sx - pCx;
        float ddy = sy - pCy;
        bool approaching = (k == ENT_BOSS_SHOT && (pool.flags[id] & EFLAG_BOSS_BARRIER))
            ? (AbsF(ddx) < 28.0f)
            : (ddx * pool.velX[id] < 24.0f);
        if (AbsF(ddx) < 62.0f && AbsF(ddy) < 42.0f && approaching) {
            threatClose = true;
            if (sy >= pCy - 8.0f) threatLow = true;
            else                  threatHigh = true;
        }
    }

    if (!p.hasWeapon && tick < 200) {
        float targetQ = 120.0f;
        if (pCx < targetQ - 4.0f)      held |= (1u << ACT_RIGHT) | (1u << ACT_RUN);
        else if (pCx > targetQ + 4.0f) held |= (1u << ACT_LEFT)  | (1u << ACT_RUN);
        else if (p.onGround && (tick & 3) != 0) held |= (1u << ACT_JUMP);
        return held;
    }

    const bool bossCharging = (boss.phase == BPHASE_TELEGRAPH || boss.phase == BPHASE_EXECUTE) &&
                              (boss.currentMove == BM_DASH_CHARGE || boss.currentMove == BM_METEOR_LEAP) && distX < 130.0f;
    const bool bossShock    = (boss.phase == BPHASE_TELEGRAPH || boss.phase == BPHASE_EXECUTE) &&
                              boss.currentMove == BM_SHOCKWAVE;

    auto tryAimAndFire = [&](bool allowed) {
        if (!allowed || !p.hasWeapon || p.weaponCooldown > 0.0f) return;
        if (AbsF(pCy - bCy) > 30.0f) return;
        held &= ~((1u << ACT_LEFT) | (1u << ACT_RIGHT));
        if ((dx > 0.0f && p.facing > 0) || (dx < 0.0f && p.facing < 0)) {
            if ((tick & 1) == 0) held |= (1u << ACT_SHOOT);
        } else {
            held |= (dx > 0.0f) ? (1u << ACT_RIGHT) : (1u << ACT_LEFT);
        }
    };

    const float midArenaX = 240.0f;
    const float safeL = 94.0f;
    const float safeR = 386.0f;

    if (roleIdx == 0) {
        float idealDist = 128.0f;
        if (pCx < safeL)       held |= (1u << ACT_RIGHT) | (1u << ACT_RUN);
        else if (pCx > safeR)  held |= (1u << ACT_LEFT)  | (1u << ACT_RUN);
        else if (distX < idealDist - 24.0f) {
            held |= ((dx > 0.0f) ? (1u << ACT_LEFT) : (1u << ACT_RIGHT)) | (1u << ACT_RUN);
        } else if (distX > idealDist + 24.0f) {
            held |= ((dx > 0.0f) ? (1u << ACT_RIGHT) : (1u << ACT_LEFT)) | (1u << ACT_RUN);
        }
        bool needJump = (threatClose && threatLow) || bossCharging || (bossShock && distX < 165.0f);
        if (needJump && (p.onGround || p.vel.y < 0.0f)) held |= (1u << ACT_JUMP);
        tryAimAndFire(!needJump);
    } else if (roleIdx == 1) {
        if (p.inWater) {
            float exitX = (bCx > midArenaX) ? 44.0f : 436.0f;
            if (pCx < exitX - 10.0f)      held |= (1u << ACT_RIGHT) | (1u << ACT_RUN);
            else if (pCx > exitX + 10.0f) held |= (1u << ACT_LEFT)  | (1u << ACT_RUN);
            else {
                held |= (1u << ACT_JUMP) | (1u << ACT_RUN);
                held |= (exitX < 120.0f) ? (1u << ACT_RIGHT) : (1u << ACT_LEFT);
            }
            if (threatClose && threatHigh) held |= (1u << ACT_DOWN) | (1u << ACT_RUN);
            else if (pCy > 214.0f)         held |= (1u << ACT_JUMP) | (1u << ACT_RUN);
        } else {
            bool nearPool = (pCx < 110.0f || pCx > 370.0f);
            bool diveNow  = bossCharging && nearPool && (botRng.NextInt(2) == 0);
            if (diveNow) {
                held |= ((pCx < midArenaX) ? (1u << ACT_LEFT) : (1u << ACT_RIGHT)) | (1u << ACT_RUN);
            } else {
                if (pCx < safeL)      held |= (1u << ACT_RIGHT) | (1u << ACT_RUN);
                else if (pCx > safeR) held |= (1u << ACT_LEFT)  | (1u << ACT_RUN);
                else if (distX < 96.0f)  held |= ((dx > 0.0f) ? (1u << ACT_LEFT) : (1u << ACT_RIGHT)) | (1u << ACT_RUN);
                else if (distX > 144.0f) held |= ((dx > 0.0f) ? (1u << ACT_RIGHT) : (1u << ACT_LEFT)) | (1u << ACT_RUN);
                bool needJump = (threatClose && threatLow) || bossShock || bossCharging;
                if (needJump && (p.onGround || p.vel.y < 0.0f)) held |= (1u << ACT_JUMP);
                tryAimAndFire(!needJump);
            }
        }
    } else {
        bool inSafeX = (pCx >= safeL && pCx <= safeR);
        if (pCx < safeL)      held |= (1u << ACT_RIGHT) | (1u << ACT_RUN);
        else if (pCx > safeR) held |= (1u << ACT_LEFT)  | (1u << ACT_RUN);

        if (p.gravDir < 0) {
            if (inSafeX) {
                float targetX = (bCx > midArenaX) ? 156.0f : 324.0f;
                if (pCx < targetX - 12.0f)      held |= (1u << ACT_RIGHT) | (1u << ACT_RUN);
                else if (pCx > targetX + 12.0f) held |= (1u << ACT_LEFT)  | (1u << ACT_RUN);
            }
            bool wantDrop = (boss.currentMove == BM_CEILING_BEAM && boss.phase == BPHASE_TELEGRAPH) ||
                            (threatClose && threatHigh) ||
                            (!bossCharging && !bossShock && inSafeX && p.weaponCooldown <= 0.25f);
            if (wantDrop && p.flipCooldown <= 0.0f && (tick & 1) == 0) held |= (1u << ACT_FLIP);
        } else {
            if (p.onGround && p.pos.y < 140.0f) {
                if (pCx < 140.0f)      held |= (1u << ACT_RIGHT) | (1u << ACT_RUN);
                else if (pCx > 340.0f) held |= (1u << ACT_LEFT)  | (1u << ACT_RUN);
                else                   held |= (dx > 0.0f ? (1u << ACT_LEFT) : (1u << ACT_RIGHT)) | (1u << ACT_RUN);
            } else if (inSafeX) {
                if (distX < 104.0f)      held |= ((dx > 0.0f) ? (1u << ACT_LEFT) : (1u << ACT_RIGHT)) | (1u << ACT_RUN);
                else if (distX > 152.0f) held |= ((dx > 0.0f) ? (1u << ACT_RIGHT) : (1u << ACT_LEFT)) | (1u << ACT_RUN);
            }
            bool wantFlipUp = inSafeX && p.onGround && p.pos.y >= 140.0f && p.flipCooldown <= 0.0f &&
                              (bossCharging || (bossShock && distX < 165.0f));
            bool urgentJump = (threatClose && threatLow && !wantFlipUp);
            if (wantFlipUp && (tick & 1) == 0) held |= (1u << ACT_FLIP);
            else if (urgentJump && (p.onGround || p.vel.y < 0.0f)) held |= (1u << ACT_JUMP);
            tryAimAndFire(!wantFlipUp && !urgentJump && p.pos.y >= 140.0f);
        }
    }

    if ((tick % 17) == 0 && botRng.NextInt(3) == 0) {
        held &= ~((1u << ACT_JUMP) | (1u << ACT_FLIP) | (1u << ACT_SHOOT));
    }
    return held;
}

// ============================================================================
// 2. GRANDMASTER MPC-TAS SPARRING BOT (100% Legal Inputs, Zero Cheating!)
//    - 28-tick (0.47s) exact 60Hz forward projectile + telegraph forecast
//    - Exact 1-tick StepPlayerPhysics rollout over 28+ multi-height macro-plans
//    - 60 Hz frame-perfect emergency wake, orb-walking flick-shot & stomp diving
//    - Anti-edge knockback protection & Phase 2/3 spike/current awareness
// ============================================================================
constexpr int GM_HORIZON = 28;
constexpr int GM_MAX_HAZ = 28;

struct GmHazState {
    float   x, y, w, h, vx, vy, timer;
    uint8_t kind;
    uint8_t flags;
    bool    active;
    bool    stompable;
};

struct GmForecast {
    AABB    bossBox[GM_HORIZON];
    bool    bossRecover[GM_HORIZON];
    bool    bossInvuln[GM_HORIZON];
    AABB    hazBox[GM_HORIZON][GM_MAX_HAZ];
    uint8_t hazState[GM_HORIZON][GM_MAX_HAZ]; // 0=off, 1=lethal, 2=stompable minion, 3=warning barrier
    int     hazCount[GM_HORIZON];
};

inline float GmRectGap(const AABB& a, const AABB& b) noexcept {
    float dx = 0.0f;
    if (a.x + a.w < b.x)      dx = b.x - (a.x + a.w);
    else if (b.x + b.w < a.x) dx = a.x - (b.x + b.w);
    float dy = 0.0f;
    if (a.y + a.h < b.y)      dy = b.y - (a.y + a.h);
    else if (b.y + b.h < a.y) dy = a.y - (b.y + b.h);
    return std::sqrt(dx * dx + dy * dy);
}

void BuildGrandmasterForecast(
    const PlayerState& p,
    const BossState& boss,
    const TileMap& map,
    const EntityPool& pool,
    GmForecast& fc
) noexcept {
    GmHazState hz[GM_MAX_HAZ];
    int nHz = 0;

    for (uint16_t i = 0; i < pool.activeCount && nHz < GM_MAX_HAZ; ++i) {
        uint16_t id = pool.denseList[i];
        if (!pool.active[id] || (pool.flags[id] & EFLAG_SQUASHED)) continue;
        uint8_t k = pool.kind[id];
        if (k != ENT_BOSS_SHOT && !pool.IsEnemy(id)) continue;
        hz[nHz++] = {
            pool.posX[id], pool.posY[id], pool.w[id], pool.h[id],
            pool.velX[id], pool.velY[id], pool.timer[id],
            k, pool.flags[id], true, pool.IsEnemy(id)
        };
    }

    float bx      = boss.pos.x;
    float by      = boss.pos.y;
    float bvx     = boss.vel.x;
    float bvy     = boss.vel.y;
    float bw      = boss.w;
    float bh      = boss.h;
    int8_t bFace  = boss.facing;
    BossPhase bPh = boss.phase;
    BossMove bMv  = boss.currentMove;
    float bTmr    = boss.phaseTimer;
    bool bFired   = boss.moveFired;
    float bInv    = boss.invulnTimer;

    const float minBX     = boss.arenaLeftX + 48.0f;
    const float maxBX     = boss.arenaRightX - 48.0f;
    const float arenaMinX = boss.arenaLeftX + 16.0f;
    const float arenaMaxX = boss.arenaRightX + boss.w - 16.0f;
    const float pCx       = p.pos.x + p.w * 0.5f;
    const float pCy       = p.pos.y + p.h * 0.5f;
    const float obsLeadX  = Clamp(pCx + p.vel.x * 0.30f, arenaMinX + 8.0f, arenaMaxX - 8.0f);
    const float obsLeadY  = Clamp(pCy + p.vel.y * 0.14f, boss.ceilingY + 8.0f, boss.waterLineY + 56.0f);

    constexpr float kCos16 = 0.9612617f;
    constexpr float kSin16 = 0.2756374f;

    auto addPhantom = [&](float x, float y, float w, float h, float vx, float vy, uint8_t flg) {
        if (nHz >= GM_MAX_HAZ) return;
        hz[nHz++] = { x, y, w, h, vx, vy, 0.0f, ENT_BOSS_SHOT, flg, true, false };
    };

    for (int step = 0; step < GM_HORIZON; ++step) {
        // Step Boss observable state machine
        bInv = MaxVal(0.0f, bInv - FIXED_DT);
        bvy  = MinVal(bvy + PhysConst::GRAV_FALL * FIXED_DT, PhysConst::MAX_FALL_SPEED);
        bx   = Clamp(bx + bvx * FIXED_DT, minBX, maxBX);
        by  += bvy * FIXED_DT;
        if (by + bh >= boss.floorY) {
            by  = boss.floorY - bh;
            bvy = 0.0f;
        }

        bTmr -= FIXED_DT;
        if (bPh == BPHASE_TELEGRAPH) {
            bvx *= 0.8f;
            bFace = (pCx < bx + bw * 0.5f) ? -1 : 1;
            if (bTmr <= 0.0f) {
                bPh = BPHASE_EXECUTE;
                bFired = false;
                bTmr = (bMv == BM_DASH_CHARGE || bMv == BM_METEOR_LEAP) ? 0.56f : 0.32f;
            }
        }
        if (bPh == BPHASE_EXECUTE) {
            if (!bFired) {
                bFired = true;
                float bCx = bx + bw * 0.5f;
                float bCy = by + bh * 0.5f;
                switch (bMv) {
                    case BM_SHOCKWAVE:
                        addPhantom(bCx - 16.0f, boss.floorY - 12.0f, 12.0f, 12.0f, -162.0f, 0.0f, EFLAG_BOSS_WAVE);
                        addPhantom(bCx + 4.0f,  boss.floorY - 12.0f, 12.0f, 12.0f, +162.0f, 0.0f, EFLAG_BOSS_WAVE);
                        break;
                    case BM_ANTI_AIR_ARC: {
                        float tx = obsLeadX - bCx;
                        float ty = obsLeadY - (bCy - 6.0f);
                        float len = std::sqrt(tx * tx + ty * ty);
                        if (len < 1.0f) len = 1.0f;
                        float ux = tx / len, uy = ty / len;
                        float spd = (boss.arenaPhase >= 3) ? 182.0f : 166.0f;
                        uint8_t flg = (p.inWater || obsLeadY >= boss.waterLineY - 4.0f) ? EFLAG_BOSS_DEPTH : EFLAG_NONE;
                        addPhantom(bCx - 5.0f, bCy - 10.0f, 10.0f, 10.0f, ux * spd, uy * spd, flg);
                        if (boss.arenaPhase >= 2) {
                            addPhantom(bCx - 5.0f, bCy - 10.0f, 10.0f, 10.0f, (ux * kCos16 - uy * kSin16) * spd, (ux * kSin16 + uy * kCos16) * spd, flg);
                            addPhantom(bCx - 5.0f, bCy - 10.0f, 10.0f, 10.0f, (ux * kCos16 + uy * kSin16) * spd, (-ux * kSin16 + uy * kCos16) * spd, flg);
                        }
                        break;
                    }
                    case BM_DEPTH_CHARGE: {
                        float tx = Clamp(obsLeadX, arenaMinX + 20.0f, arenaMaxX - 20.0f);
                        float sy = boss.waterLineY + 4.0f;
                        addPhantom(Clamp(tx - 24.0f, arenaMinX, arenaMaxX - 12.0f), sy, 11.0f, 11.0f, -24.0f, 16.0f, EFLAG_BOSS_DEPTH);
                        addPhantom(Clamp(tx + 16.0f, arenaMinX, arenaMaxX - 12.0f), sy, 11.0f, 11.0f, +24.0f, 16.0f, EFLAG_BOSS_DEPTH);
                        float swX = (pCx > (arenaMinX + arenaMaxX) * 0.5f) ? (arenaMinX + 8.0f) : (arenaMaxX - 18.0f);
                        float swV = (pCx > (arenaMinX + arenaMaxX) * 0.5f) ? 118.0f : -118.0f;
                        addPhantom(swX, boss.waterLineY + 26.0f, 12.0f, 10.0f, swV, -12.0f, EFLAG_BOSS_DEPTH);
                        break;
                    }
                    case BM_CEILING_BEAM: {
                        float leadSpan = (boss.arenaPhase >= 2) ? 32.0f : 24.0f;
                        float lead = (p.vel.x >= 0.0f) ? leadSpan : -leadSpan;
                        addPhantom(Clamp(obsLeadX - 5.0f, arenaMinX, arenaMaxX - 12.0f), boss.ceilingY + 2.0f, 10.0f, 12.0f, 0.0f, 174.0f, EFLAG_BOSS_BEAM);
                        addPhantom(Clamp(obsLeadX + lead - 5.0f, arenaMinX, arenaMaxX - 12.0f), boss.ceilingY + 2.0f, 10.0f, 12.0f, 0.0f, 174.0f, EFLAG_BOSS_BEAM);
                        if (boss.arenaPhase >= 3) {
                            addPhantom(Clamp(obsLeadX - lead - 5.0f, arenaMinX, arenaMaxX - 12.0f), boss.ceilingY + 2.0f, 10.0f, 12.0f, 0.0f, 192.0f, EFLAG_BOSS_BEAM);
                        }
                        break;
                    }
                    case BM_DASH_CHARGE:
                        bvx = static_cast<float>(bFace) * (boss.arenaPhase >= 3 ? 204.0f : 184.0f);
                        break;
                    case BM_METEOR_LEAP:
                        bvx = Clamp((obsLeadX - bCx) * 1.45f, -180.0f, 180.0f);
                        bvy = -345.0f;
                        break;
                    case BM_ARENA_LOCKDOWN: {
                        float fDir = (pCx >= bCx) ? 1.0f : -1.0f;
                        float lx = Clamp(obsLeadX + fDir * 22.0f - 7.0f, arenaMinX + 24.0f, arenaMaxX - 32.0f);
                        if (p.inWater)           addPhantom(lx, boss.waterLineY + 2.0f, 14.0f, 58.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
                        else if (p.gravDir < 0)  addPhantom(lx, boss.ceilingY,          14.0f, 68.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
                        else                     addPhantom(lx, boss.floorY - 64.0f,    14.0f, 64.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
                        break;
                    }
                    default: break;
                }
            }
            if (bTmr <= 0.0f) {
                bvx *= 0.25f;
                // Conservative: do not assume combo skips recover; only mark recover if already in phase 1 or comboStep==1
                if (boss.arenaPhase == 1 || boss.comboStep > 0) {
                    bPh = BPHASE_RECOVER;
                    bTmr = 0.62f;
                } else {
                    bPh = BPHASE_TELEGRAPH;
                    bTmr = 0.22f;
                }
            }
        } else if (bPh == BPHASE_RECOVER) {
            bvx *= 0.85f;
            if (bTmr <= 0.0f) {
                bPh = BPHASE_IDLE;
                bTmr = 0.40f;
            }
        }

        fc.bossBox[step]     = { bx, by, bw, bh };
        fc.bossRecover[step] = (bPh == BPHASE_RECOVER && bTmr > 0.09f);
        fc.bossInvuln[step]  = (bInv > 0.0f);

        int outN = 0;
        for (int i = 0; i < nHz; ++i) {
            if (!hz[i].active) continue;
            hz[i].timer += FIXED_DT;
            if (hz[i].kind == ENT_BOSS_SHOT) {
                if (hz[i].flags & EFLAG_BOSS_BARRIER) {
                    if (hz[i].timer > 2.4f) { hz[i].active = false; continue; }
                } else {
                    if ((hz[i].flags & EFLAG_BOSS_DEPTH) && hz[i].vy < 78.0f) {
                        hz[i].vy = MinVal(hz[i].vy + 95.0f * FIXED_DT, 78.0f);
                    }
                    hz[i].x += hz[i].vx * FIXED_DT;
                    hz[i].y += hz[i].vy * FIXED_DT;
                    int tx = FastFloor((hz[i].x + hz[i].w * 0.5f) / static_cast<float>(TILE_SIZE));
                    int ty = FastFloor((hz[i].y + hz[i].h * 0.5f) / static_cast<float>(TILE_SIZE));
                    bool wall = false;
                    if (hz[i].flags & EFLAG_BOSS_WAVE)       wall = (tx <= 0 || tx >= map.width - 1);
                    else if (hz[i].flags & EFLAG_BOSS_DEPTH) wall = (tx <= 0 || tx >= map.width - 1 || ty >= map.height - 1);
                    else                                     wall = map.IsSolidFor(tx, ty, kSwim, 1);
                    if (hz[i].timer > 3.6f || wall || !map.InBounds(tx, ty)) {
                        hz[i].active = false;
                        continue;
                    }
                }
            } else {
                // Minion walker / swimmer kinematic advance
                float nx = hz[i].x + hz[i].vx * FIXED_DT;
                int ptx = FastFloor(((hz[i].vx > 0.0f) ? (nx + hz[i].w + 2.0f) : (nx - 2.0f)) / static_cast<float>(TILE_SIZE));
                int pty = FastFloor((hz[i].y + hz[i].h * 0.5f) / static_cast<float>(TILE_SIZE));
                if (map.IsSolidFor(ptx, pty, kSwim, 1)) hz[i].vx = -hz[i].vx;
                else hz[i].x = nx;
            }

            uint8_t st = 1;
            if (hz[i].stompable) {
                st = 2;
            } else if ((hz[i].flags & EFLAG_BOSS_BARRIER) && hz[i].timer < 0.55f) {
                st = (hz[i].timer >= 0.25f) ? 3 : 0; // Soft warning 0.30s before activating!
            }
            if (st != 0) {
                fc.hazBox[step][outN]   = { hz[i].x, hz[i].y, hz[i].w, hz[i].h };
                fc.hazState[step][outN] = st;
                ++outN;
            }
        }
        fc.hazCount[step] = outN;
    }
}

bool PredictPlayerShotHitsBoss(
    const PlayerState& p,
    int8_t shootDir,
    const BossState& boss,
    const TileMap& map,
    const EntityPool& pool,
    const GmForecast& fc,
    bool& outHitsBlockingWalker
) noexcept {
    outHitsBlockingWalker = false;
    float sx = p.pos.x + ((shootDir > 0) ? (p.w + 1.0f) : -9.0f);
    float sy = p.pos.y + 3.0f;
    const float vx = static_cast<float>(shootDir) * 255.0f;

    for (int k = 0; k < 85; ++k) {
        sx += vx * FIXED_DT;
        int tx = FastFloor((sx + 4.0f) / static_cast<float>(TILE_SIZE));
        int ty = FastFloor((sy + 4.0f) / static_cast<float>(TILE_SIZE));
        if (!map.InBounds(tx, ty) || map.IsSolidFor(tx, ty, kSwim, 1)) return false;

        AABB sBox = { sx, sy, 8.0f, 8.0f };
        AABB bBox = (k < GM_HORIZON) ? fc.bossBox[k] : fc.bossBox[GM_HORIZON - 1];
        if (k >= GM_HORIZON) {
            float extraT = static_cast<float>(k - (GM_HORIZON - 1)) * FIXED_DT;
            bBox.x = Clamp(bBox.x + boss.vel.x * 0.35f * extraT, boss.arenaLeftX + 48.0f, boss.arenaRightX - 48.0f);
        }
        if (sBox.Overlaps(bBox)) {
            float flightSec = static_cast<float>(k + 1) * FIXED_DT;
            return (boss.invulnTimer <= flightSec + 0.01f);
        }
        // Check if an alive walker intercepts the shot before reaching Boss
        if (k < 24) {
            for (uint16_t i = 0; i < pool.activeCount; ++i) {
                uint16_t id = pool.denseList[i];
                if (!pool.active[id] || !pool.IsEnemy(id) || (pool.flags[id] & EFLAG_SQUASHED)) continue;
                float ex = pool.posX[id] + pool.velX[id] * static_cast<float>(k + 1) * FIXED_DT;
                AABB eBox = { ex, pool.posY[id], pool.w[id], pool.h[id] };
                if (sBox.Overlaps(eBox)) {
                    outHitsBlockingWalker = (k < 18);
                    return false;
                }
            }
        }
    }
    return false;
}

uint16_t ComputeGrandmasterBotInput(
    int roleIdx,
    const PlayerState& p,
    const BossState& boss,
    const TileMap& map,
    const EntityPool& pool,
    GmBotMem& mem,
    int tick
) noexcept {
    const RoleDef& role = kRoles[roleIdx];
    GmForecast fc;
    BuildGrandmasterForecast(p, boss, map, pool, fc);

    // Determine whether we must run fresh MPC rollout this tick (30 Hz baseline + instant 60 Hz danger/event wake).
    bool nearDanger = false;
    {
        AABB pNow = p.Box();
        if (GmRectGap(pNow, fc.bossBox[0]) < 46.0f) nearDanger = true;
        else {
            for (int hi = 0; hi < fc.hazCount[0]; ++hi) {
                if (fc.hazState[0][hi] != 3 && GmRectGap(pNow, fc.hazBox[0][hi]) < 52.0f) { nearDanger = true; break; }
            }
        }
    }
    bool urgentReplan = (tick == 0) ||
                        nearDanger ||
                        (mem.planAge >= 2) ||
                        (static_cast<int>(boss.phase) != mem.lastBossPhase) ||
                        (pool.activeCount > mem.lastActiveCount) ||
                        (p.onGround != mem.lastOnGround) ||
                        (p.inWater != mem.lastInWater) ||
                        (p.gravDir != mem.lastGravDir);

    struct ActionPlan {
        uint16_t m0;
        int      sw;
        uint16_t m1;
        bool     pulseFlip0;
        bool     pulseFlipSw;
    };

    constexpr uint16_t kL   = (1u << ACT_LEFT);
    constexpr uint16_t kR   = (1u << ACT_RIGHT);
    constexpr uint16_t kJ   = (1u << ACT_JUMP);
    constexpr uint16_t kRun = (1u << ACT_RUN);
    constexpr uint16_t kDn  = (1u << ACT_DOWN);
    constexpr uint16_t kFlp = (1u << ACT_FLIP);

    auto evalPlan = [&](const ActionPlan& ap) -> float {
        PlayerState sp = p;
        InputState sin;
        sin.prevHeld = mem.prevHeld;
        sin.held = mem.prevHeld;

        float score = 0.0f;
        bool gotWeaponNow = false;
        bool stompedBossNow = false;
        int  hitsTaken = 0;
        bool exitedWater = false;
        const bool startedInWater = sp.inWater;

        // Locate nearest intact '?' block if weapon not yet acquired
        float qTargetX = 120.0f, qTargetY = 152.0f;
        if (!sp.hasWeapon) {
            bool qL = (map.GetBase(7, 9) == TILE_QBLOCK && map.GetDyn(7, 9) == DYN_INTACT);
            bool qR = (map.GetBase(22, 9) == TILE_QBLOCK && map.GetDyn(22, 9) == DYN_INTACT);
            if (qL && qR) {
                float pCx0 = sp.pos.x + sp.w * 0.5f;
                qTargetX = (AbsF(pCx0 - 120.0f) <= AbsF(pCx0 - 360.0f)) ? 120.0f : 360.0f;
            } else if (qR) {
                qTargetX = 360.0f;
            }
        }

        // Exact 1-tick 60Hz physics rollout across full 28-tick (0.47s) horizon (zero drift!)
        for (int k = 0; k < GM_HORIZON; ++k) {
            const int kEnd = k;
            uint16_t h = (k < ap.sw) ? ap.m0 : ap.m1;
            if (ap.pulseFlip0 && k > 0) h &= static_cast<uint16_t>(~kFlp);
            if (ap.pulseFlipSw && k > ap.sw) h &= static_cast<uint16_t>(~kFlp);

            if (k == 0 && (h & kJ) && (sin.prevHeld & kJ) && sp.onGround && !sp.inWater) {
                h &= static_cast<uint16_t>(~kJ);
            }
            if ((h & kFlp) && (sin.prevHeld & kFlp)) {
                h &= static_cast<uint16_t>(~kFlp);
            }

            sin.UpdateFromHeld(h);
            PlayerStepResult pr = StepPlayerPhysics(sp, sin, role, map, FIXED_DT);
            sp = pr.state;

            if (pr.events.hitWaterReset || pr.events.hitLethalSpike || pr.events.fellOutOfWorld) {
                return score - 1000000.0f + static_cast<float>(k) * 3500.0f;
            }
            if (pr.events.didSuffocateDmg) {
                score -= 220000.0f;
            }
            if (!sp.hasWeapon && (pr.events.didBonkTile || pr.events.didTouchCeilSw)) {
                int bx = pr.events.didBonkTile ? pr.events.bonkTileX : pr.events.ceilSwX;
                int by = pr.events.didBonkTile ? pr.events.bonkTileY : pr.events.ceilSwY;
                if (map.GetBase(bx, by) == TILE_QBLOCK && map.GetDyn(bx, by) == DYN_INTACT) {
                    sp.hasWeapon = true;
                    gotWeaponNow = true;
                    score += 60000.0f - static_cast<float>(k) * 400.0f;
                }
            }
            if (startedInWater && !sp.inWater && !exitedWater) {
                exitedWater = true;
                score += 1800.0f;
            }

            const AABB pBox = sp.Box();
            const float timeDecay = 1.0f / (1.0f + 0.07f * static_cast<float>(k));

            // Check Boss collision / green-crown stomp opportunity
            const AABB& bBox = fc.bossBox[kEnd];
            if (pBox.Overlaps(bBox)) {
                bool canStomp = fc.bossRecover[kEnd] && !fc.bossInvuln[kEnd] && !stompedBossNow &&
                                IsStompContact(sp, bBox, role, map);
                if (canStomp) {
                    stompedBossNow = true;
                    score += 24000.0f - static_cast<float>(k) * 180.0f;
                    sp.pos.y = (sp.gravDir > 0) ? (bBox.Top() - sp.h - 0.5f) : (bBox.Bottom() + 0.5f);
                    sp.vel.y = -static_cast<float>(sp.gravDir) * 320.0f;
                    sp.vel.x = (sp.pos.x < bBox.x) ? -120.0f : 120.0f;
                    sp.jumpCutApplied = true;
                    if (sp.invulnTimer < 0.20f) sp.invulnTimer = 0.20f;
                } else if (sp.invulnTimer <= 0.0f) {
                    ++hitsTaken;
                    score -= (280000.0f - static_cast<float>(k) * 3500.0f);
                    float knockX = (sp.pos.x < bBox.x) ? -1.0f : 1.0f;
                    sp.invulnTimer = PhysConst::INVULN_TIME;
                    sp.vel.x = knockX * 140.0f;
                    sp.vel.y = -static_cast<float>(sp.gravDir) * 210.0f;
                    sp.onGround = false;
                }
            } else if (!fc.bossRecover[kEnd] && sp.invulnTimer <= 0.10f) {
                float bgap = GmRectGap(pBox, bBox);
                if (bgap < 18.0f) {
                    float d = 18.0f - bgap;
                    score -= d * d * 9.5f * timeDecay;
                }
            }

            // Check projectiles, barriers & minions
            const int hc = fc.hazCount[kEnd];
            for (int hi = 0; hi < hc; ++hi) {
                const AABB& hBox = fc.hazBox[kEnd][hi];
                uint8_t hst = fc.hazState[kEnd][hi];
                if (hst == 3) {
                    float gap = GmRectGap(pBox, hBox);
                    if (gap < 16.0f) {
                        float d = 16.0f - gap;
                        score -= d * d * 24.0f * timeDecay;
                    }
                    continue;
                }
                if (pBox.Overlaps(hBox)) {
                    if (hst == 2 && IsStompContact(sp, hBox, role, map)) {
                        score += 2600.0f;
                        sp.vel.y = -static_cast<float>(sp.gravDir) * PhysConst::STOMP_BOUNCE_1;
                        sp.jumpCutApplied = false;
                    } else if (sp.invulnTimer <= 0.0f) {
                        ++hitsTaken;
                        score -= (270000.0f - static_cast<float>(k) * 3400.0f);
                        float knockX = (pBox.CenterX() < hBox.CenterX()) ? -1.0f : 1.0f;
                        sp.invulnTimer = PhysConst::INVULN_TIME;
                        sp.vel.x = knockX * 140.0f;
                        sp.vel.y = -static_cast<float>(sp.gravDir) * 210.0f;
                        sp.onGround = false;
                    }
                } else if (sp.invulnTimer <= 0.10f) {
                    float gap = GmRectGap(pBox, hBox);
                    if (gap < 18.0f) {
                        float d = 18.0f - gap;
                        score -= d * d * ((hst == 2) ? 7.0f : 14.5f) * timeDecay;
                    }
                }
            }

            // Non-Diver bridge-edge safety guard (avoid being knocked off into water)
            if (roleIdx != 1) {
                float cxNow = sp.pos.x + sp.w * 0.5f;
                if (cxNow < 96.0f)       score -= (96.0f - cxNow) * 18.0f * timeDecay;
                else if (cxNow > 384.0f) score -= (cxNow - 384.0f) * 18.0f * timeDecay;
            }

            // Phase 3 spike safety buffer
            if (boss.arenaPhase >= 3) {
                float pCx = sp.pos.x + sp.w * 0.5f;
                float pCy = sp.pos.y + sp.h * 0.5f;
                if (pCx > 214.0f && pCx < 266.0f && pCy > 92.0f && pCy < 126.0f) {
                    score -= 480.0f * timeDecay;
                }
                if (pCy > 48.0f && pCy < 74.0f && ((pCx > 136.0f && pCx < 198.0f) || (pCx > 298.0f && pCx < 360.0f))) {
                    score -= 480.0f * timeDecay;
                }
            }

            // Early aggressive fireball-alignment reward (rewards fast kills before Phase 3 attrition!)
            if (k == 8 && sp.hasWeapon && sp.weaponCooldown <= 0.18f && !sp.inWater && hitsTaken == 0) {
                float midCy = sp.pos.y + sp.h * 0.5f;
                float bMidCy = bBox.CenterY();
                if (AbsF(midCy - bMidCy) <= 20.0f) {
                    score += 360.0f;
                    // Extra bonus for chest-high jump shot that Boss cannot micro-hop over!
                    if (midCy <= boss.floorY - 13.0f && midCy >= boss.floorY - 32.0f) score += 260.0f;
                }
            }
        }

        // Terminal positional & offensive shaping
        const float endCx = sp.pos.x + sp.w * 0.5f;
        const float endCy = sp.pos.y + sp.h * 0.5f;
        const AABB& endB  = fc.bossBox[GM_HORIZON - 1];
        const float bCx   = endB.CenterX();
        const float bCy   = endB.CenterY();
        const float distX = AbsF(bCx - endCx);

        if (!sp.hasWeapon && !gotWeaponNow) {
            score -= AbsF(endCx - qTargetX) * 28.0f;
            score -= AbsF(endCy - qTargetY) * 8.0f;
        } else {
            float idealDist = (roleIdx == 0) ? 124.0f : ((roleIdx == 1) ? 122.0f : 132.0f);
            float distErr   = AbsF(distX - idealDist);
            score -= distErr * 4.2f;

            if (!fc.bossRecover[GM_HORIZON - 1] && distX < 76.0f) {
                score -= (76.0f - distX) * 16.0f;
            }

            float yDiff = AbsF(endCy - (bCy - 2.0f));
            if (yDiff <= 22.0f && !sp.inWater) {
                score += (22.0f - yDiff) * 18.0f;
                if (endCy <= boss.floorY - 12.0f && endCy >= boss.floorY - 34.0f && sp.weaponCooldown <= 0.15f) {
                    score += 220.0f;
                }
            } else if (!sp.inWater) {
                score -= yDiff * 3.8f;
            }

            if (roleIdx != 1) {
                if (endCx < 104.0f)       score -= (104.0f - endCx) * 65.0f;
                else if (endCx > 376.0f)  score -= (endCx - 376.0f) * 65.0f;
                // Extra penalty if Boss sits between player and arena center near an edge (corner-trap avoidance!)
                if ((endCx < 135.0f && bCx > endCx && bCx < 230.0f) ||
                    (endCx > 345.0f && bCx < endCx && bCx > 250.0f)) {
                    score -= 420.0f;
                }
            } else {
                if (sp.inWater) {
                    if (sp.breath < 18.0f) {
                        float bubX = (endCx < 140.0f) ? 40.0f : ((endCx > 340.0f) ? 440.0f : 248.0f);
                        score -= AbsF(endCx - bubX) * 18.0f;
                    } else {
                        float exitX = (bCx > 240.0f) ? 72.0f : 408.0f;
                        score -= AbsF(endCx - exitX) * 9.0f;
                        score -= MaxVal(0.0f, endCy - 186.0f) * 12.0f;
                    }
                } else {
                    if (endCx < 80.0f)       score -= (80.0f - endCx) * 18.0f;
                    else if (endCx > 400.0f) score -= (endCx - 400.0f) * 18.0f;
                }
            }

            if (roleIdx == 2 && sp.gravDir < 0) {
                score -= 220.0f;
                if (boss.arenaPhase >= 3 && ((endCx > 136.0f && endCx < 198.0f) || (endCx > 298.0f && endCx < 360.0f))) {
                    score -= 700.0f;
                }
            }

            if ((boss.phase == BPHASE_RECOVER && boss.phaseTimer > 0.25f) && distX < 92.0f && !sp.inWater && sp.gravDir > 0) {
                score += MaxVal(0.0f, 92.0f - distX) * 4.5f;
                if (endCy < endB.Top()) score += 260.0f;
            }
        }

        // Mild hysteresis against jitter on equal-value actions
        uint16_t prevDir = mem.prevHeld & (kL | kR);
        uint16_t curDir  = ap.m0 & (kL | kR);
        if (prevDir != 0 && curDir == prevDir) score += 12.0f;
        if (hitsTaken == 0 && (ap.m0 & kFlp) == 0 && (ap.m1 & kFlp) == 0) score += 6.0f;
        return score;
    };

    // Helper for stomp height above boss box (inline lambda cannot capture undeclared function)
    auto checkPlanSafeNow = [&](uint16_t mask) -> bool {
        PlayerState sp = p;
        InputState sin;
        sin.prevHeld = mem.prevHeld;
        sin.held = mem.prevHeld;
        for (int k = 0; k < 4; ++k) {
            uint16_t h = mask;
            if (k > 0) h &= static_cast<uint16_t>(~kFlp);
            sin.UpdateFromHeld(h);
            PlayerStepResult pr = StepPlayerPhysics(sp, sin, role, map, FIXED_DT);
            sp = pr.state;
            if (pr.events.hitWaterReset || pr.events.hitLethalSpike || pr.events.fellOutOfWorld) return false;
            AABB pBox = sp.Box();
            if (sp.invulnTimer <= 0.0f) {
                if (pBox.Overlaps(fc.bossBox[k]) && !fc.bossRecover[k]) return false;
                for (int hi = 0; hi < fc.hazCount[k]; ++hi) {
                    if (fc.hazState[k][hi] == 1 && pBox.Overlaps(fc.hazBox[k][hi])) return false;
                }
            }
        }
        return true;
    };

    uint16_t chosenMove = 0;
    if (!urgentReplan) {
        uint16_t contMask = (mem.planAge < mem.planSwitchTick) ? mem.plannedMask0 : mem.plannedMask1;
        contMask &= static_cast<uint16_t>(~kFlp);
        if (checkPlanSafeNow(contMask)) {
            chosenMove = contMask;
            ++mem.planAge;
        } else {
            urgentReplan = true;
        }
    }

    if (urgentReplan) {
        ActionPlan plans[32];
        int nPlans = 0;
        auto addP = [&](uint16_t m0, int sw, uint16_t m1, bool pf0 = false, bool pfs = false) {
            if (nPlans < 32) plans[nPlans++] = { m0, sw, m1, pf0, pfs };
        };

        if (p.inWater && roleIdx == 1) {
            addP(kJ | kRun,           GM_HORIZON, kJ | kRun);
            addP(kL | kJ | kRun,      GM_HORIZON, kL | kJ | kRun);
            addP(kR | kJ | kRun,      GM_HORIZON, kR | kJ | kRun);
            addP(kL | kRun,           GM_HORIZON, kL | kRun);
            addP(kR | kRun,           GM_HORIZON, kR | kRun);
            addP(kDn | kRun,          GM_HORIZON, kDn | kRun);
            addP(kDn | kL | kRun,     GM_HORIZON, kDn | kL | kRun);
            addP(kDn | kR | kRun,     GM_HORIZON, kDn | kR | kRun);
            addP(kL | kJ | kRun,      8,          kR | kJ | kRun);
            addP(kR | kJ | kRun,      8,          kL | kJ | kRun);
            addP(0,                   GM_HORIZON, 0);
        } else {
            addP(0,                   GM_HORIZON, 0);
            addP(kL | kRun,           GM_HORIZON, kL | kRun);
            addP(kR | kRun,           GM_HORIZON, kR | kRun);
            addP(kL,                  GM_HORIZON, kL);
            addP(kR,                  GM_HORIZON, kR);
            addP(kJ,                  GM_HORIZON, kJ);
            addP(kL | kRun | kJ,      GM_HORIZON, kL | kRun | kJ);
            addP(kR | kRun | kJ,      GM_HORIZON, kR | kRun | kJ);
            // Multi-height precision hops (micro 2t, short 5t, medium 9t)
            addP(kL | kRun | kJ,      2,          kL | kRun);
            addP(kR | kRun | kJ,      2,          kR | kRun);
            addP(kJ,                  5,          0);
            addP(kL | kRun | kJ,      5,          kL | kRun);
            addP(kR | kRun | kJ,      5,          kR | kRun);
            addP(kL | kRun | kJ,      9,          kL | kRun);
            addP(kR | kRun | kJ,      9,          kR | kRun);
            // Delayed jumps (time shockwave / dash vault cleanly)
            addP(kL | kRun,           4,          kL | kRun | kJ);
            addP(kR | kRun,           4,          kR | kRun | kJ);
            addP(kL | kRun,           8,          kL | kRun | kJ);
            addP(kR | kRun,           8,          kR | kRun | kJ);
            // Grounded feints / jukes (bait lead-aimed bolts & ceiling beams, then reverse)
            addP(kL | kRun,           6,          kR | kRun);
            addP(kR | kRun,           6,          kL | kRun);
            // Mid-air drift reversals (leap cleanly over Boss & punish from behind)
            addP(kL | kRun | kJ,      7,          kR | kRun | kJ);
            addP(kR | kRun | kJ,      7,          kL | kRun | kJ);
            addP(kL | kRun | kJ,      11,         kR | kRun);
            addP(kR | kRun | kJ,      11,         kL | kRun);

            if (roleIdx == 2 && p.flipCooldown <= 0.08f) {
                addP(kFlp,            1,          0,             true,  false);
                addP(kFlp | kL | kRun,1,          kL | kRun,     true,  false);
                addP(kFlp | kR | kRun,1,          kR | kRun,     true,  false);
                addP(kL | kRun,       5,          kFlp | kL | kRun, false, true);
                addP(kR | kRun,       5,          kFlp | kR | kRun, false, true);
            }
        }

        int bestIdx = 0;
        float bestScore = -1e30f;
        for (int pi = 0; pi < nPlans; ++pi) {
            float sc = evalPlan(plans[pi]);
            if (sc > bestScore) {
                bestScore = sc;
                bestIdx = pi;
            }
        }

        const ActionPlan& win = plans[bestIdx];
        chosenMove = win.m0;
        if ((chosenMove & kJ) && (mem.prevHeld & kJ) && p.onGround && !p.inWater) {
            chosenMove &= static_cast<uint16_t>(~kJ);
        }
        if ((chosenMove & kFlp) && (mem.prevHeld & kFlp)) {
            chosenMove &= static_cast<uint16_t>(~kFlp);
        }
        mem.plannedMask0   = win.m0;
        mem.plannedMask1   = win.m1;
        mem.planSwitchTick = win.sw;
        mem.planAge        = 1;
    }

    // 60 Hz Frame-Perfect Orb-Walking Fireball Injection (zero movement compromise!)
    if (p.hasWeapon && p.weaponCooldown <= 0.0f && !(mem.prevHeld & (1u << ACT_SHOOT)) && !p.inWater) {
        int8_t moveDir = 0;
        if (chosenMove & kL) moveDir -= 1;
        if (chosenMove & kR) moveDir += 1;
        int8_t naturalDir = (moveDir != 0) ? moveDir : p.facing;
        int8_t bossDir = ((boss.pos.x + boss.w * 0.5f) >= (p.pos.x + p.w * 0.5f)) ? 1 : -1;

        bool hitWalkA = false, hitWalkB = false;
        if (PredictPlayerShotHitsBoss(p, naturalDir, boss, map, pool, fc, hitWalkA)) {
            chosenMove |= (1u << ACT_SHOOT);
        } else if (naturalDir != bossDir && PredictPlayerShotHitsBoss(p, bossDir, boss, map, pool, fc, hitWalkB)) {
            // 1-tick flick-shot turn toward Boss while kiting, ONLY if verified collision-free!
            uint16_t flickMask = static_cast<uint16_t>(
                (chosenMove & static_cast<uint16_t>(~(kL | kR))) |
                ((bossDir > 0) ? kR : kL) |
                (1u << ACT_SHOOT)
            );
            if (checkPlanSafeNow(flickMask)) {
                chosenMove = flickMask;
            }
        } else if (hitWalkA) {
            // Clear an approaching walker directly in front of player
            chosenMove |= (1u << ACT_SHOOT);
        }
    }

    mem.prevHeld        = chosenMove;
    mem.lastBossPhase   = static_cast<int>(boss.phase);
    mem.lastActiveCount = pool.activeCount;
    mem.lastOnGround    = p.onGround;
    mem.lastInWater     = p.inWater;
    mem.lastGravDir     = p.gravDir;
    return chosenMove;
}

SimOutcome RunSingleBossMatch(
    SimWorkspace& ws,
    const char* arenaPath,
    int roleIdx,
    uint32_t seed,
    BossAiMode mode,
    BotTier botTier,
    ReplayRecord* recordOut,
    const ReplayRecord* playbackIn,
    const BossAiWeights* customW = nullptr,
    const BossNetQuantized* customNet = nullptr,
    int bossHpOverride = 0
) noexcept {
    SimOutcome out;
    if (!LoadArenaFast(arenaPath, ws, seed)) {
        out.loadFailed = true;
        return out;
    }
    ws.grid.Init();
    ws.botMem.Reset();

    const RoleDef& role = kRoles[roleIdx];
    PlayerState player;
    player.ResetAt(static_cast<float>(ws.map.spawnTileX * TILE_SIZE + 2),
                   static_cast<float>(ws.map.spawnTileY * TILE_SIZE + 2),
                   1, role, false);
    BossState boss;
    boss.Reset(20.0f * TILE_SIZE, 8.0f * TILE_SIZE, ws.map, mode);
    if (bossHpOverride > 0) {
        boss.hp = bossHpOverride;
        boss.maxHp = bossHpOverride;
    }

    SeededRng bossRng; bossRng.Seed(seed ^ 0x5A5A1234u);
    SeededRng botRng;  botRng.Seed(seed ^ 0xA5A54321u);

    if (recordOut) recordOut->Reset(seed, static_cast<uint8_t>(roleIdx), 5);

    InputState in;
    constexpr int MAX_TICKS = 7200;

    for (int t = 0; t < MAX_TICKS; ++t) {
        uint16_t held = 0;
        int8_t directRole = -1;
        if (playbackIn) {
            if (!playbackIn->ReadTick(static_cast<uint16_t>(t), held, directRole)) break;
        } else if (botTier == BOT_GRANDMASTER) {
            held = ComputeGrandmasterBotInput(roleIdx, player, boss, ws.map, ws.pool, ws.botMem, t);
        } else {
            held = ComputeLegacyBotInput(roleIdx, player, boss, ws.pool, botRng, t);
        }
        if (recordOut) recordOut->RecordTick(held, directRole);

        in.UpdateFromHeld(held);
        ws.map.UpdateDynamicTiles(FIXED_DT);
        PlayerStepResult pr = StepPlayerPhysics(player, in, role, ws.map, FIXED_DT);
        player = pr.state;

        auto applyPlayerDamage = [&](float knockDirX, bool creditBoss, float bossReward) {
            if (!player.alive || player.invulnTimer > 0.0f) return;
            player.hp -= 1;
            ++out.bossDmgDealt;
            if (creditBoss) NotifyBossMoveHit(boss, bossReward);
            if (player.inWater) ++out.underwaterHits;
            if (player.hp <= 0) {
                player.hp = 0;
                player.alive = false;
            } else {
                player.invulnTimer = PhysConst::INVULN_TIME;
                player.vel.x = knockDirX * 140.0f;
                player.vel.y = -static_cast<float>(player.gravDir) * 210.0f;
                player.onGround = false;
            }
        };

        if (pr.events.hitWaterReset || pr.events.hitLethalSpike || pr.events.fellOutOfWorld) {
            out.bossDmgDealt += player.hp;
            player.hp = 0;
            player.alive = false;
            out.ticks = t + 1;
            out.playerWon = false;
            break;
        }
        if (pr.events.didSuffocateDmg) {
            applyPlayerDamage(0.0f, false, 0.0f);
            if (!player.alive) {
                out.ticks = t + 1;
                out.playerWon = false;
                break;
            }
        }
        if (pr.events.didBonkTile) {
            int res = ws.map.TriggerTileAction(pr.events.bonkTileX, pr.events.bonkTileY, role.abil, player.gravDir, false);
            if (res == 2) { player.hasWeapon = true; player.weaponCooldown = 0.0f; }
        }
        if (pr.events.didTouchCeilSw) {
            int res = ws.map.TriggerTileAction(pr.events.ceilSwX, pr.events.ceilSwY, role.abil, player.gravDir, false);
            if (res == 2) { player.hasWeapon = true; player.weaponCooldown = 0.0f; }
        }
        if (pr.events.didShoot) {
            float sx = player.pos.x + ((player.facing > 0) ? (player.w + 1.0f) : -9.0f);
            ws.pool.Spawn(ENT_PLAYER_SHOT, sx, player.pos.y + 3.0f, 8.0f, 8.0f, static_cast<float>(player.facing) * 255.0f, 0.0f);
        }

        ProjectileHit pHits[8];
        int nHits = StepEntitiesPhysics(ws.pool, ws.map, FIXED_DT, pHits, 8);
        for (int h = 0; h < nHits; ++h) {
            int res = ws.map.TriggerTileAction(pHits[h].tx, pHits[h].ty, role.abil, player.gravDir, true);
            if (res == 2) { player.hasWeapon = true; player.weaponCooldown = 0.0f; }
        }
        StepBossAI(boss, player, in, role, ws.map, ws.pool, bossRng, FIXED_DT, customW, customNet);
        if (boss.arenaPhase > out.maxPhaseReached) out.maxPhaseReached = boss.arenaPhase;
        ws.grid.Rebuild(ws.pool);

        AABB pBox = player.Box();
        const float preStompVy = player.vel.y;
        bool stompedThisTick = false;
        ws.grid.QueryAABB(pBox, [&](uint16_t id) -> bool {
            if (!player.alive) return false;
            if (!ws.pool.active[id] || (ws.pool.flags[id] & EFLAG_SQUASHED)) return true;
            uint8_t k = ws.pool.kind[id];
            AABB eBox = ws.pool.GetBox(id);
            if (!pBox.Overlaps(eBox)) return true;
            if (k == ENT_BOSS_SHOT) {
                if ((ws.pool.flags[id] & EFLAG_BOSS_BARRIER) && ws.pool.timer[id] < 0.55f) return true;
                float knockX = (pBox.CenterX() < eBox.CenterX()) ? -1.0f : 1.0f;
                applyPlayerDamage(knockX, true, 1.0f);
                if (!(ws.pool.flags[id] & EFLAG_BOSS_BARRIER)) ws.pool.Despawn(id);
                if (!player.alive) return false;
            } else if (ws.pool.IsEnemy(id)) {
                bool isStomp = false;
                if (stompedThisTick) {
                    float savedVy = player.vel.y;
                    player.vel.y = preStompVy;
                    isStomp = IsStompContact(player, eBox, role, ws.map);
                    player.vel.y = savedVy;
                } else {
                    isStomp = IsStompContact(player, eBox, role, ws.map);
                }
                if (isStomp) {
                    float bounce = (player.stompCombo == 0) ? PhysConst::STOMP_BOUNCE_1 : PhysConst::STOMP_BOUNCE_2;
                    player.vel.y = -static_cast<float>(player.gravDir) * bounce;
                    player.jumpCutApplied = false;
                    ++player.stompCombo;
                    stompedThisTick = true;
                    ws.pool.flags[id] |= EFLAG_SQUASHED;
                    ws.pool.timer[id] = 0.0f;
                    ws.pool.velX[id] = 0.0f;
                } else {
                    float knockX = (pBox.CenterX() < eBox.CenterX()) ? -1.0f : 1.0f;
                    applyPlayerDamage(knockX, false, 0.0f);
                    if (!player.alive) return false;
                }
            }
            return true;
        });

        for (uint16_t i = 0; i < ws.pool.activeCount; ) {
            uint16_t id = ws.pool.denseList[i];
            if (ws.pool.kind[id] != ENT_PLAYER_SHOT) { ++i; continue; }
            AABB sBox = ws.pool.GetBox(id);
            bool consumed = false;
            if (boss.active && player.alive && sBox.Overlaps(boss.Box())) {
                if (boss.TakeDamage(2)) {
                    BossEvents phaseEv{};
                    ApplyBossArenaPhase(boss, ws.map, phaseEv);
                    if (boss.arenaPhase > out.maxPhaseReached) out.maxPhaseReached = boss.arenaPhase;
                    ws.pool.Despawn(id);
                    consumed = true;
                }
            }
            if (!consumed) {
                ws.grid.QueryAABB(sBox, [&](uint16_t eid) -> bool {
                    if (eid == id || !ws.pool.active[eid] || !ws.pool.IsEnemy(eid)) return true;
                    if (ws.pool.flags[eid] & EFLAG_SQUASHED) return true;
                    if (sBox.Overlaps(ws.pool.GetBox(eid))) {
                        ws.pool.flags[eid] |= EFLAG_SQUASHED;
                        ws.pool.timer[eid] = 0.0f;
                        ws.pool.velX[eid] = 0.0f;
                        ws.pool.Despawn(id);
                        consumed = true;
                        return false;
                    }
                    return true;
                });
            }
            if (!consumed) ++i;
        }

        if (boss.active && player.alive && player.Box().Overlaps(boss.Box())) {
            const AABB bBox = boss.Box();
            bool isBossStomp = false;
            if (stompedThisTick) {
                float savedVy = player.vel.y;
                player.vel.y = preStompVy;
                isBossStomp = IsStompContact(player, bBox, role, ws.map);
                player.vel.y = savedVy;
            } else {
                isBossStomp = IsStompContact(player, bBox, role, ws.map);
            }
            if (isBossStomp && boss.phase == BPHASE_RECOVER) {
                if (boss.TakeDamage(2)) {
                    ++out.stompHitsOnBoss;
                    BossEvents phaseEv{};
                    ApplyBossArenaPhase(boss, ws.map, phaseEv);
                    if (boss.arenaPhase > out.maxPhaseReached) out.maxPhaseReached = boss.arenaPhase;
                }
                bool capP3SpikeBounce = false;
                if (player.gravDir > 0) {
                    float targetY = bBox.Top() - player.h - 0.5f;
                    int txL = FastFloor((player.pos.x + 1.0f) / static_cast<float>(TILE_SIZE));
                    int txR = FastFloor((player.pos.x + player.w - 1.0f) / static_cast<float>(TILE_SIZE));
                    int tyTop = FastFloor(targetY / static_cast<float>(TILE_SIZE));
                    bool blocked = false;
                    for (int tx = txL; tx <= txR; ++tx) {
                        if (ws.map.IsSolidFor(tx, tyTop, role.abil, player.gravDir)) { blocked = true; break; }
                    }
                    if (blocked) {
                        float safeY = static_cast<float>((tyTop + 1) * TILE_SIZE) + 0.5f;
                        if (safeY > targetY) targetY = safeY;
                    }
                    player.pos.y = targetY;
                    int tyCur = FastFloor(player.pos.y / static_cast<float>(TILE_SIZE));
                    for (int tyChk = tyCur; tyChk >= tyCur - 3 && !capP3SpikeBounce; --tyChk) {
                        for (int tx = txL - 1; tx <= txR + 1; ++tx) {
                            if (ws.map.GetBase(tx, tyChk) == TILE_SPIKE_DOWN) {
                                capP3SpikeBounce = true;
                                break;
                            }
                        }
                    }
                } else {
                    float targetY = bBox.Bottom() + 0.5f;
                    int txL = FastFloor((player.pos.x + 1.0f) / static_cast<float>(TILE_SIZE));
                    int txR = FastFloor((player.pos.x + player.w - 1.0f) / static_cast<float>(TILE_SIZE));
                    int tyBot = FastFloor((targetY + player.h) / static_cast<float>(TILE_SIZE));
                    bool blocked = false;
                    for (int tx = txL; tx <= txR; ++tx) {
                        if (ws.map.IsSolidFor(tx, tyBot, role.abil, player.gravDir)) { blocked = true; break; }
                    }
                    if (blocked) {
                        float safeY = static_cast<float>(tyBot * TILE_SIZE) - player.h - 0.5f;
                        if (safeY < targetY) targetY = safeY;
                    }
                    player.pos.y = targetY;
                }
                const float playerCenterX = player.pos.x + player.w * 0.5f;
                if (capP3SpikeBounce) {
                    player.vel.y = -140.0f;
                    player.vel.x = (playerCenterX < bBox.CenterX()) ? -145.0f : 145.0f;
                    if (player.invulnTimer < 0.30f) player.invulnTimer = 0.30f;
                } else {
                    player.vel.y = -static_cast<float>(player.gravDir) * 320.0f;
                    player.vel.x = (playerCenterX < bBox.CenterX()) ? -120.0f : 120.0f;
                    if (player.invulnTimer < 0.20f) player.invulnTimer = 0.20f;
                }
                player.jumpCutApplied = true;
            } else {
                float knockX = (player.pos.x + player.w * 0.5f < bBox.CenterX()) ? -1.0f : 1.0f;
                applyPlayerDamage(knockX, true, 1.0f);
            }
        }

        out.ticks = t + 1;
        if (!player.alive || player.hp <= 0) { out.playerWon = false; break; }
        if (boss.defeated) { out.playerWon = true; break; }
    }

    out.finalBossHp = boss.hp;
    out.finalPlyHp  = player.hp;
    std::memcpy(out.moveUsage, boss.moveUsage, sizeof(out.moveUsage));
    out.totalMoves  = boss.totalMovesUsed;
    return out;
}

// Head-to-head duel: Hybrid Boss vs Legacy Markov Boss (mirrored spawns & alternating step order).
struct DuelOutcome {
    bool     loadFailed    = false;
    int      winner        = 0;
    int      ticks         = 0;
    int      newFinalHp    = 0;
    int      oldFinalHp    = 0;
    uint32_t newMoves[BM_COUNT] = {};
    uint32_t oldMoves[BM_COUNT] = {};
    uint32_t newTotalMoves = 0;
    uint32_t oldTotalMoves = 0;
    double   newAiUs       = 0.0;
    double   oldAiUs       = 0.0;
};

PlayerState WrapBossAsTarget(const BossState& b) noexcept {
    PlayerState ps;
    ps.pos       = b.pos;
    ps.prevPos   = b.prevPos;
    ps.vel       = b.vel;
    ps.w         = b.w;
    ps.h         = b.h;
    ps.facing    = b.facing;
    ps.gravDir   = 1;
    ps.onGround  = (b.pos.y + b.h >= b.floorY - 1.5f);
    ps.inWater   = false;
    ps.hasWeapon      = (b.phase == BPHASE_TELEGRAPH || (b.phase == BPHASE_EXECUTE && !b.moveFired));
    ps.weaponCooldown = ps.hasWeapon ? 0.0f : 0.65f;
    ps.alive     = !b.defeated;
    ps.hp        = b.hp;
    ps.maxHp     = b.maxHp;
    return ps;
}

uint16_t InferBossActionMask(const BossState& b) noexcept {
    uint16_t h = 0;
    if (b.vel.x < -15.0f) h |= (1u << ACT_LEFT);
    else if (b.vel.x > 15.0f) h |= (1u << ACT_RIGHT);
    if (AbsF(b.vel.x) > 120.0f) h |= (1u << ACT_RUN);
    if (b.vel.y < -60.0f) h |= (1u << ACT_JUMP);
    if (b.phase == BPHASE_EXECUTE && !b.moveFired) h |= (1u << ACT_SHOOT);
    return h;
}

DuelOutcome RunBossVsBossDuel(
    SimWorkspace& ws,
    const char* arenaPath,
    uint32_t seed,
    bool newOnLeft,
    const BossNetQuantized* newNet = nullptr,
    bool measureTiming = false
) noexcept {
    DuelOutcome out;
    if (!LoadArenaFast(arenaPath, ws, seed)) {
        out.loadFailed = true;
        return out;
    }
    std::memset(ws.duelOwners, 0xFF, sizeof(ws.duelOwners));

    constexpr float LEFT_X  = 112.0f;
    constexpr float RIGHT_X = 334.0f;
    constexpr int   DUEL_HP = BossState::DEFAULT_MAX_HP;

    BossState bNew, bOld;
    bNew.Reset(newOnLeft ? LEFT_X : RIGHT_X, 8.0f * TILE_SIZE, ws.map, BOSS_AI_HYBRID_NN);
    bOld.Reset(newOnLeft ? RIGHT_X : LEFT_X, 8.0f * TILE_SIZE, ws.map, BOSS_AI_MARKOV);
    bNew.hp = bNew.maxHp = DUEL_HP;
    bOld.hp = bOld.maxHp = DUEL_HP;
    bNew.facing = newOnLeft ? 1 : -1;
    bOld.facing = newOnLeft ? -1 : 1;

    SeededRng rngNew; rngNew.Seed(seed ^ 0x13579BDFu);
    SeededRng rngOld; rngOld.Seed(seed ^ 0x2468ACE0u);

    InputState inForNew, inForOld;
    constexpr int MAX_TICKS = 7200;

    auto stepOneBoss = [&](BossState& self, const BossState& opp, InputState& oppIn, SeededRng& rng, uint8_t ownerId, double& usAccum) {
        uint8_t prevActive[MAX_ENTITIES];
        std::memcpy(prevActive, ws.pool.active, sizeof(prevActive));

        PlayerState oppView = WrapBossAsTarget(opp);
        oppIn.UpdateFromHeld(InferBossActionMask(opp));

        auto t0 = measureTiming ? std::chrono::high_resolution_clock::now() : std::chrono::high_resolution_clock::time_point{};
        StepBossAI(self, oppView, oppIn, kRoles[0], ws.map, ws.pool, rng, FIXED_DT,
                   nullptr, (self.aiMode == BOSS_AI_HYBRID_NN) ? newNet : nullptr, ws.duelOwners, ownerId);
        if (measureTiming) {
            auto t1 = std::chrono::high_resolution_clock::now();
            usAccum += std::chrono::duration<double, std::micro>(t1 - t0).count();
        }

        for (uint16_t i = 0; i < ws.pool.activeCount; ++i) {
            uint16_t id = ws.pool.denseList[i];
            if (!prevActive[id]) ws.duelOwners[id] = ownerId;
        }
    };

    for (int t = 0; t < MAX_TICKS; ++t) {
        ws.map.UpdateDynamicTiles(FIXED_DT);
        StepEntitiesPhysics(ws.pool, ws.map, FIXED_DT);

        if (newOnLeft) {
            stepOneBoss(bNew, bOld, inForNew, rngNew, 0, out.newAiUs);
            stepOneBoss(bOld, bNew, inForOld, rngOld, 1, out.oldAiUs);
        } else {
            stepOneBoss(bOld, bNew, inForOld, rngOld, 1, out.oldAiUs);
            stepOneBoss(bNew, bOld, inForNew, rngNew, 0, out.newAiUs);
        }

        AABB newBox = bNew.Box();
        AABB oldBox = bOld.Box();
        for (uint16_t i = 0; i < ws.pool.activeCount; ) {
            uint16_t id = ws.pool.denseList[i];
            uint8_t own = ws.duelOwners[id];
            if (own > 1 || (ws.pool.flags[id] & EFLAG_SQUASHED)) { ++i; continue; }

            uint8_t k = ws.pool.kind[id];
            bool isShot  = (k == ENT_BOSS_SHOT);
            bool isEnemy = ws.pool.IsEnemy(id);
            if (!isShot && !isEnemy) { ++i; continue; }
            if (isShot && (ws.pool.flags[id] & EFLAG_BOSS_BARRIER) && ws.pool.timer[id] < 0.55f) { ++i; continue; }

            BossState& victim   = (own == 0) ? bOld : bNew;
            BossState& attacker = (own == 0) ? bNew : bOld;
            const AABB& vBox    = (own == 0) ? oldBox : newBox;
            if (vBox.Overlaps(ws.pool.GetBox(id))) {
                bool wasInvuln = (victim.invulnTimer > 0.0f);
                victim.TakeDamage(isShot ? 2 : 1);
                if (!wasInvuln) NotifyBossMoveHit(attacker, 1.0f);
                if (!(isShot && (ws.pool.flags[id] & EFLAG_BOSS_BARRIER))) {
                    ws.pool.Despawn(id);
                    ws.duelOwners[id] = 0xFF;
                    continue;
                }
            }
            ++i;
        }

        if (bNew.active && bOld.active && newBox.Overlaps(oldBox)) {
            bool newAtk = (bNew.phase == BPHASE_EXECUTE && (bNew.currentMove == BM_DASH_CHARGE || bNew.currentMove == BM_METEOR_LEAP));
            bool oldAtk = (bOld.phase == BPHASE_EXECUTE && (bOld.currentMove == BM_DASH_CHARGE || bOld.currentMove == BM_METEOR_LEAP));
            if (newAtk && bOld.invulnTimer <= 0.0f) { bOld.TakeDamage(2); NotifyBossMoveHit(bNew, 1.0f); }
            if (oldAtk && bNew.invulnTimer <= 0.0f) { bNew.TakeDamage(2); NotifyBossMoveHit(bOld, 1.0f); }
            float push = (bNew.pos.x <= bOld.pos.x) ? -6.0f : 6.0f;
            bNew.pos.x += push;
            bOld.pos.x -= push;
        }

        out.ticks = t + 1;
        if (bNew.defeated || bOld.defeated) break;
    }

    out.newFinalHp = bNew.hp;
    out.oldFinalHp = bOld.hp;
    if (bOld.defeated && !bNew.defeated)      out.winner = +1;
    else if (bNew.defeated && !bOld.defeated) out.winner = -1;
    else if (bNew.hp > bOld.hp)               out.winner = +1;
    else if (bOld.hp > bNew.hp)               out.winner = -1;
    else                                      out.winner = 0;

    std::memcpy(out.newMoves, bNew.moveUsage, sizeof(out.newMoves));
    std::memcpy(out.oldMoves, bOld.moveUsage, sizeof(out.oldMoves));
    out.newTotalMoves = bNew.totalMovesUsed;
    out.oldTotalMoves = bOld.totalMovesUsed;
    return out;
}

struct RoleBenchSummary {
    bool     loadFailed     = false;
    int      roleMatches[3] = {};
    int      roleWins[3]    = {};
    double   roleSecSum[3]  = {};
    double   roleBossHpSum[3] = {};
    double   rolePlyDmgSum[3] = {};
    int      totalStomps    = 0;
    int      totalWaterHits = 0;
    int      reachedP2      = 0;
    int      reachedP3      = 0;
    uint64_t totalMoveUsage[BM_COUNT] = {};
    uint64_t grandTotalMoves = 0;
    double   entropy        = 0.0;
    double   wallSec        = 0.0;
    uint64_t allocs         = 0;
    bool     replayOk       = true;
};

RoleBenchSummary Run3RoleBenchmark(
    const char* arenaPath,
    BossAiMode mode,
    BotTier botTier,
    int totalMatches,
    bool verifyReplay,
    bool printSamples,
    const BossNetQuantized* customNet = nullptr,
    int bossHpOverride = 0
) noexcept {
    RoleBenchSummary s;
    auto t0 = std::chrono::high_resolution_clock::now();
    AllocStats::ResetMax();
    AllocStats::BeginFrame();

    for (int m = 0; m < totalMatches; ++m) {
        int roleIdx = m % 3;
        uint32_t seed = 202600u + static_cast<uint32_t>(m);
        bool doRep = verifyReplay && (m == 0 || m == 1 || m == 2);

        SimOutcome res = RunSingleBossMatch(g_ws, arenaPath, roleIdx, seed, mode, botTier,
                                            doRep ? &g_replay : nullptr, nullptr, nullptr, customNet, bossHpOverride);
        if (res.loadFailed) {
            s.loadFailed = true;
            break;
        }
        if (doRep) {
            SimOutcome rep = RunSingleBossMatch(g_ws, arenaPath, roleIdx, seed, mode, botTier,
                                                nullptr, &g_replay, nullptr, customNet, bossHpOverride);
            if (rep.loadFailed) {
                s.loadFailed = true;
                break;
            }
            if (rep.playerWon != res.playerWon || rep.ticks != res.ticks ||
                rep.finalBossHp != res.finalBossHp || rep.finalPlyHp != res.finalPlyHp ||
                rep.totalMoves != res.totalMoves || rep.maxPhaseReached != res.maxPhaseReached) {
                s.replayOk = false;
            }
            if (printSamples) {
                std::printf("  [Sample #%d %-11s] won=%d ticks=%d bossHP=%2d plyHP=%d maxP=%u stomps=%d wtrHits=%d moves=%u\n",
                            m, kRoles[roleIdx].displayName, res.playerWon, res.ticks,
                            res.finalBossHp, res.finalPlyHp, res.maxPhaseReached, res.stompHitsOnBoss, res.underwaterHits, res.totalMoves);
            }
        }

        ++s.roleMatches[roleIdx];
        if (res.playerWon) ++s.roleWins[roleIdx];
        s.roleSecSum[roleIdx]    += static_cast<double>(res.ticks) / 60.0;
        s.roleBossHpSum[roleIdx] += static_cast<double>(res.finalBossHp);
        s.rolePlyDmgSum[roleIdx] += static_cast<double>(res.bossDmgDealt);
        s.totalStomps            += res.stompHitsOnBoss;
        s.totalWaterHits         += res.underwaterHits;
        if (res.maxPhaseReached >= 2) ++s.reachedP2;
        if (res.maxPhaseReached >= 3) ++s.reachedP3;
        for (int k = 0; k < BM_COUNT; ++k) s.totalMoveUsage[k] += res.moveUsage[k];
        s.grandTotalMoves += res.totalMoves;
    }

    s.allocs = AllocStats::EndFrame();
    auto t1 = std::chrono::high_resolution_clock::now();
    s.wallSec = std::chrono::duration<double>(t1 - t0).count();

    for (int k = 0; k < BM_COUNT; ++k) {
        if (s.totalMoveUsage[k] > 0 && s.grandTotalMoves > 0) {
            double p = static_cast<double>(s.totalMoveUsage[k]) / static_cast<double>(s.grandTotalMoves);
            s.entropy -= p * std::log2(p);
        }
    }
    return s;
}

// ============================================================================
// 3. MULTI-THREADED EVOLUTION STRATEGY TRAINER (Trained vs Grandmaster Bot!)
// ============================================================================
constexpr int kFlatI8Count =
    4 * 9 + 4 + 8 * 4 + 8 +
    3 * (BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT + BossNetQuantized::GRU_H) +
    BossNetQuantized::MLP_H * BossNetQuantized::MLP_IN + BossNetQuantized::MLP_H +
    BossNetQuantized::POS_OUT * BossNetQuantized::MLP_H + BossNetQuantized::POS_OUT +
    BossNetQuantized::ACT_OUT * BossNetQuantized::MLP_H + BossNetQuantized::ACT_OUT;

constexpr int kScalarCount = 6;
constexpr int kGenomeDim   = kFlatI8Count + kScalarCount;

void NetToGenome(const BossNetQuantized& net, float g[kGenomeDim]) noexcept {
    int p = 0;
    auto pushI8 = [&](const int8_t* arr, int n) {
        for (int i = 0; i < n; ++i) g[p++] = static_cast<float>(arr[i]);
    };
    pushI8(&net.dwW[0][0], 4 * 9); pushI8(net.dwB, 4);
    pushI8(&net.pwW[0][0], 8 * 4); pushI8(net.pwB, 8);
    pushI8(&net.gruWz[0][0], BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT); pushI8(net.gruBz, BossNetQuantized::GRU_H);
    pushI8(&net.gruWr[0][0], BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT); pushI8(net.gruBr, BossNetQuantized::GRU_H);
    pushI8(&net.gruWg[0][0], BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT); pushI8(net.gruBg, BossNetQuantized::GRU_H);
    pushI8(&net.mlpW[0][0], BossNetQuantized::MLP_H * BossNetQuantized::MLP_IN);   pushI8(net.mlpB, BossNetQuantized::MLP_H);
    pushI8(&net.posW[0][0], BossNetQuantized::POS_OUT * BossNetQuantized::MLP_H);  pushI8(net.posB, BossNetQuantized::POS_OUT);
    pushI8(&net.actW[0][0], BossNetQuantized::ACT_OUT * BossNetQuantized::MLP_H);  pushI8(net.actB, BossNetQuantized::ACT_OUT);
    g[p++] = net.wNetPrior;
    g[p++] = net.wRollout;
    g[p++] = net.wSoftHit;
    g[p++] = net.wLaneZone;
    g[p++] = net.wBossRisk;
    g[p++] = net.wDodgeThresh;
}

void GenomeToNet(const float g[kGenomeDim], BossNetQuantized& net) noexcept {
    net.sDw = net.sPw = net.sGru = net.sMlp = net.sPos = net.sAct = 1.0f / 64.0f;
    int p = 0;
    auto pullI8 = [&](int8_t* arr, int n) {
        for (int i = 0; i < n; ++i) {
            int q = static_cast<int>(std::lround(g[p++]));
            if (q < -127) q = -127;
            if (q > 127)  q = 127;
            arr[i] = static_cast<int8_t>(q);
        }
    };
    pullI8(&net.dwW[0][0], 4 * 9); pullI8(net.dwB, 4);
    pullI8(&net.pwW[0][0], 8 * 4); pullI8(net.pwB, 8);
    pullI8(&net.gruWz[0][0], BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT); pullI8(net.gruBz, BossNetQuantized::GRU_H);
    pullI8(&net.gruWr[0][0], BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT); pullI8(net.gruBr, BossNetQuantized::GRU_H);
    pullI8(&net.gruWg[0][0], BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT); pullI8(net.gruBg, BossNetQuantized::GRU_H);
    pullI8(&net.mlpW[0][0], BossNetQuantized::MLP_H * BossNetQuantized::MLP_IN);   pullI8(net.mlpB, BossNetQuantized::MLP_H);
    pullI8(&net.posW[0][0], BossNetQuantized::POS_OUT * BossNetQuantized::MLP_H);  pullI8(net.posB, BossNetQuantized::POS_OUT);
    pullI8(&net.actW[0][0], BossNetQuantized::ACT_OUT * BossNetQuantized::MLP_H);  pullI8(net.actB, BossNetQuantized::ACT_OUT);
    net.wNetPrior    = Clamp(g[p++], 0.25f, 3.5f);
    net.wRollout     = Clamp(g[p++], 0.35f, 3.6f);
    net.wSoftHit     = Clamp(g[p++], 0.35f, 3.5f);
    net.wLaneZone    = Clamp(g[p++], 0.10f, 2.4f);
    net.wBossRisk    = Clamp(g[p++], 0.20f, 3.2f);
    net.wDodgeThresh = Clamp(g[p++], 0.15f, 0.85f);
}

struct TrainEvalStats {
    double fitness      = -1e9;
    double duelWr       = 0.0;
    double gmRoleWr[3]  = {};
    double gmAvgBossHp  = 0.0;
    double gmAvgPlyDmg  = 0.0;
    double legWr        = 0.0;
    double entropy      = 0.0;
    int    waterHits    = 0;
};

TrainEvalStats EvalTrainFitness(
    SimWorkspace& ws,
    const char* arenaPath,
    const BossNetQuantized& net,
    uint32_t seedBase,
    int gmMatches,
    int duelMatches,
    int legMatches
) noexcept {
    TrainEvalStats st;

    // 1. Mirrored Boss-vs-Boss duels vs Legacy Markov Boss
    int duelWins = 0;
    double hpDiffSum = 0.0;
    for (int d = 0; d < duelMatches; ++d) {
        DuelOutcome o = RunBossVsBossDuel(ws, arenaPath, seedBase + static_cast<uint32_t>(d) * 7u, (d & 1) == 0, &net, false);
        if (o.loadFailed) return st;
        if (o.winner > 0) ++duelWins;
        hpDiffSum += static_cast<double>(o.newFinalHp - o.oldFinalHp);
    }
    st.duelWr = 100.0 * duelWins / MaxVal(1, duelMatches);

    // 2. Core Sparring: Grandmaster MPC Bot across all 3 roles!
    int gmW[3] = {}, gmM[3] = {};
    double bossHpSum = 0.0, plyDmgSum = 0.0, gmTicksSum = 0.0;
    uint64_t moveTot[BM_COUNT] = {};
    uint64_t grandM = 0;
    for (int m = 0; m < gmMatches; ++m) {
        int r = m % 3;
        SimOutcome o = RunSingleBossMatch(ws, arenaPath, r, seedBase + 1000u + static_cast<uint32_t>(m) * 17u,
                                          BOSS_AI_HYBRID_NN, BOT_GRANDMASTER, nullptr, nullptr, nullptr, &net);
        if (o.loadFailed) return st;
        ++gmM[r];
        if (o.playerWon) ++gmW[r];
        bossHpSum  += static_cast<double>(o.finalBossHp);
        plyDmgSum  += static_cast<double>(o.bossDmgDealt);
        gmTicksSum += static_cast<double>(o.ticks);
        st.waterHits += o.underwaterHits;
        for (int k = 0; k < BM_COUNT; ++k) moveTot[k] += o.moveUsage[k];
        grandM += o.totalMoves;
    }
    for (int r = 0; r < 3; ++r) st.gmRoleWr[r] = 100.0 * gmW[r] / MaxVal(1, gmM[r]);
    st.gmAvgBossHp = bossHpSum / MaxVal(1, gmMatches);
    st.gmAvgPlyDmg = plyDmgSum / MaxVal(1, gmMatches);

    // 3. Legacy Bot regression guard (must keep crushing casual/legacy players + underwater pressure)
    int legW = 0;
    for (int m = 0; m < legMatches; ++m) {
        int r = m % 3;
        SimOutcome o = RunSingleBossMatch(ws, arenaPath, r, seedBase + 9000u + static_cast<uint32_t>(m) * 13u,
                                          BOSS_AI_HYBRID_NN, BOT_LEGACY, nullptr, nullptr, nullptr, &net);
        if (o.loadFailed) return st;
        if (o.playerWon) ++legW;
        st.waterHits += o.underwaterHits;
        for (int k = 0; k < BM_COUNT; ++k) moveTot[k] += o.moveUsage[k];
        grandM += o.totalMoves;
    }
    st.legWr = 100.0 * legW / MaxVal(1, legMatches);

    st.entropy = 0.0;
    for (int k = 0; k < BM_COUNT; ++k) {
        if (moveTot[k] > 0 && grandM > 0) {
            double p = static_cast<double>(moveTot[k]) / static_cast<double>(grandM);
            st.entropy -= p * std::log2(p);
        }
    }

    // Continuous + outcome fitness: prioritize cracking Diver & AntiGrav alongside Classic!
    double gmWeightedWr = st.gmRoleWr[0] * 0.25 + st.gmRoleWr[1] * 0.35 + st.gmRoleWr[2] * 0.40;
    double gmMaxWr      = MaxVal(st.gmRoleWr[0], MaxVal(st.gmRoleWr[1], st.gmRoleWr[2]));

    double fit = 0.0;
    fit += (100.0 - gmWeightedWr) * 2.90;
    fit += (100.0 - gmMaxWr) * 0.90;
    fit += st.gmAvgPlyDmg * 34.0;
    fit += st.gmAvgBossHp * 4.2;
    fit += st.duelWr * 1.10 + (hpDiffSum / MaxVal(1, duelMatches)) * 1.20;
    fit -= st.legWr * 1.20;
    fit += MinVal(st.entropy, 2.75) * 16.0;
    if (st.entropy < 2.35) fit -= (2.35 - st.entropy) * 90.0;
    if (st.waterHits == 0) fit -= 30.0;
    st.fitness = fit;
    return st;
}

bool WriteCalibratedWeightsHeader(const char* outPath, const BossNetQuantized& net) noexcept {
    if (!outPath || !outPath[0]) return false;
    char tmpPath[1560] = {};
    int tn = std::snprintf(tmpPath, sizeof(tmpPath), "%s.tmp", outPath);
    if (tn <= 0 || static_cast<size_t>(tn) >= sizeof(tmpPath)) return false;

    FILE* f = nullptr;
#ifdef _WIN32
    wchar_t wTmp[560] = {};
    wchar_t wOut[560] = {};
    int wnTmp = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, tmpPath, -1, wTmp, 560);
    if (wnTmp <= 0) wnTmp = MultiByteToWideChar(CP_ACP, 0, tmpPath, -1, wTmp, 560);
    int wnOut = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, outPath, -1, wOut, 560);
    if (wnOut <= 0) wnOut = MultiByteToWideChar(CP_ACP, 0, outPath, -1, wOut, 560);
    if (wnTmp <= 0 || wnOut <= 0) return false;
    f = _wfopen(wTmp, L"wb");
#else
    f = std::fopen(tmpPath, "wb");
#endif
    if (!f) return false;
    bool ioOk = true;

    auto writeI8Array = [&](const char* indent, const int8_t* arr, int count, int cols) {
        for (int i = 0; i < count && ioOk; ++i) {
            if (i % cols == 0 && std::fprintf(f, "%s", indent) < 0) ioOk = false;
            if (ioOk && std::fprintf(f, "%4d%s", static_cast<int>(arr[i]), (i + 1 < count) ? "," : "") < 0) ioOk = false;
            if (ioOk && ((i + 1) % cols == 0 || i + 1 == count) && std::fprintf(f, "\n") < 0) ioOk = false;
        }
    };
    auto writeI8Mat = [&](const char* name, const int8_t* mat, int rows, int cols) {
        if (!ioOk) return;
        if (std::fprintf(f, "    // %s [%d][%d]\n    {\n", name, rows, cols) < 0) { ioOk = false; return; }
        for (int r = 0; r < rows && ioOk; ++r) {
            if (std::fprintf(f, "        {") < 0) { ioOk = false; break; }
            for (int c = 0; c < cols && ioOk; ++c) {
                if (std::fprintf(f, "%4d%s", static_cast<int>(mat[r * cols + c]), (c + 1 < cols) ? "," : "") < 0) ioOk = false;
            }
            if (ioOk && std::fprintf(f, "}%s\n", (r + 1 < rows) ? "," : "") < 0) ioOk = false;
        }
        if (ioOk && std::fprintf(f, "    },\n") < 0) ioOk = false;
    };

    if (std::fprintf(f, "#pragma once\n\n#include \"boss/boss_net_weights.hpp\"\n\nnamespace dino {\n\n") < 0) ioOk = false;
    if (ioOk && std::fprintf(f, "// Evolution-calibrated quantized int8 weights (trained vs Grandmaster MPC Bot, %zu bytes!)\n", sizeof(BossNetQuantized)) < 0) ioOk = false;
    if (ioOk && std::fprintf(f, "inline constexpr bool kHasCalibratedBossNet = true;\n\n") < 0) ioOk = false;
    if (ioOk && std::fprintf(f, "inline constexpr BossNetQuantized kCalibratedBossNet = {\n") < 0) ioOk = false;
    if (ioOk && std::fprintf(f, "    %.7ff, %.7ff, %.7ff, %.7ff, %.7ff, %.7ff,\n",
                 net.sDw, net.sPw, net.sGru, net.sMlp, net.sPos, net.sAct) < 0) ioOk = false;
    if (ioOk && std::fprintf(f, "    %.4ff, %.4ff, %.4ff, %.4ff, %.4ff, %.4ff,\n",
                 net.wNetPrior, net.wRollout, net.wSoftHit, net.wLaneZone, net.wBossRisk, net.wDodgeThresh) < 0) ioOk = false;

    writeI8Mat("dwW", &net.dwW[0][0], 4, 9);
    if (ioOk && std::fprintf(f, "    {\n") < 0) ioOk = false;
    writeI8Array("        ", net.dwB, 4, 4);
    if (ioOk && std::fprintf(f, "    },\n") < 0) ioOk = false;
    writeI8Mat("pwW", &net.pwW[0][0], 8, 4);
    if (ioOk && std::fprintf(f, "    {\n") < 0) ioOk = false;
    writeI8Array("        ", net.pwB, 8, 8);
    if (ioOk && std::fprintf(f, "    },\n") < 0) ioOk = false;
    writeI8Mat("gruWz", &net.gruWz[0][0], BossNetQuantized::GRU_H, BossNetQuantized::GRU_CAT);
    if (ioOk && std::fprintf(f, "    {\n") < 0) ioOk = false;
    writeI8Array("        ", net.gruBz, BossNetQuantized::GRU_H, 16);
    if (ioOk && std::fprintf(f, "    },\n") < 0) ioOk = false;
    writeI8Mat("gruWr", &net.gruWr[0][0], BossNetQuantized::GRU_H, BossNetQuantized::GRU_CAT);
    if (ioOk && std::fprintf(f, "    {\n") < 0) ioOk = false;
    writeI8Array("        ", net.gruBr, BossNetQuantized::GRU_H, 16);
    if (ioOk && std::fprintf(f, "    },\n") < 0) ioOk = false;
    writeI8Mat("gruWg", &net.gruWg[0][0], BossNetQuantized::GRU_H, BossNetQuantized::GRU_CAT);
    if (ioOk && std::fprintf(f, "    {\n") < 0) ioOk = false;
    writeI8Array("        ", net.gruBg, BossNetQuantized::GRU_H, 16);
    if (ioOk && std::fprintf(f, "    },\n") < 0) ioOk = false;
    writeI8Mat("mlpW", &net.mlpW[0][0], BossNetQuantized::MLP_H, BossNetQuantized::MLP_IN);
    if (ioOk && std::fprintf(f, "    {\n") < 0) ioOk = false;
    writeI8Array("        ", net.mlpB, BossNetQuantized::MLP_H, 12);
    if (ioOk && std::fprintf(f, "    },\n") < 0) ioOk = false;
    writeI8Mat("posW", &net.posW[0][0], BossNetQuantized::POS_OUT, BossNetQuantized::MLP_H);
    if (ioOk && std::fprintf(f, "    {\n") < 0) ioOk = false;
    writeI8Array("        ", net.posB, BossNetQuantized::POS_OUT, 3);
    if (ioOk && std::fprintf(f, "    },\n") < 0) ioOk = false;
    writeI8Mat("actW", &net.actW[0][0], BossNetQuantized::ACT_OUT, BossNetQuantized::MLP_H);
    if (ioOk && std::fprintf(f, "    {\n") < 0) ioOk = false;
    writeI8Array("        ", net.actB, BossNetQuantized::ACT_OUT, 10);
    if (ioOk && std::fprintf(f, "    }\n") < 0) ioOk = false;
    if (ioOk && std::fprintf(f, "};\n\n} // namespace dino\n") < 0) ioOk = false;

    if (std::ferror(f) != 0) ioOk = false;
    if (std::fflush(f) != 0) ioOk = false;
    if (std::fclose(f) != 0) ioOk = false;
    if (!ioOk) {
#ifdef _WIN32
        DeleteFileW(wTmp);
#else
        std::remove(tmpPath);
#endif
        return false;
    }
#ifdef _WIN32
    if (!MoveFileExW(wTmp, wOut, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        DeleteFileW(wTmp);
        return false;
    }
#else
    if (std::rename(tmpPath, outPath) != 0) {
        std::remove(tmpPath);
        return false;
    }
#endif
    return true;
}

bool WriteLuaNetSnippet(const char* outPath, const BossNetQuantized& net) noexcept {
    if (!outPath || !outPath[0]) return false;
    FILE* f = nullptr;
#ifdef _WIN32
    wchar_t wOut[560] = {};
    int wn = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, outPath, -1, wOut, 560);
    if (wn <= 0) wn = MultiByteToWideChar(CP_ACP, 0, outPath, -1, wOut, 560);
    if (wn > 0) f = _wfopen(wOut, L"wb");
#else
    f = std::fopen(outPath, "wb");
#endif
    if (!f) return false;
    auto writeVec = [&](const char* name, const int8_t* arr, int n) {
        std::fprintf(f, "        %s = {", name);
        for (int i = 0; i < n; ++i) std::fprintf(f, " %d%s", static_cast<int>(arr[i]), (i + 1 < n) ? "," : "");
        std::fprintf(f, " },\n");
    };
    auto writeMat = [&](const char* name, const int8_t* mat, int rows, int cols) {
        std::fprintf(f, "        %s = {\n", name);
        for (int r = 0; r < rows; ++r) {
            std::fprintf(f, "            {");
            for (int c = 0; c < cols; ++c) {
                std::fprintf(f, "%3d%s", static_cast<int>(mat[r * cols + c]), (c + 1 < cols) ? "," : "");
            }
            std::fprintf(f, " },\n");
        }
        std::fprintf(f, "        },\n");
    };

    std::fprintf(f, "    local NET = {\n");
    std::fprintf(f, "        sDw = %.7f, sPw = %.7f, sGru = %.7f, sMlp = %.7f, sPos = %.7f, sAct = %.7f,\n",
                 net.sDw, net.sPw, net.sGru, net.sMlp, net.sPos, net.sAct);
    std::fprintf(f, "        wNetPrior = %.4f, wRollout = %.4f, wSoftHit = %.4f, wLaneZone = %.4f, wBossRisk = %.4f, wDodgeThresh = %.4f,\n",
                 net.wNetPrior, net.wRollout, net.wSoftHit, net.wLaneZone, net.wBossRisk, net.wDodgeThresh);
    writeMat("dwW", &net.dwW[0][0], 4, 9);
    writeVec("dwB", net.dwB, 4);
    writeMat("pwW", &net.pwW[0][0], 8, 4);
    writeVec("pwB", net.pwB, 8);
    writeMat("gruWz", &net.gruWz[0][0], BossNetQuantized::GRU_H, BossNetQuantized::GRU_CAT);
    writeVec("gruBz", net.gruBz, BossNetQuantized::GRU_H);
    writeMat("gruWr", &net.gruWr[0][0], BossNetQuantized::GRU_H, BossNetQuantized::GRU_CAT);
    writeVec("gruBr", net.gruBr, BossNetQuantized::GRU_H);
    writeMat("gruWg", &net.gruWg[0][0], BossNetQuantized::GRU_H, BossNetQuantized::GRU_CAT);
    writeVec("gruBg", net.gruBg, BossNetQuantized::GRU_H);
    writeMat("mlpW", &net.mlpW[0][0], BossNetQuantized::MLP_H, BossNetQuantized::MLP_IN);
    writeVec("mlpB", net.mlpB, BossNetQuantized::MLP_H);
    writeMat("posW", &net.posW[0][0], BossNetQuantized::POS_OUT, BossNetQuantized::MLP_H);
    writeVec("posB", net.posB, BossNetQuantized::POS_OUT);
    writeMat("actW", &net.actW[0][0], BossNetQuantized::ACT_OUT, BossNetQuantized::MLP_H);
    writeVec("actB", net.actB, BossNetQuantized::ACT_OUT);
    std::fprintf(f, "    }\n");
    std::fclose(f);
    return true;
}

bool RunEvolutionTrainer(const char* arenaPath, const char* outHeaderPath, const char* outLuaSnippetPath, int totalGens, bool polishMode) noexcept {
    if (!LoadArenaIntoCache(arenaPath) || !LoadArenaFast(arenaPath, g_ws, 1337u)) {
        std::printf("  [ERR] Failed to load arena file: %s\n", arenaPath ? arenaPath : "(null)");
        return false;
    }

    const unsigned hw = std::thread::hardware_concurrency();
    const int nThreads = Clamp(static_cast<int>(hw > 0 ? hw : 4), 1, 16);

    std::printf("==================================================================================\n");
    std::printf("  HYBRID BOSS AI EVOLUTION TRAINER (%s vs GRANDMASTER MPC-TAS BOT)\n", polishMode ? "POLISH" : "CURRICULUM");
    std::printf("  Genome: %d params -> Quantized int8 (%zu B .rodata) | Threads: %d | Gens: %d\n",
                kGenomeDim, sizeof(BossNetQuantized), nThreads, totalGens);
    std::printf("==================================================================================\n");
    std::fflush(stdout);

    static float meanG[kGenomeDim];
    static float bestG[kGenomeDim];
    static float momG[kGenomeDim];
    static float gradG[kGenomeDim];

    // Pick stronger starting point between WarmStart and existing kDefaultBossNet on fixed holdout validation!
    BossNetQuantized warmNet{};
    BuildWarmStartBossNet(warmNet);
    TrainEvalStats stCurr = EvalTrainFitness(g_ws, arenaPath, kDefaultBossNet, 500000u, 36, 16, 12);
    TrainEvalStats stWarm = polishMode ? stCurr : EvalTrainFitness(g_ws, arenaPath, warmNet, 500000u, 36, 16, 12);

    if (!polishMode) {
        std::printf("  [Init WarmStart] Fit=%6.1f | GM WR C=%4.1f%% D=%4.1f%% A=%4.1f%% | BossHP=%4.1f | PlyDmg=%4.2f | Duel=%5.1f%% | H=%.3f\n",
                    stWarm.fitness, stWarm.gmRoleWr[0], stWarm.gmRoleWr[1], stWarm.gmRoleWr[2],
                    stWarm.gmAvgBossHp, stWarm.gmAvgPlyDmg, stWarm.duelWr, stWarm.entropy);
    }
    std::printf("  [Init Current  ] Fit=%6.1f | GM WR C=%4.1f%% D=%4.1f%% A=%4.1f%% | BossHP=%4.1f | PlyDmg=%4.2f | Duel=%5.1f%% | H=%.3f\n",
                stCurr.fitness, stCurr.gmRoleWr[0], stCurr.gmRoleWr[1], stCurr.gmRoleWr[2],
                stCurr.gmAvgBossHp, stCurr.gmAvgPlyDmg, stCurr.duelWr, stCurr.entropy);
    std::fflush(stdout);

    double bestFit = stCurr.fitness;
    if (!polishMode && stWarm.fitness > stCurr.fitness) {
        NetToGenome(warmNet, meanG);
        bestFit = stWarm.fitness;
    } else {
        NetToGenome(kDefaultBossNet, meanG);
    }
    std::memcpy(bestG, meanG, sizeof(meanG));
    std::memset(momG, 0, sizeof(momG));

    SeededRng esRng;
    esRng.Seed(polishMode ? 0xD1052027u : 0xB0552026u);
    auto randNorm = [&]() -> float {
        float s = 0.0f;
        for (int k = 0; k < 6; ++k) s += esRng.NextFloat01();
        return (s - 3.0f) * 1.41421356f;
    };

    constexpr int PAIRS = 14; // 28 candidates per generation evaluated in parallel!
    std::vector<std::vector<float>> epsBuf(PAIRS, std::vector<float>(kGenomeDim, 0.0f));
    std::vector<std::unique_ptr<SimWorkspace>> threadWs;
    threadWs.reserve(static_cast<size_t>(nThreads));
    for (int t = 0; t < nThreads; ++t) threadWs.push_back(std::make_unique<SimWorkspace>());

    auto tTrainStart = std::chrono::high_resolution_clock::now();
    int staleGens = 0;

    if (polishMode) {
        // Multi-scale discrete (1 + 28) int8 hill-climber around bestG: zero rounding-stall, strictly monotonic!
        constexpr int LAMBDA = 28;
        std::vector<std::vector<float>> candPool(LAMBDA, std::vector<float>(kGenomeDim, 0.0f));
        const int posActStart = kFlatI8Count - (BossNetQuantized::POS_OUT * BossNetQuantized::MLP_H + BossNetQuantized::POS_OUT +
                                                BossNetQuantized::ACT_OUT * BossNetQuantized::MLP_H + BossNetQuantized::ACT_OUT);
        const int mlpStart    = posActStart - (BossNetQuantized::MLP_H * BossNetQuantized::MLP_IN + BossNetQuantized::MLP_H);

        for (int gen = 1; gen <= totalGens; ++gen) {
            float prog = static_cast<float>(gen - 1) / static_cast<float>(MaxVal(1, totalGens - 1));
            float stepScale = 1.0f - 0.55f * prog;

            for (int c = 0; c < LAMBDA; ++c) {
                std::memcpy(candPool[c].data(), bestG, sizeof(bestG));
                // 4 mutation scales: [0..7] Pos/Act/Scalars fine, [8..15] Pos/Act/Scalars bold, [16..21] MLP+Heads, [22..27] Full Net
                const int mode = (c < 8) ? 0 : ((c < 16) ? 1 : ((c < 22) ? 2 : 3));
                const float sI8 = ((mode == 0) ? 2.5f : ((mode == 1) ? 5.5f : ((mode == 2) ? 3.5f : 2.5f))) * stepScale;
                const float sSc = ((mode == 0) ? 0.06f : ((mode == 1) ? 0.14f : 0.08f)) * stepScale;
                const int startIdx = (mode <= 1) ? posActStart : ((mode == 2) ? mlpStart : 0);
                const int denom    = (mode == 0) ? 8 : ((mode == 1) ? 5 : ((mode == 2) ? 12 : 28));

                for (int i = startIdx; i < kFlatI8Count; ++i) {
                    if (esRng.NextInt(denom) == 0) {
                        float delta = randNorm() * sI8;
                        if (delta > 0.0f && delta < 1.0f) delta = 1.0f;
                        if (delta < 0.0f && delta > -1.0f) delta = -1.0f;
                        candPool[c][i] = Clamp(candPool[c][i] + std::round(delta), -127.0f, 127.0f);
                    }
                }
                for (int i = kFlatI8Count; i < kGenomeDim; ++i) {
                    if (esRng.NextInt(2) == 0) {
                        candPool[c][i] += randNorm() * sSc;
                    }
                }
            }

            uint32_t genSeed = 750000u + static_cast<uint32_t>(gen) * 1013u;
            double candFit[LAMBDA] = {};
            std::atomic<int> nextTask{0};
            auto workerFn = [&](int tid) {
                SimWorkspace& ws = *threadWs[static_cast<size_t>(tid)];
                BossNetQuantized cNet{};
                while (true) {
                    int c = nextTask.fetch_add(1);
                    if (c >= LAMBDA) break;
                    GenomeToNet(candPool[c].data(), cNet);
                    candFit[c] = EvalTrainFitness(ws, arenaPath, cNet, genSeed, 24, 10, 6).fitness;
                }
            };
            std::vector<std::thread> workers;
            workers.reserve(static_cast<size_t>(nThreads));
            for (int t = 0; t < nThreads; ++t) workers.emplace_back(workerFn, t);
            for (auto& th : workers) th.join();

            int ord[LAMBDA];
            for (int c = 0; c < LAMBDA; ++c) ord[c] = c;
            std::sort(ord, ord + LAMBDA, [&](int a, int b) { return candFit[a] > candFit[b]; });

            // Validate Top-4 mutants on fixed 36-GM validation holdout in parallel!
            constexpr int TOP_VAL = 4;
            TrainEvalStats valSt[TOP_VAL];
            std::vector<std::thread> vWorkers;
            for (int v = 0; v < TOP_VAL; ++v) {
                vWorkers.emplace_back([&, v]() {
                    BossNetQuantized vNet{};
                    GenomeToNet(candPool[ord[v]].data(), vNet);
                    valSt[v] = EvalTrainFitness(*threadWs[static_cast<size_t>(v % nThreads)], arenaPath, vNet, 500000u, 36, 16, 12);
                });
            }
            for (auto& th : vWorkers) th.join();

            int bestV = 0;
            for (int v = 1; v < TOP_VAL; ++v) if (valSt[v].fitness > valSt[bestV].fitness) bestV = v;
            bool improved = (valSt[bestV].fitness > bestFit);
            if (improved) {
                bestFit = valSt[bestV].fitness;
                std::memcpy(bestG, candPool[ord[bestV]].data(), sizeof(bestG));
            }
            if (gen == 1 || (gen % 4) == 0 || improved || gen == totalGens) {
                double elap = std::chrono::duration<double>(std::chrono::high_resolution_clock::now() - tTrainStart).count();
                const TrainEvalStats& show = valSt[bestV];
                std::printf("  [Pol %2d/%2d%s %4.1fs] ValBest=%6.1f (Top=%6.1f) | GM WR C=%4.1f%% D=%4.1f%% A=%4.1f%% | BossHP=%4.1f | PlyDmg=%4.2f | Duel=%5.1f%% | H=%.3f\n",
                            gen, totalGens, improved ? "*" : " ", elap, bestFit, show.fitness,
                            show.gmRoleWr[0], show.gmRoleWr[1], show.gmRoleWr[2],
                            show.gmAvgBossHp, show.gmAvgPlyDmg, show.duelWr, show.entropy);
                std::fflush(stdout);
            }
        }
    } else {
    for (int gen = 1; gen <= totalGens; ++gen) {
        const bool phaseA = (gen <= totalGens / 2);
        float prog    = static_cast<float>(gen - 1) / static_cast<float>(MaxVal(1, totalGens - 1));
        float sigmaI8 = phaseA ? (5.5f * (1.0f - 0.35f * prog)) : (2.8f * (1.0f - 0.45f * prog));
        float sigmaSc = phaseA ? (0.14f * (1.0f - 0.35f * prog)) : (0.06f * (1.0f - 0.45f * prog));
        float lrI8    = phaseA ? (1.85f * (1.0f - 0.35f * prog)) : (0.95f * (1.0f - 0.45f * prog));
        float lrSc    = phaseA ? (0.055f * (1.0f - 0.35f * prog)) : (0.025f * (1.0f - 0.45f * prog));

        for (int p = 0; p < PAIRS; ++p) {
            for (int i = 0; i < kFlatI8Count; ++i) {
                bool isHead = (i >= (kFlatI8Count - 1150));
                if (phaseA) {
                    epsBuf[p][i] = (isHead && esRng.NextInt(2) == 0) ? randNorm() : 0.0f;
                } else {
                    bool active = isHead ? (esRng.NextInt(2) == 0) : (esRng.NextInt(6) == 0);
                    epsBuf[p][i] = active ? (isHead ? randNorm() : randNorm() * 0.45f) : 0.0f;
                }
            }
            for (int i = kFlatI8Count; i < kGenomeDim; ++i) {
                epsBuf[p][i] = randNorm();
            }
        }

        uint32_t genSeed = 700000u + static_cast<uint32_t>(gen) * 1009u;
        double fPos[PAIRS] = {}, fNeg[PAIRS] = {};
        std::atomic<int> nextTask{0};
        const int totalTasks = PAIRS * 2;

        auto workerFn = [&](int tid) {
            SimWorkspace& ws = *threadWs[static_cast<size_t>(tid)];
            float candG[kGenomeDim];
            BossNetQuantized candNet{};
            while (true) {
                int task = nextTask.fetch_add(1);
                if (task >= totalTasks) break;
                int p = task >> 1;
                float sign = ((task & 1) == 0) ? 1.0f : -1.0f;
                for (int i = 0; i < kFlatI8Count; ++i) candG[i] = meanG[i] + sign * sigmaI8 * epsBuf[p][i];
                for (int i = kFlatI8Count; i < kGenomeDim; ++i) candG[i] = meanG[i] + sign * sigmaSc * epsBuf[p][i];
                GenomeToNet(candG, candNet);
                TrainEvalStats res = EvalTrainFitness(ws, arenaPath, candNet, genSeed, 30, 12, 9);
                if ((task & 1) == 0) fPos[p] = res.fitness;
                else                 fNeg[p] = res.fitness;
            }
        };

        std::vector<std::thread> workers;
        workers.reserve(static_cast<size_t>(nThreads));
        for (int t = 0; t < nThreads; ++t) workers.emplace_back(workerFn, t);
        for (auto& th : workers) th.join();

        // Centered rank-utility shaping (robust against outlier match luck!)
        double allF[PAIRS * 2];
        int order[PAIRS * 2];
        for (int p = 0; p < PAIRS; ++p) {
            allF[2 * p]     = fPos[p];
            allF[2 * p + 1] = fNeg[p];
            order[2 * p]     = 2 * p;
            order[2 * p + 1] = 2 * p + 1;
        }
        std::sort(order, order + PAIRS * 2, [&](int a, int b) { return allF[a] < allF[b]; });
        double util[PAIRS * 2];
        for (int r = 0; r < PAIRS * 2; ++r) {
            util[order[r]] = (static_cast<double>(r) / static_cast<double>(PAIRS * 2 - 1)) - 0.5;
        }

        // Also check single best individual candidate in this generation for elite tracking
        int bestCandIdx = order[PAIRS * 2 - 1];
        std::memset(gradG, 0, sizeof(gradG));
        for (int p = 0; p < PAIRS; ++p) {
            float adv = static_cast<float>(util[2 * p] - util[2 * p + 1]);
            for (int i = 0; i < kGenomeDim; ++i) gradG[i] += adv * epsBuf[p][i];
        }

        float invP = 1.0f / static_cast<float>(PAIRS);
        for (int i = 0; i < kFlatI8Count; ++i) {
            momG[i] = 0.60f * momG[i] + 0.40f * (gradG[i] * invP);
            meanG[i] = Clamp(meanG[i] + lrI8 * momG[i], -127.0f, 127.0f);
        }
        for (int i = kFlatI8Count; i < kGenomeDim; ++i) {
            momG[i] = 0.60f * momG[i] + 0.40f * (gradG[i] * invP);
            meanG[i] += lrSc * momG[i];
        }

        // Validate updated mean AND top elite candidate on fixed holdout validation suite (36 GM + 16 Duel + 12 Leg)
        BossNetQuantized valMeanNet{}, valEliteNet{};
        GenomeToNet(meanG, valMeanNet);

        float eliteG[kGenomeDim];
        {
            int ep = bestCandIdx >> 1;
            float esign = ((bestCandIdx & 1) == 0) ? 1.0f : -1.0f;
            for (int i = 0; i < kFlatI8Count; ++i) eliteG[i] = Clamp(meanG[i] + esign * sigmaI8 * 0.5f * epsBuf[ep][i], -127.0f, 127.0f);
            for (int i = kFlatI8Count; i < kGenomeDim; ++i) eliteG[i] = meanG[i] + esign * sigmaSc * 0.5f * epsBuf[ep][i];
            GenomeToNet(eliteG, valEliteNet);
        }

        TrainEvalStats vMean{}, vElite{};
        std::thread tVal1([&]() { vMean  = EvalTrainFitness(*threadWs[0], arenaPath, valMeanNet,  500000u, 36, 16, 12); });
        std::thread tVal2([&]() { vElite = EvalTrainFitness(*threadWs[nThreads > 1 ? 1 : 0], arenaPath, valEliteNet, 500000u, 36, 16, 12); });
        tVal1.join();
        tVal2.join();

        bool improved = false;
        const TrainEvalStats* chosenSt = &vMean;
        if (vMean.fitness > bestFit && vMean.fitness >= vElite.fitness) {
            bestFit = vMean.fitness;
            std::memcpy(bestG, meanG, sizeof(meanG));
            improved = true;
            staleGens = 0;
        } else if (vElite.fitness > bestFit) {
            bestFit = vElite.fitness;
            std::memcpy(bestG, eliteG, sizeof(eliteG));
            for (int i = 0; i < kGenomeDim; ++i) meanG[i] = 0.65f * meanG[i] + 0.35f * eliteG[i];
            chosenSt = &vElite;
            improved = true;
            staleGens = 0;
        } else {
            ++staleGens;
            if (staleGens >= (polishMode ? 2 : 3)) {
                // Trust-region re-anchor toward bestG so ES never drifts away from peaks
                float keepBest = polishMode ? 0.85f : 0.60f;
                for (int i = 0; i < kGenomeDim; ++i) {
                    meanG[i] = (1.0f - keepBest) * meanG[i] + keepBest * bestG[i];
                    momG[i] *= 0.20f;
                }
                staleGens = 0;
            }
        }

        if (gen == 1 || (gen % 4) == 0 || improved || gen == totalGens) {
            double elap = std::chrono::duration<double>(std::chrono::high_resolution_clock::now() - tTrainStart).count();
            std::printf("  [Gen %2d/%2d%s %4.1fs] Fit=%6.1f | GM WR C=%4.1f%% D=%4.1f%% A=%4.1f%% | BossHP=%4.1f | PlyDmg=%4.2f | Duel=%5.1f%% | H=%.3f\n",
                        gen, totalGens, improved ? "*" : " ", elap,
                        chosenSt->fitness, chosenSt->gmRoleWr[0], chosenSt->gmRoleWr[1], chosenSt->gmRoleWr[2],
                        chosenSt->gmAvgBossHp, chosenSt->gmAvgPlyDmg, chosenSt->duelWr, chosenSt->entropy);
            std::fflush(stdout);
        }
    }
    }

    BossNetQuantized bestNet{};
    GenomeToNet(bestG, bestNet);

    // Final out-of-sample 150-match verification on unseen seeds (800000+, 50 per role)!
    TrainEvalStats oosOld = EvalTrainFitness(g_ws, arenaPath, kDefaultBossNet, 800000u, 150, 40, 30);
    TrainEvalStats oosNew = EvalTrainFitness(g_ws, arenaPath, bestNet,         800000u, 150, 40, 30);
    std::printf("----------------------------------------------------------------------------------\n");
    std::printf("  [OOS Unseen 150-GM] BEFORE: Fit=%6.1f | GM WR C=%4.1f%% D=%4.1f%% A=%4.1f%% | BossHP=%4.1f | PlyDmg=%4.2f | Duel=%5.1f%% | H=%.3f\n",
                oosOld.fitness, oosOld.gmRoleWr[0], oosOld.gmRoleWr[1], oosOld.gmRoleWr[2],
                oosOld.gmAvgBossHp, oosOld.gmAvgPlyDmg, oosOld.duelWr, oosOld.entropy);
    std::printf("  [OOS Unseen 150-GM] AFTER : Fit=%6.1f | GM WR C=%4.1f%% D=%4.1f%% A=%4.1f%% | BossHP=%4.1f | PlyDmg=%4.2f | Duel=%5.1f%% | H=%.3f\n",
                oosNew.fitness, oosNew.gmRoleWr[0], oosNew.gmRoleWr[1], oosNew.gmRoleWr[2],
                oosNew.gmAvgBossHp, oosNew.gmAvgPlyDmg, oosNew.duelWr, oosNew.entropy);
    std::printf("----------------------------------------------------------------------------------\n");

    if (polishMode && oosNew.fitness <= oosOld.fitness) {
        std::printf("  ==> Polish pass did not beat existing OOS checkpoint (%.1f <= %.1f); keeping superior checkpoint!\n",
                    oosNew.fitness, oosOld.fitness);
        return true;
    }

    if (outHeaderPath && outHeaderPath[0]) {
        if (WriteCalibratedWeightsHeader(outHeaderPath, bestNet)) {
            std::printf("  ==> Saved calibrated int8 weights to %s (ValBestFit=%.1f)\n", outHeaderPath, bestFit);
        } else {
            std::printf("  [ERR] Failed to write %s\n", outHeaderPath);
            return false;
        }
    }
    if (outLuaSnippetPath && outLuaSnippetPath[0]) {
        if (WriteLuaNetSnippet(outLuaSnippetPath, bestNet)) {
            std::printf("  ==> Exported exact Lua NET table snippet to %s\n", outLuaSnippetPath);
        } else {
            std::printf("  [ERR] Failed to write Lua snippet %s\n", outLuaSnippetPath);
            return false;
        }
    }
    return true;
}

} // namespace

int main(int argc, char** argv) {
    char resolvedArena[320] = {};
    const char* arenaPath = (argc > 1 && argv[1][0] != '-') ? argv[1] : "levels/level6_boss.txt";
    if ((argc <= 1 || argv[1][0] == '-') &&
        PlatformFS::ResolveAssetPath("levels/level6_boss.txt", resolvedArena, sizeof(resolvedArena))) {
        arenaPath = resolvedArena;
    }

    BotTier botTier = BOT_GRANDMASTER;
    bool benchBotsOnly = false;
    int matchCountOverride = 0;

    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--train") == 0) {
            const char* outPath = (i + 1 < argc && argv[i + 1][0] != '-') ? argv[i + 1] : "src/boss/boss_net_weights_data.hpp";
            const char* luaOut  = nullptr;
            int gens = 40;
            bool polishMode = false;
            for (int j = i + 1; j < argc; ++j) {
                if (std::strcmp(argv[j], "--lua-out") == 0 && j + 1 < argc) luaOut = argv[j + 1];
                if (std::strcmp(argv[j], "--gens") == 0 && j + 1 < argc) gens = Clamp(std::atoi(argv[j + 1]), 4, 200);
                if (std::strcmp(argv[j], "--polish") == 0) polishMode = true;
            }
            return RunEvolutionTrainer(arenaPath, outPath, luaOut, gens, polishMode) ? 0 : 1;
        } else if (std::strcmp(argv[i], "--bot") == 0 && i + 1 < argc) {
            if (std::strcmp(argv[i + 1], "legacy") == 0) botTier = BOT_LEGACY;
            else botTier = BOT_GRANDMASTER;
        } else if (std::strcmp(argv[i], "--bench-bot") == 0) {
            benchBotsOnly = true;
        } else if (std::strcmp(argv[i], "--matches") == 0 && i + 1 < argc) {
            matchCountOverride = Clamp(std::atoi(argv[i + 1]), 30, 3000);
        } else if (std::strcmp(argv[i], "--export-lua") == 0 && i + 1 < argc) {
            return WriteLuaNetSnippet(argv[i + 1], kDefaultBossNet) ? 0 : 1;
        }
    }

    if (!LoadArenaIntoCache(arenaPath) || !LoadArenaFast(arenaPath, g_ws, 1337u)) {
        std::printf("[ERR] Failed to load Boss arena file: %s\n", arenaPath);
        return 2;
    }

    if (benchBotsOnly) {
        const int N = (matchCountOverride > 0) ? matchCountOverride : 300;
        std::printf("==================================================================================\n");
        std::printf("  SPARRING BOT STRENGTH SHOWDOWN (%d matches each): LEGACY BOT vs GRANDMASTER MPC\n", N);
        std::printf("==================================================================================\n");

        auto printSummary = [&](const char* label, const RoleBenchSummary& s) {
            int wins = s.roleWins[0] + s.roleWins[1] + s.roleWins[2];
            double avgDur = (s.roleSecSum[0] + s.roleSecSum[1] + s.roleSecSum[2]) / N;
            double avgBhp = (s.roleBossHpSum[0] + s.roleBossHpSum[1] + s.roleBossHpSum[2]) / N;
            double avgDmg = (s.rolePlyDmgSum[0] + s.rolePlyDmgSum[1] + s.rolePlyDmgSum[2]) / N;
            std::printf("  %-26s | WR=%5.1f%% (%3d/%3d) [C=%5.1f%% D=%5.1f%% A=%5.1f%%] | AvgBossHP=%4.1f | AvgPlyHits=%4.2f | Stomps=%3d | Dur=%5.2fs | %4.2fs\n",
                        label, 100.0 * wins / N, wins, N,
                        100.0 * s.roleWins[0] / MaxVal(1, s.roleMatches[0]),
                        100.0 * s.roleWins[1] / MaxVal(1, s.roleMatches[1]),
                        100.0 * s.roleWins[2] / MaxVal(1, s.roleMatches[2]),
                        avgBhp, avgDmg, s.totalStomps, avgDur, s.wallSec);
        };

        RoleBenchSummary legOld = Run3RoleBenchmark(arenaPath, BOSS_AI_MARKOV,    BOT_LEGACY,      N, false, false);
        RoleBenchSummary gmOld  = Run3RoleBenchmark(arenaPath, BOSS_AI_MARKOV,    BOT_GRANDMASTER, N, false, false);
        RoleBenchSummary legNew = Run3RoleBenchmark(arenaPath, BOSS_AI_HYBRID_NN, BOT_LEGACY,      N, false, false);
        RoleBenchSummary gmNew  = Run3RoleBenchmark(arenaPath, BOSS_AI_HYBRID_NN, BOT_GRANDMASTER, N, true,  true);

        printSummary("LegacyBot vs OldMarkov30", legOld);
        printSummary("GrandMstr vs OldMarkov30", gmOld);
        printSummary("LegacyBot vs HybridNN30 ", legNew);
        printSummary("GrandMstr vs HybridNN30 ", gmNew);
        std::printf("  GM Replay Check: %s | GM Allocs: %llu | GM Boss Entropy: %.3f | WtrHits: %d\n",
                    gmNew.replayOk ? "PASS" : "FAIL",
                    static_cast<unsigned long long>(gmNew.allocs), gmNew.entropy, gmNew.totalWaterHits);
        return (gmNew.replayOk && gmNew.allocs == 0) ? 0 : 1;
    }

    const int TOTAL_MATCHES = (matchCountOverride > 0) ? matchCountOverride : 1000;

    std::printf("==================================================================================\n");
    std::printf("  DINO OVERLORD BOSS - NEW (CONV+GRU+12-BEAT) vs OLD (MARKOV) %d-MATCH SHOWDOWN\n", TOTAL_MATCHES);
    std::printf("  Sparring Bot: %-15s | Quantized Net: %zu B | BossState: %zu B\n",
                (botTier == BOT_GRANDMASTER) ? "GRANDMASTER-MPC" : "LEGACY-HEURISTIC",
                sizeof(BossNetQuantized), sizeof(BossState));
    std::printf("==================================================================================\n");

    std::printf("\n[1/3] NEW HYBRID BOSS (9x7 Conv + 16-GRU + Positioning + 12-Beat Rollout) vs 3 Heroes:\n");
    RoleBenchSummary newS = Run3RoleBenchmark(arenaPath, BOSS_AI_HYBRID_NN, botTier, TOTAL_MATCHES, true, true);
    int newPlyWins = newS.roleWins[0] + newS.roleWins[1] + newS.roleWins[2];
    double newAvgDur = (newS.roleSecSum[0] + newS.roleSecSum[1] + newS.roleSecSum[2]) / TOTAL_MATCHES;
    double newAvgBhp = (newS.roleBossHpSum[0] + newS.roleBossHpSum[1] + newS.roleBossHpSum[2]) / TOTAL_MATCHES;

    std::printf("  3-Hero Win Rates vs NEW BOSS (%d matches in %.2f s, allocs=%llu):\n",
                TOTAL_MATCHES, newS.wallSec, static_cast<unsigned long long>(newS.allocs));
    for (int r = 0; r < 3; ++r) {
        double wr = 100.0 * newS.roleWins[r] / MaxVal(1, newS.roleMatches[r]);
        double ad = newS.roleSecSum[r] / MaxVal(1, newS.roleMatches[r]);
        double bh = newS.roleBossHpSum[r] / MaxVal(1, newS.roleMatches[r]);
        std::printf("    %-12s : %3d / %3d wins (%5.1f%%) | AvgDur: %5.2fs | AvgBossHP: %4.1f\n",
                    kRoles[r].displayName, newS.roleWins[r], newS.roleMatches[r], wr, ad, bh);
    }
    std::printf("  OVERALL PLAYER WR: %5.1f%% (%d/%d) | AvgBossHP=%4.1f | Stomps=%d | P2=%d P3=%d | WTR_HITS=%d | ENTROPY=%.3f bits\n",
                100.0 * newPlyWins / TOTAL_MATCHES, newPlyWins, TOTAL_MATCHES, newAvgBhp, newS.totalStomps,
                newS.reachedP2, newS.reachedP3, newS.totalWaterHits, newS.entropy);
    std::printf("  NEW MOVE DIST    :");
    for (int k = 0; k < BM_COUNT; ++k) {
        double pct = (newS.grandTotalMoves > 0) ? (100.0 * newS.totalMoveUsage[k] / newS.grandTotalMoves) : 0.0;
        std::printf(" %s=%.1f%%", BossMoveName(static_cast<BossMove>(k)), pct);
    }
    std::printf("\n  DETERMINISTIC REPLAY BIT-EXACT CHECK (3 Roles): %s\n", newS.replayOk ? "PASS" : "FAIL");

    std::printf("\n[2/3] OLD LEGACY MARKOV BOSS vs 3 Heroes (Same %d Seeds A/B Baselines):\n", TOTAL_MATCHES);
    RoleBenchSummary old14 = Run3RoleBenchmark(arenaPath, BOSS_AI_MARKOV, botTier, TOTAL_MATCHES, false, false, nullptr, 14);
    RoleBenchSummary old30 = Run3RoleBenchmark(arenaPath, BOSS_AI_MARKOV, botTier, TOTAL_MATCHES, false, false, nullptr, BossState::DEFAULT_MAX_HP);
    int old14PlyWins = old14.roleWins[0] + old14.roleWins[1] + old14.roleWins[2];
    int old30PlyWins = old30.roleWins[0] + old30.roleWins[1] + old30.roleWins[2];
    double old14Dur = (old14.roleSecSum[0] + old14.roleSecSum[1] + old14.roleSecSum[2]) / TOTAL_MATCHES;
    double old30Dur = (old30.roleSecSum[0] + old30.roleSecSum[1] + old30.roleSecSum[2]) / TOTAL_MATCHES;

    std::printf("  3-Hero Win Rates (OLD 14HP -> OLD %dHP -> NEW %dHP OVERLORD):\n",
                BossState::DEFAULT_MAX_HP, BossState::DEFAULT_MAX_HP);
    for (int r = 0; r < 3; ++r) {
        double wr14  = 100.0 * old14.roleWins[r] / MaxVal(1, old14.roleMatches[r]);
        double wr30  = 100.0 * old30.roleWins[r] / MaxVal(1, old30.roleMatches[r]);
        double wrNew = 100.0 * newS.roleWins[r]  / MaxVal(1, newS.roleMatches[r]);
        std::printf("    %-12s : OLD(14HP) %5.1f%% | OLD(%dHP) %5.1f%% -> NEW(%dHP) %5.1f%% (AI Gain %+5.1f%%)\n",
                    kRoles[r].displayName, wr14, BossState::DEFAULT_MAX_HP, wr30, BossState::DEFAULT_MAX_HP, wrNew, wr30 - wrNew);
    }
    std::printf("  OVERALL PLAYER WR: OLD(14HP) %5.1f%% | OLD(%dHP) %5.1f%% -> NEW(%dHP) %5.1f%% (Boss WR %5.1f%%!)\n",
                100.0 * old14PlyWins / TOTAL_MATCHES, BossState::DEFAULT_MAX_HP, 100.0 * old30PlyWins / TOTAL_MATCHES,
                BossState::DEFAULT_MAX_HP, 100.0 * newPlyWins / TOTAL_MATCHES, 100.0 * (TOTAL_MATCHES - newPlyWins) / TOTAL_MATCHES);
    std::printf("  AVG FIGHT LENGTH : OLD(14HP) %.2fs | OLD(%dHP) %.2fs -> NEW(%dHP) %.2fs\n",
                old14Dur, BossState::DEFAULT_MAX_HP, old30Dur, BossState::DEFAULT_MAX_HP, newAvgDur);

    std::printf("\n[3/3] DIRECT BOSS-vs-BOSS ARENA DUEL: NEW HYBRID vs OLD MARKOV (%d Matches, 50/50 Sides):\n", TOTAL_MATCHES);
    int newWins = 0, oldWins = 0, draws = 0;
    int newLeftWins = 0, newRightWins = 0;
    double duelTicksSum = 0.0, newHpRemSum = 0.0, oldHpRemSum = 0.0;
    double newUsSum = 0.0, oldUsSum = 0.0;
    uint64_t timedTicks = 0;
    uint64_t duelNewMoves[BM_COUNT] = {}, duelOldMoves[BM_COUNT] = {};
    uint64_t duelNewTot = 0, duelOldTot = 0;

    auto td0 = std::chrono::high_resolution_clock::now();
    AllocStats::ResetMax();
    AllocStats::BeginFrame();

    bool duelLoadFailed = false;
    for (int m = 0; m < TOTAL_MATCHES; ++m) {
        bool newOnLeft = ((m & 1) == 0);
        bool timeThis  = (m < 100);
        DuelOutcome d = RunBossVsBossDuel(g_ws, arenaPath, 900000u + static_cast<uint32_t>(m), newOnLeft, nullptr, timeThis);
        if (d.loadFailed) {
            duelLoadFailed = true;
            std::printf("  [ERR] RunBossVsBossDuel failed to load arena '%s' on match %d\n", arenaPath, m);
            break;
        }
        if (d.winner > 0) {
            ++newWins;
            if (newOnLeft) ++newLeftWins; else ++newRightWins;
        } else if (d.winner < 0) {
            ++oldWins;
        } else {
            ++draws;
        }
        duelTicksSum += d.ticks;
        newHpRemSum  += d.newFinalHp;
        oldHpRemSum  += d.oldFinalHp;
        if (timeThis) {
            newUsSum += d.newAiUs;
            oldUsSum += d.oldAiUs;
            timedTicks += static_cast<uint64_t>(d.ticks);
        }
        for (int k = 0; k < BM_COUNT; ++k) {
            duelNewMoves[k] += d.newMoves[k];
            duelOldMoves[k] += d.oldMoves[k];
        }
        duelNewTot += d.newTotalMoves;
        duelOldTot += d.oldTotalMoves;
    }

    uint64_t duelAllocs = AllocStats::EndFrame();
    auto td1 = std::chrono::high_resolution_clock::now();
    double duelWall = std::chrono::duration<double>(td1 - td0).count();

    std::printf("  HEAD-TO-HEAD (%d duels in %.2f s, allocs=%llu):\n",
                TOTAL_MATCHES, duelWall, static_cast<unsigned long long>(duelAllocs));
    std::printf("    NEW HYBRID BOSS : %4d / %d wins (%5.1f%%) [Left: %3d/%d, Right: %3d/%d] | Avg HP Left: %4.1f\n",
                newWins, TOTAL_MATCHES, 100.0 * newWins / TOTAL_MATCHES,
                newLeftWins, TOTAL_MATCHES / 2, newRightWins, TOTAL_MATCHES - TOTAL_MATCHES / 2,
                newHpRemSum / TOTAL_MATCHES);
    std::printf("    OLD MARKOV BOSS : %4d / %d wins (%5.1f%%) | Draws: %d | Avg HP Left: %4.1f\n",
                oldWins, TOTAL_MATCHES, 100.0 * oldWins / TOTAL_MATCHES, draws, oldHpRemSum / TOTAL_MATCHES);
    std::printf("    AVG DUEL LENGTH : %5.2f s | AI CPU/tick: OLD %.2f us vs NEW %.2f us\n",
                (duelTicksSum / TOTAL_MATCHES) / 60.0,
                oldUsSum / MaxVal(1.0, static_cast<double>(timedTicks)),
                newUsSum / MaxVal(1.0, static_cast<double>(timedTicks)));
    std::printf("    NEW DUEL MOVES  :");
    for (int k = 0; k < BM_COUNT; ++k) {
        double pct = (duelNewTot > 0) ? (100.0 * duelNewMoves[k] / duelNewTot) : 0.0;
        std::printf(" %s=%.1f%%", BossMoveName(static_cast<BossMove>(k)), pct);
    }
    std::printf("\n    OLD DUEL MOVES  :");
    for (int k = 0; k < BM_COUNT; ++k) {
        double pct = (duelOldTot > 0) ? (100.0 * duelOldMoves[k] / duelOldTot) : 0.0;
        std::printf(" %s=%.1f%%", BossMoveName(static_cast<BossMove>(k)), pct);
    }
    std::printf("\n==================================================================================\n");

    bool loadOk      = (!newS.loadFailed && !old14.loadFailed && !old30.loadFailed && !duelLoadFailed);
    bool healthyEnt  = (newS.entropy >= 2.00);
    bool zeroAllocs  = (newS.allocs == 0 && old14.allocs == 0 && old30.allocs == 0 && duelAllocs == 0);
    bool newDominant = (newWins > oldWins);
    bool ok = loadOk && healthyEnt && newS.replayOk && zeroAllocs && newDominant;
    return ok ? 0 : 1;
}
