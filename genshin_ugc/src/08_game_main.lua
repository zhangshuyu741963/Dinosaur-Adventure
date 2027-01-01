-- 游戏主状态机、界面渲染与千星奇域客户端脚本生命周期入口
do
    local Util      = M.Util
    local Abil      = M.Abil
    local ACT       = M.ACT
    local SCR       = M.SCR
    local Tile      = M.Tile
    local Dyn       = M.Dyn
    local EntKind   = M.EntKind
    local EFlag     = M.EFlag
    local PhysConst = M.PhysConst
    local SwapDeny  = M.SwapDeny
    local Physics   = M.Physics
    local BPhase    = M.BossPhase
    local Bridge    = M.Bridge
    local CONFIG    = M.CONFIG
    local TILE_SIZE = CONFIG.TILE_SIZE
    local INV_TILE  = 1.0 / TILE_SIZE
    local FIXED_DT  = CONFIG.FIXED_DT
    local LOGIC_W   = CONFIG.LOGIC_W
    local LOGIC_H   = CONFIG.LOGIC_H
    local RGB       = Util.RGB
    local RGBA      = Util.RGBA
    local math_floor = math.floor
    local math_abs   = math.abs
    local EMPTY_TBL  = {}

    local Game = {}
    Game.__index = Game
    local DEFAULT_LEVEL_GEMS = { [0] = 14, [1] = 5, [2] = 6, [3] = 15, [4] = 12, [5] = 0 }
    local DEBRIS_VX = { -78.0, 78.0, -48.0, 48.0 }
    local DEBRIS_VY = { -175.0, -175.0, -125.0, -125.0 }
    local DEBRIS_OX = { -4.0, 4.0, -3.0, 3.0 }
    local DEBRIS_OY = { -4.0, -4.0, 2.0, 2.0 }
    local STAGE_CAM_X = { [0] = 128.0, [1] = 272.0, [2] = 368.0, [3] = 336.0, [4] = 112.0, [5] = 0.0 }
    local GUIDE_TABS = { "经典", "潜水", "反重", "玩法1", "玩法2" }
    local GUIDE_STATS = { [0] = { 5, 5, 0 }, [1] = { 3, 3, 5 }, [2] = { 3, 4, 0 } }
    local GUIDE_STAT_LBLS = { "跳跃", "速度", "潜水" }
    local KEY_INFO_ROWS = {
        { "移动 / 下潜", "A / D / 方向键 / S", "十字键 / 左摇杆", "左下按键 < > / 下潜" },
        { "跳跃 / 上浮", "空格 / J", "A 键", "右下 · 跳跃 / 上浮" },
        { "冲刺 / 锁冲", "右键 / K / Shift", "RB / B", "右下 · 长按冲刺 / 点锁冲" },
        { "反转重力", "E / L", "Y / RT", "右下 · 反转" },
        { "发射火球", "F / X / 左键", "X 键", "右下 · 火球" },
        { "切换恐龙", "1 / 2 / 3 / Q", "LT", "右侧 · 1经典 / 2潜水 / 3反重" },
        { "暂停 / 重开", "P 暂停 / R 重开", "返回键暂停", "左上 · 暂停 / 退出" },
    }
    local CLEAR_OPTS_DONE = { "CLEAR_NEXT", "CLEAR_FINISH_EXIT", "CLEAR_REPLAY", "CLEAR_SELECT" }
    local CLEAR_OPTS_NORM = { "CLEAR_NEXT", "CLEAR_REPLAY", "CLEAR_SELECT" }
    local ENDING_CRED_OPTS = { "CRED_BTN_EXIT", "CRED_BTN_STAGE1", "CRED_BTN_BOSS", "CRED_BTN_SELECT" }
    local ENDING_FW_COLS = {
        RGB(82, 226, 128), RGB(86, 206, 255), RGB(192, 134, 255), RGB(255, 224, 96)
    }
    local ENDING_FW_FRAC_X = { 0.22, 0.78, 0.50, 0.32, 0.68 }
    local ENDING_FW_Y      = { 54, 46, 38, 66, 60 }
    local CLEAR_SKY_COLS   = {}
    local CLEAR_ROLE_GLOW  = {}
    do
        local U = M.UICOL
        local topWarm = RGB(26, 25, 22)
        for b = 0, 5 do
            CLEAR_SKY_COLS[b] = Util.LerpRGBA(topWarm, U.BG0, (b + 0.5) / 6.0)
        end
        for r = 0, 2 do
            CLEAR_ROLE_GLOW[r] = Util.LerpRGBA(U.BG0, U.ROLE[r], 0.16)
        end
    end
    local ENDING_CRED_ROWS = {
        { y =   0, raw = "DINO ADVENTURE",     col = "LOW",    sz = 4.8 },
        { y =  14, key = "GAME_TITLE",         col = "INK",    sz = 12.6 },
        { y =  46, key = "GAME_SUBTITLE",      col = "MID",    sz = 5.0 },
        { y =  78, key = "CRED_PRODUCER_ROLE", col = "ACCENT", sz = 5.2 },
        { y =  94, key = "CRED_PRODUCER_NAME", col = "INK",    sz = 9.4 },
        { y = 128, key = "CRED_DEV_ROLE",      col = "ACCENT", sz = 5.2 },
        { y = 144, key = "CRED_DEV_NAME",      col = "INK",    sz = 9.4 },
        { y = 178, key = "CRED_SPEC_ROLE",     col = "ACCENT", sz = 5.2 },
        { y = 194, key = "CRED_SPEC_NAME",     col = "INK",    sz = 6.6 },
        { y = 212, key = "CRED_SPEC_NOTE",     col = "LOW",    sz = 4.8 },
        { y = 244, key = "CRED_PLAYER_ROLE",   col = "ACCENT", sz = 5.2 },
        { y = 262, key = "CRED_PLAYER_L1",     col = "INK",    sz = 6.4 },
        { y = 280, key = "CRED_PLAYER_L2",     col = "INK",    sz = 6.4 },
        { y = 314, key = "CRED_FIN",           col = "ACCENT", sz = 9.2 },
    }
    local TITLE_START_X   = { [0] = 218.0, [1] = 256.0, [2] = 304.0 }
    local TITLE_INIT_DIR  = { [0] = 1, [1] = 1, [2] = -1 }
    local DUMMY_DEAD_PLAYER = { alive = false }
    local UI_KEYS = {
        ROLE_NAME = { [0] = "ROLE_NAME_0", [1] = "ROLE_NAME_1", [2] = "ROLE_NAME_2" },
        ROLE_TAG  = { [0] = "ROLE_TAG_0",  [1] = "ROLE_TAG_1",  [2] = "ROLE_TAG_2" },
        HUD_LVL   = { [0] = "HUD_LVL_0",   [1] = "HUD_LVL_1",   [2] = "HUD_LVL_2",   [3] = "HUD_LVL_3",   [4] = "HUD_LVL_4",   [5] = "HUD_LVL_5" },
        LVL_NAME  = { [0] = "LVL_NAME_0",  [1] = "LVL_NAME_1",  [2] = "LVL_NAME_2",  [3] = "LVL_NAME_3",  [4] = "LVL_NAME_4",  [5] = "LVL_NAME_5" },
        GUIDE_D1  = { [0] = "GUIDE_R0_D1", [1] = "GUIDE_R1_D1", [2] = "GUIDE_R2_D1" },
        GUIDE_D2  = { [0] = "GUIDE_R0_D2", [1] = "GUIDE_R1_D2", [2] = "GUIDE_R2_D2" },
        GUIDE_D3  = { [0] = "GUIDE_R0_D3", [1] = "GUIDE_R1_D3", [2] = "GUIDE_R2_D3" },
        GUIDE_MT  = { [1] = "GUIDE_M1_T",  [2] = "GUIDE_M2_T",  [3] = "GUIDE_M3_T",  [4] = "GUIDE_M4_T" },
        GUIDE_MB  = { [1] = "GUIDE_M1_B",  [2] = "GUIDE_M2_B",  [3] = "GUIDE_M3_B",  [4] = "GUIDE_M4_B" },
    }

    function Game.New()
        local self = setmetatable({
            map       = M.TileMap.New(),
            entities  = M.EntityPool.New(),
            particles = M.ParticlePool.New(),
            player    = M.Player.New(),
            boss      = M.Boss.New(),
            camera    = M.Camera.New(),
            rng       = Util.NewRng(1337),
            renderer  = M.Renderer.New(),
            input     = M.Input.New(),

            lang              = M.LANG_ZH,
            screen            = SCR.TITLE,
            guideReturnScreen = SCR.TITLE,
            keyReturnScreen   = SCR.TITLE,
            exitReturnScreen  = SCR.TITLE,
            guidePage         = 0,
            selectedRole      = 0,
            selectedLevel     = 0,
            menuCursor        = 0,
            debugOverlay      = false,

            runSeed           = 1337,
            cpX = 32.0, cpY = 160.0, cpGravDir = 1,
            respawnTimer      = 0.0,
            roleSwapCooldown  = 0.0,
            levelTimeSec      = 0.0,
            levelTicks        = 0,
            frameTick         = 0,
            showcaseBannerT   = 0.0,
            checkpointBannerT = 0.0,
            puzzleBannerT     = 0.0,
            puzzleBannerText  = "",
            activeSignIdx     = -1,
            bossSignSeen      = false,
            bossSignDismissed = false,
            bossSignTimer     = 0.0,
            pendingMenuAction = nil,
            showcaseTriggered = false,
            clearedViaSecret       = false,
            wonderlandCompleted    = false, -- 通关任意一关后解锁胜利结算资格
            showClearWonderlandTip = false, -- 仅在首次通关结算页显示一次完成提示
            chaseAnnounced         = false,
            vehicleAnnounced  = false,
            started           = false,
            initOk            = false,
            gemsInRun         = 0,
            initEnemies       = {},

            accum             = 0.0,
            smoothedFps       = 60.0,

            previewKind       = 0,
            previewLevel      = -1,
            previewRole       = -1,
            previewDinos      = { [0] = M.Player.New(), [1] = M.Player.New(), [2] = M.Player.New() },
            previewDirs       = { [0] = 1, [1] = 1, [2] = -1 },
            previewInputs     = nil,
            guideDino         = M.Player.New(),
            guideDir          = 1,
            guideInput        = nil,
            bossPreviewDir    = -1,
            bossGhostHp       = 0.0,
            bossGhostDelay    = 0.0,
            shakeTimer        = 0.0,
            shakeAmp          = 0.0,
            hudCache          = {},
            previewHudCache   = { hideHud = true },
            menuItemsScratch  = {},
            roleClearedScratch = { [0] = 0, [1] = 0, [2] = 0 },
            strCache          = {},

            -- 终章过关 CG / 统计 / 滚动鸣谢状态
            endingCgTimer        = 0.0,
            endingFwTimer        = 0.0,
            endingCredScroll     = 0.0,
            endingPrevCredScroll = 0.0,
            endingCredMaxScroll  = 486.0,
            endingSettleGuard    = 0.0,
            endingAct2           = false,
            endingFlipDone       = false,
            endingCredDone       = false,
            endingHoldAccel      = false,
            endingBurstMask      = 0,
            endingFwIdx          = 0,
            endingDinoFlipT      = 0.0,
            endingDinoX          = { [0] = -26.0, [1] = -64.0, [2] = 504.0 },
            endingDinoY          = { [0] = 221.0, [1] = 221.0, [2] = 221.0 },
            endingDinoVx         = { [0] = 0.0,   [1] = 0.0,   [2] = 0.0 },
            endingDinoVy         = { [0] = 0.0,   [1] = 0.0,   [2] = 0.0 },
            endingDinoWalkPh     = { [0] = 0,     [1] = 0,     [2] = 0 },
            endingDinoStunt      = { [0] = 0,     [1] = 0,     [2] = 0 },
            endingDinoArrived    = { [0] = false, [1] = false, [2] = false },
            endingDinoOnGnd      = { [0] = true,  [1] = true,  [2] = true },
            endingDinoGrav       = { [0] = 1,     [1] = 1,     [2] = 1 },
            endingDinoFace       = { [0] = 1,     [1] = 1,     [2] = -1 },

            -- 单局内存进度（跨局持久化需启用 CONFIG.ENABLE_CLOUD_SAVE_SIGNALS）
            cleared        = {},
            secretCleared  = {},
            bestTicks      = {},
            collectedGems  = {},
            totalGemsKnown = {},
        }, Game)

        for lv = 0, M.MAX_LEVELS - 1 do
            self.cleared[lv] = { [0] = false, [1] = false, [2] = false }
            self.bestTicks[lv] = { [0] = 0, [1] = 0, [2] = 0 }
            self.secretCleared[lv] = false
            self.collectedGems[lv] = 0
            self.totalGemsKnown[lv] = DEFAULT_LEVEL_GEMS[lv] or 0
        end

        -- 预建菜单点击回调（避免每帧在渲染循环内分配闭包引发 GC 抖动）
        self.titleClickCbs = {}
        for i = 0, 4 do
            local idx = i
            local fn = function() self.menuCursor = idx; self:ActivateTitleItem(idx) end
            self.titleClickCbs[i] = function() self.pendingMenuAction = fn end
        end
        self.roleClickCbs = {}
        for r = 0, 2 do
            local rIdx = r
            local fn = function() self.selectedRole = rIdx; Bridge.PlaySfx("SELECT") end
            self.roleClickCbs[r] = function() self.pendingMenuAction = fn end
        end
        self.levelClickCbs = {}
        for lv = 0, M.MAX_LEVELS - 1 do
            local lvIdx = lv
            local fn = function()
                if self.selectedLevel == lvIdx then self:StartSelectedStage()
                else self.selectedLevel = lvIdx; Bridge.PlaySfx("SELECT") end
            end
            self.levelClickCbs[lv] = function() self.pendingMenuAction = fn end
        end
        self.guideTabCbs = {}
        for t = 0, 4 do
            local pIdx = t
            local fn = function() self.guidePage = pIdx; Bridge.PlaySfx("SELECT") end
            self.guideTabCbs[t] = function() self.pendingMenuAction = fn end
        end
        self.clearClickCbs = {}
        for i = 0, 3 do
            local idx = i
            local fn = function() self.menuCursor = idx; self:ActivateClearItem(idx) end
            self.clearClickCbs[i] = function() self.pendingMenuAction = fn end
        end
        self.pauseClickCbs = {}
        for i = 0, 8 do
            local idx = i
            local fn = function() self.menuCursor = idx; self:ActivatePauseItem(idx) end
            self.pauseClickCbs[i] = function() self.pendingMenuAction = fn end
        end
        local openGuideFn = function()
            Bridge.PlaySfx("SELECT")
            self.guideReturnScreen = SCR.ROLE_SELECT
            self.guidePage = 0
            self:SetScreen(SCR.ROLE_GUIDE)
        end
        self.openGuideCb = function() self.pendingMenuAction = openGuideFn end
        local startStageFn = function() self:StartSelectedStage() end
        self.startStageCb = function() self.pendingMenuAction = startStageFn end

        local skipCgFn = function()
            if self.screen == SCR.ENDING_CG and self.endingCgTimer > 0.30 then
                Bridge.PlaySfx("SELECT")
                self:EnterEndingStats()
            end
        end
        self.endingSkipCb = function() self.pendingMenuAction = skipCgFn end

        local toCredFn = function()
            if self.screen == SCR.ENDING_STATS and self.endingSettleGuard <= 0.0 then
                Bridge.PlaySfx("SELECT")
                self:EnterEndingCredits(false)
            end
        end
        self.endingToCredCb = function() self.pendingMenuAction = toCredFn end

        local jumpEndFn = function()
            if self.screen == SCR.ENDING_STATS and self.endingSettleGuard <= 0.0 then
                Bridge.PlaySfx("SELECT")
                self:EnterEndingCredits(true)
            elseif self.screen == SCR.ENDING_CREDITS and not self.endingCredDone then
                Bridge.PlaySfx("SELECT")
                self.endingCredScroll     = self.endingCredMaxScroll
                self.endingPrevCredScroll = self.endingCredScroll
                self.endingCredDone       = true
                self.endingHoldAccel      = false
                self.endingSettleGuard    = 0.25
                self.menuCursor           = 0
            end
        end
        self.endingJumpEndCb = function() self.pendingMenuAction = jumpEndFn end

        self.endingCredDownCb = function() self.endingHoldAccel = true end
        self.endingCredUpCb   = function() self.endingHoldAccel = false end
        self.endingBtnCbs = {}
        for i = 0, 3 do
            local idx = i
            local fn = function()
                if self.screen == SCR.ENDING_CREDITS and self.endingCredDone and self.endingSettleGuard <= 0.0 then
                    self.menuCursor = idx
                    self:ActivateEndingCredItem(idx)
                end
            end
            self.endingBtnCbs[i] = function() self.pendingMenuAction = fn end
        end
        return self
    end

    function Game:CountCollectedGems(lv)
        local m = self.collectedGems[lv] or 0
        local c = 0
        while m ~= 0 do
            m = m & (m - 1)
            c = c + 1
        end
        return c
    end

    function Game:GetTotalGems(lv)
        local t = self.totalGemsKnown[lv] or 0
        if t <= 0 then t = DEFAULT_LEVEL_GEMS[lv] or 0 end
        return t
    end

    function Game:IsAllGemsCollected(lv)
        local t = self:GetTotalGems(lv)
        return t > 0 and self:CountCollectedGems(lv) >= t
    end

    function Game:SyncCloudProgress()
        if not CONFIG.ENABLE_CLOUD_SAVE_SIGNALS then return end
        local clearMask, secretMask = 0, 0
        for lv = 0, M.MAX_LEVELS - 1 do
            if self.secretCleared[lv] then
                secretMask = secretMask | (1 << lv)
            end
            for r = 0, 2 do
                if self.cleared[lv][r] then
                    clearMask = clearMask | (1 << (lv * 3 + r))
                end
            end
        end
        Bridge.SendCloudProgressSignal(
            self.collectedGems[0] or 0,
            self.collectedGems[1] or 0,
            self.collectedGems[2] or 0,
            self.collectedGems[3] or 0,
            self.collectedGems[4] or 0,
            clearMask,
            secretMask
        )
    end

    function Game:ApplyCloudProgress(params)
        if type(params) ~= "table" then return end
        local function toMaskInt(v)
            if math.type and math.type(v) == "integer" then return v end
            local n = tonumber(v)
            if (not n) or (not Util.IsFinite(n)) or n == 0 then return 0 end
            if n >= 9223372036854775808.0 or n < -9223372036854775808.0 then return 0 end
            local tr = (n >= 0) and math.floor(n) or math.ceil(n)
            if math.tointeger then
                return math.tointeger(tr) or 0
            end
            return tr
        end
        local localAhead = false
        for lv = 0, 4 do
            local srvMask = toMaskInt(params[lv + 1])
            local curMask = self.collectedGems[lv] or 0
            local merged = curMask | srvMask
            self.collectedGems[lv] = merged
            if merged ~= srvMask then localAhead = true end
        end
        local srvClear = toMaskInt(params[6])
        local mergedClear = srvClear
        for lv = 0, M.MAX_LEVELS - 1 do
            for r = 0, 2 do
                local bit = 1 << (lv * 3 + r)
                if (srvClear & bit) ~= 0 then
                    self.cleared[lv][r] = true
                end
                if self.cleared[lv][r] then
                    mergedClear = mergedClear | bit
                end
            end
        end
        if mergedClear ~= srvClear then localAhead = true end

        local srvSecret = toMaskInt(params[7])
        local mergedSecret = srvSecret
        for lv = 0, M.MAX_LEVELS - 1 do
            local bit = 1 << lv
            if (srvSecret & bit) ~= 0 then
                self.secretCleared[lv] = true
            end
            if self.secretCleared[lv] then
                mergedSecret = mergedSecret | bit
            end
        end
        if mergedSecret ~= srvSecret then localAhead = true end

        Bridge.MarkCloudLoadSynced()
        -- 等待云存档期间若本地已有新进度，立即写回合并后的并集
        if localAhead then
            self:SyncCloudProgress()
        end
    end

    function Game:SetScreen(nextScr, cursor)
        local prevScr = self.screen
        if nextScr ~= SCR.LEVEL_CLEAR and nextScr ~= SCR.ENDING_STATS then
            self.showClearWonderlandTip = false
        end
        self.endingHoldAccel = false
        self.screen = nextScr
        if cursor ~= nil then self.menuCursor = cursor end
        if prevScr == SCR.EXITED and nextScr ~= SCR.EXITED then
            self.input:SetPassthrough(false)
        end
        if self.renderer and self.renderer.ready then
            self.renderer:ReleaseAllTouches()
            if nextScr ~= SCR.EXITED and self.renderer.minimized then
                self.renderer:SetMinimized(false)
            end
            self.renderer:RefreshCanvasMetrics()
            self.renderer:TrimPools(nextScr == SCR.PLAYING or nextScr == SCR.ENDING_CG, self.lang)
        end
        self.input:DetectDevice(false)
        self.input:ClearAllHeld()
        if self.started and (nextScr == SCR.TITLE or nextScr == SCR.ROLE_SELECT) and CONFIG.BGM_IDS and CONFIG.BGM_IDS.TITLE then
            Bridge.SendStageBgmSignal(CONFIG.BGM_IDS.TITLE, 0.0)
        end
    end

    function Game:EnterExitedMode()
        if self.screen == SCR.EXITED then return end
        self.exitReturnScreen = (self.screen == SCR.PLAYING) and SCR.PAUSED or self.screen
        Bridge.PlaySfx("SELECT")
        -- 仅在已通关任意一关时发送 DinoExitGame 触发胜利结算；否则仅收起界面放行穿透，避免未设状态误判成功
        if self.wonderlandCompleted then
            Bridge.SendExitGameSignal()
        end
        if self.renderer and self.renderer.ready then
            self.renderer:ReleaseAllTouches()
            self.renderer:SetMinimized(true)
            self.renderer:TrimPools(false, self.lang)
        end
        self.input:DetectDevice(false)
        self.input:ClearAllHeld()
        self.input:SetPassthrough(true)
        self.screen = SCR.EXITED
    end

    function Game:ResumeFromExited()
        Bridge.PlaySfx("SELECT")
        self.input:SetPassthrough(false)
        if self.renderer and self.renderer.ready then
            self.renderer:SetMinimized(false)
        end
        self:SetScreen(self.exitReturnScreen or SCR.TITLE, 0)
    end

    function Game:ShowBanner(txt, dur)
        self.puzzleBannerText = txt or ""
        self.puzzleBannerT = dur or 2.4
    end

    function Game:EmitBurst(x, y, col, count, useGrav)
        local n = Util.Max(1, count)
        for i = 0, n - 1 do
            local ph = Util.FastFloor((i * 64) / n) + (self.frameTick & 15)
            local vx = Util.FastCos64(ph) * (95.0 / 127.0)
            local vy = Util.FastSin64(ph) * (95.0 / 127.0) - ((useGrav ~= 0) and 45.0 or 25.0)
            self.particles:Emit(x, y, vx, vy, 0.32 + 0.03 * (i & 3), col, ((i & 1) == 1) and 3 or 2, useGrav)
        end
    end

    function Game:EmitBrickDebris(x, y, col)
        for i = 1, 4 do
            self.particles:Emit(x + DEBRIS_OX[i], y + DEBRIS_OY[i], DEBRIS_VX[i], DEBRIS_VY[i], 0.52, col, 3, 1)
        end
    end

    function Game:TriggerMicroShake(durSec, ampPx)
        if durSec > self.shakeTimer then self.shakeTimer = durSec end
        if ampPx  > self.shakeAmp   then self.shakeAmp   = ampPx  end
    end

    local function NewPreviewInput()
        local obj = { held = 0, prevHeld = 0, pressed = 0, released = 0 }
        function obj:SetMask(mask)
            self.prevHeld = self.held
            self.held     = mask or 0
            self.pressed  = self.held & (~self.prevHeld)
            self.released = (~self.held) & self.prevHeld
        end
        function obj:IsHeld(a)     return (self.held & (1 << a)) ~= 0 end
        function obj:IsPressed(a)  return (self.pressed & (1 << a)) ~= 0 end
        function obj:IsReleased(a) return (self.released & (1 << a)) ~= 0 end
        return obj
    end

    local GUIDE_DEMO_MAPS = {
        [0] = "NAME:DEMO_CLASSIC\nTHEME:0\nMAP_BEGIN\n"
            .. "#............#######\n#............#######\n#............#######\n"
            .. "#............#######\n#............#######\n#............#######\n"
            .. "#............#######\n#........*.*.#######\n#.......----.#######\n"
            .. "#............#######\n#....B?B.....#######\n#............#######\n"
            .. "#............#######\n#............#######\nGGGGGGGGGGGGGGGGGGGG\n"
            .. "####################\n####################\nMAP_END\n",
        [1] = "NAME:DEMO_DIVER\nTHEME:1\nMAP_BEGIN\n"
            .. "#............#######\n#............#######\n#............#######\n"
            .. "#............#######\n#............#######\n#............#######\n"
            .. "#..----......#######\n#............#######\n#~~~~~~~~~~~~#######\n"
            .. "#~~~~~=~~*~*~#######\n#~~~~~=~~~~~~#######\n#~~O~~=~~~O~~#######\n"
            .. "#~~~~~=~~~~~~#######\n#~~~~~=~~~~~~#######\n####################\n"
            .. "####################\n####################\nMAP_END\n",
        [2] = "NAME:DEMO_ANTIGRAV\nTHEME:2\nMAP_BEGIN\n"
            .. "####################\n####################\n#............#######\n"
            .. "#............#######\n#............#######\n#............#######\n"
            .. "#............#######\n#............#######\n#....----....#######\n"
            .. "#............#######\n#............#######\n#............#######\n"
            .. "#............#######\n#............#######\nGGGGGGGGGGGGGGGGGGGG\n"
            .. "####################\n####################\nMAP_END\n",
    }

    function Game:EnsureLivePreview(kind, lv, roleIdx)
        if not self.previewInputs then
            self.previewInputs = { [0] = NewPreviewInput(), [1] = NewPreviewInput(), [2] = NewPreviewInput() }
        end
        if not self.guideInput then
            self.guideInput = NewPreviewInput()
        end
        local effLv   = (kind == 3) and -1 or Util.Clamp(lv or 0, 0, M.MAX_LEVELS - 1)
        local effRole = (kind == 3) and Util.Clamp(roleIdx or 0, 0, 2) or -1
        if self.previewKind == kind and self.previewLevel == effLv and self.previewRole == effRole and self.map.width > 0 then
            return
        end
        self.particles:Clear()
        if kind == 1 or kind == 2 then
            local idx = effLv
            local raw = M.LEVEL_DATA[idx]
            if raw and M.LoadLevelFromMemory(raw, self.map, self.entities, 1337 + idx * 97) then
                if self.map.isBossArena then
                    self.boss:Reset(20.0 * TILE_SIZE, 8.0 * TILE_SIZE, self.map)
                    -- 预览首领稳落桥面，避免半空浮空
                    self.boss.y = self.boss.floorY - self.boss.h
                    self.boss.prevY = self.boss.y
                    self.bossPreviewDir = -1
                else
                    self.boss.active = false
                    self.boss.defeated = false
                end
                if kind == 1 then
                    local spawnY = (self.map.spawnTileY or 14) * TILE_SIZE + 2.0
                    for r = 0, 2 do
                        local d = self.previewDinos[r]
                        d:ResetAt(TITLE_START_X[r], spawnY, 1, M.ROLES[r], false)
                        d.facing = TITLE_INIT_DIR[r]
                        d.onGround = true
                        self.previewDirs[r] = TITLE_INIT_DIR[r]
                        self.previewInputs[r]:SetMask(0)
                    end
                end
            end
        elseif kind == 3 then
            local r = Util.Clamp(roleIdx or 0, 0, 2)
            local raw = GUIDE_DEMO_MAPS[r]
            if raw and M.LoadLevelFromMemory(raw, self.map, self.entities, 1337) then
                self.boss.active = false
                self.boss.defeated = false
                self.guideDir = 1
                self.guideInput:SetMask(0)
                if r == 0 then
                    self.guideDino:ResetAt(36.0, 14.0 * TILE_SIZE - 14.0, 1, M.ROLES[0], false)
                    self.guideDino.onGround = true
                elseif r == 1 then
                    self.guideDino:ResetAt(40.0, 10.5 * TILE_SIZE, 1, M.ROLES[1], false)
                    self.guideDino.inWater = true
                    self.guideDino.wasInWater = true
                else
                    self.guideDino:ResetAt(40.0, 14.0 * TILE_SIZE - 14.0, 1, M.ROLES[2], false)
                    self.guideDino.onGround = true
                end
                self.guideDino.facing = 1
            end
        end
        self.previewKind  = kind
        self.previewLevel = effLv
        self.previewRole  = effRole
    end

    function Game:StepLivePreviewTick()
        if (self.map.width or 0) <= 0 or (self.map.height or 0) <= 0 then return end
        local kind = self.previewKind
        if kind == 1 then
            Physics.StepEntities(self.entities, self.map, FIXED_DT)
            self.map:UpdateDynamicTiles(FIXED_DT)
            self.particles:Update(FIXED_DT)
            local ents = self.entities
            for r = 0, 2 do
                local d = self.previewDinos[r]
                if d.x <= 204.0 then self.previewDirs[r] = 1
                elseif d.x >= 346.0 then self.previewDirs[r] = -1 end
                local dir = self.previewDirs[r]
                local needJump = false
                for i = 1, ents.activeCount do
                    local id = ents.denseList[i]
                    if ents.kind[id] == EntKind.WALKER and (ents.flags[id] & EFlag.SQUASHED) == 0 then
                        local dx = (ents.posX[id] + ents.w[id] * 0.5) - (d.x + d.w * 0.5)
                        local dy = Util.Abs(ents.posY[id] - d.y)
                        if dy < 22.0 and ((dir > 0 and dx > -4.0 and dx < 36.0) or (dir < 0 and dx < 4.0 and dx > -36.0)) then
                            needJump = true
                            break
                        end
                    end
                end
                if (not needJump) and d.onGround and d.x > 218.0 and d.x < 332.0 and ((self.frameTick + r * 53) % 155) == 0 then
                    needJump = true
                end
                local mask = (dir > 0) and (1 << ACT.RIGHT) or (1 << ACT.LEFT)
                if (needJump and d.onGround) or ((not d.onGround) and d.vy < -40.0) then
                    mask = mask | (1 << ACT.JUMP)
                end
                self.previewInputs[r]:SetMask(mask)
                Physics.StepPlayer(d, self.previewInputs[r], M.ROLES[r], self.map, FIXED_DT)
            end
        elseif kind == 2 then
            Physics.StepEntities(self.entities, self.map, FIXED_DT)
            self.map:UpdateDynamicTiles(FIXED_DT)
            self.particles:Update(FIXED_DT)
            if self.map.isBossArena and self.boss.active then
                self.boss.prevX = self.boss.x
                self.boss.prevY = self.boss.y
                self.boss.tailPhase = (self.boss.tailPhase + 3) & 0xFFFF
                self.boss.x = self.boss.x + self.bossPreviewDir * 28.0 * FIXED_DT
                self.boss.y = self.boss.floorY - self.boss.h
                if self.boss.x <= 252.0 then self.boss.x = 252.0; self.bossPreviewDir = 1
                elseif self.boss.x >= 364.0 then self.boss.x = 364.0; self.bossPreviewDir = -1 end
                self.boss.facing = self.bossPreviewDir
            end
        elseif kind == 3 then
            local r = Util.Clamp(self.previewRole, 0, 2)
            local d = self.guideDino
            local mask = 0
            if r == 0 then
                if d.x <= 30.0 then self.guideDir = 1
                elseif d.x >= 174.0 then self.guideDir = -1 end
                mask = mask | ((self.guideDir > 0) and (1 << ACT.RIGHT) or (1 << ACT.LEFT))
                local wantJump = false
                if d.onGround and self.guideDir > 0 and d.x >= 96.0 and d.x <= 116.0 and d.y > 160.0 then
                    wantJump = true
                elseif d.onGround and self.guideDir < 0 and d.x >= 56.0 and d.x <= 72.0 and d.y > 160.0 then
                    wantJump = true
                end
                if wantJump or ((not d.onGround) and d.vy < -40.0) then
                    mask = mask | (1 << ACT.JUMP)
                end
            elseif r == 1 then
                if d.x <= 36.0 then self.guideDir = 1
                elseif d.x >= 166.0 then self.guideDir = -1 end
                mask = mask | ((self.guideDir > 0) and (1 << ACT.RIGHT) or (1 << ACT.LEFT)) | (1 << ACT.RUN)
                local targetY = 166.0 + Util.FastSin64(self.frameTick >> 1) * 0.12
                if d.y > targetY + 4.0 then mask = mask | (1 << ACT.JUMP)
                elseif d.y < targetY - 4.0 then mask = mask | (1 << ACT.DOWN) end
                if d.breath < 30.0 then d.breath = 60.0 end
                if d.waterBoosting and (self.frameTick & 3) == 0 then
                    self.particles:Emit(d.x + ((d.facing > 0) and 0.0 or 12.0), d.y + 8.0,
                        -d.facing * 28.0, -24.0, 0.30, RGB(198, 252, 255), 2, 0)
                end
            else
                if d.gravDir > 0 then
                    self.guideDir = 1
                    mask = mask | (1 << ACT.RIGHT)
                    if d.onGround and d.x >= 152.0 and d.flipCooldown <= 0.0 then
                        mask = mask | (1 << ACT.FLIP)
                    end
                else
                    self.guideDir = -1
                    mask = mask | (1 << ACT.LEFT)
                    if d.onGround and d.x <= 44.0 and d.flipCooldown <= 0.0 then
                        mask = mask | (1 << ACT.FLIP)
                    end
                end
            end
            self.guideInput:SetMask(mask)
            local pev = Physics.StepPlayer(d, self.guideInput, M.ROLES[r], self.map, FIXED_DT)
            if pev.didFlip then
                self:EmitBurst(d.x + 6.0, d.y + 7.0, RGB(72, 248, 255), 8, 0)
            end
            if pev.didBonkTile and self.map:GetBase(pev.bonkTileX, pev.bonkTileY) == Tile.QBLOCK then
                self:EmitBurst(pev.bonkTileX * TILE_SIZE + 8.0, pev.bonkTileY * TILE_SIZE + 4.0, RGB(255, 218, 76), 6, 1)
            end
            self.map:UpdateDynamicTiles(FIXED_DT)
            self.particles:Update(FIXED_DT)
        end
    end

    function Game:RenderLivePreviewWorld(clipX0, clipX1, camX, camY, demoPlayer, roleIdx, showBoss)
        local R = self.renderer
        local rIdx = Util.Clamp(roleIdx or 0, 0, 2)
        local p = demoPlayer or DUMMY_DEAD_PLAYER
        local mapW = self.map.width * TILE_SIZE
        local mapH = self.map.height * TILE_SIZE
        local cx = Util.Clamp(camX or 0.0, 0.0, Util.Max(0.0, mapW - LOGIC_W))
        local extraY = Util.Max(0.0, (R.camViewH - LOGIC_H) * 0.5)
        local cy
        if mapH <= R.camViewH then
            cy = (mapH - LOGIC_H) * 0.5
        else
            cy = Util.Clamp(camY or 0.0, extraY, mapH - LOGIC_H - extraY)
        end
        local phud = self.previewHudCache
        phud.levelIdx          = Util.Clamp(self.previewLevel >= 0 and self.previewLevel or 0, 0, M.MAX_LEVELS - 1)
        phud.roleIdx           = rIdx
        phud.hideHud           = true
        phud.bossSignDismissed = false
        phud.worldClipX0       = clipX0
        phud.worldClipX1       = clipX1
        R:DrawWorld(self.map, p, M.ROLES[rIdx], self.entities, self.particles,
            (showBoss and self.map.isBossArena and self.boss.active) and self.boss or nil,
            cx, cy, 1.0, self.frameTick, phud, self.lang)
        -- 立即清空预览裁剪边界，防止残留的 worldClipX0/X1 泄漏到终章 CG 等复用表场景
        phud.worldClipX0 = nil
        phud.worldClipX1 = nil
        return cx, cy
    end

    function Game:SnapshotInitialEnemies()
        self.initEnemies = {}
        for i = 1, self.entities.activeCount do
            local id = self.entities.denseList[i]
            self.initEnemies[i] = {
                kind = self.entities.kind[id],
                x = self.entities.homeX[id], y = self.entities.homeY[id],
                w = self.entities.w[id], h = self.entities.h[id],
                vx = self.entities.velX[id],
                timer = self.entities.timer[id] or 0.0,
            }
        end
    end

    function Game:RestoreInitialEnemies()
        self.entities:Clear()
        for i = 1, #self.initEnemies do
            local e = self.initEnemies[i]
            local nid = self.entities:Spawn(e.kind, e.x, e.y, e.w, e.h, e.vx, 0.0)
            if nid then self.entities.timer[nid] = e.timer or 0.0 end
        end
        self.chaseAnnounced = false
        self.vehicleAnnounced = false
    end

    function Game:LoadLevel(levelIdx, roleIdx, seed)
        levelIdx = Util.Clamp(levelIdx, 0, M.MAX_LEVELS - 1)
        roleIdx  = Util.Clamp(roleIdx, 0, 2)
        local raw = M.LEVEL_DATA[levelIdx]
        if not raw then return false end

        self.runSeed = (seed and seed ~= 0) and seed or 1337
        self.rng:Seed(self.runSeed)
        if not M.LoadLevelFromMemory(raw, self.map, self.entities, self.runSeed) then
            return false
        end

        self.selectedLevel = levelIdx
        self.selectedRole  = roleIdx

        local startG = 1
        local autoSwitched = false
        if self.map.initGravDir < 0 then
            if (M.ROLES[self.selectedRole].abil & Abil.kFlipGrav) ~= 0 then
                startG = -1
            else
                self.selectedRole = 2
                startG = -1
                autoSwitched = true
            end
        end

        self:SnapshotInitialEnemies()
        self.particles:Clear()

        self.cpX = self.map.spawnTileX * TILE_SIZE + 2.0
        self.cpY = self.map.spawnTileY * TILE_SIZE + 2.0
        self.cpGravDir = startG
        self.player:ResetAt(self.cpX, self.cpY, self.cpGravDir, M.ROLES[self.selectedRole], false)
        self.puzzleBannerT = 0.0

        if self.map.isBossArena then
            self.boss:Reset(20.0 * TILE_SIZE, 8.0 * TILE_SIZE, self.map)
            self.bossGhostHp = self.boss.maxHp
            self:ShowBanner(M.Tr(self.lang, "BANNER_BOSS_IN"), 3.2)
        else
            self.boss.active = false
            self.boss.defeated = false
            self.bossGhostHp = 0.0
            if autoSwitched then
                Bridge.PlaySfx("FLIP")
                self:EmitBurst(self.cpX + 6, self.cpY + 7, M.DINO_PAL[2].highlight, 12, 0)
                self:ShowBanner(M.Tr(self.lang, "BANNER_AUTO_AG"), 3.8)
            end
        end

        self.previewKind = 0
        self.previewLevel = -1
        self.previewRole = -1
        self.bossGhostDelay = 0.0
        self.shakeTimer = 0.0
        self.shakeAmp = 0.0

        self.camera:SetViewport(self.renderer.camViewW, self.renderer.camViewH)
        self.camera:SnapTo(self.player.x + self.player.w * 0.5, self.player.y + self.player.h * 0.5, self.map, self.player.gravDir)
        self.respawnTimer      = 0.0
        self.roleSwapCooldown  = 0.0
        self.levelTimeSec      = 0.0
        self.levelTicks        = 0
        self.showcaseBannerT   = 0.0
        self.checkpointBannerT = 0.0
        self.showcaseTriggered = false
        self.activeSignIdx     = -1
        self.bossSignSeen      = false
        self.bossSignDismissed = false
        self.bossSignTimer     = 0.0
        self.clearedViaSecret  = false
        self.chaseAnnounced    = false
        self.vehicleAnnounced  = false
        self.gemsInRun         = 0
        self.totalGemsKnown[levelIdx] = self.map.totalGems or (DEFAULT_LEVEL_GEMS[levelIdx] or 0)
        self:UpdateSignProximity()
        if CONFIG.BGM_IDS and CONFIG.BGM_IDS.LEVELS then
            local lvBgm = CONFIG.BGM_IDS.LEVELS[levelIdx]
            if lvBgm and lvBgm > 0 then
                Bridge.SendStageBgmSignal(lvBgm, 0.0)
            end
        end
        return true
    end

    function Game:SwitchRoleAnytime(newRoleIdx)
        newRoleIdx = Util.Clamp(newRoleIdx, 0, 2)
        local deny = Physics.EvaluateRoleSwap(self.player, self.map, self.selectedRole, newRoleIdx, self.roleSwapCooldown)
        if deny ~= SwapDeny.OK then
            if deny ~= SwapDeny.SAME_ROLE then
                Bridge.PlaySfx("SELECT")
                if deny == SwapDeny.COOLDOWN then
                    self:ShowBanner(string.format(M.Tr(self.lang, "BANNER_SWAP_CD"), self.roleSwapCooldown), 1.4)
                elseif deny == SwapDeny.MIDAIR then
                    self:ShowBanner(M.Tr(self.lang, "BANNER_SWAP_AIR"), 1.8)
                elseif deny == SwapDeny.IN_WATER then
                    self:ShowBanner(M.Tr(self.lang, "BANNER_SWAP_WTR"), 2.0)
                elseif deny == SwapDeny.INVERTED_GRAV then
                    self:ShowBanner(M.Tr(self.lang, "BANNER_SWAP_INV"), 2.4)
                end
            end
            return
        end

        self.selectedRole = newRoleIdx
        self.roleSwapCooldown = PhysConst.ROLE_SWAP_COOLDOWN
        local r = M.ROLES[self.selectedRole]
        if r.breathMax > 0.0 and self.player.breath > r.breathMax then
            self.player.breath = r.breathMax
        end
        self.player.tailExcite = 18
        Bridge.PlaySfx("FLIP")
        self:EmitBurst(self.player.x + 6, self.player.y + 7, M.DINO_PAL[r.styleId].highlight, 10, 0)
    end

    function Game:HandleTileActionResult(res, fx, fy)
        local pal = M.THEMES[self.map.themeId] or M.THEMES[0]
        if res == 1 then
            Bridge.PlaySfx("BRICK_BREAK")
            self:EmitBrickDebris(fx, fy, pal.brickMain)
            self:TriggerMicroShake(0.09, 1.2)
        elseif res == 2 then
            local hadWeapon = self.player.hasWeapon
            self.player.hasWeapon = true
            self.player.weaponCooldown = 0.0
            self:EmitBurst(fx, fy - 10, RGB(255, 198, 48), 10, 1)
            if not hadWeapon then
                Bridge.PlaySfx("CHECKPOINT")
                self:ShowBanner(M.Tr(self.lang, self.input.showTouchPad and "BANNER_WEAPON_M" or "BANNER_WEAPON"), 2.6)
            else
                Bridge.PlaySfx("SELECT")
            end
        elseif res == 3 then
            Bridge.PlaySfx("SWITCH")
            self:EmitBurst(fx, fy, RGB(72, 248, 128), 10, 0)
        elseif res == 4 then
            Bridge.PlaySfx("SELECT")
        elseif res == 5 then
            Bridge.PlaySfx("SPLASH")
            self:EmitBurst(fx, fy, RGB(72, 232, 255), 12, 0)
            self:ShowBanner(M.Tr(self.lang, self.map.floodActive and "BANNER_VALVE_ON" or "BANNER_VALVE_OFF"), 2.4)
        elseif res == 6 then
            Bridge.PlaySfx("WIN")
            self:EmitBurst(fx, fy, RGB(255, 232, 78), 14, 0)
            self:ShowBanner(M.Tr(self.lang, "BANNER_PUZ_OK"), 2.8)
        elseif res == 7 then
            Bridge.PlaySfx("HURT")
            self:EmitBurst(fx, fy, M.HAZARD.FILL, 8, 0)
            self:ShowBanner(M.Tr(self.lang, "BANNER_SEQ_ERR"), 2.2)
        elseif res == 8 then
            Bridge.PlaySfx("SWITCH")
            self:EmitBurst(fx, fy, RGB(255, 148, 62), 10, 0)
            self:ShowBanner(M.Tr(self.lang, "BANNER_CRYSTAL"), 2.4)
        elseif res == 9 then
            Bridge.PlaySfx("SWITCH")
            self:EmitBurst(fx, fy, RGB(72, 238, 255), 10, 0)
            self:ShowBanner(M.Tr(self.lang, self.map.toggleChannelB and "BANNER_TOG_A" or "BANNER_TOG_B"), 2.2)
        end
    end

    function Game:KillPlayer()
        if not self.player.alive then return end
        self.player.alive = false
        self.player.hp = 0
        self.respawnTimer = 0.55
        -- 冻结插值基准，防止 0.55s 死亡停顿期间镜头与实体 60Hz 锯齿抖动
        self.camera.prevX = self.camera.x
        self.camera.prevY = self.camera.y
        self.player.prevX = self.player.x
        self.player.prevY = self.player.y
        local ents = self.entities
        for i = 1, ents.activeCount do
            local id = ents.denseList[i]
            ents.prevX[id] = ents.posX[id]
            ents.prevY[id] = ents.posY[id]
        end
        Bridge.PlaySfx("HURT")
        self:EmitBurst(self.player.x + 6, self.player.y + 7, M.DINO_PAL[M.ROLES[self.selectedRole].styleId].body, 14, 1)
    end

    function Game:DamagePlayer(amount, knockDirX)
        if (not self.player.alive) or self.player.invulnTimer > 0.0 then return end
        self.player.hp = self.player.hp - amount
        Bridge.PlaySfx("HURT")
        self:EmitBurst(self.player.x + 6, self.player.y + 7, M.HAZARD.FILL, 8, 1)
        if self.player.hp <= 0 then
            self:KillPlayer()
        else
            self.player.invulnTimer = PhysConst.INVULN_TIME
            self.player.vx = knockDirX * 140.0
            self.player.vy = -self.player.gravDir * 210.0
            self.player.onGround = false
        end
    end

    function Game:HandleBossPhaseEvents(bev)
        if not bev then return end
        if bev.didShiftPhase2 then
            Bridge.PlaySfx("SPLASH")
            self:EmitBurst(self.boss.x + 17, self.boss.y + 17, RGB(72, 238, 255), 16, 1)
            self:ShowBanner(M.Tr(self.lang, "BANNER_BOSS_P2"), 3.2)
        end
        if bev.didShiftPhase3 then
            Bridge.PlaySfx("FLIP")
            self:EmitBurst(self.boss.x + 17, self.boss.y + 17, RGB(255, 82, 168), 18, 1)
            self:ShowBanner(M.Tr(self.lang, "BANNER_BOSS_P3"), 3.4)
        end
    end

    function Game:UpdateSignProximity()
        local signs = self.map.signs
        if (not signs) or #signs == 0 then
            self.activeSignIdx = -1
            return
        end
        if self.map.isBossArena then
            -- 第 6 关告示牌仅提示一次：离开或满 5.5 秒后永久关闭
            if self.bossSignDismissed then
                self.activeSignIdx = -1
            else
                local found = self.map:FindNearbySign(
                    self.player.x + self.player.w * 0.5,
                    self.player.y + self.player.h * 0.5,
                    self.activeSignIdx
                )
                if found >= 0 then
                    self.bossSignSeen = true
                    self.activeSignIdx = found
                else
                    if self.bossSignSeen then
                        self.bossSignDismissed = true
                    end
                    self.activeSignIdx = -1
                end
            end
        else
            self.activeSignIdx = self.map:FindNearbySign(
                self.player.x + self.player.w * 0.5,
                self.player.y + self.player.h * 0.5,
                self.activeSignIdx
            )
        end
    end

    function Game:RespawnAtCheckpoint(keepWeapon)
        local prevWpn = keepWeapon and self.player.hasWeapon
        local g = self.cpGravDir
        if g < 0 and (M.ROLES[self.selectedRole].abil & Abil.kFlipGrav) == 0 then g = 1 end
        self.player:ResetAt(self.cpX, self.cpY, g, M.ROLES[self.selectedRole], prevWpn)
        self.player.invulnTimer = 1.0
        self.roleSwapCooldown = 0.0
        if self.map.isBossArena then
            if M.LoadLevelFromMemory(M.LEVEL_DATA[self.selectedLevel], self.map, self.entities, self.runSeed) then
                self:SnapshotInitialEnemies()
            else
                self:RestoreInitialEnemies()
            end
            self.boss:Reset(20.0 * TILE_SIZE, 8.0 * TILE_SIZE, self.map)
            self.bossGhostHp = self.boss.maxHp
        else
            -- 若复活点在延迟踏板前方，复位倒计时与延迟门，确保追击者回笼且可完整重玩倒计时机制
            if self.map.delayTriggered or self.map.delayCompleted then
                local cpTx = math.floor(self.cpX / TILE_SIZE)
                local padAhead = false
                for ty = 0, self.map.height - 1 do
                    for tx = cpTx + 1, self.map.width - 1 do
                        if self.map:GetBase(tx, ty) == Tile.DELAY_PAD then
                            padAhead = true
                            break
                        end
                    end
                    if padAhead then break end
                end
                if padAhead then
                    self.map.delayTriggered = false
                    self.map.delayCompleted = false
                    self.map.delayTimer = 0.0
                    for ty = 0, self.map.height - 1 do
                        for tx = 0, self.map.width - 1 do
                            if self.map:GetBase(tx, ty) == Tile.DELAY_PAD then
                                self.map.dynState[self.map:Index(tx, ty)] = Dyn.INTACT
                            end
                        end
                    end
                    self.map.visualVersion = self.map.visualVersion + 1
                end
            end
            self:RestoreInitialEnemies()
        end
        self.bossGhostDelay = 0.0
        self.shakeTimer = 0.0
        self.shakeAmp = 0.0
        self.camera:SetViewport(self.renderer.camViewW, self.renderer.camViewH)
        self.camera:SnapTo(self.player.x + self.player.w * 0.5, self.player.y + self.player.h * 0.5, self.map, self.player.gravDir)
        self:UpdateSignProximity()
        self:EmitBurst(self.cpX + 6, self.cpY + 7, RGB(120, 255, 180), 8, 0)
    end

    function Game:CompleteStage(viaSecret)
        self.clearedViaSecret = viaSecret
        self.cleared[self.selectedLevel][self.selectedRole] = true
        local firstClear = not self.wonderlandCompleted
        self.wonderlandCompleted = true
        self.showClearWonderlandTip = firstClear
        if viaSecret then self.secretCleared[self.selectedLevel] = true end
        local prevBest = self.bestTicks[self.selectedLevel][self.selectedRole]
        if prevBest == 0 or self.levelTicks < prevBest then
            self.bestTicks[self.selectedLevel][self.selectedRole] = self.levelTicks
        end
        Bridge.PlaySfx("WIN")
        Bridge.SendStageClearSignal(self.selectedLevel, self.selectedRole, self.levelTimeSec, self.gemsInRun, viaSecret, self.map.isBossArena)
        self:SyncCloudProgress()
        if self.map.isBossArena then
            self:EnterEndingCg()
        else
            self:SetScreen(SCR.LEVEL_CLEAR, 0)
        end
    end

    function Game:EndingGroundY()
        local R = self.renderer
        return (R and R.ready and R.safeY1 or LOGIC_H) - 34.0
    end

    function Game:EnterEndingCg()
        self.endingCgTimer        = 0.0
        self.endingFwTimer        = 0.0
        self.endingCredScroll     = 0.0
        self.endingPrevCredScroll = 0.0
        self.endingSettleGuard    = 0.0
        self.endingAct2           = false
        self.endingFlipDone       = false
        self.endingCredDone       = false
        self.endingHoldAccel      = false
        self.endingBurstMask      = 1
        self.endingFwIdx          = 0
        self.boss.active          = true
        self.boss.defeated        = true
        self.boss.hurtTimer       = 1.15
        self.boss.vx, self.boss.vy = 0.0, 0.0
        self.boss.prevX, self.boss.prevY = self.boss.x, self.boss.y
        -- 清除踩击击杀残留的无敌闪烁，并锁定镜头/主角/实体插值基准避免第 1 幕 60Hz 抖动
        self.player.invulnTimer   = 0.0
        self.player.prevX, self.player.prevY = self.player.x, self.player.y
        self.camera.prevX, self.camera.prevY = self.camera.x, self.camera.y
        self.shakeTimer = 0.45
        self.shakeAmp   = 3.5
        local ents = self.entities
        local i = 1
        while i <= ents.activeCount do
            local id = ents.denseList[i]
            if ents.kind[id] == EntKind.BOSS_SHOT or ents.kind[id] == EntKind.PLAYER_SHOT then
                ents:Despawn(id)
            else
                ents.prevX[id] = ents.posX[id]
                ents.prevY[id] = ents.posY[id]
                i = i + 1
            end
        end
        self:EmitBurst(self.boss.x + 17.0, self.boss.y + 14.0, RGB(255, 226, 92), 16, 1)
        self:SetScreen(SCR.ENDING_CG, 0)
    end

    function Game:PrepareEndingMeadow()
        local groundY = self:EndingGroundY()
        local cx = LOGIC_W * 0.5
        if not self.endingAct2 then
            self.endingAct2 = true
            self.endingFlipDone = true
            self.particles:Clear()
            if self.started and CONFIG.BGM_IDS and CONFIG.BGM_IDS.TITLE then
                Bridge.SendStageBgmSignal(CONFIG.BGM_IDS.TITLE, 0.0)
            end
        end
        local tx = { [0] = cx - 44.0, [1] = cx - 7.0, [2] = cx + 30.0 }
        for r = 0, 2 do
            self.endingDinoX[r]       = tx[r]
            self.endingDinoY[r]       = groundY - 15.0
            self.endingDinoVx[r]      = 0.0
            self.endingDinoVy[r]      = 0.0
            self.endingDinoArrived[r] = true
            self.endingDinoOnGnd[r]   = true
            self.endingDinoGrav[r]    = 1
            self.endingDinoFace[r]    = (r == 2) and -1 or 1
            self.endingDinoStunt[r]   = 2
        end
    end

    function Game:EnterEndingStats()
        self:PrepareEndingMeadow()
        self.endingSettleGuard = 0.18
        self:SetScreen(SCR.ENDING_STATS, 0)
    end

    function Game:EnterEndingCredits(jumpToEnd)
        self:PrepareEndingMeadow()
        self.endingCredScroll     = jumpToEnd and self.endingCredMaxScroll or 0.0
        self.endingPrevCredScroll = self.endingCredScroll
        self.endingCredDone       = jumpToEnd and true or false
        self.endingSettleGuard    = 0.25
        self:SetScreen(SCR.ENDING_CREDITS, 0)
    end

    function Game:StepEndingCelebration(groundY)
        local R = self.renderer
        local vx0 = (R and R.ready) and R.viewX0 or 0.0
        local vw  = (R and R.ready) and R.viewW or LOGIC_W
        local cx = LOGIC_W * 0.5
        local tx0, tx1, tx2 = cx - 44.0, cx - 7.0, cx + 30.0
        local landY = groundY - 15.0
        local GRAV = 680.0

        for r = 0, 2 do
            local targetX = (r == 0) and tx0 or ((r == 1) and tx1 or tx2)
            local dx = targetX - self.endingDinoX[r]
            local adx = Util.Abs(dx)
            if (not self.endingDinoArrived[r]) and adx <= 1.2 and self.endingDinoOnGnd[r] and self.endingDinoGrav[r] > 0 then
                self.endingDinoArrived[r] = true
                self.endingDinoX[r] = targetX
                self.endingDinoVx[r] = 0.0
                self.endingDinoVy[r] = 0.0
                self.endingDinoFace[r] = (r == 2) and -1 or 1
                self.endingDinoStunt[r] = 2
            end

            if not self.endingDinoArrived[r] then
                local dir = (dx >= 0.0) and 1.0 or -1.0
                local maxSpd = (r == 1) and 156.0 or ((r == 2) and 148.0 or 138.0)
                local desiredVx = (adx < 34.0) and (dir * Util.Max(26.0, maxSpd * (adx / 34.0))) or (dir * maxSpd)
                local accel = self.endingDinoOnGnd[r] and 540.0 or 260.0
                local curVx = self.endingDinoVx[r]
                if curVx < desiredVx then curVx = Util.Min(desiredVx, curVx + accel * FIXED_DT)
                else curVx = Util.Max(desiredVx, curVx - accel * FIXED_DT) end
                self.endingDinoVx[r] = curVx
                self.endingDinoFace[r] = (dir >= 0.0) and 1 or -1

                if self.endingDinoStunt[r] == 0 and self.endingDinoOnGnd[r] and adx < 145.0 and adx > 42.0 then
                    self.endingDinoStunt[r] = 1
                    self.endingDinoOnGnd[r] = false
                    self.endingDinoVy[r] = (r == 0) and -195.0 or ((r == 1) and -215.0 or -210.0)
                    if r == 2 then self.endingDinoFlipT = 0.0 end
                end
                if r == 2 and self.endingDinoStunt[2] == 1 and (not self.endingDinoOnGnd[2]) then
                    self.endingDinoFlipT = self.endingDinoFlipT + FIXED_DT
                    if (not self.endingFlipDone) and self.endingDinoFlipT >= 0.14 then
                        self.endingFlipDone = true
                        self.endingDinoGrav[2] = -1
                        self.endingDinoVy[2] = -36.0
                        Bridge.PlaySfx("FLIP")
                        self:EmitBurst(self.endingDinoX[2] + 7.0, self.endingDinoY[2] + 7.0, RGB(188, 128, 255), 10, 0)
                    elseif self.endingDinoGrav[2] < 0 and self.endingDinoFlipT >= 0.30 then
                        self.endingDinoGrav[2] = 1
                        self.endingDinoStunt[2] = 2
                    end
                end
            else
                -- 到位后及统计/鸣谢页安静站稳草坪轻摆尾巴，不再乱跳或转向
                self.endingDinoX[r] = targetX
                self.endingDinoY[r] = landY
                self.endingDinoVx[r] = 0.0
                self.endingDinoVy[r] = 0.0
                self.endingDinoOnGnd[r] = true
                self.endingDinoGrav[r] = 1
                self.endingDinoFace[r] = (r == 2) and -1 or 1
            end

            self.endingDinoX[r] = self.endingDinoX[r] + self.endingDinoVx[r] * FIXED_DT
            if not self.endingDinoOnGnd[r] then
                self.endingDinoVy[r] = self.endingDinoVy[r] + self.endingDinoGrav[r] * GRAV * FIXED_DT
                self.endingDinoY[r]  = self.endingDinoY[r] + self.endingDinoVy[r] * FIXED_DT
                if self.endingDinoGrav[r] > 0 and self.endingDinoY[r] >= landY then
                    self.endingDinoY[r] = landY
                    self.endingDinoVy[r] = 0.0
                    self.endingDinoOnGnd[r] = true
                    if self.endingDinoStunt[r] == 1 then
                        self.endingDinoStunt[r] = 2
                        self.particles:Emit(self.endingDinoX[r] + 4.0, landY + 14.0, -18.0, -24.0, 0.24, RGB(186, 214, 168), 2, 0)
                        self.particles:Emit(self.endingDinoX[r] + 10.0, landY + 14.0, 18.0, -24.0, 0.24, RGB(186, 214, 168), 2, 0)
                    end
                end
                if self.endingDinoY[r] < 48.0 then
                    self.endingDinoY[r] = 48.0
                    self.endingDinoGrav[r] = 1
                end
            else
                self.endingDinoY[r] = landY
                self.endingDinoVy[r] = 0.0
            end

            if Util.Abs(self.endingDinoVx[r]) > 6.0 then
                self.endingDinoWalkPh[r] = (self.endingDinoWalkPh[r] + 6) & 63
            end
        end

        local allowFw = (self.screen ~= SCR.ENDING_CG) or (self.endingCgTimer >= 3.80)
        if allowFw then
            self.endingFwTimer = self.endingFwTimer - FIXED_DT
            if self.endingFwTimer <= 0.0 then
                self.endingFwTimer = (self.screen == SCR.ENDING_CG) and 0.56 or 1.05
                local idx = (self.endingFwIdx % 5) + 1
                local col = ENDING_FW_COLS[(self.endingFwIdx % 4) + 1]
                self.endingFwIdx = self.endingFwIdx + 1
                local fx = vx0 + vw * ENDING_FW_FRAC_X[idx]
                local fy = ENDING_FW_Y[idx]
                self:EmitBurst(fx, fy, col, 14, 1)
                if self.screen == SCR.ENDING_CG then Bridge.PlaySfx("GEM") end
            end
        end
        self.particles:Update(FIXED_DT)
    end

    function Game:ActivateEndingCredItem(idx)
        Bridge.PlaySfx("SELECT")
        if idx == 0 then
            self:EnterExitedMode()
        elseif idx == 1 then
            if self:LoadLevel(0, self.selectedRole, self.runSeed + 17) then
                self:SetScreen(SCR.PLAYING)
            end
        elseif idx == 2 then
            if self:LoadLevel(5, self.selectedRole, self.runSeed) then
                self:SetScreen(SCR.PLAYING)
            end
        else
            self:SetScreen(SCR.ROLE_SELECT, 0)
        end
    end

    function Game:StepGameplayTick(directPick)
        self.frameTick = self.frameTick + 1
        if self.showcaseBannerT > 0.0 then self.showcaseBannerT = Util.Max(0.0, self.showcaseBannerT - FIXED_DT) end
        if self.checkpointBannerT > 0.0 then self.checkpointBannerT = Util.Max(0.0, self.checkpointBannerT - FIXED_DT) end
        if self.puzzleBannerT > 0.0 then self.puzzleBannerT = Util.Max(0.0, self.puzzleBannerT - FIXED_DT) end
        if self.roleSwapCooldown > 0.0 then self.roleSwapCooldown = Util.Max(0.0, self.roleSwapCooldown - FIXED_DT) end
        -- 第 6 关告示牌展示满 5.5 秒后永久关闭，避免遮挡首领战视野
        if self.map.isBossArena and self.bossSignSeen and (not self.bossSignDismissed) and self.activeSignIdx >= 0 then
            self.bossSignTimer = self.bossSignTimer + FIXED_DT
            if self.bossSignTimer >= 5.5 then
                self.bossSignDismissed = true
                self.activeSignIdx = -1
            end
        end

        if not self.player.alive then
            self.camera.prevX = self.camera.x
            self.camera.prevY = self.camera.y
            self.player.prevX = self.player.x
            self.player.prevY = self.player.y
            local ents = self.entities
            for i = 1, ents.activeCount do
                local id = ents.denseList[i]
                ents.prevX[id] = ents.posX[id]
                ents.prevY[id] = ents.posY[id]
            end
            self.particles:Update(FIXED_DT)
            self.respawnTimer = self.respawnTimer - FIXED_DT
            if self.respawnTimer <= 0.0 then self:RespawnAtCheckpoint(true) end
            return
        end

        if directPick >= 0 and directPick < 3 then
            self:SwitchRoleAnytime(directPick)
        elseif self.input:IsPressed(ACT.SWITCH_ROLE) then
            self:SwitchRoleAnytime((self.selectedRole + 1) % 3)
        end

        self.levelTimeSec = self.levelTimeSec + FIXED_DT
        self.levelTicks = self.levelTicks + 1
        local role = M.ROLES[self.selectedRole]

        if self.map:UpdateDynamicTiles(FIXED_DT) then
            Bridge.PlaySfx("WIN")
            self:ShowBanner(M.Tr(self.lang, "BANNER_DEL_OPEN"), 2.2)
        end

        local ev = Physics.StepPlayer(self.player, self.input, role, self.map, FIXED_DT)
        if ev.hitWaterReset then
            Bridge.PlaySfx("SPLASH")
            self:EmitBurst(self.player.x + 6, self.player.y + 7, RGB(110, 232, 255), 12, 1)
            self:RespawnAtCheckpoint(true)
            self:ShowBanner(M.Tr(self.lang, "BANNER_WATER_RST"), 2.4)
            return
        end

        if self.player.waterBoosting and (self.frameTick & 3) == 0 then
            self.particles:Emit(self.player.x + ((self.player.facing > 0) and 0.0 or 12.0),
                self.player.y + 8.0, -self.player.facing * 28.0, -24.0, 0.30, RGB(198, 252, 255), 2, 0)
        end
        if ev.didJump then Bridge.PlaySfx("JUMP") end
        if ev.didFlip then Bridge.PlaySfx("FLIP"); self:EmitBurst(self.player.x + 6, self.player.y + 7, RGB(72, 248, 255), 8, 0) end
        if ev.didEnterWater or ev.didExitWater then Bridge.PlaySfx("SPLASH"); self:EmitBurst(self.player.x + 6, self.player.y + 7, RGB(140, 240, 255), 8, 1) end
        if ev.didRefillBubble then Bridge.PlaySfx("BUBBLE"); self:EmitBurst(self.player.x + 6, self.player.y + 4, RGB(200, 252, 255), 6, 0) end
        if ev.didShoot then
            local sx = self.player.x + ((self.player.facing > 0) and (self.player.w + 1.0) or -9.0)
            local sy = self.player.y + 3.0
            self.entities:Spawn(EntKind.PLAYER_SHOT, sx, sy, 8.0, 8.0, self.player.facing * 255.0, 0.0)
            Bridge.PlaySfx("JUMP")
            self:EmitBurst(sx + 4, sy + 4, RGB(255, 192, 52), 5, 0)
        end
        if ev.didShootCooldownWarn then Bridge.PlaySfx("SELECT") end
        if ev.didStepDelayPad then
            self.map:TriggerDelayPad(ev.delayPadX, ev.delayPadY)
            Bridge.PlaySfx("SWITCH")
            self:ShowBanner(M.Tr(self.lang, "BANNER_DEL_START"), 2.0)
        end
        if ev.didSuffocateDmg then
            self:DamagePlayer(1, 0.0)
            if not self.player.alive then return end
        end
        if ev.hitLethalSpike or ev.fellOutOfWorld then self:KillPlayer(); return end

        if ev.didBonkTile then
            local r = self.map:TriggerTileAction(ev.bonkTileX, ev.bonkTileY, role.abil, self.player.gravDir, false)
            self:HandleTileActionResult(r, ev.bonkTileX * TILE_SIZE + 8, ev.bonkTileY * TILE_SIZE + 8)
        end
        if ev.didTouchCeilSw then
            local r = self.map:TriggerTileAction(ev.ceilSwX, ev.ceilSwY, role.abil, self.player.gravDir, false)
            self:HandleTileActionResult(r, ev.ceilSwX * TILE_SIZE + 8, ev.ceilSwY * TILE_SIZE + 12)
        end

        local trigEps = 0.01
        local x0 = math_floor((self.player.x + trigEps) * INV_TILE)
        local x1 = math_floor((self.player.x + self.player.w - trigEps) * INV_TILE)
        local y0 = math_floor((self.player.y + trigEps) * INV_TILE)
        local y1 = math_floor((self.player.y + self.player.h - trigEps) * INV_TILE)
        for ty = y0, y1 do
            for tx = x0, x1 do
                if self.map:InBounds(tx, ty) then
                    local gemIdx = self.map:CollectGem(tx, ty)
                    if gemIdx >= 0 and self.player.alive then
                        self.gemsInRun = self.gemsInRun + 1
                        if gemIdx < 64 then
                            local lv = self.selectedLevel
                            local prevMask = self.collectedGems[lv] or 0
                            local nextMask = prevMask | (1 << gemIdx)
                            if nextMask ~= prevMask then
                                self.collectedGems[lv] = nextMask
                                self:SyncCloudProgress()
                            end
                        end
                        self.player.tailExcite = 16
                        Bridge.PlaySfx("GEM")
                        local gx = tx * TILE_SIZE + 8
                        local gy = ty * TILE_SIZE + 8
                        self.particles:Emit(gx, gy - 2, -26.0, -54.0, 0.28, RGB(255, 244, 152), 2, 0)
                        self.particles:Emit(gx, gy - 2,  26.0, -54.0, 0.28, RGB(255, 224, 72),  2, 0)
                        self.particles:Emit(gx, gy - 4,   0.0, -68.0, 0.32, RGB(255, 255, 232), 2, 0)
                    end
                    local t = self.map:GetBase(tx, ty)
                    if t == Tile.CHECKPOINT and self.player.alive and self.map:GetDyn(tx, ty) ~= Dyn.SPENT then
                        self.map:SetDyn(tx, ty, Dyn.SPENT)
                        self.cpX = tx * TILE_SIZE + 2.0
                        self.cpY = ty * TILE_SIZE + 2.0
                        self.cpGravDir = (self.player.gravDir < 0 and (M.ROLES[self.selectedRole].abil & Abil.kFlipGrav) ~= 0) and -1 or 1
                        self.checkpointBannerT = 2.2
                        self.player.hp = self.player.maxHp
                        self.player.tailExcite = 24
                        Bridge.PlaySfx("CHECKPOINT")
                        self:EmitBurst(self.cpX + 6, self.cpY + 6, RGB(72, 248, 128), 10, 0)
                    elseif t == Tile.SHOWCASE and not self.showcaseTriggered then
                        self.showcaseTriggered = true
                        self.showcaseBannerT = 2.6
                    elseif (t == Tile.GOAL or t == Tile.SECRET_GOAL) and self.player.alive then
                        -- 要求整身位于下方平台 (tx, ty+1) 上表面一侧，防止反重力恐龙在平台下表面误触通关门
                        local platTopY = (ty + 1) * TILE_SIZE
                        local pCx = self.player.x + self.player.w * 0.5
                        local pCy = self.player.y + self.player.h * 0.5
                        local hasPlatBelow = self.map:IsOneWay(tx, ty + 1) or self.map:IsSolidFor(tx, ty + 1, role.abil, 1)
                        local onUpperSide = (self.player.y + self.player.h <= platTopY + 1.0)
                            and (pCy >= ty * TILE_SIZE - 12.0) and (pCy <= platTopY - 2.0)
                            and (pCx >= tx * TILE_SIZE + 1.0) and (pCx <= (tx + 1) * TILE_SIZE - 1.0)
                        local underPlatBlocked = hasPlatBelow and (
                            (self.player.y >= platTopY - 1.0)
                            or (self.player.gravDir < 0 and self.player.prevY >= platTopY - 1.0)
                        )
                        if onUpperSide and (not underPlatBlocked) then
                            self:CompleteStage(t == Tile.SECRET_GOAL)
                            return
                        end
                    end
                end
            end
        end

        -- 追击者唤醒：被大门关押的追击者在开锁瞬间咆哮唤醒；无门追击者在玩家进入同层走廊时唤醒
        local ents = self.entities
        local map  = self.map
        local p    = self.player
        local eDense, eKind, eFlags = ents.denseList, ents.kind, ents.flags
        local ePosX, ePosY, eW, eH  = ents.posX, ents.posY, ents.w, ents.h
        local eVelX, eHomeX, eHomeY, eTimer = ents.velX, ents.homeX, ents.homeY, ents.timer
        for i = 1, ents.activeCount do
            local id = eDense[i]
            if eKind[id] == EntKind.CHASER and (eFlags[id] & EFlag.ACTIVE_MECH) == 0
                and ePosX[id] <= eHomeX[id] + 4.0
                and p.x < eHomeX[id] + 44.0 * TILE_SIZE then
                local homeTx = math_floor((eHomeX[id] + eW[id] * 0.5) * INV_TILE)
                local homeTy = math_floor((eHomeY[id] + eH[id] * 0.5) * INV_TILE)
                local hasFrontGate = false
                local frontGateClosed = false
                for dx = 1, 6 do
                    for dy = -1, 0 do
                        local gt = map:GetBase(homeTx + dx, homeTy + dy)
                        if gt == Tile.GATE_PUZZLE or gt == Tile.GATE or gt == Tile.GATE_B then
                            hasFrontGate = true
                            if map:IsSolidFor(homeTx + dx, homeTy + dy, 0, 1) then frontGateClosed = true end
                        end
                    end
                end
                local shouldWake = false
                if hasFrontGate then
                    -- 仅当玩家仍在关门前的追击段内时唤醒，避免通过后方检查点重生时在屏幕外误触发
                    shouldWake = (not frontGateClosed) and (p.x < eHomeX[id] + 44.0 * TILE_SIZE)
                else
                    shouldWake = (p.x > eHomeX[id] + 56.0
                        and p.x < eHomeX[id] + 30.0 * TILE_SIZE
                        and math_abs(p.y - eHomeY[id]) < 48.0)
                end
                if shouldWake then
                    eFlags[id] = eFlags[id] | EFlag.ACTIVE_MECH
                    eTimer[id] = 0.0
                    if not self.chaseAnnounced then
                        self.chaseAnnounced = true
                        self:TriggerMicroShake(0.28, 2.5)
                        Bridge.PlaySfx("BRICK_BREAK")
                        self:ShowBanner(M.Tr(self.lang, "BANNER_CHASE"), 2.8)
                    end
                end
            end
        end

        local pHits = Physics.StepEntities(ents, map, FIXED_DT, p)
        for h = 1, #pHits do
            local r = map:TriggerTileAction(pHits[h].tx, pHits[h].ty, role.abil, p.gravDir, true)
            self:HandleTileActionResult(r, pHits[h].tx * TILE_SIZE + 8, pHits[h].ty * TILE_SIZE + 8)
        end

        if self.boss.active then
            local bev = self.boss:StepAI(p, self.input, role, map, ents, self.rng, FIXED_DT)
            self:HandleBossPhaseEvents(bev)
        end

        local stompedThisTick = false
        local preStompVy = p.vy
        local i = 1
        while i <= ents.activeCount and p.alive do
            local id = eDense[i]
            local desp = false
            if (eFlags[id] & EFlag.SQUASHED) == 0 then
                local ex, ey, ew, eh = ePosX[id], ePosY[id], eW[id], eH[id]
                local k = eKind[id]

                if k == EntKind.FLOAT_RAFT or k == EntKind.VEHICLE then
                    local landedOnSurf = false
                    if p.gravDir > 0 and p.vy >= -10.0 and (p.x + p.w > ex + 2.0) and (p.x < ex + ew - 2.0)
                        and (p.prevY + p.h <= ey + 6.0) and (p.y + p.h >= ey - 2.0) then
                        p.y = ey - p.h; p.vy = 0.0; p.onGround = true; p.airFlipReady = true
                        landedOnSurf = true
                    elseif p.gravDir < 0 and p.vy <= 10.0 and (p.x + p.w > ex + 2.0) and (p.x < ex + ew - 2.0)
                        and (p.prevY >= ey + eh - 6.0) and (p.y <= ey + eh + 2.0) then
                        p.y = ey + eh; p.vy = 0.0; p.onGround = true; p.airFlipReady = true
                        landedOnSurf = true
                    end
                    if landedOnSurf and k == EntKind.VEHICLE then
                        eFlags[id] = eFlags[id] | EFlag.ACTIVE_MECH
                        if not self.vehicleAnnounced then
                            self.vehicleAnnounced = true
                            Bridge.PlaySfx("SWITCH")
                            self:ShowBanner(M.Tr(self.lang, "BANNER_VEHICLE"), 2.6)
                        end
                        local carryDx = (eVelX[id] > 0.0) and (eVelX[id] * FIXED_DT) or 0.0
                        if carryDx ~= 0.0 then
                            local nextPx = p.x + carryDx
                            local ty0 = math_floor((p.y + 0.5) * INV_TILE)
                            local ty1 = math_floor((p.y + p.h - 0.5) * INV_TILE)
                            if carryDx > 0.0 then
                                local tx = math_floor((nextPx + p.w) * INV_TILE)
                                for ty = ty0, ty1 do
                                    if map:IsSolidFor(tx, ty, role.abil, p.gravDir) then
                                        nextPx = tx * TILE_SIZE - p.w - 0.01
                                        break
                                    end
                                end
                            else
                                local tx = math_floor(nextPx * INV_TILE)
                                for ty = ty0, ty1 do
                                    if map:IsSolidFor(tx, ty, role.abil, p.gravDir) then
                                        nextPx = (tx + 1) * TILE_SIZE + 0.01
                                        break
                                    end
                                end
                            end
                            p.x = nextPx
                        end
                    end
                elseif p.x < ex + ew and p.x + p.w > ex and p.y < ey + eh and p.y + p.h > ey then
                    if k == EntKind.CHASER and (eFlags[id] & EFlag.ACTIVE_MECH) ~= 0 then
                        self:KillPlayer(); break
                    elseif k == EntKind.HEART_PICKUP then
                        if p.hp < p.maxHp then
                            p.hp = p.hp + 1
                            Bridge.PlaySfx("CHECKPOINT")
                            self:EmitBurst(ex + ew * 0.5, ey + eh * 0.5, RGB(255, 92, 118), 6, 0)
                            ents:Despawn(id); desp = true
                        end
                    elseif k == EntKind.BERRY_PICKUP then
                        p.speedBoostTimer = 6.0; p.tailExcite = 24
                        Bridge.PlaySfx("GEM")
                        self:EmitBurst(ex + ew * 0.5, ey + eh * 0.5, RGB(255, 92, 204), 8, 0)
                        ents:Despawn(id); desp = true
                    elseif k == EntKind.BOSS_SHOT then
                        if (eFlags[id] & EFlag.BOSS_BARRIER) ~= 0 then
                            if eTimer[id] >= 0.55 then
                                local knockX = (p.x + p.w * 0.5 < ex + ew * 0.5) and -1.0 or 1.0
                                if p.invulnTimer <= 0.0 then self.boss:NotifyMoveHit(1.0) end
                                self:DamagePlayer(1, knockX)
                            end
                        else
                            local knockX = (p.x + p.w * 0.5 < ex + ew * 0.5) and -1.0 or 1.0
                            if p.invulnTimer <= 0.0 then self.boss:NotifyMoveHit(1.0) end
                            self:DamagePlayer(1, knockX)
                            ents:Despawn(id); desp = true
                        end
                    elseif ents:IsEnemy(id) then
                        local dormantSwimmer = (k == EntKind.SWIMMER) and map:IsDrainedFloodTile(
                            math_floor((ex + ew * 0.5) * INV_TILE), math_floor((ey + eh * 0.5) * INV_TILE))
                        if not dormantSwimmer then
                        local isStomp = false
                        if stompedThisTick then
                            local savedVy = p.vy
                            p.vy = preStompVy
                            isStomp = Physics.IsStompContact(p, ex, ey, ew, eh, role, map)
                            p.vy = savedVy
                        else
                            preStompVy = p.vy
                            isStomp = Physics.IsStompContact(p, ex, ey, ew, eh, role, map)
                        end
                        if isStomp then
                            stompedThisTick = true
                            local bounce = (p.stompCombo == 0) and PhysConst.STOMP_BOUNCE_1 or PhysConst.STOMP_BOUNCE_2
                            p.vy = -p.gravDir * bounce
                            p.jumpCutApplied = false; p.tailExcite = 20
                            Bridge.PlaySfx((p.stompCombo == 0) and "STOMP" or "STOMP_COMBO")
                            p.stompCombo = p.stompCombo + 1
                            eFlags[id] = eFlags[id] | EFlag.SQUASHED
                            eTimer[id] = 0.0; eVelX[id] = 0.0
                            self:EmitBurst(ex + ew * 0.5, ey + eh * 0.5, M.HAZARD.STRIPE, 6, 1)
                        else
                            local knockX = (p.x + p.w * 0.5 < ex + ew * 0.5) and -1.0 or 1.0
                            self:DamagePlayer(1, knockX)
                        end
                        end
                    end
                end
            end
            if not desp then i = i + 1 end
        end

        local si = 1
        while si <= ents.activeCount do
            local sid = eDense[si]
            if eKind[sid] ~= EntKind.PLAYER_SHOT then
                si = si + 1
            else
                local sx, sy, sw, sh = ePosX[sid], ePosY[sid], eW[sid], eH[sid]
                local consumed = false
                if self.boss.active and p.alive and sx < self.boss.x + self.boss.w and sx + sw > self.boss.x and sy < self.boss.y + self.boss.h and sy + sh > self.boss.y then
                    if self.boss:TakeDamage(2) then
                        self.bossGhostDelay = 0.0
                        self:TriggerMicroShake(0.11, 1.5)
                        Bridge.PlaySfx("STOMP_COMBO")
                        self:EmitBurst(sx + sw * 0.5, sy + sh * 0.5, RGB(255, 224, 68), 10, 1)
                        self:HandleBossPhaseEvents(self.boss:ApplyArenaPhaseNow(map))
                        ents:Despawn(sid); consumed = true
                    end
                end
                if not consumed then
                    for ei = 1, ents.activeCount do
                        local eid = eDense[ei]
                        if eid ~= sid and ents:IsEnemy(eid) and (eFlags[eid] & EFlag.SQUASHED) == 0 then
                            local ex, ey, ew, eh = ePosX[eid], ePosY[eid], eW[eid], eH[eid]
                            if sx < ex + ew and sx + sw > ex and sy < ey + eh and sy + sh > ey then
                                local dormantSw = (eKind[eid] == EntKind.SWIMMER) and map:IsDrainedFloodTile(
                                    math_floor((ex + ew * 0.5) * INV_TILE),
                                    math_floor((ey + eh * 0.5) * INV_TILE))
                                if not dormantSw then
                                    eFlags[eid] = eFlags[eid] | EFlag.SQUASHED
                                    eTimer[eid] = 0.0; eVelX[eid] = 0.0
                                    Bridge.PlaySfx("STOMP")
                                    self:EmitBurst(sx + sw * 0.5, sy + sh * 0.5, RGB(255, 168, 48), 8, 1)
                                    ents:Despawn(sid); consumed = true
                                    break
                                end
                            end
                        end
                    end
                end
                if not consumed then si = si + 1 end
            end
        end

        if self.boss.active and p.alive and Util.Overlaps(p.x, p.y, p.w, p.h, self.boss.x, self.boss.y, self.boss.w, self.boss.h) then
            local isBossStomp = false
            if stompedThisTick then
                local savedVy = p.vy
                p.vy = preStompVy
                isBossStomp = Physics.IsStompContact(p, self.boss.x, self.boss.y, self.boss.w, self.boss.h, role, self.map)
                p.vy = savedVy
            else
                isBossStomp = Physics.IsStompContact(p, self.boss.x, self.boss.y, self.boss.w, self.boss.h, role, self.map)
            end
            if isBossStomp and self.boss.phase == BPhase.RECOVER then
                -- 仅 RECOVER（绿灯）踩踏扣首领血；先同步阶段地形再分离碰撞盒，防止头顶新刺穿模
                local dealt = self.boss:TakeDamage(2)
                local shiftedP3 = false
                if dealt then
                    self.bossGhostDelay = 0.0
                    self:TriggerMicroShake(0.14, 2.0)
                    local phaseEv = self.boss:ApplyArenaPhaseNow(self.map)
                    shiftedP3 = phaseEv.didShiftPhase3
                    self:HandleBossPhaseEvents(phaseEv)
                end
                local capP3SpikeBounce = false
                if p.gravDir > 0 then
                    local targetY = self.boss.y - p.h - 0.5
                    local txL = math_floor((p.x + 1.0) * INV_TILE)
                    local txR = math_floor((p.x + p.w - 1.0) * INV_TILE)
                    local tyTop = math_floor(targetY * INV_TILE)
                    local blocked = false
                    for tx = txL, txR do
                        if self.map:IsSolidFor(tx, tyTop, role.abil, p.gravDir) then blocked = true; break end
                    end
                    if blocked then
                        local safeY = (tyTop + 1) * TILE_SIZE + 0.5
                        if safeY > targetY then targetY = safeY end
                    end
                    p.y = targetY
                    -- 三阶段任意次踩绿冠均检测头顶 3 格内倒刺（不只在切段那一击），防止必死顶刺
                    local tyCur = math_floor(p.y * INV_TILE)
                    for tyChk = tyCur, tyCur - 3, -1 do
                        for tx = txL - 1, txR + 1 do
                            if self.map:GetBase(tx, tyChk) == Tile.SPIKE_DOWN then
                                capP3SpikeBounce = true
                                break
                            end
                        end
                        if capP3SpikeBounce then break end
                    end
                else
                    local targetY = self.boss.y + self.boss.h + 0.5
                    local txL = math_floor((p.x + 1.0) * INV_TILE)
                    local txR = math_floor((p.x + p.w - 1.0) * INV_TILE)
                    local tyBot = math_floor((targetY + p.h) * INV_TILE)
                    local blocked = false
                    for tx = txL, txR do
                        if self.map:IsSolidFor(tx, tyBot, role.abil, p.gravDir) then blocked = true; break end
                    end
                    if blocked then
                        local safeY = tyBot * TILE_SIZE - p.h - 0.5
                        if safeY < targetY then targetY = safeY end
                    end
                    p.y = targetY
                end
                local pCenterX = p.x + p.w * 0.5
                local bCenterX = self.boss.x + self.boss.w * 0.5
                if capP3SpikeBounce then
                    -- 头顶存在倒刺时收低弹跳并加大侧向脱身速度，避免必死顶刺
                    p.vy = -140.0
                    p.vx = (pCenterX < bCenterX) and -145.0 or 145.0
                    if p.invulnTimer < 0.30 then p.invulnTimer = 0.30 end
                else
                    p.vy = -p.gravDir * 320.0
                    p.vx = (pCenterX < bCenterX) and -120.0 or 120.0
                    if p.invulnTimer < 0.20 then p.invulnTimer = 0.20 end
                end
                p.jumpCutApplied = true
                p.tailExcite = 22
                Bridge.PlaySfx(dealt and "STOMP_COMBO" or "STOMP")
                if dealt then
                    local burstY = (p.gravDir > 0) and self.boss.y or (self.boss.y + self.boss.h)
                    self:EmitBurst(self.boss.x + self.boss.w * 0.5, burstY, RGB(96, 255, 168), 12, 1)
                end
            else
                -- 非绿灯踩踏或撞击首领本体：首领不受伤，玩家扣血
                local knockX = (p.x < self.boss.x) and -1.0 or 1.0
                if p.invulnTimer <= 0.0 then
                    self.boss:NotifyMoveHit(1.0)
                    if isBossStomp and self.puzzleBannerT <= 0.0 then
                        self:ShowBanner(M.Tr(self.lang, "BANNER_BOSS_ARMOR"), 1.8)
                    end
                end
                self:DamagePlayer(1, knockX)
            end
        end

        if self.map.isBossArena and self.boss.defeated and p.alive then
            self:CompleteStage(false)
            return
        end

        self.particles:Update(FIXED_DT)
        if self.shakeTimer > 0.0 then
            self.shakeTimer = Util.Max(0.0, self.shakeTimer - FIXED_DT)
            if self.shakeTimer <= 0.0 then self.shakeAmp = 0.0 end
        end
        if self.map.isBossArena and self.boss.active then
            local curHp = self.boss.hp
            if self.bossGhostHp <= 0.0 or curHp > self.bossGhostHp then
                self.bossGhostHp = curHp
                self.bossGhostDelay = 0.0
            elseif curHp < self.bossGhostHp then
                self.bossGhostDelay = self.bossGhostDelay + FIXED_DT
                if self.bossGhostDelay > 0.38 then
                    self.bossGhostHp = self.bossGhostHp + (curHp - self.bossGhostHp) * 0.11
                    if self.bossGhostHp - curHp < 0.08 then self.bossGhostHp = curHp end
                end
            end
        end
        if self.camera.viewW ~= self.renderer.camViewW or self.camera.viewH ~= self.renderer.camViewH then
            self.camera:SetViewport(self.renderer.camViewW, self.renderer.camViewH)
        end
        self.camera:Update(p.x + p.w * 0.5, p.y + p.h * 0.5, p.facing, self.showcaseBannerT > 0.0, map, FIXED_DT, p.gravDir)
        self:UpdateSignProximity()
    end

    function Game:ToggleFontMode()
        CONFIG.TEXT_RENDER_MODE = (CONFIG.TEXT_RENDER_MODE == "native") and "pixel" or "native"
        self.renderer:ResetTextPools()
        self.renderer:TrimPools(self.screen == SCR.PLAYING, self.lang)
        Bridge.PlaySfx("SELECT")
        if print then
            print("[DinoAdventure] 文字渲染模式切换为: " .. CONFIG.TEXT_RENDER_MODE .. " (按 F8 可随时切回)")
        end
    end

    function Game:ToggleTerrainDetail()
        CONFIG.TERRAIN_DETAIL_LEVEL = ((CONFIG.TERRAIN_DETAIL_LEVEL or 1) >= 2) and 1 or 2
        if CONFIG.TERRAIN_DETAIL_LEVEL == 1 and self.renderer and self.renderer.ready then
            self.renderer:TrimPools(self.screen == SCR.PLAYING, self.lang)
        end
        Bridge.PlaySfx("SELECT")
        if print then
            print("[DinoAdventure] 地形细节档位切换为: " .. ((CONFIG.TERRAIN_DETAIL_LEVEL >= 2) and "极致石纹(2)" or "均衡高帧率(1)"))
        end
    end

    function Game:UpdateFixedTick()
        -- 延后执行菜单点击，避免在 CursorUp 回调中重入切屏/休眠控件
        if self.pendingMenuAction then
            local act = self.pendingMenuAction
            self.pendingMenuAction = nil
            act()
        end

        self.input:SampleTick()
        local directPick, confirm, cancel, dbgTog, touchTog, guideKey, restartKey, fontTog, detailTog, exitReq, resumeMini = self.input:ConsumeEdges()

        if exitReq and self.screen ~= SCR.EXITED then
            self:EnterExitedMode()
            return
        end
        if self.screen == SCR.EXITED then
            self.frameTick = self.frameTick + 1
            if resumeMini or confirm then
                self:ResumeFromExited()
            end
            return
        end

        if dbgTog    then self.debugOverlay = not self.debugOverlay end
        if touchTog  then self.input:ToggleTouchPadSafe(); Bridge.PlaySfx("SELECT") end
        if fontTog   then self:ToggleFontMode() end
        if detailTog then self:ToggleTerrainDetail() end

        local scr = self.screen
        if scr == SCR.TITLE then
            self.frameTick = self.frameTick + 1
            local ITEMS = 5
            if self.input:IsPressed(ACT.UP)   then self.menuCursor = (self.menuCursor + ITEMS - 1) % ITEMS; Bridge.PlaySfx("SELECT") end
            if self.input:IsPressed(ACT.DOWN) then self.menuCursor = (self.menuCursor + 1) % ITEMS; Bridge.PlaySfx("SELECT") end
            if confirm then
                self:ActivateTitleItem(self.menuCursor)
            else
                self:EnsureLivePreview(1, 0, self.selectedRole)
                self:StepLivePreviewTick()
            end

        elseif scr == SCR.ROLE_SELECT then
            self.frameTick = self.frameTick + 1
            if self.input:IsPressed(ACT.LEFT)  then self.selectedRole  = (self.selectedRole + 2) % 3; Bridge.PlaySfx("SELECT") end
            if self.input:IsPressed(ACT.RIGHT) then self.selectedRole  = (self.selectedRole + 1) % 3; Bridge.PlaySfx("SELECT") end
            if self.input:IsPressed(ACT.UP)    then self.selectedLevel = (self.selectedLevel + M.MAX_LEVELS - 1) % M.MAX_LEVELS; Bridge.PlaySfx("SELECT") end
            if self.input:IsPressed(ACT.DOWN)  then self.selectedLevel = (self.selectedLevel + 1) % M.MAX_LEVELS; Bridge.PlaySfx("SELECT") end
            if guideKey then Bridge.PlaySfx("SELECT"); self.guideReturnScreen = SCR.ROLE_SELECT; self.guidePage = 0; self:SetScreen(SCR.ROLE_GUIDE)
            elseif cancel then Bridge.PlaySfx("SELECT"); self:SetScreen(SCR.TITLE, 0)
            elseif confirm then self:StartSelectedStage()
            else
                self:EnsureLivePreview(2, self.selectedLevel, self.selectedRole)
                self:StepLivePreviewTick()
            end

        elseif scr == SCR.ROLE_GUIDE then
            self.frameTick = self.frameTick + 1
            if self.input:IsPressed(ACT.LEFT) then
                self.guidePage = (self.guidePage + 4) % 5; Bridge.PlaySfx("SELECT")
            elseif self.input:IsPressed(ACT.RIGHT) or self.input:IsPressed(ACT.SWITCH_ROLE) then
                self.guidePage = (self.guidePage + 1) % 5; Bridge.PlaySfx("SELECT")
            end
            if cancel or confirm then
                Bridge.PlaySfx("SELECT"); self:SetScreen(self.guideReturnScreen)
            elseif self.guideReturnScreen ~= SCR.PAUSED and self.guidePage < 3 then
                self:EnsureLivePreview(3, 0, self.guidePage)
                self:StepLivePreviewTick()
            end

        elseif scr == SCR.KEY_INFO then
            self.frameTick = self.frameTick + 1
            if cancel or confirm then Bridge.PlaySfx("SELECT"); self:SetScreen(self.keyReturnScreen) end

        elseif scr == SCR.PLAYING then
            if self.input:IsPressed(ACT.PAUSE) then
                Bridge.PlaySfx("SELECT"); self:SetScreen(SCR.PAUSED, 0)
            elseif restartKey then
                Bridge.PlaySfx("SELECT")
                if self:LoadLevel(self.selectedLevel, self.selectedRole, self.runSeed) then self:SetScreen(SCR.PLAYING) end
            else
                self:StepGameplayTick(directPick)
            end

        elseif scr == SCR.PAUSED then
            self.frameTick = self.frameTick + 1
            local ITEMS = self.input.isMobileTouch and 8 or 9
            if self.menuCursor >= ITEMS then self.menuCursor = ITEMS - 1 end
            if self.input:IsPressed(ACT.PAUSE) or cancel then Bridge.PlaySfx("SELECT"); self:SetScreen(SCR.PLAYING); return end
            if self.input:IsPressed(ACT.UP)   then self.menuCursor = (self.menuCursor + ITEMS - 1) % ITEMS; Bridge.PlaySfx("SELECT") end
            if self.input:IsPressed(ACT.DOWN) then self.menuCursor = (self.menuCursor + 1) % ITEMS; Bridge.PlaySfx("SELECT") end
            if confirm then self:ActivatePauseItem(self.menuCursor) end

        elseif scr == SCR.LEVEL_CLEAR then
            self.frameTick = self.frameTick + 1
            local ITEMS = self.wonderlandCompleted and 4 or 3
            if self.input:IsPressed(ACT.UP)   then self.menuCursor = (self.menuCursor + ITEMS - 1) % ITEMS; Bridge.PlaySfx("SELECT") end
            if self.input:IsPressed(ACT.DOWN) then self.menuCursor = (self.menuCursor + 1) % ITEMS; Bridge.PlaySfx("SELECT") end
            if cancel then Bridge.PlaySfx("SELECT"); self.showClearWonderlandTip = false; self:SetScreen(SCR.ROLE_SELECT, 0); return end
            if confirm then self:ActivateClearItem(self.menuCursor) end

        elseif scr == SCR.ENDING_CG then
            self.frameTick = self.frameTick + 1
            self.endingCgTimer = self.endingCgTimer + FIXED_DT
            if self.shakeTimer > 0.0 then
                self.shakeTimer = Util.Max(0.0, self.shakeTimer - FIXED_DT)
                if self.shakeTimer <= 0.0 then self.shakeAmp = 0.0 end
            end
            if self.endingCgTimer > 0.30 and (confirm or cancel) then
                Bridge.PlaySfx("SELECT"); self:EnterEndingStats(); return
            end
            local R = self.renderer
            local groundY = self:EndingGroundY()
            if self.endingCgTimer < 2.25 then
                local b = self.boss
                b.prevX, b.prevY = b.x, b.y
                b.tailPhase = (b.tailPhase + 6) & 63
                if b.hurtTimer > 0.0 then b.hurtTimer = Util.Max(0.0, b.hurtTimer - FIXED_DT) end
                if self.endingCgTimer >= 0.24 and (self.endingBurstMask & 2) == 0 then
                    self.endingBurstMask = self.endingBurstMask | 2
                    self:EmitBurst(b.x + 8.0, b.y + 8.0, RGB(255, 166, 72), 14, 1)
                    Bridge.PlaySfx("BRICK_BREAK")
                end
                if self.endingCgTimer >= 0.52 and (self.endingBurstMask & 4) == 0 then
                    self.endingBurstMask = self.endingBurstMask | 4
                    self:EmitBurst(b.x + 26.0, b.y + 18.0, RGB(255, 118, 92), 14, 1)
                    Bridge.PlaySfx("BRICK_BREAK")
                end
                if self.endingCgTimer >= 0.82 and (self.endingBurstMask & 8) == 0 then
                    self.endingBurstMask = self.endingBurstMask | 8
                    self:EmitBurst(b.x + 17.0, b.y + 6.0, RGB(255, 232, 112), 16, 1)
                end
                if self.endingCgTimer >= 1.12 and (self.endingBurstMask & 16) == 0 then
                    self.endingBurstMask = self.endingBurstMask | 16
                    b.active = false
                    self.shakeTimer = 0.30
                    self.shakeAmp   = 4.0
                    self:EmitBurst(b.x + 17.0, b.y + 15.0, RGB(255, 224, 96), 24, 1)
                    self:EmitBurst(b.x + 17.0, b.y + 15.0, RGB(217, 119, 87), 16, 1)
                    Bridge.PlaySfx("BRICK_BREAK")
                end
                local p = self.player
                p.prevX, p.prevY = p.x, p.y
                p.tailPhase = (p.tailPhase + 8) & 63
                self.particles:Update(FIXED_DT)
            else
                if not self.endingAct2 then
                    self.endingAct2 = true
                    self.particles:Clear()
                    self.endingFwTimer = 0.08
                    local vx0 = (R and R.ready) and R.viewX0 or 0.0
                    local vw  = (R and R.ready) and R.viewW or LOGIC_W
                    local landY = groundY - 15.0
                    local sx = { [0] = vx0 - 26.0, [1] = vx0 - 64.0, [2] = vx0 + vw + 24.0 }
                    for r = 0, 2 do
                        self.endingDinoX[r]       = sx[r]
                        self.endingDinoY[r]       = landY
                        self.endingDinoVx[r]      = (r == 2) and -140.0 or 135.0
                        self.endingDinoVy[r]      = 0.0
                        self.endingDinoArrived[r] = false
                        self.endingDinoOnGnd[r]   = true
                        self.endingDinoGrav[r]    = 1
                        self.endingDinoFace[r]    = (r == 2) and -1 or 1
                        self.endingDinoStunt[r]   = 0
                    end
                    self.endingFlipDone = false
                    self.endingDinoFlipT = 0.0
                    if self.started and CONFIG.BGM_IDS and CONFIG.BGM_IDS.TITLE then
                        Bridge.SendStageBgmSignal(CONFIG.BGM_IDS.TITLE, 0.0)
                    end
                end
                self:StepEndingCelebration(groundY)
                if self.endingCgTimer >= 6.55 then
                    self:EnterEndingStats()
                end
            end

        elseif scr == SCR.ENDING_STATS then
            self.frameTick = self.frameTick + 1
            self:StepEndingCelebration(self:EndingGroundY())
            if self.endingSettleGuard > 0.0 then
                self.endingSettleGuard = Util.Max(0.0, self.endingSettleGuard - FIXED_DT)
            else
                if confirm then Bridge.PlaySfx("SELECT"); self:EnterEndingCredits(false); return end
                if cancel then Bridge.PlaySfx("SELECT"); self:EnterEndingCredits(true); return end
            end

        elseif scr == SCR.ENDING_CREDITS then
            self.frameTick = self.frameTick + 1
            self:StepEndingCelebration(self:EndingGroundY())
            if self.endingSettleGuard > 0.0 then
                self.endingSettleGuard = Util.Max(0.0, self.endingSettleGuard - FIXED_DT)
            end
            self.endingPrevCredScroll = self.endingCredScroll
            if not self.endingCredDone then
                if cancel then
                    Bridge.PlaySfx("SELECT")
                    self.endingCredScroll = self.endingCredMaxScroll
                    self.endingPrevCredScroll = self.endingCredScroll
                    self.endingCredDone = true
                    self.endingHoldAccel = false
                    self.endingSettleGuard = 0.25
                    self.menuCursor = 0
                    return
                end
                local accel = self.input:IsHeld(ACT.DOWN) or self.input:IsHeld(ACT.UP)
                           or self.input:IsHeld(ACT.LEFT) or self.input:IsHeld(ACT.RIGHT)
                           or self.input:IsHeld(ACT.JUMP) or self.endingHoldAccel
                self.endingCredScroll = self.endingCredScroll + (accel and 92.0 or 24.0) * FIXED_DT
                if self.endingCredScroll >= self.endingCredMaxScroll then
                    self.endingCredScroll = self.endingCredMaxScroll
                    self.endingPrevCredScroll = self.endingCredScroll
                    self.endingCredDone = true
                    self.endingHoldAccel = false
                    self.endingSettleGuard = 0.25
                    self.menuCursor = 0
                end
            else
                if self.input:IsPressed(ACT.UP)   then self.menuCursor = (self.menuCursor + 3) % 4; Bridge.PlaySfx("SELECT") end
                if self.input:IsPressed(ACT.DOWN) then self.menuCursor = (self.menuCursor + 1) % 4; Bridge.PlaySfx("SELECT") end
                if self.endingSettleGuard <= 0.0 then
                    if cancel then Bridge.PlaySfx("SELECT"); self:SetScreen(SCR.ROLE_SELECT, 0); return end
                    if confirm then self:ActivateEndingCredItem(self.menuCursor) end
                end
            end
        end
    end

    function Game:StartSelectedStage()
        Bridge.PlaySfx("CHECKPOINT")
        local seed = 1337 + self.selectedLevel * 97 + self.selectedRole * 31
        if self:LoadLevel(self.selectedLevel, self.selectedRole, seed) then
            self:SetScreen(SCR.PLAYING)
        end
    end

    function Game:ActivateTitleItem(idx)
        Bridge.PlaySfx("SELECT")
        if idx == 0 then self:SetScreen(SCR.ROLE_SELECT, 0)
        elseif idx == 1 then self.guideReturnScreen = SCR.TITLE; self.guidePage = 0; self:SetScreen(SCR.ROLE_GUIDE)
        elseif idx == 2 then self.keyReturnScreen = SCR.TITLE; self:SetScreen(SCR.KEY_INFO)
        elseif idx == 3 then
            if self.input.isMobileTouch then self:ToggleTerrainDetail()
            else self.input:ToggleTouchPadSafe() end
        elseif idx == 4 then self:EnterExitedMode()
        end
    end

    function Game:ActivatePauseItem(idx)
        Bridge.PlaySfx("SELECT")
        if self.input.isMobileTouch then
            if idx == 0 then self:SetScreen(SCR.PLAYING)
            elseif idx == 1 then if self:LoadLevel(self.selectedLevel, self.selectedRole, self.runSeed) then self:SetScreen(SCR.PLAYING) end
            elseif idx == 2 then self.guideReturnScreen = SCR.PAUSED; self.guidePage = 0; self:SetScreen(SCR.ROLE_GUIDE)
            elseif idx == 3 then self.keyReturnScreen = SCR.PAUSED; self:SetScreen(SCR.KEY_INFO)
            elseif idx == 4 then self:ToggleTerrainDetail()
            elseif idx == 5 then self:SetScreen(SCR.ROLE_SELECT, 0)
            elseif idx == 6 then self:SetScreen(SCR.TITLE, 0)
            elseif idx == 7 then self:EnterExitedMode()
            end
        else
            if idx == 0 then self:SetScreen(SCR.PLAYING)
            elseif idx == 1 then if self:LoadLevel(self.selectedLevel, self.selectedRole, self.runSeed) then self:SetScreen(SCR.PLAYING) end
            elseif idx == 2 then self.guideReturnScreen = SCR.PAUSED; self.guidePage = 0; self:SetScreen(SCR.ROLE_GUIDE)
            elseif idx == 3 then self.keyReturnScreen = SCR.PAUSED; self:SetScreen(SCR.KEY_INFO)
            elseif idx == 4 then self.input:ToggleTouchPadSafe()
            elseif idx == 5 then self:ToggleTerrainDetail()
            elseif idx == 6 then self:SetScreen(SCR.ROLE_SELECT, 0)
            elseif idx == 7 then self:SetScreen(SCR.TITLE, 0)
            elseif idx == 8 then self:EnterExitedMode()
            end
        end
    end

    function Game:ActivateClearItem(idx)
        Bridge.PlaySfx("SELECT")
        self.showClearWonderlandTip = false
        if idx == 0 then
            local nextLv = (self.selectedLevel + 1) % M.MAX_LEVELS
            if self:LoadLevel(nextLv, self.selectedRole, self.runSeed + 17) then
                self:SetScreen(SCR.PLAYING)
            end
        elseif self.wonderlandCompleted and idx == 1 then
            self:EnterExitedMode()
        elseif (self.wonderlandCompleted and idx == 2) or ((not self.wonderlandCompleted) and idx == 1) then
            if self:LoadLevel(self.selectedLevel, self.selectedRole, self.runSeed) then self:SetScreen(SCR.PLAYING) end
        else
            self:SetScreen(SCR.ROLE_SELECT, 0)
        end
    end

    function Game:RenderTitleScreen(R, lang)
        local U = M.UICOL
        self:EnsureLivePreview(1, 0, self.selectedRole)
        local actualCamX, actualCamY = self:RenderLivePreviewWorld(nil, nil, 0.0, 32.0, nil, 0, false)

        -- 三只真实物理引擎驱动的小恐龙在第 1 关草面奔跑与跃怪（严格世界坐标，零穿墙、零滑步）
        R.worldRectSoftLimit = CONFIG.POOL_WORLD_RECTS
        local camXi = Util.FastFloor(actualCamX)
        local camYi = Util.FastFloor(actualCamY)
        for r = 0, 2 do
            local d = self.previewDinos[r]
            local dx = d.x - camXi
            local dy = d.y - camYi
            if d.onGround and (not d.inWater) then
                R:WorldRect(dx + 2, dy + d.h, 8, 1.2, RGBA(16, 15, 14, 105))
            end
            R:DrawLittleDino(dx, dy, d.facing, d.gravDir, r, d.walkPhase, d.tailPhase,
                d.vx, d.vy, d.onGround, d.inWater, d.tailExcite, self.frameTick,
                (M.ROLES[r].abil & Abil.kFlipGrav) ~= 0, d.onFlipPad, false)
        end

        -- 左侧实心暗黑栏 + 仅 2 条窄渐隐带，显著降低低端移动 GPU 透明过绘制
        local leftEdge = R.viewX0 - 40.0
        local topEdge  = R.viewY0 - 20.0
        local fullH    = R.viewH + 40.0
        R:UiRect(leftEdge, topEdge, 196.0 - leftEdge, fullH, U.BG0)
        R:UiRect(196.0, topEdge, 18.0, fullH, RGBA(20, 20, 19, 178))
        R:UiRect(214.0, topEdge, 22.0, fullH, RGBA(20, 20, 19, 86))
        R:UiRect(196.0, topEdge, 1.0, fullH, U.LINE)

        -- 极简品牌眉标、标题与副标题
        R:UiRect(18, 18, 4, 4, U.ACCENT)
        R:UiText(26, 14, 154, 12, "DINO ADVENTURE", U.LOW, 4.8, 0)
        R:UiText(18, 29, 174, 24, M.Tr(lang, "GAME_TITLE"), U.INK, 12.2, 0)
        R:UiText(18, 55, 172, 14, M.Tr(lang, "GAME_SUBTITLE"), U.MID, 4.8, 0)

        local sc = self.strCache
        local isMobDev = self.input.isMobileTouch
        local detailLvl = ((CONFIG.TERRAIN_DETAIL_LEVEL or 1) >= 2) and 2 or 1
        local t3Key = (lang or 0) * 16 + (isMobDev and 8 or 0) + (detailLvl == 2 and 4 or 0) + (self.input.showTouchPad and 2 or 0)
        if sc.title3Key ~= t3Key then
            sc.title3Key = t3Key
            local detailState = (detailLvl >= 2) and "高精" or "均衡"
            sc.title3Str = isMobDev
                and (M.Tr(lang, "MENU_DETAIL") .. " · " .. detailState)
                or  (M.Tr(lang, "MENU_TOUCH") .. " · " .. (self.input.showTouchPad and "开" or "关"))
        end
        local items = self.menuItemsScratch
        items[1] = M.Tr(lang, "MENU_PLAY")
        items[2] = M.Tr(lang, "MENU_GUIDE")
        items[3] = M.Tr(lang, "MENU_KEYS")
        items[4] = sc.title3Str
        items[5] = M.Tr(lang, self.wonderlandCompleted and "MENU_EXIT_DONE" or "MENU_EXIT")
        for i = 0, 4 do
            local sel = (i == self.menuCursor)
            local y = 84 + i * 25
            if i == 0 then
                local bg = sel and U.ACCENT or U.BG2
                local bd = sel and nil or U.LINE_HI
                local tc = sel and U.ACCENT_TXT or U.INK
                R:UiOutlineBox(18, y - 2, 162, 19, bg, bd, 1.0)
                R:UiText(28, y, 142, 16, items[1], tc, 6.4, 0)
            else
                if sel then
                    R:UiRect(18, y - 2, 162, 19, U.BG2)
                    R:UiRect(18, y + 1, 2.0, 13, U.ACCENT)
                end
                local exitCol = self.wonderlandCompleted and U.OK or U.LOW
                local col = sel and U.INK or ((i == 4) and exitCol or U.MID)
                R:UiText(28, y, 148, 16, items[i + 1], col, 6.2, 0)
            end
            R:AddClickArea(18, y - 2, 162, 19, nil, nil, self.titleClickCbs[i])
        end

        local isMob = self.input.showTouchPad
        R:UiText(18, 240, 174, 14, M.Tr(lang, isMob and "TITLE_HINT_M1" or "TITLE_HINT_2"), U.LOW, 4.8, 0)
        if not isMob then
            R:UiText(18, 253, 174, 12, "WASD / Space / E / F", U.LOW, 4.6, 0)
        end
    end

    function Game:RenderSelectScreen(R, lang)
        local U = M.UICOL
        local isMob = self.input.showTouchPad
        self:EnsureLivePreview(2, self.selectedLevel, self.selectedRole)
        local pCamX = STAGE_CAM_X[self.selectedLevel] or 0.0
        local pCamY = (self.selectedLevel == 5) and 0.0 or 32.0
        self:RenderLivePreviewWorld(168.0, nil, pCamX, pCamY, nil, self.selectedRole, true)

        -- 右侧底部悬浮三恐龙选择栏（先在 Layer 1 绘制栏底，保证小恐龙像素精灵叠加在栏底之上）
        R.worldRectSoftLimit = CONFIG.POOL_WORLD_RECTS
        local rx = 178
        local rw = 292
        local botY = isMob and 202 or 218
        R:WorldOutlineBox(rx, botY, rw, 36, U.BG0, U.LINE, 1.0)
        for r = 0, 2 do
            local cw = isMob and 90 or 66
            local step = isMob and 95 or 68
            local px = rx + 6 + r * step
            local sel = (r == self.selectedRole)
            if sel then
                R:WorldRect(px, botY + 4, cw, 28, U.BG2)
                R:WorldRect(px, botY + 4, cw, 2.0, U.ROLE[r])
            end
            R:DrawLittleDino(px + (isMob and 7 or 4), botY + 12, 1, 1, r,
                sel and (self.frameTick * 6) or 0, self.frameTick * (sel and 5 or 2) + r * 14,
                sel and 120.0 or 0.0, 0.0, true, false, sel and 8 or 0, self.frameTick, false, false, false)
            R:UiText(px + (isMob and 24 or 20), botY + 11, cw - (isMob and 26 or 22), 14,
                M.Tr(lang, UI_KEYS.ROLE_NAME[r]), sel and U.INK or U.LOW, isMob and 5.6 or 5.0, 0)
            R:AddClickArea(px, botY + 3, cw, 30, nil, nil, self.roleClickCbs[r])
        end
        if not isMob then
            local ctaX = rx + 214
            R:UiRect(ctaX, botY + 8, 70, 20, U.ACCENT)
            R:UiText(ctaX, botY + 10, 70, 16, M.Tr(lang, "MENU_PLAY"), U.ACCENT_TXT, 5.8, 1)
            R:AddClickArea(ctaX, botY + 8, 70, 20, nil, nil, self.startStageCb)
        end

        -- 左侧 168px 暗色极简选关边栏（Layer 3）
        local leftEdge = R.viewX0 - 40.0
        local topEdge  = R.viewY0 - 20.0
        local fullH    = R.viewH + 40.0
        R:UiRect(leftEdge, topEdge, 168.0 - leftEdge, fullH, U.BG0)
        R:UiRect(168.0, topEdge, 1.0, fullH, U.LINE)

        R:UiText(isMob and 54 or 12, 9, isMob and 68 or 98, 15, "选择关卡", U.INK, 6.4, 0)
        R:UiText(124, 10, 36, 14, "指南", U.LOW, 5.2, 2)
        R:AddClickArea(122, 7, 40, 18, nil, nil, self.openGuideCb)
        R:UiRect(10, 28, 148, 1.0, U.LINE)

        local sc = self.strCache
        for lv = 0, M.MAX_LEVELS - 1 do
            local ly = 34 + lv * 30
            local sel = (lv == self.selectedLevel)
            if sel then
                R:UiRect(8, ly - 1, 152, 25, U.BG2)
                R:UiRect(8, ly + 2, 2.0, 19, (lv == 5) and U.DANGER or U.ACCENT)
            end
            local col = sel and U.INK or ((lv == 5) and U.DANGER or U.MID)
            R:UiText(14, ly, 106, 15, M.Tr(lang, UI_KEYS.HUD_LVL[lv]), col, 5.4, 0)

            local totG = self:GetTotalGems(lv)
            if totG > 0 then
                local gotG = self:CountCollectedGems(lv)
                local allG = self:IsAllGemsCollected(lv)
                local gCol = allG and U.OK or ((gotG > 0) and U.INK or U.LOW)
                local gKey = gotG * 256 + totG
                local gCache = sc.selGem
                if not gCache then gCache = {}; sc.selGem = gCache end
                local gk = lv * 2
                if gCache[gk] ~= gKey then
                    gCache[gk] = gKey
                    gCache[gk + 1] = string.format("%d/%d", gotG, totG)
                end
                R:UiText(122, ly, 36, 15, gCache[gk + 1], gCol, 5.2, 2)
            else
                R:UiText(122, ly, 36, 15, "BOSS", U.DANGER, 5.2, 2)
            end

            for r = 0, 2 do
                R:UiRect(16 + r * 9, ly + 17, 6, 2.0, self.cleared[lv][r] and U.ROLE[r] or U.LINE)
            end
            if self.secretCleared[lv] then
                R:UiRect(46, ly + 16, 3, 3, U.SECRET)
            end

            R:AddClickArea(8, ly - 1, 152, 25, nil, nil, self.levelClickCbs[lv])
        end

        R:UiRect(10, 218, 148, 1.0, U.LINE)
        R:UiText(12, 224, 148, 14, isMob and "点击切换恐龙与关卡" or "W/S 选关 · A/D 选恐龙", U.LOW, 4.8, 0)
        R:UiText(12, 239, 148, 14, isMob and "再点关卡或开始冒险" or "空格出发 · P 返回", U.LOW, 4.8, 0)

        -- 右侧顶部悬浮暗玻璃关卡徽章
        R:UiOutlineBox(rx, 8, 206, 34, U.GLASS, U.LINE, 1.0)
        R:UiText(rx + 10, 11, 186, 15, M.Tr(lang, UI_KEYS.LVL_NAME[self.selectedLevel]), U.INK, 6.2, 0)
        local bt = self.bestTicks[self.selectedLevel][self.selectedRole]
        if sc.selBestTicks ~= bt then
            sc.selBestTicks = bt
            sc.selBestStr = (bt > 0) and string.format("最佳用时 %.1fs", bt / 60.0) or "最佳用时 --.-s"
        end
        R:UiText(rx + 10, 26, 130, 12, sc.selBestStr or "最佳用时 --.-s", U.MID, 5.0, 0)
        if self.wonderlandCompleted then
            R:UiText(rx + 142, 26, 54, 12, "已完成", U.OK, 5.0, 2)
        end
    end

    function Game:RenderGuideScreen(R, lang)
        local U = M.UICOL

        if self.guidePage < 3 then
            local r = Util.Clamp(self.guidePage, 0, 2)
            -- 仅在非暂停来源时运行实机物理沙盘，防止破坏当前进行中的关卡进度
            if self.guideReturnScreen ~= SCR.PAUSED then
                self:EnsureLivePreview(3, 0, r)
                self:RenderLivePreviewWorld(0.0, 214.0, 0.0, 0.0, self.guideDino, r, false)
                local leftEdge = R.viewX0 - 40.0
                if leftEdge < 0.0 then
                    R:UiRect(leftEdge, R.viewY0 - 20.0, -leftEdge, R.viewH + 40.0, U.BG0)
                    R:UiRect(0.0, R.viewY0 - 20.0, 1.0, R.viewH + 40.0, U.LINE)
                end
            else
                R:BeginFrame(U.BG0)
                R:WorldOutlineBox(24, 58, 166, 152, U.BG1, U.LINE, 1.0)
                R:WorldRect(74, 108, 66, 26, Util.LerpRGBA(U.BG1, U.ROLE[r], 0.16))
                R:WorldRect(48, 134, 118, 1.0, U.LINE_HI)
                R:DrawLittleDino(101, 118, 1, 1, r, self.frameTick * 6, self.frameTick * 5,
                    90.0, 0.0, true, false, 8, self.frameTick, r == 2, false, false)
            end

            -- 右侧 56% 暗色极简说明面板
            local px = 214.0
            local rightW = (R.viewX1 + 40.0) - px
            R:UiRect(px, R.viewY0 - 20.0, rightW, R.viewH + 40.0, U.BG0)
            R:UiRect(px, R.viewY0 - 20.0, 1.0, R.viewH + 40.0, U.LINE)

            for t = 0, 4 do
                local tx = 222 + t * 41
                local on = (t == self.guidePage)
                R:UiText(tx, 10, 38, 14, GUIDE_TABS[t + 1], on and U.INK or U.LOW, 5.2, 1)
                if on then R:UiRect(tx + 4, 25, 30, 2.0, U.ACCENT) end
                R:AddClickArea(tx, 8, 38, 19, nil, nil, self.guideTabCbs[t])
            end
            R:UiRect(224, 27, 236, 1.0, U.LINE)

            R:UiRect(224, 41, 5, 5, U.ROLE[r])
            R:UiText(234, 38, 224, 13, M.Tr(lang, UI_KEYS.ROLE_TAG[r]), U.ROLE[r], 5.4, 0)
            R:UiText(224, 53, 224, 22, M.Tr(lang, UI_KEYS.ROLE_NAME[r]), U.INK, 10.2, 0)
            R:UiText(224, 80, 236, 16, M.Tr(lang, UI_KEYS.GUIDE_D1[r]), U.MID, 5.6, 0)
            R:UiText(224, 98, 236, 16, M.Tr(lang, UI_KEYS.GUIDE_D2[r]), U.MID, 5.6, 0)

            local stRow = GUIDE_STATS[r]
            for s = 1, 3 do
                local sy = 128 + (s - 1) * 19
                R:UiText(224, sy - 2, 34, 14, GUIDE_STAT_LBLS[s], U.LOW, 5.2, 0)
                for b = 1, 5 do
                    local bc = (b <= stRow[s]) and U.ROLE[r] or U.BG2
                    R:UiRect(262 + (b - 1) * 38, sy + 3, 32, 3.0, bc)
                end
            end

            R:UiRect(224, 192, 236, 1.0, U.LINE)
            R:UiText(224, 202, 236, 26, M.Tr(lang, UI_KEYS.GUIDE_D3[r]), U.MID, 5.4, 0)
            R:UiText(220, 248, 192, 14, M.Tr(lang, self.input.showTouchPad and "GUIDE_FOOTER_M" or "GUIDE_FOOTER"), U.LOW, 4.8, 0)
        else
            R:BeginFrame(U.BG0)
            for t = 0, 4 do
                local tx = 118 + t * 50
                local on = (t == self.guidePage)
                R:UiText(tx, 10, 44, 14, GUIDE_TABS[t + 1], on and U.INK or U.LOW, 5.6, 1)
                if on then R:UiRect(tx + 6, 25, 32, 2.0, U.ACCENT) end
                R:AddClickArea(tx, 8, 44, 19, nil, nil, self.guideTabCbs[t])
            end
            R:UiRect(20, 28, 440, 1.0, U.LINE)

            local baseIdx = (self.guidePage == 3) and 1 or 3
            local acc1 = (self.guidePage == 3) and U.ROLE[0] or U.ACCENT
            local acc2 = (self.guidePage == 3) and U.ROLE[1] or U.DANGER
            for k = 1, 2 do
                local mIdx = baseIdx + k - 1
                local acc = (k == 1) and acc1 or acc2
                local y = 40 + (k - 1) * 100
                R:UiOutlineBox(20, y, 440, 90, U.BG1, U.LINE, 1.0)
                R:UiRect(20, y + 8, 2.0, 74, acc)
                R:UiText(32, y + 8, 418, 18, M.Tr(lang, UI_KEYS.GUIDE_MT[mIdx]), acc, 7.0, 0)
                R:UiText(32, y + 32, 418, 50, M.Tr(lang, UI_KEYS.GUIDE_MB[mIdx]), U.MID, 6.0, 0)
            end
            R:UiText(70, 248, 340, 14, M.Tr(lang, self.input.showTouchPad and "GUIDE_FOOTER_M" or "GUIDE_FOOTER"), U.LOW, 5.2, 1)
        end
    end

    function Game:RenderKeyInfoScreen(R, lang)
        local U = M.UICOL
        R:BeginFrame(U.BG0)
        R:UiText(64, 8, 352, 18, M.Tr(lang, "KEYS_TITLE"), U.INK, 8.6, 1)
        R:UiRect(14, 28, 452, 1.0, U.LINE)
        R:UiOutlineBox(14, 34, 452, 202, U.BG1, U.LINE, 1.0)
        for i = 1, #KEY_INFO_ROWS do
            local row = KEY_INFO_ROWS[i]
            local y = 42 + (i - 1) * 27
            if (i & 1) == 1 then R:UiRect(16, y - 2, 448, 24, U.BG2) end
            R:UiText(22, y, 96, 20, row[1], U.ACCENT, 6.4, 0)
            R:UiText(120, y, 128, 20, row[2], U.INK, 6.2, 0)
            R:UiText(250, y, 76, 20, row[3], U.MID, 6.0, 0)
            R:UiText(328, y, 132, 20, row[4], U.MID, 6.0, 0)
        end
        R:UiText(68, 246, 344, 15, M.Tr(lang, self.input.showTouchPad and "KEYS_BACK_M" or "KEYS_BACK"), U.LOW, 5.6, 1)
    end

    function Game:RenderClearScreen(R, lang)
        -- 独立暗色曜黑单页结算（严格保留原版居中纵向仪式感结构）
        local U = M.UICOL
        R:BeginFrame(U.BG0)
        local bands = 6
        local bandH = (R.viewH + 20.0) / bands
        for b = 0, bands - 1 do
            R:FullSpanWorldRect(R.viewY0 - 10.0 + b * bandH, bandH + 1.0, CLEAR_SKY_COLS[b])
        end

        local hdrKey = self.map.isBossArena and "CLEAR_BOSS" or (self.clearedViaSecret and "CLEAR_SECRET" or "CLEAR_TITLE")
        local hdrCol = self.clearedViaSecret and U.SECRET or (self.map.isBossArena and U.ACCENT or U.INK)
        local showTipOnce = self.showClearWonderlandTip
        local doneOk = self.wonderlandCompleted
        local rIdx = Util.Clamp(self.selectedRole, 0, 2)
        local hop = (Util.FastSin64(self.frameTick * 3) > 64) and 2 or 0

        local dinoY = showTipOnce and 54 or 44
        local subY  = showTipOnce and 72 or 66
        local statY = showTipOnce and 87 or 82
        local boxY  = showTipOnce and 104 or 100
        local rowStep = showTipOnce and 17 or 18

        R:UiText(20, showTipOnce and 6 or 9, 440, 24, M.Tr(lang, hdrKey), hdrCol, 12.6, 1)
        if showTipOnce then
            R:UiOutlineBox(34, 32, 412, 16, U.BG1, U.OK, 1.0)
            R:UiText(38, 33, 404, 14, M.Tr(lang, "CLEAR_WONDERLAND_OK"), U.OK, 5.4, 1)
        end

        -- 居中柔和角色光晕 + 1px 细线地坪 + 庆祝奔跑小恐龙（Layer 1）
        R:WorldRect(LOGIC_W * 0.5 - 26, dinoY - 2, 52, 20, CLEAR_ROLE_GLOW[rIdx])
        R:WorldRect(LOGIC_W * 0.5 - 64, dinoY + 15, 128, 1.0, U.LINE)
        R:DrawLittleDino(LOGIC_W * 0.5 - 6, dinoY - hop, 1, 1, rIdx, self.frameTick * 8, self.frameTick * 9,
            150.0, 0.0, true, false, 16, self.frameTick, rIdx == 2, false, false)

        local sc = self.strCache
        local subKey = (lang or 0) * 64 + self.selectedLevel * 8 + rIdx
        if sc.clearSubKey ~= subKey then
            sc.clearSubKey = subKey
            sc.clearSubStr = M.Tr(lang, UI_KEYS.LVL_NAME[self.selectedLevel]) .. "  ·  " .. M.Tr(lang, UI_KEYS.ROLE_NAME[rIdx])
        end
        R:UiText(20, subY, 440, 14, sc.clearSubStr, U.ROLE[rIdx], 6.2, 1)

        local totG = self:GetTotalGems(self.selectedLevel)
        local bestG = self:CountCollectedGems(self.selectedLevel)
        local allG = self:IsAllGemsCollected(self.selectedLevel)
        local cStatKey = (self.selectedLevel * 4 + (self.map.isBossArena and 2 or 0) + (allG and 1 or 0)) * 16777216
                       + totG * 65536 + self.gemsInRun * 256 + bestG
        if sc.clearStatKey ~= cStatKey or sc.clearStatTicks ~= self.levelTicks then
            sc.clearStatKey = cStatKey
            sc.clearStatTicks = self.levelTicks
            if self.map.isBossArena then
                sc.clearStatStr = string.format("通关用时：%.2f 秒", self.levelTimeSec)
            else
                local allTag = allG and " [全收集]" or ""
                sc.clearStatStr = string.format("用时：%.2f秒  本局：%d/%d  最高：%d/%d%s",
                    self.levelTimeSec, self.gemsInRun, totG, bestG, totG, allTag)
            end
        end
        R:UiText(14, statY, 452, 14, sc.clearStatStr, U.MID, 5.8, 1)

        -- 居中三角色最佳成绩暗色细线卡片
        R:UiOutlineBox(82, boxY, 316, showTipOnce and 56 or 58, U.BG1, U.LINE, 1.0)
        local cbCache = sc.clearBest
        if not cbCache then cbCache = {}; sc.clearBest = cbCache end
        for r = 0, 2 do
            local ry = boxY + 5 + r * rowStep
            local bt = self.bestTicks[self.selectedLevel][r]
            local ck = r * 2
            if cbCache[ck] ~= bt then
                cbCache[ck] = bt
                cbCache[ck + 1] = (bt > 0) and string.format("最佳 %.2f 秒", bt / 60.0) or "最佳 --.-- 秒"
            end
            R:UiRect(94, ry + 5, 4, 4, U.ROLE[r])
            R:UiText(104, ry, 116, 15, M.Tr(lang, UI_KEYS.ROLE_NAME[r]), (r == rIdx) and U.INK or U.MID, 5.8, 0)
            R:UiText(224, ry, 162, 15, cbCache[ck + 1], (r == rIdx) and U.ACCENT or U.LOW, 5.8, 2)
        end

        -- 居中纵向操作按钮组
        local opts = doneOk and CLEAR_OPTS_DONE or CLEAR_OPTS_NORM
        local nOpts = #opts
        local baseY = doneOk and 167 or 184
        local gapY  = doneOk and 22 or 23
        local btnW  = doneOk and 220 or 184
        local btnX  = (LOGIC_W - btnW) * 0.5
        for i = 0, nOpts - 1 do
            local sel = (i == self.menuCursor)
            local y = baseY + i * gapY
            local isFinishBtn = doneOk and (i == 1)
            if i == 0 and sel then
                R:UiRect(btnX, y - 1, btnW, 18, U.ACCENT)
                R:UiText(btnX, y, btnW, 16, M.Tr(lang, opts[1]), U.ACCENT_TXT, 6.4, 1)
            elseif isFinishBtn then
                R:UiOutlineBox(btnX, y - 1, btnW, 18, sel and U.BG2 or U.BG1, U.OK, 1.0)
                if sel then R:UiRect(btnX, y + 1, 2.0, 14, U.OK) end
                R:UiText(btnX, y, btnW, 16, M.Tr(lang, opts[i + 1]), U.OK, 6.2, 1)
            else
                if sel then
                    R:UiOutlineBox(btnX, y - 1, btnW, 18, U.BG2, U.LINE_HI, 1.0)
                    R:UiRect(btnX, y + 1, 2.0, 14, U.ACCENT)
                elseif i == 0 then
                    R:UiOutlineBox(btnX, y - 1, btnW, 18, U.BG1, U.ACCENT, 1.0)
                end
                R:UiText(btnX, y, btnW, 16, M.Tr(lang, opts[i + 1]), sel and U.INK or U.MID, 6.2, 1)
            end
            R:AddClickArea(btnX, y - 1, btnW, 18, nil, nil, self.clearClickCbs[i])
        end
    end

    function Game:RenderPauseDrawer(R, lang)
        local U = M.UICOL
        R:FullSpanUiRect(R.viewY0 - 20.0, R.viewH + 40.0, RGBA(14, 14, 13, 138))

        -- 左侧 184px 暗色极简抽屉（右侧 62% 完整透出暂停的真实战场，且顶部 HUD 已隐去）
        local leftEdge = R.viewX0 - 40.0
        local topEdge  = R.viewY0 - 20.0
        local fullH    = R.viewH + 40.0
        R:UiRect(leftEdge, topEdge, 184.0 - leftEdge, fullH, U.BG0)
        R:UiRect(184.0, topEdge, 1.0, fullH, U.LINE)

        R:UiText(16, 12, 158, 20, M.Tr(lang, self.wonderlandCompleted and "PAUSE_TITLE_DONE" or "PAUSE_TITLE"), U.INK, 9.0, 0)
        R:UiText(16, 33, 158, 13, M.Tr(lang, UI_KEYS.LVL_NAME[self.selectedLevel]), U.LOW, 5.0, 0)
        R:UiRect(16, 48, 152, 1.0, U.LINE)

        local sc = self.strCache
        local isMobDev = self.input.isMobileTouch
        local detailLvl = ((CONFIG.TERRAIN_DETAIL_LEVEL or 1) >= 2) and 2 or 1
        local pKey = (lang or 0) * 16 + (isMobDev and 8 or 0) + (detailLvl == 2 and 4 or 0) + (self.input.showTouchPad and 2 or 0)
        if sc.pauseDynKey ~= pKey then
            sc.pauseDynKey = pKey
            local detailTag = (detailLvl >= 2) and "高精" or "均衡"
            sc.pauseDetMob = M.Tr(lang, "MENU_DETAIL") .. " · " .. detailTag
            sc.pauseDetPc  = M.Tr(lang, "MENU_DETAIL_PC") .. " · " .. detailTag
            sc.pauseTouch  = M.Tr(lang, "PAUSE_TOUCH") .. " · " .. (self.input.showTouchPad and "开" or "关")
        end
        local pItems = self.menuItemsScratch
        local nItems, grpBreak2
        if isMobDev then
            grpBreak2 = 5
            nItems = 8
            pItems[1] = M.Tr(lang, "PAUSE_RESUME")
            pItems[2] = M.Tr(lang, "PAUSE_RESTART_M")
            pItems[3] = M.Tr(lang, "PAUSE_GUIDE")
            pItems[4] = M.Tr(lang, "PAUSE_KEYS")
            pItems[5] = sc.pauseDetMob
            pItems[6] = M.Tr(lang, "PAUSE_LEVEL_SEL")
            pItems[7] = M.Tr(lang, "PAUSE_TITLE_SCR")
            pItems[8] = M.Tr(lang, self.wonderlandCompleted and "MENU_EXIT_DONE" or "PAUSE_EXIT")
            pItems[9] = nil
        else
            grpBreak2 = 6
            nItems = 9
            pItems[1] = M.Tr(lang, "PAUSE_RESUME")
            pItems[2] = M.Tr(lang, "PAUSE_RESTART")
            pItems[3] = M.Tr(lang, "PAUSE_GUIDE")
            pItems[4] = M.Tr(lang, "PAUSE_KEYS")
            pItems[5] = sc.pauseTouch
            pItems[6] = sc.pauseDetPc
            pItems[7] = M.Tr(lang, "PAUSE_LEVEL_SEL")
            pItems[8] = M.Tr(lang, "PAUSE_TITLE_SCR")
            pItems[9] = M.Tr(lang, self.wonderlandCompleted and "MENU_EXIT_DONE" or "PAUSE_EXIT")
        end

        local stepY = (nItems >= 9) and 20 or 22
        local curY = 56
        for i = 0, nItems - 1 do
            if i == 2 or i == grpBreak2 then curY = curY + 7 end
            local sel = (i == self.menuCursor)
            if sel then
                R:UiRect(12, curY - 1, 160, 18, U.BG2)
                R:UiRect(12, curY + 1, 2.0, 14, U.ACCENT)
            end
            local exitCol = self.wonderlandCompleted and U.OK or U.LOW
            local col = sel and U.INK or ((i == nItems - 1) and exitCol or U.MID)
            R:UiText(22, curY, 146, 16, pItems[i + 1], col, 6.0, 0)
            R:AddClickArea(12, curY - 1, 160, 18, nil, nil, self.pauseClickCbs[i])
            curY = curY + stepY
        end
    end

    function Game:RenderEndingCelebrationLayer(R, dawnProgress, groundY)
        R:DrawEndingMeadowBackdrop(dawnProgress, self.frameTick, groundY)
        -- 草坡背景独占前 96 槽、烟花粒子独占 97..160 槽，彻底隔离后方三只小恐龙槽位零位移
        R:SealWorldBandFixed(96)
        R:DrawParticlesOnly(self.particles, 0, 0)
        R:SealWorldBandFixed(160)
        for r = 0, 2 do
            local dx = math_floor(self.endingDinoX[r])
            local dy = math_floor(self.endingDinoY[r])
            if self.endingDinoGrav[r] > 0 and dy + 15 <= groundY + 1 then
                R:WorldRect(dx + 2, groundY, 8, 1.2, RGBA(16, 15, 14, 105))
            end
            R:DrawLittleDino(dx, dy, self.endingDinoFace[r], self.endingDinoGrav[r], r,
                self.endingDinoWalkPh[r], self.frameTick * 6 + r * 11,
                self.endingDinoVx[r], self.endingDinoVy[r], self.endingDinoOnGnd[r], false, 12, self.frameTick,
                (r == 2), false, false)
        end
    end

    function Game:RenderEndingCgScreen(R, lang, alpha)
        local U = M.UICOL
        local groundY = self:EndingGroundY()
        if self.endingCgTimer < 2.25 then
            if self.camera.viewW ~= R.camViewW or self.camera.viewH ~= R.camViewH then
                self.camera:SetViewport(R.camViewW, R.camViewH)
                self.camera:ClampToBounds(self.map)
                self.camera.prevX = self.camera.x
                self.camera.prevY = self.camera.y
            end
            local camX, camY = self.camera:Interpolated(alpha)
            if self.shakeTimer > 0.0 and self.shakeAmp > 0.0 then
                camX = camX + Util.FastCos64(self.frameTick * 17) * (self.shakeAmp / 127.0)
                camY = camY + Util.FastSin64(self.frameTick * 23) * (self.shakeAmp / 127.0)
            end
            local hud = self.previewHudCache
            hud.levelIdx = 5; hud.roleIdx = self.selectedRole; hud.hideHud = true
            hud.worldClipX0 = nil; hud.worldClipX1 = nil; hud.isPaused = false; hud.bossSignDismissed = true
            R:DrawWorld(self.map, self.player, M.ROLES[self.selectedRole], self.entities, self.particles,
                nil, camX, camY, alpha, self.frameTick, hud, lang)
            if self.boss.active then
                R:DrawBossDefeated(self.boss, Util.FastFloor(camX), Util.FastFloor(camY), alpha, self.frameTick)
            end
            if self.endingCgTimer > 1.80 then
                local f = Util.Clamp((self.endingCgTimer - 1.80) / 0.45, 0.0, 1.0)
                R:FullSpanUiRect(R.viewY0 - 20.0, R.viewH + 40.0, RGBA(20, 20, 19, Util.FastFloor(f * 255.0)))
            end
        else
            local a2 = self.endingCgTimer - 2.25
            self:RenderEndingCelebrationLayer(R, Util.Clamp(a2 / 1.85, 0.0, 1.0), groundY)
            if a2 < 0.42 then
                local f = 1.0 - Util.Clamp(a2 / 0.42, 0.0, 1.0)
                R:FullSpanUiRect(R.viewY0 - 20.0, R.viewH + 40.0, RGBA(20, 20, 19, Util.FastFloor(f * 255.0)))
            elseif self.endingCgTimer > 5.90 then
                local f = Util.Clamp((self.endingCgTimer - 5.90) / 0.65, 0.0, 1.0)
                R:FullSpanUiRect(R.viewY0 - 20.0, R.viewH + 40.0, RGBA(20, 20, 19, Util.FastFloor(f * 215.0)))
            end
        end
        R:DrawDarkEdgeFade(0, 14, 18, 0)
        if self.endingCgTimer > 0.35 then
            R:UiOutlineBox(LOGIC_W - 142, LOGIC_H - 22, 134, 16, U.GLASS, U.LINE, 1.0)
            R:UiText(LOGIC_W - 140, LOGIC_H - 21, 130, 14, M.Tr(lang, "END_SKIP_HINT"), U.MID, 4.8, 1)
            local topHit = (R.safeY0 or 0.0) + 28.0
            R:AddClickArea(R.viewX0, topHit, R.viewW, (R.viewY1 or LOGIC_H) - topHit, nil, nil, self.endingSkipCb)
        end
    end

    function Game:RenderEndingStatsScreen(R, lang)
        local U = M.UICOL
        local groundY = self:EndingGroundY()
        self:RenderEndingCelebrationLayer(R, 1.0, groundY)
        R:DrawDarkEdgeFade((R.safeH or LOGIC_H) - 76.0, 36.0, 0.0, 0.0)
        R:FullSpanUiRect(R.viewY0 - 16.0, R.viewH + 32.0, RGBA(20, 20, 19, 72))

        -- 左上轻量跳过直达终章按钮（手机纯触屏与键鼠通用）
        local sx0 = (R.safeX0 or 0.0) + 8.0
        local sy0 = (R.safeY0 or 0.0) + 6.0
        R:UiOutlineBox(sx0, sy0, 48, 17, U.GLASS, U.LINE, 1.0)
        R:UiText(sx0, sy0 + 1, 48, 15, "跳过 >>", U.MID, 5.2, 1)
        R:AddClickArea(sx0 - 2, sy0 - 2, 52, 21, nil, nil, self.endingJumpEndCb)

        R:UiRect(LOGIC_W * 0.5 - 46, 13, 4, 4, U.ACCENT)
        R:UiText(LOGIC_W * 0.5 - 38, 9, 128, 12, M.Tr(lang, "END_EYEBROW"), U.LOW, 4.8, 0)
        R:UiText(20, 21, 440, 24, M.Tr(lang, "END_TITLE"), U.ACCENT, 12.2, 1)

        local totalCleared = 0
        local roleCleared = self.roleClearedScratch
        roleCleared[0], roleCleared[1], roleCleared[2] = 0, 0, 0
        for lv = 0, M.MAX_LEVELS - 1 do
            for r = 0, 2 do
                if self.cleared[lv][r] then
                    totalCleared = totalCleared + 1
                    roleCleared[r] = roleCleared[r] + 1
                end
            end
        end
        local totalGems, maxGems = 0, 0
        for lv = 0, 4 do
            totalGems = totalGems + self:CountCollectedGems(lv)
            maxGems = maxGems + self:GetTotalGems(lv)
        end
        local rIdx = Util.Clamp(self.selectedRole, 0, 2)
        local bossBest = self.bestTicks[5][rIdx] or 0
        local bRoles = (self.cleared[5][0] and 1 or 0) + (self.cleared[5][1] and 1 or 0) + (self.cleared[5][2] and 1 or 0)

        local sc = self.strCache
        if sc.endTimeTicks ~= self.levelTicks then
            sc.endTimeTicks = self.levelTicks
            sc.endTimeStr = string.format("%.2f 秒", self.levelTimeSec)
        end
        if sc.endBossBest ~= bossBest then
            sc.endBossBest = bossBest
            sc.endBossBestStr = (bossBest > 0) and string.format("最佳 %.2f秒", bossBest / 60.0) or "最佳 —"
        end
        if sc.endProg ~= totalCleared then
            sc.endProg = totalCleared
            sc.endProgStr = string.format("%d / %d", totalCleared, M.MAX_LEVELS * 3)
        end
        local gemPairKey = totalGems * 256 + maxGems
        if sc.endGemKey ~= gemPairKey then
            sc.endGemKey = gemPairKey
            sc.endGemStr = string.format("%d / %d", totalGems, maxGems)
        end
        if sc.endBRoles ~= bRoles then
            sc.endBRoles = bRoles
            sc.endBRolesStr = string.format("首领 %d/3 角色", bRoles)
        end

        local cW, cH = 186, 44
        local cL, cR = 48, 246
        local rT, rB = 56, 106

        -- 卡片 1：首领战用时
        R:UiOutlineBox(cL, rT, cW, cH, U.BG1, U.LINE, 1.0)
        R:UiText(cL + 10, rT + 4, 120, 12, M.Tr(lang, "END_BOSS_TIME"), U.LOW, 4.8, 0)
        R:UiText(cL + 10, rT + 17, 100, 18, sc.endTimeStr, U.INK, 8.6, 0)
        R:UiText(cL + 96, rT + 25, 82, 12, sc.endBossBestStr, U.ACCENT, 4.8, 2)

        -- 卡片 2：六关全角色进度
        R:UiOutlineBox(cR, rT, cW, cH, U.BG1, U.LINE, 1.0)
        R:UiText(cR + 10, rT + 4, 140, 12, M.Tr(lang, "END_STAGE_PROG"), U.LOW, 4.8, 0)
        R:UiText(cR + 10, rT + 17, 74, 18, sc.endProgStr, (totalCleared >= 18) and U.OK or U.INK, 8.6, 0)
        for r = 0, 2 do
            local bx = cR + 86 + r * 30
            local fw = Util.FastFloor((roleCleared[r] * 24) / M.MAX_LEVELS)
            R:UiRect(bx, rT + 28, 24, 4, U.BG2)
            if fw > 0 then R:UiRect(bx, rT + 28, fw, 4, U.ROLE[r]) end
        end

        -- 卡片 3：全关宝石总收集
        R:UiOutlineBox(cL, rB, cW, cH, U.BG1, U.LINE, 1.0)
        R:UiText(cL + 10, rB + 4, 140, 12, M.Tr(lang, "END_GEM_TOTAL"), U.LOW, 4.8, 0)
        local allG = (maxGems > 0 and totalGems >= maxGems)
        R:UiText(cL + 10, rB + 17, 100, 18, sc.endGemStr, allG and U.WARN or U.INK, 8.6, 0)
        if allG then
            R:UiText(cL + 114, rB + 25, 64, 12, "[全收集]", U.OK, 4.8, 2)
        end

        -- 卡片 4：本次出战恐龙
        R:UiOutlineBox(cR, rB, cW, cH, U.BG1, U.LINE, 1.0)
        R:UiText(cR + 10, rB + 4, 140, 12, M.Tr(lang, "END_HERO_USED"), U.LOW, 4.8, 0)
        R:UiRect(cR + 10, rB + 23, 5, 5, U.ROLE[rIdx])
        R:UiText(cR + 20, rB + 18, 92, 16, M.Tr(lang, UI_KEYS.ROLE_NAME[rIdx]), U.ROLE[rIdx], 6.4, 0)
        R:UiText(cR + 102, rB + 26, 76, 12, sc.endBRolesStr, U.MID, 4.6, 2)

        -- 底部 CTA 按钮 -> 滚动鸣谢
        R:UiRect(148, 166, 184, 19, U.ACCENT)
        R:UiText(148, 167, 184, 17, M.Tr(lang, "END_TO_CREDITS"), U.ACCENT_TXT, 6.4, 1)
        R:AddClickArea(146, 164, 188, 23, nil, nil, self.endingToCredCb)
        R:UiText(20, 192, 440, 12, M.Tr(lang, "END_STATS_HINT"), U.LOW, 4.6, 1)
    end

    function Game:RenderEndingCreditsScreen(R, lang, alpha)
        local U = M.UICOL
        local groundY = self:EndingGroundY()
        self:RenderEndingCelebrationLayer(R, 1.0, groundY)
        R:FullSpanUiRect(R.viewY0 - 16.0, R.viewH + 32.0, RGBA(20, 20, 19, 200))
        R:DrawDarkEdgeFade(20.0, 34.0, 24.0, 10.0)

        -- 静态顶部跳过按钮与底部加速提示先入固定槽位，避免随滚动条目滚出而每帧位移重建
        if not self.endingCredDone then
            local sx0 = (R.safeX0 or 0.0) + 8.0
            local sy0 = (R.safeY0 or 0.0) + 6.0
            R:UiOutlineBox(sx0, sy0, 48, 17, U.GLASS, U.LINE, 1.0)
            R:UiText(sx0, sy0 + 1, 48, 15, "跳过 >>", U.MID, 5.2, 1)
            R:AddClickArea(sx0 - 2, sy0 - 2, 52, 21, nil, nil, self.endingJumpEndCb)

            local accel = self.input:IsHeld(ACT.DOWN) or self.input:IsHeld(ACT.UP)
                       or self.input:IsHeld(ACT.LEFT) or self.input:IsHeld(ACT.RIGHT)
                       or self.input:IsHeld(ACT.JUMP) or self.endingHoldAccel
            R:UiText(20, LOGIC_H - 18, 440, 13, M.Tr(lang, accel and "CRED_ACCEL_ON" or "CRED_ACCEL_HINT"),
                accel and U.ACCENT or U.LOW, 4.8, 1)
            -- 全屏按住加速（严格位于顶部跳过/退出栏下方，零热区冲突）
            local topHit = (R.safeY0 or 0.0) + 28.0
            R:AddClickArea(R.viewX0, topHit, R.viewW, (R.viewY1 or LOGIC_H) - topHit, self.endingCredDownCb, self.endingCredUpCb, nil)
        end

        local smoothScroll = Util.Lerp(self.endingPrevCredScroll, self.endingCredScroll, Util.Clamp(alpha or 1.0, 0.0, 1.0))
        local baseY = 214.0 - smoothScroll
        local topGone, topFull, botFull, botGone = 16, 54, 168, 202
        local isPix = M.IsPixelTextMode()
        for i = 1, #ENDING_CRED_ROWS do
            local row = ENDING_CRED_ROWS[i]
            local y = baseY + row.y
            local baseCol = U[row.col] or U.INK
            local show = true
            local col = baseCol
            local isFin = (row.key == "CRED_FIN")
            if ((not isFin) and y <= topGone) or y >= botGone then
                show = false
            elseif (not isFin) and y < topFull then
                col = Util.LerpRGBA(U.BG0, baseCol, (y - topGone) / (topFull - topGone))
            elseif y > botFull then
                col = Util.LerpRGBA(U.BG0, baseCol, (botGone - y) / (botGone - botFull))
            end
            if show then
                local txt = row.raw or M.Tr(lang, row.key)
                R:UiText(20, y, 440, 22, txt, col, row.sz, 1)
            elseif not isPix then
                -- 原生模式下为滚出条目保留透明占位槽，使后续条目永不错位、零文本网格重建
                R:UiText(20, -120, 440, 22, " ", RGBA(0, 0, 0, 0), row.sz, 1, nil, false)
            end
        end

        if self.endingCredDone then
            -- 滚完自动停在终章谢幕按钮：置顶高亮绿框 [完成结算并退出] + [重返第 1 关] / [再战首领] / [返回选关]
            R:UiRect(LOGIC_W * 0.5 - 72, 68, 144, 1.0, U.LINE)
            local btnW = 220
            local btnX = (LOGIC_W - btnW) * 0.5
            for i = 0, 3 do
                local sel = (i == self.menuCursor)
                local y = 80 + i * 24
                if i == 0 then
                    R:UiOutlineBox(btnX, y - 1, btnW, 19, sel and U.OK or U.BG1, U.OK, 1.2)
                    if not sel then R:UiRect(btnX, y + 1, 2.0, 15, U.OK) end
                    R:UiText(btnX, y, btnW, 17, M.Tr(lang, ENDING_CRED_OPTS[1]), sel and U.ACCENT_TXT or U.OK, 6.4, 1)
                else
                    if sel then
                        R:UiOutlineBox(btnX, y - 1, btnW, 19, U.BG2, U.LINE_HI, 1.0)
                        R:UiRect(btnX, y + 1, 2.0, 15, U.ACCENT)
                    else
                        R:UiOutlineBox(btnX, y - 1, btnW, 19, U.BG1, U.LINE, 1.0)
                    end
                    R:UiText(btnX, y, btnW, 17, M.Tr(lang, ENDING_CRED_OPTS[i + 1]), sel and U.INK or U.MID, 6.2, 1)
                end
                R:AddClickArea(btnX, y - 1, btnW, 19, nil, nil, self.endingBtnCbs[i])
            end
        end
    end

    function Game:RenderFrame(alpha)
        local R = self.renderer
        if not R.ready then return end
        local lang = self.lang
        local scr = self.screen

        if scr == SCR.EXITED then
            -- 收起全屏界面并放行事件给原生退出菜单，仅底部居中保留恢复条
            R:BeginFrame(RGBA(0, 0, 0, 0))
            R:DrawMobileTouchOverlay(
                SCR.EXITED, self.player, M.ROLES[self.selectedRole], self.selectedRole, self.roleSwapCooldown,
                self.input.touchBtnActive or EMPTY_TBL, self.input.touchBindings, lang, self.wonderlandCompleted
            )
            R:EndFrame()
            return
        elseif scr == SCR.TITLE then
            self:RenderTitleScreen(R, lang)
        elseif scr == SCR.ROLE_SELECT then
            self:RenderSelectScreen(R, lang)
        elseif scr == SCR.ROLE_GUIDE then
            self:RenderGuideScreen(R, lang)
        elseif scr == SCR.KEY_INFO then
            self:RenderKeyInfoScreen(R, lang)
        elseif scr == SCR.LEVEL_CLEAR then
            self:RenderClearScreen(R, lang)
        elseif scr == SCR.ENDING_CG then
            self:RenderEndingCgScreen(R, lang, alpha)
        elseif scr == SCR.ENDING_STATS then
            self:RenderEndingStatsScreen(R, lang)
        elseif scr == SCR.ENDING_CREDITS then
            self:RenderEndingCreditsScreen(R, lang, alpha)
        else
            if self.camera.viewW ~= R.camViewW or self.camera.viewH ~= R.camViewH then
                self.camera:SetViewport(R.camViewW, R.camViewH)
                self.camera:ClampToBounds(self.map)
                self.camera.prevX = self.camera.x
                self.camera.prevY = self.camera.y
            end
            local camX, camY = self.camera:Interpolated(alpha)
            if scr == SCR.PLAYING and self.shakeTimer > 0.0 and self.shakeAmp > 0.0 then
                camX = camX + Util.FastCos64(self.frameTick * 17) * (self.shakeAmp / 127.0)
                camY = camY + Util.FastSin64(self.frameTick * 23) * (self.shakeAmp / 127.0)
            end
            local hud = self.hudCache
            hud.levelIdx = self.selectedLevel
            hud.roleIdx = self.selectedRole
            hud.gemsCollected = self.gemsInRun
            hud.gemsTotal = self.map.totalGems
            hud.levelTimeSec = self.levelTimeSec
            hud.swapCooldown = self.roleSwapCooldown
            hud.showcaseBannerT = self.showcaseBannerT
            hud.checkpointBannerT = self.checkpointBannerT
            hud.puzzleBannerT = self.puzzleBannerT
            hud.puzzleBannerText = self.puzzleBannerText
            hud.nearbySignIdx = self.activeSignIdx
            hud.bossSignDismissed = self.bossSignDismissed
            hud.debugOverlay = self.debugOverlay
            hud.fps = self.smoothedFps
            hud.showTouchPad = self.input.showTouchPad
            hud.isPaused = (scr == SCR.PAUSED)
            hud.bossGhostHp = self.bossGhostHp
            R:DrawWorld(self.map, self.player, M.ROLES[self.selectedRole], self.entities, self.particles,
                self.map.isBossArena and self.boss or nil, camX, camY, alpha, self.frameTick, hud, lang)

            if scr == SCR.PAUSED then
                self:RenderPauseDrawer(R, lang)
            end
        end

        if self.input.showTouchPad then
            R:DrawMobileTouchOverlay(
                scr, self.player, M.ROLES[self.selectedRole], self.selectedRole, self.roleSwapCooldown,
                self.input.touchBtnActive or EMPTY_TBL, self.input.touchBindings, lang, self.wonderlandCompleted
            )
        end

        R:EndFrame()
    end

    function Game:ResolvePrefabIds(hostCtrl)
        local function readParamInt(name, fallback)
            if script and script.GetParam then
                local ok, val = pcall(function() return script:GetParam(name) end)
                if ok and type(val) == "number" and val > 0 then return Util.FastFloor(val) end
                if ok and type(val) == "string" then
                    local n = tonumber(val)
                    if n and n > 0 then return Util.FastFloor(n) end
                end
            end
            return fallback
        end

        local textId  = readParamInt("TextPrefabId",  CONFIG.TEXT_PREFAB_ID)
        local rectId  = readParamInt("RectPrefabId",  CONFIG.RECT_PREFAB_ID)
        local clickId = readParamInt("ClickPrefabId", CONFIG.CLICK_PREFAB_ID)

        -- 兜底从名为 TextRef / RectRef / ClickRef 的子控件读取模板索引
        if hostCtrl and hostCtrl.GetChild then
            local function probeRef(childName, cur)
                if cur > 0 then return cur end
                local ok, ch = pcall(function() return hostCtrl:GetChild(childName) end)
                if ok and ch then
                    local ok2, refIdx = pcall(function() return ch.referencedPrefabIndex or ch.prefabIndex end)
                    if ok2 and type(refIdx) == "number" and refIdx > 0 then
                        pcall(function() ch:SetVisible(false) end)
                        return Util.FastFloor(refIdx)
                    end
                end
                return 0
            end
            textId  = probeRef("TextRef", textId)
            rectId  = probeRef("RectRef", rectId)
            clickId = probeRef("ClickRef", clickId)
        end

        return rectId, textId, clickId
    end

    function Game:Start(hostCtrl)
        self.lang = Bridge.DetectInitialLanguage()
        -- 允许通过脚本变量 TextRenderMode ("native" / "pixel") 覆盖默认渲染模式
        if script and script.GetParam then
            local okM, modeVal = pcall(function() return script:GetParam("TextRenderMode") end)
            if okM and type(modeVal) == "string" then
                local lm = string.lower(modeVal)
                if lm == "native" or lm == "pixel" then
                    CONFIG.TEXT_RENDER_MODE = lm
                end
            end
        end
        local rectId, textId, clickId = self:ResolvePrefabIds(hostCtrl)
        if textId <= 0 then
            if printerr then
                printerr("[DinoAdventure] 未配置客户端文本框模板索引！请在「客户端脚本资源管理器 -> 右键脚本 -> 编辑脚本变量」中设置 TextPrefabId（或在脚本顶部 CONFIG.TEXT_PREFAB_ID 填入模板索引）。")
            end
            return false
        end
        if not self.renderer:Init(hostCtrl, rectId, textId, clickId) then
            if printerr then
                printerr("[DinoAdventure] 客户端控件池初始化失败，请确认 TextPrefabId / RectPrefabId 为已保存的客户端控件模板根节点索引。")
            end
            return false
        end
        self.input:BindHost(hostCtrl)
        -- PC 端默认完整石纹细节(2)，手机端默认均衡档(1)
        if CONFIG.TERRAIN_DETAIL_AUTO and (not self.input.isMobileDevice) then
            CONFIG.TERRAIN_DETAIL_LEVEL = 2
        end
        if script and script.GetParam then
            local okD, dVal = pcall(function() return script:GetParam("TerrainDetail") end)
            local dn = tonumber(dVal)
            if okD and dn and (dn == 1 or dn == 2) then
                CONFIG.TERRAIN_DETAIL_LEVEL = dn
            end
        end
        self:SetScreen(SCR.TITLE, 0)
        self.started = true
        -- 首次进入延迟 >= 1.5s 且等待场景就绪后再发主菜单 BGM，避免加载期丢包
        if CONFIG.BGM_IDS and CONFIG.BGM_IDS.TITLE and CONFIG.BGM_IDS.TITLE > 0 then
            Bridge.SendStageBgmSignal(CONFIG.BGM_IDS.TITLE, 1.5)
        end
        self:RenderFrame(1.0)
        if print then
            print(string.format("[DinoAdventure] 初始化完成！TextPrefabId=%d, RectPrefabId=%d (%s, imgId=%s, imgType=%s), ClickPrefabId=%d (%s), TextMode=%s (%s), Detail=%d, MobileTouch=%s",
                textId, rectId, tostring(self.renderer.rectCtrlType), tostring(self.renderer.rectImageId), tostring(self.renderer.rectImageType),
                clickId, tostring(self.renderer.clickCtrlType), tostring(CONFIG.TEXT_RENDER_MODE),
                M.IsPixelTextMode() and "点阵兜底" or "原生自定义可见文本", CONFIG.TERRAIN_DETAIL_LEVEL or 1, tostring(self.input.showTouchPad)))
            print("[DinoAdventure] 快捷键：P/退格=暂停(Esc归原神), F5=调试, F7=PC触控预览, F8=原生/点阵字, F9=高帧率/极致石纹")
            if clickId <= 0 then
                print("[DinoAdventure] 提示：未配置 ClickPrefabId，当前支持键鼠与手柄；如需手机端半透明按键触控或鼠标点选菜单，请将「光标检测区域」模板索引填入脚本变量 ClickPrefabId。")
            elseif string.find(tostring(self.renderer.clickCtrlType), "Button", 1, true) then
                print("[DinoAdventure] 警告：当前 ClickPrefabId 是预设按钮 (PresetButton)！在部分手机端预设按钮可能限制双指同时按下，强烈建议将 ClickPrefabId 改为「光标检测区域 (ClientUICursorEventAreaControl)」模板以获得完整多点触控与长按！")
            end
        end
        return true
    end

    function Game:StepFrame(dt)
        if not self.renderer.ready then return end
        if not Util.IsFinite(dt) or dt < 0.0 then dt = FIXED_DT end
        if dt > 0.1 then dt = 0.1 end
        Bridge.AdvanceClock(dt)
        if dt > 0.0001 then
            self.smoothedFps = self.smoothedFps * 0.90 + (1.0 / dt) * 0.10
        end

        self.accum = self.accum + dt
        local steps = 0
        while self.accum >= FIXED_DT and steps < CONFIG.MAX_STEPS_PER_FRAME do
            self:UpdateFixedTick()
            self.accum = self.accum - FIXED_DT
            steps = steps + 1
        end
        -- 限制累积步数防止低帧螺旋（对齐 C++ FixedClock::Advance 归零余量避免次帧二次补帧）
        if steps >= CONFIG.MAX_STEPS_PER_FRAME and self.accum >= FIXED_DT then
            self.accum = 0.0
        end
        local alpha = Util.Clamp(self.accum / FIXED_DT, 0.0, 1.0)
        self:RenderFrame(alpha)
    end

    function Game:HandleServerCommand(signalName, params)
        if type(params) ~= "table" or #params == 0 then return end
        local cmd = tostring(params[1])
        if cmd == "load" and params[2] then
            local lv = Util.Clamp(Util.FastFloor(tonumber(params[2]) or 1) - 1, 0, M.MAX_LEVELS - 1)
            local rl = Util.Clamp(Util.FastFloor(tonumber(params[3]) or 1) - 1, 0, 2)
            if self:LoadLevel(lv, rl, 1337 + lv * 97 + rl * 31) then
                self:SetScreen(SCR.PLAYING)
            end
        elseif cmd == "title" then
            self:SetScreen(SCR.TITLE, 0)
        elseif cmd == "touch_on" then
            self.input.showTouchPad = true
        elseif cmd == "touch_off" then
            -- 手机纯触屏下忽略远程关闭触控指令
            if not self.input.isMobileTouch then
                self.input.showTouchPad = false
                self.input:ClearTouchHeld()
            end
        end
    end

    function Game:Destroy()
        self.input:UnbindHost()
        self.renderer:Destroy()
    end

    M.Game = Game
