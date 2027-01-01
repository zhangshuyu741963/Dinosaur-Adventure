#pragma once

#include "core/types.hpp"
#include "ability/ability.hpp"
#include "world/tile.hpp"
#include <cstdint>
#include <cstring>

namespace dino {

enum PuzzleMode : uint8_t {
    PUZ_NONE       = 0,
    PUZ_SEQUENCE   = 1,
    PUZ_3SAT       = 2,
    PUZ_SUBSET_SUM = 3
};

struct SignPost {
    int16_t tx      = 0;
    int16_t ty      = 0;
    uint8_t textIdx = 0;
};

struct TileMap {
    int width  = 0;
    int height = 0;

    char name[48]     = {};
    char themeTag[32] = {};
    uint8_t themeId   = 0;
    bool    isBossArena = false;

    int    spawnTileX    = 2;
    int    spawnTileY    = 10;
    int8_t initGravDir   = 1;
    bool   initFlooded   = false;

    bool    floodActive      = false;
    bool    currentsReversed = false;
    bool    toggleChannelB   = false; // false: Gate A closed / Gate B open; true: inverse
    float   delayTimer       = 0.0f;
    bool    delayTriggered   = false;
    bool    delayCompleted   = false;

    PuzzleMode puzzleMode    = PUZ_NONE;
    uint8_t seqExpected[3]   = {1, 2, 0};
    uint8_t seqProgress      = 0;
    uint8_t satMask          = 0; // Bits 0..2 (3-SAT) or 0..4 (Subset-Sum)
    uint8_t subsetTarget     = 13;
    bool    puzzleSolved     = false;

    uint8_t baseTiles[MAX_MAP_TILES];
    uint8_t dynState[MAX_MAP_TILES];

    uint8_t gemPresentBits[COLLECT_BITSET_BYTES];
    uint8_t gemMetaMap[MAX_MAP_TILES]; // Packed: bits[7..6]=kind (0..3), bits[5..0]=gemIdx (0..63)
    int     totalGems = 0;

    uint16_t activeBounceTiles[16];
    uint8_t  activeBounceCount = 0;

    SignPost signs[12];
    uint8_t  signCount = 0;

    uint32_t visualVersion = 1;

    void Clear() noexcept {
        width = 0; height = 0;
        name[0] = '\0'; themeTag[0] = '\0';
        themeId = 0; isBossArena = false;
        spawnTileX = 2; spawnTileY = 10;
        initGravDir = 1; initFlooded = false;
        floodActive = false; currentsReversed = false; toggleChannelB = false;
        delayTimer = 0.0f; delayTriggered = false; delayCompleted = false;
        puzzleMode = PUZ_NONE;
        seqExpected[0] = 1; seqExpected[1] = 2; seqExpected[2] = 0;
        seqProgress = 0; satMask = 0; subsetTarget = 13; puzzleSolved = false;
        std::memset(baseTiles, TILE_EMPTY, sizeof(baseTiles));
        std::memset(dynState, DYN_INTACT, sizeof(dynState));
        std::memset(gemPresentBits, 0, sizeof(gemPresentBits));
        std::memset(gemMetaMap, 0, sizeof(gemMetaMap));
        totalGems = 0;
        activeBounceCount = 0;
        signCount = 0;
        ++visualVersion;
    }

    inline void AddSign(int tx, int ty, uint8_t textIdx) noexcept {
        if (signCount < 12) {
            signs[signCount++] = {static_cast<int16_t>(tx), static_cast<int16_t>(ty), textIdx};
        }
    }

    inline int FindNearbySign(float px, float py, int currentSignIdx = -1) const noexcept {
        for (uint8_t i = 0; i < signCount; ++i) {
            float sx = static_cast<float>(signs[i].tx * TILE_SIZE + 8);
            float sy = static_cast<float>(signs[i].ty * TILE_SIZE + 8);
            float dx = px - sx; if (dx < 0.0f) dx = -dx;
            float dy = py - sy; if (dy < 0.0f) dy = -dy;
            bool isActive = (currentSignIdx == static_cast<int>(signs[i].textIdx));
            if (dx <= (isActive ? 30.0f : 26.0f) && dy <= (isActive ? 28.0f : 24.0f)) {
                return static_cast<int>(signs[i].textIdx);
            }
        }
        return -1;
    }

