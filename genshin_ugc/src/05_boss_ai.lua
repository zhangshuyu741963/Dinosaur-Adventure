-- 霸王龙首领 3 阶段混合神经 AI（9x7x4 Conv + 16 维 GRU + MLP + 12 拍推演 + 马尔可夫/意图预测）
do
    local Util      = M.Util
    local Abil      = M.Abil
    local ACT       = M.ACT
    local Tile      = M.Tile
    local EntKind   = M.EntKind
    local EFlag     = M.EFlag
    local PhysConst = M.PhysConst
    local TILE_SIZE = M.CONFIG.TILE_SIZE
    local INV_TILE  = 1.0 / TILE_SIZE
    local FIXED_DT  = M.CONFIG.FIXED_DT
    local math_sqrt = math.sqrt
    local math_log  = math.log
    local math_floor = math.floor
    local math_abs   = math.abs

    local PA = { LEFT = 0, RIGHT = 1, JUMP = 2, SPRINT = 3, STOP = 4, DIVE = 5, FLIP = 6, SHOOT = 7, COUNT = 8 }
    local Intent = { APPROACH = 0, RETREAT = 1, PREPARE_JUMP = 2, FLANK = 3 }
    local BM = {
        SHOCKWAVE = 0, ANTI_AIR_ARC = 1, DEPTH_CHARGE = 2, CEILING_BEAM = 3,
        DASH_CHARGE = 4, METEOR_LEAP = 5, SUMMON_MINIONS = 6, ARENA_LOCKDOWN = 7, COUNT = 8,
    }
    local BPhase = { IDLE = 0, TELEGRAPH = 1, EXECUTE = 2, RECOVER = 3 }

    M.BossMove = BM
    M.BossPhase = BPhase
    M.BossIntent = Intent

    local INTENT_NAMES = { [0] = "APPROACH", [1] = "RETREAT", [2] = "PREP_JUMP", [3] = "FLANK" }
    local MOVE_NAMES   = {
        [0] = "SHOCKWAVE", [1] = "ANTI_AIR", [2] = "DEPTH_MINE", [3] = "CEIL_BEAM",
        [4] = "DASH", [5] = "METEOR", [6] = "SUMMON", [7] = "LOCKDOWN",
    }

    local W_TUNED = {
        baseScore = { [0] = 0.85, [1] = 1.05, [2] = 1.20, [3] = 1.35, [4] = 0.88, [5] = 0.95, [6] = 1.10, [7] = 1.15 },
        repeatPenalty = 2.85, entropyReg = 0.18, jitterAmp = 0.45,
        telegraphSec = 0.42, recoverBaseSec = 0.78, idleBaseSec = 0.48,
    }

    local kIntentWeights = {
        [0] = { -2.4,  0.1, -0.3,  0.1, -0.2, -0.4 },
        [1] = {  2.5,  0.1,  0.9, -0.1,  0.0, -0.5 },
        [2] = { -0.2, -2.6,  0.2,  1.1, -0.8,  0.2 },
        [3] = { -0.3, -0.2, -0.4,  0.4,  1.3,  2.3 },
    }
    local kIntentBias = { [0] = 0.25, [1] = 0.0, [2] = 0.15, [3] = 0.05 }

    local kCos16Deg = 0.9612617
    local kSin16Deg = 0.2756374
    local kComboShortTelegraphSec = 0.22

    -- 离线标定 int8 权重（强陪练 Grandmaster MPC Bot 对练重训，与 src/boss/boss_net_weights_data.hpp 逐字节同步）
    local NET = {
        sDw = 0.0156250, sPw = 0.0156250, sGru = 0.0156250, sMlp = 0.0156250, sPos = 0.0156250, sAct = 0.0156250,
        wNetPrior = 0.9342, wRollout = 1.5493, wSoftHit = 1.0391, wLaneZone = 0.7778, wBossRisk = 1.1185, wDodgeThresh = 0.6637,
        dwW = {
            {  4,  8,  4,  8, 20,  8,  4,  8,  4 },
            {  4,  8,  4,  9, 20,  8,  4,  8,  4 },
            { -8,-14, -8,  0,  0,  0,  8, 14,  8 },
            { -8,  0,  8,-14,  0, 14, -8,  0,  7 },
        },
        dwB = { 0, 0, 0, 0 },
        pwW = {
            { 48,  0,  0,  0 },
            {  0, 48,  0,  0 },
            {  0,  0, 48,  0 },
            {  0,  0,  0, 48 },
            {-16,  0,  0, 56 },
            {  0, 48,  0, 24 },
            {  0,  0, 52, 28 },
            { 44,  0, 24,  0 },
        },
        pwB = { 0, 0, 0, 0, 0, 0, 0, 0 },
        gruWz = {
            {  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0 },
            {  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  1,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0, -1, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  1,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0 },
            {  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0, -1,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0, -1,  0,  0 },
            {  0,  0,  0,  1,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0 },
        },
        gruBz = { -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32 },
        gruWr = {
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  1,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  1,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  1,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
        },
        gruBr = { 32, 32, 31, 32, 32, 32, 32, 32, 32, 31, 32, 32, 33, 32, 32, 32 },
        gruWg = {
            { 24,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  1, 24,  0,  0,  0,  0, -1,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1 },
            {  0,  0, 24,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0, 28,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0, 24,  0,  0,  0, -1,  0,  0,  0, 52,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0, 24,  0,  1,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0, -1,  0,  0, -1,  0,  0,  1,  0,  1, 28,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  1,  0,  0,  0,  0, 24,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  1,  0, -1,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  2,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0, 24,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0, -1,  0, 24,  0, -1,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 53,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0, -1, -1,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0 },
            {  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  1,  0,  1,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0, -1,  2,  3,  0,  0,  1,  0, -1,  0,  1,  0,  2,  0,  1,  1,  2 },
        },
        gruBg = { 1, -1, 0, -1, 0, 0, 0, 0, 0, -2, 0, 1, 4, 1, 1, -2 },
        mlpW = {
            { 42,  2, -1,  0, -1,  0, -1, -3, -4,  2,  6, -1,  6,  0,  0,  0, 36,  2,  0,  2,  0,  2,  0, -3,  5,  0,  3, -1, -5,  1,  0, -2 },
            {  0, 43, -1, -4,  2, -4,  0,  0,  2, -1, -1, -1, -4,  1,  1,  0, -4, 39,  1, -4, -3,  0,  0, -2,  1, -1,  3, -1, -1,  0,  0,  0 },
            {  1, -3, 42,  3,  2, -3, -2,  1,  6,  0, -3,  0,  1,  5, -1,  0,  0,  0, 37,  1,  0, -1,  0, -3,  2,  5,  0,  1,  0,  2,  3,  0 },
            { -5, -4, -3, 42, -1,  0,  0, -1, -2, -3,  5,  0, -1,  0, -1,  2,  0,  0,  0, 36,  1, -4, -2,  2, -1, -1, -1, -3,  4,  3, -1, -3 },
            { -2,  0,  0,  1, 42,  0,  0, -2,  4,  1, -1, -1, -3,  2,  2, -2,  4,  0,  3,  2, 35, -2,  2,  1,  0,  0, -3, -1, -1,  1, -1,  1 },
            {  2,  1, -4,  0,  1, 43,  6, -1,  1,  2, -1, -1,  1,  1,  2, -1,  0,  0,  1,  5,  2, 36,  1,  0,  1,  0, -3, -2, -2,  2, -2, -1 },
            { -2, -7,  1,  0,  2, -3, 42,  0, -4,  0, -1, -4, -2,  0,  0, -1,  1,  0,  0, -1, -1,  2, 32,  1,  0, -2, -6, -4, -1, -1,  2,  0 },
            { -1,  1,  0,  5,  0,  0, -1, 42,  1,  1, -4,  1,  2, -5,  0, -1, -1,  4,  0,  0,  1,  2, -1, 35,  5, -4,  0, -2,  1, -3,  2,  1 },
            { -1, -1,  0,  4, -1, -2,  1,  1, 42,  0,  0,  1, -4, -2,  0,  0, -1, -3,  2, -4, -6, -3,  0, -4, 37,  1,  1, -1,  3,  0,  0, -5 },
            {  1, -2,  0,  1,  3,  0, -1, -1, -1, 46,  0,  0,  0, -5, -1, -1,  0, -1,  0,  1,  1,  3,  3, -2,  0, 37,  1, -1,  0,  0, -1,  0 },
            {  1, -1,  0,  0, -1,  0, -1, -1, -1,  0, 41, -2,  2,  2,  0, -1,  0,  0,  2,  0,  0,  0,  2, -5,  0, -4, 38, -1,  0,  0, -1, -1 },
            { -2,  0, -1, -2, -4,  1,  0,  0,  3, -2, -2, 39,  0,  1, -4, -1, -1,  2,  1,  0,  0,  0, -1, -4,  0,  0,  0, 33,  1, -1,  0,  6 },
            { -1,  0, -1, -1,  1, -1,  0, -3,  4, -2, -2, -2, 35,  1,  0, -2,  2, -1, -1,  2,  7,  2, -3,  1,  0, -2, -2,  0, 27,  0,  0,  0 },
            {  0,  5,  1,  0,  0,  1, -2,  0, -2,  0, -3,  0,  1, 44,  1, -2, -4,  0,  0, -6, -2, -1,  4,  0,  3,  0,  2, -2, -1, 33,  3,  1 },
            {  1,  1,  0,  6, -2, -1,  0,  0, -2,  0,  1,  2,  0,  1, 42, -3,  2,  2,  0,  0,  0,  2,  0, -1,  1,  1, -1,  2,  0,  0, 36,  0 },
            {  5,  0,  1, -2,  0,  0,-10, -1,  3,  5,  0,  0,  1,  2,  1, 42,  3, -2, -3,  1, -1,  1, -7,  2,  1,  1, -2,  0,  2, -1, -1, 35 },
            {-43, -1,  2,  3,  1, -3, -1, -4,  2, -1, -1,  3, -2,  0, -1,  0,-32, -1,  2, -3,  1, -2,  1,  0, -3, -2,  0, -2, -2, -1, -1, -3 },
            { -1,-42,  0,  0,  3,  0,  0, -2, -1,  0,  0, -1,  2, -3,  0, -1,  0,-38,  1,  0,  0,  0,  0,  2,  2, -1, -2,  1, -1, -2, -3, -3 },
            {  0,  1,-41,  0,  1,  1,  1,  1,  3,  7, -2,  0, -1, -2, -5,  1, -1,  1,-36, -3,  0,  0,  0, -2, -2, -4, -3, -2,  0,  4,  0,  1 },
            {  1,  1,  1,-41,  0,  1,  0,  2,  2, -2, -7,  1, -1,  0,  4,  1,  1,  0,  3,-36,  0,  0,  0,  1, -3, -2, -1,  1,  0,  0,  3, -1 },
            {  0,  0,  4,  0,-41, -4,  0, -1, -2,  1,  0,  2,  0,  0,  4,  0,  1, -1,  0,  0,-36,  0,  0, -2,  0, -4, -1, -1,  0,  1, -3, -1 },
            {  0, -4, -1,  2,  6,-43, -4,  1, -1, -2,  0, -2, -7, -1,  0,  0,  1,  0,  3, -2,  0,-32,  0,  5,  0, -4,  1, -2,  4,  4,  0,  0 },
            {  0,  0, -5, -3, -1,  0,-43, -3,  0, -2,  0,  0, -1, -1,  1, -2,  1,  0,  1, -1,  0, 11,-35, -4,  0,  0,  1,  1, -2,  1,  0,  0 },
            {  0,  1,  3,  0,  4,  0, -3,-42,  0,  0,  0, -4,  4,  1,  0,  2, -4,  0, -3, -1,  1, -3,  0,-38,  0,  0, -2,  0, -3,  3,  0, -1 },
        },
        mlpB = { -1, 0, -1, 0, -1, -2, 0, -1, 2, -3, 0, -2, 0, 0, 4, 3, 0, 3, 0, 1, 1, -2, 1, 0 },
        posW = {
            { 43,  0,  0,  4,-42,  0, -2,  2, -2, -6,-31,  4,  0,  1, -1, -2,-34,  7,  3, -1, 49,  0,  3,  1 },
            {  0, -1, -1,  2, -1,  0,  0, -1,  2, 46, 14, 73, -2,  3,  1,  3, -1,  1, -2,  4, -4, -4, -7,  1 },
            { -1,  1, -2, -2,  0,  0, -1,  2, -2, -3, -3, -1,  0, -3, -1, -4,  0, -4,  1,  6,  0,  3, -1, -1 },
        },
        posB = { 4, -6, 1 },
        actW = {
            { -2, -1,  1,  2, -3,  5, -2,-50, -1, -1, -3, -1, 38,  1,  0, 27,  5, -2,  0,  0,  0,  0,  4,  0 },
            { -5, -1,  2,  1,  2, -4, 28,  0, 52,  0,  0, -4, -4, 50, 62, -4,  2,  0,  0, -2, -4,  0,  1,  3 },
            { 10, -3,  1,  0, -3,  0, -2,100, -2,  5, -1,-27,  3,  0,  5, 21,  1,  0,  1,  3, -7, -1,  2, -1 },
            { 17,  0,  1,  1,  1,  1, -2, -2, 91,  0,  3,  2,  2,  0, 35,  2,  0, -4,  0, -5, -1,  1,  2, -2 },
            { -2,  3, -3, -2,  5, -5, -1, -1,  2, -4,  0,-27, 35, 38,  1,  0,  5, -1, -1, -4, -2,  3,  2, -1 },
            { -1,  1, -2, -2, -1,  0, -3,  2,  0, 57,  1, 56,  2, 34,  2, -3, -3,  3, -1,  1, -2, -3, -1, -5 },
            { -2,  0,  0, -1,  1,  3, 24, 36, -2,  1,  1,  0,  1, 31,  0, -1,  1, -1, -1, -2, -2, -2,  2,  2 },
            {  2,  4,  1, -3,  0,  3, 30, 34, 47, -3, -1,  2, -2,  1, 10, 51, -1,  5, -3,  0, -4, -1, -3,  1 },
            {  2, -1, 25,  3,  1,  0, -1, -4, -1, -1,  0, -1,  0, -2,  1,  0,  0, -1, 27,  0,  3,  0, -7, -3 },
            {  1, -2, -1, 24,  1,  0,  1, -5, -1, -1, -2, -3,  1, -1, -1,  0, -1,  2,  4,-27,  3, -5,  1, -4 },
        },
        actB = { 1, 2, -18, -3, -8, 0, 1, 0, 0, -6 },
    }

    local function HardSigmoid(x) return Util.Clamp(x * 0.25 + 0.5, 0.0, 1.0) end
    local function HardTanh(x) return Util.Clamp(x, -1.0, 1.0) end
    local function ReLU(x) return (x > 0.0) and x or 0.0 end

    local function RectGapDist(ax, ay, aw, ah, bx, by, bw, bh)
        local dx = 0.0
        if ax + aw < bx then dx = bx - (ax + aw)
        elseif bx + bw < ax then dx = ax - (bx + bw) end
        local dy = 0.0
        if ay + ah < by then dy = by - (ay + ah)
        elseif by + bh < ay then dy = ay - (by + bh) end
        if dx == 0.0 then return dy
        elseif dy == 0.0 then return dx end
        return math_sqrt(dx * dx + dy * dy)
    end

    local function CountArenaMinions(entities)
        local n = 0
        for i = 1, entities.activeCount do
            local id = entities.denseList[i]
            if entities:IsEnemy(id) and (entities.flags[id] & EFlag.SQUASHED) == 0 then
                n = n + 1
            end
        end
        return n
    end

    local function ComputeMirroredFlipTarget(boss, target, leadSec)
        local tCx = target.x + target.w * 0.5
        local arenaMinX = boss.arenaLeftX + 18.0
        local arenaMaxX = boss.arenaRightX + boss.w - 18.0
        local predX = Util.Clamp(tCx + target.vx * leadSec * 0.85, arenaMinX, arenaMaxX)
        if target.gravDir > 0 then
            return predX, boss.ceilingY + 14.0, -1
        end
        return predX, boss.floorY - 12.0, 1
    end

    local Boss = {}
    Boss.__index = Boss

    function Boss.New()
        local self = setmetatable({}, Boss)
        self.active = false
        self.defeated = false
        return self
    end

    function Boss:Reset(spawnX, spawnY, map)
        self.active = map.isBossArena
        self.defeated = false
        self.x = spawnX; self.y = spawnY
        self.prevX = spawnX; self.prevY = spawnY
        self.vx = 0.0; self.vy = 0.0
        self.w = 34.0; self.h = 34.0
        self.facing = -1
        self.hp = 30; self.maxHp = 30
        self.arenaPhase = 1
        self.hurtTimer = 0.0; self.invulnTimer = 0.0

        self.arenaLeftX = 24.0
        self.arenaRightX = (map.width - 2) * TILE_SIZE - self.w
        self.ceilingY = 2.0 * TILE_SIZE
        self.floorRow = Util.Max(6, map.height - 6)
        self.waterRow = Util.Max(self.floorRow + 1, map.height - 5)
        self.floorY = self.floorRow * TILE_SIZE
        self.waterLineY = self.waterRow * TILE_SIZE

        local midX = Util.FastFloor(map.width / 2)
        local foundFloor, foundWater = false, false
        for y = 2, map.height - 2 do
            local t = map:GetBase(midX, y)
            if (not foundFloor) and (t == Tile.SOLID or t == Tile.GRASS) then
                self.floorRow = y; self.floorY = y * TILE_SIZE; foundFloor = true
            end
            if (not foundWater) and M.IsTileWaterBase(t) then
                self.waterRow = y; self.waterLineY = y * TILE_SIZE; foundWater = true
            end
        end

        self.phase = BPhase.IDLE
        self.currentMove = BM.SHOCKWAVE
        self.lastMove = BM.COUNT
        self.prevMove2 = BM.COUNT
        self.comboStep = 0
        self.queuedComboMove = BM.COUNT
        self.queuedComboAimX = spawnX - 100.0
        self.queuedComboAimY = spawnY
        self.activeLockdownGrav = 1
        self.queuedLockdownGrav = 1
        self.aimMirrorFlip = false
        self.phaseTimer = 0.48
        self.moveFired = false
        self.tailPhase = 0

        self.trans = {}
        for r = 0, PA.COUNT - 1 do
            self.trans[r] = {}
            for c = 0, PA.COUNT - 1 do self.trans[r][c] = 0 end
        end
        self.recentActs = {}
        for i = 0, 9 do self.recentActs[i] = PA.STOP end
        self.recentHead = 0
        self.sampleDiv = 0
        self.prevAct = PA.STOP
        self.predNextAct = PA.STOP
        self.predNextProb = 0.125

        self.prevDistToPlayer = 150.0
        self.intent = Intent.APPROACH
        self.intentScores = { [0] = 0.0, [1] = 0.0, [2] = 0.0, [3] = 0.0 }
        self.predTargetX = spawnX - 100.0
        self.predTargetY = spawnY

        self.moveUsage = {}
        for m = 0, BM.COUNT - 1 do self.moveUsage[m] = 0 end
        self.totalMovesUsed = 0

        self.nnTickDiv = 0
        self.lastScoredMove = BM.COUNT
        self.convMapVer = -1
        self.dodgeCooldown = 0.0
        self.moveEvalTimer = 0.0
        self.navVelCmd = 0.0
        self.navDodgeCmd = 0.0
        self.navAggroCmd = 0.5
        self.aimLeadScale = 1.0
        self.aimOffsetY = 0.0
        self.lastRolloutScore = 0.0

        self.gruH = {}
        for i = 1, 16 do self.gruH[i] = 0.0 end
        self.convFeat = {}
        for i = 1, 8 do self.convFeat[i] = 0.0 end
        self.moveHitEma = {}
        for m = 0, BM.COUNT - 1 do self.moveHitEma[m] = 0.0 end
    end

    function Boss:TakeDamage(dmg)
        if (not self.active) or self.defeated or self.invulnTimer > 0.0 then return false end
        self.hp = self.hp - dmg
        self.hurtTimer = 0.22
        self.invulnTimer = 0.25
        if self.lastScoredMove < BM.COUNT and self.moveEvalTimer > 0.0 then
            self.moveHitEma[self.lastScoredMove] = Util.Clamp(self.moveHitEma[self.lastScoredMove] - 0.28, -1.0, 1.0)
        end
        if self.hp <= 0 then
            self.hp = 0
            self.defeated = true
            self.active = false
        end
        return true
    end

    function Boss:NotifyMoveHit(reward)
        if self.lastScoredMove < BM.COUNT and self.moveEvalTimer > 0.0 then
            self.moveHitEma[self.lastScoredMove] =
                Util.Clamp(self.moveHitEma[self.lastScoredMove] * 0.65 + (reward or 1.0) * 0.45, -1.0, 1.0)
        end
    end

    function Boss:ComputeMoveEntropy()
        if self.totalMovesUsed == 0 then return 0.0 end
        local H = 0.0
        local invN = 1.0 / self.totalMovesUsed
        for m = 0, BM.COUNT - 1 do
            if self.moveUsage[m] > 0 then
                local p = self.moveUsage[m] * invN
                H = H - p * math_log(p, 2)
            end
        end
        return H
    end

    function Boss:IntentName() return INTENT_NAMES[self.intent] or "?" end
    function Boss:MoveName() return MOVE_NAMES[self.currentMove] or "?" end

    -- 12 粗拍推演模拟器（单招与三阶段联合连招，全零分配复用缓冲）
    local _ai = {
        stepEv   = { didShiftPhase2 = false, didShiftPhase3 = false },
        phaseEv  = { didShiftPhase2 = false, didShiftPhase3 = false },
        initSnap = {
            threats = {
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false },
            },
            threatCount = 0,
        },
        simSnap  = {
            shots = {
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
            },
            shotCount = 0,
            threats = {
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false },
            },
            threatCount = 0,
        },
        st        = { bossWasHit = false, hitCount = 0, minShotDist = 260.0, lanePressure = 0.0, bodyHitCd = 0.0 },
        preScores = {},
        topCands  = { 0, 0, 0, 0 },
        fUps      = { 0, 0 },
        arena = { map = nil, ver = -1, w = 0, h = 0, hasP2 = false, flags = {}, p0 = {}, p1 = {}, p2 = {} },
    }

    local function EnsureArenaCache(map)
        local ac = _ai.arena
        local ver = map.visualVersion or 0
        if ac.map == map and ac.ver == ver then return ac end
        local w, h = map.width, map.height
        ac.map = map; ac.ver = ver; ac.w = w; ac.h = h
        local flg, ap0, ap1, ap2 = ac.flags, ac.p0, ac.p1, ac.p2
        local base = map.baseTiles
        local hasP2 = false
        for ty = 0, h - 1 do
            local rowOff = ty * w + 1
            for tx = 0, w - 1 do
                local idx = rowOff + tx
                local f = 0
                local sol0 = map:IsSolidFor(tx, ty, 0, 1)
                if sol0 then f = f | 1 end
                if map:IsSolidFor(tx, ty, Abil.kSwim, 1) then f = f | 2 end
                local ow = map:IsOneWay(tx, ty)
                if ow then f = f | 4 end
                if map:IsWater(tx, ty, 0) then f = f | 8 end
                local watS = map:IsWater(tx, ty, Abil.kSwim)
                if watS then f = f | 16 end
                flg[idx] = f

                local b = base[idx] or 0
                ap0[idx] = ow and 1 or (sol0 and 2 or 0)
                if b == 7 then ap1[idx] = 3
                elseif b == 8 then ap1[idx] = 1
                elseif watS then ap1[idx] = 2
                else ap1[idx] = 0 end
                if b == 13 then ap2[idx] = 2; hasP2 = true
                elseif b == 14 then ap2[idx] = -2; hasP2 = true
                else ap2[idx] = 0 end
            end
        end
        ac.hasP2 = hasP2
        return ac
    end

    local function CopySnap(dst, src)
        dst.bx = src.bx; dst.by = src.by; dst.bvx = src.bvx; dst.bvy = src.bvy
        dst.bw = src.bw; dst.bh = src.bh; dst.bFacing = src.bFacing
        dst.ox = src.ox; dst.oy = src.oy; dst.ovx = src.ovx; dst.ovy = src.ovy
        dst.ow = src.ow; dst.oh = src.oh
        dst.oGrav = src.oGrav; dst.oInWater = src.oInWater; dst.oOnGround = src.oOnGround
        dst.oAbil = src.oAbil; dst.oJumpSpd = src.oJumpSpd; dst.oMoveSpd = src.oMoveSpd
        dst.shotCount = 0
        local dShots = dst.shots
        for i = 1, 6 do dShots[i].active = false end
        local tc = src.threatCount
        dst.threatCount = tc
        local dThreats, sThreats = dst.threats, src.threats
        for i = 1, tc do
            local st, dt = sThreats[i], dThreats[i]
            dt.x = st.x; dt.y = st.y; dt.vx = st.vx; dt.vy = st.vy
            dt.w = st.w; dt.h = st.h; dt.age = st.age; dt.flags = st.flags; dt.active = true
        end
        return dst
    end

    local function FillInitialSimSnap(snap, boss, target, role, entities)
        snap.bx = boss.x; snap.by = boss.y; snap.bvx = boss.vx; snap.bvy = boss.vy
        snap.bw = boss.w; snap.bh = boss.h
        snap.bFacing = ((target.x + target.w * 0.5) < (boss.x + boss.w * 0.5)) and -1 or 1
        snap.ox = target.x; snap.oy = target.y; snap.ovx = target.vx; snap.ovy = target.vy
        snap.ow = target.w; snap.oh = target.h
        snap.oGrav = target.gravDir; snap.oInWater = target.inWater; snap.oOnGround = target.onGround
        snap.oAbil = role.abil; snap.oJumpSpd = role.jumpSpeed; snap.oMoveSpd = role.runSpeed
        local tc = 0
        local threats = snap.threats
        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        for i = 1, entities.activeCount do
            if tc >= 2 then break end
            local id = entities.denseList[i]
            if entities.active[id] and entities.kind[id] == EntKind.PLAYER_SHOT and (entities.flags[id] & EFlag.SQUASHED) == 0 then
                local ddx = (entities.posX[id] + entities.w[id] * 0.5) - bCx
                local ddy = (entities.posY[id] + entities.h[id] * 0.5) - bCy
                if math_abs(ddx) < 180.0 and math_abs(ddy) < 96.0 then
                    tc = tc + 1
                    local th = threats[tc]
                    th.x = entities.posX[id]; th.y = entities.posY[id]
                    th.vx = entities.velX[id]; th.vy = entities.velY[id]
                    th.w = entities.w[id]; th.h = entities.h[id]
                    th.age = entities.timer[id]; th.flags = entities.flags[id]; th.active = true
                end
            end
        end
        snap.threatCount = tc
        return snap
    end

    local function AddSimShot(s, x, y, w, h, vx, vy, flg)
        local shots = s.shots
        local sh = nil
        if s.shotCount < 6 then
            s.shotCount = s.shotCount + 1
            sh = shots[s.shotCount]
        else
            for i = 1, 6 do
                if not shots[i].active then
                    sh = shots[i]
                    break
                end
            end
        end
        if sh then
            sh.x = x; sh.y = y; sh.vx = vx; sh.vy = vy
            sh.w = w; sh.h = h; sh.age = 0.0; sh.flags = flg
            sh.active = true; sh.hitCd = 0.0
        end
    end

    local function SpawnSimShots(s, boss, move, aimX, aimY, lockGrav, forceWaterSummon)
        local bCx, bCy = s.bx + s.bw * 0.5, s.by + s.bh * 0.5
        local oCx = s.ox + s.ow * 0.5
        local arenaMinX = boss.arenaLeftX + 16.0
        local arenaMaxX = boss.arenaRightX + boss.w - 16.0

        if move == BM.SHOCKWAVE then
            AddSimShot(s, bCx - 16.0, boss.floorY - 12.0, 12.0, 12.0, -162.0, 0.0, EFlag.BOSS_WAVE)
            AddSimShot(s, bCx + 4.0,  boss.floorY - 12.0, 12.0, 12.0,  162.0, 0.0, EFlag.BOSS_WAVE)
        elseif move == BM.ANTI_AIR_ARC then
            local tx, ty = aimX - bCx, aimY - (bCy - 6.0)
            local len = math_sqrt(tx * tx + ty * ty)
            if len < 1.0 then len = 1.0 end
            local ux, uy = tx / len, ty / len
            local spd = (boss.arenaPhase >= 3) and 182.0 or 166.0
            local flg = (s.oInWater or aimY >= boss.waterLineY - 4.0) and EFlag.BOSS_DEPTH or 0
            AddSimShot(s, bCx - 5.0, bCy - 10.0, 10.0, 10.0, ux * spd, uy * spd, flg)
            if boss.arenaPhase >= 2 then
                AddSimShot(s, bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg - uy * kSin16Deg) * spd, (ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
                AddSimShot(s, bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg + uy * kSin16Deg) * spd, (-ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
            end
        elseif move == BM.DEPTH_CHARGE then
            local targetX = Util.Clamp(aimX, arenaMinX + 20.0, arenaMaxX - 20.0)
            local spawnY = boss.waterLineY + 4.0
            local vxHome = Util.Clamp((oCx - targetX) * 0.65, -42.0, 42.0)
            AddSimShot(s, Util.Clamp(targetX - 24.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome - 24.0, 16.0, EFlag.BOSS_DEPTH)
            AddSimShot(s, Util.Clamp(targetX + 16.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome + 24.0, 16.0, EFlag.BOSS_DEPTH)
            local sweepX  = (oCx > (arenaMinX + arenaMaxX) * 0.5) and (arenaMinX + 8.0) or (arenaMaxX - 18.0)
            local sweepVx = (oCx > (arenaMinX + arenaMaxX) * 0.5) and 118.0 or -118.0
            AddSimShot(s, sweepX, boss.waterLineY + 26.0, 12.0, 10.0, sweepVx, -12.0, EFlag.BOSS_DEPTH)
        elseif move == BM.CEILING_BEAM then
            local leadSpan = (boss.arenaPhase >= 2) and 32.0 or 24.0
            local lead = (s.ovx >= 0.0) and leadSpan or -leadSpan
            AddSimShot(s, Util.Clamp(aimX - 5.0, arenaMinX, arenaMaxX - 12.0), boss.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
            AddSimShot(s, Util.Clamp(aimX + lead - 5.0, arenaMinX, arenaMaxX - 12.0), boss.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
            if boss.arenaPhase >= 3 then
                AddSimShot(s, Util.Clamp(aimX - lead - 5.0, arenaMinX, arenaMaxX - 12.0), boss.ceilingY + 2.0, 10.0, 12.0, 0.0, 192.0, EFlag.BOSS_BEAM)
            end
        elseif move == BM.DASH_CHARGE then
            s.bvx = s.bFacing * ((boss.arenaPhase >= 3) and 204.0 or 184.0)
        elseif move == BM.METEOR_LEAP then
            s.bvx = Util.Clamp((aimX - bCx) * 1.45, -180.0, 180.0)
            s.bvy = -345.0
        elseif move == BM.SUMMON_MINIONS then
            if s.oInWater or forceWaterSummon then
                local sx = Util.Clamp(aimX + ((oCx > bCx) and -42.0 or 42.0), arenaMinX + 16.0, arenaMaxX - 24.0)
                AddSimShot(s, sx, boss.waterLineY + 18.0, 14.0, 12.0, (oCx >= sx) and 54.0 or -54.0, 0.0, EFlag.BOSS_DEPTH)
            else
                local sx = Util.Clamp(bCx + s.bFacing * 28.0, boss.arenaLeftX + 56.0, boss.arenaRightX - 56.0)
                AddSimShot(s, sx, boss.floorY - 14.0, 14.0, 14.0, s.bFacing * 58.0, 0.0, EFlag.BOSS_WAVE)
            end
        elseif move == BM.ARENA_LOCKDOWN then
            local flankDir = (oCx >= bCx) and 1.0 or -1.0
            local bx = Util.Clamp(aimX + flankDir * 22.0 - 7.0, arenaMinX + 24.0, arenaMaxX - 32.0)
            local effG = (lockGrav ~= 0) and lockGrav or s.oGrav
            if s.oInWater then
                AddSimShot(s, bx, boss.waterLineY + 2.0, 14.0, 58.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
            elseif effG < 0 then
                AddSimShot(s, bx, boss.ceilingY, 14.0, 68.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
            else
                AddSimShot(s, bx, boss.floorY - 64.0, 14.0, 64.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
            end
        end
    end

    local function StepSimOpponent(s, boss, map, dt, evasive, moveFired, activeTeleMove)
        if evasive then
            local oCx, oCy = s.ox + s.ow * 0.5, s.oy + s.oh * 0.5
            local bestD = 999.0
            local threatX, threatY = s.bx + s.bw * 0.5, s.by + s.bh * 0.5
            local shots = s.shots
            for i = 1, s.shotCount do
                local sh = shots[i]
                if sh.active then
                    local sx, sy = sh.x + sh.w * 0.5, sh.y + sh.h * 0.5
                    local d = math_abs(sx - oCx) + math_abs(sy - oCy)
                    if d < bestD then bestD = d; threatX = sx; threatY = sy end
                end
            end
            if (not s.oInWater) and (s.oAbil & Abil.kFlipGrav) ~= 0 then
                local groundTele = (activeTeleMove == BM.SHOCKWAVE or activeTeleMove == BM.DASH_CHARGE or activeTeleMove == BM.METEOR_LEAP)
                local ceilTele = (activeTeleMove == BM.CEILING_BEAM)
                if s.oGrav > 0 and s.oOnGround and groundTele then
                    s.oGrav = -1; s.ovy = -110.0; s.oOnGround = false
                elseif s.oGrav < 0 and (ceilTele or (moveFired and bestD < 95.0 and threatY < oCy + 16.0)) then
                    s.oGrav = 1; s.ovy = 110.0; s.oOnGround = false
                end
            end
            if moveFired and (bestD < 130.0 or math_abs(s.bvx) > 120.0) then
                local awayDir = (oCx < threatX) and -1.0 or 1.0
                local evAccel = (activeTeleMove == BM.CEILING_BEAM) and 320.0 or 260.0
                local nvx = s.ovx + awayDir * evAccel * dt
                local mspd = s.oMoveSpd
                if nvx < -mspd then nvx = -mspd elseif nvx > mspd then nvx = mspd end
                s.ovx = nvx
                if s.oInWater then
                    local awayY = (oCy < threatY) and -115.0 or 115.0
                    local nvy = s.ovy + awayY * dt * 4.0
                    if nvy < -140.0 then nvy = -140.0 elseif nvy > 140.0 then nvy = 140.0 end
                    s.ovy = nvy
                elseif s.oOnGround and (threatY >= oCy - 20.0 or activeTeleMove == BM.SHOCKWAVE) and (s.oAbil & Abil.kFlipGrav) == 0 then
                    s.ovy = -s.oGrav * s.oJumpSpd * 0.85
                    s.oOnGround = false
                end
            end
        else
            if (not s.oInWater) and (s.oAbil & Abil.kFlipGrav) ~= 0 and boss.predNextAct == PA.FLIP and boss.predNextProb > 0.25 then
                s.oGrav = -s.oGrav; s.ovy = s.oGrav * 110.0; s.oOnGround = false
            elseif (not s.oInWater) and s.oOnGround and boss.predNextAct == PA.JUMP and boss.predNextProb > 0.28 then
                s.ovy = -s.oGrav * s.oJumpSpd * 0.80; s.oOnGround = false
            end
        end

        local ac = _ai.arena
        local mw, mh, aFlags = ac.w, ac.h, ac.flags
        local isSwimmer = (s.oAbil & Abil.kSwim) ~= 0
        local sBit = isSwimmer and 2 or 1
        local wBit = isSwimmer and 16 or 8

        local cTx = math_floor((s.ox + s.ow * 0.5) * INV_TILE)
        local cTy = math_floor((s.oy + s.oh * 0.5) * INV_TILE)
        s.oInWater = (cTx >= 0 and cTx < mw and cTy >= 0 and cTy < mh) and ((aFlags[cTy * mw + cTx + 1] & wBit) ~= 0)

        if s.oInWater then
            s.ovy = (s.ovy + PhysConst.GRAV_FALL * 0.35 * dt) * 0.72
            s.ovx = s.ovx * 0.90
        else
            local nvy = s.ovy + s.oGrav * PhysConst.GRAV_FALL * dt
            local mf = PhysConst.MAX_FALL_SPEED
            if nvy < -mf then nvy = -mf elseif nvy > mf then nvy = mf end
            s.ovy = nvy
        end

        local minOx, maxOx = boss.arenaLeftX + 4.0, boss.arenaRightX + boss.w - s.ow - 4.0
        local nx = s.ox + s.ovx * dt
        if nx < minOx then nx = minOx elseif nx > maxOx then nx = maxOx end
        local txH = math_floor(((s.ovx >= 0.0) and (nx + s.ow - 0.5) or (nx + 0.5)) * INV_TILE)
        local tyM = math_floor((s.oy + s.oh * 0.5) * INV_TILE)
        local solidH
        if txH < 0 or txH >= mw then solidH = true
        elseif tyM < 0 or tyM >= mh then solidH = false
        else solidH = ((aFlags[tyM * mw + txH + 1] & sBit) ~= 0) end
        if not solidH then s.ox = nx else s.ovx = 0.0 end

        local prevTop, prevBottom = s.oy, s.oy + s.oh
        local minOy, maxOy = boss.ceilingY, boss.waterLineY + 62.0
        local ny = s.oy + s.ovy * dt
        if ny < minOy then ny = minOy elseif ny > maxOy then ny = maxOy end
        s.oOnGround = false
        local txC = math_floor((s.ox + s.ow * 0.5) * INV_TILE)
        local txIn = (txC >= 0 and txC < mw)
        if s.ovy > 0.0 then
            local ty0 = math_floor((prevBottom - 0.5) * INV_TILE)
            local ty1 = math_floor((ny + s.oh - 0.5) * INV_TILE)
            for ty = ty0, ty1 do
                local hit = false
                if not txIn then
                    hit = true
                elseif ty >= 0 and ty < mh then
                    local f = aFlags[ty * mw + txC + 1]
                    hit = ((f & sBit) ~= 0) or (s.oGrav > 0 and (f & 4) ~= 0 and prevBottom <= ty * TILE_SIZE + 4.0)
                end
                if hit then
                    ny = ty * TILE_SIZE - s.oh; s.ovy = 0.0
                    if s.oGrav > 0 then s.oOnGround = true end
                    break
                end
            end
        elseif s.ovy < 0.0 then
            local ty0 = math_floor((prevTop + 0.5) * INV_TILE)
            local ty1 = math_floor((ny + 0.5) * INV_TILE)
            for ty = ty0, ty1, -1 do
                local hit = (not txIn) or (ty >= 0 and ty < mh and (aFlags[ty * mw + txC + 1] & sBit) ~= 0)
                if hit then
                    ny = (ty + 1) * TILE_SIZE; s.ovy = 0.0
                    if s.oGrav < 0 then s.oOnGround = true end
                    break
                end
            end
        end
        s.oy = ny
    end

    local function StepSimProj(s, map, dt, checkBody, st)
        local ac = _ai.arena
        local mw, mh, aFlags = ac.w, ac.h, ac.flags
        local bx, by, bw, bh = s.bx, s.by, s.bw, s.bh
        local ox, oy, ow, oh = s.ox, s.oy, s.ow, s.oh
        local ox2, oy2 = ox + ow, oy + oh
        local threats = s.threats
        for i = 1, s.threatCount do
            local th = threats[i]
            if th.active then
                th.age = th.age + dt
                local thx, thy = th.x + th.vx * dt, th.y + th.vy * dt
                th.x = thx; th.y = thy
                local ttx = math_floor((thx + th.w * 0.5) * INV_TILE)
                local tty = math_floor((thy + th.h * 0.5) * INV_TILE)
                if ttx < 0 or ttx >= mw or tty < 0 or tty >= mh or (aFlags[tty * mw + ttx + 1] & 2) ~= 0 then
                    th.active = false
                elseif bx < thx + th.w and bx + bw > thx and by < thy + th.h and by + bh > thy then
                    st.bossWasHit = true; th.active = false
                end
            end
        end
        if st.bodyHitCd > 0.0 then
            local ncd = st.bodyHitCd - dt
            st.bodyHitCd = (ncd > 0.0) and ncd or 0.0
        end
        if checkBody then
            local dx = (bx + bw < ox) and (ox - (bx + bw)) or ((ox2 < bx) and (bx - ox2) or 0.0)
            local dy = (by + bh < oy) and (oy - (by + bh)) or ((oy2 < by) and (by - oy2) or 0.0)
            local thresh = (st.minShotDist > 1.0) and st.minShotDist or 1.0
            if dx <= thresh and dy <= thresh then
                local dBody = (dx == 0.0) and dy or ((dy == 0.0) and dx or math_sqrt(dx * dx + dy * dy))
                if dBody < st.minShotDist then st.minShotDist = dBody end
                if dBody <= 1.0 and st.bodyHitCd <= 0.0 then
                    st.hitCount = st.hitCount + 1
                    st.bodyHitCd = PhysConst.INVULN_TIME
                end
            end
        end
        local shots = s.shots
        for i = 1, s.shotCount do
            local sh = shots[i]
            if sh.active then
                sh.age = sh.age + dt
                if sh.hitCd > 0.0 then
                    local ncd = sh.hitCd - dt
                    sh.hitCd = (ncd > 0.0) and ncd or 0.0
                end
                local flg = sh.flags
                if (flg & EFlag.BOSS_BARRIER) ~= 0 then
                    local sx, sy = sh.x, sh.y
                    local dx = (sx + sh.w < ox) and (ox - (sx + sh.w)) or ((ox2 < sx) and (sx - ox2) or 0.0)
                    local dy = (sy + sh.h < oy) and (oy - (sy + sh.h)) or ((oy2 < sy) and (sy - oy2) or 0.0)
                    local thresh = (st.minShotDist > 38.0) and st.minShotDist or 38.0
                    if dx < thresh and dy < thresh then
                        local dBar = (dx == 0.0) and dy or ((dy == 0.0) and dx or math_sqrt(dx * dx + dy * dy))
                        if dBar < 38.0 then st.lanePressure = st.lanePressure + 0.16 end
                        if sh.age >= 0.55 then
                            if dBar < st.minShotDist then st.minShotDist = dBar end
                            if dBar <= 1.0 and sh.hitCd <= 0.0 then
                                st.hitCount = st.hitCount + 1
                                sh.hitCd = PhysConst.INVULN_TIME
                            end
                        end
                    end
                else
                    if (flg & EFlag.BOSS_DEPTH) ~= 0 and sh.vy < 78.0 then
                        local nvy = sh.vy + 95.0 * dt
                        sh.vy = (nvy < 78.0) and nvy or 78.0
                    end
                    local sx, sy = sh.x + sh.vx * dt, sh.y + sh.vy * dt
                    sh.x = sx; sh.y = sy
                    local stx = math_floor((sx + sh.w * 0.5) * INV_TILE)
                    local sty = math_floor((sy + sh.h * 0.5) * INV_TILE)
                    local hitWall
                    if stx < 0 or stx >= mw or sty < 0 or sty >= mh then hitWall = true
                    elseif (flg & EFlag.BOSS_WAVE) ~= 0 then hitWall = (stx <= 0 or stx >= mw - 1)
                    elseif (flg & EFlag.BOSS_DEPTH) ~= 0 then hitWall = (stx <= 0 or stx >= mw - 1 or sty >= mh - 1)
                    else hitWall = ((aFlags[sty * mw + stx + 1] & 2) ~= 0) end
                    if hitWall then
                        sh.active = false
                    else
                        local dx = (sx + sh.w < ox) and (ox - (sx + sh.w)) or ((ox2 < sx) and (sx - ox2) or 0.0)
                        local dy = (sy + sh.h < oy) and (oy - (sy + sh.h)) or ((oy2 < sy) and (sy - oy2) or 0.0)
                        local thresh = (st.minShotDist > 44.0) and st.minShotDist or 44.0
                        if dx < thresh and dy < thresh then
                            local d = (dx == 0.0) and dy or ((dy == 0.0) and dx or math_sqrt(dx * dx + dy * dy))
                            if d < st.minShotDist then st.minShotDist = d end
                            if d < 44.0 then st.lanePressure = st.lanePressure + 0.08 end
                            if d <= 1.0 then st.hitCount = st.hitCount + 1; sh.active = false end
                        end
                    end
                end
            end
        end
    end

    local function RunRollout12(initSnap, boss, map, candMove, aimX, aimY, lockGrav, teleSec, evasive, forceWaterSummon)
        EnsureArenaCache(map)
        local s = CopySnap(_ai.simSnap, initSnap)
        local teleBeatDt = teleSec * 0.25; if teleBeatDt < 0.04 then teleBeatDt = 0.04 end
        local execBeatDt = 5.0 * FIXED_DT
        local fired = false
        local st = _ai.st
        st.bossWasHit = false; st.hitCount = 0; st.minShotDist = 260.0; st.lanePressure = 0.0; st.bodyHitCd = 0.0
        local minBX, maxBX = boss.arenaLeftX + 48.0, boss.arenaRightX - 48.0
        local maxFall = PhysConst.MAX_FALL_SPEED

        for beat = 0, 11 do
            local dt = (beat < 4) and teleBeatDt or execBeatDt
            if beat == 4 and not fired then
                fired = true
                SpawnSimShots(s, boss, candMove, aimX, aimY, lockGrav, forceWaterSummon)
            end
            if not fired then s.bvx = s.bvx * 0.72
            elseif candMove == BM.DASH_CHARGE and beat >= 10 then s.bvx = s.bvx * 0.45 end
            local nbvy = s.bvy + PhysConst.GRAV_FALL * dt
            s.bvy = (nbvy < maxFall) and nbvy or maxFall
            local nbx = s.bx + s.bvx * dt
            if nbx < minBX then nbx = minBX elseif nbx > maxBX then nbx = maxBX end
            s.bx = nbx
            s.by = s.by + s.bvy * dt
            if s.by + s.bh > boss.floorY then s.by = boss.floorY - s.bh; s.bvy = 0.0 end
            StepSimOpponent(s, boss, map, dt, evasive, fired, candMove)
            StepSimProj(s, map, dt, fired and (candMove == BM.DASH_CHARGE or candMove == BM.METEOR_LEAP), st)
        end

        local hitVal
        if st.hitCount > 0 then
            local extra = (st.hitCount - 1) * 0.3
            hitVal = 3.2 + ((extra < 0.6) and extra or 0.6)
        else
            hitVal = 1.75 / (1.0 + st.minShotDist / 28.0)
        end
        local zoneVal = (st.lanePressure < 1.5) and st.lanePressure or 1.5
        if candMove == BM.SUMMON_MINIONS then zoneVal = zoneVal + 0.70 end
        local risk = st.bossWasHit and 2.1 or 0.0
        if math_abs((s.ox + s.ow * 0.5) - (s.bx + s.bw * 0.5)) < 26.0 and s.oy + s.oh <= s.by + 8.0 and s.ovy >= 0.0 then
            risk = risk + 1.35
        end
        if candMove == BM.DEPTH_CHARGE and (not s.oInWater) and (s.oy + s.oh) < boss.waterLineY - 12.0 then
            hitVal = hitVal * 0.15; zoneVal = zoneVal * 0.20
        end
        return NET.wSoftHit * hitVal + NET.wLaneZone * zoneVal - NET.wBossRisk * risk
    end

    local function EvalCandidate12Snap(snap, boss, target, role, map, candMove, aimX, aimY, lockGrav)
        local teleSec = (boss.arenaPhase >= 3) and (W_TUNED.telegraphSec * 0.80) or W_TUNED.telegraphSec
        local drySwim = (not target.inWater) and ((role.abil & Abil.kSwim) ~= 0)
        local sHab = RunRollout12(snap, boss, map, candMove, aimX, aimY, lockGrav, teleSec, false, false)
        local sEva = RunRollout12(snap, boss, map, candMove, aimX, aimY, lockGrav, teleSec, true, drySwim)
        return 0.55 * sHab + 0.45 * sEva
    end

    local function RunJointCombo12(initSnap, boss, map, move1, aim1X, aim1Y, lg1, move2, tele1Sec, evasive, forceWaterSummon)
        EnsureArenaCache(map)
        local s = CopySnap(_ai.simSnap, initSnap)
        local tele1Dt = tele1Sec / 3.0; if tele1Dt < 0.05 then tele1Dt = 0.05 end
        local midDt = 5.0 * FIXED_DT
        local fired1, fired2 = false, false
        local st = _ai.st
        st.bossWasHit = false; st.hitCount = 0; st.minShotDist = 260.0; st.lanePressure = 0.0; st.bodyHitCd = 0.0
        local minBX, maxBX = boss.arenaLeftX + 48.0, boss.arenaRightX - 48.0
        local maxFall = PhysConst.MAX_FALL_SPEED
        local outAim2X, outAim2Y, outLG2 = aim1X, aim1Y, s.oGrav

        for beat = 0, 11 do
            local dt = (beat < 3) and tele1Dt or midDt
            local curTele = (not fired1) and move1 or move2
            if beat == 3 and not fired1 then
                fired1 = true
                SpawnSimShots(s, boss, move1, aim1X, aim1Y, lg1, forceWaterSummon)
            elseif beat == 7 and not fired2 then
                fired2 = true
                s.bFacing = ((s.ox + s.ow * 0.5) < (s.bx + s.bw * 0.5)) and -1 or 1
                local a2x = s.ox + s.ow * 0.5 + s.ovx * 0.28
                local loX, hiX = boss.arenaLeftX + 18.0, boss.arenaRightX + boss.w - 18.0
                if a2x < loX then a2x = loX elseif a2x > hiX then a2x = hiX end
                local a2y = s.oy + s.oh * 0.5 + s.ovy * 0.14
                local loY, hiY = boss.ceilingY + 8.0, boss.waterLineY + 56.0
                if a2y < loY then a2y = loY elseif a2y > hiY then a2y = hiY end
                outAim2X = a2x; outAim2Y = a2y; outLG2 = s.oGrav
                SpawnSimShots(s, boss, move2, outAim2X, outAim2Y, outLG2, forceWaterSummon)
            end
            if (not fired1) or (beat >= 5 and not fired2) then
                s.bvx = s.bvx * 0.72
            elseif fired2 and move2 == BM.DASH_CHARGE and beat >= 10 then
                s.bvx = s.bvx * 0.45
            end
            local nbvy = s.bvy + PhysConst.GRAV_FALL * dt
            s.bvy = (nbvy < maxFall) and nbvy or maxFall
            local nbx = s.bx + s.bvx * dt
            if nbx < minBX then nbx = minBX elseif nbx > maxBX then nbx = maxBX end
            s.bx = nbx
            s.by = s.by + s.bvy * dt
            if s.by + s.bh > boss.floorY then s.by = boss.floorY - s.bh; s.bvy = 0.0 end
            StepSimOpponent(s, boss, map, dt, evasive, fired1, curTele)
            local bodyMove = (fired1 and (not fired2) and (move1 == BM.DASH_CHARGE or move1 == BM.METEOR_LEAP))
                          or (fired2 and (move2 == BM.DASH_CHARGE or move2 == BM.METEOR_LEAP))
            StepSimProj(s, map, dt, bodyMove, st)
        end

        local hitVal = (st.hitCount >= 2) and 4.35 or ((st.hitCount == 1) and 3.35 or (1.85 / (1.0 + st.minShotDist / 28.0)))
        local zoneVal = (st.lanePressure < 2.0) and st.lanePressure or 2.0
        if move1 == BM.SUMMON_MINIONS or move2 == BM.SUMMON_MINIONS then zoneVal = zoneVal + 0.65 end
        local risk = st.bossWasHit and 2.1 or 0.0
        if math_abs((s.ox + s.ow * 0.5) - (s.bx + s.bw * 0.5)) < 26.0 and s.oy + s.oh <= s.by + 8.0 and s.ovy >= 0.0 then
            risk = risk + 1.35
        end
        if (move1 == BM.DEPTH_CHARGE or move2 == BM.DEPTH_CHARGE) and (not s.oInWater) and (s.oy + s.oh) < boss.waterLineY - 12.0 then
            hitVal = hitVal * 0.35
        end
        return NET.wSoftHit * hitVal + NET.wLaneZone * zoneVal - NET.wBossRisk * risk, outAim2X, outAim2Y, outLG2
    end

    local function EvalCombo12Snap(snap, boss, target, role, map, m1, aim1X, aim1Y, lg1, m2)
        local teleSec = W_TUNED.telegraphSec * 0.80
        local drySwim = (not target.inWater) and ((role.abil & Abil.kSwim) ~= 0)
        local sHab = RunJointCombo12(snap, boss, map, m1, aim1X, aim1Y, lg1, m2, teleSec, false, false)
        local sEva, a2X, a2Y, lg2 = RunJointCombo12(snap, boss, map, m1, aim1X, aim1Y, lg1, m2, teleSec, true, drySwim)
        return 0.50 * sHab + 0.50 * sEva, a2X, a2Y, lg2
    end

    -- 9x7x4 深度可分离卷积 + 16 维 Micro-GRU + 32->24 MLP（复用缓冲区避免 GC）
    local _p0, _p1, _p2, _p3 = {}, {}, {}, {}
    local _patches = { _p0, _p1, _p2, _p3 }
    local _dw1, _dw2, _dw3, _dw4 = {}, {}, {}, {}
    local _dw = { _dw1, _dw2, _dw3, _dw4 }
    local _nnX, _nnCat, _nnNewH, _nnMlpIn, _nnHid, _nnActOut, _nnMovePrior = {}, {}, {}, {}, {}, {}, {}
    local _mkWin = { [0] = 0, [1] = 0, [2] = 0, [3] = 0, [4] = 0, [5] = 0, [6] = 0, [7] = 0 }
    local _inFeat = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 }
    -- 启动时预编译稀疏非零权重索引表（GRU 92.7% 为 0、pwW 62.5% 为 0），数学等价零精度损失
    local _sp = { gruWz = {}, gruWr = {}, gruWgX = {}, gruWgH = {}, pw = {}, mlp = {} }
    do
        local function packSparse(mat, rows, c0, c1, scale)
            local out = {}
            for r = 1, rows do
                local src = mat[r]
                local dst = {}
                local n = 0
                for j = c0, c1 do
                    local v = src[j]
                    if v ~= 0 then
                        n = n + 1; dst[n] = j - c0 + 1
                        n = n + 1; dst[n] = scale and (v * scale) or v
                    end
                end
                out[r] = dst
            end
            return out
        end
        _sp.gruWz  = packSparse(NET.gruWz, 16, 1, 48, nil)
        _sp.gruWr  = packSparse(NET.gruWr, 16, 1, 48, nil)
        _sp.gruWgX = packSparse(NET.gruWg, 16, 1, 32, nil)
        _sp.gruWgH = packSparse(NET.gruWg, 16, 33, 48, nil)
        _sp.pw     = packSparse(NET.pwW,    8, 1,  4, NET.sPw)
        _sp.mlp    = packSparse(NET.mlpW,  24, 1, 32, nil)
    end

    local function ComputeLocalConv(boss, target, map, entities)
        local ac = EnsureArenaCache(map)
        local mapW, mapH = ac.w, ac.h
        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        local tCx, tCy = target.x + target.w * 0.5, target.y + target.h * 0.5
        local cTx = math_floor(((bCx + tCx) * 0.5) * INV_TILE)
        local cTy = math_floor(((bCy + tCy) * 0.5) * INV_TILE)
        if mapW >= 9 then
            if cTx < 4 then cTx = 4 elseif cTx > mapW - 5 then cTx = mapW - 5 end
        end
        if mapH >= 7 then
            if cTy < 3 then cTy = 3 elseif cTy > mapH - 4 then cTy = mapH - 4 end
        end
        local x0, y0 = cTx - 4, cTy - 3

        local p0, p1, p2, p3 = _p0, _p1, _p2, _p3
        local ap0, ap1, ap2 = ac.p0, ac.p1, ac.p2
        local p2NonZero = ac.hasP2
        for gy = 0, 6 do
            local ty = y0 + gy
            local rowOff = gy * 9
            if ty < 0 or ty >= mapH then
                for gx = 0, 8 do
                    local idx = rowOff + gx + 1
                    p0[idx] = 2; p1[idx] = 0; p2[idx] = 0; p3[idx] = 0
                end
            else
                local mRow = ty * mapW + 1
                for gx = 0, 8 do
                    local tx = x0 + gx
                    local idx = rowOff + gx + 1
                    p3[idx] = 0
                    if tx < 0 or tx >= mapW then
                        p0[idx] = 2; p1[idx] = 0; p2[idx] = 0
                    else
                        local midx = mRow + tx
                        p0[idx] = ap0[midx]
                        p1[idx] = ap1[midx]
                        p2[idx] = ap2[midx]
                    end
                end
            end
        end

        local tgx = math_floor(tCx * INV_TILE) - x0
        local tgy = math_floor(tCy * INV_TILE) - y0
        if tgx >= 0 and tgx < 9 and tgy >= 0 and tgy < 7 then p3[tgy * 9 + tgx + 1] = 3 end
        local bgx = math_floor(bCx * INV_TILE) - x0
        local bgy = math_floor(bCy * INV_TILE) - y0
        if bgx >= 0 and bgx < 9 and bgy >= 0 and bgy < 7 then p3[bgy * 9 + bgx + 1] = -3 end

        local threatDx, threatDy, threatLow, hasThreat = 0.0, 0.0, false, false
        local bestThreatDist = 9999.0

        local eActive, eFlags, eKind = entities.active, entities.flags, entities.kind
        local ePosX, ePosY, eVelX, eW, eH = entities.posX, entities.posY, entities.velX, entities.w, entities.h
        local eDense = entities.denseList
        for i = 1, entities.activeCount do
            local id = eDense[i]
            if eActive[id] and (eFlags[id] & EFlag.SQUASHED) == 0 then
                local ex = ePosX[id] + eW[id] * 0.5
                local ey = ePosY[id] + eH[id] * 0.5
                local egx = math_floor(ex * INV_TILE) - x0
                local egy = math_floor(ey * INV_TILE) - y0
                local ek = eKind[id]
                local isThreat = (ek == EntKind.PLAYER_SHOT)

                if ek == EntKind.BOSS_SHOT and (eFlags[id] & EFlag.BOSS_BARRIER) ~= 0 then
                    if egx >= 0 and egx < 9 then
                        local ysRaw = math_floor(ePosY[id] * INV_TILE) - y0
                        local yeRaw = math_floor((ePosY[id] + eH[id]) * INV_TILE) - y0
                        if yeRaw >= 0 and ysRaw <= 6 then
                            local ys = (ysRaw > 0) and ysRaw or 0
                            local ye = (yeRaw < 6) and yeRaw or 6
                            for gy = ys, ye do p2[gy * 9 + egx + 1] = 3 end
                            p2NonZero = true
                        end
                    end
                end
                if egx >= 0 and egx < 9 and egy >= 0 and egy < 7 then
                    local idx = egy * 9 + egx + 1
                    local nv = p3[idx] + (isThreat and 2 or -1)
                    if nv < -4 then nv = -4 elseif nv > 4 then nv = 4 end
                    p3[idx] = nv
                end
                if isThreat then
                    local ddx, ddy = ex - bCx, ey - bCy
                    local adx, ady = math_abs(ddx), math_abs(ddy)
                    if adx < 155.0 and ady < 68.0 and (ddx * eVelX[id] < 24.0) then
                        local d = adx + ady * 0.7
                        if d < bestThreatDist then
                            bestThreatDist = d
                            hasThreat = true
                            threatDx, threatDy = ddx, ddy
                            threatLow = (ey >= bCy - 14.0 and ey <= boss.floorY + 8.0 and math_abs(eVelX[id]) > 25.0)
                        end
                    end
                end
            end
        end

        local patches = _patches
        local dw = _dw
        local sDw = NET.sDw
        for c = 1, 4 do
            local dc = dw[c]
            local kb = NET.dwB[c]
            if c == 3 and (not p2NonZero) and kb <= 0 then
                for k = 1, 35 do dc[k] = 0.0 end
            else
                local kw, pc = NET.dwW[c], patches[c]
                local k1, k2, k3, k4, k5, k6, k7, k8, k9 = kw[1], kw[2], kw[3], kw[4], kw[5], kw[6], kw[7], kw[8], kw[9]
                if k4 == 0 and k5 == 0 and k6 == 0 then
                    for y = 0, 4 do
                        local r0, r2, dyOff = y * 9, (y + 2) * 9, y * 7
                        for x = 0, 6 do
                            local acc = kb + pc[r0 + x + 1] * k1 + pc[r0 + x + 2] * k2 + pc[r0 + x + 3] * k3
                                           + pc[r2 + x + 1] * k7 + pc[r2 + x + 2] * k8 + pc[r2 + x + 3] * k9
                            local v = acc * sDw
                            dc[dyOff + x + 1] = (v > 0.0) and v or 0.0
                        end
                    end
                elseif k2 == 0 and k5 == 0 and k8 == 0 then
                    for y = 0, 4 do
                        local r0, r1, r2, dyOff = y * 9, (y + 1) * 9, (y + 2) * 9, y * 7
                        for x = 0, 6 do
                            local acc = kb + pc[r0 + x + 1] * k1 + pc[r0 + x + 3] * k3
                                           + pc[r1 + x + 1] * k4 + pc[r1 + x + 3] * k6
                                           + pc[r2 + x + 1] * k7 + pc[r2 + x + 3] * k9
                            local v = acc * sDw
                            dc[dyOff + x + 1] = (v > 0.0) and v or 0.0
                        end
                    end
                else
                    for y = 0, 4 do
                        local r0, r1, r2, dyOff = y * 9, (y + 1) * 9, (y + 2) * 9, y * 7
                        for x = 0, 6 do
                            local acc = kb
                                + pc[r0 + x + 1] * k1 + pc[r0 + x + 2] * k2 + pc[r0 + x + 3] * k3
                                + pc[r1 + x + 1] * k4 + pc[r1 + x + 2] * k5 + pc[r1 + x + 3] * k6
                                + pc[r2 + x + 1] * k7 + pc[r2 + x + 2] * k8 + pc[r2 + x + 3] * k9
                            local v = acc * sDw
                            dc[dyOff + x + 1] = (v > 0.0) and v or 0.0
                        end
                    end
                end
            end
        end

        local sPw = NET.sPw
        local spPw = _sp.pw
        for oc = 1, 8 do
            local spRow = spPw[oc]
            local spLen = #spRow
            local b = NET.pwB[oc] * sPw
            local sum = 0.0
            if spLen == 2 then
                local d1, w1 = dw[spRow[1]], spRow[2]
                if oc <= 4 then
                    for idx = 1, 35 do
                        local acc = b + d1[idx] * w1
                        if acc > 0.0 then sum = sum + acc end
                    end
                elseif oc <= 6 then
                    for y = 0, 4 do
                        local dyOff = y * 7
                        for x = 0, 2 do local acc = b + d1[dyOff + x + 1] * w1; if acc > 0.0 then sum = sum - acc end end
                        for x = 4, 6 do local acc = b + d1[dyOff + x + 1] * w1; if acc > 0.0 then sum = sum + acc end end
                    end
                else
                    for idx = 1, 14  do local acc = b + d1[idx] * w1; if acc > 0.0 then sum = sum + acc end end
                    for idx = 22, 35 do local acc = b + d1[idx] * w1; if acc > 0.0 then sum = sum - acc end end
                end
            elseif spLen == 4 then
                local d1, w1, d2, w2 = dw[spRow[1]], spRow[2], dw[spRow[3]], spRow[4]
                if oc <= 4 then
                    for idx = 1, 35 do
                        local acc = b + d1[idx] * w1 + d2[idx] * w2
                        if acc > 0.0 then sum = sum + acc end
                    end
                elseif oc <= 6 then
                    for y = 0, 4 do
                        local dyOff = y * 7
                        for x = 0, 2 do local i = dyOff + x + 1; local acc = b + d1[i] * w1 + d2[i] * w2; if acc > 0.0 then sum = sum - acc end end
                        for x = 4, 6 do local i = dyOff + x + 1; local acc = b + d1[i] * w1 + d2[i] * w2; if acc > 0.0 then sum = sum + acc end end
                    end
                else
                    for idx = 1, 14  do local acc = b + d1[idx] * w1 + d2[idx] * w2; if acc > 0.0 then sum = sum + acc end end
                    for idx = 22, 35 do local acc = b + d1[idx] * w1 + d2[idx] * w2; if acc > 0.0 then sum = sum - acc end end
                end
            else
                for y = 0, 4 do
                    local dyOff = y * 7
                    for x = 0, 6 do
                        local idx = dyOff + x + 1
                        local acc = b
                        for k = 1, spLen, 2 do acc = acc + dw[spRow[k]][idx] * spRow[k + 1] end
                        if acc > 0.0 then
                            if oc <= 4 then sum = sum + acc
                            elseif oc <= 6 then
                                if x >= 4 then sum = sum + acc elseif x <= 2 then sum = sum - acc end
                            else
                                if y <= 1 then sum = sum + acc elseif y >= 3 then sum = sum - acc end
                            end
                        end
                    end
                end
            end
            local norm = (oc <= 4) and (1.0 / 35.0) or ((oc <= 6) and (1.0 / 15.0) or (1.0 / 14.0))
            local sv = sum * norm
            if sv < -1.0 then sv = -1.0 elseif sv > 1.0 then sv = 1.0 end
            boss.convFeat[oc] = sv
        end

        return threatDx, threatDy, threatLow, hasThreat
    end

    local function RunHybridNetworkStep(boss, target, map, entities, updateMemory, computeMoveHead)
        local threatDx, threatDy, threatLow, hasThreat = ComputeLocalConv(boss, target, map, entities)

        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        local tCx, tCy = target.x + target.w * 0.5, target.y + target.h * 0.5
        local midArenaX = (boss.arenaLeftX + boss.arenaRightX + boss.w) * 0.5

        local x = _nnX
        for i = 1, 8 do x[i] = boss.convFeat[i] end
        x[9]  = Util.Clamp((tCx - bCx) / 220.0, -1.0, 1.0)
        x[10] = Util.Clamp((tCy - bCy) / 140.0, -1.0, 1.0)
        x[11] = Util.Clamp(target.vx / 200.0, -1.0, 1.0)
        x[12] = Util.Clamp(target.vy / 350.0, -1.0, 1.0)
        x[13] = Util.Clamp((bCx - midArenaX) / 180.0, -1.0, 1.0)
        x[14] = Util.Clamp(boss.hp / Util.Max(1, boss.maxHp), 0.0, 1.0)
        x[15] = (boss.arenaPhase - 1) * 0.5
        x[16] = target.inWater and 1.0 or 0.0
        x[17] = (target.gravDir < 0) and 1.0 or 0.0
        x[18] = target.hasWeapon and Util.Clamp(1.0 - target.weaponCooldown, 0.0, 1.0) or -1.0
        x[19] = hasThreat and Util.Clamp(threatDx / 150.0, -1.0, 1.0) or 0.0
        x[20] = hasThreat and (threatLow and 1.0 or -1.0) or 0.0
        for c = 0, 3 do x[21 + c] = Util.Clamp(boss.intentScores[c] * 0.35, -1.0, 1.0) end
        for m = 0, 7 do x[25 + m] = Util.Clamp(boss.moveHitEma[m], -1.0, 1.0) end

        if updateMemory then
            local cat = _nnCat
            for i = 1, 32 do cat[i] = x[i] end
            for i = 1, 16 do cat[32 + i] = boss.gruH[i] end
            local newH = _nnNewH
            local sGru = NET.sGru
            local spWz, spWr, spWgX, spWgH = _sp.gruWz, _sp.gruWr, _sp.gruWgX, _sp.gruWgH
            for i = 1, 16 do
                local az = NET.gruBz[i]
                local rz = spWz[i]
                for k = 1, #rz, 2 do az = az + rz[k + 1] * cat[rz[k]] end
                local ar = NET.gruBr[i]
                local rr = spWr[i]
                for k = 1, #rr, 2 do ar = ar + rr[k + 1] * cat[rr[k]] end
                local z = HardSigmoid(az * sGru)
                local r = HardSigmoid(ar * sGru)
                local ag = NET.gruBg[i]
                local rgx = spWgX[i]
                for k = 1, #rgx, 2 do ag = ag + rgx[k + 1] * x[rgx[k]] end
                local rgh = spWgH[i]
                for k = 1, #rgh, 2 do ag = ag + rgh[k + 1] * (r * boss.gruH[rgh[k]]) end
                newH[i] = (1.0 - z) * boss.gruH[i] + z * HardTanh(ag * sGru)
            end
            for i = 1, 16 do boss.gruH[i] = newH[i] end
        end

        local mlpIn = _nnMlpIn
        for i = 1, 16 do mlpIn[i] = boss.gruH[i]; mlpIn[16 + i] = x[8 + i] end
        local hid = _nnHid
        local sMlp = NET.sMlp
        local spMlp = _sp.mlp
        for h = 1, 24 do
            local rm = spMlp[h]
            local a = NET.mlpB[h]
            for k = 1, #rm, 2 do a = a + rm[k + 1] * mlpIn[rm[k]] end
            hid[h] = ReLU(a * sMlp)
        end

        local sPos = NET.sPos
        local p0, p1, p2 = NET.posB[1], NET.posB[2], NET.posB[3]
        local pw1, pw2, pw3 = NET.posW[1], NET.posW[2], NET.posW[3]
        for h = 1, 24 do
            local hh = hid[h]
            p0 = p0 + pw1[h] * hh; p1 = p1 + pw2[h] * hh; p2 = p2 + pw3[h] * hh
        end
        boss.navVelCmd   = HardTanh(p0 * sPos) * ((boss.arenaPhase >= 3) and 98.0 or 82.0)
        boss.navDodgeCmd = HardSigmoid(p1 * sPos)
        boss.navAggroCmd = HardSigmoid(p2 * sPos)

        local movePrior = nil
        if computeMoveHead then
            movePrior = _nnMovePrior
            local sAct = NET.sAct
            local actOut = _nnActOut
            for o = 1, 10 do
                local aw = NET.actW[o]
                local a = NET.actB[o]
                for h = 1, 24 do a = a + aw[h] * hid[h] end
                actOut[o] = a * sAct
            end
            for m = 0, 7 do movePrior[m] = actOut[m + 1] end
            boss.aimLeadScale = Util.Clamp(1.0 + HardTanh(actOut[9]) * 0.45, 0.55, 1.45)
            boss.aimOffsetY   = HardTanh(actOut[10]) * 18.0
        end

        return movePrior, threatDx, threatDy, threatLow, hasThreat
    end

    local function GetComboFollowUps(move1, inWater, flipRole, activeMinions)
        if inWater then
            local a = (move1 == BM.DEPTH_CHARGE) and BM.ARENA_LOCKDOWN or BM.DEPTH_CHARGE
            local b = (move1 == BM.ANTI_AIR_ARC) and BM.SUMMON_MINIONS or BM.ANTI_AIR_ARC
            if b == BM.SUMMON_MINIONS and activeMinions >= 3 then b = BM.ARENA_LOCKDOWN end
            return a, b
        end
        if flipRole then
            if move1 == BM.CEILING_BEAM   then return BM.ANTI_AIR_ARC, BM.DASH_CHARGE end
            if move1 == BM.SHOCKWAVE      then return BM.ANTI_AIR_ARC, BM.CEILING_BEAM end
            if move1 == BM.ARENA_LOCKDOWN then return BM.ANTI_AIR_ARC, BM.SHOCKWAVE end
            if move1 == BM.ANTI_AIR_ARC   then return BM.CEILING_BEAM, BM.ARENA_LOCKDOWN end
            if move1 == BM.METEOR_LEAP    then return BM.ANTI_AIR_ARC, BM.ARENA_LOCKDOWN end
            return BM.ANTI_AIR_ARC, BM.CEILING_BEAM
        end
        if move1 == BM.ARENA_LOCKDOWN then return BM.SHOCKWAVE, BM.ANTI_AIR_ARC end
        if move1 == BM.CEILING_BEAM   then return BM.DASH_CHARGE, BM.SHOCKWAVE end
        if move1 == BM.SHOCKWAVE      then return BM.ANTI_AIR_ARC, BM.METEOR_LEAP end
        if move1 == BM.DASH_CHARGE    then return BM.SHOCKWAVE, BM.ANTI_AIR_ARC end
        if move1 == BM.METEOR_LEAP    then return BM.SHOCKWAVE, BM.ARENA_LOCKDOWN end
        if move1 == BM.ANTI_AIR_ARC   then return BM.DASH_CHARGE, BM.ARENA_LOCKDOWN end
        return BM.ANTI_AIR_ARC, BM.SHOCKWAVE
    end

    local function ApplyArenaPhase(boss, map, ev)
        if (not boss.active) or boss.defeated or (not map.isBossArena) then return end
        local midX = Util.FastFloor(map.width / 2)
        local fRow, wRow = boss.floorRow, boss.waterRow

        if boss.arenaPhase < 2 and boss.hp <= Util.FastFloor((boss.maxHp * 2) / 3) then
            boss.arenaPhase = 2
            ev.didShiftPhase2 = true
            for dx = -4, -3 do map:SetBaseTile(midX + dx, fRow, Tile.ONEWAY) end
            for dx = 3, 4 do map:SetBaseTile(midX + dx, fRow, Tile.ONEWAY) end
            map:SetBaseTile(midX - 5, fRow - 3, Tile.ONEWAY)
            map:SetBaseTile(midX - 4, fRow - 3, Tile.ONEWAY)
            map:SetBaseTile(midX + 4, fRow - 3, Tile.ONEWAY)
            map:SetBaseTile(midX + 5, fRow - 3, Tile.ONEWAY)
            if wRow < map.height - 1 then
                for x = 3, midX - 1 do
                    if map:GetBase(x, wRow) == Tile.WATER then map:SetBaseTile(x, wRow, Tile.CURRENT_L) end
                end
                for x = midX, map.width - 4 do
                    if map:GetBase(x, wRow) == Tile.WATER then map:SetBaseTile(x, wRow, Tile.CURRENT_R) end
                end
            end
        end

        if boss.arenaPhase < 3 and boss.hp <= Util.FastFloor(boss.maxHp / 3) then
            boss.arenaPhase = 3
            ev.didShiftPhase3 = true
            for dx = -6, -4 do map:SetBaseTile(midX + dx, 4, Tile.SPIKE_UP) end
            for dx = 4, 6 do map:SetBaseTile(midX + dx, 4, Tile.SPIKE_UP) end
            if fRow > 5 then
                map:SetBaseTile(midX - 1, fRow - 5, Tile.SPIKE_DOWN)
                map:SetBaseTile(midX,     fRow - 5, Tile.SPIKE_DOWN)
            elseif fRow > 4 then
                map:SetBaseTile(midX - 1, fRow - 4, Tile.SPIKE_DOWN)
                map:SetBaseTile(midX,     fRow - 4, Tile.SPIKE_DOWN)
            end
        end
    end

    function Boss:ApplyArenaPhaseNow(map)
        local ev = _ai.phaseEv
        ev.didShiftPhase2 = false
        ev.didShiftPhase3 = false
        ApplyArenaPhase(self, map, ev)
        return ev
    end

    local function DiscretizeAction(player, input)
        if input:IsPressed(ACT.FLIP) then return PA.FLIP end
        if input:IsPressed(ACT.SHOOT) and player.hasWeapon then return PA.SHOOT end
        if input:IsPressed(ACT.JUMP) then return PA.JUMP end
        if player.inWater then return PA.DIVE end
        if input:IsHeld(ACT.RUN) and (input:IsHeld(ACT.LEFT) or input:IsHeld(ACT.RIGHT)) then return PA.SPRINT end
        if input:IsHeld(ACT.LEFT) then return PA.LEFT end
        if input:IsHeld(ACT.RIGHT) then return PA.RIGHT end
        return PA.STOP
    end

    local function UpdateMarkov(boss, act)
        boss.recentActs[boss.recentHead] = act
        boss.recentHead = (boss.recentHead + 1) % 10
        boss.sampleDiv = boss.sampleDiv + 1
        if act ~= boss.prevAct or boss.sampleDiv >= 6 then
            boss.sampleDiv = 0
            if boss.trans[boss.prevAct][act] < 60000 then
                boss.trans[boss.prevAct][act] = boss.trans[boss.prevAct][act] + 1
            end
            boss.prevAct = act
        end

        local rowSum = 0
        for k = 0, PA.COUNT - 1 do rowSum = rowSum + boss.trans[act][k] + 1 end
        local win = _mkWin
        for k = 0, 7 do win[k] = 0 end
        for i = 0, 9 do local a = boss.recentActs[i]; win[a] = win[a] + 1 end

        local bestK, bestP = PA.STOP, -1.0
        for k = 0, PA.COUNT - 1 do
            local score = 0.72 * ((boss.trans[act][k] + 1) / rowSum) + 0.28 * ((win[k] + 1) / 18.0)
            if score > bestP then bestP = score; bestK = k end
        end
        boss.predNextAct = bestK
        boss.predNextProb = bestP
    end

    local function ClassifyIntent(boss, player, map, dt)
        local pCx, pCy = player.x + player.w * 0.5, player.y + player.h * 0.5
        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        local dx, dy = pCx - bCx, pCy - bCy
        local dist = math_sqrt(dx * dx + dy * dy)
        local dDistDt = (dt > 0.0001) and ((dist - boss.prevDistToPlayer) / dt) or 0.0
        boss.prevDistToPlayer = dist

        local f0 = Util.Clamp(dDistDt / 180.0, -1.0, 1.0)
        local f1 = Util.Clamp((player.vy * player.gravDir) / 360.0, -1.0, 1.0)
        local f2 = (pCx < boss.arenaLeftX + 24.0 or pCx > boss.arenaRightX + boss.w - 24.0) and 1.0 or 0.0
        local frontTx = math_floor((pCx + player.facing * 14.0) * INV_TILE)
        local supportProbeY = (player.gravDir > 0) and (player.y + player.h + 4.0) or (player.y - 4.0)
        local belowTy = math_floor(supportProbeY * INV_TILE)
        local edgeAhead = player.onGround and (not map:IsSolidFor(frontTx, belowTy, 0, player.gravDir)) and (not map:IsOneWay(frontTx, belowTy))
        local f3 = (edgeAhead or math_abs(pCy - boss.waterLineY) < 20.0) and 1.0 or 0.0
        local f4 = player.inWater and 1.0 or 0.0
        local behind = (dx * boss.facing < -4.0)
        local overhead = (player.gravDir < 0) or (pCy < bCy - 48.0 and math_abs(dx) < 60.0)
        local f5 = (behind or overhead) and 1.0 or 0.0

        local feat = _inFeat
        feat[1] = f0; feat[2] = f1; feat[3] = f2; feat[4] = f3; feat[5] = f4; feat[6] = f5
        local bestC, bestS = 0, -1e9
        for c = 0, 3 do
            local s = kIntentBias[c]
            local kw = kIntentWeights[c]
            for j = 1, 6 do s = s + kw[j] * feat[j] end
            if c == Intent.PREPARE_JUMP and boss.predNextAct == PA.JUMP then s = s + 0.45 end
            if c == Intent.FLANK and (boss.predNextAct == PA.FLIP or boss.predNextAct == PA.DIVE) then s = s + 0.45 end
            boss.intentScores[c] = s
            if s > bestS then bestS = s; bestC = c end
        end
        boss.intent = bestC
    end

    local function PredictPos3Role(boss, player, role, leadSec)
        local x, y = player.x + player.w * 0.5, player.y + player.h * 0.5
        local vx, vy = player.vx, player.vy
        if player.inWater or ((role.abil & Abil.kSwim) ~= 0 and boss.predNextAct == PA.DIVE) then
            local ticks = Util.Clamp(Util.FastFloor(leadSec * 60.0), 1, 36)
            local simY, simVy = y, vy
            local gravW = PhysConst.GRAV_FALL * role.gravScale
            for _ = 1, ticks do
                simVy = (simVy + gravW * FIXED_DT) * PhysConst.WATER_DRAG_TICK
                simY = simY + simVy * FIXED_DT
                if simY < boss.waterLineY then simY = boss.waterLineY - 8.0; break end
            end
            return Util.Clamp(x + vx * leadSec * 0.90, boss.arenaLeftX, boss.arenaRightX + boss.w),
                   Util.Clamp(simY, boss.ceilingY, boss.waterLineY + 64.0)
        end
        local predG = player.gravDir
        if (role.abil & Abil.kFlipGrav) ~= 0 and boss.predNextAct == PA.FLIP and boss.predNextProb > 0.25 then
            predG = -player.gravDir; vy = 0.0
        end
        if predG < 0 then
            return Util.Clamp(x + vx * leadSec, boss.arenaLeftX, boss.arenaRightX + boss.w),
                   Util.Clamp(y + vy * leadSec - 0.5 * PhysConst.GRAV_FALL * leadSec * leadSec, boss.ceilingY + 8.0, boss.floorY)
        end
        if player.onGround and boss.predNextAct == PA.JUMP and boss.predNextProb > 0.26 then
            vy = -role.jumpSpeed * 0.85
        end
        local g = (vy < 0.0) and PhysConst.GRAV_RISE or PhysConst.GRAV_FALL
        return Util.Clamp(x + vx * leadSec, boss.arenaLeftX, boss.arenaRightX + boss.w),
               Util.Clamp(y + vy * leadSec + 0.5 * g * leadSec * leadSec, boss.ceilingY + 8.0, boss.floorY)
    end

    function Boss:StepAI(player, playerInput, role, map, entities, rng, dt)
        -- 保持首领出招静音，仅保留阶段切换事件（复用事件表避免每帧分配）
        local ev = _ai.stepEv
        ev.didShiftPhase2 = false
        ev.didShiftPhase3 = false
        if (not self.active) or self.defeated then return ev end

        ApplyArenaPhase(self, map, ev)

        self.prevX = self.x; self.prevY = self.y
        self.tailPhase = (self.tailPhase + ((self.arenaPhase >= 3) and 5 or 3)) & 0xFFFF
        if self.hurtTimer > 0.0 then self.hurtTimer = Util.Max(0.0, self.hurtTimer - dt) end
        if self.invulnTimer > 0.0 then self.invulnTimer = Util.Max(0.0, self.invulnTimer - dt) end
        if self.dodgeCooldown > 0.0 then self.dodgeCooldown = Util.Max(0.0, self.dodgeCooldown - dt) end
        if self.moveEvalTimer > 0.0 then
            self.moveEvalTimer = Util.Max(0.0, self.moveEvalTimer - dt)
            if self.lastScoredMove < BM.COUNT then
                self.moveHitEma[self.lastScoredMove] = self.moveHitEma[self.lastScoredMove] * 0.996
            end
        end

        UpdateMarkov(self, DiscretizeAction(player, playerInput))
        ClassifyIntent(self, player, map, dt)

        local keepCommittedAim = (self.phase == BPhase.TELEGRAPH)
                              or (self.phase == BPhase.EXECUTE and (not self.moveFired))
        if self.aimMirrorFlip and (role.abil & Abil.kFlipGrav) ~= 0 and keepCommittedAim then
            if player.gravDir ~= self.activeLockdownGrav then
                local mx, my = ComputeMirroredFlipTarget(self, player, 0.32 * self.aimLeadScale)
                self.predTargetX, self.predTargetY = mx, my
            else
                self.predTargetX, self.predTargetY = PredictPos3Role(self, player, role, 0.28 * self.aimLeadScale)
            end
        elseif keepCommittedAim and self.comboStep > 0 then
            -- 连招第2招短预警及出招拍保留 Rollout 算出的预瞄点 queuedComboAim
        else
            local px, py = PredictPos3Role(self, player, role, 0.36 * self.aimLeadScale)
            self.predTargetX = px
            self.predTargetY = Util.Clamp(py + self.aimOffsetY, self.ceilingY + 6.0, self.waterLineY + 60.0)
        end

        local pCx, pCy = player.x + player.w * 0.5, player.y + player.h * 0.5
        local bCx, bCy = self.x + self.w * 0.5, self.y + self.h * 0.5

        local threatDx, threatDy, threatLow, hasThreat = 0.0, 0.0, false, false
        local shotImminent = player.hasWeapon and (player.weaponCooldown <= 0.15)
                         and (not player.inWater) and math_abs(pCy - bCy) < 42.0 and math_abs(pCx - bCx) < 190.0

        self.nnTickDiv = self.nnTickDiv + 1
        if self.nnTickDiv >= 4 or self.convMapVer ~= map.visualVersion then
            self.nnTickDiv = 0
            self.convMapVer = map.visualVersion
            _, threatDx, threatDy, threatLow, hasThreat = RunHybridNetworkStep(self, player, map, entities, true, false)
        elseif self.phase == BPhase.IDLE and self.dodgeCooldown <= 0.0 then
            for i = 1, entities.activeCount do
                local id = entities.denseList[i]
                if entities.active[id] and entities.kind[id] == EntKind.PLAYER_SHOT then
                    local ex = entities.posX[id] + entities.w[id] * 0.5
                    local ey = entities.posY[id] + entities.h[id] * 0.5
                    local ddx = ex - bCx
                    if math_abs(ddx) < 106.0 and ddx * entities.velX[id] < 12.0 and ey >= bCy - 14.0 and ey <= self.floorY + 6.0 and math_abs(entities.velX[id]) > 25.0 then
                        _, threatDx, threatDy, threatLow, hasThreat = RunHybridNetworkStep(self, player, map, entities, false, false)
                        break
                    end
                end
            end
        end

        local nvyB = self.vy + PhysConst.GRAV_FALL * dt
        self.vy = (nvyB < PhysConst.MAX_FALL_SPEED) and nvyB or PhysConst.MAX_FALL_SPEED
        self.x = self.x + self.vx * dt
        self.y = self.y + self.vy * dt
        local bossOnFloor = false
        if self.y + self.h >= self.floorY then
            self.y = self.floorY - self.h; self.vy = 0.0; bossOnFloor = true
        end
        local minBossX, maxBossX = self.arenaLeftX + 48.0, self.arenaRightX - 48.0
        if self.x < minBossX then self.x = minBossX; self.vx = 0.0
        elseif self.x > maxBossX then self.x = maxBossX; self.vx = 0.0 end

        self.phaseTimer = self.phaseTimer - dt

        if self.phase == BPhase.IDLE then
            self.facing = (pCx < bCx) and -1 or 1
            local targetVx = self.navVelCmd
            if math_abs(pCx - bCx) < 34.0 and (player.y + player.h) < self.y + 4.0 then
                targetVx = (pCx >= bCx) and -96.0 or 96.0
            end
            self.vx = self.vx * 0.72 + targetVx * 0.28

            local reactDodge = hasThreat and threatLow and math_abs(threatDx) < 104.0 and self.navDodgeCmd >= NET.wDodgeThresh
            local preDodge   = shotImminent and self.navDodgeCmd >= (NET.wDodgeThresh * 0.85)
            if bossOnFloor and self.dodgeCooldown <= 0.0 and (reactDodge or preDodge) then
                self.vy = -274.0
                self.dodgeCooldown = 0.72
            end

            if self.phaseTimer <= 0.0 then
                local activeMinions = CountArenaMinions(entities)
                local avgUse = (self.totalMovesUsed > 0) and (self.totalMovesUsed / BM.COUNT) or 0.0
                self.comboStep = 0
                self.queuedComboMove = BM.COUNT
                self.activeLockdownGrav = player.gravDir
                self.queuedLockdownGrav = player.gravDir
                self.aimMirrorFlip = false

                local netPrior = RunHybridNetworkStep(self, player, map, entities, false, true)
                local baseAimX, baseAimY = PredictPos3Role(self, player, role, 0.36 * self.aimLeadScale)
                baseAimY = Util.Clamp(baseAimY + self.aimOffsetY, self.ceilingY + 6.0, self.waterLineY + 60.0)
                local mirrorAimX, mirrorAimY, mirrorGrav = ComputeMirroredFlipTarget(self, player, 0.40 * self.aimLeadScale)

                local preScores = _ai.preScores
                for m = 0, BM.COUNT - 1 do
                    local s = W_TUNED.baseScore[m] * 0.45 + NET.wNetPrior * netPrior[m] + self.moveHitEma[m] * 0.70
                    if player.hasWeapon and player.weaponCooldown <= 0.15 and (not player.inWater) and m == BM.METEOR_LEAP then
                        s = s + 1.45
                    end
                    if (role.abil & Abil.kFlipGrav) ~= 0 then
                        if m == BM.ANTI_AIR_ARC then s = s + ((self.arenaPhase >= 2) and 1.85 or 1.15) end
                        if m == BM.CEILING_BEAM then s = s + ((player.gravDir < 0 or self.predNextAct == PA.FLIP) and 1.65 or 0.55) end
                        if m == BM.ARENA_LOCKDOWN then s = s + 1.05 end
                    end
                    if player.inWater or ((role.abil & Abil.kSwim) ~= 0 and self.predNextAct == PA.DIVE) then
                        if m == BM.DEPTH_CHARGE then s = s + 1.55 end
                        if m == BM.ANTI_AIR_ARC then s = s + 0.85 end
                    end
                    if m == BM.SUMMON_MINIONS and activeMinions >= 3 then s = s - 4.5 end
                    if m == BM.DEPTH_CHARGE and (not player.inWater) and (player.y + player.h) < self.waterLineY - 12.0 then
                        s = s - 2.8
                    end
                    if m == self.lastMove then s = s - W_TUNED.repeatPenalty
                    elseif m == self.prevMove2 then s = s - 1.35 end
                    s = s - (self.moveUsage[m] - avgUse) * W_TUNED.entropyReg
                    s = s + rng:NextFloat01() * W_TUNED.jitterAmp
                    preScores[m] = s
                end

                local topCands = _ai.topCands
                for k = 1, 4 do
                    local bi, bs = -1, -1e9
                    for m = 0, BM.COUNT - 1 do
                        local used = false
                        for p = 1, k - 1 do if topCands[p] == m then used = true end end
                        if (not used) and preScores[m] > bs then bs = preScores[m]; bi = m end
                    end
                    topCands[k] = (bi >= 0) and bi or (k - 1)
                end

                local bestFinal = -1e9
                local bestM = topCands[1]
                local bestAimX, bestAimY = baseAimX, baseAimY
                local bestLockGrav = player.gravDir
                local bestMirror = false
                local bestCombo2 = BM.COUNT
                local bestComboAim2X, bestComboAim2Y = baseAimX, baseAimY
                local bestComboLG2 = player.gravDir
                local decisionSnap = FillInitialSimSnap(_ai.initSnap, self, player, role, entities)

                if self.arenaPhase >= 2 then
                    local fUps = _ai.fUps
                    for k = 1, 4 do
                        local m1 = topCands[k]
                        local a1X, a1Y, lg1, mir1 = baseAimX, baseAimY, player.gravDir, false
                        if (role.abil & Abil.kFlipGrav) ~= 0 and (m1 == BM.ANTI_AIR_ARC or m1 == BM.CEILING_BEAM or m1 == BM.ARENA_LOCKDOWN) then
                            local sDir = EvalCandidate12Snap(decisionSnap, self, player, role, map, m1, baseAimX, baseAimY, player.gravDir)
                            local sMir = EvalCandidate12Snap(decisionSnap, self, player, role, map, m1, mirrorAimX, mirrorAimY, mirrorGrav)
                            if sMir > sDir then a1X, a1Y, lg1, mir1 = mirrorAimX, mirrorAimY, mirrorGrav, true end
                        end
                        fUps[1], fUps[2] = GetComboFollowUps(m1, player.inWater, (role.abil & Abil.kFlipGrav) ~= 0, activeMinions)
                        for j = 1, 2 do
                            local m2 = fUps[j]
                            if m2 ~= m1 then
                                local cScore, a2X, a2Y, lg2 = EvalCombo12Snap(decisionSnap, self, player, role, map, m1, a1X, a1Y, lg1, m2)
                                local total = preScores[m1] + 0.35 * preScores[m2] + NET.wRollout * cScore
                                if total > bestFinal then
                                    bestFinal = total; bestM = m1; bestAimX = a1X; bestAimY = a1Y
                                    bestLockGrav = lg1; bestMirror = mir1
                                    bestCombo2 = m2; bestComboAim2X = a2X; bestComboAim2Y = a2Y; bestComboLG2 = lg2
                                end
                            end
                        end
                    end
                else
                    for k = 1, 4 do
                        local m = topCands[k]
                        local rScore = EvalCandidate12Snap(decisionSnap, self, player, role, map, m, baseAimX, baseAimY, player.gravDir)
                        local total = preScores[m] + NET.wRollout * rScore
                        if total > bestFinal then
                            bestFinal = total; bestM = m; bestAimX = baseAimX; bestAimY = baseAimY
                            bestLockGrav = player.gravDir; bestMirror = false
                        end
                        if (role.abil & Abil.kFlipGrav) ~= 0 and (m == BM.ANTI_AIR_ARC or m == BM.CEILING_BEAM or m == BM.ARENA_LOCKDOWN) then
                            local rMir = EvalCandidate12Snap(decisionSnap, self, player, role, map, m, mirrorAimX, mirrorAimY, mirrorGrav)
                            local totalMir = preScores[m] + NET.wRollout * rMir
                            if totalMir > bestFinal then
                                bestFinal = totalMir; bestM = m; bestAimX = mirrorAimX; bestAimY = mirrorAimY
                                bestLockGrav = mirrorGrav; bestMirror = true
                            end
                        elseif k == 1 and (m == BM.ANTI_AIR_ARC or m == BM.CEILING_BEAM or m == BM.METEOR_LEAP) then
                            local altX, altY = PredictPos3Role(self, player, role, 0.52)
                            local rAlt = EvalCandidate12Snap(decisionSnap, self, player, role, map, m, altX, altY, player.gravDir)
                            local totalAlt = preScores[m] + NET.wRollout * rAlt
                            if totalAlt > bestFinal then
                                bestFinal = totalAlt; bestM = m; bestAimX = altX; bestAimY = altY
                                bestLockGrav = player.gravDir; bestMirror = false; self.aimLeadScale = 1.44
                            end
                        end
                    end
                end

                self.predTargetX = bestAimX; self.predTargetY = bestAimY
                self.activeLockdownGrav = bestLockGrav
                self.aimMirrorFlip = bestMirror
                self.queuedComboMove = bestCombo2
                self.queuedComboAimX = bestComboAim2X; self.queuedComboAimY = bestComboAim2Y
                self.queuedLockdownGrav = bestComboLG2
                self.lastRolloutScore = bestFinal

                self.prevMove2 = self.lastMove
                self.currentMove = bestM
                self.lastMove = bestM
                self.lastScoredMove = bestM
                self.moveEvalTimer = 1.35
                self.moveUsage[bestM] = self.moveUsage[bestM] + 1
                self.totalMovesUsed = self.totalMovesUsed + 1

                self.phase = BPhase.TELEGRAPH
                self.phaseTimer = W_TUNED.telegraphSec * ((self.arenaPhase >= 3) and 0.80 or 1.0)
                self.moveFired = false
                self.vx = 0.0
            end

        elseif self.phase == BPhase.TELEGRAPH then
            self.facing = (pCx < bCx) and -1 or 1
            self.vx = self.vx * 0.8
            if self.phaseTimer <= 0.0 then
                self.phase = BPhase.EXECUTE
                self.moveFired = false
                self.phaseTimer = (self.currentMove == BM.DASH_CHARGE or self.currentMove == BM.METEOR_LEAP) and 0.56 or 0.32
            end

        elseif self.phase == BPhase.EXECUTE then
            if not self.moveFired then
                self.moveFired = true
                local arenaMinX = self.arenaLeftX + 16.0
                local arenaMaxX = self.arenaRightX + self.w - 16.0
                local m = self.currentMove

                if m == BM.SHOCKWAVE then
                    entities:Spawn(EntKind.BOSS_SHOT, bCx - 16.0, self.floorY - 12.0, 12.0, 12.0, -162.0, 0.0, EFlag.BOSS_WAVE)
                    entities:Spawn(EntKind.BOSS_SHOT, bCx + 4.0,  self.floorY - 12.0, 12.0, 12.0,  162.0, 0.0, EFlag.BOSS_WAVE)
                elseif m == BM.ANTI_AIR_ARC then
                    local tx, ty = self.predTargetX - bCx, self.predTargetY - (bCy - 6.0)
                    local len = math_sqrt(tx * tx + ty * ty)
                    if len < 1.0 then len = 1.0 end
                    local ux, uy = tx / len, ty / len
                    local spd = (self.arenaPhase >= 3) and 182.0 or 166.0
                    local flg = (player.inWater or self.predTargetY >= self.waterLineY - 4.0) and EFlag.BOSS_DEPTH or 0
                    entities:Spawn(EntKind.BOSS_SHOT, bCx - 5.0, bCy - 10.0, 10.0, 10.0, ux * spd, uy * spd, flg)
                    if self.arenaPhase >= 2 then
                        entities:Spawn(EntKind.BOSS_SHOT, bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg - uy * kSin16Deg) * spd, (ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
                        entities:Spawn(EntKind.BOSS_SHOT, bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg + uy * kSin16Deg) * spd, (-ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
                    end
                elseif m == BM.DEPTH_CHARGE then
                    local targetX = Util.Clamp(self.predTargetX, arenaMinX + 20.0, arenaMaxX - 20.0)
                    local spawnY = self.waterLineY + 4.0
                    local vxHome = Util.Clamp((pCx - targetX) * 0.65, -42.0, 42.0)
                    entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(targetX - 24.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome - 24.0, 16.0, EFlag.BOSS_DEPTH)
                    entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(targetX + 16.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome + 24.0, 16.0, EFlag.BOSS_DEPTH)
                    local sweepX  = (pCx > (arenaMinX + arenaMaxX) * 0.5) and (arenaMinX + 8.0) or (arenaMaxX - 18.0)
                    local sweepVx = (pCx > (arenaMinX + arenaMaxX) * 0.5) and 118.0 or -118.0
                    entities:Spawn(EntKind.BOSS_SHOT, sweepX, self.waterLineY + 26.0, 12.0, 10.0, sweepVx, -12.0, EFlag.BOSS_DEPTH)
                elseif m == BM.CEILING_BEAM then
                    local leadSpan = (self.arenaPhase >= 2) and 32.0 or 24.0
                    local lead = (player.vx >= 0.0) and leadSpan or -leadSpan
                    entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(self.predTargetX - 5.0, arenaMinX, arenaMaxX - 12.0), self.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
                    entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(self.predTargetX + lead - 5.0, arenaMinX, arenaMaxX - 12.0), self.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
                    if self.arenaPhase >= 3 then
                        entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(self.predTargetX - lead - 5.0, arenaMinX, arenaMaxX - 12.0), self.ceilingY + 2.0, 10.0, 12.0, 0.0, 192.0, EFlag.BOSS_BEAM)
                    end
                elseif m == BM.DASH_CHARGE then
                    self.vx = self.facing * ((self.arenaPhase >= 3) and 204.0 or 184.0)
                elseif m == BM.METEOR_LEAP then
                    self.vx = Util.Clamp((self.predTargetX - bCx) * 1.45, -180.0, 180.0)
                    self.vy = -345.0
                elseif m == BM.SUMMON_MINIONS then
                    if CountArenaMinions(entities) < 3 then
                        if player.inWater or ((role.abil & Abil.kSwim) ~= 0 and rng:NextInt(2) == 0) then
                            local sx = Util.Clamp(self.predTargetX + ((pCx > bCx) and -42.0 or 42.0), arenaMinX + 16.0, arenaMaxX - 24.0)
                            entities:Spawn(EntKind.SWIMMER, sx, self.waterLineY + 18.0, 14.0, 12.0, (pCx >= sx) and 54.0 or -54.0, 0.0)
                        else
                            local sx = Util.Clamp(bCx + self.facing * 28.0, minBossX + 8.0, maxBossX - 8.0)
                            entities:Spawn(EntKind.WALKER, sx, self.floorY - 16.0, 14.0, 14.0, self.facing * 58.0, 0.0)
                        end
                    end
                elseif m == BM.ARENA_LOCKDOWN then
                    local flankDir = (pCx >= bCx) and 1.0 or -1.0
                    local bx = Util.Clamp(self.predTargetX + flankDir * 22.0 - 7.0, arenaMinX + 24.0, arenaMaxX - 32.0)
                    if player.inWater then
                        entities:Spawn(EntKind.BOSS_SHOT, bx, self.waterLineY + 2.0, 14.0, 58.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
                    elseif self.activeLockdownGrav < 0 then
                        entities:Spawn(EntKind.BOSS_SHOT, bx, self.ceilingY, 14.0, 68.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
                    else
                        entities:Spawn(EntKind.BOSS_SHOT, bx, self.floorY - 64.0, 14.0, 64.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
                    end
                end
            end

            if self.phaseTimer <= 0.0 then
                local doCombo = false
                if self.comboStep == 0 then
                    if self.arenaPhase >= 3 then doCombo = true
                    elseif self.arenaPhase == 2 then doCombo = (self.navAggroCmd >= 0.44) end
                end
                if doCombo then
                    local nextM = self.queuedComboMove
                    local nextAimX, nextAimY = self.queuedComboAimX, self.queuedComboAimY
                    local nextLG = self.queuedLockdownGrav
                    local lx, ly = PredictPos3Role(self, player, role, 0.26 * self.aimLeadScale)
                    ly = Util.Clamp(ly + self.aimOffsetY * 0.65, self.ceilingY + 6.0, self.waterLineY + 60.0)
                    if nextM >= BM.COUNT or nextM == self.currentMove then
                        local f1, f2 = GetComboFollowUps(self.currentMove, player.inWater, (role.abil & Abil.kFlipGrav) ~= 0, CountArenaMinions(entities))
                        local comboSnap = FillInitialSimSnap(_ai.initSnap, self, player, role, entities)
                        local s1 = EvalCandidate12Snap(comboSnap, self, player, role, map, f1, lx, ly, player.gravDir)
                        local s2 = EvalCandidate12Snap(comboSnap, self, player, role, map, f2, lx, ly, player.gravDir)
                        nextM = (s2 > s1) and f2 or f1
                        nextAimX, nextAimY, nextLG = lx, ly, player.gravDir
                    elseif not self.aimMirrorFlip then
                        nextAimX = lx * 0.65 + nextAimX * 0.35
                        nextAimY = ly * 0.65 + nextAimY * 0.35
                        nextLG   = player.gravDir
                    end
                    self.comboStep = 1
                    self.prevMove2 = self.lastMove
                    self.currentMove = nextM
                    self.lastMove = nextM
                    self.lastScoredMove = nextM
                    self.moveEvalTimer = 1.35
                    self.predTargetX = nextAimX; self.predTargetY = nextAimY
                    self.activeLockdownGrav = nextLG
                    self.aimMirrorFlip = false
                    self.moveUsage[nextM] = self.moveUsage[nextM] + 1
                    self.totalMovesUsed = self.totalMovesUsed + 1

                    self.phase = BPhase.TELEGRAPH
                    self.phaseTimer = kComboShortTelegraphSec
                    self.moveFired = false
                    self.vx = self.vx * 0.25
                else
                    self.comboStep = 0
                    self.queuedComboMove = BM.COUNT
                    self.aimMirrorFlip = false
                    self.phase = BPhase.RECOVER
                    self.vx = self.vx * 0.25
                    local pm = (self.arenaPhase >= 3) and 0.80 or ((self.arenaPhase == 2) and 0.90 or 1.0)
                    self.phaseTimer = W_TUNED.recoverBaseSec * pm
                end
            end

        elseif self.phase == BPhase.RECOVER then
            self.vx = self.vx * 0.85
            if self.phaseTimer <= 0.0 then
                self.phase = BPhase.IDLE
                local pm = (self.arenaPhase >= 3) and 0.80 or ((self.arenaPhase == 2) and 0.88 or 1.0)
                self.phaseTimer = W_TUNED.idleBaseSec * pm
            end
        end

        return ev
    end

    M.Boss = Boss
end
