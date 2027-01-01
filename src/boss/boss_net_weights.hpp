#pragma once

#include <cstdint>

namespace dino {

// ============================================================================
// COMPACT QUANTIZED INT8 HYBRID BOSS AI NETWORK (~3.6 KB TOTAL IN .RODATA!)
// Architecture:
//   1. Local 9x7x4 Depthwise-Separable 2D Conv:
//        - 3x3 Depthwise (4 ch) -> 7x5x4 (ReLU)
//        - 1x1 Pointwise (4->8 ch) -> 7x5x8 (ReLU)
//        - Spatial & directional pooling -> convFeat[8]
//   2. 16-dim Micro-GRU Short-Term Memory (updated every 4 ticks & on decision):
//        - Input x[32] (8 conv + 12 kinematic/threat + 12 combat memory/intent)
//        - Hidden h[16] (64 B in BossState, HardSigmoid/HardTanh, zero expf/tanhf!)
//   3. Shared 24-dim ReLU MLP over [h[16], x[8..23]] (32 -> 24):
//        - Positioning/Dodge Head: 24 -> 3 (navMove, navDodge, navAggro)
//        - Move Prior & Aiming Head: 24 -> 10 (8 move priors + aimLeadDelta + aimOffsetY)
//
// Zero heap allocations, zero external dependencies, deterministic fixed-order math.
// ============================================================================
struct BossNetQuantized {
    static constexpr int CONV_IN_C  = 4;
    static constexpr int CONV_OUT_C = 8;
    static constexpr int IN_DIM     = 32;
    static constexpr int GRU_H      = 16;
    static constexpr int GRU_CAT    = IN_DIM + GRU_H; // 48
    static constexpr int MLP_IN     = 32;             // h[16] + x[8..23]
    static constexpr int MLP_H      = 24;
    static constexpr int POS_OUT    = 3;
    static constexpr int ACT_OUT    = 10;             // 8 move priors + 2 aim deltas

    // Layer dequantization scales (int8 value * scale -> float)
    float sDw;
    float sPw;
    float sGru;
    float sMlp;
    float sPos;
    float sAct;

    // 12-beat rollout & tactical fusion scalars (calibrated alongside network weights)
    float wNetPrior;
    float wRollout;
    float wSoftHit;
    float wLaneZone;
    float wBossRisk;
    float wDodgeThresh;

    // 1. Local 9x7x4 Depthwise-Separable Conv (80 B)
    int8_t dwW[CONV_IN_C][9];
    int8_t dwB[CONV_IN_C];
    int8_t pwW[CONV_OUT_C][CONV_IN_C];
    int8_t pwB[CONV_OUT_C];

    // 2. 16-dim Micro-GRU (2,352 B)
    int8_t gruWz[GRU_H][GRU_CAT];
    int8_t gruBz[GRU_H];
    int8_t gruWr[GRU_H][GRU_CAT];
    int8_t gruBr[GRU_H];
    int8_t gruWg[GRU_H][GRU_CAT];
    int8_t gruBg[GRU_H];

    // 3. Shared 32 -> 24 MLP (792 B)
    int8_t mlpW[MLP_H][MLP_IN];
    int8_t mlpB[MLP_H];

    // 4. Dual Heads: Positioning/Dodge (75 B) & Move/Aim (250 B)
    int8_t posW[POS_OUT][MLP_H];
    int8_t posB[POS_OUT];
    int8_t actW[ACT_OUT][MLP_H];
    int8_t actB[ACT_OUT];
};

static_assert(sizeof(BossNetQuantized) < 4096, "Quantized BossNet must stay under 4 KB!");

// Warm-start / evolution-calibrated default weights (defined in boss_net_weights_data.hpp or boss_ai.cpp)
extern const BossNetQuantized kDefaultBossNet;

} // namespace dino