    inline void SetBaseTile(int tx, int ty, TileId tid) noexcept {
        if (!InBounds(tx, ty)) return;
        baseTiles[ty * width + tx] = static_cast<uint8_t>(tid);
        ++visualVersion;
    }

    inline bool InBounds(int tx, int ty) const noexcept {
        return tx >= 0 && tx < width && ty >= 0 && ty < height;
    }

    inline int Index(int tx, int ty) const noexcept { return ty * width + tx; }

    inline uint8_t GetBase(int tx, int ty) const noexcept {
        if (tx < 0 || tx >= width) return TILE_BOUNDARY;
        if (ty < 0) return TILE_EMPTY;
        if (ty >= height) return TILE_EMPTY;
        return baseTiles[ty * width + tx];
    }

    inline uint8_t GetDyn(int tx, int ty) const noexcept {
        if (!InBounds(tx, ty)) return DYN_INTACT;
        return dynState[ty * width + tx];
    }

    // 3-SAT (Level 4): unique solution X1=1, X2=0, X3=1.
    inline bool Eval3SatClause(int c) const noexcept {
        bool x1 = (satMask & 1u) != 0;
        bool x2 = (satMask & 2u) != 0;
        bool x3 = (satMask & 4u) != 0;
        switch (c) {
            case 0: return x1 || x2;
            case 1: return (!x1) || x3;
            case 2: return (!x2) || (!x3);
            case 3: return x1 && (!x2 || x3) && x3;
            default: return true;
        }
    }

    inline bool Is3SatSatisfied() const noexcept {
        return Eval3SatClause(0) && Eval3SatClause(1) && Eval3SatClause(2) && Eval3SatClause(3);
    }

    // Subset-Sum (Level 5): weights {2, 4, 5, 7, 9}, target 13.
    static constexpr uint8_t kSubsetWeights[5] = {2, 4, 5, 7, 9};

    inline int CurrentSubsetSum() const noexcept {
        int s = 0;
        for (int i = 0; i < 5; ++i) {
            if (satMask & (1u << i)) s += kSubsetWeights[i];
        }
        return s;
    }

    inline bool IsDryBasinBubble(int tx, int ty) const noexcept {
        if (floodActive) return false;
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(width) ||
            static_cast<unsigned>(ty) >= static_cast<unsigned>(height)) return false;
        if (baseTiles[ty * width + tx] != TILE_BUBBLE) return false;
        return ty > 0 && baseTiles[(ty - 1) * width + tx] == TILE_FLOOD_ZONE;
    }

