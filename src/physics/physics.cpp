#include "physics/physics.hpp"
#include "math/math_util.hpp"

namespace dino {

namespace {

constexpr float kInvTile = 1.0f / static_cast<float>(TILE_SIZE);

inline bool IsVehicleDockLand(uint8_t t) noexcept {
    return t == TILE_GRASS || t == TILE_SOLID || t == TILE_BRICK ||
           t == TILE_QBLOCK || t == TILE_FLIP_FLOOR || t == TILE_DELAY_PAD;
}

// Compute far-bank docking X for a rideable vehicle anchored at (homeX, homeY, h):
// scans the floor row directly underneath rightward (up to +24 tiles) and docks on the first
// solid walkable land tile after crossing a chasm, preventing overshoot onto dry land or open air.
inline float ComputeVehicleMaxX(const TileMap& map, float homeX, float homeY, float h) noexcept {
    const int homeTx  = FastFloor(homeX * kInvTile);
    const int floorTy = FastFloor((homeY + h + 2.0f) * kInvTile);
    const int limitTx = MinVal(map.width - 2, homeTx + 24);
    bool seenGap = false;
    for (int tx = homeTx; tx <= limitTx; ++tx) {
        if (IsVehicleDockLand(map.GetBase(tx, floorTy))) {
            if (seenGap) return static_cast<float>(tx * TILE_SIZE);
        } else {
            seenGap = true;
        }
    }
    return homeX + 24.0f * static_cast<float>(TILE_SIZE);
}

// Zero-allocation fixed-buffer 2D Grid A* workspace for ENT_CHASER (2x2 tile clearance).
struct ChaserAStarWS {
    static constexpr int WIN_W      = 128;
    static constexpr int WIN_H      = 32;
    static constexpr int WIN_CELLS  = WIN_W * WIN_H;
    static constexpr int MAX_EXPAND = 400;
    static constexpr int MAX_HEAP   = 1604;
    static constexpr int MAX_PATH   = 128;
    static constexpr uint16_t INF_PARENT = 0xFFFFu;

    uint16_t stamp[WIN_CELLS]   = {};
    uint16_t gScore[WIN_CELLS]  = {};
    uint16_t parent[WIN_CELLS]  = {};
    uint32_t heap[MAX_HEAP]     = {}; // Packed (fVal << 16) | nodeIdx for halved memory traffic
    uint16_t revBuf[MAX_EXPAND + 4] = {};
    int16_t  pathX[MAX_PATH]    = {};
    int16_t  pathY[MAX_PATH]    = {};

