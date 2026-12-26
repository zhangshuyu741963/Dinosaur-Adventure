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
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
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

static TileMap      g_map;
static EntityPool   g_pool;
static SpatialGrid  g_grid;
static ReplayRecord g_replay;

struct SimOutcome {
    bool     loadFailed      = false;
    bool     playerWon       = false;
    int      ticks           = 0;
    int      finalBossHp     = 0;
    int      finalPlyHp      = 0;
    int      underwaterHits  = 0;
    uint8_t  maxPhaseReached = 1;
    uint32_t moveUsage[BM_COUNT] = {};
    uint32_t totalMoves      = 0;
};

// Tactical 3-role Bot Player for 1000-match 30x17 3-Phase Boss Arena Benchmark
uint16_t ComputeBotInput(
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

    // 1. Grab '?' weapon block at col 7 row 9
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

SimOutcome RunSingleBossMatch(
    const char* arenaPath,
    int roleIdx,
    uint32_t seed,
    BossAiMode mode,
    ReplayRecord* recordOut,
    const ReplayRecord* playbackIn,
    const BossAiWeights* customW = nullptr,
    const BossNetQuantized* customNet = nullptr,
    int bossHpOverride = 0
) noexcept {
    SimOutcome out;
    if (!LoadLevelFromFile(arenaPath, g_map, g_pool, seed)) {
        out.loadFailed = true;
        return out;
    }
    g_grid.Init();

    const RoleDef& role = kRoles[roleIdx];
    PlayerState player;
    player.ResetAt(static_cast<float>(g_map.spawnTileX * TILE_SIZE + 2),
                   static_cast<float>(g_map.spawnTileY * TILE_SIZE + 2),
                   1, role, false);
    BossState boss;
    boss.Reset(20.0f * TILE_SIZE, 8.0f * TILE_SIZE, g_map, mode);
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
        } else {
            held = ComputeBotInput(roleIdx, player, boss, g_pool, botRng, t);
        }
        if (recordOut) recordOut->RecordTick(held, directRole);

        in.UpdateFromHeld(held);
        g_map.UpdateDynamicTiles(FIXED_DT);
        PlayerStepResult pr = StepPlayerPhysics(player, in, role, g_map, FIXED_DT);
        player = pr.state;

        auto applyPlayerDamage = [&](float knockDirX, bool creditBoss, float bossReward) {
            if (!player.alive || player.invulnTimer > 0.0f) return;
            player.hp -= 1;
            if (creditBoss) NotifyBossMoveHit(boss, bossReward);
            if (player.inWater) ++out.underwaterHits;
            if (player.hp <= 0) {
                player.hp = 0;
                player.alive = false;
            } else {
                // Match Game::DamagePlayer knockback and ground-clear physics.
                player.invulnTimer = PhysConst::INVULN_TIME;
                player.vel.x = knockDirX * 140.0f;
                player.vel.y = -static_cast<float>(player.gravDir) * 210.0f;
                player.onGround = false;
            }
        };

        // Match Game::StepGameplayTick death/reset rules.
        if (pr.events.hitWaterReset || pr.events.hitLethalSpike || pr.events.fellOutOfWorld) {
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
            int res = g_map.TriggerTileAction(pr.events.bonkTileX, pr.events.bonkTileY, role.abil, player.gravDir, false);
            if (res == 2) { player.hasWeapon = true; player.weaponCooldown = 0.0f; }
        }
        if (pr.events.didTouchCeilSw) {
            int res = g_map.TriggerTileAction(pr.events.ceilSwX, pr.events.ceilSwY, role.abil, player.gravDir, false);
            if (res == 2) { player.hasWeapon = true; player.weaponCooldown = 0.0f; }
        }
        if (pr.events.didShoot) {
            float sx = player.pos.x + ((player.facing > 0) ? (player.w + 1.0f) : -9.0f);
            g_pool.Spawn(ENT_PLAYER_SHOT, sx, player.pos.y + 3.0f, 8.0f, 8.0f, static_cast<float>(player.facing) * 255.0f, 0.0f);
        }

        ProjectileHit pHits[8];
        int nHits = StepEntitiesPhysics(g_pool, g_map, FIXED_DT, pHits, 8);
        for (int h = 0; h < nHits; ++h) {
            int res = g_map.TriggerTileAction(pHits[h].tx, pHits[h].ty, role.abil, player.gravDir, true);
            if (res == 2) { player.hasWeapon = true; player.weaponCooldown = 0.0f; }
        }
        StepBossAI(boss, player, in, role, g_map, g_pool, bossRng, FIXED_DT, customW, customNet);
        if (boss.arenaPhase > out.maxPhaseReached) out.maxPhaseReached = boss.arenaPhase;
        g_grid.Rebuild(g_pool);

        AABB pBox = player.Box();
        g_grid.QueryAABB(pBox, [&](uint16_t id) -> bool {
            if (!player.alive) return false;
            if (!g_pool.active[id] || (g_pool.flags[id] & EFLAG_SQUASHED)) return true;
            uint8_t k = g_pool.kind[id];
            AABB eBox = g_pool.GetBox(id);
            if (!pBox.Overlaps(eBox)) return true;
            if (k == ENT_BOSS_SHOT) {
                if ((g_pool.flags[id] & EFLAG_BOSS_BARRIER) && g_pool.timer[id] < 0.55f) return true;
                float knockX = (pBox.CenterX() < eBox.CenterX()) ? -1.0f : 1.0f;
                applyPlayerDamage(knockX, true, 1.0f);
                if (!(g_pool.flags[id] & EFLAG_BOSS_BARRIER)) g_pool.Despawn(id);
                if (!player.alive) return false;
            } else if (g_pool.IsEnemy(id)) {
                if (IsStompContact(player, eBox, role, g_map)) {
                    float bounce = (player.stompCombo == 0) ? PhysConst::STOMP_BOUNCE_1 : PhysConst::STOMP_BOUNCE_2;
                    player.vel.y = -static_cast<float>(player.gravDir) * bounce;
                    player.jumpCutApplied = false;
                    ++player.stompCombo;
                    g_pool.flags[id] |= EFLAG_SQUASHED;
                    g_pool.timer[id] = 0.0f;
                    g_pool.velX[id] = 0.0f;
                } else {
                    float knockX = (pBox.CenterX() < eBox.CenterX()) ? -1.0f : 1.0f;
                    applyPlayerDamage(knockX, false, 0.0f);
                    if (!player.alive) return false;
                }
            }
            return true;
        });

        for (uint16_t i = 0; i < g_pool.activeCount; ) {
            uint16_t id = g_pool.denseList[i];
            if (g_pool.kind[id] != ENT_PLAYER_SHOT) { ++i; continue; }
            AABB sBox = g_pool.GetBox(id);
            bool consumed = false;
            if (boss.active && player.alive && sBox.Overlaps(boss.Box())) {
                if (boss.TakeDamage(2)) {
                    g_pool.Despawn(id);
                    consumed = true;
                }
            }
            if (!consumed) {
                g_grid.QueryAABB(sBox, [&](uint16_t eid) -> bool {
                    if (eid == id || !g_pool.active[eid] || !g_pool.IsEnemy(eid)) return true;
                    if (g_pool.flags[eid] & EFLAG_SQUASHED) return true;
                    if (sBox.Overlaps(g_pool.GetBox(eid))) {
                        g_pool.flags[eid] |= EFLAG_SQUASHED;
                        g_pool.timer[eid] = 0.0f;
                        g_pool.velX[eid] = 0.0f;
                        g_pool.Despawn(id);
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
            if (IsStompContact(player, bBox, role, g_map) && boss.phase == BPHASE_RECOVER) {
                boss.TakeDamage(2);
                if (player.gravDir > 0) player.pos.y = bBox.Top() - player.h - 0.5f;
                else                    player.pos.y = bBox.Bottom() + 0.5f;
                player.vel.y = -static_cast<float>(player.gravDir) * 320.0f;
                player.vel.x = (player.pos.x < boss.pos.x) ? -120.0f : 120.0f;
                player.jumpCutApplied = true;
                if (player.invulnTimer < 0.20f) player.invulnTimer = 0.20f;
            } else {
                float knockX = (player.pos.x < boss.pos.x) ? -1.0f : 1.0f;
                applyPlayerDamage(knockX, true, 1.0f);
            }
        }

        out.ticks = t + 1;
        // Mutual kill on the same tick does not award victory.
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
    int      winner        = 0; // +1 = New Hybrid won, -1 = Old Markov won, 0 = Draw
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

static uint8_t g_duelOwners[MAX_ENTITIES];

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
    ps.hasWeapon = true;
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
    const char* arenaPath,
    uint32_t seed,
    bool newOnLeft,
    const BossNetQuantized* newNet = nullptr,
    bool measureTiming = false
) noexcept {
    DuelOutcome out;
    if (!LoadLevelFromFile(arenaPath, g_map, g_pool, seed)) {
        out.loadFailed = true;
        return out;
    }
    std::memset(g_duelOwners, 0xFF, sizeof(g_duelOwners));

    constexpr float LEFT_X  = 112.0f;
    constexpr float RIGHT_X = 334.0f;
    constexpr int   DUEL_HP = 42;

    BossState bNew, bOld;
    bNew.Reset(newOnLeft ? LEFT_X : RIGHT_X, 8.0f * TILE_SIZE, g_map, BOSS_AI_HYBRID_NN);
    bOld.Reset(newOnLeft ? RIGHT_X : LEFT_X, 8.0f * TILE_SIZE, g_map, BOSS_AI_MARKOV);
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
        std::memcpy(prevActive, g_pool.active, sizeof(prevActive));

        PlayerState oppView = WrapBossAsTarget(opp);
        oppIn.UpdateFromHeld(InferBossActionMask(opp));

        auto t0 = measureTiming ? std::chrono::high_resolution_clock::now() : std::chrono::high_resolution_clock::time_point{};
        StepBossAI(self, oppView, oppIn, kRoles[0], g_map, g_pool, rng, FIXED_DT,
                   nullptr, (self.aiMode == BOSS_AI_HYBRID_NN) ? newNet : nullptr, g_duelOwners, ownerId);
        if (measureTiming) {
            auto t1 = std::chrono::high_resolution_clock::now();
            usAccum += std::chrono::duration<double, std::micro>(t1 - t0).count();
        }

        // Tag newly spawned projectiles/minions with this Boss's ownerId
        for (uint16_t i = 0; i < g_pool.activeCount; ++i) {
            uint16_t id = g_pool.denseList[i];
            if (!prevActive[id]) g_duelOwners[id] = ownerId;
        }
    };

    for (int t = 0; t < MAX_TICKS; ++t) {
        g_map.UpdateDynamicTiles(FIXED_DT);
        StepEntitiesPhysics(g_pool, g_map, FIXED_DT);

        // Alternate update order every match so neither side ever has a tick-order advantage
        if (newOnLeft) {
            stepOneBoss(bNew, bOld, inForNew, rngNew, 0, out.newAiUs);
            stepOneBoss(bOld, bNew, inForOld, rngOld, 1, out.oldAiUs);
        } else {
            stepOneBoss(bOld, bNew, inForOld, rngOld, 1, out.oldAiUs);
            stepOneBoss(bNew, bOld, inForNew, rngNew, 0, out.newAiUs);
        }

        // Resolve Boss A's shots/minions vs Boss B, and Boss B's vs Boss A
        AABB newBox = bNew.Box();
        AABB oldBox = bOld.Box();
        for (uint16_t i = 0; i < g_pool.activeCount; ) {
            uint16_t id = g_pool.denseList[i];
            uint8_t own = g_duelOwners[id];
            if (own > 1 || (g_pool.flags[id] & EFLAG_SQUASHED)) { ++i; continue; }

            uint8_t k = g_pool.kind[id];
            bool isShot  = (k == ENT_BOSS_SHOT);
            bool isEnemy = g_pool.IsEnemy(id);
            if (!isShot && !isEnemy) { ++i; continue; }
            if (isShot && (g_pool.flags[id] & EFLAG_BOSS_BARRIER) && g_pool.timer[id] < 0.55f) { ++i; continue; }

            BossState& victim   = (own == 0) ? bOld : bNew;
            BossState& attacker = (own == 0) ? bNew : bOld;
            const AABB& vBox    = (own == 0) ? oldBox : newBox;
            if (vBox.Overlaps(g_pool.GetBox(id))) {
                bool wasInvuln = (victim.invulnTimer > 0.0f);
                victim.TakeDamage(isShot ? 2 : 1);
                if (!wasInvuln) NotifyBossMoveHit(attacker, 1.0f);
                if (!(isShot && (g_pool.flags[id] & EFLAG_BOSS_BARRIER))) {
                    g_pool.Despawn(id);
                    g_duelOwners[id] = 0xFF;
                    continue;
                }
            }
            ++i;
        }

        // Body collision during Dash Charge / Meteor Leap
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

        SimOutcome res = RunSingleBossMatch(arenaPath, roleIdx, seed, mode,
                                            doRep ? &g_replay : nullptr, nullptr, nullptr, customNet, bossHpOverride);
        if (res.loadFailed) {
            s.loadFailed = true;
            break;
        }
        if (doRep) {
            SimOutcome rep = RunSingleBossMatch(arenaPath, roleIdx, seed, mode,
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
                std::printf("  [Sample #%d %-11s] won=%d ticks=%d bossHP=%d plyHP=%d maxP=%u wtrHits=%d moves=%u\n",
                            m, kRoles[roleIdx].displayName, res.playerWon, res.ticks,
                            res.finalBossHp, res.finalPlyHp, res.maxPhaseReached, res.underwaterHits, res.totalMoves);
            }
        }

        ++s.roleMatches[roleIdx];
        if (res.playerWon) ++s.roleWins[roleIdx];
        s.roleSecSum[roleIdx] += static_cast<double>(res.ticks) / 60.0;
        s.totalWaterHits += res.underwaterHits;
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

// Evolution strategy trainer (--train): optimizes quantized int8 BossNet weights
// and writes src/boss/boss_net_weights_data.hpp.
constexpr int kFlatI8Count =
    4 * 9 + 4 + 8 * 4 + 8 +
    3 * (BossNetQuantized::GRU_H * BossNetQuantized::GRU_CAT + BossNetQuantized::GRU_H) +
    BossNetQuantized::MLP_H * BossNetQuantized::MLP_IN + BossNetQuantized::MLP_H +
    BossNetQuantized::POS_OUT * BossNetQuantized::MLP_H + BossNetQuantized::POS_OUT +
    BossNetQuantized::ACT_OUT * BossNetQuantized::MLP_H + BossNetQuantized::ACT_OUT;

constexpr int kScalarCount = 6; // wNetPrior, wRollout, wSoftHit, wLaneZone, wBossRisk, wDodgeThresh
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
    net.wNetPrior    = Clamp(g[p++], 0.25f, 3.0f);
    net.wRollout     = Clamp(g[p++], 0.35f, 3.2f);
    net.wSoftHit     = Clamp(g[p++], 0.35f, 3.0f);
    net.wLaneZone    = Clamp(g[p++], 0.10f, 2.0f);
    net.wBossRisk    = Clamp(g[p++], 0.25f, 3.0f);
    net.wDodgeThresh = Clamp(g[p++], 0.20f, 0.80f);
}

double EvalTrainFitness(const char* arenaPath, const BossNetQuantized& net, uint32_t seedBase, double& outDuelWr, double outRoleWr[3], double& outEnt) noexcept {
    // 1. 24 mirrored Boss-vs-Boss duels (New vs Old)
    int duelWins = 0;
    double hpDiffSum = 0.0;
    for (int d = 0; d < 24; ++d) {
        DuelOutcome o = RunBossVsBossDuel(arenaPath, seedBase + static_cast<uint32_t>(d) * 7u, (d & 1) == 0, &net, false);
        if (o.winner > 0) ++duelWins;
        hpDiffSum += static_cast<double>(o.newFinalHp - o.oldFinalHp);
    }
    outDuelWr = 100.0 * duelWins / 24.0;

    // 2. 36 3-role Player-vs-Boss matches (12 per role)
    int rW[3] = {}, rM[3] = {};
    uint64_t moveTot[BM_COUNT] = {};
    uint64_t grandM = 0;
    int waterHits = 0;
    for (int m = 0; m < 36; ++m) {
        int r = m % 3;
        SimOutcome o = RunSingleBossMatch(arenaPath, r, seedBase + 1000u + static_cast<uint32_t>(m) * 13u,
                                          BOSS_AI_HYBRID_NN, nullptr, nullptr, nullptr, &net);
        ++rM[r];
        if (o.playerWon) ++rW[r];
        waterHits += o.underwaterHits;
        for (int k = 0; k < BM_COUNT; ++k) moveTot[k] += o.moveUsage[k];
        grandM += o.totalMoves;
    }
    for (int r = 0; r < 3; ++r) outRoleWr[r] = 100.0 * rW[r] / MaxVal(1, rM[r]);
    outEnt = 0.0;
    for (int k = 0; k < BM_COUNT; ++k) {
        if (moveTot[k] > 0 && grandM > 0) {
            double p = static_cast<double>(moveTot[k]) / static_cast<double>(grandM);
            outEnt -= p * std::log2(p);
        }
    }

    // Fitness: duel dominance + 3-role pressure + move entropy (>= 2.25 bits) + underwater pressure.
    double fit = outDuelWr * 1.5 + hpDiffSum * 0.25;
    fit -= outRoleWr[0] * 0.90;
    fit -= outRoleWr[1] * 0.90;
    fit -= outRoleWr[2] * 1.80;
    fit += outEnt * 18.0;
    if (outEnt < 2.25) fit -= (2.25 - outEnt) * 60.0;
    if (waterHits == 0) fit -= 35.0;
    return fit;
}

bool WriteCalibratedWeightsHeader(const char* outPath, const BossNetQuantized& net) noexcept {
    if (!outPath || !outPath[0]) return false;
    char tmpPath[512] = {};
    int tn = std::snprintf(tmpPath, sizeof(tmpPath), "%s.tmp", outPath);
    if (tn <= 0 || static_cast<size_t>(tn) >= sizeof(tmpPath)) return false;

    FILE* f = std::fopen(tmpPath, "wb");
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
    if (ioOk && std::fprintf(f, "// Evolution-calibrated quantized int8 weights (generated by boss_sim --train, %zu bytes!)\n", sizeof(BossNetQuantized)) < 0) ioOk = false;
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
        std::remove(tmpPath);
        return false;
    }
#ifdef _WIN32
    if (!MoveFileExA(tmpPath, outPath, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        std::remove(tmpPath);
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

bool RunEvolutionTrainer(const char* arenaPath, const char* outHeaderPath) noexcept {
    if (!LoadLevelFromFile(arenaPath, g_map, g_pool, 1337u)) {
        std::printf("  [ERR] Failed to load arena file: %s\n", arenaPath ? arenaPath : "(null)");
        return false;
    }
    std::printf("==================================================================================\n");
    std::printf("  HYBRID BOSS AI EVOLUTION TRAINER (9x7 Conv + 16-GRU + MLP + 12-Beat Rollout)\n");
    std::printf("  Genome: %d params -> Quantized int8 (%zu bytes .rodata)\n", kGenomeDim, sizeof(BossNetQuantized));
    std::printf("==================================================================================\n");

    static float meanG[kGenomeDim];
    static float bestG[kGenomeDim];
    static float candG[kGenomeDim];
    static float gradG[kGenomeDim];
    static float epsBuf[16][kGenomeDim];

    BossNetQuantized baseNet{};
    BuildWarmStartBossNet(baseNet);
    NetToGenome(baseNet, meanG);
    std::memcpy(bestG, meanG, sizeof(meanG));

    double dWr0 = 0.0, rWr0[3] = {}, ent0 = 0.0;
    double bestFit = EvalTrainFitness(arenaPath, baseNet, 500000u, dWr0, rWr0, ent0);
    std::printf("  [Gen  0 WarmStart] Fit=%6.1f | DuelWR=%5.1f%% | RoleWR C=%4.1f%% D=%4.1f%% A=%4.1f%% | H=%.3f\n",
                bestFit, dWr0, rWr0[0], rWr0[1], rWr0[2], ent0);

    SeededRng esRng;
    esRng.Seed(0xC0FFEE42u);
    auto randNorm = [&]() -> float {
        // Irwin-Hall approximate N(0, 1).
        float s = 0.0f;
        for (int k = 0; k < 6; ++k) s += esRng.NextFloat01();
        return (s - 3.0f) * 1.41421356f;
    };

    constexpr int GENS = 24;
    constexpr int PAIRS = 10;

    for (int gen = 1; gen <= GENS; ++gen) {
        float sigmaI8 = (gen <= 12) ? 9.0f : 5.0f;
        float sigmaSc = (gen <= 12) ? 0.14f : 0.07f;
        float lrI8    = (gen <= 12) ? 2.4f : 1.3f;
        float lrSc    = (gen <= 12) ? 0.05f : 0.025f;

        std::memset(gradG, 0, sizeof(gradG));
        uint32_t genSeed = 600000u + static_cast<uint32_t>(gen) * 997u;

        double fPos[PAIRS], fNeg[PAIRS];
        double fMean = 0.0;
        for (int p = 0; p < PAIRS; ++p) {
            for (int i = 0; i < kGenomeDim; ++i) {
                // Sparse-friendly perturbation keeps warm-start structure crisp
                epsBuf[p][i] = (esRng.NextInt(3) == 0) ? randNorm() : 0.0f;
            }
            for (int i = 0; i < kFlatI8Count; ++i) candG[i] = meanG[i] + sigmaI8 * epsBuf[p][i];
            for (int i = kFlatI8Count; i < kGenomeDim; ++i) candG[i] = meanG[i] + sigmaSc * epsBuf[p][i];
            BossNetQuantized netP{};
            GenomeToNet(candG, netP);
            double dw = 0.0, rw[3] = {}, en = 0.0;
            fPos[p] = EvalTrainFitness(arenaPath, netP, genSeed, dw, rw, en);

            for (int i = 0; i < kFlatI8Count; ++i) candG[i] = meanG[i] - sigmaI8 * epsBuf[p][i];
            for (int i = kFlatI8Count; i < kGenomeDim; ++i) candG[i] = meanG[i] - sigmaSc * epsBuf[p][i];
            BossNetQuantized netN{};
            GenomeToNet(candG, netN);
            fNeg[p] = EvalTrainFitness(arenaPath, netN, genSeed, dw, rw, en);
            fMean += (fPos[p] + fNeg[p]);
        }
        fMean /= static_cast<double>(PAIRS * 2);

        double fVar = 1e-6;
        for (int p = 0; p < PAIRS; ++p) {
            double dp = fPos[p] - fMean, dn = fNeg[p] - fMean;
            fVar += dp * dp + dn * dn;
        }
        double fStd = std::sqrt(fVar / static_cast<double>(PAIRS * 2));

        for (int p = 0; p < PAIRS; ++p) {
            float adv = static_cast<float>((fPos[p] - fNeg[p]) / (2.0 * fStd));
            for (int i = 0; i < kGenomeDim; ++i) gradG[i] += adv * epsBuf[p][i];
        }
        float invP = 1.0f / static_cast<float>(PAIRS);
        for (int i = 0; i < kFlatI8Count; ++i) {
            meanG[i] = Clamp(meanG[i] + lrI8 * gradG[i] * invP, -127.0f, 127.0f);
        }
        for (int i = kFlatI8Count; i < kGenomeDim; ++i) {
            meanG[i] += lrSc * gradG[i] * invP;
        }

        // Validate updated mean on fixed validation seed
        BossNetQuantized valNet{};
        GenomeToNet(meanG, valNet);
        double dw = 0.0, rw[3] = {}, en = 0.0;
        double vFit = EvalTrainFitness(arenaPath, valNet, 500000u, dw, rw, en);
        bool improved = (vFit > bestFit);
        if (improved) {
            bestFit = vFit;
            std::memcpy(bestG, meanG, sizeof(meanG));
        }
        if (gen == 1 || (gen % 4) == 0 || improved) {
            std::printf("  [Gen %2d%s] Fit=%6.1f | DuelWR=%5.1f%% | RoleWR C=%4.1f%% D=%4.1f%% A=%4.1f%% | H=%.3f\n",
                        gen, improved ? "*" : " ", vFit, dw, rw[0], rw[1], rw[2], en);
        }
    }

    BossNetQuantized bestNet{};
    GenomeToNet(bestG, bestNet);
    if (outHeaderPath && outHeaderPath[0]) {
        if (WriteCalibratedWeightsHeader(outHeaderPath, bestNet)) {
            std::printf("  ==> Saved calibrated int8 weights to %s (BestFit=%.1f)\n", outHeaderPath, bestFit);
            return true;
        } else {
            std::printf("  [ERR] Failed to write %s\n", outHeaderPath);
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

    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--train") == 0) {
            const char* outPath = (i + 1 < argc && argv[i + 1][0] != '-') ? argv[i + 1] : "src/boss/boss_net_weights_data.hpp";
            return RunEvolutionTrainer(arenaPath, outPath) ? 0 : 1;
        }
    }

    if (!LoadLevelFromFile(arenaPath, g_map, g_pool, 1337u)) {
        std::printf("[ERR] Failed to load Boss arena file: %s\n", arenaPath);
        return 2;
    }

    constexpr int TOTAL_MATCHES = 1000;

    std::printf("==================================================================================\n");
    std::printf("  DINO OVERLORD BOSS - NEW (CONV+GRU+12-BEAT) vs OLD (MARKOV) 1000-MATCH SHOWDOWN\n");
    std::printf("  Quantized Net: %zu B (.rodata) | BossState: %zu B | Replay: %zu B\n",
                sizeof(BossNetQuantized), sizeof(BossState), sizeof(ReplayRecord));
    std::printf("==================================================================================\n");

    std::printf("\n[1/3] NEW HYBRID BOSS (9x7 Conv + 16-GRU + Positioning + 12-Beat Rollout) vs 3 Heroes:\n");
    RoleBenchSummary newS = Run3RoleBenchmark(arenaPath, BOSS_AI_HYBRID_NN, TOTAL_MATCHES, true, true);
    int newPlyWins = newS.roleWins[0] + newS.roleWins[1] + newS.roleWins[2];
    double newAvgDur = (newS.roleSecSum[0] + newS.roleSecSum[1] + newS.roleSecSum[2]) / TOTAL_MATCHES;

    std::printf("  3-Hero Win Rates vs NEW BOSS (1000 matches in %.2f s, allocs=%llu):\n",
                newS.wallSec, static_cast<unsigned long long>(newS.allocs));
    for (int r = 0; r < 3; ++r) {
        double wr = 100.0 * newS.roleWins[r] / MaxVal(1, newS.roleMatches[r]);
        double ad = newS.roleSecSum[r] / MaxVal(1, newS.roleMatches[r]);
        std::printf("    %-12s : %3d / %3d wins (%5.1f%%) | Avg Duration: %5.2f s\n",
                    kRoles[r].displayName, newS.roleWins[r], newS.roleMatches[r], wr, ad);
    }
    std::printf("  OVERALL PLAYER WR: %5.1f%% (%d/%d) | P2=%d P3=%d | WTR_HITS=%d | ENTROPY=%.3f bits\n",
                100.0 * newPlyWins / TOTAL_MATCHES, newPlyWins, TOTAL_MATCHES,
                newS.reachedP2, newS.reachedP3, newS.totalWaterHits, newS.entropy);
    std::printf("  NEW MOVE DIST    :");
    for (int k = 0; k < BM_COUNT; ++k) {
        double pct = (newS.grandTotalMoves > 0) ? (100.0 * newS.totalMoveUsage[k] / newS.grandTotalMoves) : 0.0;
        std::printf(" %s=%.1f%%", BossMoveName(static_cast<BossMove>(k)), pct);
    }
    std::printf("\n  DETERMINISTIC REPLAY BIT-EXACT CHECK (3 Roles): %s\n", newS.replayOk ? "PASS" : "FAIL");

    std::printf("\n[2/3] OLD LEGACY MARKOV BOSS vs 3 Heroes (Same 1000 Seeds A/B Baselines):\n");
    RoleBenchSummary old14 = Run3RoleBenchmark(arenaPath, BOSS_AI_MARKOV, TOTAL_MATCHES, false, false, nullptr, 14);
    RoleBenchSummary old42 = Run3RoleBenchmark(arenaPath, BOSS_AI_MARKOV, TOTAL_MATCHES, false, false, nullptr, 42);
    int old14PlyWins = old14.roleWins[0] + old14.roleWins[1] + old14.roleWins[2];
    int old42PlyWins = old42.roleWins[0] + old42.roleWins[1] + old42.roleWins[2];
    double old14Dur = (old14.roleSecSum[0] + old14.roleSecSum[1] + old14.roleSecSum[2]) / TOTAL_MATCHES;
    double old42Dur = (old42.roleSecSum[0] + old42.roleSecSum[1] + old42.roleSecSum[2]) / TOTAL_MATCHES;

    std::printf("  3-Hero Win Rates (OLD 14HP -> OLD 42HP -> NEW 42HP OVERLORD):\n");
    for (int r = 0; r < 3; ++r) {
        double wr14  = 100.0 * old14.roleWins[r] / MaxVal(1, old14.roleMatches[r]);
        double wr42  = 100.0 * old42.roleWins[r] / MaxVal(1, old42.roleMatches[r]);
        double wrNew = 100.0 * newS.roleWins[r]  / MaxVal(1, newS.roleMatches[r]);
        std::printf("    %-12s : OLD(14HP) %5.1f%% | OLD(42HP) %5.1f%% -> NEW(42HP) %5.1f%% (AI Gain %+5.1f%%)\n",
                    kRoles[r].displayName, wr14, wr42, wrNew, wr42 - wrNew);
    }
    std::printf("  OVERALL PLAYER WR: OLD(14HP) %5.1f%% | OLD(42HP) %5.1f%% -> NEW(42HP) %5.1f%% (Boss WR %5.1f%%!)\n",
                100.0 * old14PlyWins / TOTAL_MATCHES, 100.0 * old42PlyWins / TOTAL_MATCHES,
                100.0 * newPlyWins / TOTAL_MATCHES, 100.0 * (TOTAL_MATCHES - newPlyWins) / TOTAL_MATCHES);
    std::printf("  AVG FIGHT LENGTH : OLD(14HP) %.2fs | OLD(42HP) %.2fs -> NEW(42HP) %.2fs\n",
                old14Dur, old42Dur, newAvgDur);

    std::printf("\n[3/3] DIRECT BOSS-vs-BOSS ARENA DUEL: NEW HYBRID vs OLD MARKOV (1000 Matches, 50/50 Sides):\n");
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
        DuelOutcome d = RunBossVsBossDuel(arenaPath, 900000u + static_cast<uint32_t>(m), newOnLeft, nullptr, timeThis);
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

    std::printf("  HEAD-TO-HEAD (1000 duels in %.2f s, allocs=%llu):\n",
                duelWall, static_cast<unsigned long long>(duelAllocs));
    std::printf("    NEW HYBRID BOSS : %4d / 1000 wins (%5.1f%%) [Left: %3d/500, Right: %3d/500] | Avg HP Left: %4.1f\n",
                newWins, 100.0 * newWins / TOTAL_MATCHES, newLeftWins, newRightWins, newHpRemSum / TOTAL_MATCHES);
    std::printf("    OLD MARKOV BOSS : %4d / 1000 wins (%5.1f%%) | Draws: %d | Avg HP Left: %4.1f\n",
                oldWins, 100.0 * oldWins / TOTAL_MATCHES, draws, oldHpRemSum / TOTAL_MATCHES);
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

    bool loadOk      = (!newS.loadFailed && !old14.loadFailed && !old42.loadFailed && !duelLoadFailed);
    bool healthyEnt  = (newS.entropy >= 2.00);
    bool waterActive = (newS.totalWaterHits > 0);
    bool zeroAllocs  = (newS.allocs == 0 && old14.allocs == 0 && old42.allocs == 0 && duelAllocs == 0);
    bool newDominant = (newWins > oldWins);
    bool ok = loadOk && healthyEnt && waterActive && newS.replayOk && zeroAllocs && newDominant;
    return ok ? 0 : 1;
}