    inline bool IsDrainedFloodTile(int tx, int ty) const noexcept {
        if (floodActive) return false;
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(width) ||
            static_cast<unsigned>(ty) >= static_cast<unsigned>(height)) return false;
        return baseTiles[ty * width + tx] == TILE_FLOOD_ZONE;
    }

    // 38-byte compile-time classification LUTs: 0=never, 1=always, 2=conditional/dynamic.
    static constexpr uint8_t kSolidClass[TILE_COUNT] = {
        /* 0 EMPTY */        0, /* 1 SOLID */        1, /* 2 GRASS */        1, /* 3 ONEWAY */       0,
        /* 4 BRICK */        2, /* 5 QBLOCK */       1, /* 6 WATER */        0, /* 7 CURRENT_R */    0,
        /* 8 CURRENT_L */    0, /* 9 CURRENT_U */    0, /* 10 WATER_GRATE */ 2, /* 11 FLIP_FLOOR */  1,
        /* 12 FLIP_CEIL */   1, /* 13 SPIKE_UP */    1, /* 14 SPIKE_DOWN */  1, /* 15 GATE */        2,
        /* 16 GATE_B */      2, /* 17 SWITCH_FLOOR */1, /* 18 SWITCH_CEIL */ 1, /* 19 SWITCH_TOGGLE*/1,
        /* 20 VALVE */       1, /* 21 DELAY_PAD */   1, /* 22 RUNE_SW_1 */   1, /* 23 RUNE_SW_2 */   1,
        /* 24 RUNE_SW_3 */   1, /* 25 RUNE_SW_4 */   1, /* 26 RUNE_SW_5 */   1, /* 27 CLUE_WALL */   0,
        /* 28 FLOOD_ZONE */  0, /* 29 BUBBLE */      2, /* 30 CHECKPOINT */  0, /* 31 GOAL */        0,
        /* 32 SHOWCASE */    0, /* 33 BOUNDARY */    1, /* 34 GATE_PUZZLE */ 2, /* 35 SHOOT_TARGET */1,
        /* 36 SIGN */        0, /* 37 SECRET_GOAL */ 0
    };

    static constexpr uint8_t kDirectWaterClass[TILE_COUNT] = {
        /* 0..5 */  0, 0, 0, 0, 0, 0,
        /* 6..10 */ 1, 1, 1, 1, 1,
        /* 11..27*/ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        /* 28..29*/ 2, 2,
        /* 30..37*/ 0, 0, 0, 0, 0, 0, 0, 0
    };

    static constexpr uint8_t kWaterClass[TILE_COUNT] = {
        /* 0..2 */  0, 0, 0,
        /* 3 ONEWAY */ 2,
        /* 4..5 */  0, 0,
        /* 6..9 */  1, 1, 1, 1,
        /* 10 WATER_GRATE */ 2,
        /* 11..27*/ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        /* 28..29*/ 2, 2,
        /* 30..37*/ 0, 0, 0, 0, 0, 0, 0, 0
    };

    inline bool IsSolidFor(int tx, int ty, uint32_t actorAbil, int8_t gravDir) const noexcept {
        (void)gravDir;
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(width)) return true;
        if (static_cast<unsigned>(ty) >= static_cast<unsigned>(height)) return false;
        const int idx = ty * width + tx;
        const uint8_t t = baseTiles[idx];
        const uint8_t sc = kSolidClass[t];
        if (sc <= 1u) return sc != 0u;
        if (t == TILE_GATE)        return !IsGateOpen(dynState[idx]);
        if (t == TILE_GATE_B)      return toggleChannelB;
        if (t == TILE_BRICK)       return dynState[idx] != DYN_BROKEN;
        if (t == TILE_WATER_GRATE) return (actorAbil & kSwim) == 0;
        if (t == TILE_GATE_PUZZLE) return !(puzzleSolved || delayCompleted || IsGateOpen(dynState[idx]));
        return IsDryBasinBubble(tx, ty); // TILE_BUBBLE
    }

    inline bool IsSolid(int tx, int ty, uint32_t actorAbil) const noexcept {
        return IsSolidFor(tx, ty, actorAbil, 1);
    }

    inline bool IsOneWay(int tx, int ty) const noexcept {
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(width) ||
            static_cast<unsigned>(ty) >= static_cast<unsigned>(height)) return false;
        return baseTiles[ty * width + tx] == TILE_ONEWAY;
    }

    inline bool IsDirectWater(int tx, int ty) const noexcept {
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(width) ||
            static_cast<unsigned>(ty) >= static_cast<unsigned>(height)) return false;
        const uint8_t t = baseTiles[ty * width + tx];
        const uint8_t wc = kDirectWaterClass[t];
        if (wc <= 1u) return wc != 0u;
        if (t == TILE_FLOOD_ZONE) return floodActive;
        return !IsDryBasinBubble(tx, ty); // TILE_BUBBLE
    }

    // Returns true if a TILE_ONEWAY wooden platform sits inside water / an active flood zone:
    // either directly below flooded water, or part of a contiguous '-' span flanked on both sides by water.
    inline bool IsSubmergedOneway(int tx, int ty) const noexcept {
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(width) ||
            static_cast<unsigned>(ty) >= static_cast<unsigned>(height)) return false;
        const uint8_t* row = baseTiles + ty * width;
        if (row[tx] != TILE_ONEWAY) return false;
        if (IsDirectWater(tx, ty - 1)) return true;
        int lx = tx - 1;
        while (lx >= 0 && row[lx] == TILE_ONEWAY) --lx;
        if (!IsDirectWater(lx, ty)) return false;
        int rx = tx + 1;
        while (rx < width && row[rx] == TILE_ONEWAY) ++rx;
        return IsDirectWater(rx, ty);
    }

    // Returns true if a TILE_ONEWAY span lies inside a drained TILE_FLOOD_ZONE basin
    // (either directly below a drained zone, or flanked on both sides by drained zone tiles).
    inline bool IsDrainedBasinOneway(int tx, int ty) const noexcept {
        if (floodActive) return false;
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(width) ||
            static_cast<unsigned>(ty) >= static_cast<unsigned>(height)) return false;
        const uint8_t* row = baseTiles + ty * width;
        if (row[tx] != TILE_ONEWAY) return false;
        if (ty > 0 && baseTiles[(ty - 1) * width + tx] == TILE_FLOOD_ZONE) return true;
        int lx = tx - 1;
        while (lx >= 0 && row[lx] == TILE_ONEWAY) --lx;
        if (lx < 0 || row[lx] != TILE_FLOOD_ZONE) return false;
        int rx = tx + 1;
        while (rx < width && row[rx] == TILE_ONEWAY) ++rx;
        return rx < width && row[rx] == TILE_FLOOD_ZONE;
    }

    inline bool IsWater(int tx, int ty, uint32_t actorAbil) const noexcept {
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(width) ||
            static_cast<unsigned>(ty) >= static_cast<unsigned>(height)) return false;
        const uint8_t t = baseTiles[ty * width + tx];
        const uint8_t wc = kWaterClass[t];
        if (wc <= 1u) return wc != 0u;
        if (t == TILE_WATER_GRATE) return (actorAbil & kSwim) != 0;
        if (t == TILE_FLOOD_ZONE)  return floodActive;
        if (t == TILE_ONEWAY)      return IsSubmergedOneway(tx, ty);
        return !IsDryBasinBubble(tx, ty); // TILE_BUBBLE
    }

    inline bool IsFlipPad(int tx, int ty) const noexcept {
        return IsTileFlipPad(GetBase(tx, ty));
    }

    // Directional spike floor/ceiling hazard query (used by enemy edge avoidance & BFS support checks).
    // Returns true if standing on the tile's gravity-aligned surface would hit its pointed tips.
    inline bool IsLethalSpike(int tx, int ty, int8_t gravDir) const noexcept {
        uint8_t t = GetBase(tx, ty);
        if (t == TILE_SPIKE_UP)   return gravDir > 0;
        if (t == TILE_SPIKE_DOWN) return gravDir < 0;
        return false;
    }

    // Returns true when entering a spike from its pointed tip face (top of 'A', bottom of 'V'); back and sides are safe.
    inline bool IsLethalSpike(
        int tx, int ty,
        float prevX, float prevY,
        float curX,  float curY,
        float w,     float h
    ) const noexcept {
        uint8_t t = GetBase(tx, ty);
        if (t != TILE_SPIKE_UP && t != TILE_SPIKE_DOWN) return false;

        const float tileL = static_cast<float>(tx * TILE_SIZE);
        const float tileR = tileL + static_cast<float>(TILE_SIZE);
        const float tileT = static_cast<float>(ty * TILE_SIZE);
        const float tileB = tileT + static_cast<float>(TILE_SIZE);

        if (curX + w - 1.0f <= tileL || curX + 1.0f >= tileR) return false;

        const bool prevWasBeside = ((prevX + w <= tileL + 1.0f) || (prevX >= tileR - 1.0f)) &&
                                   (prevY + h > tileT + 1.0f) && (prevY < tileB - 1.0f);
        if (prevWasBeside) return false;

        if (t == TILE_SPIKE_UP) {
            const float prevBottom = prevY + h;
            const float curBottom  = curY + h;
            if (!(prevBottom <= tileT + 2.0f && curBottom >= tileT - 0.5f && curY >= prevY)) return false;
            float tHit = 1.0f;
            if (curBottom > prevBottom && prevBottom < tileT) {
                tHit = (tileT - prevBottom) / (curBottom - prevBottom);
                if (tHit < 0.0f) tHit = 0.0f;
                else if (tHit > 1.0f) tHit = 1.0f;
            }
            const float hitX = prevX + (curX - prevX) * tHit;
            return (hitX + w - 1.0f > tileL) && (hitX + 1.0f < tileR);
        }
        const float prevTop = prevY;
        const float curTop  = curY;
        if (!(prevTop >= tileB - 2.0f && curTop <= tileB + 0.5f && curY <= prevY)) return false;
        float tHit = 1.0f;
        if (curTop < prevTop && prevTop > tileB) {
            tHit = (prevTop - tileB) / (prevTop - curTop);
            if (tHit < 0.0f) tHit = 0.0f;
            else if (tHit > 1.0f) tHit = 1.0f;
        }
        const float hitX = prevX + (curX - prevX) * tHit;
        return (hitX + w - 1.0f > tileL) && (hitX + 1.0f < tileR);
    }

    // O(1) Bitset collectible queries
    inline bool HasGem(int tx, int ty) const noexcept {
        if (!InBounds(tx, ty)) return false;
        int idx = ty * width + tx;
        return (gemPresentBits[idx >> 3] & (1u << (idx & 7))) != 0;
    }

    inline uint8_t GetGemKind(int idx) const noexcept {
        return static_cast<uint8_t>(gemMetaMap[idx] >> 6);
    }

    inline void SetGem(int tx, int ty, uint8_t gemIdx, uint8_t kind) noexcept {
        if (!InBounds(tx, ty)) return;
        int idx = ty * width + tx;
        gemPresentBits[idx >> 3] |= static_cast<uint8_t>(1u << (idx & 7));
        gemMetaMap[idx] = static_cast<uint8_t>(((kind & 3u) << 6) | (gemIdx & 63u));
    }

    inline uint8_t CollectGem(int tx, int ty) noexcept {
        if (!InBounds(tx, ty)) return 0xFF;
        int idx = ty * width + tx;
        uint8_t mask = static_cast<uint8_t>(1u << (idx & 7));
        if ((gemPresentBits[idx >> 3] & mask) == 0) return 0xFF;
        gemPresentBits[idx >> 3] &= static_cast<uint8_t>(~mask);
        return static_cast<uint8_t>(gemMetaMap[idx] & 63u);
    }

    // Opens/closes all TILE_GATE within +-radiusX columns.
    // Permanent opens (from one-shot S/T switches) write DYN_GATE_PERM_OPEN so K phase toggles never slam them shut.
    inline void SetNearbyGates(int sx, int radiusX, bool open, bool permanent = false) noexcept {
        int x0 = (sx - radiusX < 0) ? 0 : (sx - radiusX);
        int x1 = (sx + radiusX >= width) ? (width - 1) : (sx + radiusX);
        uint8_t st = permanent ? DYN_GATE_PERM_OPEN : (open ? DYN_GATE_OPEN : DYN_INTACT);
        for (int y = 0; y < height; ++y) {
            int row = y * width;
            for (int x = x0; x <= x1; ++x) {
                if (baseTiles[row + x] == TILE_GATE) {
                    if (!permanent && dynState[row + x] == DYN_GATE_PERM_OPEN) continue;
                    dynState[row + x] = st;
                }
            }
        }
    }

    inline void SyncGlobalSwitchIndicators(uint8_t tileKind, bool on) noexcept {
        const uint8_t st = on ? DYN_SWITCH_ON : DYN_INTACT;
        const int total = width * height;
        for (int i = 0; i < total; ++i) {
            if (baseTiles[i] == tileKind) dynState[i] = st;
        }
    }

    // Returns: 0=none, 1=brick broke, 2=qblock weapon, 3=switch/gate,
    // 4=brick bump, 5=valve, 6=puzzle solved, 7=seq wrong, 8=current reversed, 9=toggle A/B.
    inline int TriggerTileAction(int tx, int ty, uint32_t actorAbil, int8_t gravDir, bool fromProjectile = false) noexcept {
        if (!InBounds(tx, ty)) return 0;
        int idx = ty * width + tx;
        uint8_t t = baseTiles[idx];
        uint8_t& d = dynState[idx];

        if (t == TILE_BRICK && !fromProjectile) {
            if (d == DYN_BROKEN) return 0;
            if (actorAbil & kCarry) {
                if (d == DYN_INTACT) {
                    if (activeBounceCount < 16) {
                        d = DYN_BOUNCE_MAX;
                        AddActiveBounce(static_cast<uint16_t>(idx));
                    } else {
                        d = DYN_BROKEN;
                    }
                    ++visualVersion;
                    return 1;
                }
            } else if (d == DYN_INTACT) {
                return 4;
            }
            return 0;
        }
        if (t == TILE_QBLOCK && !fromProjectile) {
            if (d == DYN_INTACT) {
                if (activeBounceCount < 16) {
                    d = DYN_BOUNCE_MAX;
                    AddActiveBounce(static_cast<uint16_t>(idx));
                } else {
                    d = DYN_SPENT;
                }
                ++visualVersion;
                return 2;
            }
            return 0;
        }
        if (t == TILE_SWITCH_FLOOR && (gravDir > 0 || fromProjectile)) {
            if (d == DYN_INTACT) {
                d = DYN_SPENT;
                SetNearbyGates(tx, 26, true, true);
                ++visualVersion;
                return 3;
            }
            return 0;
        }
        if (t == TILE_SWITCH_CEIL && (actorAbil & kFlipGrav) && (gravDir < 0 || fromProjectile)) {
            if (d == DYN_INTACT) {
                d = DYN_SPENT;
                SetNearbyGates(tx, 26, true, true);
                ++visualVersion;
                return 3;
            }
            return 0;
        }
        if (t == TILE_SWITCH_TOGGLE) {
            toggleChannelB = !toggleChannelB;
            SyncGlobalSwitchIndicators(TILE_SWITCH_TOGGLE, toggleChannelB);
            SetNearbyGates(tx, 32, toggleChannelB, false);
            ++visualVersion;
            return 9;
        }
        if (t == TILE_VALVE) {
            floodActive = !floodActive;
            SyncGlobalSwitchIndicators(TILE_VALVE, floodActive);
            ++visualVersion;
            return 5;
        }
        if (t == TILE_SHOOT_TARGET) {
            (void)fromProjectile;
            currentsReversed = !currentsReversed;
            SyncGlobalSwitchIndicators(TILE_SHOOT_TARGET, currentsReversed);
            ++visualVersion;
            return 8;
        }
        if (IsTileRuneSwitch(t)) {
            int swId = static_cast<int>(t - TILE_RUNE_SW_1);
            if (puzzleMode == PUZ_SEQUENCE) {
                if (puzzleSolved) return 0;
                if (swId == seqExpected[seqProgress]) {
                    d = DYN_SWITCH_ON;
                    ++seqProgress;
                    ++visualVersion;
                    if (seqProgress >= 3) {
                        puzzleSolved = true;
                        return 6;
                    }
                    return 3;
                } else {
                    seqProgress = 0;
                    for (int k = 0; k < width * height; ++k) {
                        if (IsTileRuneSwitch(baseTiles[k])) dynState[k] = DYN_INTACT;
                    }
                    ++visualVersion;
                    return 7;
                }
            } else if (puzzleMode == PUZ_3SAT && swId < 3) {
                satMask ^= static_cast<uint8_t>(1u << swId);
                d = (satMask & (1u << swId)) ? DYN_SWITCH_ON : DYN_INTACT;
                bool solvedNow = Is3SatSatisfied();
                bool firstSolve = (!puzzleSolved && solvedNow);
                // Latch open once solved so later toggles never lock the gate again.
                if (solvedNow) puzzleSolved = true;
                ++visualVersion;
                return firstSolve ? 6 : 3;
            } else if (puzzleMode == PUZ_SUBSET_SUM && swId < 5) {
                satMask ^= static_cast<uint8_t>(1u << swId);
                d = (satMask & (1u << swId)) ? DYN_SWITCH_ON : DYN_INTACT;
                bool solvedNow = (CurrentSubsetSum() == subsetTarget);
                bool firstSolve = (!puzzleSolved && solvedNow);
                if (solvedNow) puzzleSolved = true;
                ++visualVersion;
                return firstSolve ? 6 : 3;
            }
        }
        return 0;
    }

    inline int TriggerBonk(int tx, int ty, uint32_t actorAbil, int8_t gravDir) noexcept {
        return TriggerTileAction(tx, ty, actorAbil, gravDir, false);
    }

    inline void TriggerDelayPad(int tx, int ty) noexcept {
        if (!InBounds(tx, ty)) return;
        if (!delayTriggered && !delayCompleted) {
            delayTriggered = true;
            delayTimer = 3.0f;
            dynState[Index(tx, ty)] = DYN_SWITCH_ON;
            ++visualVersion;
        }
    }

    inline void AddActiveBounce(uint16_t idx) noexcept {
        if (activeBounceCount < 16) activeBounceTiles[activeBounceCount++] = idx;
    }

    // Returns true on the tick the delayed mechanism finishes counting down.
    inline bool UpdateDynamicTiles(float dt = FIXED_DT) noexcept {
        int i = 0;
        while (i < activeBounceCount) {
            uint16_t idx = activeBounceTiles[i];
            uint8_t& d = dynState[idx];
            if (d > 1 && d <= DYN_BOUNCE_MAX) {
                --d;
                ++i;
            } else {
                d = (baseTiles[idx] == TILE_BRICK) ? DYN_BROKEN : DYN_SPENT;
                ++visualVersion;
                activeBounceTiles[i] = activeBounceTiles[--activeBounceCount];
            }
        }

        if (delayTriggered && !delayCompleted) {
            delayTimer -= dt;
            if (delayTimer <= 0.0f) {
                delayTimer = 0.0f;
                delayCompleted = true;
                ++visualVersion;
                return true;
            }
        }
        return false;
    }
};

} // namespace dino