end

-- 客户端脚本生命周期回调
local g_game = nil

local function SafeCall(tag, fn, ...)
    local ok, err = xpcall(fn, debug.traceback, ...)
    if not ok then
        if printerr then printerr("[DinoAdventure][" .. tag .. "] " .. tostring(err))
        elseif print then print("[DinoAdventure][" .. tag .. "] " .. tostring(err)) end
    end
end

function OnInit()
    SafeCall("OnInit", function()
        g_game = M.Game.New()
    end)
end

function OnStart()
    SafeCall("OnStart", function()
        if not g_game then g_game = M.Game.New() end
        local host = (script and script.object) or nil
        if (not host) and game and game.GetClientUIRoots then
            local roots = game.GetClientUIRoots()
            if roots and roots[1] then host = roots[1] end
        end
        local okStart = g_game:Start(host)
        g_game.initOk = (okStart == true)
        if not g_game.initOk then
            if script and script.EnableUpdate then
                pcall(function() script:EnableUpdate(false) end)
            end
            if printerr then
                printerr("[DinoAdventure] OnStart 初始化失败，已停止启用 OnUpdate 与服务器信号监听（避免空转）。请检查 TextPrefabId / RectPrefabId。")
            end
            return
        end
        -- 默认不开启 OnUpdate，仅初始化成功后显式启用
        if script and script.EnableUpdate then
            script:EnableUpdate(true)
        end
        if script and script.RegisterServerSignalHandler then
            script:RegisterServerSignalHandler("DinoServerCmd", function(sigName, sigParams)
                if g_game and g_game.initOk then g_game:HandleServerCommand(sigName, sigParams) end
            end)
            script:RegisterServerSignalHandler("DinoLoadProgress", function(sigName, sigParams)
                if g_game and g_game.initOk then g_game:ApplyCloudProgress(sigParams) end
            end)
        end
    end)
