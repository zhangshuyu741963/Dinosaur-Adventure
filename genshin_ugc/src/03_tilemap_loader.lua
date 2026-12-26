-- TileId、TileMap、谜题求解与关卡解析器
do
    local Util = M.Util
    local Abil = M.Abil
    local TILE_SIZE = M.CONFIG.TILE_SIZE

    local Tile = {
        EMPTY         = 0,  -- '.'
        SOLID         = 1,  -- '#'
        GRASS         = 2,  -- 'G'
        ONEWAY        = 3,  -- '-'
        BRICK         = 4,  -- 'B'
        QBLOCK        = 5,  -- '?'
        WATER         = 6,  -- '~'
        CURRENT_R     = 7,  -- '>'
        CURRENT_L     = 8,  -- '<'
        CURRENT_U     = 9,  -- '^'
        WATER_GRATE   = 10, -- '='
        FLIP_FLOOR    = 11, -- 'F'
        FLIP_CEIL     = 12, -- 'U'
        SPIKE_UP      = 13, -- 'A'
        SPIKE_DOWN    = 14, -- 'V'
        GATE          = 15, -- 'D'
        GATE_B        = 16, -- 'd'
        SWITCH_FLOOR  = 17, -- 'S'
        SWITCH_CEIL   = 18, -- 'T'
        SWITCH_TOGGLE = 19, -- 'K'
        VALVE         = 20, -- 'v'
        DELAY_PAD     = 21, -- '@'
        RUNE_SW_1     = 22, -- 'a'
        RUNE_SW_2     = 23, -- 'b'
        RUNE_SW_3     = 24, -- 'c'
        RUNE_SW_4     = 25, -- 'i'
        RUNE_SW_5     = 26, -- 'j'
        CLUE_WALL     = 27, -- 'W'
        FLOOD_ZONE    = 28, -- ':'
        BUBBLE        = 29, -- 'O'
        CHECKPOINT    = 30, -- 'C'
        GOAL          = 31, -- 'X'
        SHOWCASE      = 32, -- '!'
        BOUNDARY      = 33, -- '|'
        GATE_PUZZLE   = 34, -- 'Z'
        SHOOT_TARGET  = 35, -- 'Q'
        SIGN          = 36, -- 'n'
        SECRET_GOAL   = 37, -- 'Y'
        COUNT         = 38,
    }
    M.Tile = Tile

    local Dyn = {
        INTACT     = 0,
        BOUNCE_MAX = 10,
        BROKEN     = 13,
        SPENT      = 14,
        GATE_OPEN  = 15,
        SWITCH_ON  = 16,
    }
    M.Dyn = Dyn

    local TProp = {
        NONE       = 0,
        SOLID      = 1 << 0,
        ONEWAY     = 1 << 1,
        WATER      = 1 << 2,
        FLIP_PAD   = 1 << 3,
        SPIKE_UP   = 1 << 4,
        SPIKE_DOWN = 1 << 5,
        BONKABLE   = 1 << 6,
        SHOOTABLE  = 1 << 7,
    }
    M.TProp = TProp

    local P_S = TProp.SOLID
    local P_SB = TProp.SOLID | TProp.BONKABLE
    local P_SBS = TProp.SOLID | TProp.BONKABLE | TProp.SHOOTABLE
    local kTileProps = {
        [Tile.EMPTY]         = TProp.NONE,
        [Tile.SOLID]         = P_S,
        [Tile.GRASS]         = P_S,
        [Tile.ONEWAY]        = TProp.ONEWAY,
        [Tile.BRICK]         = P_SB,
        [Tile.QBLOCK]        = P_SB,
        [Tile.WATER]         = TProp.WATER,
        [Tile.CURRENT_R]     = TProp.WATER,
        [Tile.CURRENT_L]     = TProp.WATER,
        [Tile.CURRENT_U]     = TProp.WATER,
        [Tile.WATER_GRATE]   = TProp.WATER,
        [Tile.FLIP_FLOOR]    = P_S | TProp.FLIP_PAD,
        [Tile.FLIP_CEIL]     = P_S | TProp.FLIP_PAD,
        [Tile.SPIKE_UP]      = TProp.SPIKE_UP,
        [Tile.SPIKE_DOWN]    = TProp.SPIKE_DOWN,
        [Tile.GATE]          = P_S,
        [Tile.GATE_B]        = P_S,
        [Tile.SWITCH_FLOOR]  = P_SBS,
        [Tile.SWITCH_CEIL]   = P_SBS,
        [Tile.SWITCH_TOGGLE] = P_SBS,
        [Tile.VALVE]         = P_SBS,
        [Tile.DELAY_PAD]     = P_S,
        [Tile.RUNE_SW_1]     = P_SBS,
        [Tile.RUNE_SW_2]     = P_SBS,
        [Tile.RUNE_SW_3]     = P_SBS,
        [Tile.RUNE_SW_4]     = P_SBS,
        [Tile.RUNE_SW_5]     = P_SBS,
        [Tile.CLUE_WALL]     = TProp.NONE,
        [Tile.FLOOD_ZONE]    = TProp.NONE,
        [Tile.BUBBLE]        = TProp.WATER,
        [Tile.CHECKPOINT]    = TProp.NONE,
        [Tile.GOAL]          = TProp.NONE,
        [Tile.SHOWCASE]      = TProp.NONE,
        [Tile.BOUNDARY]      = P_S,
        [Tile.GATE_PUZZLE]   = P_S,
        [Tile.SHOOT_TARGET]  = P_SBS,
        [Tile.SIGN]          = TProp.NONE,
        [Tile.SECRET_GOAL]   = TProp.NONE,
    }
    M.kTileProps = kTileProps

    local PuzMode = {
        NONE       = 0,
        SEQUENCE   = 1,
        SAT3       = 2,
        SUBSET_SUM = 3,
    }
    M.PuzMode = PuzMode

    local kSubsetWeights = { [0] = 2, [1] = 4, [2] = 5, [3] = 7, [4] = 9 }
    M.kSubsetWeights = kSubsetWeights

    function M.IsTileWaterBase(t)
        local pr = kTileProps[t]
        return pr ~= nil and (pr & TProp.WATER) ~= 0
    end

    function M.IsTileFlipPad(t)
        local pr = kTileProps[t]
        return pr ~= nil and (pr & TProp.FLIP_PAD) ~= 0
    end

    function M.IsTileRuneSwitch(t)
        return t >= Tile.RUNE_SW_1 and t <= Tile.RUNE_SW_5
    end

    function M.TileCurrentVx(t, reversed)
        local sign = reversed and -1.0 or 1.0
        if t == Tile.CURRENT_R then return 70.0 * sign end
        if t == Tile.CURRENT_L then return -58.0 * sign end
        return 0.0
    end

    function M.TileCurrentVy(t)
        if t == Tile.CURRENT_U then return -135.0 end
        return 0.0
    end

    local CHAR_TO_TILE = {
        ["."] = Tile.EMPTY,         ["#"] = Tile.SOLID,        ["G"] = Tile.GRASS,
        ["-"] = Tile.ONEWAY,        ["B"] = Tile.BRICK,        ["?"] = Tile.QBLOCK,
        ["~"] = Tile.WATER,         [">"] = Tile.CURRENT_R,    ["<"] = Tile.CURRENT_L,
        ["^"] = Tile.CURRENT_U,     ["="] = Tile.WATER_GRATE,  ["F"] = Tile.FLIP_FLOOR,
        ["U"] = Tile.FLIP_CEIL,     ["A"] = Tile.SPIKE_UP,     ["V"] = Tile.SPIKE_DOWN,
        ["D"] = Tile.GATE,          ["d"] = Tile.GATE_B,       ["S"] = Tile.SWITCH_FLOOR,
        ["T"] = Tile.SWITCH_CEIL,   ["K"] = Tile.SWITCH_TOGGLE,["v"] = Tile.VALVE,
        ["@"] = Tile.DELAY_PAD,     ["a"] = Tile.RUNE_SW_1,    ["b"] = Tile.RUNE_SW_2,
        ["c"] = Tile.RUNE_SW_3,     ["i"] = Tile.RUNE_SW_4,    ["j"] = Tile.RUNE_SW_5,
        ["W"] = Tile.CLUE_WALL,     [":"] = Tile.FLOOD_ZONE,   ["O"] = Tile.BUBBLE,
        ["C"] = Tile.CHECKPOINT,    ["X"] = Tile.GOAL,         ["!"] = Tile.SHOWCASE,
        ["|"] = Tile.BOUNDARY,      ["Z"] = Tile.GATE_PUZZLE,  ["Q"] = Tile.SHOOT_TARGET,
        ["n"] = Tile.SIGN,          ["Y"] = Tile.SECRET_GOAL,
    }

    local WATER_CHARS = { ["~"] = true, [">"] = true, ["<"] = true, ["^"] = true, ["O"] = true, ["="] = true, [":"] = true }

    local TileMap = {}
    TileMap.__index = TileMap

    function TileMap.New()
        local self = setmetatable({}, TileMap)
        self:Clear()
        return self
    end

    function TileMap:Clear()
        self.width = 0
        self.height = 0
        self.name = ""
        self.themeTag = ""
        self.themeId = 0
        self.isBossArena = false

        self.spawnTileX = 2
        self.spawnTileY = 10
        self.initGravDir = 1
        self.initFlooded = false

        self.floodActive = false
        self.currentsReversed = false
        self.toggleChannelB = false
        self.delayTimer = 0.0
        self.delayTriggered = false
        self.delayCompleted = false

        self.puzzleMode = PuzMode.NONE
        self.seqExpected = { [0] = 1, [1] = 2, [2] = 0 }
        self.seqProgress = 0
        self.satMask = 0
        self.subsetTarget = 13
        self.puzzleSolved = false

        self.baseTiles = {}
        self.dynState = {}
        self.gemPresent = {}
        self.gemIndexMap = {}
        self.gemKindMap = {}
        self.totalGems = 0

        self.activeBounceTiles = {}
        self.signs = {}
        self.visualVersion = (self.visualVersion or 0) + 1
        self.terrainVersion = (self.terrainVersion or 0) + 1
    end

    function TileMap:InBounds(tx, ty)
        return tx >= 0 and tx < self.width and ty >= 0 and ty < self.height
    end

    function TileMap:Index(tx, ty)
        return ty * self.width + tx + 1
    end

    function TileMap:GetBase(tx, ty)
        if tx < 0 or tx >= self.width then return Tile.BOUNDARY end
        if ty < 0 then return Tile.SOLID end
        if ty >= self.height then return Tile.EMPTY end
        return self.baseTiles[ty * self.width + tx + 1] or Tile.EMPTY
    end

    function TileMap:SetBaseTile(tx, ty, tid)
        if not self:InBounds(tx, ty) then return end
        self.baseTiles[ty * self.width + tx + 1] = tid
        self.visualVersion = self.visualVersion + 1
        self.terrainVersion = self.terrainVersion + 1
    end

    function TileMap:GetDyn(tx, ty)
        if not self:InBounds(tx, ty) then return Dyn.INTACT end
        return self.dynState[ty * self.width + tx + 1] or Dyn.INTACT
    end

    function TileMap:SetDyn(tx, ty, val)
        if not self:InBounds(tx, ty) then return end
        self.dynState[ty * self.width + tx + 1] = val
    end

    function TileMap:AddSign(tx, ty, textIdx)
        if #self.signs < 12 then
            self.signs[#self.signs + 1] = { tx = tx, ty = ty, textIdx = textIdx }
        end
    end

    -- 告示牌迟滞检测：进入 24x22 触发，离开 38x32 关闭，防止边界闪断
    function TileMap:FindNearbySign(px, py, activeSignIdx)
        if activeSignIdx ~= nil and activeSignIdx >= 0 then
            for i = 1, #self.signs do
                local s = self.signs[i]
                if s.textIdx == activeSignIdx then
                    local sx = s.tx * TILE_SIZE + 8.0
                    local sy = s.ty * TILE_SIZE + 8.0
                    if Util.Abs(px - sx) <= 38.0 and Util.Abs(py - sy) <= 32.0 then
                        return activeSignIdx
                    end
                    break
                end
            end
        end
        for i = 1, #self.signs do
            local s = self.signs[i]
            local sx = s.tx * TILE_SIZE + 8.0
            local sy = s.ty * TILE_SIZE + 8.0
            if Util.Abs(px - sx) <= 24.0 and Util.Abs(py - sy) <= 22.0 then
                return s.textIdx
            end
        end
        return -1
    end

    -- 3-SAT（第 4 关）：唯一解 X1=1, X2=0, X3=1
    function TileMap:Eval3SatClause(c)
        local x1 = (self.satMask & 1) ~= 0
        local x2 = (self.satMask & 2) ~= 0
        local x3 = (self.satMask & 4) ~= 0
        if c == 0 then return x1 or x2
        elseif c == 1 then return (not x1) or x3
        elseif c == 2 then return (not x2) or (not x3)
        elseif c == 3 then return x1 and ((not x2) or x3) and x3
        end
        return true
    end

    function TileMap:Is3SatSatisfied()
        return self:Eval3SatClause(0) and self:Eval3SatClause(1) and self:Eval3SatClause(2) and self:Eval3SatClause(3)
    end

    -- 子集和（第5关）：{2, 4, 5, 7, 9} 目标 13
    function TileMap:CurrentSubsetSum()
        local s = 0
        for i = 0, 4 do
            if (self.satMask & (1 << i)) ~= 0 then
                s = s + kSubsetWeights[i]
            end
        end
        return s
    end

    function TileMap:IsSolidFor(tx, ty, actorAbil, gravDir)
        local t = self:GetBase(tx, ty)
        if t == Tile.WATER_GRATE then
            return (actorAbil & Abil.kSwim) == 0
        end
        if t == Tile.SPIKE_UP or t == Tile.SPIKE_DOWN then
            return true
        end
        local pr = kTileProps[t] or 0
        if (pr & TProp.SOLID) == 0 then return false end
        if not self:InBounds(tx, ty) then return true end

        local d = self.dynState[ty * self.width + tx + 1] or Dyn.INTACT
        if t == Tile.BRICK and d == Dyn.BROKEN then return false end
        if t == Tile.GATE then return d ~= Dyn.GATE_OPEN end
        if t == Tile.GATE_B then return self.toggleChannelB end
        if t == Tile.GATE_PUZZLE then
            return not (self.puzzleSolved or self.delayCompleted or d == Dyn.GATE_OPEN)
        end
        return true
    end

    function TileMap:IsOneWay(tx, ty)
        return self:GetBase(tx, ty) == Tile.ONEWAY
    end

    function TileMap:IsDirectWater(tx, ty)
        local t = self:GetBase(tx, ty)
        if t == Tile.FLOOD_ZONE then return self.floodActive end
        return M.IsTileWaterBase(t)
    end

    function TileMap:IsSubmergedOneway(tx, ty)
        if self:GetBase(tx, ty) ~= Tile.ONEWAY then return false end
        if self:IsDirectWater(tx, ty - 1) then return true end
        local lx = tx - 1
        while lx >= 0 and self:GetBase(lx, ty) == Tile.ONEWAY do lx = lx - 1 end
        local rx = tx + 1
        while rx < self.width and self:GetBase(rx, ty) == Tile.ONEWAY do rx = rx + 1 end
        return self:IsDirectWater(lx, ty) or self:IsDirectWater(rx, ty)
    end

    function TileMap:IsDrainedBasinOneway(tx, ty)
        if self.floodActive or self:GetBase(tx, ty) ~= Tile.ONEWAY then return false end
        if self:GetBase(tx, ty - 1) == Tile.FLOOD_ZONE then return true end
        local lx = tx - 1
        while lx >= 0 and self:GetBase(lx, ty) == Tile.ONEWAY do lx = lx - 1 end
        local rx = tx + 1
        while rx < self.width and self:GetBase(rx, ty) == Tile.ONEWAY do rx = rx + 1 end
        return self:GetBase(lx, ty) == Tile.FLOOD_ZONE or self:GetBase(rx, ty) == Tile.FLOOD_ZONE
    end

    function TileMap:IsWater(tx, ty, actorAbil)
        local t = self:GetBase(tx, ty)
        if t == Tile.WATER_GRATE then return (actorAbil & Abil.kSwim) ~= 0 end
        if t == Tile.FLOOD_ZONE then return self.floodActive end
        if t == Tile.ONEWAY then return self:IsSubmergedOneway(tx, ty) end
        return M.IsTileWaterBase(t)
    end

    function TileMap:IsLethalSpikeDir(tx, ty, gravDir)
        local t = self:GetBase(tx, ty)
        if t == Tile.SPIKE_UP then return gravDir > 0 end
        if t == Tile.SPIKE_DOWN then return gravDir < 0 end
        return false
    end

    -- 接触面尖刺致死判定：背面与侧面安全，仅从尖头面进入致死
    function TileMap:IsLethalSpikeSweep(tx, ty, prevX, prevY, curX, curY, w, h)
        local t = self:GetBase(tx, ty)
        if t ~= Tile.SPIKE_UP and t ~= Tile.SPIKE_DOWN then return false end

        local tileL = tx * TILE_SIZE
        local tileR = tileL + TILE_SIZE
        local tileT = ty * TILE_SIZE
        local tileB = tileT + TILE_SIZE

        if curX + w - 1.0 <= tileL or curX + 1.0 >= tileR then return false end

        local prevWasBeside = ((prevX + w <= tileL + 1.0) or (prevX >= tileR - 1.0))
                          and (prevY + h > tileT + 1.0) and (prevY < tileB - 1.0)
        if prevWasBeside then return false end

        if t == Tile.SPIKE_UP then
            local prevBottom = prevY + h
            local curBottom = curY + h
            if not (prevBottom <= tileT + 2.0 and curBottom >= tileT - 0.5 and curY >= prevY) then
                return false
            end
            local tHit = 1.0
            if curBottom > prevBottom and prevBottom < tileT then
                tHit = Util.Clamp((tileT - prevBottom) / (curBottom - prevBottom), 0.0, 1.0)
            end
            local hitX = prevX + (curX - prevX) * tHit
            return (hitX + w - 1.0 > tileL) and (hitX + 1.0 < tileR)
        end

        local prevTop = prevY
        local curTop = curY
        if not (prevTop >= tileB - 2.0 and curTop <= tileB + 0.5 and curY <= prevY) then
            return false
        end
        local tHit = 1.0
        if curTop < prevTop and prevTop > tileB then
            tHit = Util.Clamp((prevTop - tileB) / (prevTop - curTop), 0.0, 1.0)
        end
        local hitX = prevX + (curX - prevX) * tHit
        return (hitX + w - 1.0 > tileL) and (hitX + 1.0 < tileR)
    end

    function TileMap:HasGem(tx, ty)
        if not self:InBounds(tx, ty) then return false end
        return self.gemPresent[ty * self.width + tx + 1] == true
    end

    function TileMap:SetGem(tx, ty, gemIdx, kind)
        if not self:InBounds(tx, ty) then return end
        local idx = ty * self.width + tx + 1
        self.gemPresent[idx] = true
        self.gemIndexMap[idx] = gemIdx
        self.gemKindMap[idx] = kind
    end

    function TileMap:CollectGem(tx, ty)
        if not self:InBounds(tx, ty) then return -1 end
        local idx = ty * self.width + tx + 1
        if not self.gemPresent[idx] then return -1 end
        self.gemPresent[idx] = false
        return self.gemIndexMap[idx] or 0
    end

    function TileMap:SetNearbyGates(sx, radiusX, open)
        local x0 = Util.Max(0, sx - radiusX)
        local x1 = Util.Min(self.width - 1, sx + radiusX)
        local st = open and Dyn.GATE_OPEN or Dyn.INTACT
        for y = 0, self.height - 1 do
            local row = y * self.width + 1
            for x = x0, x1 do
                if self.baseTiles[row + x] == Tile.GATE then
                    self.dynState[row + x] = st
                end
            end
        end
    end

    function TileMap:AddActiveBounce(idx)
        if #self.activeBounceTiles < 16 then
            self.activeBounceTiles[#self.activeBounceTiles + 1] = idx
        end
    end

    function TileMap:TriggerTileAction(tx, ty, actorAbil, gravDir, fromProjectile)
        if not self:InBounds(tx, ty) then return 0 end
        local idx = ty * self.width + tx + 1
        local t = self.baseTiles[idx]
        local d = self.dynState[idx] or Dyn.INTACT

        if t == Tile.BRICK and not fromProjectile then
            if d == Dyn.BROKEN then return 0 end
            if (actorAbil & Abil.kCarry) ~= 0 then
                if d == Dyn.INTACT then
                    self.dynState[idx] = Dyn.BOUNCE_MAX
                    self:AddActiveBounce(idx)
                    self.visualVersion = self.visualVersion + 1
                    return 1
                end
            elseif d == Dyn.INTACT then
                return 4
            end
            return 0
        end

        if t == Tile.QBLOCK and not fromProjectile then
            if d == Dyn.INTACT then
                self.dynState[idx] = Dyn.BOUNCE_MAX
                self:AddActiveBounce(idx)
                self.visualVersion = self.visualVersion + 1
                return 2
            end
            return 0
        end

        if t == Tile.SWITCH_FLOOR and (gravDir > 0 or fromProjectile) then
            if d == Dyn.INTACT then
                self.dynState[idx] = Dyn.SPENT
                self:SetNearbyGates(tx, 26, true)
                self.visualVersion = self.visualVersion + 1
                return 3
            end
            return 0
        end

        if t == Tile.SWITCH_CEIL and ((gravDir < 0 and (actorAbil & Abil.kFlipGrav) ~= 0) or fromProjectile) then
            if d == Dyn.INTACT then
                self.dynState[idx] = Dyn.SPENT
                self:SetNearbyGates(tx, 26, true)
                self.visualVersion = self.visualVersion + 1
                return 3
            end
            return 0
        end

        if t == Tile.SWITCH_TOGGLE then
            self.toggleChannelB = not self.toggleChannelB
            self.dynState[idx] = self.toggleChannelB and Dyn.SWITCH_ON or Dyn.INTACT
            self:SetNearbyGates(tx, 32, self.toggleChannelB)
            self.visualVersion = self.visualVersion + 1
            return 9
        end

        if t == Tile.VALVE then
            self.floodActive = not self.floodActive
            self.dynState[idx] = self.floodActive and Dyn.SWITCH_ON or Dyn.INTACT
            self.visualVersion = self.visualVersion + 1
            self.terrainVersion = self.terrainVersion + 1
            return 5
        end

        if t == Tile.SHOOT_TARGET then
            self.currentsReversed = not self.currentsReversed
            self.dynState[idx] = self.currentsReversed and Dyn.SWITCH_ON or Dyn.INTACT
            self.visualVersion = self.visualVersion + 1
            return 8
        end

        if M.IsTileRuneSwitch(t) then
            local swId = t - Tile.RUNE_SW_1
            if self.puzzleMode == PuzMode.SEQUENCE then
                if self.puzzleSolved then return 0 end
                if swId == self.seqExpected[self.seqProgress] then
                    self.dynState[idx] = Dyn.SWITCH_ON
                    self.seqProgress = self.seqProgress + 1
                    self.visualVersion = self.visualVersion + 1
                    if self.seqProgress >= 3 then
                        self.puzzleSolved = true
                        return 6
                    end
                    return 3
                else
                    self.seqProgress = 0
                    for k = 1, self.width * self.height do
                        if M.IsTileRuneSwitch(self.baseTiles[k]) then
                            self.dynState[k] = Dyn.INTACT
                        end
                    end
                    self.visualVersion = self.visualVersion + 1
                    return 7
                end
            elseif self.puzzleMode == PuzMode.SAT3 and swId < 3 then
                self.satMask = self.satMask ~ (1 << swId)
                self.dynState[idx] = ((self.satMask & (1 << swId)) ~= 0) and Dyn.SWITCH_ON or Dyn.INTACT
                local solvedNow = self:Is3SatSatisfied()
                local firstSolve = (not self.puzzleSolved) and solvedNow
                if solvedNow then self.puzzleSolved = true end
                self.visualVersion = self.visualVersion + 1
                return firstSolve and 6 or 3
            elseif self.puzzleMode == PuzMode.SUBSET_SUM and swId < 5 then
                self.satMask = self.satMask ~ (1 << swId)
                self.dynState[idx] = ((self.satMask & (1 << swId)) ~= 0) and Dyn.SWITCH_ON or Dyn.INTACT
                local solvedNow = (self:CurrentSubsetSum() == self.subsetTarget)
                local firstSolve = (not self.puzzleSolved) and solvedNow
                if solvedNow then self.puzzleSolved = true end
                self.visualVersion = self.visualVersion + 1
                return firstSolve and 6 or 3
            end
        end

        return 0
    end

    function TileMap:TriggerDelayPad(tx, ty)
        if not self:InBounds(tx, ty) then return end
        if not self.delayTriggered and not self.delayCompleted then
            self.delayTriggered = true
            self.delayTimer = 3.0
            self.dynState[ty * self.width + tx + 1] = Dyn.SWITCH_ON
            self.visualVersion = self.visualVersion + 1
        end
    end

    function TileMap:UpdateDynamicTiles(dt)
        local i = 1
        while i <= #self.activeBounceTiles do
            local idx = self.activeBounceTiles[i]
            local d = self.dynState[idx] or Dyn.INTACT
            if d > 1 and d <= Dyn.BOUNCE_MAX then
                self.dynState[idx] = d - 1
                i = i + 1
            else
                self.dynState[idx] = (self.baseTiles[idx] == Tile.BRICK) and Dyn.BROKEN or Dyn.SPENT
                self.visualVersion = self.visualVersion + 1
                local last = #self.activeBounceTiles
                self.activeBounceTiles[i] = self.activeBounceTiles[last]
                self.activeBounceTiles[last] = nil
            end
        end

        if self.delayTriggered and not self.delayCompleted then
            self.delayTimer = self.delayTimer - dt
            if self.delayTimer <= 0.0 then
                self.delayTimer = 0.0
                self.delayCompleted = true
                self.visualVersion = self.visualVersion + 1
                return true
            end
        end
        return false
    end

    M.TileMap = TileMap

    local function ParseAtoi(s)
        local m = string.match(s or "", "^%s*([%+%-]?%d+)")
        return m and tonumber(m) or 0
    end

    function M.LoadLevelFromMemory(data, outMap, outPool, seed)
        if not data or #data == 0 then return false end

        local rng = Util.NewRng(seed or 1337)
        local EntKind = M.EntKind
        local mapRows = {}
        local maxRowW = 0
        local inMap = false
        local signBase = 0
        local pendingEnts = {}
        local bonusSlots = {}

        -- 先解析并校验元数据与地图行，通过后再覆写 outMap / outPool，防止失败时清空当前地图
        local metaName = ""
        local metaThemeId = 0
        local metaThemeTag = ""
        local metaIsBoss = false
        local metaInitGrav = 1
        local metaInitFlood = false
        local metaPuzMode = PuzMode.NONE
        local metaSeq0, metaSeq1, metaSeq2 = nil, nil, nil

        for rawLine in string.gmatch(data .. "\n", "([^\r\n]*)\r?\n") do
            local len = #rawLine
            if not inMap then
                local c1 = string.sub(rawLine, 1, 1)
                local c2 = string.sub(rawLine, 1, 2)
                if len > 0 and c1 ~= ";" and c2 ~= "//" then
                    if string.sub(rawLine, 1, 5) == "NAME:" then
                        metaName = string.match(string.sub(rawLine, 6), "^%s*(.-)%s*$") or ""
                    elseif string.sub(rawLine, 1, 6) == "THEME:" then
                        local th = ParseAtoi(string.sub(rawLine, 7))
                        metaThemeId = (th >= 0 and th < 5) and th or 0
                    elseif string.sub(rawLine, 1, 4) == "TAG:" then
                        metaThemeTag = string.match(string.sub(rawLine, 5), "^%s*(.-)%s*$") or ""
                    elseif string.sub(rawLine, 1, 5) == "BOSS:" then
                        metaIsBoss = (ParseAtoi(string.sub(rawLine, 6)) ~= 0)
                    elseif string.sub(rawLine, 1, 10) == "INIT_GRAV:" then
                        local g = ParseAtoi(string.sub(rawLine, 11))
                        metaInitGrav = (g < 0) and -1 or 1
                    elseif string.sub(rawLine, 1, 11) == "INIT_FLOOD:" then
                        metaInitFlood = (ParseAtoi(string.sub(rawLine, 12)) ~= 0)
                    elseif string.sub(rawLine, 1, 10) == "SIGN_BASE:" then
                        local sb = ParseAtoi(string.sub(rawLine, 11))
                        signBase = (sb >= 0 and sb <= 9) and sb or 0
                    elseif string.sub(rawLine, 1, 7) == "PUZZLE:" then
                        local pv = string.sub(rawLine, 8)
                        if string.find(pv, "SEQ", 1, true) then metaPuzMode = PuzMode.SEQUENCE
                        elseif string.find(pv, "3SAT", 1, true) then metaPuzMode = PuzMode.SAT3
                        elseif string.find(pv, "SUBSET", 1, true) then metaPuzMode = PuzMode.SUBSET_SUM
                        end
                    elseif string.sub(rawLine, 1, 4) == "SEQ:" then
                        local s0, s1, s2 = string.match(string.sub(rawLine, 5), "(%-?%d+)%s+(%-?%d+)%s+(%-?%d+)")
                        if s0 and s1 and s2 then
                            local n0, n1, n2 = tonumber(s0), tonumber(s1), tonumber(s2)
                            if n0 and n1 and n2 and n0 >= 0 and n0 <= 2 and n1 >= 0 and n1 <= 2 and n2 >= 0 and n2 <= 2 then
                                metaSeq0, metaSeq1, metaSeq2 = n0, n1, n2
                            end
                        end
                    elseif string.sub(rawLine, 1, 9) == "MAP_BEGIN" then
                        inMap = true
                    elseif string.sub(rawLine, 1, 7) == "ENTITY:" then
                        local kb, tx, ty = string.match(string.sub(rawLine, 8), "%s*(%S+)%s+(%-?%d+)%s+(%-?%d+)")
                        if kb and tx and ty and #pendingEnts < 128 then
                            local km = {
                                walker = EntKind.WALKER, flyer = EntKind.FLYER, swimmer = EntKind.SWIMMER,
                                heart = EntKind.HEART_PICKUP, berry = EntKind.BERRY_PICKUP,
                                raft = EntKind.FLOAT_RAFT, chaser = EntKind.CHASER, vehicle = EntKind.VEHICLE,
                            }
                            if km[kb] then
                                pendingEnts[#pendingEnts + 1] = { kind = km[kb], tx = tonumber(tx), ty = tonumber(ty) }
                            end
                        end
                    end
                end
            else
                if string.sub(rawLine, 1, 7) == "MAP_END" then
                    inMap = false
                elseif len > 0 and string.sub(rawLine, 1, 1) ~= ";" and #mapRows < 32 then
                    local clampedLen = (len > 256) and 256 or len
                    mapRows[#mapRows + 1] = (len > 256) and string.sub(rawLine, 1, 256) or rawLine
                    if clampedLen > maxRowW then maxRowW = clampedLen end
                end
            end
        end

        local rowCount = #mapRows
        if rowCount <= 0 or maxRowW <= 0 then return false end

        outMap:Clear()
        outPool:Clear()
        outMap.name        = metaName
        outMap.themeId     = metaThemeId
        outMap.themeTag    = metaThemeTag
        outMap.isBossArena = metaIsBoss
        outMap.initGravDir = metaInitGrav
        outMap.initFlooded = metaInitFlood
        outMap.floodActive = metaInitFlood
        outMap.puzzleMode  = metaPuzMode
        if metaSeq0 ~= nil then
            outMap.seqExpected[0] = metaSeq0
            outMap.seqExpected[1] = metaSeq1
            outMap.seqExpected[2] = metaSeq2
        end
        outMap.width = maxRowW
        outMap.height = rowCount
        outMap.spawnTileX = Util.Clamp(outMap.spawnTileX, 0, maxRowW - 1)
        outMap.spawnTileY = Util.Clamp(outMap.spawnTileY, 0, rowCount - 1)

        local nextGemIdx = 0
        local rawSigns = {}
        local kPatrolSpeeds = { [0] = -38.0, [1] = -52.0, [2] = 46.0 }
        local kFlyPhase     = { [0] = 0.0,   [1] = 1.1,   [2] = 2.2 }
        local kSwimSpeeds   = { [0] = -36.0, [1] = -52.0, [2] = 44.0 }

        for y = 0, rowCount - 1 do
            local row = mapRows[y + 1]
            local rw = #row
            for x = 0, maxRowW - 1 do
                local c = (x < rw) and string.sub(row, x + 1, x + 1) or "."
                local tid = CHAR_TO_TILE[c] or Tile.EMPTY

                if c == "P" then
                    outMap.spawnTileX = x
                    outMap.spawnTileY = y
                    tid = Tile.EMPTY
                elseif c == "n" then
                    if #rawSigns < 12 then rawSigns[#rawSigns + 1] = { tx = x, ty = y } end
                    tid = Tile.SIGN
                elseif c == "*" or c == "1" or c == "2" or c == "3" then
                    local gkind = (c == "1") and 1 or ((c == "2") and 2 or ((c == "3") and 3 or 0))
                    if nextGemIdx < 64 then
                        outMap:SetGem(x, y, nextGemIdx, gkind)
                        nextGemIdx = nextGemIdx + 1
                    end
                    local leftW = (x > 0 and x <= rw) and WATER_CHARS[string.sub(row, x, x)]
                    local rightW = (x + 2 <= rw) and WATER_CHARS[string.sub(row, x + 2, x + 2)]
                    tid = (leftW or rightW) and Tile.WATER or Tile.EMPTY
                elseif c == "e" then
                    local vx = kPatrolSpeeds[rng:NextInt(3)]
                    outPool:Spawn(EntKind.WALKER, x * TILE_SIZE + 1.0, y * TILE_SIZE + 2.0, 14.0, 14.0, vx, 0.0)
                    tid = Tile.EMPTY
                elseif c == "f" then
                    local id = outPool:Spawn(EntKind.FLYER, x * TILE_SIZE + 1.0, y * TILE_SIZE + 2.0, 14.0, 12.0, 0.0, 0.0)
                    if id then outPool.timer[id] = kFlyPhase[rng:NextInt(3)] end
                    tid = Tile.EMPTY
                elseif c == "w" then
                    local vx = kSwimSpeeds[rng:NextInt(3)]
                    outPool:Spawn(EntKind.SWIMMER, x * TILE_SIZE + 1.0, y * TILE_SIZE + 2.0, 14.0, 12.0, vx, 0.0)
                    tid = Tile.WATER
                elseif c == "h" then
                    outPool:Spawn(EntKind.HEART_PICKUP, x * TILE_SIZE + 3.0, y * TILE_SIZE + 3.0, 10.0, 10.0, 0.0, 0.0)
                    tid = Tile.EMPTY
                elseif c == "m" then
                    if #bonusSlots < 16 then bonusSlots[#bonusSlots + 1] = { tx = x, ty = y } end
                    tid = Tile.EMPTY
                elseif c == "R" then
                    outPool:Spawn(EntKind.FLOAT_RAFT, x * TILE_SIZE, y * TILE_SIZE, 32.0, 10.0, 0.0, 0.0)
                    tid = Tile.FLOOD_ZONE
                elseif c == "M" then
                    outPool:Spawn(EntKind.VEHICLE, x * TILE_SIZE, y * TILE_SIZE + 6.0, 32.0, 10.0, 0.0, 0.0)
                    tid = Tile.EMPTY
                elseif c == "H" then
                    outPool:Spawn(EntKind.CHASER, x * TILE_SIZE, y * TILE_SIZE - 4.0, 20.0, 20.0, 0.0, 0.0)
                    tid = Tile.EMPTY
                end

                local idx = y * maxRowW + x + 1
                outMap.baseTiles[idx] = tid
                outMap.dynState[idx] = Dyn.INTACT
            end
        end

        table.sort(rawSigns, function(a, b) return a.tx < b.tx end)
        for i = 1, #rawSigns do
            local sIdx = Util.Clamp(Util.FastFloor(signBase + i - 1), 0, 9)
            outMap:AddSign(rawSigns[i].tx, rawSigns[i].ty, sIdx)
        end

        for i = 1, #bonusSlots do
            local pick = (rng:NextInt(2) == 0) and EntKind.BERRY_PICKUP or EntKind.HEART_PICKUP
            outPool:Spawn(pick, bonusSlots[i].tx * TILE_SIZE + 3.0, bonusSlots[i].ty * TILE_SIZE + 3.0, 10.0, 10.0, 0.0, 0.0)
        end

        outMap.totalGems = nextGemIdx

        for i = 1, #pendingEnts do
            local pe = pendingEnts[i]
            local px, py = pe.tx * TILE_SIZE + 1.0, pe.ty * TILE_SIZE + 2.0
            if pe.kind == EntKind.WALKER then outPool:Spawn(EntKind.WALKER, px, py, 14.0, 14.0, -45.0, 0.0)
            elseif pe.kind == EntKind.FLYER then outPool:Spawn(EntKind.FLYER, px, py, 14.0, 12.0, 0.0, 0.0)
            elseif pe.kind == EntKind.SWIMMER then outPool:Spawn(EntKind.SWIMMER, px, py, 14.0, 12.0, -42.0, 0.0)
            elseif pe.kind == EntKind.HEART_PICKUP then outPool:Spawn(EntKind.HEART_PICKUP, px + 2.0, py + 1.0, 10.0, 10.0, 0.0, 0.0)
            elseif pe.kind == EntKind.BERRY_PICKUP then outPool:Spawn(EntKind.BERRY_PICKUP, px + 2.0, py + 1.0, 10.0, 10.0, 0.0, 0.0)
            elseif pe.kind == EntKind.FLOAT_RAFT then outPool:Spawn(EntKind.FLOAT_RAFT, pe.tx * TILE_SIZE, pe.ty * TILE_SIZE, 32.0, 10.0, 0.0, 0.0)
            elseif pe.kind == EntKind.CHASER then outPool:Spawn(EntKind.CHASER, pe.tx * TILE_SIZE, pe.ty * TILE_SIZE - 4.0, 20.0, 20.0, 0.0, 0.0)
            elseif pe.kind == EntKind.VEHICLE then outPool:Spawn(EntKind.VEHICLE, pe.tx * TILE_SIZE, pe.ty * TILE_SIZE + 6.0, 32.0, 10.0, 0.0, 0.0)
            end
        end

        outMap.visualVersion = outMap.visualVersion + 1
        outMap.terrainVersion = (outMap.terrainVersion or 0) + 1
        return true
    end
end
