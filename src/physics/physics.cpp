#include "physics/physics.hpp"
#include "math/math_util.hpp"

namespace dino {

namespace {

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
        int y0 = FastFloor((res.pos.y + eps) / static_cast<float>(TILE_SIZE));
        int y1 = FastFloor((res.pos.y + h - eps) / static_cast<float>(TILE_SIZE));

        if (stepD.x > 0.0f) {
            int tx = FastFloor((res.pos.x + w - eps) / static_cast<float>(TILE_SIZE));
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
            int tx = FastFloor((res.pos.x + eps) / static_cast<float>(TILE_SIZE));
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
        int x0 = FastFloor((res.pos.x + eps) / static_cast<float>(TILE_SIZE));
        int x1 = FastFloor((res.pos.x + w - eps) / static_cast<float>(TILE_SIZE));

        if (stepD.y > 0.0f) {
            int ty = FastFloor((res.pos.y + h - eps) / static_cast<float>(TILE_SIZE));
            int centerTx = FastFloor((res.pos.x + w * 0.5f) / static_cast<float>(TILE_SIZE));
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
            int ty = FastFloor((res.pos.y + eps) / static_cast<float>(TILE_SIZE));
            int centerTx = FastFloor((res.pos.x + w * 0.5f) / static_cast<float>(TILE_SIZE));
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
                int tyPrev = FastFloor((prevTop - eps) / static_cast<float>(TILE_SIZE));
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
    const int centerTx = FastFloor(cx / static_cast<float>(TILE_SIZE));
    const int centerTy = FastFloor(cy / static_cast<float>(TILE_SIZE));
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
        int x0 = FastFloor((p.pos.x + 1.0f) / static_cast<float>(TILE_SIZE));
        int x1 = FastFloor((p.pos.x + p.w - 1.0f) / static_cast<float>(TILE_SIZE));
        int footTy = (p.gravDir > 0)
            ? FastFloor((p.pos.y + p.h + 1.0f) / static_cast<float>(TILE_SIZE))
            : FastFloor((p.pos.y - 1.0f) / static_cast<float>(TILE_SIZE));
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

    if ((role.abil & kFlipGrav) && !p.inWater && p.flipCooldown <= 0.0f && input.IsPressed(ACT_FLIP)) {
        p.gravDir = static_cast<int8_t>(-p.gravDir);
        p.vel.y = static_cast<float>(p.gravDir) * 110.0f;
        p.onGround = false;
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
        int bx0 = FastFloor(p.pos.x / static_cast<float>(TILE_SIZE));
        int bx1 = FastFloor((p.pos.x + p.w) / static_cast<float>(TILE_SIZE));
        int by0 = FastFloor(p.pos.y / static_cast<float>(TILE_SIZE));
        int by1 = FastFloor((p.pos.y + p.h) / static_cast<float>(TILE_SIZE));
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
        int sx0 = FastFloor(minX / static_cast<float>(TILE_SIZE));
        int sx1 = FastFloor(maxX / static_cast<float>(TILE_SIZE));
        int sy0 = FastFloor(minY / static_cast<float>(TILE_SIZE));
        int sy1 = FastFloor(maxY / static_cast<float>(TILE_SIZE));
        for (int ty = sy0; ty <= sy1 && !ev.hitLethalSpike; ++ty) {
            for (int tx = sx0; tx <= sx1; ++tx) {
                if (map.IsLethalSpike(tx, ty, p.prevPos.x, p.prevPos.y, p.pos.x, p.pos.y, p.w, p.h)) {
                    ev.hitLethalSpike = true;
                    break;
                }
            }
        }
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
    int maxHits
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
                int ptx = FastFloor(probeX / static_cast<float>(TILE_SIZE));
                int pty = FastFloor((pool.posY[id] + pool.h[id] + 2.0f) / static_cast<float>(TILE_SIZE));
                int bodyTy = FastFloor((pool.posY[id] + 4.0f) / static_cast<float>(TILE_SIZE));
                bool hasFloorAhead = map.IsSolidFor(ptx, pty, 0u, 1) || map.IsOneWay(ptx, pty);
                bool hasHazardAhead = map.IsLethalSpike(ptx, bodyTy, 1) || map.IsLethalSpike(ptx, pty, 1) || map.IsWater(ptx, bodyTy, 0u);
                if (!hasFloorAhead || hasHazardAhead) pool.velX[id] = -pool.velX[id];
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
            float nextX = pool.posX[id] + pool.velX[id] * dt;
            float probeX = (pool.velX[id] > 0.0f) ? (nextX + pool.w[id] + 2.0f) : (nextX - 2.0f);
            int ptx = FastFloor(probeX / static_cast<float>(TILE_SIZE));
            int pty = FastFloor((pool.posY[id] + pool.h[id] * 0.5f) / static_cast<float>(TILE_SIZE));
            if (map.IsSolidFor(ptx, pty, kSwim, 1) || !map.IsWater(ptx, pty, kSwim) || AbsF(nextX - pool.homeX[id]) > 48.0f) {
                pool.velX[id] = -pool.velX[id];
            } else {
                pool.posX[id] = nextX;
            }
            uint32_t ph = static_cast<uint32_t>(pool.timer[id] * 28.0f);
            pool.posY[id] = pool.homeY[id] + static_cast<float>(FastSin64(ph)) * (4.0f / 127.0f);
            if (pool.velX[id] < 0.0f) pool.flags[id] |= EFLAG_FACING_L;
            else pool.flags[id] &= static_cast<uint8_t>(~EFLAG_FACING_L);
        } else if (k == ENT_PLAYER_SHOT) {
            pool.posX[id] += pool.velX[id] * dt;
            pool.posY[id] += pool.velY[id] * dt;
            int tx = FastFloor((pool.posX[id] + pool.w[id] * 0.5f) / static_cast<float>(TILE_SIZE));
            int ty = FastFloor((pool.posY[id] + pool.h[id] * 0.5f) / static_cast<float>(TILE_SIZE));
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
                int tx = FastFloor((pool.posX[id] + pool.w[id] * 0.5f) / static_cast<float>(TILE_SIZE));
                int ty = FastFloor((pool.posY[id] + pool.h[id] * 0.5f) / static_cast<float>(TILE_SIZE));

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
            int cx = FastFloor((pool.posX[id] + pool.w[id] * 0.5f) / static_cast<float>(TILE_SIZE));
            int cy = FastFloor((pool.posY[id] + 2.0f) / static_cast<float>(TILE_SIZE));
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
            if (pool.flags[id] & EFLAG_ACTIVE_MECH) {
                // Consumed each tick; game step re-sets while rider stays mounted.
                pool.flags[id] &= static_cast<uint8_t>(~EFLAG_ACTIVE_MECH);
                float spd = 92.0f;
                float nextX = pool.posX[id] + spd * dt;
                int frontTx = FastFloor((nextX + pool.w[id] + 2.0f) / static_cast<float>(TILE_SIZE));
                int midTy   = FastFloor((pool.posY[id] + 4.0f) / static_cast<float>(TILE_SIZE));
                float maxTravel = pool.homeX[id] + 24.0f * static_cast<float>(TILE_SIZE);
                if (nextX <= maxTravel && !map.IsSolidFor(frontTx, midTy, 0u, 1)) {
                    pool.posX[id] = nextX;
                    pool.velX[id] = spd;
                } else {
                    pool.velX[id] = 0.0f;
                }
            } else if (pool.posX[id] > pool.homeX[id] + 0.5f) {
                float retSpd = 64.0f;
                float nextX = pool.posX[id] - retSpd * dt;
                if (nextX < pool.homeX[id]) nextX = pool.homeX[id];
                int backTx = FastFloor((nextX - 2.0f) / static_cast<float>(TILE_SIZE));
                int midTy  = FastFloor((pool.posY[id] + 4.0f) / static_cast<float>(TILE_SIZE));
                if (!map.IsSolidFor(backTx, midTy, 0u, 1)) {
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
                float spd = 116.0f;
                float nextX = pool.posX[id] + spd * dt;
                float maxChaseX = pool.homeX[id] + 34.0f * static_cast<float>(TILE_SIZE);
                if (nextX <= maxChaseX) {
                    pool.posX[id] = nextX;
                    pool.velX[id] = spd;
                } else {
                    pool.velX[id] = 0.0f;
                    pool.flags[id] &= static_cast<uint8_t>(~EFLAG_ACTIVE_MECH);
                }
            } else {
                pool.velX[id] = 0.0f;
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
        int aboveTx = FastFloor((player.pos.x + player.w * 0.5f) / static_cast<float>(TILE_SIZE));
        int aboveTy = FastFloor((player.pos.y - 4.0f) / static_cast<float>(TILE_SIZE));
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
        int tx0 = FastFloor(player.pos.x / static_cast<float>(TILE_SIZE));
        int tx1 = FastFloor((player.pos.x + player.w - 0.01f) / static_cast<float>(TILE_SIZE));
        int ty0 = FastFloor(player.pos.y / static_cast<float>(TILE_SIZE));
        int ty1 = FastFloor((player.pos.y + player.h - 0.01f) / static_cast<float>(TILE_SIZE));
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
