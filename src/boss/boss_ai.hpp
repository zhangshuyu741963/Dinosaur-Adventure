#pragma once

#include "core/types.hpp"
#include "core/input.hpp"
#include "math/vec2.hpp"
#include "math/aabb.hpp"
#include "math/rng.hpp"
#include "ability/ability.hpp"
#include "world/tilemap.hpp"
#include "entity/entity_pool.hpp"
#include "physics/physics.hpp"
#include "boss/boss_net_weights.hpp"
#include <cstdint>

namespace dino {

enum PlayerAction8 : uint8_t {
    PA_LEFT   = 0,
    PA_RIGHT  = 1,
    PA_JUMP   = 2,
    PA_SPRINT = 3,
    PA_STOP   = 4,
    PA_DIVE   = 5,
    PA_FLIP   = 6,
    PA_SHOOT  = 7,
    PA_COUNT  = 8
};

enum PlayerIntent : uint8_t {
    INTENT_APPROACH     = 0,
    INTENT_RETREAT      = 1,
    INTENT_PREPARE_JUMP = 2,
    INTENT_FLANK        = 3
};

enum BossMove : uint8_t {
    BM_SHOCKWAVE      = 0,
    BM_ANTI_AIR_ARC   = 1,
    BM_DEPTH_CHARGE   = 2,
    BM_CEILING_BEAM   = 3,
    BM_DASH_CHARGE    = 4,
    BM_METEOR_LEAP    = 5,
    BM_SUMMON_MINIONS = 6,
    BM_ARENA_LOCKDOWN = 7,
    BM_COUNT          = 8
};

enum BossPhase : uint8_t {
    BPHASE_IDLE      = 0,
    BPHASE_TELEGRAPH = 1,
    BPHASE_EXECUTE   = 2,
    BPHASE_RECOVER   = 3
};

enum BossAiMode : uint8_t {
    BOSS_AI_MARKOV    = 0, // Legacy Markov + linear intent heuristic
    BOSS_AI_HYBRID_NN = 1  // 9x7 Conv + 16-dim GRU + MLP + 12-beat rollout
};

struct BossAiWeights {
    float baseScore[BM_COUNT];
    float waterCounterBoost;
    float ceilCounterBoost;
    float approachBoost;
    float retreatBoost;
    float repeatPenalty;
    float entropyReg;
    float jitterAmp;
    float telegraphSec;
    float recoverBaseSec;
    float idleBaseSec;
};

extern const BossAiWeights kTunedBossWeights;
extern const BossAiWeights kLegacyBossWeights;

struct BossState {
    static constexpr int DEFAULT_MAX_HP = 30;

    bool       active        = false;
    bool       defeated      = false;
    BossAiMode aiMode        = BOSS_AI_HYBRID_NN;
    Vec2      pos           = {320.0f, 124.0f};
    Vec2      prevPos       = {320.0f, 124.0f};
    Vec2      vel           = {0.0f, 0.0f};
    float     w             = 34.0f;
    float     h             = 34.0f;
    int8_t    facing        = -1;
    int       hp            = DEFAULT_MAX_HP;
    int       maxHp         = DEFAULT_MAX_HP;
    uint8_t   arenaPhase    = 1; // 1 (>66%, 30..21), 2 (66..34%, 20..11), 3 (<=33%, 10..1)
    float     hurtTimer     = 0.0f;
    float     invulnTimer   = 0.0f;

    float     arenaLeftX    = 32.0f;
    float     arenaRightX   = 448.0f;
    float     floorY        = 176.0f;
    float     ceilingY      = 32.0f;
    float     waterLineY    = 192.0f;
    int       floorRow      = 11;
    int       waterRow      = 12;

    BossPhase phase         = BPHASE_IDLE;
    BossMove  currentMove   = BM_SHOCKWAVE;
    BossMove  lastMove      = BM_COUNT;
    BossMove  prevMove2     = BM_COUNT;
    uint8_t   comboStep     = 0; // 0 = opener, 1 = chained follow-up
    BossMove  queuedComboMove = BM_COUNT;
    Vec2      queuedComboAim  = {120.0f, 160.0f};
    int8_t    activeLockdownGrav = 1;
    int8_t    queuedLockdownGrav = 1;
    bool      aimMirrorFlip      = false;
    float     phaseTimer    = 0.48f;
    bool      moveFired     = false;
    uint16_t  tailPhase     = 0;

