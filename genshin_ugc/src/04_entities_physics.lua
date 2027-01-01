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
    local INV_TILE  = 1.0 / TILE_SIZE
    local LOGIC_W   = M.CONFIG.LOGIC_W
    local LOGIC_H   = M.CONFIG.LOGIC_H
    local math_floor = math.floor
    local math_abs   = math.abs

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
            vehMaxX = {}, vehMapVer = {}, raftTargetY = {}, raftMapVer = {},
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
        self.vehMapVer[id]  = -1
        self.raftMapVer[id] = -1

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
        local cnt = self.count
        if cnt == 0 then return end
        local px, py, vx, vy, life, maxLife, color, size, grav =
            self.x, self.y, self.vx, self.vy, self.life, self.maxLife, self.color, self.size, self.grav
        local gStep = 550.0 * dt
        local i = 1
        while i <= cnt do
            local nl = life[i] - dt
            if nl <= 0.0 then
                if i < cnt then
                    px[i] = px[cnt]; py[i] = py[cnt]
                    vx[i] = vx[cnt]; vy[i] = vy[cnt]
                    life[i] = life[cnt]; maxLife[i] = maxLife[cnt]
                    color[i] = color[cnt]; size[i] = size[cnt]
                    grav[i] = grav[cnt]
                end
                cnt = cnt - 1
            else
                life[i] = nl
                if grav[i] ~= 0 then
                    vy[i] = vy[i] + gStep
                end
                px[i] = px[i] + vx[i] * dt
                py[i] = py[i] + vy[i] * dt
                i = i + 1
            end
        end
        self.count = cnt
    end

    M.ParticlePool = ParticlePool

    local Camera = {}
    Camera.__index = Camera

    function Camera.New()
        return setmetatable({
            x = 0.0, y = 0.0, prevX = 0.0, prevY = 0.0,
            deadX = 220.0, deadY = 114.0, deadW = 40.0, deadH = 42.0,
            viewW = LOGIC_W, viewH = LOGIC_H,
            showcaseBias = 0.0,
            gravBiasY = 0.0,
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

    function Camera:SnapTo(cx, cy, map, gravDir)
        local g = gravDir or 1
        self.gravBiasY = (g < 0) and -48.0 or 12.0
        self.x = cx - LOGIC_W * 0.5
        self.y = (cy + self.gravBiasY) - LOGIC_H * 0.5
        self:ClampToBounds(map)
        self.prevX = self.x
        self.prevY = self.y
        self.showcaseBias = 0.0
    end

    function Camera:Update(cx, cy, facing, inShowcase, map, dt, gravDir)
        self.prevX = self.x
        self.prevY = self.y
        local g = gravDir or 1
        -- 平滑朝向前瞻视野（净前瞻 16px / 展景 32px），冲刺/乘车/逃离追击者视野充裕且掉头无跳变
        local wantBias = inShowcase and (facing * 52.0) or (facing * 36.0)
        self.showcaseBias = self.showcaseBias + (wantBias - self.showcaseBias) * Util.Min(1.0, dt * 4.0)

        -- 重力感知纵向前瞻：反重力倒转瞬间立即抬镜显露天花板与顶刺，复原后平顺回落
        local wantBiasY = (g < 0) and -48.0 or 12.0
        local biasRateY = (g < 0) and 8.0 or 7.0
        self.gravBiasY = self.gravBiasY + (wantBiasY - self.gravBiasY) * Util.Min(1.0, dt * biasRateY)

        local focusX = cx + self.showcaseBias
        local focusY = cy + self.gravBiasY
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

        self.x = self.x + (desiredX - self.x) * Util.Min(1.0, dt * 13.0)
        self.y = self.y + (desiredY - self.y) * Util.Min(1.0, dt * ((g < 0) and 15.0 or 12.0))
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
        self.airFlipReady = true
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

        local adx = math_abs(dx)
        local ady = math_abs(dy)
        local maxAbs = (adx > ady) and adx or ady
        local subSteps = 1
        if maxAbs > 6.0 then
            subSteps = math_floor(maxAbs / 6.0) + 1
            if subSteps > 6 then subSteps = 6 end
        end
        local sdx = dx / subSteps
        local sdy = dy / subSteps
        local eps = 0.001

        for _ = 1, subSteps do
            rx = rx + sdx
            local y0 = math_floor((ry + eps) * INV_TILE)
            local y1 = math_floor((ry + h - eps) * INV_TILE)
            if sdx > 0.0 then
                local tx = math_floor((rx + w - eps) * INV_TILE)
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
                local tx = math_floor((rx + eps) * INV_TILE)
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
            local x0 = math_floor((rx + eps) * INV_TILE)
            local x1 = math_floor((rx + w - eps) * INV_TILE)

            if sdy > 0.0 then
                local ty = math_floor((ry + h - eps) * INV_TILE)
                local centerTx = math_floor((rx + w * 0.5) * INV_TILE)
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
                local ty = math_floor((ry + eps) * INV_TILE)
                local centerTx = math_floor((rx + w * 0.5) * INV_TILE)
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
                    local tyPrev = math_floor((prevTop - eps) * INV_TILE)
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
    local _stepHitPool = {}

    -- 追击者零 GC 网格 A* 寻路工作区（2x2 地块净空、128 步幅位运算索引、阻挡节点记忆戳、1-based 二叉最小堆）
    local _ca = {
        WIN_W = 128, WIN_H = 32, WIN_CELLS = 4096,
        MAX_EXPAND = 400, MAX_HEAP = 1604, MAX_PATH = 128,
        stamp = {}, gScore = {}, parent = {},
        heapN = {}, heapF = {}, revBuf = {},
        pathX = {}, pathY = {},
        gen = 4, lastEntId = -1, lastMapSig = -1,
        goalTx = -1, goalTy = -1, pathLen = 0, cursor = 1,
        foundExact = false, replanAge = 0.0,
        dx4 = { 1, -1, 0, 0 }, dy4 = { 0, 0, 1, -1 },
        -- 0=可通(空/D/d/门/牌/检查点), 1=永阻(墙/草/刺/水/暗流/水栅/开关), 2=动态判定(ONEWAY/BRICK/FLOOD/BUBBLE/GATE_PUZZLE)
        tileCls = {
            [0] = 0, [1] = 1, [2] = 1, [3] = 2, [4] = 2, [5] = 1, [6] = 1, [7] = 1,
            [8] = 1, [9] = 1, [10] = 1, [11] = 1, [12] = 1, [13] = 1, [14] = 1, [15] = 0,
            [16] = 0, [17] = 1, [18] = 1, [19] = 1, [20] = 1, [21] = 1, [22] = 1, [23] = 1,
            [24] = 1, [25] = 1, [26] = 1, [27] = 0, [28] = 2, [29] = 2, [30] = 0, [31] = 0,
            [32] = 0, [33] = 1, [34] = 2, [35] = 1, [36] = 0, [37] = 0,
        },
    }
    for k = 1, _ca.WIN_CELLS do _ca.stamp[k] = 0 end

    function _ca.NodeWalkable(map, tx, ty)
        local w = map.width
        if tx < 0 or tx + 1 >= w or ty < 0 or ty + 1 >= map.height then return false end
        local base = map.baseTiles
        local clsTbl = _ca.tileCls
        for oy = 0, 1 do
            local cy = ty + oy
            local rowOff = cy * w + 1
            for ox = 0, 1 do
                local cx = tx + ox
                local cls = clsTbl[base[rowOff + cx] or 0]
                if cls == 1 then return false end
                if cls == 2 then
                    if map:IsWater(cx, cy, Abil.kSwim) then return false end
                    if map:IsSolidFor(cx, cy, 0, 1) then return false end
                end
            end
        end
        return true
    end

    function _ca.SnapNode(map, rawTx, rawTy, refCx, refCy, maxRad)
        if _ca.NodeWalkable(map, rawTx, rawTy) then return true, rawTx, rawTy end
        for r = 1, maxRad do
            local found, bestD2, bestX, bestY = false, 1e30, rawTx, rawTy
            for oy = -r, r do
                for ox = -r, r do
                    if ox == -r or ox == r or oy == -r or oy == r then
                        local nx, ny = rawTx + ox, rawTy + oy
                        if _ca.NodeWalkable(map, nx, ny) then
                            local ddx = (nx + 1) * TILE_SIZE - refCx
                            local ddy = (ny + 1) * TILE_SIZE - refCy
                            local d2 = ddx * ddx + ddy * ddy
                            if d2 < bestD2 then
                                bestD2 = d2; bestX = nx; bestY = ny; found = true
                            end
                        end
                    end
                end
            end
            if found then return true, bestX, bestY end
        end
        return false, rawTx, rawTy
    end

    function _ca.InGoalSanctuary(map, cx, cy)
        local goals = map.goals
        if goals and #goals > 0 then
            for i = 1, #goals, 2 do
                local gdx = cx - goals[i]
                local gdy = cy - goals[i + 1]
                if gdx * gdx + gdy * gdy <= 3136.0 then return true end
            end
            return false
        end
        local gCx = math_floor(cx * INV_TILE)
        local gCy = math_floor(cy * INV_TILE)
        local x0 = (gCx - 4 > 0) and (gCx - 4) or 0
        local x1 = (gCx + 4 < map.width - 1) and (gCx + 4) or (map.width - 1)
        local y0 = (gCy - 4 > 0) and (gCy - 4) or 0
        local y1 = (gCy + 4 < map.height - 1) and (gCy + 4) or (map.height - 1)
        for gy = y0, y1 do
            for gx = x0, x1 do
                local gt = map:GetBase(gx, gy)
                if gt == Tile.GOAL or gt == Tile.SECRET_GOAL then
                    local gdx = cx - (gx * TILE_SIZE + 8.0)
                    local gdy = cy - (gy * TILE_SIZE + 8.0)
                    if gdx * gdx + gdy * gdy <= 3136.0 then return true end
                end
            end
        end
        return false
    end

    function _ca.Solve(map, startTx, startTy, goalTx, goalTy)
        local ca = _ca
        ca.pathLen = 0
        ca.cursor = 1
        ca.foundExact = false

        local winW = (map.width < ca.WIN_W) and map.width or ca.WIN_W
        local winH = (map.height < ca.WIN_H) and map.height or ca.WIN_H
        if winW < 2 or winH < 2 then return end

        local maxWinX0 = map.width - winW; if maxWinX0 < 0 then maxWinX0 = 0 end
        local maxWinY0 = map.height - winH; if maxWinY0 < 0 then maxWinY0 = 0 end
        local winX0 = startTx - (winW >> 1)
        if winX0 < 0 then winX0 = 0 elseif winX0 > maxWinX0 then winX0 = maxWinX0 end
        local winY0 = startTy - (winH >> 1)
        if winY0 < 0 then winY0 = 0 elseif winY0 > maxWinY0 then winY0 = maxWinY0 end
        local maxNodeX = winX0 + winW - 2
        local maxNodeY = winY0 + winH - 2

        if startTx < winX0 or startTx > maxNodeX or startTy < winY0 or startTy > maxNodeY then return end
        if goalTx < winX0 then goalTx = winX0 elseif goalTx > maxNodeX then goalTx = maxNodeX end
        if goalTy < winY0 then goalTy = winY0 elseif goalTy > maxNodeY then goalTy = maxNodeY end

        ca.gen = ca.gen + 4
        if ca.gen >= 65528 then
            local st = ca.stamp
            for k = 1, ca.WIN_CELLS do st[k] = 0 end
            ca.gen = 4
        end
        local blockedGen = ca.gen
        local openGen    = ca.gen + 1
        local closedGen  = ca.gen + 2

        local stamp, gScore, parent = ca.stamp, ca.gScore, ca.parent
        local heapN, heapF = ca.heapN, ca.heapF
        local dx4, dy4 = ca.dx4, ca.dy4
        local walkable = ca.NodeWalkable

        local sIdx = (((startTy - winY0) << 7) | (startTx - winX0)) + 1
        local sH = (math_abs(startTx - goalTx) + math_abs(startTy - goalTy)) * 10
        stamp[sIdx] = openGen
        gScore[sIdx] = 0
        parent[sIdx] = 0

        local heapSize = 1
        heapN[1] = sIdx
        heapF[1] = sH

        local bestNode, bestH, bestG = sIdx, sH, 0
        local expanded = 0
        local maxExp, maxHeap = ca.MAX_EXPAND, ca.MAX_HEAP

        while heapSize > 0 and expanded < maxExp do
            local curIdx = heapN[1]
            local lastN = heapN[heapSize]
            local lastF = heapF[heapSize]
            heapSize = heapSize - 1
            if heapSize > 0 then
                local pos = 1
                while true do
                    local l = pos << 1
                    if l > heapSize then break end
                    local r = l + 1
                    local best = (r <= heapSize and heapF[r] < heapF[l]) and r or l
                    if lastF <= heapF[best] then break end
                    heapN[pos] = heapN[best]
                    heapF[pos] = heapF[best]
                    pos = best
                end
                heapN[pos] = lastN
                heapF[pos] = lastF
            end

            if stamp[curIdx] ~= closedGen then
                stamp[curIdx] = closedGen
                expanded = expanded + 1

                local idx0 = curIdx - 1
                local cx = winX0 + (idx0 & 127)
                local cy = winY0 + (idx0 >> 7)
                local ch = (math_abs(cx - goalTx) + math_abs(cy - goalTy)) * 10
                local cg = gScore[curIdx]
                if ch < bestH or (ch == bestH and cg < bestG) then
                    bestNode = curIdx; bestH = ch; bestG = cg
                end
                if cx == goalTx and cy == goalTy then
                    ca.foundExact = true
                    bestNode = curIdx
                    break
                end

                local pIdx = parent[curIdx]
                local inDx, inDy = 0, 0
                if pIdx ~= 0 then
                    local p0 = pIdx - 1
                    inDx = cx - (winX0 + (p0 & 127))
                    inDy = cy - (winY0 + (p0 >> 7))
                end

                for dir = 1, 4 do
                    local ddx, ddy = dx4[dir], dy4[dir]
                    local nx, ny = cx + ddx, cy + ddy
                    if nx >= winX0 and nx <= maxNodeX and ny >= winY0 and ny <= maxNodeY then
                        local nIdx = (((ny - winY0) << 7) | (nx - winX0)) + 1
                        local nSt = stamp[nIdx]
                        if nSt ~= closedGen and nSt ~= blockedGen then
                            if nSt ~= openGen and not walkable(map, nx, ny) then
                                stamp[nIdx] = blockedGen
                            else
                                local turnPen = (pIdx ~= 0 and (ddx ~= inDx or ddy ~= inDy)) and 1 or 0
                                local tentG = cg + 10 + turnPen
                                if nSt ~= openGen or tentG < gScore[nIdx] then
                                    stamp[nIdx] = openGen
                                    gScore[nIdx] = tentG
                                    parent[nIdx] = curIdx
                                    if heapSize + 1 < maxHeap then
                                        local fVal = tentG + (math_abs(nx - goalTx) + math_abs(ny - goalTy)) * 10
                                        heapSize = heapSize + 1
                                        local pos = heapSize
                                        while pos > 1 do
                                            local par = pos >> 1
                                            if heapF[par] <= fVal then break end
                                            heapN[pos] = heapN[par]
                                            heapF[pos] = heapF[par]
                                            pos = par
                                        end
                                        heapN[pos] = nIdx
                                        heapF[pos] = fVal
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        local revBuf, pathX, pathY = ca.revBuf, ca.pathX, ca.pathY
        local revLen, walk = 0, bestNode
        while walk ~= 0 and revLen <= maxExp do
            revLen = revLen + 1
            revBuf[revLen] = walk
            if walk == sIdx then break end
            walk = parent[walk]
        end
        local keep = (revLen < ca.MAX_PATH) and revLen or ca.MAX_PATH
        for k = 1, keep do
            local idx0 = revBuf[revLen - k + 1] - 1
            pathX[k] = winX0 + (idx0 & 127)
            pathY[k] = winY0 + (idx0 >> 7)
        end
        ca.pathLen = keep
        ca.cursor = 1
    end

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
        local centerTx = math_floor(cx * INV_TILE)
        local centerTy = math_floor(cy * INV_TILE)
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
            local x0 = math_floor((p.x + 1.0) * INV_TILE)
            local x1 = math_floor((p.x + p.w - 1.0) * INV_TILE)
            local footTy = (p.gravDir > 0)
                and math_floor((p.y + p.h + 1.0) * INV_TILE)
                or math_floor((p.y - 1.0) * INV_TILE)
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

        if p.onGround or p.inWater or p.onFlipPad then
            p.airFlipReady = true
        end

        if (role.abil & Abil.kFlipGrav) ~= 0 and not p.inWater and p.flipCooldown <= 0.0 and p.airFlipReady and input:IsPressed(ACT.FLIP) then
            p.gravDir = -p.gravDir
            p.vy = p.gravDir * 110.0
            p.onGround = false
            p.airFlipReady = false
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
            local bx0 = math_floor(p.x * INV_TILE)
            local bx1 = math_floor((p.x + p.w) * INV_TILE)
            local by0 = math_floor(p.y * INV_TILE)
            local by1 = math_floor((p.y + p.h) * INV_TILE)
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
            local minX = ((p.prevX < p.x) and p.prevX or p.x) + 1.0
            local maxX = ((p.prevX > p.x) and p.prevX or p.x) + p.w - 1.0
            local minY = ((p.prevY < p.y) and p.prevY or p.y) - 0.5
            local maxY = ((p.prevY > p.y) and p.prevY or p.y) + p.h + 0.5
            local sx0 = math_floor(minX * INV_TILE)
            local sx1 = math_floor(maxX * INV_TILE)
            local sy0 = math_floor(minY * INV_TILE)
            local sy1 = math_floor(maxY * INV_TILE)
            local w = map.width
            local h = map.height
            local baseTiles = map.baseTiles
            for ty = sy0, sy1 do
                if ev.hitLethalSpike then break end
                if ty >= 0 and ty < h then
                    local rowOff = ty * w + 1
                    for tx = sx0, sx1 do
                        if tx >= 0 and tx < w then
                            local bt = baseTiles[rowOff + tx]
                            if (bt == 13 or bt == 14) and map:IsLethalSpikeSweep(tx, ty, p.prevX, p.prevY, p.x, p.y, p.w, p.h) then
                                ev.hitLethalSpike = true
                                break
                            end
                        end
                    end
                end
            end
        end

        if p.onGround or p.inWater then
            p.airFlipReady = true
        end

        if p.y > map.height * TILE_SIZE + 24.0 or p.y < -48.0 then
            ev.fellOutOfWorld = true
        end

        local absVx = math_abs(p.vx)
        if p.inWater then
            local bEx = p.waterBoosting and 4 or 0
            p.walkPhase = (p.walkPhase + 4 + bEx) & 0xFFFF
            p.tailPhase = (p.tailPhase + 3 + bEx + math_floor(absVx * 0.04)) & 0xFFFF
        elseif p.onGround and absVx > 8.0 then
            local step = 2 + math_floor(absVx * 0.045)
            p.walkPhase = (p.walkPhase + step) & 0xFFFF
            p.tailPhase = (p.tailPhase + 2 + math_floor(absVx * 0.032)) & 0xFFFF
        elseif not p.onGround then
            p.tailPhase = (p.tailPhase + 3) & 0xFFFF
        else
            p.walkPhase = 0
            p.tailPhase = (p.tailPhase + 2) & 0xFFFF
        end
        if p.tailExcite > 0 then p.tailPhase = (p.tailPhase + 3) & 0xFFFF end

        return ev
    end

    function Physics.StepEntities(pool, map, dt, target)
        local hits = _stepHits
        local hitCount = 0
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
                        local ptx = math_floor(probeX * INV_TILE)
                        local pty = math_floor((pool.posY[id] + pool.h[id] + 2.0) * INV_TILE)
                        local bodyTy = math_floor((pool.posY[id] + 4.0) * INV_TILE)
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
                    local ph = math_floor(pool.timer[id] * 24.0)
                    pool.posY[id] = pool.homeY[id] + Util.FastSin64(ph) * (14.0 / 127.0)
                    pool.posX[id] = pool.homeX[id] + Util.FastCos64(ph >> 1) * (10.0 / 127.0)

                elseif k == EntKind.SWIMMER then
                    local stx = math_floor((pool.posX[id] + pool.w[id] * 0.5) * INV_TILE)
                    local sty = math_floor((pool.posY[id] + pool.h[id] * 0.5) * INV_TILE)
                    if map:IsDrainedFloodTile(stx, sty) then
                        pool.prevX[id] = pool.posX[id]
                        pool.prevY[id] = pool.posY[id]
                    else
                        local nextX = pool.posX[id] + pool.velX[id] * dt
                        local probeX = (pool.velX[id] > 0.0) and (nextX + pool.w[id] + 2.0) or (nextX - 2.0)
                        local ptx = math_floor(probeX * INV_TILE)
                        local pty = math_floor((pool.posY[id] + pool.h[id] * 0.5) * INV_TILE)
                        if map:IsSolidFor(ptx, pty, Abil.kSwim, 1) or (not map:IsWater(ptx, pty, Abil.kSwim)) or math_abs(nextX - pool.homeX[id]) > 48.0 then
                            pool.velX[id] = -pool.velX[id]
                        else
                            pool.posX[id] = nextX
                        end
                        local ph = math_floor(pool.timer[id] * 28.0)
                        pool.posY[id] = pool.homeY[id] + Util.FastSin64(ph) * (4.0 / 127.0)
                        if pool.velX[id] < 0.0 then pool.flags[id] = pool.flags[id] | EFlag.FACING_L
                        else pool.flags[id] = pool.flags[id] & (~EFlag.FACING_L) end
                    end

                elseif k == EntKind.PLAYER_SHOT then
                    pool.posX[id] = pool.posX[id] + pool.velX[id] * dt
                    pool.posY[id] = pool.posY[id] + pool.velY[id] * dt
                    local tx = math_floor((pool.posX[id] + pool.w[id] * 0.5) * INV_TILE)
                    local ty = math_floor((pool.posY[id] + pool.h[id] * 0.5) * INV_TILE)
                    local bt = map:GetBase(tx, ty)
                    if ((kTileProps[bt] or 0) & TProp.SHOOTABLE) ~= 0 then
                        hitCount = hitCount + 1
                        local rec = _stepHitPool[hitCount]
                        if not rec then rec = { tx = tx, ty = ty }; _stepHitPool[hitCount] = rec
                        else rec.tx = tx; rec.ty = ty end
                        hits[hitCount] = rec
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
                        local tx = math_floor((pool.posX[id] + pool.w[id] * 0.5) * INV_TILE)
                        local ty = math_floor((pool.posY[id] + pool.h[id] * 0.5) * INV_TILE)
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
                    local targetY = pool.homeY[id]
                    if map.floodActive then
                        local tVer = map.terrainVersion or map.visualVersion or 0
                        local cy = math_floor((pool.posY[id] + 2.0) * INV_TILE)
                        local rKey = tVer * 64 + cy
                        if pool.raftMapVer[id] ~= rKey then
                            local cx = math_floor((pool.posX[id] + pool.w[id] * 0.5) * INV_TILE)
                            local topY = cy
                            while topY > 1 and (map:GetBase(cx, topY - 1) == Tile.FLOOD_ZONE or map:IsSubmergedOneway(cx, topY - 1)) do
                                topY = topY - 1
                            end
                            pool.raftTargetY[id] = topY * TILE_SIZE
                            pool.raftMapVer[id] = rKey
                        end
                        targetY = pool.raftTargetY[id]
                    end
                    local diff = targetY - pool.posY[id]
                    local speed = 56.0 * dt
                    if math_abs(diff) <= speed then
                        pool.posY[id] = targetY
                        pool.velY[id] = 0.0
                    else
                        local step = (diff > 0.0) and speed or -speed
                        pool.posY[id] = pool.posY[id] + step
                        pool.velY[id] = step / dt
                    end

                elseif k == EntKind.VEHICLE then
                    local midTy = math_floor((pool.posY[id] + 4.0) * INV_TILE)
                    if (pool.flags[id] & EFlag.ACTIVE_MECH) ~= 0 then
                        -- 每帧消费载具激活标记，玩家离开后自动返航防卡关
                        pool.flags[id] = pool.flags[id] & (~EFlag.ACTIVE_MECH)
                        local tVer = map.terrainVersion or 0
                        if pool.vehMapVer[id] ~= tVer then
                            -- 按脚下峡谷对岸首个可行走地面确定真实终点停靠位，缓存在地形版本号下避免每帧扫描
                            local homeTx  = math_floor(pool.homeX[id] * INV_TILE)
                            local floorTy = math_floor((pool.homeY[id] + pool.h[id] + 2.0) * INV_TILE)
                            local limitTx = Util.Min(map.width - 2, homeTx + 24)
                            local mx = pool.homeX[id] + 24.0 * TILE_SIZE
                            local seenGap = false
                            for tx = homeTx, limitTx do
                                local ft = map:GetBase(tx, floorTy)
                                if ft == Tile.GRASS or ft == Tile.SOLID or ft == Tile.BRICK
                                    or ft == Tile.QBLOCK or ft == Tile.FLIP_FLOOR or ft == Tile.DELAY_PAD then
                                    if seenGap then mx = tx * TILE_SIZE; break end
                                else
                                    seenGap = true
                                end
                            end
                            pool.vehMaxX[id] = mx
                            pool.vehMapVer[id] = tVer
                        end
                        local maxTravel = pool.vehMaxX[id]
                        if pool.posX[id] < maxTravel - 0.01 then
                            local spd = 92.0
                            local nextX = Util.Min(maxTravel, pool.posX[id] + spd * dt)
                            local tx0 = math_floor((nextX + 2.0) * INV_TILE)
                            local tx1 = math_floor((nextX + pool.w[id] + 2.0) * INV_TILE)
                            local blocked = false
                            for tx = tx0, tx1 do
                                if map:IsSolidFor(tx, midTy, 0, 1) then blocked = true; break end
                            end
                            if not blocked then
                                pool.velX[id] = (nextX - pool.posX[id]) / dt
                                pool.posX[id] = nextX
                            else
                                pool.velX[id] = 0.0
                            end
                        else
                            pool.posX[id] = maxTravel
                            pool.velX[id] = 0.0
                        end
                    elseif pool.posX[id] > pool.homeX[id] + 0.5 then
                        local retSpd = 64.0
                        local nextX = pool.posX[id] - retSpd * dt
                        if nextX < pool.homeX[id] then nextX = pool.homeX[id] end
                        local backTx = math_floor(nextX * INV_TILE)
                        local bt = map:GetBase(backTx, midTy)
                        local isDynGate = (bt == Tile.GATE or bt == Tile.GATE_B or bt == Tile.GATE_PUZZLE)
                        if isDynGate or (not map:IsSolidFor(backTx, midTy, 0, 1)) then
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
                        -- 0.45 秒原地蓄力咆哮前摇
                        if pool.timer[id] < 0.45 then
                            pool.velX[id] = 0.0
                            pool.velY[id] = 0.0
                        else
                            local chW, chH = pool.w[id], pool.h[id]
                            local cx0 = pool.posX[id] + chW * 0.5
                            local cy0 = pool.posY[id] + chH * 0.5
                            local hasTarget = (target ~= nil and target.alive == true)
                            local minChaseX = Util.Max(16.0, pool.homeX[id] - 24.0 * TILE_SIZE)
                            local maxChaseX = Util.Min(
                                map.width * TILE_SIZE - chW - 16.0,
                                pool.homeX[id] + (hasTarget and 80.0 or 54.0) * TILE_SIZE
                            )

                            -- 实时 2D 速度预判拦截 + 零 GC 网格 A* 全局寻路（112~124 px/s，快于步行慢于冲刺）
                            local chaseSpd = 112.0
                            local steerDx = 100.0
                            local steerDy = (pool.homeY[id] + chH * 0.5) - cy0
                            local useAStar = false

                            if hasTarget then
                                local leadX = target.x + target.w * 0.5 + Util.Clamp((target.vx or 0.0) * 0.18, -32.0, 32.0)
                                local leadY = target.y + target.h * 0.5 + Util.Clamp((target.vy or 0.0) * 0.08, -16.0, 16.0)
                                local rawDx = leadX - cx0
                                local rawDy = leadY - cy0
                                local dist = math_abs(rawDx) + math_abs(rawDy) * 0.6
                                chaseSpd = 112.0 + Util.Clamp((dist - 140.0) * 0.12, 0.0, 12.0)
                                steerDx = rawDx
                                steerDy = rawDy

                                local ca = _ca
                                local okS, startTx, startTy = ca.SnapNode(map, math_floor((cx0 - 8.0) * INV_TILE), math_floor((cy0 - 8.0) * INV_TILE), cx0, cy0, 2)
                                local okG, goalTx, goalTy = ca.SnapNode(map, math_floor((leadX - 8.0) * INV_TILE), math_floor((leadY - 8.0) * INV_TILE), leadX, leadY, 3)

                                if okS and okG then
                                    ca.replanAge = ca.replanAge + dt
                                    local nameB = (map.name and #map.name > 0) and string.byte(map.name, 1) or 0
                                    local mapSig = (map.visualVersion or 0)
                                        ~ ((map.width or 0) << 16)
                                        ~ ((map.height or 0) << 24)
                                        ~ (map.puzzleSolved and 0x101 or 0)
                                        ~ (map.toggleChannelB and 0x202 or 0)
                                        ~ (map.floodActive and 0x404 or 0)
                                        ~ (map.delayCompleted and 0x808 or 0)
                                        ~ (nameB << 8)

                                    local onCached = false
                                    if ca.lastEntId == id and ca.lastMapSig == mapSig and ca.pathLen >= 2 and ca.cursor <= ca.pathLen then
                                        if math_abs(startTx - ca.pathX[ca.cursor]) <= 2 and math_abs(startTy - ca.pathY[ca.cursor]) <= 2 then
                                            onCached = true
                                        elseif ca.cursor > 1 and math_abs(startTx - ca.pathX[ca.cursor - 1]) <= 1 and math_abs(startTy - ca.pathY[ca.cursor - 1]) <= 1 then
                                            onCached = true
                                        end
                                    end

                                    local goalChanged = (goalTx ~= ca.goalTx or goalTy ~= ca.goalTy)
                                    local bigGoalJump = (math_abs(goalTx - ca.goalTx) > 2 or math_abs(goalTy - ca.goalTy) > 2)
                                    if (not onCached) or bigGoalJump or (goalChanged and ca.replanAge >= 0.12) or (ca.replanAge >= 0.25) then
                                        ca.Solve(map, startTx, startTy, goalTx, goalTy)
                                        ca.lastEntId = id
                                        ca.lastMapSig = mapSig
                                        ca.goalTx = goalTx
                                        ca.goalTy = goalTy
                                        ca.replanAge = 0.0
                                    end

                                    while ca.cursor < ca.pathLen do
                                        local wx = (ca.pathX[ca.cursor] + 1) * TILE_SIZE
                                        local wy = (ca.pathY[ca.cursor] + 1) * TILE_SIZE
                                        if math_abs(wx - cx0) <= 9.0 and math_abs(wy - cy0) <= 9.0 then
                                            ca.cursor = ca.cursor + 1
                                        else
                                            break
                                        end
                                    end

                                    if ca.pathLen > 0 and ca.cursor <= ca.pathLen then
                                        useAStar = true
                                        if ca.cursor == ca.pathLen and ca.foundExact and dist < 44.0 then
                                            steerDx = rawDx
                                            steerDy = rawDy
                                        else
                                            local look = ca.cursor
                                            if look < ca.pathLen then
                                                local segDx = ca.pathX[look + 1] - ca.pathX[look]
                                                local segDy = ca.pathY[look + 1] - ca.pathY[look]
                                                local baseWx = (ca.pathX[look] + 1) * TILE_SIZE
                                                local baseWy = (ca.pathY[look] + 1) * TILE_SIZE
                                                local aligned = (segDy == 0 and math_abs(cy0 - baseWy) <= 8.0)
                                                    or (segDx == 0 and math_abs(cx0 - baseWx) <= 8.0)
                                                while aligned and look < ca.pathLen and (look - ca.cursor) < 4 do
                                                    if (ca.pathX[look + 1] - ca.pathX[look] == segDx)
                                                        and (ca.pathY[look + 1] - ca.pathY[look] == segDy) then
                                                        look = look + 1
                                                    else
                                                        break
                                                    end
                                                end
                                            end
                                            steerDx = (ca.pathX[look] + 1) * TILE_SIZE - cx0
                                            steerDy = (ca.pathY[look] + 1) * TILE_SIZE - cy0
                                        end
                                    end
                                end
                            end

                            if steerDx < -4.0 then pool.flags[id] = pool.flags[id] | EFlag.FACING_L
                            elseif steerDx > 4.0 then pool.flags[id] = pool.flags[id] & (~EFlag.FACING_L) end

                            local desiredVx = 0.0
                            if not hasTarget then
                                desiredVx = chaseSpd
                            elseif math_abs(steerDx) > 2.0 then
                                if math_abs(steerDx) >= math_abs(steerDy) * 0.55 then
                                    desiredVx = (steerDx > 0.0) and chaseSpd or -chaseSpd
                                else
                                    desiredVx = Util.Clamp(steerDx * 9.0, -chaseSpd, chaseSpd)
                                end
                            end
                            local maxDeltaVx = 560.0 * dt
                            if pool.velX[id] < desiredVx then pool.velX[id] = Util.Min(desiredVx, pool.velX[id] + maxDeltaVx)
                            elseif pool.velX[id] > desiredVx then pool.velX[id] = Util.Max(desiredVx, pool.velX[id] - maxDeltaVx) end

                            local candX = pool.posX[id] + pool.velX[id] * dt
                            local candCx = candX + chW * 0.5
                            local candCy = pool.posY[id] + chH * 0.5

                            -- 终点 3.5 格安全区硬保护：杜绝通关处或通关后误杀
                            if _ca.InGoalSanctuary(map, candCx, candCy) then
                                pool.velX[id] = 0.0
                                pool.velY[id] = 0.0
                                pool.flags[id] = pool.flags[id] & (~EFlag.ACTIVE_MECH)
                            else
                                local climbingStep = false
                                local deactivateNow = false
                                if pool.velX[id] ~= 0.0 then
                                    local moveSign = (pool.velX[id] > 0.0) and 1 or -1
                                    local outBounds = (moveSign > 0 and candX > maxChaseX) or (moveSign < 0 and candX < minChaseX)
                                    local frontTx = (moveSign > 0)
                                        and math_floor((candX + chW + 0.5) * INV_TILE)
                                        or math_floor((candX - 0.5) * INV_TILE)
                                    local topTy  = math_floor((pool.posY[id] + 2.0) * INV_TILE)
                                    local botTy  = math_floor((pool.posY[id] + chH - 2.0) * INV_TILE)
                                    local moatTy = math_floor((pool.homeY[id] + chH + 2.0) * INV_TILE)
                                    local waterAhead = false
                                    for ty = topTy, botTy do
                                        if map:IsWater(frontTx, ty, Abil.kSwim) then waterAhead = true; break end
                                    end
                                    if (not hasTarget) and pool.posY[id] >= pool.homeY[id] - 24.0 and map:IsWater(frontTx, moatTy, Abil.kSwim) then
                                        waterAhead = true
                                    end

                                    if outBounds then
                                        candX = Util.Clamp(candX, minChaseX, maxChaseX)
                                        pool.velX[id] = 0.0
                                        if (not hasTarget) and moveSign > 0 then deactivateNow = true end
                                    elseif waterAhead then
                                        pool.velX[id] = 0.0
                                        if not hasTarget then deactivateNow = true end
                                    else
                                        local hitGate = false
                                        local hasFrontSolid = false
                                        local highestSolidTy = botTy
                                        for ty = topTy, botTy do
                                            if map:IsSolidFor(frontTx, ty, 0, 1) then
                                                local ft = map:GetBase(frontTx, ty)
                                                if ft == Tile.GATE or ft == Tile.GATE_B or ft == Tile.GATE_PUZZLE or ft == Tile.BOUNDARY then
                                                    hitGate = true
                                                    break
                                                end
                                                if not hasFrontSolid then
                                                    hasFrontSolid = true
                                                    highestSolidTy = ty
                                                end
                                            end
                                        end

                                        if hitGate then
                                            pool.posX[id] = (moveSign > 0) and (frontTx * TILE_SIZE - chW) or ((frontTx + 1) * TILE_SIZE)
                                            pool.velX[id] = 0.0
                                            deactivateNow = true
                                        elseif hasFrontSolid then
                                            if not hasTarget then
                                                local curLx = math_floor((pool.posX[id] + 2.0) * INV_TILE)
                                                local curRx = math_floor((pool.posX[id] + chW - 2.0) * INV_TILE)
                                                local cTy = math_floor((pool.posY[id] - 2.0) * INV_TILE)
                                                local ceilBlk = map:IsSolidFor(curLx, cTy, 0, 1) or map:IsSolidFor(curRx, cTy, 0, 1)
                                                local topObs = highestSolidTy
                                                for _ = 1, 3 do
                                                    if topObs > 1 and map:IsSolidFor(frontTx, topObs - 1, 0, 1) then
                                                        topObs = topObs - 1
                                                    else
                                                        break
                                                    end
                                                end
                                                local hasClearAbove = (not map:IsSolidFor(frontTx, topObs - 1, 0, 1))
                                                    and (not map:IsSolidFor(frontTx, topObs - 2, 0, 1))
                                                if hasClearAbove and (not ceilBlk) then
                                                    climbingStep = true
                                                    pool.velX[id] = 0.0
                                                    pool.velY[id] = -215.0
                                                else
                                                    pool.velX[id] = 0.0
                                                    deactivateNow = true
                                                end
                                            else
                                                pool.posX[id] = (moveSign > 0) and (frontTx * TILE_SIZE - chW) or ((frontTx + 1) * TILE_SIZE)
                                                pool.velX[id] = 0.0
                                            end
                                        else
                                            pool.posX[id] = candX
                                        end
                                    end
                                end

                                if deactivateNow then
                                    pool.velX[id] = 0.0
                                    pool.velY[id] = 0.0
                                    pool.flags[id] = pool.flags[id] & (~EFlag.ACTIVE_MECH)
                                else
                                    if not climbingStep then
                                        if useAStar or hasTarget then
                                            if math_abs(steerDy) <= 2.0 then
                                                pool.velY[id] = 0.0
                                            elseif math_abs(steerDy) >= math_abs(steerDx) * 0.55 then
                                                pool.velY[id] = (steerDy < 0.0) and -175.0 or 190.0
                                            else
                                                pool.velY[id] = Util.Clamp(steerDy * 9.0, -145.0, 165.0)
                                            end
                                        elseif pool.posY[id] < pool.homeY[id] then
                                            pool.velY[id] = 165.0
                                        else
                                            pool.velY[id] = 0.0
                                        end
                                    end

                                    if pool.velY[id] ~= 0.0 then
                                        local candY = pool.posY[id] + pool.velY[id] * dt
                                        local lx = math_floor((pool.posX[id] + 2.0) * INV_TILE)
                                        local rx = math_floor((pool.posX[id] + chW - 2.0) * INV_TILE)
                                        if pool.velY[id] < 0.0 then
                                            local tyTop = math_floor(candY * INV_TILE)
                                            if map:IsSolidFor(lx, tyTop, 0, 1) or map:IsSolidFor(rx, tyTop, 0, 1)
                                                or map:IsWater(lx, tyTop, Abil.kSwim) or map:IsWater(rx, tyTop, Abil.kSwim) then
                                                candY = (tyTop + 1) * TILE_SIZE
                                                pool.velY[id] = 0.0
                                            end
                                        else
                                            local tyBot = math_floor((candY + chH - 0.5) * INV_TILE)
                                            if map:IsSolidFor(lx, tyBot, 0, 1) or map:IsSolidFor(rx, tyBot, 0, 1)
                                                or map:IsWater(lx, tyBot, Abil.kSwim) or map:IsWater(rx, tyBot, Abil.kSwim) then
                                                candY = tyBot * TILE_SIZE - chH
                                                pool.velY[id] = 0.0
                                            elseif (not hasTarget) and pool.posY[id] <= pool.homeY[id] and candY > pool.homeY[id] then
                                                candY = pool.homeY[id]
                                                pool.velY[id] = 0.0
                                            end
                                        end
                                        if _ca.InGoalSanctuary(map, pool.posX[id] + chW * 0.5, candY + chH * 0.5) then
                                            pool.velX[id] = 0.0
                                            pool.velY[id] = 0.0
                                            pool.flags[id] = pool.flags[id] & (~EFlag.ACTIVE_MECH)
                                        else
                                            pool.posY[id] = candY
                                        end
                                    end
                                end
                            end
                        end
                    else
                        pool.velX[id] = 0.0
                        pool.velY[id] = 0.0
                    end
                end

                if not despawned then i = i + 1 end
            end
        end
        for k = #hits, hitCount + 1, -1 do hits[k] = nil end
        return hits
    end

    function Physics.IsStompContact(p, ex, ey, ew, eh, role, map)
        if (role.abil & Abil.kStomp) == 0 then return false end
        if (role.abil & Abil.kSwim) ~= 0 and p.inWater then
            local aboveTx = math_floor((p.x + p.w * 0.5) * INV_TILE)
            local aboveTy = math_floor((p.y - 4.0) * INV_TILE)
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
            local tx0 = math_floor(p.x * INV_TILE)
            local tx1 = math_floor((p.x + p.w - 0.01) * INV_TILE)
            local ty0 = math_floor(p.y * INV_TILE)
            local ty1 = math_floor((p.y + p.h - 0.01) * INV_TILE)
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