    uint16_t gen        = 4;
    uint16_t lastEntId  = INVALID_ENTITY;
    uint32_t lastMapSig = 0;
    int16_t  goalTx     = -1;
    int16_t  goalTy     = -1;
    int      pathLen    = 0;
    int      cursor     = 0;
    bool     foundExact = false;
    float    replanAge  = 0.0f;
};

static ChaserAStarWS g_chaserAStar;

// 0=always passable for Chaser, 1=always blocked, 2=conditional (water/dynamic solid check)
static constexpr uint8_t kChaserTileClass[TILE_COUNT] = {
    /* 0 EMPTY */        0, /* 1 SOLID */        1, /* 2 GRASS */        1, /* 3 ONEWAY */       2,
    /* 4 BRICK */        2, /* 5 QBLOCK */       1, /* 6 WATER */        1, /* 7 CURRENT_R */    1,
    /* 8 CURRENT_L */    1, /* 9 CURRENT_U */    1, /* 10 WATER_GRATE */ 1, /* 11 FLIP_FLOOR */  1,
    /* 12 FLIP_CEIL */   1, /* 13 SPIKE_UP */    1, /* 14 SPIKE_DOWN */  1, /* 15 GATE */        0,
    /* 16 GATE_B */      0, /* 17 SWITCH_FLOOR */1, /* 18 SWITCH_CEIL */ 1, /* 19 SWITCH_TOGGLE*/1,
    /* 20 VALVE */       1, /* 21 DELAY_PAD */   1, /* 22 RUNE_SW_1 */   1, /* 23 RUNE_SW_2 */   1,
    /* 24 RUNE_SW_3 */   1, /* 25 RUNE_SW_4 */   1, /* 26 RUNE_SW_5 */   1, /* 27 CLUE_WALL */   0,
    /* 28 FLOOD_ZONE */  2, /* 29 BUBBLE */      2, /* 30 CHECKPOINT */  0, /* 31 GOAL */        0,
    /* 32 SHOWCASE */    0, /* 33 BOUNDARY */    1, /* 34 GATE_PUZZLE */ 2, /* 35 SHOOT_TARGET */1,
    /* 36 SIGN */        0, /* 37 SECRET_GOAL */ 0
};

inline bool ChaserNodeWalkable(const TileMap& map, int tx, int ty) noexcept {
    if (tx < 0 || tx + 1 >= map.width || ty < 0 || ty + 1 >= map.height) return false;
    const int w = map.width;
    const uint8_t* const base = map.baseTiles;
    for (int oy = 0; oy < 2; ++oy) {
        const int cy = ty + oy;
        const int rowOff = cy * w;
        for (int ox = 0; ox < 2; ++ox) {
            const int cx = tx + ox;
            const uint8_t bt = base[rowOff + cx];
            const uint8_t cls = kChaserTileClass[bt];
            if (cls == 0u) continue;
            if (cls == 1u) return false;
            if (map.IsWater(cx, cy, kSwim)) return false;
            if (map.IsSolidFor(cx, cy, 0u, 1)) return false;
        }
    }
    return true;
}

inline bool SnapChaserNode(
    const TileMap& map, int rawTx, int rawTy,
    float refCx, float refCy, int maxRad,
    int& outTx, int& outTy
) noexcept {
    if (ChaserNodeWalkable(map, rawTx, rawTy)) {
        outTx = rawTx; outTy = rawTy;
        return true;
    }
    for (int r = 1; r <= maxRad; ++r) {
        bool found = false;
        float bestD2 = 1e30f;
        int bestX = rawTx, bestY = rawTy;
        for (int oy = -r; oy <= r; ++oy) {
            for (int ox = -r; ox <= r; ++ox) {
                if (ox != -r && ox != r && oy != -r && oy != r) continue;
                int nx = rawTx + ox;
                int ny = rawTy + oy;
                if (!ChaserNodeWalkable(map, nx, ny)) continue;
                float ddx = static_cast<float>((nx + 1) * TILE_SIZE) - refCx;
                float ddy = static_cast<float>((ny + 1) * TILE_SIZE) - refCy;
                float d2 = ddx * ddx + ddy * ddy;
                if (d2 < bestD2) {
                    bestD2 = d2; bestX = nx; bestY = ny; found = true;
                }
            }
        }
        if (found) {
            outTx = bestX; outTy = bestY;
            return true;
        }
    }
    return false;
}

inline bool IsInGoalSanctuary(const TileMap& map, float cx, float cy) noexcept {
    const int gCx = FastFloor(cx * kInvTile);
    const int gCy = FastFloor(cy * kInvTile);
    const int gtx0 = MaxVal(0, gCx - 4);
    const int gtx1 = MinVal(map.width - 1, gCx + 4);
    const int gty0 = MaxVal(0, gCy - 4);
    const int gty1 = MinVal(map.height - 1, gCy + 4);
    for (int gy = gty0; gy <= gty1; ++gy) {
        for (int gx = gtx0; gx <= gtx1; ++gx) {
            uint8_t gt = map.GetBase(gx, gy);
            if (gt == TILE_GOAL || gt == TILE_SECRET_GOAL) {
                float gdx = cx - (static_cast<float>(gx * TILE_SIZE) + 8.0f);
                float gdy = cy - (static_cast<float>(gy * TILE_SIZE) + 8.0f);
                if (gdx * gdx + gdy * gdy <= 56.0f * 56.0f) return true;
            }
        }
    }
    return false;
}

static void SolveChaserAStar(
    ChaserAStarWS& ws, const TileMap& map,
    int startTx, int startTy, int goalTx, int goalTy
) noexcept {
    ws.pathLen = 0;
    ws.cursor = 0;
    ws.foundExact = false;

    const int winW = MinVal(map.width, ChaserAStarWS::WIN_W);
    const int winH = MinVal(map.height, ChaserAStarWS::WIN_H);
    if (winW < 2 || winH < 2) return;

    const int maxWinX0 = MaxVal(0, map.width - winW);
    const int maxWinY0 = MaxVal(0, map.height - winH);
    const int winX0 = Clamp(startTx - (winW >> 1), 0, maxWinX0);
    const int winY0 = Clamp(startTy - (winH >> 1), 0, maxWinY0);
    const int maxNodeX = winX0 + winW - 2;
    const int maxNodeY = winY0 + winH - 2;

    if (startTx < winX0 || startTx > maxNodeX || startTy < winY0 || startTy > maxNodeY) return;
    goalTx = Clamp(goalTx, winX0, maxNodeX);
    goalTy = Clamp(goalTy, winY0, maxNodeY);

    ws.gen = static_cast<uint16_t>(ws.gen + 4u);
    if (ws.gen >= 65528u) {
        std::memset(ws.stamp, 0, sizeof(ws.stamp));
        ws.gen = 4u;
    }
    const uint16_t blockedGen = ws.gen;
    const uint16_t openGen    = static_cast<uint16_t>(ws.gen + 1u);
    const uint16_t closedGen  = static_cast<uint16_t>(ws.gen + 2u);

    auto nodeIdx = [&](int tx, int ty) noexcept -> uint16_t {
        return static_cast<uint16_t>(((ty - winY0) << 7) | (tx - winX0));
    };
    auto heur = [&](int tx, int ty) noexcept -> uint16_t {
        int adx = tx - goalTx; if (adx < 0) adx = -adx;
        int ady = ty - goalTy; if (ady < 0) ady = -ady;
        return static_cast<uint16_t>((adx + ady) * 10);
    };

    const uint16_t sIdx = nodeIdx(startTx, startTy);
    const uint16_t sH   = heur(startTx, startTy);
    ws.stamp[sIdx]  = openGen;
    ws.gScore[sIdx] = 0u;
    ws.parent[sIdx] = ChaserAStarWS::INF_PARENT;

    int heapSize = 1;
    ws.heap[1] = (static_cast<uint32_t>(sH) << 16) | static_cast<uint32_t>(sIdx);

    uint16_t bestNode = sIdx;
    uint16_t bestH    = sH;
    uint16_t bestG    = 0u;
    int expanded      = 0;

    static constexpr int kDx[4] = { 1, -1, 0, 0 };
    static constexpr int kDy[4] = { 0,  0, 1, -1 };

    while (heapSize > 0 && expanded < ChaserAStarWS::MAX_EXPAND) {
        // Pop min-f node from packed 1-based binary heap.
        const uint16_t curIdx = static_cast<uint16_t>(ws.heap[1] & 0xFFFFu);
        const uint32_t lastE  = ws.heap[heapSize];
        const uint32_t lastF  = lastE >> 16;
        --heapSize;
        if (heapSize > 0) {
            int pos = 1;
            while (true) {
                int l = pos << 1;
                if (l > heapSize) break;
                int r = l + 1;
                int best = (r <= heapSize && (ws.heap[r] >> 16) < (ws.heap[l] >> 16)) ? r : l;
                if (lastF <= (ws.heap[best] >> 16)) break;
                ws.heap[pos] = ws.heap[best];
                pos = best;
            }
            ws.heap[pos] = lastE;
        }

        if (ws.stamp[curIdx] == closedGen) continue;
        ws.stamp[curIdx] = closedGen;
        ++expanded;

        const int cx = winX0 + (static_cast<int>(curIdx) & 127);
        const int cy = winY0 + (static_cast<int>(curIdx) >> 7);
        const uint16_t ch = heur(cx, cy);
        const uint16_t cg = ws.gScore[curIdx];
        if (ch < bestH || (ch == bestH && cg < bestG)) {
            bestNode = curIdx; bestH = ch; bestG = cg;
        }
        if (cx == goalTx && cy == goalTy) {
            ws.foundExact = true;
            bestNode = curIdx;
            break;
        }

        const uint16_t pIdx = ws.parent[curIdx];
        int inDx = 0, inDy = 0;
        if (pIdx != ChaserAStarWS::INF_PARENT) {
            inDx = cx - (winX0 + (static_cast<int>(pIdx) & 127));
            inDy = cy - (winY0 + (static_cast<int>(pIdx) >> 7));
        }

        for (int dir = 0; dir < 4; ++dir) {
            const int nx = cx + kDx[dir];
            const int ny = cy + kDy[dir];
            if (nx < winX0 || nx > maxNodeX || ny < winY0 || ny > maxNodeY) continue;
            const uint16_t nIdx = nodeIdx(nx, ny);
            const uint16_t nSt  = ws.stamp[nIdx];
            if (nSt == closedGen || nSt == blockedGen) continue;
            if (nSt != openGen && !ChaserNodeWalkable(map, nx, ny)) {
                ws.stamp[nIdx] = blockedGen;
                continue;
            }

            const uint16_t turnPen = (pIdx != ChaserAStarWS::INF_PARENT && (kDx[dir] != inDx || kDy[dir] != inDy)) ? 1u : 0u;
            const uint16_t tentG = static_cast<uint16_t>(cg + 10u + turnPen);
            if (nSt != openGen || tentG < ws.gScore[nIdx]) {
                ws.stamp[nIdx]  = openGen;
                ws.gScore[nIdx] = tentG;
                ws.parent[nIdx] = curIdx;
                if (heapSize + 1 < ChaserAStarWS::MAX_HEAP) {
                    const uint32_t fVal = static_cast<uint32_t>(tentG + heur(nx, ny));
                    const uint32_t entry = (fVal << 16) | static_cast<uint32_t>(nIdx);
                    int pos = ++heapSize;
                    while (pos > 1) {
                        int par = pos >> 1;
                        if ((ws.heap[par] >> 16) <= fVal) break;
                        ws.heap[pos] = ws.heap[par];
                        pos = par;
                    }
                    ws.heap[pos] = entry;
                }
            }
        }
    }

    // Reconstruct path starting from sIdx onward (capped safely to MAX_PATH).
    int revLen = 0;
    uint16_t walk = bestNode;
    while (walk != ChaserAStarWS::INF_PARENT && revLen <= ChaserAStarWS::MAX_EXPAND) {
        ws.revBuf[revLen++] = walk;
        if (walk == sIdx) break;
        walk = ws.parent[walk];
    }
    const int keep = MinVal(revLen, ChaserAStarWS::MAX_PATH);
    for (int k = 0; k < keep; ++k) {
        uint16_t idx = ws.revBuf[revLen - 1 - k];
        ws.pathX[k] = static_cast<int16_t>(winX0 + (static_cast<int>(idx) & 127));
        ws.pathY[k] = static_cast<int16_t>(winY0 + (static_cast<int>(idx) >> 7));
    }
    ws.pathLen = keep;
    ws.cursor  = 0;
}

inline bool IsSupportTile(
    int tx, int ty,
    float prevBottom,
    int8_t gravDir,
    uint32_t actorAbil,
    const TileMap& map
) noexcept {
    if (map.IsSolidFor(tx, ty, actorAbil, gravDir)) return true;
    if (gravDir > 0 && map.IsOneWay(tx, ty)) {
        float tileTop = static_cast<float>(ty * TILE_SIZE);
        if (prevBottom <= tileTop + 1.5f) return true;
    }
    return false;
}

} // namespace

MoveResult MoveAndCollide(
    Vec2 pos,
    Vec2 vel,
    float w,
    float h,
    Vec2 delta,
    int8_t gravDir,
    uint32_t actorAbil,
    const TileMap& map
) noexcept {
    MoveResult res;
    res.pos = pos;
    res.vel = vel;

    constexpr float MAX_SUB = 6.0f;
    float maxAbs = MaxVal(AbsF(delta.x), AbsF(delta.y));
    int subSteps = 1;
    if (maxAbs > MAX_SUB) {
        subSteps = static_cast<int>(maxAbs / MAX_SUB) + 1;
        if (subSteps > 6) subSteps = 6;
    }
    Vec2 stepD = {delta.x / static_cast<float>(subSteps), delta.y / static_cast<float>(subSteps)};
    const float eps = 0.001f;

    for (int s = 0; s < subSteps; ++s) {
        res.pos.x += stepD.x;
        int y0 = FastFloor((res.pos.y + eps) * kInvTile);
        int y1 = FastFloor((res.pos.y + h - eps) * kInvTile);

        if (stepD.x > 0.0f) {
            int tx = FastFloor((res.pos.x + w - eps) * kInvTile);
            for (int ty = y0; ty <= y1; ++ty) {
                if (map.IsSolidFor(tx, ty, actorAbil, gravDir)) {
                    res.pos.x = static_cast<float>(tx * TILE_SIZE) - w;
                    res.vel.x = 0.0f;
                    stepD.x = 0.0f;
                    res.hitX = true;
                    break;
                }
            }
        } else if (stepD.x < 0.0f) {
            int tx = FastFloor((res.pos.x + eps) * kInvTile);
            for (int ty = y0; ty <= y1; ++ty) {
                if (map.IsSolidFor(tx, ty, actorAbil, gravDir)) {
                    res.pos.x = static_cast<float>((tx + 1) * TILE_SIZE);
                    res.vel.x = 0.0f;
                    stepD.x = 0.0f;
                    res.hitX = true;
                    break;
                }
            }
        }

        float prevTop = res.pos.y;
        float prevBottom = res.pos.y + h;
        res.pos.y += stepD.y;
        int x0 = FastFloor((res.pos.x + eps) * kInvTile);
        int x1 = FastFloor((res.pos.x + w - eps) * kInvTile);

        if (stepD.y > 0.0f) {
            int ty = FastFloor((res.pos.y + h - eps) * kInvTile);
            int centerTx = FastFloor((res.pos.x + w * 0.5f) * kInvTile);
            bool collided = false;
            int hitTx = centerTx;
            for (int tx = x0; tx <= x1; ++tx) {
                if (IsSupportTile(tx, ty, prevBottom, gravDir, actorAbil, map)) {
                    collided = true;
                    if (tx == centerTx) hitTx = tx;
                    else if (!map.IsSolidFor(hitTx, ty, actorAbil, gravDir)) hitTx = tx;
                    // Descending onto TILE_SPIKE_UP top tips is lethal (1 px corner forgiveness).
                    if (map.GetBase(tx, ty) == TILE_SPIKE_UP) {
                        float tileL = static_cast<float>(tx * TILE_SIZE);
                        float tileR = tileL + static_cast<float>(TILE_SIZE);
                        if (res.pos.x + w - 1.0f > tileL && res.pos.x + 1.0f < tileR) res.hitSpikeTip = true;
                    }
                }
            }
            if (collided) {
                res.pos.y = static_cast<float>(ty * TILE_SIZE) - h;
                res.vel.y = 0.0f;
                stepD.y = 0.0f;
                if (gravDir > 0) {
                    res.onGround = true;
                } else {
                    res.hitHead = true;
                    res.headTileX = hitTx;
                    res.headTileY = ty;
                }
            }
        } else if (stepD.y < 0.0f) {
            int ty = FastFloor((res.pos.y + eps) * kInvTile);
            int centerTx = FastFloor((res.pos.x + w * 0.5f) * kInvTile);
            bool solidCollided = false;
            float solidLandY = static_cast<float>((ty + 1) * TILE_SIZE);
            int hitTx = centerTx;
            bool solidSpikeTip = false;
            for (int tx = x0; tx <= x1; ++tx) {
                if (map.IsSolidFor(tx, ty, actorAbil, gravDir)) {
                    solidCollided = true;
                    if (tx == centerTx) hitTx = tx;
                    else if (!map.IsSolidFor(hitTx, ty, actorAbil, gravDir)) hitTx = tx;
                    // Rising into TILE_SPIKE_DOWN bottom tips is lethal regardless of gravDir (1 px corner forgiveness).
                    if (map.GetBase(tx, ty) == TILE_SPIKE_DOWN) {
                        float tileL = static_cast<float>(tx * TILE_SIZE);
                        float tileR = tileL + static_cast<float>(TILE_SIZE);
                        if (res.pos.x + w - 1.0f > tileL && res.pos.x + 1.0f < tileR) solidSpikeTip = true;
                    }
                }
            }

            // Inverted gravDir < 0 can stand on the underside of 5 px one-way planks.
            bool owCollided = false;
            float owLandY = -1e9f;
            if (gravDir < 0) {
                int tyPrev = FastFloor((prevTop - eps) * kInvTile);
                if (tyPrev < ty) tyPrev = ty;
                for (int checkTy = tyPrev; checkTy >= ty; --checkTy) {
                    float plankBottom = static_cast<float>(checkTy * TILE_SIZE) + 5.0f;
                    if (prevTop >= plankBottom - 1.5f && res.pos.y <= plankBottom) {
                        for (int tx = x0; tx <= x1; ++tx) {
                            if (map.IsOneWay(tx, checkTy)) {
                                owCollided = true;
                                owLandY = plankBottom;
                                break;
                            }
                        }
                        if (owCollided) break;
                    }
                }
            }

            if (solidCollided && (!owCollided || solidLandY >= owLandY)) {
                res.pos.y = solidLandY;
                res.vel.y = 0.0f;
                stepD.y = 0.0f;
                if (solidSpikeTip) res.hitSpikeTip = true;
                if (gravDir < 0) {
                    res.onGround = true;
                } else {
                    res.hitHead = true;
                    res.headTileX = hitTx;
                    res.headTileY = ty;
                }
            } else if (owCollided) {
                res.pos.y = owLandY;
                res.vel.y = 0.0f;
                stepD.y = 0.0f;
                res.onGround = true;
            }
        }
    }

    return res;
}

PlayerStepResult StepPlayerPhysics(
    const PlayerState& in,
    const InputState& input,
    const RoleDef& role,
    const TileMap& map,
    float dt
) noexcept {
    PlayerStepResult out;
    PlayerState& p = out.state;
    StepEvents& ev = out.events;
    p = in;
    p.prevPos = p.pos;
    p.waterBoosting = false;

    if (!p.alive) return out;

    if (p.invulnTimer > 0.0f)       p.invulnTimer       = MaxVal(0.0f, p.invulnTimer - dt);
    if (p.flipCooldown > 0.0f)      p.flipCooldown      = MaxVal(0.0f, p.flipCooldown - dt);
    if (p.speedBoostTimer > 0.0f)   p.speedBoostTimer   = MaxVal(0.0f, p.speedBoostTimer - dt);
    if (p.weaponCooldown > 0.0f)    p.weaponCooldown    = MaxVal(0.0f, p.weaponCooldown - dt);
    if (p.weaponCooldown <= 0.0f)   p.cooldownWarnTimer = 0.0f;
    else if (p.cooldownWarnTimer > 0.0f) p.cooldownWarnTimer = MaxVal(0.0f, p.cooldownWarnTimer - dt);
    if (p.tailExcite > 0)           --p.tailExcite;

    const float cx = p.pos.x + p.w * 0.5f;
    const float cy = p.pos.y + p.h * 0.5f;
    const int centerTx = FastFloor(cx * kInvTile);
    const int centerTy = FastFloor(cy * kInvTile);
    const bool nowInWater = map.IsWater(centerTx, centerTy, role.abil);

    if (nowInWater && !(role.abil & kSwim)) {
        ev.hitWaterReset = true;
        return out;
    }

    p.wasInWater = p.inWater;
    p.inWater = nowInWater;

    if (!p.wasInWater && p.inWater) {
        ev.didEnterWater = true;
        p.vel.y *= 0.45f;
        p.gravDir = 1;
    } else if (p.wasInWater && !p.inWater) {
        ev.didExitWater = true;
        bool autoWaterHop = false;
        if (p.vel.y < -20.0f && (input.IsHeld(ACT_JUMP) || (role.abil & kSwim))) {
            if (p.vel.y > -265.0f) p.vel.y = -265.0f;
            autoWaterHop = !input.IsHeld(ACT_JUMP);
        }
        // Prevent same-frame jump-cut from chopping an automatic water-exit hop.
        p.jumpCutApplied = autoWaterHop;
    }

    p.onFlipPad = false;
    if (p.onGround && !p.inWater) {
        int x0 = FastFloor((p.pos.x + 1.0f) * kInvTile);
        int x1 = FastFloor((p.pos.x + p.w - 1.0f) * kInvTile);
        int footTy = (p.gravDir > 0)
            ? FastFloor((p.pos.y + p.h + 1.0f) * kInvTile)
            : FastFloor((p.pos.y - 1.0f) * kInvTile);
        for (int tx = x0; tx <= x1; ++tx) {
            uint8_t ft = map.GetBase(tx, footTy);
            if (IsTileFlipPad(ft)) {
                p.onFlipPad = true;
                p.flipCooldown = 0.0f;
            }
            if (ft == TILE_DELAY_PAD && !map.delayTriggered && !map.delayCompleted) {
                ev.didStepDelayPad = true;
                ev.delayPadX = tx;
                ev.delayPadY = footTy;
            }
            if (p.gravDir < 0 && ft == TILE_SWITCH_CEIL && map.GetDyn(tx, footTy) == DYN_INTACT) {
                ev.didTouchCeilSw = true;
                ev.ceilSwX = tx;
                ev.ceilSwY = footTy;
            }
        }
    }

    if (p.onGround || p.inWater || p.onFlipPad) {
        p.airFlipReady = true;
    }

    if ((role.abil & kFlipGrav) && !p.inWater && p.flipCooldown <= 0.0f && p.airFlipReady && input.IsPressed(ACT_FLIP)) {
        p.gravDir = static_cast<int8_t>(-p.gravDir);
        p.vel.y = static_cast<float>(p.gravDir) * 110.0f;
        p.onGround = false;
        p.airFlipReady = false;
        p.coyoteTimer = 0.0f;
        p.jumpBufferTimer = 0.0f;
        p.flipCooldown = PhysConst::FLIP_COOLDOWN;
        p.tailExcite = 18;
        ev.didFlip = true;
    }

    if (p.hasWeapon && input.IsPressed(ACT_SHOOT)) {
        if (p.weaponCooldown <= 0.0f) {
            p.weaponCooldown = PhysConst::WEAPON_COOLDOWN;
            p.cooldownWarnTimer = 0.0f;
            p.tailExcite = 14;
            ev.didShoot = true;
        } else {
            p.cooldownWarnTimer = MinVal(0.90f, p.weaponCooldown);
            ev.didShootCooldownWarn = true;
        }
    }

    if (p.onGround) {
        p.coyoteTimer = PhysConst::COYOTE_TIME;
        p.stompCombo = 0;
        p.jumpCutApplied = false;
    } else {
        p.coyoteTimer = MaxVal(0.0f, p.coyoteTimer - dt);
    }

    if (input.IsPressed(ACT_JUMP)) {
        p.jumpBufferTimer = PhysConst::JUMP_BUFFER_TIME;
    } else {
        p.jumpBufferTimer = MaxVal(0.0f, p.jumpBufferTimer - dt);
    }

    int moveDir = 0;
    if (input.IsHeld(ACT_LEFT))  moveDir -= 1;
    if (input.IsHeld(ACT_RIGHT)) moveDir += 1;
    if (moveDir != 0) p.facing = static_cast<int8_t>(moveDir);

    const bool wantRun = (role.abil & kRun) && input.IsHeld(ACT_RUN);
    const float boostMult = (p.speedBoostTimer > 0.0f) ? 1.2f : 1.0f;

    float currentVx = 0.0f;
    float currentVy = 0.0f;

    if (p.inWater) {
        uint8_t waterTile = map.GetBase(centerTx, centerTy);
        currentVx = TileCurrentVx(waterTile, map.currentsReversed);
        currentVy = TileCurrentVy(waterTile);

        p.waterBoosting = wantRun && ((role.abil & kSwim) != 0);
        float maxSpeedX = (p.waterBoosting ? role.waterBoostSpeed : role.waterSpeed) * boostMult;
        float accel = p.waterBoosting ? 640.0f : 420.0f;
        float drag  = 480.0f;

        if (moveDir != 0) {
            float target = static_cast<float>(moveDir) * maxSpeedX;
            if (p.vel.x < target)      p.vel.x = MinVal(target, p.vel.x + accel * dt);
            else if (p.vel.x > target) p.vel.x = MaxVal(target, p.vel.x - accel * dt);
        } else {
            if (p.vel.x > 0.0f)      p.vel.x = MaxVal(0.0f, p.vel.x - drag * dt);
            else if (p.vel.x < 0.0f) p.vel.x = MinVal(0.0f, p.vel.x + drag * dt);
        }
    } else {
        float maxSpeedX = (wantRun ? role.runSpeed : role.walkSpeed) * boostMult;
        float accel = p.onGround ? PhysConst::GROUND_ACCEL : PhysConst::AIR_ACCEL;
        float fric  = p.onGround ? PhysConst::GROUND_FRICTION : PhysConst::AIR_DRAG;

        if (moveDir != 0) {
            float target = static_cast<float>(moveDir) * maxSpeedX;
            if (p.onGround && (p.vel.x * static_cast<float>(moveDir) < 0.0f)) {
                accel = PhysConst::GROUND_FRICTION * 1.15f;
            }
            if (p.vel.x < target)      p.vel.x = MinVal(target, p.vel.x + accel * dt);
            else if (p.vel.x > target) p.vel.x = MaxVal(target, p.vel.x - accel * dt);
        } else {
            if (p.vel.x > 0.0f)      p.vel.x = MaxVal(0.0f, p.vel.x - fric * dt);
            else if (p.vel.x < 0.0f) p.vel.x = MinVal(0.0f, p.vel.x + fric * dt);
        }
    }

    if (p.inWater) {
        float ay = PhysConst::GRAV_FALL * role.gravScale;
        float upThrust = p.waterBoosting ? PhysConst::WATER_BOOST_UP : PhysConst::WATER_THRUST_UP;
        if (input.IsHeld(ACT_JUMP)) {
            ay -= upThrust;
        } else if (input.IsHeld(ACT_DOWN)) {
            ay += p.waterBoosting ? 640.0f : 420.0f;
        }
        ay += currentVy * 4.5f;
        p.vel.y += ay * dt;
        p.vel.y *= PhysConst::WATER_DRAG_TICK;
        float yLim = p.waterBoosting ? 210.0f : 165.0f;
        p.vel.y = Clamp(p.vel.y, -yLim, 145.0f);

        bool hitBubble = false;
        int bx0 = FastFloor(p.pos.x * kInvTile);
        int bx1 = FastFloor((p.pos.x + p.w) * kInvTile);
        int by0 = FastFloor(p.pos.y * kInvTile);
        int by1 = FastFloor((p.pos.y + p.h) * kInvTile);
        for (int ty = by0; ty <= by1; ++ty) {
            for (int tx = bx0; tx <= bx1; ++tx) {
                if (map.GetBase(tx, ty) == TILE_BUBBLE) hitBubble = true;
            }
        }
        if (hitBubble) {
            if (p.breath < role.breathMax - 1.0f) ev.didRefillBubble = true;
            p.breath = role.breathMax;
            p.suffocateTimer = 0.0f;
        } else if (role.breathMax > 0.0f) {
            p.breath = MaxVal(0.0f, p.breath - dt);
            if (p.breath <= 0.0f) {
                p.suffocateTimer += dt;
                if (p.suffocateTimer >= PhysConst::SUFFOCATE_PERIOD) {
                    p.suffocateTimer -= PhysConst::SUFFOCATE_PERIOD;
                    ev.didSuffocateDmg = true;
                }
            }
        }
    } else {
        float bMax = (role.breathMax > 0.0f) ? role.breathMax : 60.0f;
        p.breath = bMax;
        p.suffocateTimer = 0.0f;

        if ((role.abil & kJump) && p.jumpBufferTimer > 0.0f && p.coyoteTimer > 0.0f) {
            p.vel.y = -static_cast<float>(p.gravDir) * role.jumpSpeed;
            p.onGround = false;
            p.coyoteTimer = 0.0f;
            p.jumpBufferTimer = 0.0f;
            p.jumpCutApplied = false;
            p.tailExcite = 14;
            ev.didJump = true;
        }

        const bool movingAgainstGrav = (p.vel.y * static_cast<float>(p.gravDir)) < 0.0f;
        if (!p.jumpCutApplied && movingAgainstGrav && !input.IsHeld(ACT_JUMP)) {
            p.vel.y *= PhysConst::JUMP_CUT_MULT;
            p.jumpCutApplied = true;
        }

        float g = movingAgainstGrav ? PhysConst::GRAV_RISE : PhysConst::GRAV_FALL;
        p.vel.y += static_cast<float>(p.gravDir) * g * dt;
        p.vel.y = Clamp(p.vel.y, -PhysConst::MAX_FALL_SPEED, PhysConst::MAX_FALL_SPEED);
    }

    Vec2 delta = {(p.vel.x + currentVx) * dt, p.vel.y * dt};
    bool wasOnGround = p.onGround;
    MoveResult mr = MoveAndCollide(p.pos, p.vel, p.w, p.h, delta, p.gravDir, role.abil, map);
    p.pos = mr.pos;
    p.vel = mr.vel;
    p.onGround = mr.onGround;

    if (!wasOnGround && p.onGround) ev.didLand = true;

    if (mr.hitHead && mr.headTileX >= 0 && mr.headTileY >= 0) {
        if (!p.headBonkLatched) {
            uint8_t ht = map.GetBase(mr.headTileX, mr.headTileY);
            if ((kTileProps[ht] & TPROP_BONKABLE) != 0) {
                ev.didBonkTile = true;
                ev.bonkTileX = mr.headTileX;
                ev.bonkTileY = mr.headTileY;
            }
            p.headBonkLatched = true;
        }
    } else {
        p.headBonkLatched = false;
    }

    // Contact-face spike lethality: only tip faces (top of 'A', bottom of 'V') kill.
    if (mr.hitSpikeTip) {
        ev.hitLethalSpike = true;
    } else {
        float minX = MinVal(p.prevPos.x, p.pos.x) + 1.0f;
        float maxX = MaxVal(p.prevPos.x, p.pos.x) + p.w - 1.0f;
        float minY = MinVal(p.prevPos.y, p.pos.y) - 0.5f;
        float maxY = MaxVal(p.prevPos.y, p.pos.y) + p.h + 0.5f;
        int sx0 = FastFloor(minX * kInvTile);
        int sx1 = FastFloor(maxX * kInvTile);
        int sy0 = FastFloor(minY * kInvTile);
        int sy1 = FastFloor(maxY * kInvTile);
        for (int ty = sy0; ty <= sy1 && !ev.hitLethalSpike; ++ty) {
            for (int tx = sx0; tx <= sx1; ++tx) {
                if (map.IsLethalSpike(tx, ty, p.prevPos.x, p.prevPos.y, p.pos.x, p.pos.y, p.w, p.h)) {
                    ev.hitLethalSpike = true;
                    break;
                }
            }
        }
    }

    if (p.onGround || p.inWater) {
        p.airFlipReady = true;
    }

    if (p.pos.y > static_cast<float>(map.height * TILE_SIZE + 24) || p.pos.y < -48.0f) {
        ev.fellOutOfWorld = true;
    }

    float absVx = AbsF(p.vel.x);
    if (p.inWater) {
        uint16_t boostExtra = p.waterBoosting ? 4u : 0u;
        p.walkPhase = static_cast<uint16_t>(p.walkPhase + 4u + boostExtra);
        p.tailPhase = static_cast<uint16_t>(p.tailPhase + 3u + boostExtra + static_cast<uint16_t>(absVx * 0.04f));
    } else if (p.onGround && absVx > 8.0f) {
        uint16_t step = static_cast<uint16_t>(2 + absVx * 0.045f);
        p.walkPhase = static_cast<uint16_t>(p.walkPhase + step);
        p.tailPhase = static_cast<uint16_t>(p.tailPhase + 2 + static_cast<uint16_t>(absVx * 0.032f));
    } else if (!p.onGround) {
        p.tailPhase = static_cast<uint16_t>(p.tailPhase + 3);
    } else {
        p.walkPhase = 0;
        p.tailPhase = static_cast<uint16_t>(p.tailPhase + 2);
    }
    if (p.tailExcite > 0) p.tailPhase = static_cast<uint16_t>(p.tailPhase + 3);

    return out;
}

int StepEntitiesPhysics(
    EntityPool& pool,
    const TileMap& map,
    float dt,
    ProjectileHit* outHits,
    int maxHits,
    const PlayerState* target
) noexcept {
    int hitCount = 0;
    uint16_t i = 0;
    while (i < pool.activeCount) {
        uint16_t id = pool.denseList[i];
        pool.prevX[id] = pool.posX[id];
        pool.prevY[id] = pool.posY[id];
        pool.timer[id] += dt;

        if (pool.flags[id] & EFLAG_SQUASHED) {
            if (pool.timer[id] >= 0.22f) {
                pool.Despawn(id);
                continue;
            }
            ++i;
            continue;
        }

        uint8_t k = pool.kind[id];
        if (k == ENT_WALKER) {
            pool.velY[id] = MinVal(pool.velY[id] + PhysConst::GRAV_FALL * dt, PhysConst::MAX_FALL_SPEED);
            Vec2 delta = {pool.velX[id] * dt, pool.velY[id] * dt};
            MoveResult mr = MoveAndCollide(
                {pool.posX[id], pool.posY[id]},
                {pool.velX[id], pool.velY[id]},
                pool.w[id], pool.h[id],
                delta, 1, 0u, map
            );
            pool.posX[id] = mr.pos.x;
            pool.posY[id] = mr.pos.y;
            pool.velY[id] = mr.vel.y;

            if (mr.hitX) {
                pool.velX[id] = -pool.velX[id];
            } else if (mr.onGround) {
                float probeX = (pool.velX[id] > 0.0f) ? (pool.posX[id] + pool.w[id] + 2.0f) : (pool.posX[id] - 2.0f);
                int ptx = FastFloor(probeX * kInvTile);
                int pty = FastFloor((pool.posY[id] + pool.h[id] + 2.0f) * kInvTile);
                int bodyTy = FastFloor((pool.posY[id] + 4.0f) * kInvTile);
                uint8_t bFloor = map.GetBase(ptx, pty);
                uint8_t bBody  = map.GetBase(ptx, bodyTy);
                if (!((bFloor == TILE_SOLID || bFloor == TILE_GRASS) && bBody == TILE_EMPTY)) {
                    bool hasFloorAhead = map.IsSolidFor(ptx, pty, 0u, 1) || map.IsOneWay(ptx, pty);
                    if (!hasFloorAhead || bBody == TILE_SPIKE_UP || bFloor == TILE_SPIKE_UP || map.IsWater(ptx, bodyTy, 0u)) {
                        pool.velX[id] = -pool.velX[id];
                    }
                }
            }
            if (pool.velX[id] < 0.0f) pool.flags[id] |= EFLAG_FACING_L;
            else pool.flags[id] &= static_cast<uint8_t>(~EFLAG_FACING_L);

            if (pool.posY[id] > static_cast<float>(map.height * TILE_SIZE + 32)) {
                pool.Despawn(id);
                continue;
            }
        } else if (k == ENT_FLYER) {
            uint32_t ph = static_cast<uint32_t>(pool.timer[id] * 24.0f);
            pool.posY[id] = pool.homeY[id] + static_cast<float>(FastSin64(ph)) * (14.0f / 127.0f);
            pool.posX[id] = pool.homeX[id] + static_cast<float>(FastCos64(ph >> 1)) * (10.0f / 127.0f);
        } else if (k == ENT_SWIMMER) {
            int stx = FastFloor((pool.posX[id] + pool.w[id] * 0.5f) * kInvTile);
            int sty = FastFloor((pool.posY[id] + pool.h[id] * 0.5f) * kInvTile);
            if (!map.IsDrainedFloodTile(stx, sty)) {
                float nextX = pool.posX[id] + pool.velX[id] * dt;
                float probeX = (pool.velX[id] > 0.0f) ? (nextX + pool.w[id] + 2.0f) : (nextX - 2.0f);
                int ptx = FastFloor(probeX * kInvTile);
                int pty = FastFloor((pool.posY[id] + pool.h[id] * 0.5f) * kInvTile);
                if (map.IsSolidFor(ptx, pty, kSwim, 1) || !map.IsWater(ptx, pty, kSwim) || AbsF(nextX - pool.homeX[id]) > 48.0f) {
                    pool.velX[id] = -pool.velX[id];
                } else {
                    pool.posX[id] = nextX;
                }
                uint32_t ph = static_cast<uint32_t>(pool.timer[id] * 28.0f);
                pool.posY[id] = pool.homeY[id] + static_cast<float>(FastSin64(ph)) * (4.0f / 127.0f);
                if (pool.velX[id] < 0.0f) pool.flags[id] |= EFLAG_FACING_L;
                else pool.flags[id] &= static_cast<uint8_t>(~EFLAG_FACING_L);
            }
        } else if (k == ENT_PLAYER_SHOT) {
            pool.posX[id] += pool.velX[id] * dt;
            pool.posY[id] += pool.velY[id] * dt;
            int tx = FastFloor((pool.posX[id] + pool.w[id] * 0.5f) * kInvTile);
            int ty = FastFloor((pool.posY[id] + pool.h[id] * 0.5f) * kInvTile);
            uint8_t bt = map.GetBase(tx, ty);
            if ((kTileProps[bt] & TPROP_SHOOTABLE) != 0) {
                if (outHits && hitCount < maxHits) {
                    outHits[hitCount++] = {tx, ty};
                }
                pool.Despawn(id);
                continue;
            }
            if (pool.timer[id] > 2.2f || map.IsSolidFor(tx, ty, kSwim, 1) || !map.InBounds(tx, ty)) {
                pool.Despawn(id);
                continue;
            }
        } else if (k == ENT_BOSS_SHOT) {
            if (pool.flags[id] & EFLAG_BOSS_BARRIER) {
                if (pool.timer[id] > 2.4f) {
                    pool.Despawn(id);
                    continue;
                }
            } else {
                if ((pool.flags[id] & EFLAG_BOSS_DEPTH) && pool.velY[id] < 78.0f) {
                    // Depth mines sink up to 78 px/s without deflecting fast aimed hydro-bolts (vy > 78).
                    pool.velY[id] = MinVal(pool.velY[id] + 95.0f * dt, 78.0f);
                }
                pool.posX[id] += pool.velX[id] * dt;
                pool.posY[id] += pool.velY[id] * dt;
                int tx = FastFloor((pool.posX[id] + pool.w[id] * 0.5f) * kInvTile);
                int ty = FastFloor((pool.posY[id] + pool.h[id] * 0.5f) * kInvTile);

                bool hitWall = false;
                if (pool.flags[id] & EFLAG_BOSS_WAVE) {
                    hitWall = (tx <= 0 || tx >= map.width - 1);
                } else if (pool.flags[id] & EFLAG_BOSS_DEPTH) {
                    // Penetrates arena bridge into water; stops only at outer bounds.
                    hitWall = (tx <= 0 || tx >= map.width - 1 || ty >= map.height - 1);
                } else {
                    hitWall = map.IsSolidFor(tx, ty, kSwim, 1);
                }
                if (pool.timer[id] > 3.6f || hitWall || !map.InBounds(tx, ty)) {
                    pool.Despawn(id);
                    continue;
                }
            }
        } else if (k == ENT_FLOAT_RAFT) {
            int cx = FastFloor((pool.posX[id] + pool.w[id] * 0.5f) * kInvTile);
            int cy = FastFloor((pool.posY[id] + 2.0f) * kInvTile);
            float targetY = pool.homeY[id];
            if (map.floodActive) {
                int topY = cy;
                while (topY > 1 && (map.GetBase(cx, topY - 1) == TILE_FLOOD_ZONE || map.IsSubmergedOneway(cx, topY - 1))) {
                    --topY;
                }
                targetY = static_cast<float>(topY * TILE_SIZE);
            }
            float diff = targetY - pool.posY[id];
            float speed = 56.0f * dt;
            if (AbsF(diff) <= speed) {
                pool.posY[id] = targetY;
                pool.velY[id] = 0.0f;
            } else {
                float step = (diff > 0.0f) ? speed : -speed;
                pool.posY[id] += step;
                pool.velY[id] = step / dt;
            }
        } else if (k == ENT_VEHICLE) {
            const int midTy = FastFloor((pool.posY[id] + 4.0f) * kInvTile);
            if (pool.flags[id] & EFLAG_ACTIVE_MECH) {
                // Consumed each tick; game step re-sets while rider stays mounted.
                pool.flags[id] &= static_cast<uint8_t>(~EFLAG_ACTIVE_MECH);
                const float maxTravel = ComputeVehicleMaxX(map, pool.homeX[id], pool.homeY[id], pool.h[id]);
                if (pool.posX[id] < maxTravel - 0.01f) {
                    const float spd = 92.0f;
                    const float nextX = MinVal(maxTravel, pool.posX[id] + spd * dt);
                    const int tx0 = FastFloor((nextX + 2.0f) * kInvTile);
                    const int tx1 = FastFloor((nextX + pool.w[id] + 2.0f) * kInvTile);
                    bool blocked = false;
                    for (int tx = tx0; tx <= tx1; ++tx) {
                        if (map.IsSolidFor(tx, midTy, 0u, 1)) { blocked = true; break; }
                    }
                    if (!blocked) {
                        pool.velX[id] = (nextX - pool.posX[id]) / dt;
                        pool.posX[id] = nextX;
                    } else {
                        pool.velX[id] = 0.0f;
                    }
                } else {
                    pool.posX[id] = maxTravel;
                    pool.velX[id] = 0.0f;
                }
            } else if (pool.posX[id] > pool.homeX[id] + 0.5f) {
                const float retSpd = 64.0f;
                float nextX = pool.posX[id] - retSpd * dt;
                if (nextX < pool.homeX[id]) nextX = pool.homeX[id];
                const int backTx = FastFloor(nextX * kInvTile);
                const uint8_t bt = map.GetBase(backTx, midTy);
                const bool isDynGate = (bt == TILE_GATE || bt == TILE_GATE_B || bt == TILE_GATE_PUZZLE);
                if (isDynGate || !map.IsSolidFor(backTx, midTy, 0u, 1)) {
                    pool.velX[id] = (nextX - pool.posX[id]) / dt;
                    pool.posX[id] = nextX;
                } else {
                    pool.velX[id] = 0.0f;
                }
            } else {
                pool.posX[id] = pool.homeX[id];
                pool.velX[id] = 0.0f;
            }
        } else if (k == ENT_CHASER) {
            if (pool.flags[id] & EFLAG_ACTIVE_MECH) {
                // 0.45s roar telegraph in place before launching pursuit.
                if (pool.timer[id] < 0.45f) {
                    pool.velX[id] = 0.0f;
                    pool.velY[id] = 0.0f;
                    ++i;
                    continue;
                }
                const float chW = pool.w[id];
                const float chH = pool.h[id];
                const float cx0 = pool.posX[id] + chW * 0.5f;
                const float cy0 = pool.posY[id] + chH * 0.5f;
                const bool hasTarget = (target != nullptr && target->alive);
                const float minChaseX = MaxVal(16.0f, pool.homeX[id] - 24.0f * static_cast<float>(TILE_SIZE));
                const float maxChaseX = MinVal(
                    static_cast<float>(map.width * TILE_SIZE) - chW - 16.0f,
                    pool.homeX[id] + (hasTarget ? 80.0f : 54.0f) * static_cast<float>(TILE_SIZE)
                );

                // Real-time 2D player position, velocity-lead intercept & Grid A* global pathfinding.
                float chaseSpd = 112.0f; // Faster than all walk speeds (90/95/100), slower than all sprint speeds (152/160/190)
                float steerDx  = 100.0f;
                float steerDy  = (pool.homeY[id] + chH * 0.5f) - cy0;
                bool  useAStar = false;

                if (hasTarget) {
                    const float leadX = target->pos.x + target->w * 0.5f + Clamp(target->vel.x * 0.18f, -32.0f, 32.0f);
                    const float leadY = target->pos.y + target->h * 0.5f + Clamp(target->vel.y * 0.08f, -16.0f, 16.0f);
                    const float rawDx = leadX - cx0;
                    const float rawDy = leadY - cy0;
                    const float dist  = AbsF(rawDx) + AbsF(rawDy) * 0.6f;
                    chaseSpd = 112.0f + Clamp((dist - 140.0f) * 0.12f, 0.0f, 12.0f);
                    steerDx  = rawDx;
                    steerDy  = rawDy;

                    int startTx = 0, startTy = 0, goalTx = 0, goalTy = 0;
                    const int rawStartTx = FastFloor((cx0 - 8.0f) * kInvTile);
                    const int rawStartTy = FastFloor((cy0 - 8.0f) * kInvTile);
                    const int rawGoalTx  = FastFloor((leadX - 8.0f) * kInvTile);
                    const int rawGoalTy  = FastFloor((leadY - 8.0f) * kInvTile);
                    const bool okS = SnapChaserNode(map, rawStartTx, rawStartTy, cx0, cy0, 2, startTx, startTy);
                    const bool okG = SnapChaserNode(map, rawGoalTx, rawGoalTy, leadX, leadY, 3, goalTx, goalTy);

                    if (okS && okG) {
                        ChaserAStarWS& ws = g_chaserAStar;
                        ws.replanAge += dt;
                        const uint32_t mapSig =
                            map.visualVersion ^
                            (static_cast<uint32_t>(map.width) << 16) ^
                            (static_cast<uint32_t>(map.height) << 24) ^
                            (map.puzzleSolved ? 0x101u : 0u) ^
                            (map.toggleChannelB ? 0x202u : 0u) ^
                            (map.floodActive ? 0x404u : 0u) ^
                            (map.delayCompleted ? 0x808u : 0u) ^
                            (static_cast<uint32_t>(static_cast<uint8_t>(map.name[0])) << 8);

                        bool onCached = false;
                        if (ws.lastEntId == id && ws.lastMapSig == mapSig && ws.pathLen >= 2 && ws.cursor < ws.pathLen) {
                            int dcx = startTx - static_cast<int>(ws.pathX[ws.cursor]); if (dcx < 0) dcx = -dcx;
                            int dcy = startTy - static_cast<int>(ws.pathY[ws.cursor]); if (dcy < 0) dcy = -dcy;
                            if (dcx <= 2 && dcy <= 2) onCached = true;
                            else if (ws.cursor > 0) {
                                int dpx = startTx - static_cast<int>(ws.pathX[ws.cursor - 1]); if (dpx < 0) dpx = -dpx;
                                int dpy = startTy - static_cast<int>(ws.pathY[ws.cursor - 1]); if (dpy < 0) dpy = -dpy;
                                if (dpx <= 1 && dpy <= 1) onCached = true;
                            }
                        }

                        int gShiftX = goalTx - static_cast<int>(ws.goalTx); if (gShiftX < 0) gShiftX = -gShiftX;
                        int gShiftY = goalTy - static_cast<int>(ws.goalTy); if (gShiftY < 0) gShiftY = -gShiftY;
                        const bool goalChanged = (goalTx != static_cast<int>(ws.goalTx) || goalTy != static_cast<int>(ws.goalTy));
                        const bool bigGoalJump = (gShiftX > 2 || gShiftY > 2);
                        const bool needReplan  = (!onCached) || bigGoalJump ||
                                                 (goalChanged && ws.replanAge >= 0.12f) ||
                                                 (ws.replanAge >= 0.25f);

                        if (needReplan) {
                            SolveChaserAStar(ws, map, startTx, startTy, goalTx, goalTy);
                            ws.lastEntId  = id;
                            ws.lastMapSig = mapSig;
                            ws.goalTx     = static_cast<int16_t>(goalTx);
                            ws.goalTy     = static_cast<int16_t>(goalTy);
                            ws.replanAge  = 0.0f;
                        }

                        // Advance reached waypoints cleanly.
                        while (ws.cursor < ws.pathLen - 1) {
                            float wx = static_cast<float>((ws.pathX[ws.cursor] + 1) * TILE_SIZE);
                            float wy = static_cast<float>((ws.pathY[ws.cursor] + 1) * TILE_SIZE);
                            if (AbsF(wx - cx0) <= 9.0f && AbsF(wy - cy0) <= 9.0f) {
                                ++ws.cursor;
                            } else {
                                break;
                            }
                        }

                        if (ws.pathLen > 0 && ws.cursor < ws.pathLen) {
                            useAStar = true;
                            if (ws.cursor == ws.pathLen - 1 && ws.foundExact && dist < 44.0f) {
                                // Final close-quarters intercept directly toward velocity-lead player point.
                                steerDx = rawDx;
                                steerDy = rawDy;
                            } else {
                                // Collinear run lookahead (up to 4 tiles) only when aligned on perpendicular axis.
                                int look = ws.cursor;
                                if (look + 1 < ws.pathLen) {
                                    int segDx = static_cast<int>(ws.pathX[look + 1]) - static_cast<int>(ws.pathX[look]);
                                    int segDy = static_cast<int>(ws.pathY[look + 1]) - static_cast<int>(ws.pathY[look]);
                                    float baseWx = static_cast<float>((ws.pathX[look] + 1) * TILE_SIZE);
                                    float baseWy = static_cast<float>((ws.pathY[look] + 1) * TILE_SIZE);
                                    bool aligned = (segDy == 0 && AbsF(cy0 - baseWy) <= 8.0f) ||
                                                   (segDx == 0 && AbsF(cx0 - baseWx) <= 8.0f);
                                    while (aligned && look + 1 < ws.pathLen && (look - ws.cursor) < 4) {
                                        if (static_cast<int>(ws.pathX[look + 1]) - static_cast<int>(ws.pathX[look]) == segDx &&
                                            static_cast<int>(ws.pathY[look + 1]) - static_cast<int>(ws.pathY[look]) == segDy) {
                                            ++look;
                                        } else {
                                            break;
                                        }
                                    }
                                }
                                float aimX = static_cast<float>((ws.pathX[look] + 1) * TILE_SIZE);
                                float aimY = static_cast<float>((ws.pathY[look] + 1) * TILE_SIZE);
                                steerDx = aimX - cx0;
                                steerDy = aimY - cy0;
                            }
                        }
                    }
                }

                if (steerDx < -4.0f)      pool.flags[id] |= EFLAG_FACING_L;
                else if (steerDx > 4.0f)  pool.flags[id] &= static_cast<uint8_t>(~EFLAG_FACING_L);

                float desiredVx = 0.0f;
                if (!hasTarget) {
                    desiredVx = chaseSpd;
                } else if (AbsF(steerDx) > 2.0f) {
                    if (AbsF(steerDx) >= AbsF(steerDy) * 0.55f) {
                        desiredVx = (steerDx > 0.0f) ? chaseSpd : -chaseSpd;
                    } else {
                        desiredVx = Clamp(steerDx * 9.0f, -chaseSpd, chaseSpd);
                    }
                }
                const float maxDeltaVx = 560.0f * dt;
                if (pool.velX[id] < desiredVx)      pool.velX[id] = MinVal(desiredVx, pool.velX[id] + maxDeltaVx);
                else if (pool.velX[id] > desiredVx) pool.velX[id] = MaxVal(desiredVx, pool.velX[id] - maxDeltaVx);

                float candX = pool.posX[id] + pool.velX[id] * dt;
                const float candCx = candX + chW * 0.5f;
                const float candCy = pool.posY[id] + chH * 0.5f;

                // Absolute 3.5-tile Goal / Secret Goal sanctuary protection (never kills at or past exit).
                if (IsInGoalSanctuary(map, candCx, candCy)) {
                    pool.velX[id] = 0.0f;
                    pool.velY[id] = 0.0f;
                    pool.flags[id] &= static_cast<uint8_t>(~EFLAG_ACTIVE_MECH);
                    ++i;
                    continue;
                }

                bool climbingStep  = false;
                bool deactivateNow = false;
                if (pool.velX[id] != 0.0f) {
                    const int moveSign = (pool.velX[id] > 0.0f) ? 1 : -1;
                    const bool outBounds = (moveSign > 0 && candX > maxChaseX) || (moveSign < 0 && candX < minChaseX);
                    const int frontTx = (moveSign > 0)
                        ? FastFloor((candX + chW + 0.5f) * kInvTile)
                        : FastFloor((candX - 0.5f) * kInvTile);
                    const int topTy  = FastFloor((pool.posY[id] + 2.0f) * kInvTile);
                    const int botTy  = FastFloor((pool.posY[id] + chH - 2.0f) * kInvTile);
                    const int moatTy = FastFloor((pool.homeY[id] + chH + 2.0f) * kInvTile);

                    bool waterAhead = false;
                    for (int ty = topTy; ty <= botTy; ++ty) {
                        if (map.IsWater(frontTx, ty, kSwim)) { waterAhead = true; break; }
                    }
                    if (!hasTarget && pool.posY[id] >= pool.homeY[id] - 24.0f && map.IsWater(frontTx, moatTy, kSwim)) {
                        waterAhead = true;
                    }

                    if (outBounds) {
                        candX = Clamp(candX, minChaseX, maxChaseX);
                        pool.velX[id] = 0.0f;
                        if (!hasTarget && moveSign > 0) deactivateNow = true;
                    } else if (waterAhead) {
                        pool.velX[id] = 0.0f;
                        if (!hasTarget) deactivateNow = true;
                    } else {
                        bool hitGate = false;
                        bool hasFrontSolid = false;
                        int highestSolidTy = botTy;
                        for (int ty = topTy; ty <= botTy; ++ty) {
                            if (!map.IsSolidFor(frontTx, ty, 0u, 1)) continue;
                            uint8_t ft = map.GetBase(frontTx, ty);
                            if (ft == TILE_GATE || ft == TILE_GATE_B || ft == TILE_GATE_PUZZLE || ft == TILE_BOUNDARY) {
                                hitGate = true;
                                break;
                            }
                            if (!hasFrontSolid) {
                                hasFrontSolid = true;
                                highestSolidTy = ty;
                            }
                        }

                        if (hitGate) {
                            // Slammed into a closed gate / arena boundary: snap flush and halt cleanly!
                            pool.posX[id] = (moveSign > 0)
                                ? (static_cast<float>(frontTx * TILE_SIZE) - chW)
                                : static_cast<float>((frontTx + 1) * TILE_SIZE);
                            pool.velX[id] = 0.0f;
                            deactivateNow = true;
                        } else if (hasFrontSolid) {
                            if (!hasTarget) {
                                // Headless legacy step-climb & low-ceiling halt check.
                                const int curLx = FastFloor((pool.posX[id] + 2.0f) * kInvTile);
                                const int curRx = FastFloor((pool.posX[id] + chW - 2.0f) * kInvTile);
                                const int cTy   = FastFloor((pool.posY[id] - 2.0f) * kInvTile);
                                const bool ceilBlk = map.IsSolidFor(curLx, cTy, 0u, 1) || map.IsSolidFor(curRx, cTy, 0u, 1);
                                int topObs = highestSolidTy;
                                for (int stepUp = 0; stepUp < 3 && topObs > 1; ++stepUp) {
                                    if (map.IsSolidFor(frontTx, topObs - 1, 0u, 1)) --topObs;
                                    else break;
                                }
                                const bool hasClearAbove = !map.IsSolidFor(frontTx, topObs - 1, 0u, 1) &&
                                                           !map.IsSolidFor(frontTx, topObs - 2, 0u, 1);
                                if (hasClearAbove && !ceilBlk) {
                                    climbingStep = true;
                                    pool.velX[id] = 0.0f;
                                    pool.velY[id] = -215.0f;
                                } else {
                                    pool.velX[id] = 0.0f;
                                    deactivateNow = true;
                                }
                            } else {
                                // Snap flush against solid corner while Y continues smoothly along A* route.
                                pool.posX[id] = (moveSign > 0)
                                    ? (static_cast<float>(frontTx * TILE_SIZE) - chW)
                                    : static_cast<float>((frontTx + 1) * TILE_SIZE);
                                pool.velX[id] = 0.0f;
                            }
                        } else {
                            pool.posX[id] = candX;
                        }
                    }
                }

                if (deactivateNow) {
                    pool.velX[id] = 0.0f;
                    pool.velY[id] = 0.0f;
                    pool.flags[id] &= static_cast<uint8_t>(~EFLAG_ACTIVE_MECH);
                    ++i;
                    continue;
                }

                // Vertical A* steering & axis-separated solid/water collision (zero noclip).
                if (!climbingStep) {
                    if (useAStar || hasTarget) {
                        if (AbsF(steerDy) <= 2.0f) {
                            pool.velY[id] = 0.0f;
                        } else if (AbsF(steerDy) >= AbsF(steerDx) * 0.55f) {
                            pool.velY[id] = (steerDy < 0.0f) ? -175.0f : 190.0f;
                        } else {
                            pool.velY[id] = Clamp(steerDy * 9.0f, -145.0f, 165.0f);
                        }
                    } else if (pool.posY[id] < pool.homeY[id]) {
                        pool.velY[id] = 165.0f;
                    } else {
                        pool.velY[id] = 0.0f;
                    }
                }

                if (pool.velY[id] != 0.0f) {
                    float candY = pool.posY[id] + pool.velY[id] * dt;
                    const int lx = FastFloor((pool.posX[id] + 2.0f) * kInvTile);
                    const int rx = FastFloor((pool.posX[id] + chW - 2.0f) * kInvTile);
                    if (pool.velY[id] < 0.0f) {
                        const int tyTop = FastFloor(candY * kInvTile);
                        if (map.IsSolidFor(lx, tyTop, 0u, 1) || map.IsSolidFor(rx, tyTop, 0u, 1) ||
                            map.IsWater(lx, tyTop, kSwim) || map.IsWater(rx, tyTop, kSwim)) {
                            candY = static_cast<float>((tyTop + 1) * TILE_SIZE);
                            pool.velY[id] = 0.0f;
                        }
                    } else {
                        const int tyBot = FastFloor((candY + chH - 0.5f) * kInvTile);
                        if (map.IsSolidFor(lx, tyBot, 0u, 1) || map.IsSolidFor(rx, tyBot, 0u, 1) ||
                            map.IsWater(lx, tyBot, kSwim) || map.IsWater(rx, tyBot, kSwim)) {
                            candY = static_cast<float>(tyBot * TILE_SIZE) - chH;
                            pool.velY[id] = 0.0f;
                        } else if (!hasTarget && pool.posY[id] <= pool.homeY[id] && candY > pool.homeY[id]) {
                            candY = pool.homeY[id];
                            pool.velY[id] = 0.0f;
                        }
                    }
                    if (IsInGoalSanctuary(map, pool.posX[id] + chW * 0.5f, candY + chH * 0.5f)) {
                        pool.velX[id] = 0.0f;
                        pool.velY[id] = 0.0f;
                        pool.flags[id] &= static_cast<uint8_t>(~EFLAG_ACTIVE_MECH);
                    } else {
                        pool.posY[id] = candY;
                    }
                }
            } else {
                pool.velX[id] = 0.0f;
                pool.velY[id] = 0.0f;
            }
        }
        ++i;
    }
    return hitCount;
}

bool IsStompContact(
    const PlayerState& player,
    const AABB& enemyBox,
    const RoleDef& role,
    const TileMap& map
) noexcept {
    if ((role.abil & kStomp) == 0) return false;
    if ((role.abil & kSwim) && player.inWater) {
        int aboveTx = FastFloor((player.pos.x + player.w * 0.5f) * kInvTile);
        int aboveTy = FastFloor((player.pos.y - 4.0f) * kInvTile);
        if (map.IsWater(aboveTx, aboveTy, role.abil)) return false;
    }
    if (player.gravDir > 0) {
        float prevBottom = player.prevPos.y + player.h;
        return (player.vel.y > 0.0f) && (prevBottom <= enemyBox.Top() + PhysConst::STOMP_TOLERANCE + 3.0f);
    } else {
        float prevTop = player.prevPos.y;
        return (player.vel.y < 0.0f) && (prevTop >= enemyBox.Bottom() - PhysConst::STOMP_TOLERANCE - 3.0f);
    }
}

RoleSwapDenyReason EvaluateRoleSwap(
    const PlayerState& player,
    const TileMap& map,
    int curRoleIdx,
    int targetRoleIdx,
    float swapCooldownSec
) noexcept {
    if (targetRoleIdx < 0 || targetRoleIdx >= NUM_ROLES || targetRoleIdx == curRoleIdx) {
        return SWAP_DENY_SAME_ROLE;
    }
    if (swapCooldownSec > 0.0f) {
        return SWAP_DENY_COOLDOWN;
    }

    const RoleDef& dst = kRoles[targetRoleIdx];

    // 1. NEVER silently force gravity back to +1: while inverted (gravDir < 0), only kFlipGrav roles are permitted!
    if (player.gravDir < 0 && (dst.abil & kFlipGrav) == 0) {
        return SWAP_DENY_INVERTED_GRAV;
    }

    // 2. Underwater & water-grate gating: cannot switch out of a swimmer while submerged or overlapping a water grate!
    bool inWaterOrGrate = player.inWater;
    if (!inWaterOrGrate) {
        int tx0 = FastFloor(player.pos.x * kInvTile);
        int tx1 = FastFloor((player.pos.x + player.w - 0.01f) * kInvTile);
        int ty0 = FastFloor(player.pos.y * kInvTile);
        int ty1 = FastFloor((player.pos.y + player.h - 0.01f) * kInvTile);
        for (int ty = ty0; ty <= ty1 && !inWaterOrGrate; ++ty) {
            for (int tx = tx0; tx <= tx1; ++tx) {
                uint8_t b = map.GetBase(tx, ty);
                if (b == TILE_WATER_GRATE || map.IsWater(tx, ty, kSwim)) {
                    inWaterOrGrate = true;
                    break;
                }
            }
        }
    }
    if (inWaterOrGrate && (dst.abil & kSwim) == 0) {
        return SWAP_DENY_IN_WATER;
    }

    // 3. Grounded constraint: must stand safely on ground to swap (blocks mid-air jump-swap role-gate bypass!)
    if (!player.onGround) {
        return SWAP_DENY_MIDAIR;
    }

    return SWAP_OK;
}

} // namespace dino
