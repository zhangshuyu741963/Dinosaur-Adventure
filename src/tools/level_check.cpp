#include "core/types.hpp"
#include "ability/ability.hpp"
#include "world/tilemap.hpp"
#include "world/level_loader.hpp"
#include "entity/entity_pool.hpp"
#include "math/math_util.hpp"
#include "platform/platform.hpp"
#include <chrono>
#include <cstdio>
#include <cstring>

using namespace dino;

namespace {

// State-space BFS level self-checker simulating gates, flood zones, and puzzles:
//   - gateMask:   per-switch-radius Gate A equivalence classes (S/T +-26, K +-32)
//   - floodState: TILE_FLOOD_ZONE toggled by TILE_VALVE ('v')
//   - puzState:   PUZ_NONE (0..1 delay pad), PUZ_SEQUENCE (0..3), PUZ_3SAT (0..8), PUZ_SUBSET_SUM (0..32)
constexpr int MAX_CELLS        = 4096; // >= 160 * 20 = 3200
constexpr int MAX_GATE_GROUPS  = 4;    // Up to 4 independent switch-controlled Gate A groups (16 masks)
constexpr int MAX_GATE_SWITCHES = 64;
constexpr int MAX_PUZ_STATES   = 33;   // 0..31 unsolved + 32 latched solved
constexpr int MAX_CHECK_STATES = 2097152;
constexpr int MAX_CHECK_EDGES  = 8000000;

static uint8_t  g_visited[MAX_CHECK_STATES];
static uint8_t  g_canReachGoal[MAX_CHECK_STATES];
static uint8_t  g_inQueue[MAX_CHECK_STATES];
static float    g_estTime[MAX_CHECK_STATES];
static int32_t  g_queue[MAX_CHECK_STATES];

static int32_t  g_revHead[MAX_CHECK_STATES];
static int32_t  g_revTo[MAX_CHECK_EDGES];
static int32_t  g_revNext[MAX_CHECK_EDGES];
static int32_t  g_edgeCount = 0;

static TileMap    g_map;
static EntityPool g_pool;
static int8_t     g_gateGroupOfCell[MAX_CELLS]; // -1 = unopenable, 0..MAX_GATE_GROUPS-1 = independent gate group bit

struct GateSwitchInfo {
    int     x;
    int     y;
    uint8_t type;
    uint8_t groupMask; // Bitmask of gate groups covered by this switch's radius
};

inline int NumPuzStatesFor(const TileMap& map) noexcept {
    switch (map.puzzleMode) {
        case PUZ_SEQUENCE:   return 4;  // seqProgress 0..3
        case PUZ_3SAT:       return 9;  // 0..7 unsolved satMask, 8 = latched solved
        case PUZ_SUBSET_SUM: return 33; // 0..31 unsolved satMask, 32 = latched solved
        default:             return 2;  // 0..1 (delay pad '@' completed)
    }
}

inline bool CheckRawPuzzleSatisfied(const TileMap& map, int rawMask) noexcept {
    if (map.puzzleMode == PUZ_3SAT) {
        bool x1 = (rawMask & 1) != 0;
        bool x2 = (rawMask & 2) != 0;
        bool x3 = (rawMask & 4) != 0;
        return (x1 || x2) && ((!x1) || x3) && ((!x2) || (!x3)) && (x1 && (!x2 || x3) && x3);
    }
    if (map.puzzleMode == PUZ_SUBSET_SUM) {
        int sum = 0;
        for (int i = 0; i < 5; ++i) {
            if (rawMask & (1 << i)) sum += TileMap::kSubsetWeights[i];
        }
        return sum == static_cast<int>(map.subsetTarget);
    }
    return false;
}

inline bool IsPuzzleSolvedInState(const TileMap& map, int puzState) noexcept {
    if (map.puzzleMode == PUZ_SEQUENCE)   return puzState == 3;
    if (map.puzzleMode == PUZ_3SAT)       return puzState == 8;
    if (map.puzzleMode == PUZ_SUBSET_SUM) return puzState == 32;
    return puzState != 0; // PUZ_NONE: unlocked by 3s delay pad '@'
}

inline int TransitionRuneState(const TileMap& map, int puzState, int swId, int& ioSolvedMask) noexcept {
    if (map.puzzleMode == PUZ_SEQUENCE) {
        if (puzState >= 3) return 3;
        if (swId == static_cast<int>(map.seqExpected[puzState])) return puzState + 1;
        return 0; // Wrong order resets progress.
    }
    if (map.puzzleMode == PUZ_3SAT && swId >= 0 && swId < 3) {
        // Match TileMap::puzzleSolved permanent latch once solved.
        if (puzState == 8) return 8;
        int nextMask = puzState ^ (1 << swId);
        if (CheckRawPuzzleSatisfied(map, nextMask)) {
            if (ioSolvedMask < 0) ioSolvedMask = nextMask;
            return 8;
        }
        return nextMask;
    }
    if (map.puzzleMode == PUZ_SUBSET_SUM && swId >= 0 && swId < 5) {
        if (puzState == 32) return 32;
        int nextMask = puzState ^ (1 << swId);
        if (CheckRawPuzzleSatisfied(map, nextMask)) {
            if (ioSolvedMask < 0) ioSolvedMask = nextMask;
            return 32;
        }
        return nextMask;
    }
    return puzState;
}

// Engine-parity water predicate matching TileMap::IsWater & IsSubmergedOneway.
inline bool IsDirectWaterBFS(const TileMap& map, int tx, int ty, int floodState) noexcept {
    uint8_t t = map.GetBase(tx, ty);
    if (t == TILE_FLOOD_ZONE) return floodState != 0;
    return IsTileWaterBase(t);
}

inline bool IsSubmergedOnewayBFS(const TileMap& map, int tx, int ty, int floodState) noexcept {
    if (map.GetBase(tx, ty) != TILE_ONEWAY) return false;
    if (IsDirectWaterBFS(map, tx, ty - 1, floodState)) return true;
    int lx = tx - 1;
    while (lx >= 0 && map.GetBase(lx, ty) == TILE_ONEWAY) --lx;
    int rx = tx + 1;
    while (rx < map.width && map.GetBase(rx, ty) == TILE_ONEWAY) ++rx;
    return IsDirectWaterBFS(map, lx, ty, floodState) || IsDirectWaterBFS(map, rx, ty, floodState);
}

inline bool IsTileWaterBFS(const TileMap& map, int tx, int ty, uint32_t abil, int floodState) noexcept {
    uint8_t t = map.GetBase(tx, ty);
    if (t == TILE_WATER_GRATE) return (abil & kSwim) != 0;
    if (t == TILE_FLOOD_ZONE)  return floodState != 0;
    if (t == TILE_ONEWAY)      return IsSubmergedOnewayBFS(map, tx, ty, floodState);
    return IsTileWaterBase(t);
}

inline bool TileSolidBFS(const TileMap& map, int tx, int ty, uint32_t abil, int8_t gravDir, int gateMask, int toggleB, int puzState) noexcept {
    (void)gravDir;
    uint8_t t = map.GetBase(tx, ty);
    if (t == TILE_GATE) {
        int idx = ty * map.width + tx;
        int8_t grp = (idx >= 0 && idx < MAX_CELLS) ? g_gateGroupOfCell[idx] : -1;
        return !(grp >= 0 && ((gateMask & (1 << grp)) != 0));
    }
    if (t == TILE_GATE_PUZZLE) return !IsPuzzleSolvedInState(map, puzState);
    if (t == TILE_GATE_B)      return toggleB != 0;
    if (t == TILE_WATER_GRATE) return (abil & kSwim) == 0;
    if (t == TILE_SPIKE_UP || t == TILE_SPIKE_DOWN) return true; // Solid block on back & side faces
    return (kTileProps[t] & TPROP_SOLID) != 0;
}

inline bool TilePassableCell(const TileMap& map, int tx, int ty, uint32_t abil, int8_t gravDir, int gateMask, int toggleB, int floodState, int puzState) noexcept {
    if (!map.InBounds(tx, ty)) return false;
    if (TileSolidBFS(map, tx, ty, abil, gravDir, gateMask, toggleB, puzState)) return false;
    if (!(abil & kSwim) && IsTileWaterBFS(map, tx, ty, abil, floodState)) return false;
    return true;
}

inline bool TileIsSupport(const TileMap& map, int tx, int ty, uint32_t abil, int8_t gravDir, int gateMask, int toggleB, int puzState) noexcept {
    uint8_t t = map.GetBase(tx, ty);
    if (t == TILE_SPIKE_UP)   return gravDir < 0; // Only flat bottom is safe support; top tips are lethal
    if (t == TILE_SPIKE_DOWN) return gravDir > 0; // Only flat top is safe support; bottom tips are lethal
    if (TileSolidBFS(map, tx, ty, abil, gravDir, gateMask, toggleB, puzState)) return true;
    if (gravDir > 0 && t == TILE_ONEWAY) return true;
    return false;
}

struct RoleCheckResult {
    bool    cleared         = false;
    bool    secretReachable = false;
    bool    puzzleProven    = false;
    bool    overflow        = false;
    bool    edgeOverflow    = false;
    int64_t requiredStates  = 0;
    int     solvedMask      = -1;
    float   estTimeSec      = 0.0f;
    int     softlockCells   = 0;
    bool    gotOwnGem       = false;
};

RoleCheckResult RunRoleBFS(const TileMap& map, const RoleDef& role, int roleIdx) noexcept {
    RoleCheckResult res;
    const int W = map.width;
    const int H = map.height;
    const int WH = W * H;
    if (WH <= 0 || WH > MAX_CELLS) {
        res.overflow = true;
        res.requiredStates = static_cast<int64_t>(WH);
        return res;
    }

    // Align with Game::LoadLevel: inverted-gravity maps auto-switch non-AntiGrav roles to AntiGrav.
    const bool autoAntiGrav = (map.initGravDir < 0) && ((role.abil & kFlipGrav) == 0);
    const RoleDef& effRole  = autoAntiGrav ? kRoles[2] : role;
    const int      effRIdx  = autoAntiGrav ? 2 : roleIdx;
    const uint32_t abil     = effRole.abil;

    const int numPuz = NumPuzStatesFor(map);

    bool hasValve = false;
    bool hasToggle = false;
    GateSwitchInfo switches[MAX_GATE_SWITCHES] = {};
    int swCount = 0;

    for (int y = 0; y < H; ++y) {
        for (int x = 0; x < W; ++x) {
            uint8_t t = map.GetBase(x, y);
            if (t == TILE_VALVE) hasValve = true;
            if (t == TILE_SWITCH_TOGGLE) hasToggle = true;
            if (t == TILE_SWITCH_FLOOR || t == TILE_SWITCH_CEIL || t == TILE_SWITCH_TOGGLE) {
                if (swCount < MAX_GATE_SWITCHES) {
                    switches[swCount++] = {x, y, t, 0u};
                } else {
                    res.overflow = true;
                    return res;
                }
            }
        }
    }

    // Build per-switch-radius Gate A equivalence groups (S/T: +-26, K: +-32).
    std::memset(g_gateGroupOfCell, -1, static_cast<size_t>(WH));
    uint64_t groupCovMasks[MAX_GATE_GROUPS] = {};
    int numGateGroups = 0;
    for (int y = 0; y < H; ++y) {
        for (int x = 0; x < W; ++x) {
            if (map.GetBase(x, y) != TILE_GATE) continue;
            uint64_t cov = 0ULL;
            for (int s = 0; s < swCount; ++s) {
                int rad = (switches[s].type == TILE_SWITCH_TOGGLE) ? 32 : 26;
                int dxSw = (x >= switches[s].x) ? (x - switches[s].x) : (switches[s].x - x);
                if (dxSw <= rad) cov |= (1ULL << s);
            }
            if (cov == 0ULL) continue; // Permanently closed gate
            int grp = -1;
            for (int g = 0; g < numGateGroups; ++g) {
                if (groupCovMasks[g] == cov) { grp = g; break; }
            }
            if (grp < 0) {
                if (numGateGroups >= MAX_GATE_GROUPS) {
                    res.overflow = true;
                    return res;
                }
                grp = numGateGroups++;
                groupCovMasks[grp] = cov;
            }
            g_gateGroupOfCell[y * W + x] = static_cast<int8_t>(grp);
        }
    }
    for (int g = 0; g < numGateGroups; ++g) {
        for (int s = 0; s < swCount; ++s) {
            if (groupCovMasks[g] & (1ULL << s)) {
                switches[s].groupMask |= static_cast<uint8_t>(1u << g);
            }
        }
    }

    auto findSwitchGroupMask = [&](int sx, int sy, uint8_t swType) noexcept -> int {
        for (int s = 0; s < swCount; ++s) {
            if (switches[s].x == sx && switches[s].y == sy && switches[s].type == swType) {
                return static_cast<int>(switches[s].groupMask);
            }
        }
        return 0;
    };

    const int numGateMasks  = 1 << numGateGroups;
    const int numFlood      = hasValve ? 2 : 1;
    const int numToggle     = hasToggle ? 2 : 1;
    const int initFlood     = map.initFlooded ? 1 : 0;
    const int startFIdx     = hasValve ? initFlood : 0;
    const int64_t tot64     = static_cast<int64_t>(WH) * 2 * numGateMasks * numToggle * numFlood * numPuz;

    if (tot64 <= 0 || tot64 > MAX_CHECK_STATES) {
        res.overflow = true;
        res.requiredStates = tot64;
        return res;
    }
    const int totalStates = static_cast<int>(tot64);

    auto encode = [&](int tx, int ty, int gravIdx, int gateMask, int toggleB, int floodIdx, int puzSt) noexcept -> int {
        int layer = ((((puzSt * numFlood + floodIdx) * numToggle + toggleB) * numGateMasks + gateMask) * 2 + gravIdx);
        return layer * WH + (ty * W + tx);
    };
    auto decode = [&](int st, int& tx, int& ty, int& gravIdx, int& gateMask, int& toggleB, int& floodIdx, int& puzSt) noexcept {
        int layer = st / WH;
        int cell  = st % WH;
        gravIdx   = layer & 1;
        int rem   = layer >> 1;
        gateMask  = (numGateMasks > 1) ? (rem % numGateMasks) : 0;
        rem       = (numGateMasks > 1) ? (rem / numGateMasks) : rem;
        toggleB   = (numToggle > 1) ? (rem % numToggle) : 0;
        rem       = (numToggle > 1) ? (rem / numToggle) : rem;
        floodIdx  = (numFlood > 1) ? (rem % numFlood) : 0;
        puzSt     = (numFlood > 1) ? (rem / numFlood) : rem;
        ty        = cell / W;
        tx        = cell % W;
    };

    float physJumpH = (effRole.jumpSpeed * effRole.jumpSpeed) / (2.0f * 1000.0f);
    int maxJumpH    = MaxVal(2, static_cast<int>((physJumpH * 0.85f) / static_cast<float>(TILE_SIZE)));
    float airTime   = (effRole.jumpSpeed / 1000.0f) + (effRole.jumpSpeed / 1180.0f);
    int maxJumpDx   = MaxVal(3, static_cast<int>((effRole.runSpeed * airTime * 0.80f) / static_cast<float>(TILE_SIZE)));

    std::memset(g_visited, 0, static_cast<size_t>(totalStates));
    std::memset(g_canReachGoal, 0, static_cast<size_t>(totalStates));
    std::memset(g_inQueue, 0, static_cast<size_t>(totalStates));
    for (int i = 0; i < totalStates; ++i) g_revHead[i] = -1;
    g_edgeCount = 0;

    int startX = map.spawnTileX;
    int startY = map.spawnTileY;
    int startGravIdx = (map.initGravDir < 0 && (abil & kFlipGrav)) ? 1 : 0;
    if (startGravIdx == 0) {
        while (startY + 1 < H && !TileIsSupport(map, startX, startY + 1, abil, 1, 0, 0, 0)) ++startY;
    } else {
        while (startY > 1 && !TileIsSupport(map, startX, startY - 1, abil, -1, 0, 0, 0)) --startY;
    }
    if (!TilePassableCell(map, startX, startY, abil, (startGravIdx == 0) ? 1 : -1, 0, 0, initFlood, 0)) {
        return res;
    }

    int qHead = 0, qTail = 0;
    int startSt = encode(startX, startY, startGravIdx, 0, 0, startFIdx, 0);
    g_visited[startSt] = 1;
    g_inQueue[startSt] = 1;
    g_estTime[startSt] = 0.0f;
    g_queue[qTail++]   = startSt;

    auto addEdge = [&](int fromSt, int toSt, float stepSec) {
        if (g_edgeCount < MAX_CHECK_EDGES) {
            g_revTo[g_edgeCount]   = fromSt;
            g_revNext[g_edgeCount] = g_revHead[toSt];
            g_revHead[toSt]        = g_edgeCount++;
        } else {
            res.edgeOverflow = true;
        }
        float candT = g_estTime[fromSt] + stepSec;
        if (!g_visited[toSt]) {
            g_visited[toSt] = 1;
            g_estTime[toSt] = candT;
            g_inQueue[toSt] = 1;
            g_queue[qTail]  = toSt;
            qTail = (qTail + 1) % totalStates;
        } else if (candT + 0.001f < g_estTime[toSt]) {
            g_estTime[toSt] = candT;
            if (!g_inQueue[toSt]) {
                g_inQueue[toSt] = 1;
                g_queue[qTail]  = toSt;
                qTail = (qTail + 1) % totalStates;
            }
        }
    };

    auto settleFall = [&](int x, int y, int8_t gDir, int gateMask, int toggleB, int floodState, int puzSt, int& outY, bool& safe) {
        safe = false;
        int cy = y;
        while (cy >= 0 && cy < H) {
            if (!TilePassableCell(map, x, cy, abil, gDir, gateMask, toggleB, floodState, puzSt)) return;
            if (IsTileWaterBFS(map, x, cy, abil, floodState) && (abil & kSwim)) {
                outY = cy; safe = true; return;
            }
            int below = cy + gDir;
            if (below < 0 || below >= H) return;
            if (TileIsSupport(map, x, below, abil, gDir, gateMask, toggleB, puzSt)) {
                outY = cy; safe = true; return;
            }
            cy += gDir;
        }
    };

    const float landTileSec  = static_cast<float>(TILE_SIZE) / (effRole.runSpeed * 0.72f);
    const float swimSpd      = MaxVal(effRole.waterSpeed, effRole.waterBoostSpeed);
    const float waterTileSec = static_cast<float>(TILE_SIZE) / (swimSpd * 0.90f);

    int goalStates[256];
    int goalStateCount = 0;

    while (qHead != qTail) {
        int st = g_queue[qHead];
        qHead = (qHead + 1) % totalStates;
        g_inQueue[st] = 0;

        int tx, ty, gravIdx, gateMask, toggleB, floodIdx, puzSt;
        decode(st, tx, ty, gravIdx, gateMask, toggleB, floodIdx, puzSt);
        int8_t gDir = (gravIdx == 0) ? 1 : -1;
        int floodState = hasValve ? floodIdx : initFlood;

        uint8_t hereTile = map.GetBase(tx, ty);
        if (hereTile == TILE_GOAL || hereTile == TILE_SECRET_GOAL) {
            // Align with CanTriggerGoalTile: require upright upper-surface approach when supported.
            uint8_t belowT = map.GetBase(tx, ty + 1);
            bool hasPlatBelow = (belowT == TILE_ONEWAY) || TileSolidBFS(map, tx, ty + 1, abil, 1, gateMask, toggleB, puzSt);
            bool validGoalApproach = (!hasPlatBelow) || (gDir > 0) || TileIsSupport(map, tx, ty + 1, abil, 1, gateMask, toggleB, puzSt);
            if (validGoalApproach && (!hasPlatBelow || gDir > 0)) {
                if (hereTile == TILE_SECRET_GOAL) res.secretReachable = true;
                if (hereTile == TILE_GOAL) {
                    if (!res.cleared || g_estTime[st] < res.estTimeSec) {
                        res.cleared = true;
                        res.estTimeSec = g_estTime[st];
                    }
                }
                bool seenGoal = false;
                for (int gi = 0; gi < goalStateCount; ++gi) {
                    if (goalStates[gi] == st) { seenGoal = true; break; }
                }
                if (!seenGoal && goalStateCount < 256) goalStates[goalStateCount++] = st;
            }
        }
        if (map.HasGem(tx, ty) && map.gemKindMap[map.Index(tx, ty)] == static_cast<uint8_t>(effRIdx + 1)) {
            res.gotOwnGem = true;
        }
        if (IsPuzzleSolvedInState(map, puzSt)) {
            res.puzzleProven = true;
        }

        // Mechanism, valve, toggle, and puzzle state transitions
        if (gDir > 0) {
            if (map.puzzleMode == PUZ_NONE && puzSt == 0 && map.GetBase(tx, ty + 1) == TILE_DELAY_PAD) {
                addEdge(st, encode(tx, ty, gravIdx, gateMask, toggleB, floodIdx, 1), 3.0f);
            }
            for (int h = 1; h <= maxJumpH + 1; ++h) {
                int cy = ty - h;
                if (!map.InBounds(tx, cy)) break;
                uint8_t bt = map.GetBase(tx, cy);
                if (bt == TILE_SWITCH_FLOOR) {
                    int swMask = findSwitchGroupMask(tx, cy, TILE_SWITCH_FLOOR);
                    int nextGateMask = gateMask | swMask;
                    if (nextGateMask != gateMask) {
                        addEdge(st, encode(tx, ty, gravIdx, nextGateMask, toggleB, floodIdx, puzSt), 0.30f);
                    }
                    break;
                }
                if (bt == TILE_SWITCH_TOGGLE && hasToggle) {
                    int swMask = findSwitchGroupMask(tx, cy, TILE_SWITCH_TOGGLE);
                    int nextToggleB  = 1 - toggleB;
                    int nextGateMask = nextToggleB ? (gateMask | swMask) : (gateMask & ~swMask);
                    if (TilePassableCell(map, tx, ty, abil, gDir, nextGateMask, nextToggleB, floodState, puzSt)) {
                        addEdge(st, encode(tx, ty, gravIdx, nextGateMask, nextToggleB, floodIdx, puzSt), 0.30f);
                    }
                    break;
                }
                if (bt == TILE_VALVE && hasValve) {
                    int nextF = 1 - floodIdx;
                    if (TilePassableCell(map, tx, ty, abil, gDir, gateMask, toggleB, nextF, puzSt)) {
                        addEdge(st, encode(tx, ty, gravIdx, gateMask, toggleB, nextF, puzSt), 0.35f);
                    }
                    break;
                }
                if (IsTileRuneSwitch(bt)) {
                    int swId = static_cast<int>(bt - TILE_RUNE_SW_1);
                    int nextPuz = TransitionRuneState(map, puzSt, swId, res.solvedMask);
                    if (nextPuz != puzSt) {
                        addEdge(st, encode(tx, ty, gravIdx, gateMask, toggleB, floodIdx, nextPuz), 0.35f);
                    }
                    break;
                }
                if (TileSolidBFS(map, tx, cy, abil, gDir, gateMask, toggleB, puzSt)) break;
            }
        } else if ((abil & kFlipGrav) && map.GetBase(tx, ty - 1) == TILE_SWITCH_CEIL) {
            int swMask = findSwitchGroupMask(tx, ty - 1, TILE_SWITCH_CEIL);
            int nextGateMask = gateMask | swMask;
            if (nextGateMask != gateMask) {
                addEdge(st, encode(tx, ty, gravIdx, nextGateMask, toggleB, floodIdx, puzSt), 0.30f);
            }
        }

        bool inWater = IsTileWaterBFS(map, tx, ty, abil, floodState) && ((abil & kSwim) != 0);
        bool supported = TileIsSupport(map, tx, ty + gDir, abil, gDir, gateMask, toggleB, puzSt);

        if (inWater) {
            const int dxs[4] = {-1, 1, 0, 0};
            const int dys[4] = {0, 0, -1, 1};
            for (int k = 0; k < 4; ++k) {
                int nx = tx + dxs[k], ny = ty + dys[k];
                if (!TilePassableCell(map, nx, ny, abil, 1, gateMask, toggleB, floodState, puzSt)) continue;
                if (IsTileWaterBFS(map, nx, ny, abil, floodState)) {
                    float cSec = waterTileSec;
                    if (hereTile == TILE_CURRENT_R && dxs[k] > 0) {
                        cSec = static_cast<float>(TILE_SIZE) / (swimSpd + 65.0f);
                    }
                    addEdge(st, encode(nx, ny, 0, gateMask, toggleB, floodIdx, puzSt), cSec);
                } else if (dys[k] < 0) {
                    // Do not breach upward through a spike.
                    for (int bx = -1; bx <= 1; ++bx) {
                        for (int by = 0; by >= -1; --by) {
                            int lx = nx + bx, ly = ny + by;
                            if (map.GetBase(lx, ly) == TILE_SPIKE_DOWN || map.GetBase(lx, ly) == TILE_SPIKE_UP) continue;
                            if (TilePassableCell(map, lx, ly, abil, 1, gateMask, toggleB, floodState, puzSt) &&
                                TileIsSupport(map, lx, ly + 1, abil, 1, gateMask, toggleB, puzSt)) {
                                addEdge(st, encode(lx, ly, 0, gateMask, toggleB, floodIdx, puzSt), waterTileSec * 1.3f);
                            }
                        }
                    }
                } else {
                    int landY = ny;
                    bool safe = false;
                    settleFall(nx, ny, 1, gateMask, toggleB, floodState, puzSt, landY, safe);
                    if (safe) addEdge(st, encode(nx, landY, 0, gateMask, toggleB, floodIdx, puzSt), waterTileSec * 1.2f);
                }
            }
        }

        if (supported) {
            for (int dir = -1; dir <= 1; dir += 2) {
                int nx = tx + dir;
                if (TilePassableCell(map, nx, ty, abil, gDir, gateMask, toggleB, floodState, puzSt)) {
                    int landY = ty;
                    bool safe = false;
                    settleFall(nx, ty, gDir, gateMask, toggleB, floodState, puzSt, landY, safe);
                    if (safe) addEdge(st, encode(nx, landY, gravIdx, gateMask, toggleB, floodIdx, puzSt), landTileSec);
                }
            }

            if (abil & kJump) {
                for (int rise = 1; rise <= maxJumpH; ++rise) {
                    int apexY = ty - gDir * rise;
                    bool clearUp = true;
                    for (int r = 1; r <= rise; ++r) {
                        int cy = ty - gDir * r;
                        if (gDir > 0 && map.GetBase(tx, cy) == TILE_SPIKE_DOWN) { clearUp = false; break; }
                        if (!TilePassableCell(map, tx, cy, abil, gDir, gateMask, toggleB, floodState, puzSt)) {
                            clearUp = false; break;
                        }
                    }
                    if (!clearUp) break;

                    for (int dir = -1; dir <= 1; dir += 2) {
                        for (int dx = 0; dx <= maxJumpDx; ++dx) {
                            int nx = tx + dir * dx;
                            if (!TilePassableCell(map, nx, apexY, abil, gDir, gateMask, toggleB, floodState, puzSt)) break;
                            int landY = apexY;
                            bool safe = false;
                            settleFall(nx, apexY, gDir, gateMask, toggleB, floodState, puzSt, landY, safe);
                            if (safe) {
                                float tCost = MaxVal(landTileSec, landTileSec * static_cast<float>(dx + 1) * 0.85f);
                                addEdge(st, encode(nx, landY, gravIdx, gateMask, toggleB, floodIdx, puzSt), tCost);
                            }
                        }
                    }
                }
            }

            if ((abil & kFlipGrav) && !inWater) {
                int8_t newG = static_cast<int8_t>(-gDir);
                int newGravIdx = (newG > 0) ? 0 : 1;
                int landY = ty;
                bool safe = false;
                settleFall(tx, ty, newG, gateMask, toggleB, floodState, puzSt, landY, safe);
                if (safe) addEdge(st, encode(tx, landY, newGravIdx, gateMask, toggleB, floodIdx, puzSt), 0.30f);
            }
        }
    }

    // Reverse BFS over full state graph for softlock detection.
    if (res.cleared && goalStateCount > 0) {
        int rqHead = 0, rqTail = 0;
        for (int i = 0; i < goalStateCount; ++i) {
            int gs = goalStates[i];
            if (!g_canReachGoal[gs]) {
                g_canReachGoal[gs] = 1;
                g_queue[rqTail++] = gs;
            }
        }
        while (rqHead < rqTail) {
            int cur = g_queue[rqHead++];
            for (int e = g_revHead[cur]; e != -1; e = g_revNext[e]) {
                int prev = g_revTo[e];
                if (g_visited[prev] && !g_canReachGoal[prev]) {
                    g_canReachGoal[prev] = 1;
                    g_queue[rqTail++] = prev;
                }
            }
        }
        for (int s = 0; s < totalStates; ++s) {
            if (g_visited[s] && !g_canReachGoal[s]) ++res.softlockCells;
        }
    }

    return res;
}

float MaxBubbleGapSec(const TileMap& map) noexcept {
    // Count TILE_FLOOD_ZONE as water when pre-flooded or floodable via TILE_VALVE.
    bool hasValve = false;
    for (int i = 0; i < map.width * map.height; ++i) {
        if (map.baseTiles[i] == TILE_VALVE) { hasValve = true; break; }
    }
    const bool floodZonesCanBeWater = map.initFlooded || hasValve;

    int maxGapTiles = 0, curGap = 0;
    for (int x = 1; x < map.width - 1; ++x) {
        bool hasWater = false, hasBubble = false;
        for (int y = 1; y < map.height - 1; ++y) {
            uint8_t t = map.GetBase(x, y);
            if (t == TILE_BUBBLE) hasBubble = true;
            if (IsTileWaterBase(t) || (t == TILE_FLOOD_ZONE && floodZonesCanBeWater)) hasWater = true;
        }
        if (hasWater) {
            if (hasBubble) curGap = 0;
            else if (++curGap > maxGapTiles) maxGapTiles = curGap;
        } else curGap = 0;
    }
    return static_cast<float>(maxGapTiles) / 5.0f;
}

} // namespace

