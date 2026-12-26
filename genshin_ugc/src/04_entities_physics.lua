-- 实体池、粒子池、死区镜头与物理引擎
do
    local Util = M.Util
    local Abil = M.Abil
    local ACT  = M.ACT
    local Tile = M.Tile
    local Dyn  = M.Dyn
    local TProp = M.TProp
    local kTileProps = M.kTileProps
    local TILE_SIZE = M.CONFIG.TILE_SIZE
    local LOGIC_W   = M.CONFIG.LOGIC_W
    local LOGIC_H   = M.CONFIG.LOGIC_H

    local EntKind = {
        NONE         = 0,
        WALKER       = 1,
        FLYER        = 2,
        SWIMMER      = 3,
        HEART_PICKUP = 4,
        BERRY_PICKUP = 5,
        PLAYER_SHOT  = 6,
        BOSS_SHOT    = 7,
        FLOAT_RAFT   = 8,
        CHASER       = 9,
        VEHICLE      = 10,
    }
    M.EntKind = EntKind

    local EFlag = {
        NONE         = 0,
        ON_GROUND    = 1 << 0,
        FACING_L     = 1 << 1,
        SQUASHED     = 1 << 2,
        BOSS_DEPTH   = 1 << 3,
        BOSS_WAVE    = 1 << 4,
        BOSS_BEAM    = 1 << 5,
        BOSS_BARRIER = 1 << 6,
        ACTIVE_MECH  = 1 << 7,
    }
    M.EFlag = EFlag

    local PhysConst = {
        GRAV_RISE          = 1000.0,
        GRAV_FALL          = 1400.0,
        MAX_FALL_SPEED     = 440.0,
        JUMP_CUT_MULT      = 0.40,
        COYOTE_TIME        = 0.08,
        JUMP_BUFFER_TIME   = 0.12,
        GROUND_ACCEL       = 700.0,
        AIR_ACCEL          = 560.0,
        GROUND_FRICTION    = 1200.0,
        AIR_DRAG           = 240.0,
        WATER_THRUST_UP    = 1200.0,
        WATER_BOOST_UP     = 1650.0,
        WATER_DRAG_TICK    = 0.85,
        FLIP_COOLDOWN      = 0.25,
        WEAPON_COOLDOWN    = 1.00,
        ROLE_SWAP_COOLDOWN = 1.50,
        INVULN_TIME        = 1.50,
        SUFFOCATE_PERIOD   = 2.00,
        STOMP_BOUNCE_1     = 280.0,
        STOMP_BOUNCE_2     = 360.0,
        STOMP_TOLERANCE    = 4.0,
        PLAYER_W           = 12.0,
        PLAYER_H           = 14.0,
    }
    M.PhysConst = PhysConst

    local SwapDeny = {
        OK            = 0,
        SAME_ROLE     = 1,
        COOLDOWN      = 2,
        MIDAIR        = 3,
        IN_WATER      = 4,
        INVERTED_GRAV = 5,
    }
    M.SwapDeny = SwapDeny

    local MAX_ENTITIES = 256
    local EntityPool = {}
    EntityPool.__index = EntityPool

    function EntityPool.New()
        local self = setmetatable({
            active = {}, kind = {}, flags = {}, gravDir = {},
            posX = {}, posY = {}, prevX = {}, prevY = {},
            velX = {}, velY = {}, w = {}, h = {},
            homeX = {}, homeY = {}, timer = {},
            freeNext = {}, denseList = {}, sparsePos = {},
            freeHead = 1, activeCount = 0,
        }, EntityPool)
        self:Clear()
        return self
    end

    function EntityPool:Clear()
        for i = 1, MAX_ENTITIES do
            self.active[i] = false
            self.kind[i] = EntKind.NONE
            self.flags[i] = 0
            self.freeNext[i] = (i < MAX_ENTITIES) and (i + 1) or 0
            self.sparsePos[i] = 0
        end
        self.freeHead = 1
        self.activeCount = 0
    end

    function EntityPool:Spawn(k, x, y, bw, bh, vx, vy, flg)
        local id = self.freeHead
        if id == 0 then return nil end
        self.freeHead = self.freeNext[id]
        vx = vx or 0.0
        vy = vy or 0.0
        flg = flg or 0

        self.active[id]  = true
        self.kind[id]    = k
        self.flags[id]   = flg | ((vx < 0.0) and EFlag.FACING_L or 0)
        self.gravDir[id] = 1
        self.posX[id]    = x
        self.posY[id]    = y
        self.prevX[id]   = x
        self.prevY[id]   = y
        self.velX[id]    = vx
        self.velY[id]    = vy
        self.w[id]       = bw
        self.h[id]       = bh
        self.homeX[id]   = x
        self.homeY[id]   = y
        self.timer[id]   = 0.0

        self.activeCount = self.activeCount + 1
        self.sparsePos[id] = self.activeCount
        self.denseList[self.activeCount] = id
        return id
    end

    function EntityPool:Despawn(id)
        if not id or not self.active[id] then return end
        self.active[id] = false
        self.kind[id] = EntKind.NONE

        local pos = self.sparsePos[id]
        local lastId = self.denseList[self.activeCount]
        self.activeCount = self.activeCount - 1
        if pos <= self.activeCount then
            self.denseList[pos] = lastId
            self.sparsePos[lastId] = pos
        end
        self.sparsePos[id] = 0
        self.freeNext[id] = self.freeHead
        self.freeHead = id
    end

    function EntityPool:IsEnemy(id)
        local k = self.kind[id]
        return k == EntKind.WALKER or k == EntKind.FLYER or k == EntKind.SWIMMER
    end

    M.EntityPool = EntityPool

    local MAX_PARTICLES = 64
    local ParticlePool = {}
    ParticlePool.__index = ParticlePool

    function ParticlePool.New()
        return setmetatable({
            x = {}, y = {}, vx = {}, vy = {},
            life = {}, maxLife = {}, color = {}, size = {}, grav = {},
            count = 0,
        }, ParticlePool)
    end

    function ParticlePool:Clear()
        self.count = 0
    end

    function ParticlePool:Emit(px, py, pvx, pvy, dur, col, sz, useGrav)
        local idx
        if self.count < MAX_PARTICLES then
            self.count = self.count + 1
            idx = self.count
        else
            idx = MAX_PARTICLES
        end
        self.x[idx] = px; self.y[idx] = py
        self.vx[idx] = pvx; self.vy[idx] = pvy
        self.life[idx] = dur; self.maxLife[idx] = dur
        self.color[idx] = col; self.size[idx] = sz or 2
        self.grav[idx] = useGrav or 1
    end

    function ParticlePool:Update(dt)
        local i = 1
        while i <= self.count do
            self.life[i] = self.life[i] - dt
            if self.life[i] <= 0.0 then
                local last = self.count
                self.count = last - 1
                if i <= self.count then
                    self.x[i] = self.x[last]; self.y[i] = self.y[last]
                    self.vx[i] = self.vx[last]; self.vy[i] = self.vy[last]
                    self.life[i] = self.life[last]; self.maxLife[i] = self.maxLife[last]
                    self.color[i] = self.color[last]; self.size[i] = self.size[last]
                    self.grav[i] = self.grav[last]
                end
            else
                if self.grav[i] ~= 0 then
                    self.vy[i] = self.vy[i] + 550.0 * dt
                end
                self.x[i] = self.x[i] + self.vx[i] * dt
                self.y[i] = self.y[i] + self.vy[i] * dt
                i = i + 1
            end
        end
    end

    M.ParticlePool = ParticlePool

    local Camera = {}
    Camera.__index = Camera

    function Camera.New()
        return setmetatable({
            x = 0.0, y = 0.0, prevX = 0.0, prevY = 0.0,
            deadX = 208.0, deadY = 106.0, deadW = 64.0, deadH = 58.0,
            viewW = LOGIC_W, viewH = LOGIC_H,
            showcaseBias = 0.0,
        }, Camera)
    end

    function Camera:SetViewport(vw, vh)
        self.viewW = Util.Max(LOGIC_W, vw or LOGIC_W)
        self.viewH = Util.Max(LOGIC_H, vh or LOGIC_H)
    end

    function Camera:ClampToBounds(map)
        local extraX = (self.viewW - LOGIC_W) * 0.5
        local extraY = (self.viewH - LOGIC_H) * 0.5
        local mapW = map.width * TILE_SIZE
        local mapH = map.height * TILE_SIZE
        local minX = extraX
        local maxX = mapW - LOGIC_W - extraX
        if minX <= maxX then
            self.x = Util.Clamp(self.x, minX, maxX)
        else
            self.x = (mapW - LOGIC_W) * 0.5
        end
        local minY = extraY
        local maxY = mapH - LOGIC_H - extraY
        if minY <= maxY then
            self.y = Util.Clamp(self.y, minY, maxY)
        else
            self.y = (mapH - LOGIC_H) * 0.5
        end
    end

    function Camera:SnapTo(cx, cy, map)
        self.x = cx - LOGIC_W * 0.5
        self.y = cy - LOGIC_H * 0.5
        self:ClampToBounds(map)
        self.prevX = self.x
        self.prevY = self.y
        self.showcaseBias = 0.0
    end

    function Camera:Update(cx, cy, facing, inShowcase, map, dt)
        self.prevX = self.x
        self.prevY = self.y
        local wantBias = inShowcase and (facing * 44.0) or 0.0
        self.showcaseBias = self.showcaseBias + (wantBias - self.showcaseBias) * Util.Min(1.0, dt * 4.5)

        local focusX = cx + self.showcaseBias
        local focusY = cy
        local leftEdge  = self.x + self.deadX
        local rightEdge = self.x + self.deadX + self.deadW
        local topEdge   = self.y + self.deadY
        local botEdge   = self.y + self.deadY + self.deadH

        local desiredX = self.x
        local desiredY = self.y
        if focusX < leftEdge then desiredX = focusX - self.deadX
        elseif focusX > rightEdge then desiredX = focusX - (self.deadX + self.deadW) end
        if focusY < topEdge then desiredY = focusY - self.deadY
        elseif focusY > botEdge then desiredY = focusY - (self.deadY + self.deadH) end

        self.x = self.x + (desiredX - self.x) * Util.Min(1.0, dt * 11.0)
        self.y = self.y + (desiredY - self.y) * Util.Min(1.0, dt * 9.0)
        self:ClampToBounds(map)
    end

    function Camera:Interpolated(alpha)
        return Util.Lerp(self.prevX, self.x, alpha), Util.Lerp(self.prevY, self.y, alpha)
    end

    M.Camera = Camera

    local Player = {}
    Player.__index = Player

    function Player.New()
        local self = setmetatable({}, Player)
        self:ResetAt(32.0, 160.0, 1, M.ROLES[0], false)
        return self
    end

    function Player:ResetAt(px, py, gDir, role, keepWeapon)
        self.x = px; self.y = py
        self.prevX = px; self.prevY = py
        self.vx = 0.0; self.vy = 0.0
        self.w = PhysConst.PLAYER_W
        self.h = PhysConst.PLAYER_H
        self.gravDir = gDir
        self.facing = 1
        self.onGround = false
        self.inWater = false
        self.wasInWater = false
        self.waterBoosting = false
        self.onFlipPad = false
        self.jumpCutApplied = false
        self.headBonkLatched = false
        self.alive = true
        if not keepWeapon then self.hasWeapon = false end
        self.weaponCooldown = 0.0
        self.cooldownWarnTimer = 0.0
        self.coyoteTimer = 0.0
        self.jumpBufferTimer = 0.0
        self.flipCooldown = 0.0
        self.invulnTimer = 0.0
        self.breath = (role.breathMax > 0.0) and role.breathMax or 60.0
        self.suffocateTimer = 0.0
        self.speedBoostTimer = 0.0
        self.hp = 3
        self.maxHp = 3
        self.stompCombo = 0
        self.walkPhase = 0
        self.tailPhase = 0
        self.tailExcite = 0
    end

    M.Player = Player

    local Physics = {}

    local function IsSupportTile(tx, ty, prevBottom, gravDir, actorAbil, map)
        if map:IsSolidFor(tx, ty, actorAbil, gravDir) then return true end
        if gravDir > 0 and map:IsOneWay(tx, ty) then
            local tileTop = ty * TILE_SIZE
            if prevBottom <= tileTop + 1.5 then return true end
        end
        return false
    end

    function Physics.MoveAndCollide(px, py, vx, vy, w, h, dx, dy, gravDir, actorAbil, map)
        local rx, ry, rvx, rvy = px, py, vx, vy
        local hitX, onGround, hitHead, hitSpikeTip = false, false, false, false
        local headTx, headTy = -1, -1

        local maxAbs = Util.Max(Util.Abs(dx), Util.Abs(dy))
        local subSteps = 1
        if maxAbs > 6.0 then
            subSteps = Util.FastFloor(maxAbs / 6.0) + 1
            if subSteps > 6 then subSteps = 6 end
        end
        local sdx = dx / subSteps
        local sdy = dy / subSteps
        local eps = 0.001

        for _ = 1, subSteps do
            rx = rx + sdx
            local y0 = Util.FastFloor((ry + eps) / TILE_SIZE)
            local y1 = Util.FastFloor((ry + h - eps) / TILE_SIZE)
            if sdx > 0.0 then
                local tx = Util.FastFloor((rx + w - eps) / TILE_SIZE)
                for ty = y0, y1 do
                    if map:IsSolidFor(tx, ty, actorAbil, gravDir) then
                        rx = tx * TILE_SIZE - w
                        rvx = 0.0
                        sdx = 0.0
                        hitX = true
                        break
                    end
                end
            elseif sdx < 0.0 then
                local tx = Util.FastFloor((rx + eps) / TILE_SIZE)
                for ty = y0, y1 do
                    if map:IsSolidFor(tx, ty, actorAbil, gravDir) then
                        rx = (tx + 1) * TILE_SIZE
                        rvx = 0.0
                        sdx = 0.0
                        hitX = true
                        break
                    end
                end
            end

            local prevTop = ry
            local prevBottom = ry + h
            ry = ry + sdy
            local x0 = Util.FastFloor((rx + eps) / TILE_SIZE)
            local x1 = Util.FastFloor((rx + w - eps) / TILE_SIZE)

            if sdy > 0.0 then
                local ty = Util.FastFloor((ry + h - eps) / TILE_SIZE)
                local centerTx = Util.FastFloor((rx + w * 0.5) / TILE_SIZE)
                local collided = false
                local hitTx = centerTx
                for tx = x0, x1 do
                    if IsSupportTile(tx, ty, prevBottom, gravDir, actorAbil, map) then
                        collided = true
                        if tx == centerTx then hitTx = tx
                        elseif not map:IsSolidFor(hitTx, ty, actorAbil, gravDir) then hitTx = tx end
                        if map:GetBase(tx, ty) == Tile.SPIKE_UP then
                            local tileL = tx * TILE_SIZE
                            local tileR = tileL + TILE_SIZE
                            if rx + w - 1.0 > tileL and rx + 1.0 < tileR then hitSpikeTip = true end
                        end
                    end
                end
                if collided then
                    ry = ty * TILE_SIZE - h
                    rvy = 0.0
                    sdy = 0.0
                    if gravDir > 0 then
                        onGround = true
                    else
                        hitHead = true
                        headTx = hitTx; headTy = ty
                    end
                end
            elseif sdy < 0.0 then
                local ty = Util.FastFloor((ry + eps) / TILE_SIZE)
                local centerTx = Util.FastFloor((rx + w * 0.5) / TILE_SIZE)
                local solidCollided = false
                local solidLandY = (ty + 1) * TILE_SIZE
                local hitTx = centerTx
                local solidSpikeTip = false
                for tx = x0, x1 do
                    if map:IsSolidFor(tx, ty, actorAbil, gravDir) then
                        solidCollided = true
                        if tx == centerTx then hitTx = tx
                        elseif not map:IsSolidFor(hitTx, ty, actorAbil, gravDir) then hitTx = tx end
                        if map:GetBase(tx, ty) == Tile.SPIKE_DOWN then
                            local tileL = tx * TILE_SIZE
                            local tileR = tileL + TILE_SIZE
                            if rx + w - 1.0 > tileL and rx + 1.0 < tileR then solidSpikeTip = true end
                        end
                    end
                end

                -- 反重力恐龙可站立在 Tile.ONEWAY（厚 5px）下表面
                local owCollided = false
                local owLandY = -1e9
                if gravDir < 0 then
                    local tyPrev = Util.FastFloor((prevTop - eps) / TILE_SIZE)
                    if tyPrev < ty then tyPrev = ty end
                    for checkTy = tyPrev, ty, -1 do
                        local plankBottom = checkTy * TILE_SIZE + 5.0
                        if prevTop >= plankBottom - 1.5 and ry <= plankBottom then
                            for tx = x0, x1 do
                                if map:IsOneWay(tx, checkTy) then
                                    owCollided = true
                                    owLandY = plankBottom
                                    break
                                end
                            end
                            if owCollided then break end
                        end
                    end
                end

                if solidCollided and ((not owCollided) or (solidLandY >= owLandY)) then
                    ry = solidLandY
                    rvy = 0.0
                    sdy = 0.0
                    if solidSpikeTip then hitSpikeTip = true end
                    if gravDir < 0 then
                        onGround = true
                    else
                        hitHead = true
                        headTx = hitTx; headTy = ty
                    end
                elseif owCollided then
                    ry = owLandY
                    rvy = 0.0
                    sdy = 0.0
                    onGround = true
                end
            end
        end

        return rx, ry, rvx, rvy, hitX, onGround, hitHead, hitSpikeTip, headTx, headTy
    end

    -- 复用事件与命中表，避免每帧短生命周期表分配触发 GC
    local _stepEv = {}
    local _stepHits = {}

    function Physics.StepPlayer(p, input, role, map, dt)
        local ev = _stepEv
        ev.didJump = false; ev.didLand = false; ev.didFlip = false
        ev.didEnterWater = false; ev.didExitWater = false; ev.hitWaterReset = false
        ev.didRefillBubble = false; ev.didSuffocateDmg = false
        ev.hitLethalSpike = false; ev.fellOutOfWorld = false
        ev.didShoot = false; ev.didShootCooldownWarn = false
        ev.didBonkTile = false; ev.bonkTileX = -1; ev.bonkTileY = -1
        ev.didTouchCeilSw = false; ev.ceilSwX = -1; ev.ceilSwY = -1
        ev.didStepDelayPad = false; ev.delayPadX = -1; ev.delayPadY = -1

        p.prevX = p.x
        p.prevY = p.y
        p.waterBoosting = false
        if not p.alive then return ev end

        if p.invulnTimer > 0.0 then p.invulnTimer = Util.Max(0.0, p.invulnTimer - dt) end
        if p.flipCooldown > 0.0 then p.flipCooldown = Util.Max(0.0, p.flipCooldown - dt) end
        if p.speedBoostTimer > 0.0 then p.speedBoostTimer = Util.Max(0.0, p.speedBoostTimer - dt) end
        if p.weaponCooldown > 0.0 then p.weaponCooldown = Util.Max(0.0, p.weaponCooldown - dt) end
        if p.weaponCooldown <= 0.0 then
            p.cooldownWarnTimer = 0.0
        elseif p.cooldownWarnTimer > 0.0 then
            p.cooldownWarnTimer = Util.Max(0.0, p.cooldownWarnTimer - dt)
        end
        if p.tailExcite > 0 then p.tailExcite = p.tailExcite - 1 end

        local cx = p.x + p.w * 0.5
        local cy = p.y + p.h * 0.5
        local centerTx = Util.FastFloor(cx / TILE_SIZE)
        local centerTy = Util.FastFloor(cy / TILE_SIZE)
        local nowInWater = map:IsWater(centerTx, centerTy, role.abil)

        if nowInWater and (role.abil & Abil.kSwim) == 0 then
            ev.hitWaterReset = true
            return ev
        end

        p.wasInWater = p.inWater
        p.inWater = nowInWater

        if (not p.wasInWater) and p.inWater then
            ev.didEnterWater = true
            p.vy = p.vy * 0.45
            p.gravDir = 1
        elseif p.wasInWater and (not p.inWater) then
            ev.didExitWater = true
            local autoWaterHop = false
            if p.vy < -20.0 and (input:IsHeld(ACT.JUMP) or (role.abil & Abil.kSwim) ~= 0) then
                if p.vy > -265.0 then p.vy = -265.0 end
                autoWaterHop = not input:IsHeld(ACT.JUMP)
            end
            p.jumpCutApplied = autoWaterHop
        end

        p.onFlipPad = false
        if p.onGround and not p.inWater then
            local x0 = Util.FastFloor((p.x + 1.0) / TILE_SIZE)
            local x1 = Util.FastFloor((p.x + p.w - 1.0) / TILE_SIZE)
            local footTy = (p.gravDir > 0)
                and Util.FastFloor((p.y + p.h + 1.0) / TILE_SIZE)
                or Util.FastFloor((p.y - 1.0) / TILE_SIZE)
            for tx = x0, x1 do
                local ft = map:GetBase(tx, footTy)
                if M.IsTileFlipPad(ft) then
                    p.onFlipPad = true
                    p.flipCooldown = 0.0
                end
                if ft == Tile.DELAY_PAD and not map.delayTriggered and not map.delayCompleted then
                    ev.didStepDelayPad = true
                    ev.delayPadX = tx; ev.delayPadY = footTy
                end
                if p.gravDir < 0 and ft == Tile.SWITCH_CEIL and map:GetDyn(tx, footTy) == Dyn.INTACT then
                    ev.didTouchCeilSw = true
                    ev.ceilSwX = tx; ev.ceilSwY = footTy
                end
            end
        end

        if (role.abil & Abil.kFlipGrav) ~= 0 and not p.inWater and p.flipCooldown <= 0.0 and input:IsPressed(ACT.FLIP) then
            p.gravDir = -p.gravDir
            p.vy = p.gravDir * 110.0
            p.onGround = false
            p.coyoteTimer = 0.0
            p.jumpBufferTimer = 0.0
            p.flipCooldown = PhysConst.FLIP_COOLDOWN
            p.tailExcite = 18
            ev.didFlip = true
        end

        if p.hasWeapon and input:IsPressed(ACT.SHOOT) then
            if p.weaponCooldown <= 0.0 then
                p.weaponCooldown = PhysConst.WEAPON_COOLDOWN
                p.cooldownWarnTimer = 0.0
                p.tailExcite = 14
                ev.didShoot = true
            else
                p.cooldownWarnTimer = Util.Min(0.90, p.weaponCooldown)
                ev.didShootCooldownWarn = true
            end
        end

        if p.onGround then
            p.coyoteTimer = PhysConst.COYOTE_TIME
            p.stompCombo = 0
            p.jumpCutApplied = false
        else
            p.coyoteTimer = Util.Max(0.0, p.coyoteTimer - dt)
        end
        if input:IsPressed(ACT.JUMP) then
            p.jumpBufferTimer = PhysConst.JUMP_BUFFER_TIME
        else
            p.jumpBufferTimer = Util.Max(0.0, p.jumpBufferTimer - dt)
        end

        local moveDir = 0
        if input:IsHeld(ACT.LEFT) then moveDir = moveDir - 1 end
        if input:IsHeld(ACT.RIGHT) then moveDir = moveDir + 1 end
        if moveDir ~= 0 then p.facing = moveDir end

        local wantRun = ((role.abil & Abil.kRun) ~= 0) and input:IsHeld(ACT.RUN)
        local boostMult = (p.speedBoostTimer > 0.0) and 1.2 or 1.0
        local currentVx, currentVy = 0.0, 0.0

        if p.inWater then
            local waterTile = map:GetBase(centerTx, centerTy)
            currentVx = M.TileCurrentVx(waterTile, map.currentsReversed)
            currentVy = M.TileCurrentVy(waterTile)
            p.waterBoosting = wantRun and ((role.abil & Abil.kSwim) ~= 0)
            local maxSpeedX = (p.waterBoosting and role.waterBoostSpeed or role.waterSpeed) * boostMult
            local accel = p.waterBoosting and 640.0 or 420.0
            local drag = 480.0
            if moveDir ~= 0 then
                local target = moveDir * maxSpeedX
                if p.vx < target then p.vx = Util.Min(target, p.vx + accel * dt)
                elseif p.vx > target then p.vx = Util.Max(target, p.vx - accel * dt) end
            else
                if p.vx > 0.0 then p.vx = Util.Max(0.0, p.vx - drag * dt)
                elseif p.vx < 0.0 then p.vx = Util.Min(0.0, p.vx + drag * dt) end
            end
        else
            local maxSpeedX = (wantRun and role.runSpeed or role.walkSpeed) * boostMult
            local accel = p.onGround and PhysConst.GROUND_ACCEL or PhysConst.AIR_ACCEL
            local fric  = p.onGround and PhysConst.GROUND_FRICTION or PhysConst.AIR_DRAG
            if moveDir ~= 0 then
                local target = moveDir * maxSpeedX
                if p.onGround and (p.vx * moveDir < 0.0) then
                    accel = PhysConst.GROUND_FRICTION * 1.15
                end
                if p.vx < target then p.vx = Util.Min(target, p.vx + accel * dt)
                elseif p.vx > target then p.vx = Util.Max(target, p.vx - accel * dt) end
            else
                if p.vx > 0.0 then p.vx = Util.Max(0.0, p.vx - fric * dt)
                elseif p.vx < 0.0 then p.vx = Util.Min(0.0, p.vx + fric * dt) end
            end
        end

        if p.inWater then
            local ay = PhysConst.GRAV_FALL * role.gravScale
            local upThrust = p.waterBoosting and PhysConst.WATER_BOOST_UP or PhysConst.WATER_THRUST_UP
            if input:IsHeld(ACT.JUMP) then
                ay = ay - upThrust
            elseif input:IsHeld(ACT.DOWN) then
                ay = ay + (p.waterBoosting and 640.0 or 420.0)
            end
            ay = ay + currentVy * 4.5
            p.vy = (p.vy + ay * dt) * PhysConst.WATER_DRAG_TICK
            local yLim = p.waterBoosting and 210.0 or 165.0
            p.vy = Util.Clamp(p.vy, -yLim, 145.0)

            local hitBubble = false
            local bx0 = Util.FastFloor(p.x / TILE_SIZE)
            local bx1 = Util.FastFloor((p.x + p.w) / TILE_SIZE)
            local by0 = Util.FastFloor(p.y / TILE_SIZE)
            local by1 = Util.FastFloor((p.y + p.h) / TILE_SIZE)
            for ty = by0, by1 do
                for tx = bx0, bx1 do
                    if map:GetBase(tx, ty) == Tile.BUBBLE then hitBubble = true end
                end
            end
            if hitBubble then
                if p.breath < role.breathMax - 1.0 then ev.didRefillBubble = true end
                p.breath = role.breathMax
                p.suffocateTimer = 0.0
            elseif role.breathMax > 0.0 then
                p.breath = Util.Max(0.0, p.breath - dt)
                if p.breath <= 0.0 then
                    p.suffocateTimer = p.suffocateTimer + dt
                    if p.suffocateTimer >= PhysConst.SUFFOCATE_PERIOD then
                        p.suffocateTimer = p.suffocateTimer - PhysConst.SUFFOCATE_PERIOD
                        ev.didSuffocateDmg = true
                    end
                end
            end
        else
            p.breath = (role.breathMax > 0.0) and role.breathMax or 60.0
            p.suffocateTimer = 0.0

            if (role.abil & Abil.kJump) ~= 0 and p.jumpBufferTimer > 0.0 and p.coyoteTimer > 0.0 then
                p.vy = -p.gravDir * role.jumpSpeed
                p.onGround = false
                p.coyoteTimer = 0.0
                p.jumpBufferTimer = 0.0
                p.jumpCutApplied = false
                p.tailExcite = 14
                ev.didJump = true
            end

            local movingAgainstGrav = (p.vy * p.gravDir) < 0.0
            if (not p.jumpCutApplied) and movingAgainstGrav and (not input:IsHeld(ACT.JUMP)) then
                p.vy = p.vy * PhysConst.JUMP_CUT_MULT
                p.jumpCutApplied = true
            end

            local g = movingAgainstGrav and PhysConst.GRAV_RISE or PhysConst.GRAV_FALL
            p.vy = Util.Clamp(p.vy + p.gravDir * g * dt, -PhysConst.MAX_FALL_SPEED, PhysConst.MAX_FALL_SPEED)
        end

        local wasOnGround = p.onGround
        local rx, ry, rvx, rvy, _, onGround, hitHead, hitSpikeTip, headTx, headTy =
            Physics.MoveAndCollide(p.x, p.y, p.vx, p.vy, p.w, p.h, (p.vx + currentVx) * dt, p.vy * dt, p.gravDir, role.abil, map)
        p.x = rx; p.y = ry; p.vx = rvx; p.vy = rvy; p.onGround = onGround

        if (not wasOnGround) and p.onGround then ev.didLand = true end
        if hitHead and headTx >= 0 and headTy >= 0 then
            if not p.headBonkLatched then
                local ht = map:GetBase(headTx, headTy)
                if ((kTileProps[ht] or 0) & TProp.BONKABLE) ~= 0 then
                    ev.didBonkTile = true
                    ev.bonkTileX = headTx; ev.bonkTileY = headTy
                end
                p.headBonkLatched = true
            end
        else
            p.headBonkLatched = false
        end

        if hitSpikeTip then
            ev.hitLethalSpike = true
        else
            local minX = Util.Min(p.prevX, p.x) + 1.0
            local maxX = Util.Max(p.prevX, p.x) + p.w - 1.0
            local minY = Util.Min(p.prevY, p.y) - 0.5
            local maxY = Util.Max(p.prevY, p.y) + p.h + 0.5
            local sx0 = Util.FastFloor(minX / TILE_SIZE)
            local sx1 = Util.FastFloor(maxX / TILE_SIZE)
            local sy0 = Util.FastFloor(minY / TILE_SIZE)
            local sy1 = Util.FastFloor(maxY / TILE_SIZE)
            for ty = sy0, sy1 do
                if ev.hitLethalSpike then break end
                for tx = sx0, sx1 do
                    if map:IsLethalSpikeSweep(tx, ty, p.prevX, p.prevY, p.x, p.y, p.w, p.h) then
                        ev.hitLethalSpike = true
                        break
                    end
                end
            end
        end

        if p.y > map.height * TILE_SIZE + 24.0 or p.y < -48.0 then
            ev.fellOutOfWorld = true
        end

        local absVx = Util.Abs(p.vx)
        if p.inWater then
            local bEx = p.waterBoosting and 4 or 0
            p.walkPhase = (p.walkPhase + 4 + bEx) & 0xFFFF
            p.tailPhase = (p.tailPhase + 3 + bEx + Util.FastFloor(absVx * 0.04)) & 0xFFFF
        elseif p.onGround and absVx > 8.0 then
            local step = 2 + Util.FastFloor(absVx * 0.045)
            p.walkPhase = (p.walkPhase + step) & 0xFFFF
            p.tailPhase = (p.tailPhase + 2 + Util.FastFloor(absVx * 0.032)) & 0xFFFF
        elseif not p.onGround then
            p.tailPhase = (p.tailPhase + 3) & 0xFFFF
        else
            p.walkPhase = 0
            p.tailPhase = (p.tailPhase + 2) & 0xFFFF
        end
        if p.tailExcite > 0 then p.tailPhase = (p.tailPhase + 3) & 0xFFFF end

        return ev
    end

    function Physics.StepEntities(pool, map, dt)
        local hits = _stepHits
        for k = #hits, 1, -1 do hits[k] = nil end
        local i = 1
        while i <= pool.activeCount do
            local id = pool.denseList[i]
            pool.prevX[id] = pool.posX[id]
            pool.prevY[id] = pool.posY[id]
            pool.timer[id] = pool.timer[id] + dt

            if (pool.flags[id] & EFlag.SQUASHED) ~= 0 then
                if pool.timer[id] >= 0.22 then
                    pool:Despawn(id)
                else
                    i = i + 1
                end
            else
                local k = pool.kind[id]
                local despawned = false

                if k == EntKind.WALKER then
                    pool.velY[id] = Util.Min(pool.velY[id] + PhysConst.GRAV_FALL * dt, PhysConst.MAX_FALL_SPEED)
                    local rx, ry, _, rvy, hitX, onGround = Physics.MoveAndCollide(
                        pool.posX[id], pool.posY[id], pool.velX[id], pool.velY[id],
                        pool.w[id], pool.h[id], pool.velX[id] * dt, pool.velY[id] * dt, 1, 0, map
                    )
                    pool.posX[id] = rx; pool.posY[id] = ry; pool.velY[id] = rvy
                    if hitX then
                        pool.velX[id] = -pool.velX[id]
                    elseif onGround then
                        local probeX = (pool.velX[id] > 0.0) and (pool.posX[id] + pool.w[id] + 2.0) or (pool.posX[id] - 2.0)
                        local ptx = Util.FastFloor(probeX / TILE_SIZE)
                        local pty = Util.FastFloor((pool.posY[id] + pool.h[id] + 2.0) / TILE_SIZE)
                        local bodyTy = Util.FastFloor((pool.posY[id] + 4.0) / TILE_SIZE)
                        local hasFloor = map:IsSolidFor(ptx, pty, 0, 1) or map:IsOneWay(ptx, pty)
                        local hasHazard = map:IsLethalSpikeDir(ptx, bodyTy, 1) or map:IsLethalSpikeDir(ptx, pty, 1) or map:IsWater(ptx, bodyTy, 0)
                        if (not hasFloor) or hasHazard then pool.velX[id] = -pool.velX[id] end
                    end
                    if pool.velX[id] < 0.0 then pool.flags[id] = pool.flags[id] | EFlag.FACING_L
                    else pool.flags[id] = pool.flags[id] & (~EFlag.FACING_L) end
                    if pool.posY[id] > map.height * TILE_SIZE + 32.0 then
                        pool:Despawn(id); despawned = true
                    end

                elseif k == EntKind.FLYER then
                    local ph = Util.FastFloor(pool.timer[id] * 24.0)
                    pool.posY[id] = pool.homeY[id] + Util.FastSin64(ph) * (14.0 / 127.0)
                    pool.posX[id] = pool.homeX[id] + Util.FastCos64(ph >> 1) * (10.0 / 127.0)

                elseif k == EntKind.SWIMMER then
                    local nextX = pool.posX[id] + pool.velX[id] * dt
                    local probeX = (pool.velX[id] > 0.0) and (nextX + pool.w[id] + 2.0) or (nextX - 2.0)
                    local ptx = Util.FastFloor(probeX / TILE_SIZE)
                    local pty = Util.FastFloor((pool.posY[id] + pool.h[id] * 0.5) / TILE_SIZE)
                    if map:IsSolidFor(ptx, pty, Abil.kSwim, 1) or (not map:IsWater(ptx, pty, Abil.kSwim)) or Util.Abs(nextX - pool.homeX[id]) > 48.0 then
                        pool.velX[id] = -pool.velX[id]
                    else
                        pool.posX[id] = nextX
                    end
                    local ph = Util.FastFloor(pool.timer[id] * 28.0)
                    pool.posY[id] = pool.homeY[id] + Util.FastSin64(ph) * (4.0 / 127.0)
                    if pool.velX[id] < 0.0 then pool.flags[id] = pool.flags[id] | EFlag.FACING_L
                    else pool.flags[id] = pool.flags[id] & (~EFlag.FACING_L) end

                elseif k == EntKind.PLAYER_SHOT then
                    pool.posX[id] = pool.posX[id] + pool.velX[id] * dt
                    pool.posY[id] = pool.posY[id] + pool.velY[id] * dt
                    local tx = Util.FastFloor((pool.posX[id] + pool.w[id] * 0.5) / TILE_SIZE)
                    local ty = Util.FastFloor((pool.posY[id] + pool.h[id] * 0.5) / TILE_SIZE)
                    local bt = map:GetBase(tx, ty)
                    if ((kTileProps[bt] or 0) & TProp.SHOOTABLE) ~= 0 then
                        hits[#hits + 1] = { tx = tx, ty = ty }
                        pool:Despawn(id); despawned = true
                    elseif pool.timer[id] > 2.2 or map:IsSolidFor(tx, ty, Abil.kSwim, 1) or (not map:InBounds(tx, ty)) then
                        pool:Despawn(id); despawned = true
                    end

                elseif k == EntKind.BOSS_SHOT then
                    if (pool.flags[id] & EFlag.BOSS_BARRIER) ~= 0 then
                        if pool.timer[id] > 2.4 then pool:Despawn(id); despawned = true end
                    else
                        if (pool.flags[id] & EFlag.BOSS_DEPTH) ~= 0 and pool.velY[id] < 78.0 then
                            pool.velY[id] = Util.Min(pool.velY[id] + 95.0 * dt, 78.0)
                        end
                        pool.posX[id] = pool.posX[id] + pool.velX[id] * dt
                        pool.posY[id] = pool.posY[id] + pool.velY[id] * dt
                        local tx = Util.FastFloor((pool.posX[id] + pool.w[id] * 0.5) / TILE_SIZE)
                        local ty = Util.FastFloor((pool.posY[id] + pool.h[id] * 0.5) / TILE_SIZE)
                        local hitWall = false
                        if (pool.flags[id] & EFlag.BOSS_WAVE) ~= 0 then
                            hitWall = (tx <= 0 or tx >= map.width - 1)
                        elseif (pool.flags[id] & EFlag.BOSS_DEPTH) ~= 0 then
                            hitWall = (tx <= 0 or tx >= map.width - 1 or ty >= map.height - 1)
                        else
                            hitWall = map:IsSolidFor(tx, ty, Abil.kSwim, 1)
                        end
                        if pool.timer[id] > 3.6 or hitWall or (not map:InBounds(tx, ty)) then
                            pool:Despawn(id); despawned = true
                        end
                    end

                elseif k == EntKind.FLOAT_RAFT then
                    local cx = Util.FastFloor((pool.posX[id] + pool.w[id] * 0.5) / TILE_SIZE)
                    local cy = Util.FastFloor((pool.posY[id] + 2.0) / TILE_SIZE)
                    local targetY = pool.homeY[id]
                    if map.floodActive then
                        local topY = cy
                        while topY > 1 and (map:GetBase(cx, topY - 1) == Tile.FLOOD_ZONE or map:IsSubmergedOneway(cx, topY - 1)) do
                            topY = topY - 1
                        end
                        targetY = topY * TILE_SIZE
                    end
                    local diff = targetY - pool.posY[id]
                    local speed = 56.0 * dt
                    if Util.Abs(diff) <= speed then
                        pool.posY[id] = targetY
                        pool.velY[id] = 0.0
                    else
                        local step = (diff > 0.0) and speed or -speed
                        pool.posY[id] = pool.posY[id] + step
                        pool.velY[id] = step / dt
                    end

                elseif k == EntKind.VEHICLE then
                    if (pool.flags[id] & EFlag.ACTIVE_MECH) ~= 0 then
                        -- 每帧消费载具激活标记，玩家离开后自动返航防卡关
                        pool.flags[id] = pool.flags[id] & (~EFlag.ACTIVE_MECH)
                        local spd = 92.0
                        local nextX = pool.posX[id] + spd * dt
                        local frontTx = Util.FastFloor((nextX + pool.w[id] + 2.0) / TILE_SIZE)
                        local midTy = Util.FastFloor((pool.posY[id] + 4.0) / TILE_SIZE)
                        local maxTravel = pool.homeX[id] + 24.0 * TILE_SIZE
                        if nextX <= maxTravel and (not map:IsSolidFor(frontTx, midTy, 0, 1)) then
                            pool.posX[id] = nextX
                            pool.velX[id] = spd
                        else
                            pool.velX[id] = 0.0
                        end
                    elseif pool.posX[id] > pool.homeX[id] + 0.5 then
                        local retSpd = 64.0
                        local nextX = pool.posX[id] - retSpd * dt
                        if nextX < pool.homeX[id] then nextX = pool.homeX[id] end
                        local backTx = Util.FastFloor((nextX - 2.0) / TILE_SIZE)
                        local midTy = Util.FastFloor((pool.posY[id] + 4.0) / TILE_SIZE)
                        if not map:IsSolidFor(backTx, midTy, 0, 1) then
                            pool.velX[id] = (nextX - pool.posX[id]) / dt
                            pool.posX[id] = nextX
                        else
                            pool.velX[id] = 0.0
                        end
                    else
                        pool.posX[id] = pool.homeX[id]
                        pool.velX[id] = 0.0
                    end

                elseif k == EntKind.CHASER then
                    if (pool.flags[id] & EFlag.ACTIVE_MECH) ~= 0 then
                        local spd = 116.0
                        local nextX = pool.posX[id] + spd * dt
                        local maxChaseX = pool.homeX[id] + 34.0 * TILE_SIZE
                        if nextX <= maxChaseX then
                            pool.posX[id] = nextX
                            pool.velX[id] = spd
                        else
                            pool.velX[id] = 0.0
                            pool.flags[id] = pool.flags[id] & (~EFlag.ACTIVE_MECH)
                        end
                    else
                        pool.velX[id] = 0.0
                    end
                end

                if not despawned then i = i + 1 end
            end
        end
        return hits
    end

    function Physics.IsStompContact(p, ex, ey, ew, eh, role, map)
        if (role.abil & Abil.kStomp) == 0 then return false end
        if (role.abil & Abil.kSwim) ~= 0 and p.inWater then
            local aboveTx = Util.FastFloor((p.x + p.w * 0.5) / TILE_SIZE)
            local aboveTy = Util.FastFloor((p.y - 4.0) / TILE_SIZE)
            if map:IsWater(aboveTx, aboveTy, role.abil) then return false end
        end
        if p.gravDir > 0 then
            return (p.vy > 0.0) and (p.prevY + p.h <= ey + PhysConst.STOMP_TOLERANCE + 3.0)
        else
            return (p.vy < 0.0) and (p.prevY >= ey + eh - PhysConst.STOMP_TOLERANCE - 3.0)
        end
    end

    function Physics.EvaluateRoleSwap(p, map, curRoleIdx, targetRoleIdx, swapCooldownSec)
        if targetRoleIdx < 0 or targetRoleIdx >= 3 or targetRoleIdx == curRoleIdx then
            return SwapDeny.SAME_ROLE
        end
        if swapCooldownSec > 0.0 then
            return SwapDeny.COOLDOWN
        end
        local dst = M.ROLES[targetRoleIdx]
        if p.gravDir < 0 and (dst.abil & Abil.kFlipGrav) == 0 then
            return SwapDeny.INVERTED_GRAV
        end
        local inWaterOrGrate = p.inWater
        if not inWaterOrGrate then
            local tx0 = Util.FastFloor(p.x / TILE_SIZE)
            local tx1 = Util.FastFloor((p.x + p.w - 0.01) / TILE_SIZE)
            local ty0 = Util.FastFloor(p.y / TILE_SIZE)
            local ty1 = Util.FastFloor((p.y + p.h - 0.01) / TILE_SIZE)
            for ty = ty0, ty1 do
                if inWaterOrGrate then break end
                for tx = tx0, tx1 do
                    local b = map:GetBase(tx, ty)
                    if b == Tile.WATER_GRATE or map:IsWater(tx, ty, Abil.kSwim) then
                        inWaterOrGrate = true
                        break
                    end
                end
            end
        end
        if inWaterOrGrate and (dst.abil & Abil.kSwim) == 0 then
            return SwapDeny.IN_WATER
        end
        if not p.onGround then
            return SwapDeny.MIDAIR
        end
        return SwapDeny.OK
    end

    M.Physics = Physics
end