    // First-order Markov chain + 10-frame action buffer
    uint16_t  trans[PA_COUNT][PA_COUNT];
    uint8_t   recentActs[10];
    uint8_t   recentHead    = 0;
    uint8_t   sampleDiv     = 0;
    uint8_t   prevAct       = PA_STOP;
    uint8_t   predNextAct   = PA_STOP;
    float     predNextProb  = 0.125f;

    float        prevDistToPlayer = 140.0f;
    PlayerIntent intent           = INTENT_APPROACH;
    float        intentScores[4]  = {};
    Vec2         predictedTarget  = {120.0f, 160.0f};

    uint32_t  moveUsage[BM_COUNT];
    uint32_t  totalMovesUsed = 0;

    // Hybrid Conv + 16-dim GRU + 12-beat rollout state
    uint8_t   nnTickDiv       = 0; // 4-frame cadence (15 Hz)
    uint8_t   lastScoredMove  = BM_COUNT;
    uint32_t  convMapVer      = 0xFFFFFFFFu;
    float     dodgeCooldown   = 0.0f;
    float     moveEvalTimer   = 0.0f;
    float     navVelCmd       = 0.0f;
    float     navDodgeCmd     = 0.0f;
    float     navAggroCmd     = 0.5f;
    float     aimLeadScale    = 1.0f;
    float     aimOffsetY      = 0.0f;
    float     lastRolloutScore = 0.0f;
    float     gruH[BossNetQuantized::GRU_H];
    float     convFeat[BossNetQuantized::CONV_OUT_C];
    float     moveHitEma[BM_COUNT];

    inline AABB Box() const noexcept { return {pos.x, pos.y, w, h}; }

    void Reset(float spawnX, float spawnY, const TileMap& map, BossAiMode mode = BOSS_AI_HYBRID_NN) noexcept;
    bool TakeDamage(int dmg) noexcept;
    float ComputeMoveEntropy() const noexcept;
};

struct BossEvents {
    bool didAttackTelegraph = false;
    bool didAttackFire      = false;
    bool didTakeDamage      = false;
    bool didDefeat          = false;
    bool didShiftPhase2     = false;
    bool didShiftPhase3     = false;
};

PlayerAction8 DiscretizePlayerAction(const PlayerState& player, const InputState& input) noexcept;

void UpdateBossMarkov(BossState& boss, PlayerAction8 act) noexcept;

PlayerIntent ClassifyPlayerIntent(
    BossState& boss,
    const PlayerState& player,
    const TileMap& map,
    float dt
) noexcept;

Vec2 PredictPlayerPosition3Role(
    const BossState& boss,
    const PlayerState& player,
    const RoleDef& role,
    float leadTimeSec
) noexcept;

// Mutates Level 6 arena tiles when Boss crosses 66% / 33% HP thresholds.
void ApplyBossArenaPhase(BossState& boss, TileMap& map, BossEvents& ev) noexcept;

void NotifyBossMoveHit(BossState& boss, float reward = 1.0f) noexcept;

void BuildWarmStartBossNet(BossNetQuantized& out) noexcept;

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
    const uint8_t* entityOwners = nullptr,
    uint8_t selfOwnerId = 0
) noexcept;

float EvaluateBossCandidateRollout12(
    const BossState& boss,
    const PlayerState& target,
    const RoleDef& role,
    const TileMap& map,
    const EntityPool& entities,
    const BossNetQuantized& net,
    BossMove candMove,
    Vec2 candAimTarget,
    const uint8_t* entityOwners = nullptr,
    uint8_t selfOwnerId = 0,
    int8_t lockdownGravOverride = 0
) noexcept;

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
    const uint8_t* entityOwners = nullptr,
    uint8_t selfOwnerId = 0
) noexcept;

BossEvents StepBossAI(
    BossState& boss,
    const PlayerState& player,
    const InputState& playerInput,
    const RoleDef& role,
    TileMap& map,
    EntityPool& entities,
    SeededRng& rng,
    float dt,
    const BossAiWeights* customWeights = nullptr,
    const BossNetQuantized* customNet = nullptr,
    const uint8_t* entityOwners = nullptr,
    uint8_t selfOwnerId = 0
) noexcept;

const char* Action8Name(PlayerAction8 a) noexcept;
const char* IntentName(PlayerIntent i) noexcept;
const char* BossMoveName(BossMove m) noexcept;
const char* BossAiModeName(BossAiMode m) noexcept;

} // namespace dino