end

function OnEnable()
    SafeCall("OnEnable", function()
        if g_game and g_game.initOk and script and script.EnableUpdate then
            script:EnableUpdate(true)
        end
    end)
end

function OnDisable()
    SafeCall("OnDisable", function()
        if g_game then
            if g_game.renderer then g_game.renderer:ReleaseAllTouches() end
            if g_game.input then
                g_game.input:ClearAllHeld()
                g_game.input:ResetPhysicalKeys()
            end
        end
    end)
end

local debug_traceback = debug and debug.traceback

local function RunUpdateStep(dt)
    if g_game and g_game.initOk then
        g_game:StepFrame(dt)
    end
end

function OnUpdate(dt)
    local ok, err
    if debug_traceback then
        ok, err = xpcall(RunUpdateStep, debug_traceback, dt)
    else
        ok, err = pcall(RunUpdateStep, dt)
    end
    if not ok then
        if printerr then printerr("[DinoAdventure][OnUpdate] " .. tostring(err))
        elseif print then print("[DinoAdventure][OnUpdate] " .. tostring(err)) end
    end
end

function OnLevelUpdate(dt)
    -- 主循环由 OnUpdate 驱动（不受关卡时停影响，保证暂停与菜单交互）
end

function OnDestroy()
    SafeCall("OnDestroy", function()
        if script and script.UnregisterServerSignalHandler then
            pcall(function() script:UnregisterServerSignalHandler("DinoServerCmd") end)
            pcall(function() script:UnregisterServerSignalHandler("DinoLoadProgress") end)
        end
        if g_game then
            g_game.initOk = false
            g_game:Destroy()
            g_game = nil
        end
    end)
end
