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
    local FIXED_DT  = M.CONFIG.FIXED_DT
    local math_sqrt = math.sqrt
    local math_log  = math.log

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

    -- 离线标定 int8 权重（与 src/boss/boss_net_weights_data.hpp 同步）
    local NET = {
        sDw = 0.0156250, sPw = 0.0156250, sGru = 0.0156250, sMlp = 0.0156250, sPos = 0.0156250, sAct = 0.0156250,
        wNetPrior = 0.9925, wRollout = 1.4338, wSoftHit = 1.2852, wLaneZone = 0.6873, wBossRisk = 1.1156, wDodgeThresh = 0.3980,
        dwW = {
            {   3,  10,   5,   9,  17,   7,   6,   9,   3 },
            {   4,   7,   4,   8,  19,   7,   4,   7,   3 },
            {  -7, -14,  -6,   1,  -1,   0,   7,  14,   8 },
            {  -7,   1,   7, -13,   0,  14,  -8,   0,   8 },
        },
        dwB = { -2, 0, 0, 0 },
        pwW = {
            {  50, -1,  0, -2 }, { -1, 48,  0,  2 }, {  1,  1, 48, -1 }, {  0, -1, -2, 48 },
            { -16, -1,  2, 56 }, {  2, 48, -2, 21 }, {  2,  0, 52, 28 }, { 42, -1, 25,  2 },
        },
        pwB = { -1, -1, 1, -2, -1, 2, -1, 2 },
        gruWz = {
            { -1,  1, -2,  1,  0, -1,  0,  1,  2,  2,  1,  0,  1,  0,  0,  1, -1,  1,  0,  1,  0,  0, -1,  0,  0, -1, -1,  0,  1, -2, -3,  0,  0, -2,  1, -1,  1,  0, -1,  0,  0,  1,  2,  2,  2,  0,  2, -1 },
            {  1,  2,  1, -4,  0, -1,  0, -1,  0,  1,  0,  1, -2, -1,  3,  1, -1,  2,  0,  1, -1, -1, -1, -3, -2, -2, -1,  1,  0,  0,  0,  0,  0,  0, -2, -1,  1,  2,  1,  1,  0,  2, -1,  0, -2,  2,  1, -1 },
            {  0, -1,  2,  2, -2, -1,  1,  1,  0, -2, -1, -2, -2,  0, -2,  0,  1, -2,  0,  0,  0,  1,  1,  2,  0, -2, -1,  0, -1, -2, -1,  0, -3,  1,  2,  3, -1, -4, -3, -3,  2,  1, -1, -1, -1, -2, -1,  2 },
            {  1,  1,  1,  1, -2,  2,  1,  0, -1,  0,  1,  1, -1,  2, -1, -1,  0,  1,  0,  1, -1,  1, -1,  0, -1,  2,  0, -1, -1,  1,  1,  0, -1,  0,  0,  1,  2,  0, -1, -2, -1,  1, -1,  2,  3,  0,  0,  1 },
            {  1,  2,  0, -2,  1,  2,  2,  1,  2, -2,  1,  1,  0,  0, -2,  1,  1,  0,  0, -5, -1, -1,  0, -1,  1, -1,  0, -2,  0,  0, -1,  0, -1,  0,  0,  1, -1,  0,  0, -1,  2,  2,  0,  1, -1,  0, -1, -3 },
            {  1, -2, -1, -1,  0, -3,  0,  0,  1, -2,  2,  0, -1, -2,  0,  1,  3,  0,  2, -1,  2,  1,  2,  2,  1,  1,  1,  2,  1,  1,  2, -1,  0,  2, -1,  1, -2, -2,  1,  1, -2, -1,  3,  1, -2,  1,  2,  0 },
            { -2,  2, -3,  0, -3, -1, -1, -1,  0, -1,  0, -1,  1, -2,  0,  1,  1,  1, -1,  0,  1,  0,  0,  0, -2, -1,  0, -1,  1, -2, -1, -1,  0, -1,  0,  1,  2,  0,  1,  3,  2,  0,  1, -1, -1, -1,  1,  0 },
            {  2,  0, -1, -1,  2, -1, -1,  0,  0,  0, -3, -1,  1, -3, -2,  0, -1, -1,  4, -1, -1,  1,  0,  0, -1, -1,  2,  0,  0, -1, -1, -3, -1,  2,  1,  1, -2,  1,  4,  1,  0,  1,  1,  2,  0,  0,  1, -1 },
            {  1,  0, -2,  1, -1, -2,  0,  0, -1,  0,  0, -2,  0,  2,  2,  0, -2,  0,  2,  1,  1,  1,  2,  3,  1, -1,  0, -1,  2, -1, -1,  0,  0,  1,  1,  0,  0, -1,  1,  2,  1, -1, -1,  0,  1,  1,  1,  3 },
            {  1, -1, -1,  0, -1,  0,  0,  2,  0,  1,  0,  0, -2, -2,  1,  1, -1,  2,  0,  0,  0, -3,  0, -2,  1,  2, -2,  1, -1,  0,  1,  2,  1,  2, -2, -3, -1, -1, -1,  0, -1, -3,  0,  0,  0,  0,  0,  0 },
            {  1,  1, -1,  0, -2,  2, -2,  1,  0, -1, -2, -3, -2,  0, -1,  2,  0,  1,  0,  2,  1,  1, -1, -1, -2,  0,  0,  2,  1,  0,  2,  1,  0,  0,  0,  0,  3,  1,  0,  1, -1, -1, -1,  1,  1, -1, -1,  1 },
            {  1, -1,  0,  0,  1, -1, -2, -1, -3,  1,  1,  0, -1, -1, -1,  1,  0,  2,  1,  0,  0, -1, -2,  1, -2,  1, -1, -1, -2,  2, -4, -1, -1,  0,  0, -1, -1,  2,  1,  0,  0,  1, -1, -3, -1,  1, -1,  2 },
            {  1, -2,  1,  1,  0, -1, -1, -5, -4,  0, -1,  1,  1,  0,  1,  3, -4,  0,  0,  0,  0,  1,  1, -2,  0, -1,  0, -2,  0, -1, -1,  0,  2, -1,  0, -2,  0,  1, -1, -1, -1,  1, -2,  2,  2,  0, -1,  2 },
            {  1, -1, -1, -2,  1,  0,  1, -3, -1,  2,  0,  2,  0,  3,  0,  0,  1, -1,  1,  0, -1,  0, -2,  1,  1,  0,  2, -1, -1,  0, -2,  0, -1,  2,  1, -4, -1,  2,  0,  0, -1,  0,  0,  1, -3, -2,  1,  0 },
            {  0,  0, -2,  1,  1,  1, -1,  0, -1,  1, -1,  0,  0, -1,  1,  0, -1,  0,  1,  3,  2,  1,  1,  1,  0, -2,  0,  0,  1, -1, -2,  1, -3, -1,  0,  1, -2,  1, -1, -1, -2, -1,  0, -1,  1, -1,  2,  0 },
            {  1,  1,  0, -1,  0, -2,  1, -1, -1, -2,  2,  1,  0,  0, -1,  0,  0, -1,  0, -1, -1, -1, -1, -1,  1, -3, -1,  2,  0, -5,  1, -1, -2,  1, -2,  1, -2,  0, -2, -1,  0, -2,  1,  0,  1, -1, -4,  1 },
        },
        gruBz = { -32, -30, -33, -32, -33, -31, -32, -31, -33, -33, -32, -33, -31, -30, -32, -31 },
        gruWr = {
            {  1,  0, -2,  1,  0, -1,  1, -1,  0,  0,  0,  0,  0,  1, -1,  2,  1,  1,  0,  1,  2,  0,  1,  1,  1,  0, -1,  1,  1,  0,  1,  0,  1, -2, -1,  0,  1, -1,  0, -1,  0,  2,  1, -1, -1,  1,  1,  1 },
            {  0,  0, -1,  0, -1,  1, -2,  3,  1,  1,  1, -1,  0,  3,  1,  0, -1,  3, -1,  0, -1, -3,  0,  1,  0,  0,  0, -1, -3,  0,  1,  0,  0,  0,  0,  1,  0,  0, -3,  0, -2,  0, -1,  0, -1,  2, -1,  0 },
            { -2, -1,  1,  0,  0,  2, -1,  0, -1, -1, -1,  0, -1,  2,  0,  2, -2,  2, -1,  1,  0,  0,  1,  2,  1, -2, -1,  1, -2,  2,  2,  0, -2, -1,  1,  1, -1,  0,  1,  2, -1,  1,  0,  1,  1,  2,  0, -1 },
            { -1,  0,  0,  0, -1,  3, -3,  1, -1,  0,  2,  1,  2,  0, -1, -3, -1,  1, -2, -2,  1,  2,  2,  0, -3, -1,  1,  0,  1,  0,  1,  2,  2, -1,  0,  2,  3,  0,  0,  0, -1, -1,  0,  0, -2,  0,  0,  0 },
            {  1,  1,  1,  0,  2, -1,  0,  1, -2,  2, -1,  0,  1,  0, -1, -1,  0,  1, -1,  2, -2, -2,  1,  0, -1,  0,  1, -1,  0, -2, -1,  1, -1, -2,  1,  1, -2,  0,  0,  0,  2,  2,  1,  2,  1, -3,  0,  0 },
            { -1, -1, -1,  0,  2, -1,  0,  0,  0, -2,  0, -2, -1,  1,  2,  0, -2,  0, -2, -1,  2,  0, -2, -2,  1, -1,  0, -1,  2, -1, -1, -1, -2, -1, -2,  0, -1,  3,  0,  2, -1,  2,  1,  1, -1,  0,  0,  0 },
            {  0, -2,  1, -2,  1,  0,  2, -1, -2,  1, -2, -2,  1,  0, -1,  0,  1, -1,  0,  2,  0, -2, -3,  1, -3,  1,  1, -1,  0,  1, -1,  1,  0,  2,  0,  0,  1, -1,  0,  0,  0,  0,  0,  0,  1,  3,  0,  0 },
            {  0, -2,  0, -1,  0,  1, -1,  1, -1, -2,  1,  1, -2, -1,  1,  1, -1, -1,  0,  0,  1,  0,  5,  1, -1,  0,  1,  1,  1, -2, -1,  0,  0,  0, -1,  1, -2,  2,  1,  2, -1, -1,  1,  1, -1,  0, -2,  0 },
            {  0, -1,  0,  0,  0,  1, -1, -3, -1,  1,  0,  0, -1,  1,  2, -1, -1,  2, -1, -2,  0,  0,  0,  0,  0,  0, -1,  1,  1,  0,  2,  2,  1,  2, -1,  0,  1,  0, -3,  0,  1,  0, -1,  1,  1, -1, -2,  1 },
            { -1,  1, -1,  0,  1,  0,  1,  0,  1, -1, -2,  0, -1,  0,  0, -1,  0,  1, -2,  0, -1,  0,  1, -1,  1,  2,  1, -1, -1,  1,  2,  0,  2,  3,  1,  3, -1,  0, -2, -1,  0,  1,  0,  1,  0,  1, -1, -3 },
            {  2,  1, -1, -1,  2,  0,  2, -2, -1, -1,  1,  1, -2,  0, -1, -2,  0, -1,  1,  1, -2,  1,  0, -3, -1,  0,  0,  0,  0,  0, -1,  0,  0,  1,  0,  0, -1, -1,  1,  0, -1, -1,  1,  0,  1,  0,  2, -1 },
            { -1,  0,  2,  0,  0,  0, -1,  0,  0,  1,  0,  1, -1,  2, -1, -2, -2, -2,  0, -2,  0,  1,  3, -1, -2,  0,  1,  0, -1, -3, -2, -1,  1,  0, -1,  0, -1, -1,  1, -1, -2,  1, -2,  0, -1, -2,  2,  4 },
            {  2, -2,  1,  0, -1,  0, -2, -2,  2,  0,  1, -1,  1, -2,  2, -1,  0, -1,  1, -4,  0,  0, -1, -1, -2,  0, -2, -1, -1,  1,  1, -1, -3, -1,  0, -2,  2, -1, -2,  1,  0,  2, -1,  0, -1, -1, -2, -2 },
            { -1,  2,  1,  1,  1,  0,  1,  0,  0,  0, -1,  2,  0,  0,  0, -1,  1, -3,  1,  1,  1, -1, -1, -3,  0,  0, -1,  2,  0,  2,  1,  0, -2,  0, -1,  0,  1,  4,  0, -1, -1, -1,  0, -1,  0,  0,  2, -1 },
            { -1,  0, -1,  1,  1,  2, -1,  0, -1,  1, -2,  1, -3,  2,  0, -1, -1,  0,  0, -2, -2,  3, -3, -1,  1,  2,  1,  0,  2,  1,  1, -1, -2,  2, -1, -1, -2,  1, -1, -1,  1, -2,  3,  1, -1,  2, -2,  3 },
            {  2,  1,  1, -2, -3,  1, -4,  1,  2,  0, -2,  0, -1, -1,  2, -1, -3, -1, -2, -1,  0,  2,  1,  1, -1,  0,  3,  0, -1,  2,  4,  0,  0,  0, -1, -2, -1,  0, -1, -1, -1, -1,  0, -2,  1,  4, -1,  0 },
        },
        gruBr = { 32, 30, 34, 32, 32, 32, 32, 31, 32, 33, 29, 32, 34, 32, 34, 32 },
        gruWg = {
            { 24,  1, -2, -3,  1,  1,  1, -1, 53, -2,  1, -1, -2,  1, -1,  0,  3,  1,  0,  0,  2, -1,  0, -2, 27,  2,  0,  1, -1,  5, -1, -1, -2,  1, -1,  1,  3,  0,  2,  3, -1,  0,  0,  0, -2,  3,  0,  0 },
            {  0, 23,  1,  2, -2,  1,  1,  0,  2, 50,  1,  0,  0,  0,  0,  0,  0,  0,  1, -1,  0, -1,  1,  2,  0, 30,  2,  0, -1, -1, -2, -2, -1,  0, -2,  0,  1, -1,  0, -2, -2,  2,  1, -1,  2,  0, -1,  1 },
            { -1,  0, 25,  1,  0,  1,  1, -2,  0,  0, 52, -1, -2,  2, -1,  3,  0, -2, -3, -1,  1,  0,  1, -1,  1,  0, 28,  1,  0, -1, -2,  0, -1,  3, -2,  0,  1,  1,  2,  0,  1,  1, -1,  0, -2,  0,  0, -1 },
            { -1,  1,  0, 23, -1, -1,  1, -1,  1,  1, -4, 52, -1,  0, -2, -1, -1,  0,  2,  0, -1,  1, -2,  1,  1, -2,  0, 26,  2,  2, -1,  1, -2,  2,  1, -2, -1, -2,  1, -1,  0,  1, -1, -1, -1,  0,  1,  2 },
            {  1,  0,  2, -1, 25,  0,  0,  1,  0, -2, -1,  0, 50, -3,  1,  1, -1,  1,  3,  0,  1, -1,  0,  0,  1, -1, -1, -1, 26, -2,  3,  0,  1, -1,  0,  0, -1, -3,  0, -1, -2, -2,  1,  1,  0,  0, -1,  0 },
            {  1,  0,  0,  0, -1, 23,  0,  0, -1,  0,  0,  0,  0, 52,  0,  0,  2, -1, -1,  1,  0,  0,  0,  1,  0,  0, -1,  3, -2, 28,  1, -1, -2,  0, -2, -2, -1,  0,  0,  2,  0,  1,  0,  1,  2,  0,  0, -1 },
            {  0,  1,  3, -1,  0, -1, 25, -1, -2, -1, -1,  1, -1,  1, 52, -1, -2,  2,  1,  0,  0, -2,  0,  1,  1,  1,  1,  0,  2,  1, 25, -1,  0,  1, -1, -2, -1,  0, -1, -1, -1, -1,  1, -2, -1, -1, -2,  0 },
            {  2,  0, -1, -1,  0,  2,  0, 24,  1,  0,  1, -1,  0,  0,  2, 53,  1, -1,  1, -1,  1, -3, -1, -1,  1,  1, -3, -1,  1,  1,  0, 28, -1,  0,  0,  0, -1, -3, -2,  1,  1, -1, -2,  1, -2,  0,  0,  0 },
            {  0,  1,  1, -2,  4, -1,  1, -1,  0,  1, -2,  1, -1,  0,  1,  2, 53,  0,  0, -1,  2,  1,  1,  0, -1,  0, -1,  1, -2,  1, -2, -1,  2, -1,  3,  1, -2,  0, -1, -1, -1, -2,  3, -1, -2,  0, -1,  0 },
            {  0,  1, -1,  1,  0,  0, -2,  1,  2,  0,  2,  0,  1,  1,  0,  0, -1, 53, -1,  3,  0,  1,  1,  2,  1, -1,  0,  0, -1, -1, -2, -1,  0,  0,  1,  0, -1,  1,  1,  0, -2,  2,  0, -1, -2, -3,  0,  2 },
            {  0,  2,  0, -1, -3,  2,  1,  1,  2, -2,  3,  0, -3, -3,  1,  0,  1,  3, 55,  2,  0,  0,  0,  1,  1,  2,  2,  0,  0,  0, -3,  1, -3,  1,  1, -1, -2, -1,  2,  0,  0,  2, -1, -1, -1,  0,  1,  1 },
            {  1,  0,  1,  1, -1, -1, -1,  1, -1,  0,  1,  2,  2, -1, -1, -1,  0, -1,  1, 54, -2, -1, -2, -1,  0,  4, -1,  0, -1,  1,  0,  1, -1,  1, -2,  1,  1, -1, -2,  0,  0, -1,  2,  0,  2, -1, -1,  0 },
            {  0,  1, -1, -1,  2,  1, -2,  1,  1,  1,  0, -3,  2,  1,  2,  1,  1,  2,  1, -1, 52,  1, -1,  4,  1,  1,  3,  3,  2,  2,  0, -2, -1,  2,  2, -1,  1, -1, -1,  1,  2,  0,  1,  1, -2,  1,  0,  1 },
            { -2, -1,  0,  3, -1, -2,  2,  0,  0,  0,  2, -2,  0, -1,  4, -1, -1,  0, -1, -1,  1, 49,  0, -1,  0,  1, -1, -2,  1, -2,  1, -2,  0, -2, -4,  0,  1,  1,  0,  3,  0,  0, -1, -1, -2, -3, -1,  1 },
            { -1, -2,  1, -1,  0, -1,  2,  1,  0,  1,  1,  0, -1, -1, -1,  2, -1, -2,  0, -3,  0, -3, 51,  0,  1,  0,  1,  1,  0,  0,  0,  1, -1,  0, -1, -2,  0, -1,  1,  2, -1,  0, -1, -1, -1, -1, -1, -3 },
            { -1, -2,  0, -1,  0, -1, -1,  1,  0,  0, -2, -3,  2, -2,  2,  0, -3,  1,  0,  0,  2,  1, -3, 51,  0, -2,  1,  0,  2, -2,  0, -1,  1, -2,  1, -1, -2, -1,  1,  2,  0, -2,  0, -1,  1,  2, -1,  0 },
        },
        gruBg = { 0, 0, -1, 1, 1, 1, 0, 1, 1, 0, -1, -1, 1, -1, 0, -1 },
        mlpW = {
            {  42, -1,  2, -2,  2,  1,  1, -1, -2,  3,  1,  2,  0,  1,  1, -2,  37,  0,  0, -2,  0, -1,  0,  1,  0, -4,  0, -2,  1,  0, -1,  0 },
            {   2, 42,  0,  0,  0, -1,  0, -1,  3,  0,  1,  2,  1, -2, -1,  0,  -1, 35,  1,  1,  1,  0,  0, -1,  1,  0,  1, -2,  0,  1, -1,  1 },
            {   0, -1, 43, -1, -4, -1,  1, -1,  1,  0,  1,  1,  0,  0, -1,  1,   0,  0, 38,  1,  0, -1,  0,  1,  0,  0, -1,  1,  1, -2,  0,  0 },
            {   1, -1,  1, 43,  0, -1,  2,  1,  1, -2,  0, -1, -1,  1, -1, -1,   4, -2,  0, 34, -2,  0, -1, -2, -1,  0, -2,  0,  1,  1,  2,  1 },
            {   0,  0,  0, -3, 42,  1,  0,  0,  0, -2,  2,  0,  0, -1, -3,  1,  -1, -1, -1,  0, 36, -3,  1, -1,  0, -3, -1,  4, -1,  0,  1, -2 },
            {   0,  0,  0, -3, -3, 41, -1,  1,  1, -1,  1,  1,  0, -1,  0,  0,   0,  0,  1,  0,  0, 35,  2,  1, -2,  0,  1,  0,  0,  0,  0,  0 },
            {  -1,  0,  0,  1,  1,  0, 40, -1, -2, -1,  1,  0,  0, -2,  0, -1,   1,  0,  3,  1,  0,  0, 36,  0,  1,  0, -1, -2, -1, -2,  0,  0 },
            {  -1,  1, -1,  1, -3,  2,  0, 41, -2, -2,  2, -1,  1, -2,  1,  0,  -2,  3,  2,  0,  1,  0,  0, 38,  3,  1,  0, -1,  3,  0,  1,  1 },
            {   1,  0,  0, -2,  1, -1,  2,  2, 43,  1,  2,  3, -2, -1, -2,  0,   0,  1, -1,  0,  1, -2,  0,  0, 38, -1,  0,  1,  1, -1, -1,  0 },
            {   1,  1, -1,  2,  0,  1, -1,  2,  1, 41,  1,  1, -1,  0,  1,  0,   0,  0,  1,  1,  0, -1,  0,  0,  1, 35, -1,  2,  0,  2, -1,  1 },
            {   0, -1,  2,  0, -1, -1,  0,  1,  2,  0, 44, -1, -2,  0, -1,  1,   2, -1,  1,  1,  1,  1, -2,  1,  0,  3, 36,  0,  2,  2,  0, -1 },
            {   1,  0,  1,  0,  2, -2,  1,  0, -1, -3, -2, 41, -1,  1,  1,  1,  -1,  0,  1,  1, -1,  0,  1, -2,  2, -1,  0, 35, -2,  0,  2, -1 },
            {   0,  1, -1, -1, -3,  0,  0,  0,  1,  3, -2, -2, 44,  1, -3, -1,  -1,  0, -1, -1,  1,  0, -1,  2, -1,  0,  0,  1, 34,  0,  1, -3 },
            {   0, -1, -3, -4,  0,  2, -1, -1,  0,  0,  2, -2,  1, 42, -2, -1,  -2, -1,  0,  1,  0,  2, -3, -2, -1,  0, -1,  0,  0, 33,  0, -1 },
            {  -3, -1, -3,  2, -1,  0,  3,  0,  0,  1,  1, -1, -1, -2, 42,  0,  -2,  0, -2, -1, -1,  0, -2,  2, -4,  2,  2,  0,  1,  1, 38, -1 },
            {   2, -1, -2, -3, -3,  0,  0,  2,  0,  0,  1, -1,  2,  2,  1, 41,   2, -2,  2, -1, -2,  0, -3,  1,  1,  0, -1, -2, -1,  0, -1, 36 },
            { -42,  1,  1,  0, -2, -3, -1, -3,  1,  0, -1, -1,  2, -1,  1,  1, -38,  1,  0, -2, -1, -2,  0,  3,  1,  0,  0,  0,  0,  0, -1,  0 },
            {  -2,-41, -1,  1, -1, -1, -1, -1,  0, -1,  0,  1,  1,  1, -1,  1,  -1,-36, -1,  2, -1,  0, -2, -1,  1,  0,  1,  1, -1,  0,  1,  0 },
            {   0, -1,-41, -1, -2, -2,  0,  1,  1,  0,  0,  0,  0,  0, -1, -2,  -3, -1,-37, -1, -3,  1,  0, -3, -1,  0, -3, -1,  2,  0, -2, -2 },
            {  -2, -1, -1,-41,  0, -2, -1, -1, -1,  1,  1,  0,  2, -2, -1, -1,  -1, -2,  4,-35,  1, -2,  0, -2, -1, -1, -1,  1, -1,  0,  2, -2 },
            {  -1,  0,  2,  1,-42, -1,  0, -2,  1, -1, -2,  2,  1,  2,  2, -2,   0,  0, -2,  1,-36, -1, -2,  1, -3, -2,  1,  4,  0,  1,  1,  1 },
            {  -1,  2,  2,  2,  0,-42, -2,  1, -1,  0,  0, -1, -1, -3,  1,  1,   0, -2,  1, -1,  0,-35,  0,  1, -1, -1,  0,  0, -2, -1,  0,  2 },
            {   2,  1,  1,  2, -1, -1,-43, -2,  2,  0,  1, -1,  1,  1,  2,  3,   2, -1,  2, -2, -1,  0,-35, -3, -1, -2,  1,  0,  0,  0,  1,  0 },
            {  -2,  1, -2,  0, -1, -2,  3,-44,  1,  0,  1,  0,  0, -2, -1, -1,  -3,  1,  1,  1, -1, -1, -1,-35,  0,  0,  1,  1, -1,  0,  0,  1 },
        },
        mlpB = { 4, -1, 1, 1, -2, -3, -2, 1, -3, 0, 1, -3, 1, 1, -2, 0, 0, 1, -3, -2, -1, -1, 0, 4 },
        posW = {
            { 37,  0,  2,  0, -41,  2,  1,  1,  1,  0, -30, -1,  1,  3,  0, -1, -36,  1,  0, -1, 44,  1,  2,  0 },
            {  0,  0,  1,  2,  -1,  0, -2,  0,  1, 46,  16, 78,  0,  3,  3,  1,  -2, -1,  1, -1,  1, -3,  0,  2 },
            {  1,  1,  3,  1,  -1, -1,  0, -3,  1,  0,  -1,  1,  1, -1, -2, -1,  -2,  0,  1,  1, -2, -2, -1,  3 },
        },
        posB = { 2, -11, 1 },
        actW = {
            {  0,  1,  2,  1,  0, -1, -3, -48, -1,  1,  0, -2, 44,  3,  1, 33, -1,  0,  2, -1,  2,  1,  0,  2 },
            {  3,  0,  0,  0,  0,  1, 32,  -1, 54, -2,  0,  0,  0, 46, 60, -1,  1, -2, -1,  0,  1,  0,  0,  1 },
            {  1,  0,  0,  0, -3,  1,  0,  99,  2,  1,  0, -25, -2, -1,  0, 21,  1,  2,  1,  2,  2,  0, -2, -1 },
            { 16, -1, -2,  1, -2, -1,  0,   0, 91, -4,  0, -1, -2,  2, 35,  0, -2,  0,  0,  0,  0,  0,  1, -3 },
            {  1, -1,  0,  0,  0,  2,  0,   0,  0,  3,  0, -30, 35, 38,  0,  0, -1, -1,  1, -1,  2, -3, -1, -2 },
            {  1, -2,  0,  0,  1, -3,  0,   0, -3, 59,  0, 55,  2, 32,  0, -1, -1,  2,  0, -1,  1,  1,  0,  2 },
            { -2,  1,  1,  0, -1, -1, 24,  35, -2, -3,  2, -1, -1, 32,  0,  1,  0, -1,  1,  0,  2,  1,  0, -1 },
            { -1,  0,  0,  0, -2,  0, 27,  33, 43,  2,  0,  2,  1, -1,  0, 53,  1,  1,  0,  2,  2,  0, -1,  0 },
            {  2,  2, 27, -2, -2,  0,  0,  -2,  1, -1, -1, -1,  1,  0,  2, -1, -1,  0, 28, -1, -1,  2,  0,  0 },
            { -1, -1,  0, 24,  1, -1,  0,  -2,  0,  0,  0,  1, -1,  0,  1,  1,  2,  2,  1, -25, -1,  1,  1,  1 },
        },
        actB = { 0, -1, -18, -4, 1, 0, -3, -1, 1, 2 },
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
        self.hp = 42; self.maxHp = 42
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

    -- 12 粗拍推演模拟器（单招与三阶段联合连招）
    local function CloneSnap(s)
        local ns = {
            bx = s.bx, by = s.by, bvx = s.bvx, bvy = s.bvy, bw = s.bw, bh = s.bh, bFacing = s.bFacing,
            ox = s.ox, oy = s.oy, ovx = s.ovx, ovy = s.ovy, ow = s.ow, oh = s.oh,
            oGrav = s.oGrav, oInWater = s.oInWater, oOnGround = s.oOnGround,
            oAbil = s.oAbil, oJumpSpd = s.oJumpSpd, oMoveSpd = s.oMoveSpd,
            shots = {}, threats = {},
        }
        for i = 1, #s.threats do
            local th = s.threats[i]
            ns.threats[i] = { x = th.x, y = th.y, vx = th.vx, vy = th.vy, w = th.w, h = th.h, age = th.age, flags = th.flags, active = true }
        end
        return ns
    end

    local function BuildInitialSimSnap(boss, target, role, entities)
        local snap = {
            bx = boss.x, by = boss.y, bvx = boss.vx, bvy = boss.vy, bw = boss.w, bh = boss.h,
            bFacing = ((target.x + target.w * 0.5) < (boss.x + boss.w * 0.5)) and -1 or 1,
            ox = target.x, oy = target.y, ovx = target.vx, ovy = target.vy, ow = target.w, oh = target.h,
            oGrav = target.gravDir, oInWater = target.inWater, oOnGround = target.onGround,
            oAbil = role.abil, oJumpSpd = role.jumpSpeed, oMoveSpd = role.runSpeed,
            shots = {}, threats = {},
        }
        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        for i = 1, entities.activeCount do
            if #snap.threats >= 2 then break end
            local id = entities.denseList[i]
            if entities.active[id] and entities.kind[id] == EntKind.PLAYER_SHOT and (entities.flags[id] & EFlag.SQUASHED) == 0 then
                local ddx = (entities.posX[id] + entities.w[id] * 0.5) - bCx
                local ddy = (entities.posY[id] + entities.h[id] * 0.5) - bCy
                if Util.Abs(ddx) < 180.0 and Util.Abs(ddy) < 96.0 then
                    snap.threats[#snap.threats + 1] = {
                        x = entities.posX[id], y = entities.posY[id],
                        vx = entities.velX[id], vy = entities.velY[id],
                        w = entities.w[id], h = entities.h[id],
                        age = entities.timer[id], flags = entities.flags[id], active = true,
                    }
                end
            end
        end
        return snap
    end

    local function SpawnSimShots(s, boss, move, aimX, aimY, lockGrav, forceWaterSummon)
        local bCx, bCy = s.bx + s.bw * 0.5, s.by + s.bh * 0.5
        local oCx = s.ox + s.ow * 0.5
        local arenaMinX = boss.arenaLeftX + 16.0
        local arenaMaxX = boss.arenaRightX + boss.w - 16.0

        local function addShot(x, y, w, h, vx, vy, flg)
            if #s.shots < 6 then
                s.shots[#s.shots + 1] = { x = x, y = y, vx = vx, vy = vy, w = w, h = h, age = 0.0, flags = flg, active = true, hitCd = 0.0 }
            else
                for i = 1, 6 do
                    if not s.shots[i].active then
                        s.shots[i] = { x = x, y = y, vx = vx, vy = vy, w = w, h = h, age = 0.0, flags = flg, active = true, hitCd = 0.0 }
                        return
                    end
                end
            end
        end

        if move == BM.SHOCKWAVE then
            addShot(bCx - 16.0, boss.floorY - 12.0, 12.0, 12.0, -162.0, 0.0, EFlag.BOSS_WAVE)
            addShot(bCx + 4.0,  boss.floorY - 12.0, 12.0, 12.0,  162.0, 0.0, EFlag.BOSS_WAVE)
        elseif move == BM.ANTI_AIR_ARC then
            local tx, ty = aimX - bCx, aimY - (bCy - 6.0)
            local len = math_sqrt(tx * tx + ty * ty)
            if len < 1.0 then len = 1.0 end
            local ux, uy = tx / len, ty / len
            local spd = (boss.arenaPhase >= 3) and 182.0 or 166.0
            local flg = (s.oInWater or aimY >= boss.waterLineY - 4.0) and EFlag.BOSS_DEPTH or 0
            addShot(bCx - 5.0, bCy - 10.0, 10.0, 10.0, ux * spd, uy * spd, flg)
            if boss.arenaPhase >= 2 then
                addShot(bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg - uy * kSin16Deg) * spd, (ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
                addShot(bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg + uy * kSin16Deg) * spd, (-ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
            end
        elseif move == BM.DEPTH_CHARGE then
            local targetX = Util.Clamp(aimX, arenaMinX + 20.0, arenaMaxX - 20.0)
            local spawnY = boss.waterLineY + 4.0
            local vxHome = Util.Clamp((oCx - targetX) * 0.65, -42.0, 42.0)
            addShot(Util.Clamp(targetX - 24.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome - 24.0, 16.0, EFlag.BOSS_DEPTH)
            addShot(Util.Clamp(targetX + 16.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome + 24.0, 16.0, EFlag.BOSS_DEPTH)
            local sweepX  = (oCx > (arenaMinX + arenaMaxX) * 0.5) and (arenaMinX + 8.0) or (arenaMaxX - 18.0)
            local sweepVx = (oCx > (arenaMinX + arenaMaxX) * 0.5) and 118.0 or -118.0
            addShot(sweepX, boss.waterLineY + 26.0, 12.0, 10.0, sweepVx, -12.0, EFlag.BOSS_DEPTH)
        elseif move == BM.CEILING_BEAM then
            local lead = (s.ovx >= 0.0) and 24.0 or -24.0
            addShot(Util.Clamp(aimX - 5.0, arenaMinX, arenaMaxX - 12.0), boss.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
            addShot(Util.Clamp(aimX + lead - 5.0, arenaMinX, arenaMaxX - 12.0), boss.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
            if boss.arenaPhase >= 3 then
                addShot(Util.Clamp(aimX - lead - 5.0, arenaMinX, arenaMaxX - 12.0), boss.ceilingY + 2.0, 10.0, 12.0, 0.0, 192.0, EFlag.BOSS_BEAM)
            end
        elseif move == BM.DASH_CHARGE then
            s.bvx = s.bFacing * ((boss.arenaPhase >= 3) and 204.0 or 184.0)
        elseif move == BM.METEOR_LEAP then
            s.bvx = Util.Clamp((aimX - bCx) * 1.45, -180.0, 180.0)
            s.bvy = -345.0
        elseif move == BM.SUMMON_MINIONS then
            if s.oInWater or forceWaterSummon then
                local sx = Util.Clamp(aimX + ((oCx > bCx) and -42.0 or 42.0), arenaMinX + 16.0, arenaMaxX - 24.0)
                addShot(sx, boss.waterLineY + 18.0, 14.0, 12.0, (oCx >= sx) and 54.0 or -54.0, 0.0, EFlag.BOSS_DEPTH)
            else
                local sx = Util.Clamp(bCx + s.bFacing * 28.0, boss.arenaLeftX + 56.0, boss.arenaRightX - 56.0)
                addShot(sx, boss.floorY - 14.0, 14.0, 14.0, s.bFacing * 58.0, 0.0, EFlag.BOSS_WAVE)
            end
        elseif move == BM.ARENA_LOCKDOWN then
            local flankDir = (oCx >= bCx) and 1.0 or -1.0
            local bx = Util.Clamp(aimX + flankDir * 22.0 - 7.0, arenaMinX + 24.0, arenaMaxX - 32.0)
            local effG = (lockGrav ~= 0) and lockGrav or s.oGrav
            if s.oInWater then
                addShot(bx, boss.waterLineY + 2.0, 14.0, 58.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
            elseif effG < 0 then
                addShot(bx, boss.ceilingY, 14.0, 68.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
            else
                addShot(bx, boss.floorY - 64.0, 14.0, 64.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
            end
        end
    end

    local function StepSimOpponent(s, boss, map, dt, evasive, moveFired, activeTeleMove)
        if evasive then
            local oCx, oCy = s.ox + s.ow * 0.5, s.oy + s.oh * 0.5
            local bestD = 999.0
            local threatX, threatY = s.bx + s.bw * 0.5, s.by + s.bh * 0.5
            for i = 1, #s.shots do
                local sh = s.shots[i]
                if sh.active then
                    local sx, sy = sh.x + sh.w * 0.5, sh.y + sh.h * 0.5
                    local d = Util.Abs(sx - oCx) + Util.Abs(sy - oCy)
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
            if moveFired and (bestD < 120.0 or Util.Abs(s.bvx) > 120.0) then
                local awayDir = (oCx < threatX) and -1.0 or 1.0
                s.ovx = Util.Clamp(s.ovx + awayDir * 240.0 * dt, -s.oMoveSpd, s.oMoveSpd)
                if s.oInWater then
                    local awayY = (oCy < threatY) and -110.0 or 110.0
                    s.ovy = Util.Clamp(s.ovy + awayY * dt * 4.0, -140.0, 140.0)
                elseif s.oOnGround and threatY >= oCy - 18.0 and (s.oAbil & Abil.kFlipGrav) == 0 then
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

        local cTx = Util.FastFloor((s.ox + s.ow * 0.5) / TILE_SIZE)
        local cTy = Util.FastFloor((s.oy + s.oh * 0.5) / TILE_SIZE)
        s.oInWater = map:IsWater(cTx, cTy, s.oAbil)

        if s.oInWater then
            s.ovy = (s.ovy + PhysConst.GRAV_FALL * 0.35 * dt) * 0.72
            s.ovx = s.ovx * 0.90
        else
            s.ovy = Util.Clamp(s.ovy + s.oGrav * PhysConst.GRAV_FALL * dt, -PhysConst.MAX_FALL_SPEED, PhysConst.MAX_FALL_SPEED)
        end

        local nx = Util.Clamp(s.ox + s.ovx * dt, boss.arenaLeftX + 4.0, boss.arenaRightX + boss.w - s.ow - 4.0)
        local txH = Util.FastFloor(((s.ovx >= 0.0) and (nx + s.ow - 0.5) or (nx + 0.5)) / TILE_SIZE)
        local tyM = Util.FastFloor((s.oy + s.oh * 0.5) / TILE_SIZE)
        if not map:IsSolidFor(txH, tyM, s.oAbil, s.oGrav) then s.ox = nx else s.ovx = 0.0 end

        local prevTop, prevBottom = s.oy, s.oy + s.oh
        local ny = Util.Clamp(s.oy + s.ovy * dt, boss.ceilingY, boss.waterLineY + 62.0)
        s.oOnGround = false
        local txC = Util.FastFloor((s.ox + s.ow * 0.5) / TILE_SIZE)
        if s.ovy > 0.0 then
            local ty0 = Util.FastFloor((prevBottom - 0.5) / TILE_SIZE)
            local ty1 = Util.FastFloor((ny + s.oh - 0.5) / TILE_SIZE)
            for ty = ty0, ty1 do
                if map:IsSolidFor(txC, ty, s.oAbil, s.oGrav) or (s.oGrav > 0 and map:IsOneWay(txC, ty) and prevBottom <= ty * TILE_SIZE + 4.0) then
                    ny = ty * TILE_SIZE - s.oh; s.ovy = 0.0
                    if s.oGrav > 0 then s.oOnGround = true end
                    break
                end
            end
        elseif s.ovy < 0.0 then
            local ty0 = Util.FastFloor((prevTop + 0.5) / TILE_SIZE)
            local ty1 = Util.FastFloor((ny + 0.5) / TILE_SIZE)
            for ty = ty0, ty1, -1 do
                if map:IsSolidFor(txC, ty, s.oAbil, s.oGrav) then
                    ny = (ty + 1) * TILE_SIZE; s.ovy = 0.0
                    if s.oGrav < 0 then s.oOnGround = true end
                    break
                end
            end
        end
        s.oy = ny
    end

    local function StepSimProj(s, map, dt, checkBody, st)
        for i = 1, #s.threats do
            local th = s.threats[i]
            if th.active then
                th.age = th.age + dt
                th.x = th.x + th.vx * dt; th.y = th.y + th.vy * dt
                local ttx = Util.FastFloor((th.x + th.w * 0.5) / TILE_SIZE)
                local tty = Util.FastFloor((th.y + th.h * 0.5) / TILE_SIZE)
                if (not map:InBounds(ttx, tty)) or map:IsSolidFor(ttx, tty, Abil.kSwim, 1) then
                    th.active = false
                elseif Util.Overlaps(s.bx, s.by, s.bw, s.bh, th.x, th.y, th.w, th.h) then
                    st.bossWasHit = true; th.active = false
                end
            end
        end
        if st.bodyHitCd and st.bodyHitCd > 0.0 then st.bodyHitCd = Util.Max(0.0, st.bodyHitCd - dt) end
        if checkBody then
            local dBody = RectGapDist(s.bx, s.by, s.bw, s.bh, s.ox, s.oy, s.ow, s.oh)
            if dBody < st.minShotDist then st.minShotDist = dBody end
            if dBody <= 1.0 and (st.bodyHitCd or 0.0) <= 0.0 then
                st.hitCount = st.hitCount + 1
                st.bodyHitCd = PhysConst.INVULN_TIME
            end
        end
        for i = 1, #s.shots do
            local sh = s.shots[i]
            if sh.active then
                sh.age = sh.age + dt
                if sh.hitCd and sh.hitCd > 0.0 then sh.hitCd = Util.Max(0.0, sh.hitCd - dt) end
                if (sh.flags & EFlag.BOSS_BARRIER) ~= 0 then
                    local dBar = RectGapDist(sh.x, sh.y, sh.w, sh.h, s.ox, s.oy, s.ow, s.oh)
                    if dBar < 38.0 then st.lanePressure = st.lanePressure + 0.16 end
                    if sh.age >= 0.55 then
                        if dBar < st.minShotDist then st.minShotDist = dBar end
                        if dBar <= 1.0 and (sh.hitCd or 0.0) <= 0.0 then
                            st.hitCount = st.hitCount + 1
                            sh.hitCd = PhysConst.INVULN_TIME
                        end
                    end
                else
                    if (sh.flags & EFlag.BOSS_DEPTH) ~= 0 and sh.vy < 78.0 then
                        sh.vy = Util.Min(sh.vy + 95.0 * dt, 78.0)
                    end
                    sh.x = sh.x + sh.vx * dt; sh.y = sh.y + sh.vy * dt
                    local stx = Util.FastFloor((sh.x + sh.w * 0.5) / TILE_SIZE)
                    local sty = Util.FastFloor((sh.y + sh.h * 0.5) / TILE_SIZE)
                    local hitWall
                    if not map:InBounds(stx, sty) then hitWall = true
                    elseif (sh.flags & EFlag.BOSS_WAVE) ~= 0 then hitWall = (stx <= 0 or stx >= map.width - 1)
                    elseif (sh.flags & EFlag.BOSS_DEPTH) ~= 0 then hitWall = (stx <= 0 or stx >= map.width - 1 or sty >= map.height - 1)
                    else hitWall = map:IsSolidFor(stx, sty, Abil.kSwim, 1) end
                    if hitWall then
                        sh.active = false
                    else
                        local d = RectGapDist(sh.x, sh.y, sh.w, sh.h, s.ox, s.oy, s.ow, s.oh)
                        if d < st.minShotDist then st.minShotDist = d end
                        if d < 44.0 then st.lanePressure = st.lanePressure + 0.08 end
                        if d <= 1.0 then st.hitCount = st.hitCount + 1; sh.active = false end
                    end
                end
            end
        end
    end

    local function RunRollout12(initSnap, boss, map, candMove, aimX, aimY, lockGrav, teleSec, evasive, forceWaterSummon)
        local s = CloneSnap(initSnap)
        local teleBeatDt = Util.Max(0.04, teleSec * 0.25)
        local execBeatDt = 5.0 * FIXED_DT
        local fired = false
        local st = { bossWasHit = false, hitCount = 0, minShotDist = 260.0, lanePressure = 0.0, bodyHitCd = 0.0 }
        local minBX, maxBX = boss.arenaLeftX + 48.0, boss.arenaRightX - 48.0

        for beat = 0, 11 do
            local dt = (beat < 4) and teleBeatDt or execBeatDt
            if beat == 4 and not fired then
                fired = true
                SpawnSimShots(s, boss, candMove, aimX, aimY, lockGrav, forceWaterSummon)
            end
            if not fired then s.bvx = s.bvx * 0.72
            elseif candMove == BM.DASH_CHARGE and beat >= 10 then s.bvx = s.bvx * 0.45 end
            s.bvy = Util.Min(s.bvy + PhysConst.GRAV_FALL * dt, PhysConst.MAX_FALL_SPEED)
            s.bx = Util.Clamp(s.bx + s.bvx * dt, minBX, maxBX)
            s.by = s.by + s.bvy * dt
            if s.by + s.bh > boss.floorY then s.by = boss.floorY - s.bh; s.bvy = 0.0 end
            StepSimOpponent(s, boss, map, dt, evasive, fired, candMove)
            StepSimProj(s, map, dt, fired and (candMove == BM.DASH_CHARGE or candMove == BM.METEOR_LEAP), st)
        end

        local hitVal = (st.hitCount > 0)
            and (3.2 + Util.Min(0.6, (st.hitCount - 1) * 0.3))
            or (1.75 / (1.0 + st.minShotDist / 28.0))
        local zoneVal = Util.Min(st.lanePressure, 1.5)
        if candMove == BM.SUMMON_MINIONS then zoneVal = zoneVal + 0.70 end
        local risk = st.bossWasHit and 2.1 or 0.0
        if Util.Abs((s.ox + s.ow * 0.5) - (s.bx + s.bw * 0.5)) < 26.0 and s.oy + s.oh <= s.by + 8.0 and s.ovy >= 0.0 then
            risk = risk + 1.35
        end
        if candMove == BM.DEPTH_CHARGE and (not s.oInWater) and (s.oy + s.oh) < boss.waterLineY - 12.0 then
            hitVal = hitVal * 0.15; zoneVal = zoneVal * 0.20
        end
        return NET.wSoftHit * hitVal + NET.wLaneZone * zoneVal - NET.wBossRisk * risk
    end

    local function EvalCandidate12(boss, target, role, map, entities, candMove, aimX, aimY, lockGrav)
        local snap = BuildInitialSimSnap(boss, target, role, entities)
        local teleSec = (boss.arenaPhase >= 3) and (W_TUNED.telegraphSec * 0.80) or W_TUNED.telegraphSec
        local drySwim = (not target.inWater) and ((role.abil & Abil.kSwim) ~= 0)
        local sHab = RunRollout12(snap, boss, map, candMove, aimX, aimY, lockGrav, teleSec, false, false)
        local sEva = RunRollout12(snap, boss, map, candMove, aimX, aimY, lockGrav, teleSec, true, drySwim)
        return 0.55 * sHab + 0.45 * sEva
    end

    local function RunJointCombo12(initSnap, boss, map, move1, aim1X, aim1Y, lg1, move2, tele1Sec, evasive, forceWaterSummon)
        local s = CloneSnap(initSnap)
        local tele1Dt = Util.Max(0.05, tele1Sec / 3.0)
        local midDt = 5.0 * FIXED_DT
        local fired1, fired2 = false, false
        local st = { bossWasHit = false, hitCount = 0, minShotDist = 260.0, lanePressure = 0.0, bodyHitCd = 0.0 }
        local minBX, maxBX = boss.arenaLeftX + 48.0, boss.arenaRightX - 48.0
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
                outAim2X = Util.Clamp(s.ox + s.ow * 0.5 + s.ovx * 0.28, boss.arenaLeftX + 18.0, boss.arenaRightX + boss.w - 18.0)
                outAim2Y = Util.Clamp(s.oy + s.oh * 0.5 + s.ovy * 0.14, boss.ceilingY + 8.0, boss.waterLineY + 56.0)
                outLG2 = s.oGrav
                SpawnSimShots(s, boss, move2, outAim2X, outAim2Y, outLG2, forceWaterSummon)
            end
            if (not fired1) or (beat >= 5 and not fired2) then
                s.bvx = s.bvx * 0.72
            elseif fired2 and move2 == BM.DASH_CHARGE and beat >= 10 then
                s.bvx = s.bvx * 0.45
            end
            s.bvy = Util.Min(s.bvy + PhysConst.GRAV_FALL * dt, PhysConst.MAX_FALL_SPEED)
            s.bx = Util.Clamp(s.bx + s.bvx * dt, minBX, maxBX)
            s.by = s.by + s.bvy * dt
            if s.by + s.bh > boss.floorY then s.by = boss.floorY - s.bh; s.bvy = 0.0 end
            StepSimOpponent(s, boss, map, dt, evasive, fired1, curTele)
            local bodyMove = (fired1 and (not fired2) and (move1 == BM.DASH_CHARGE or move1 == BM.METEOR_LEAP))
                          or (fired2 and (move2 == BM.DASH_CHARGE or move2 == BM.METEOR_LEAP))
            StepSimProj(s, map, dt, bodyMove, st)
        end

        local hitVal = (st.hitCount >= 2) and 4.35 or ((st.hitCount == 1) and 3.35 or (1.85 / (1.0 + st.minShotDist / 28.0)))
        local zoneVal = Util.Min(st.lanePressure, 2.0)
        if move1 == BM.SUMMON_MINIONS or move2 == BM.SUMMON_MINIONS then zoneVal = zoneVal + 0.65 end
        local risk = st.bossWasHit and 2.1 or 0.0
        if Util.Abs((s.ox + s.ow * 0.5) - (s.bx + s.bw * 0.5)) < 26.0 and s.oy + s.oh <= s.by + 8.0 and s.ovy >= 0.0 then
            risk = risk + 1.35
        end
        if (move1 == BM.DEPTH_CHARGE or move2 == BM.DEPTH_CHARGE) and (not s.oInWater) and (s.oy + s.oh) < boss.waterLineY - 12.0 then
            hitVal = hitVal * 0.35
        end
        return NET.wSoftHit * hitVal + NET.wLaneZone * zoneVal - NET.wBossRisk * risk, outAim2X, outAim2Y, outLG2
    end

    local function EvalCombo12(boss, target, role, map, entities, m1, aim1X, aim1Y, lg1, m2)
        local snap = BuildInitialSimSnap(boss, target, role, entities)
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

    local function ComputeLocalConv(boss, target, map, entities)
        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        local tCx, tCy = target.x + target.w * 0.5, target.y + target.h * 0.5
        local cTx = Util.FastFloor(((bCx + tCx) * 0.5) / TILE_SIZE)
        local cTy = Util.FastFloor(((bCy + tCy) * 0.5) / TILE_SIZE)
        if map.width >= 9 then cTx = Util.Clamp(cTx, 4, map.width - 5) end
        if map.height >= 7 then cTy = Util.Clamp(cTy, 3, map.height - 4) end
        local x0, y0 = cTx - 4, cTy - 3

        local p0, p1, p2, p3 = _p0, _p1, _p2, _p3
        for i = 1, 63 do p0[i] = 0; p1[i] = 0; p2[i] = 0; p3[i] = 0 end

        for gy = 0, 6 do
            local ty = y0 + gy
            local rowOff = gy * 9
            for gx = 0, 8 do
                local tx = x0 + gx
                local idx = rowOff + gx + 1
                if not map:InBounds(tx, ty) then
                    p0[idx] = 2
                else
                    local b = map:GetBase(tx, ty)
                    if b == Tile.ONEWAY then p0[idx] = 1
                    elseif map:IsSolidFor(tx, ty, 0, 1) then p0[idx] = 2 end
                    if b == Tile.CURRENT_R then p1[idx] = 3
                    elseif b == Tile.CURRENT_L then p1[idx] = 1
                    elseif map:IsWater(tx, ty, Abil.kSwim) then p1[idx] = 2 end
                    if b == Tile.SPIKE_UP then p2[idx] = 2
                    elseif b == Tile.SPIKE_DOWN then p2[idx] = -2 end
                end
            end
        end

        local tgx = Util.FastFloor(tCx / TILE_SIZE) - x0
        local tgy = Util.FastFloor(tCy / TILE_SIZE) - y0
        if tgx >= 0 and tgx < 9 and tgy >= 0 and tgy < 7 then p3[tgy * 9 + tgx + 1] = 3 end
        local bgx = Util.FastFloor(bCx / TILE_SIZE) - x0
        local bgy = Util.FastFloor(bCy / TILE_SIZE) - y0
        if bgx >= 0 and bgx < 9 and bgy >= 0 and bgy < 7 then p3[bgy * 9 + bgx + 1] = -3 end

        local threatDx, threatDy, threatLow, hasThreat = 0.0, 0.0, false, false
        local bestThreatDist = 9999.0

        for i = 1, entities.activeCount do
            local id = entities.denseList[i]
            if entities.active[id] and (entities.flags[id] & EFlag.SQUASHED) == 0 then
                local ex = entities.posX[id] + entities.w[id] * 0.5
                local ey = entities.posY[id] + entities.h[id] * 0.5
                local egx = Util.FastFloor(ex / TILE_SIZE) - x0
                local egy = Util.FastFloor(ey / TILE_SIZE) - y0
                local isThreat = (entities.kind[id] == EntKind.PLAYER_SHOT)

                if entities.kind[id] == EntKind.BOSS_SHOT and (entities.flags[id] & EFlag.BOSS_BARRIER) ~= 0 then
                    if egx >= 0 and egx < 9 then
                        local ysRaw = Util.FastFloor(entities.posY[id] / TILE_SIZE) - y0
                        local yeRaw = Util.FastFloor((entities.posY[id] + entities.h[id]) / TILE_SIZE) - y0
                        if yeRaw >= 0 and ysRaw <= 6 then
                            local ys = Util.Clamp(ysRaw, 0, 6)
                            local ye = Util.Clamp(yeRaw, 0, 6)
                            for gy = ys, ye do p2[gy * 9 + egx + 1] = 3 end
                        end
                    end
                end
                if egx >= 0 and egx < 9 and egy >= 0 and egy < 7 then
                    local idx = egy * 9 + egx + 1
                    p3[idx] = Util.Clamp(p3[idx] + (isThreat and 2 or -1), -4, 4)
                end
                if isThreat then
                    local ddx, ddy = ex - bCx, ey - bCy
                    if Util.Abs(ddx) < 155.0 and Util.Abs(ddy) < 68.0 and (ddx * entities.velX[id] < 24.0) then
                        local d = Util.Abs(ddx) + Util.Abs(ddy) * 0.7
                        if d < bestThreatDist then
                            bestThreatDist = d
                            hasThreat = true
                            threatDx, threatDy = ddx, ddy
                            threatLow = (ey >= bCy - 14.0 and ey <= boss.floorY + 8.0 and Util.Abs(entities.velX[id]) > 25.0)
                        end
                    end
                end
            end
        end

        local patches = _patches
        local dw = _dw
        local sDw = NET.sDw
        for c = 1, 4 do
            local kw, kb, pc, dc = NET.dwW[c], NET.dwB[c], patches[c], dw[c]
            for y = 0, 4 do
                local r0, r1, r2 = y * 9, (y + 1) * 9, (y + 2) * 9
                local dyOff = y * 7
                for x = 0, 6 do
                    local acc = kb
                        + pc[r0 + x + 1] * kw[1] + pc[r0 + x + 2] * kw[2] + pc[r0 + x + 3] * kw[3]
                        + pc[r1 + x + 1] * kw[4] + pc[r1 + x + 2] * kw[5] + pc[r1 + x + 3] * kw[6]
                        + pc[r2 + x + 1] * kw[7] + pc[r2 + x + 2] * kw[8] + pc[r2 + x + 3] * kw[9]
                    dc[dyOff + x + 1] = ReLU(acc * sDw)
                end
            end
        end

        local sPw = NET.sPw
        local d1, d2, d3, d4 = dw[1], dw[2], dw[3], dw[4]
        for oc = 1, 8 do
            local pw = NET.pwW[oc]
            local w0, w1, w2, w3, b = pw[1] * sPw, pw[2] * sPw, pw[3] * sPw, pw[4] * sPw, NET.pwB[oc] * sPw
            local sum = 0.0
            for y = 0, 4 do
                local dyOff = y * 7
                for x = 0, 6 do
                    local idx = dyOff + x + 1
                    local v = ReLU(b + d1[idx] * w0 + d2[idx] * w1 + d3[idx] * w2 + d4[idx] * w3)
                    if oc <= 4 then
                        sum = sum + v
                    elseif oc <= 6 then
                        if x >= 4 then sum = sum + v elseif x <= 2 then sum = sum - v end
                    else
                        if y <= 1 then sum = sum + v elseif y >= 3 then sum = sum - v end
                    end
                end
            end
            local norm = (oc <= 4) and (1.0 / 35.0) or ((oc <= 6) and (1.0 / 15.0) or (1.0 / 14.0))
            boss.convFeat[oc] = HardTanh(sum * norm)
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
            for i = 1, 16 do
                local wz, wr, wg = NET.gruWz[i], NET.gruWr[i], NET.gruWg[i]
                local az, ar = NET.gruBz[i], NET.gruBr[i]
                for j = 1, 48 do
                    local cj = cat[j]
                    az = az + wz[j] * cj
                    ar = ar + wr[j] * cj
                end
                local z = HardSigmoid(az * sGru)
                local r = HardSigmoid(ar * sGru)
                local ag = NET.gruBg[i]
                for j = 1, 32 do ag = ag + wg[j] * x[j] end
                for j = 1, 16 do ag = ag + wg[32 + j] * (r * boss.gruH[j]) end
                newH[i] = (1.0 - z) * boss.gruH[i] + z * HardTanh(ag * sGru)
            end
            for i = 1, 16 do boss.gruH[i] = newH[i] end
        end

        local mlpIn = _nnMlpIn
        for i = 1, 16 do mlpIn[i] = boss.gruH[i]; mlpIn[16 + i] = x[8 + i] end
        local hid = _nnHid
        local sMlp = NET.sMlp
        for h = 1, 24 do
            local mw = NET.mlpW[h]
            local a = NET.mlpB[h]
            for j = 1, 32 do a = a + mw[j] * mlpIn[j] end
            hid[h] = ReLU(a * sMlp)
        end

        local sPos = NET.sPos
        local p0, p1 = NET.posB[1], NET.posB[2]
        local pw1, pw2 = NET.posW[1], NET.posW[2]
        for h = 1, 24 do p0 = p0 + pw1[h] * hid[h]; p1 = p1 + pw2[h] * hid[h] end
        boss.navVelCmd = HardTanh(p0 * sPos) * ((boss.arenaPhase >= 3) and 98.0 or 82.0)
        boss.navDodgeCmd = HardSigmoid(p1 * sPos)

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
            if fRow > 4 then
                map:SetBaseTile(midX - 1, fRow - 3, Tile.SPIKE_DOWN)
                map:SetBaseTile(midX,     fRow - 3, Tile.SPIKE_DOWN)
            end
        end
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
        local frontTx = Util.FastFloor((pCx + player.facing * 14.0) / TILE_SIZE)
        local belowTy = Util.FastFloor((player.y + player.h + 4.0) / TILE_SIZE)
        local edgeAhead = player.onGround and (not map:IsSolidFor(frontTx, belowTy, 0, player.gravDir)) and (not map:IsOneWay(frontTx, belowTy))
        local f3 = (edgeAhead or Util.Abs(pCy - boss.waterLineY) < 20.0) and 1.0 or 0.0
        local f4 = player.inWater and 1.0 or 0.0
        local behind = (dx * boss.facing < -4.0)
        local overhead = (player.gravDir < 0) or (pCy < bCy - 48.0 and Util.Abs(dx) < 60.0)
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
        -- 保持首领出招静音，仅保留阶段切换事件
        local ev = { didShiftPhase2 = false, didShiftPhase3 = false }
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
                         and (not player.inWater) and Util.Abs(pCy - bCy) < 42.0 and Util.Abs(pCx - bCx) < 190.0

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
                    if Util.Abs(ddx) < 88.0 and ddx * entities.velX[id] < 12.0 and ey >= bCy - 12.0 and ey <= self.floorY + 6.0 and Util.Abs(entities.velX[id]) > 25.0 then
                        _, threatDx, threatDy, threatLow, hasThreat = RunHybridNetworkStep(self, player, map, entities, false, false)
                        break
                    end
                end
            end
        end

        self.vy = Util.Min(self.vy + PhysConst.GRAV_FALL * dt, PhysConst.MAX_FALL_SPEED)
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
            if Util.Abs(pCx - bCx) < 34.0 and (player.y + player.h) < self.y + 4.0 then
                targetVx = (pCx >= bCx) and -96.0 or 96.0
            end
            self.vx = self.vx * 0.72 + targetVx * 0.28

            local reactDodge = hasThreat and threatLow and Util.Abs(threatDx) < 84.0 and self.navDodgeCmd >= NET.wDodgeThresh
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

                local preScores = {}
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

                local topCands = {}
                for k = 1, 3 do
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

                if self.arenaPhase >= 3 then
                    for k = 1, 3 do
                        local m1 = topCands[k]
                        local a1X, a1Y, lg1, mir1 = baseAimX, baseAimY, player.gravDir, false
                        if (role.abil & Abil.kFlipGrav) ~= 0 and (m1 == BM.ANTI_AIR_ARC or m1 == BM.CEILING_BEAM or m1 == BM.ARENA_LOCKDOWN) then
                            local sDir = EvalCandidate12(self, player, role, map, entities, m1, baseAimX, baseAimY, player.gravDir)
                            local sMir = EvalCandidate12(self, player, role, map, entities, m1, mirrorAimX, mirrorAimY, mirrorGrav)
                            if sMir > sDir then a1X, a1Y, lg1, mir1 = mirrorAimX, mirrorAimY, mirrorGrav, true end
                        end
                        local f1, f2 = GetComboFollowUps(m1, player.inWater, (role.abil & Abil.kFlipGrav) ~= 0, activeMinions)
                        local fUps = { f1, f2 }
                        for j = 1, 2 do
                            local m2 = fUps[j]
                            if m2 ~= m1 then
                                local cScore, a2X, a2Y, lg2 = EvalCombo12(self, player, role, map, entities, m1, a1X, a1Y, lg1, m2)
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
                    for k = 1, 3 do
                        local m = topCands[k]
                        local rScore = EvalCandidate12(self, player, role, map, entities, m, baseAimX, baseAimY, player.gravDir)
                        local total = preScores[m] + NET.wRollout * rScore
                        if total > bestFinal then
                            bestFinal = total; bestM = m; bestAimX = baseAimX; bestAimY = baseAimY
                            bestLockGrav = player.gravDir; bestMirror = false
                        end
                        if (role.abil & Abil.kFlipGrav) ~= 0 and (m == BM.ANTI_AIR_ARC or m == BM.CEILING_BEAM or m == BM.ARENA_LOCKDOWN) then
                            local rMir = EvalCandidate12(self, player, role, map, entities, m, mirrorAimX, mirrorAimY, mirrorGrav)
                            local totalMir = preScores[m] + NET.wRollout * rMir
                            if totalMir > bestFinal then
                                bestFinal = totalMir; bestM = m; bestAimX = mirrorAimX; bestAimY = mirrorAimY
                                bestLockGrav = mirrorGrav; bestMirror = true
                            end
                        elseif k == 1 and (m == BM.ANTI_AIR_ARC or m == BM.CEILING_BEAM or m == BM.METEOR_LEAP) then
                            local altX, altY = PredictPos3Role(self, player, role, 0.52)
                            local rAlt = EvalCandidate12(self, player, role, map, entities, m, altX, altY, player.gravDir)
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
                    local lead = (player.vx >= 0.0) and 24.0 or -24.0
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
                    elseif self.arenaPhase == 2 then doCombo = (rng:NextInt(2) == 0) end
                end
                if doCombo then
                    local nextM = self.queuedComboMove
                    local nextAimX, nextAimY = self.queuedComboAimX, self.queuedComboAimY
                    local nextLG = self.queuedLockdownGrav
                    if nextM >= BM.COUNT or nextM == self.currentMove then
                        local f1, f2 = GetComboFollowUps(self.currentMove, player.inWater, (role.abil & Abil.kFlipGrav) ~= 0, CountArenaMinions(entities))
                        local lx, ly = PredictPos3Role(self, player, role, 0.28 * self.aimLeadScale)
                        local s1 = EvalCandidate12(self, player, role, map, entities, f1, lx, ly, player.gravDir)
                        local s2 = EvalCandidate12(self, player, role, map, entities, f2, lx, ly, player.gravDir)
                        nextM = (s2 > s1) and f2 or f1
                        nextAimX, nextAimY, nextLG = lx, ly, player.gravDir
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