int main(int argc, char** argv) {
    if (argc >= 3 && std::strcmp(argv[1], "--single") == 0) {
        if (!LoadLevelFromFile(argv[2], g_map, g_pool, 1337u)) {
            std::printf("ERROR: Failed to load %s\n", argv[2]);
            return 2;
        }
        if (g_map.isBossArena) {
            int qBlocks = 0, bubbles = 0, waterTiles = 0, signs = g_map.signCount;
            for (int y = 0; y < g_map.height; ++y) {
                for (int x = 0; x < g_map.width; ++x) {
                    uint8_t b = g_map.GetBase(x, y);
                    if (b == TILE_QBLOCK) ++qBlocks;
                    if (b == TILE_BUBBLE) ++bubbles;
                    if (g_map.IsWater(x, y, kSwim)) ++waterTiles;
                }
            }
            bool ok = (qBlocks >= 2 && bubbles >= 2 && waterTiles >= 60 && signs >= 1);
            std::printf("SINGLE '%s' | BOSS ARENA: %d '?' %d WTR %d BUB %d SIGN | %s\n",
                        g_map.name, qBlocks, waterTiles, bubbles, signs, ok ? "PASS" : "FAIL");
            return ok ? 0 : 1;
        }
        RoleCheckResult rr[3];
        bool anyOverflow = false;
        for (int r = 0; r < 3; ++r) {
            rr[r] = RunRoleBFS(g_map, kRoles[r], r);
            if (rr[r].overflow || rr[r].edgeOverflow) anyOverflow = true;
        }
        float bubGapS = MaxBubbleGapSec(g_map);
        std::printf("SINGLE '%s' | C=%s D=%s A=%s | BubGap=%.1fs%s\n",
                    g_map.name,
                    rr[0].overflow ? "OVF" : (rr[0].cleared ? "OK" : "NO"),
                    rr[1].overflow ? "OVF" : (rr[1].cleared ? "OK" : "NO"),
                    rr[2].overflow ? "OVF" : (rr[2].cleared ? "OK" : "NO"),
                    bubGapS,
                    anyOverflow ? " [CAPACITY OVERFLOW]" : "");
        if (anyOverflow) {
            for (int r = 0; r < 3; ++r) {
                if (rr[r].overflow || rr[r].edgeOverflow) {
                    std::printf("   [ERR] Role %d BFS capacity exceeded (reqStates=%lld / cap=%d, edgeOverflow=%d)\n",
                                r, static_cast<long long>(rr[r].requiredStates), MAX_CHECK_STATES, rr[r].edgeOverflow ? 1 : 0);
                }
            }
            return 3;
        }
        return (rr[0].cleared && rr[1].cleared && rr[2].cleared) ? 0 : 1;
    }

    char resolvedDir[384] = {};
    const char* baseDir = (argc > 1) ? argv[1] : "levels";
    if (argc <= 1 && PlatformFS::ResolveAssetPath("levels/level1.txt", resolvedDir, sizeof(resolvedDir))) {
        char* sep = std::strrchr(resolvedDir, '\\');
        if (!sep) sep = std::strrchr(resolvedDir, '/');
        if (sep) {
            *sep = '\0';
            baseDir = resolvedDir;
        }
    }
    const char* files[MAX_LEVELS] = {
        "level1.txt", "level2.txt", "level3.txt", "level4.txt", "level5.txt", "level6_boss.txt"
    };

    std::printf("=====================================================================================================\n");
    std::printf("  DINO ADVENTURE - EXACT PUZZLE-STATE BFS SELF-CHECKER (FR-20 / LR-01..LR-18 / Items 9 & 14)\n");
    std::printf("  Truly simulates: SEQ(2->3->1), 3-SAT(mask 0..7), SUBSET-SUM(mask 0..31), DELAY(@), GATE A, SECRETS\n");
    std::printf("=====================================================================================================\n");
    std::printf("%-22s | %-5s | %-8s | %-8s | %-8s | %-6s | %-11s | %-4s\n",
                "LEVEL", "LOAD", "CLASSIC", "DIVER", "ANTIGRAV", "TDIFF", "PUZ PROOF", "PASS");
    std::printf("-----------------------------------------------------------------------------------------------------\n");

    int failures = 0;

    for (int lv = 0; lv < MAX_LEVELS; ++lv) {
        char path[520];
        std::snprintf(path, sizeof(path), "%s/%s", baseDir, files[lv]);

        auto t0 = std::chrono::high_resolution_clock::now();
        bool loaded = LoadLevelFromFile(path, g_map, g_pool, 1337u);
        auto t1 = std::chrono::high_resolution_clock::now();
        double loadMs = std::chrono::duration<double, std::milli>(t1 - t0).count();

        if (!loaded) {
            std::printf("ERROR: Failed to load %s\n", path);
            ++failures;
            continue;
        }

        if (g_map.isBossArena) {
            int qBlocks = 0, bubbles = 0, waterTiles = 0, signs = g_map.signCount;
            for (int y = 0; y < g_map.height; ++y) {
                for (int x = 0; x < g_map.width; ++x) {
                    uint8_t b = g_map.GetBase(x, y);
                    if (b == TILE_QBLOCK) ++qBlocks;
                    if (b == TILE_BUBBLE) ++bubbles;
                    if (g_map.IsWater(x, y, kSwim)) ++waterTiles;
                }
            }
            bool ok = (qBlocks >= 2 && bubbles >= 2 && waterTiles >= 60 && signs >= 1 && loadMs < 5.0);
            if (!ok) ++failures;
            std::printf("%-22s | %4.2fm | 30x17 16:9 ARENA: %d '?' %d WTR %d BUB %d SIGN  | %s\n",
                        g_map.name, loadMs, qBlocks, waterTiles, bubbles, signs, ok ? "PASS" : "FAIL");
            continue;
        }

        bool hasPuzzleGate = false, hasSecretGoal = false;
        for (int i = 0; i < g_map.width * g_map.height; ++i) {
            if (g_map.baseTiles[i] == TILE_GATE_PUZZLE) hasPuzzleGate = true;
            if (g_map.baseTiles[i] == TILE_SECRET_GOAL) hasSecretGoal = true;
        }

        RoleCheckResult rr[3];
        for (int r = 0; r < 3; ++r) rr[r] = RunRoleBFS(g_map, kRoles[r], r);

        float minT = MinVal(rr[0].estTimeSec, MinVal(rr[1].estTimeSec, rr[2].estTimeSec));
        float maxT = MaxVal(rr[0].estTimeSec, MaxVal(rr[1].estTimeSec, rr[2].estTimeSec));
        float tDiffPct = (minT > 0.01f) ? ((maxT - minT) / minT * 100.0f) : 999.0f;
        float bubGapS  = MaxBubbleGapSec(g_map);

        bool anyOverflow = (rr[0].overflow || rr[1].overflow || rr[2].overflow ||
                            rr[0].edgeOverflow || rr[1].edgeOverflow || rr[2].edgeOverflow);
        bool lr01 = !anyOverflow && rr[0].cleared && rr[1].cleared && rr[2].cleared;
        bool lr06 = !anyOverflow && (rr[0].softlockCells == 0 && rr[1].softlockCells == 0 && rr[2].softlockCells == 0);
        bool lr08 = (bubGapS <= 15.0f);
        bool lr11 = !anyOverflow && rr[0].gotOwnGem && rr[1].gotOwnGem && rr[2].gotOwnGem;
        bool lr18 = !anyOverflow && (tDiffPct <= 30.0f);
        bool fr16 = (loadMs < 5.0);
        bool puzOk = !hasPuzzleGate || (rr[0].puzzleProven && rr[1].puzzleProven && rr[2].puzzleProven);
        bool secOk = !hasSecretGoal || (rr[0].secretReachable || rr[1].secretReachable || rr[2].secretReachable);

        bool ok = !anyOverflow && lr01 && lr06 && lr08 && lr11 && lr18 && fr16 && puzOk && secOk;
        if (!ok) ++failures;

        char puzStr[24];
        if (g_map.puzzleMode == PUZ_SEQUENCE)        std::snprintf(puzStr, sizeof(puzStr), "SEQ 2>3>1");
        else if (g_map.puzzleMode == PUZ_3SAT) {
            if (rr[0].solvedMask >= 0) {
                std::snprintf(puzStr, sizeof(puzStr), "3SAT=%d%d%d",
                              (rr[0].solvedMask & 1) ? 1 : 0,
                              (rr[0].solvedMask & 2) ? 1 : 0,
                              (rr[0].solvedMask & 4) ? 1 : 0);
            } else {
                std::snprintf(puzStr, sizeof(puzStr), "3SAT=NONE");
            }
        }
        else if (g_map.puzzleMode == PUZ_SUBSET_SUM) std::snprintf(puzStr, sizeof(puzStr), "SUM=13(m%d)", rr[0].solvedMask);
        else if (hasPuzzleGate)                      std::snprintf(puzStr, sizeof(puzStr), "DELAY 3s");
        else                                         std::snprintf(puzStr, sizeof(puzStr), "VALVE+RAFT");

        std::printf("%-22s | %4.2fm | %s %4.1fs | %s %4.1fs | %s %4.1fs | %5.1f%% | %-11s | %s\n",
                    g_map.name, loadMs,
                    rr[0].overflow ? "OV" : (rr[0].cleared ? "OK" : "NO"), rr[0].estTimeSec,
                    rr[1].overflow ? "OV" : (rr[1].cleared ? "OK" : "NO"), rr[1].estTimeSec,
                    rr[2].overflow ? "OV" : (rr[2].cleared ? "OK" : "NO"), rr[2].estTimeSec,
                    tDiffPct, puzStr, ok ? "PASS" : (anyOverflow ? "OVF" : "FAIL"));

        if (!ok) {
            std::printf("   DETAIL -> OVF:%d(req=%lld,%lld,%lld edge=%d,%d,%d) LR01:%d LR06(soft=%d,%d,%d):%d LR08:%.1fs LR11(%d,%d,%d):%d LR18:%.1f%% PUZ:%d SEC:%d\n",
                        anyOverflow ? 1 : 0,
                        static_cast<long long>(rr[0].requiredStates),
                        static_cast<long long>(rr[1].requiredStates),
                        static_cast<long long>(rr[2].requiredStates),
                        rr[0].edgeOverflow ? 1 : 0, rr[1].edgeOverflow ? 1 : 0, rr[2].edgeOverflow ? 1 : 0,
                        lr01, rr[0].softlockCells, rr[1].softlockCells, rr[2].softlockCells, lr06,
                        bubGapS, rr[0].gotOwnGem, rr[1].gotOwnGem, rr[2].gotOwnGem, lr11, tDiffPct, puzOk, secOk);
        }
    }

    std::printf("=====================================================================================================\n");
    std::printf("Summary: %s (%d/%d stages verified with exact puzzle-state simulation)\n",
                (failures == 0) ? "ALL CHECKS PASSED!" : "FAILURES DETECTED",
                MAX_LEVELS - failures, MAX_LEVELS);
    return (failures == 0) ? 0 : 1;
}
