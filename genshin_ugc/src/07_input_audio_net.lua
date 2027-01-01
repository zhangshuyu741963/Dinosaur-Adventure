-- 输入系统（键鼠 / 手柄 / 手机离散触控）、2D 音效与服务器信号桥接
do
    local Util   = M.Util
    local ACT    = M.ACT
    local CONFIG = M.CONFIG

    local Input = {}
    Input.__index = Input

    function Input.New()
        local self = setmetatable({
            -- 按具体按键名去重，防止系统长按连发造成松手粘滞
            kbHeld      = {},
            padHeld     = {},
            touchHeld   = {},
            stickHeld   = {},
            kbKeyDown   = {},
            kbKeyAct    = {},
            padKeyDown  = {},
            padKeyAct   = {},
            pulseKeyDown = {},
            pulseKeyLastSec = {},
            clockSec    = 0.0,

            held = 0,
            prevHeld = 0,
            pressed = 0,
            released = 0,

            directRolePick = -1,
            confirmPressed = false,
            cancelPressed  = false,
            exitPressed    = false,
            resumeMiniPressed = false,
            debugToggle    = false,
            touchToggle     = false,
            fontModeToggle  = false,
            detailToggle    = false,
            guideShortcut   = false,
            restartShortcut = false,

            listenersBound = false,
            listenerToken = 0,
            boundListeners = {},
            hostControl = nil,
            isSharedHost = false,
            savedHostProps = nil,
            isMobileDevice = false,
            isMobileTouch = false,
            isMobileController = false,
            lastDeviceType = nil,
            devicePollTicks = 0,
            showTouchPad = false,
            touchBindings = {},
            touchBtnActive = {},
            touchFingers = {},
            runLock = false,
        }, Input)

        for a = 0, ACT.COUNT - 1 do
            self.kbHeld[a] = 0
            self.padHeld[a] = 0
            self.touchHeld[a] = 0
            self.stickHeld[a] = false
        end
        return self
    end

    function Input:IsHeld(a)     return (self.held & (1 << a)) ~= 0 end
    function Input:IsPressed(a)  return (self.pressed & (1 << a)) ~= 0 end
    function Input:IsReleased(a) return (self.released & (1 << a)) ~= 0 end

    function Input:DetectDevice(forceInit)
        local dev = nil
        local hasDev = false
        if game and game.GetDevice and Enum and Enum.Device then
            local ok, d = pcall(game.GetDevice)
            if ok and d ~= nil then
                dev = d
                hasDev = true
            end
        end

        if not forceInit then
            if (not hasDev) or dev == self.lastDeviceType then
                return false
            end
        end

        local prevTouchPad = self.showTouchPad
        self.lastDeviceType = dev
        local isMobTouch = hasDev and Enum.Device.Mobile ~= nil and (dev == Enum.Device.Mobile)
        local isMobCtrl  = hasDev and Enum.Device.MobileController ~= nil and (dev == Enum.Device.MobileController)
        self.isMobileTouch      = isMobTouch
        self.isMobileController = isMobCtrl
        self.isMobileDevice     = isMobTouch or isMobCtrl

        if isMobTouch then
            -- 手机纯触屏模式锁定开启触控按键，防止误关导致无法操作
            self.showTouchPad = true
        elseif CONFIG.FORCE_TOUCH_UI ~= nil then
            self.showTouchPad = CONFIG.FORCE_TOUCH_UI
        else
            self.showTouchPad = false
        end

        -- 离开纯触屏并关闭触控层时清理残留触控状态
        if prevTouchPad and (not self.showTouchPad) then
            self:ClearTouchHeld()
        end
        return true
    end

    function Input:ClearTouchHeld()
        for a = 0, ACT.COUNT - 1 do self.touchHeld[a] = 0 end
        if self.touchBtnActive then
            for k in pairs(self.touchBtnActive) do self.touchBtnActive[k] = false end
        end
        if self.touchFingers then
            for _, bucket in pairs(self.touchFingers) do
                if type(bucket) == "table" then
                    for fk in pairs(bucket) do bucket[fk] = nil end
                end
            end
        end
        self.pendingTouchPause = false
        self.runLock = false
    end

    function Input:ToggleTouchPadSafe()
        -- 手机纯触屏禁止关闭触控层；PC 与 MobileController 允许切换
        if self.isMobileTouch then
            self.showTouchPad = true
            return false
        end
        self.showTouchPad = not self.showTouchPad
        if not self.showTouchPad then
            self:ClearTouchHeld()
        end
        return true
    end

    function Input:ClearAllHeld()
        -- 切屏仅清空触控与瞬时边沿，保留物理按键映射以维持去重并同步 held/prevHeld 抑制虚假上升沿
        for a = 0, ACT.COUNT - 1 do
            self.touchHeld[a] = 0
        end
        if self.touchBtnActive then
            for k in pairs(self.touchBtnActive) do self.touchBtnActive[k] = false end
        end
        if self.touchFingers then
            for _, bucket in pairs(self.touchFingers) do
                if type(bucket) == "table" then
                    for fk in pairs(bucket) do bucket[fk] = nil end
                end
            end
        end
        self.pendingTouchPause = false
        self.runLock = false
        self.confirmPressed = false
        self.cancelPressed = false
        self.exitPressed = false
        self.resumeMiniPressed = false
        self.directRolePick = -1
        self.restartShortcut = false
        self.guideShortcut = false
        self.debugToggle = false
        self.touchToggle = false
        self.fontModeToggle = false
        self.detailToggle = false

        local physMask = 0
        for a = 0, ACT.COUNT - 1 do
            if (self.kbHeld[a] or 0) > 0 or (self.padHeld[a] or 0) > 0 or self.stickHeld[a] then
                physMask = physMask | (1 << a)
            end
        end
        self.held = physMask
        self.prevHeld = physMask
        self.pressed = 0
        self.released = 0
    end

    -- 仅在 OnDisable / UnbindHost 可能丢失抬起事件时重置物理按键状态
    function Input:ResetPhysicalKeys()
        for a = 0, ACT.COUNT - 1 do
            self.kbHeld[a] = 0
            self.padHeld[a] = 0
            self.stickHeld[a] = false
        end
        for k in pairs(self.kbKeyDown) do self.kbKeyDown[k] = nil end
        for k in pairs(self.padKeyDown) do self.padKeyDown[k] = nil end
        for k in pairs(self.pulseKeyDown) do self.pulseKeyDown[k] = nil end
        for k in pairs(self.pulseKeyLastSec) do self.pulseKeyLastSec[k] = nil end
        self.held = 0
        self.prevHeld = 0
        self.pressed = 0
        self.released = 0
    end

    -- 退出态设为穿透以放行键鼠/手柄事件给原生退出菜单，恢复时还原拦截与 raycastTarget
    function Input:SetPassthrough(allowPassthrough)
        self.passthrough = (allowPassthrough == true)
        local hostCtrl = self.hostControl
        if not hostCtrl then return end
        local block = not self.passthrough
        pcall(function()
            hostCtrl.disableKeyEventPassthrough = block
            hostCtrl.disableCursorEventPassthrough = block
            hostCtrl.isolateNavigation = block
            hostCtrl.showCursor = true
            hostCtrl.raycastTarget = block
        end)
    end

    function Input:RecomputeTouchHeld()
        for a = 0, ACT.COUNT - 1 do self.touchHeld[a] = 0 end
        local btnAct = self.touchBtnActMap
        for btnId in pairs(self.touchBtnActive) do self.touchBtnActive[btnId] = false end
        for _, bucket in pairs(self.touchFingers) do
            for _, activeBtnId in pairs(bucket) do
                if activeBtnId then
                    self.touchBtnActive[activeBtnId] = true
                    local act = btnAct[activeBtnId]
                    if act ~= nil then self.touchHeld[act] = (self.touchHeld[act] or 0) + 1 end
                end
            end
        end
        self.touchBtnActive["RUN_LOCK"] = self.runLock
    end

    local function RecomputeDeviceBucket(bucket, keyDownMap, keyActMap)
        for a = 0, ACT.COUNT - 1 do bucket[a] = 0 end
        for kName, isDown in pairs(keyDownMap) do
            if isDown then
                local act = keyActMap[kName]
                if act ~= nil then bucket[act] = (bucket[act] or 0) + 1 end
            end
        end
    end

    -- 手机端离散触控回调（支持多指按住与左右滑切，零字符串分配）
    function Input:BuildTouchBindings()
        local b = {}
        self.touchBtnActive = {}
        self.touchFingers = {}
        self.touchBtnActMap = {
            LEFT  = ACT.LEFT,
            RIGHT = ACT.RIGHT,
            UP    = ACT.UP,
            DOWN  = ACT.DOWN,
            JUMP  = ACT.JUMP,
            RUN   = ACT.RUN,
            FLIP  = ACT.FLIP,
            SHOOT = ACT.SHOOT,
        }

        local function makeHold(btnId)
            local bucket = {}
            self.touchFingers[btnId] = bucket
            b[btnId] = {
                isHold = true,
                onDown = function(tid)
                    local k = tid or 0
                    if bucket[k] ~= btnId then
                        bucket[k] = btnId
                        self:RecomputeTouchHeld()
                    end
                end,
                onSlide = function(tid, newBtnId)
                    local k = tid or 0
                    local cur = bucket[k]
                    if cur ~= nil and cur ~= newBtnId then
                        bucket[k] = newBtnId
                        self:RecomputeTouchHeld()
                    end
                end,
                onUp = function(tid)
                    local k = tid or 0
                    if bucket[k] ~= nil then
                        bucket[k] = nil
                    else
                        -- 兜底：抬起事件缺少 touchId 时清理该键下所有手指，避免粘滞
                        for fk in pairs(bucket) do bucket[fk] = nil end
                    end
                    self:RecomputeTouchHeld()
                end,
            }
        end

        local function makePulse(btnId, fn)
            b[btnId] = {
                isHold = false,
                onDown = function()
                    self.touchBtnActive[btnId] = true
                    fn()
                end,
                onUp = function()
                    self.touchBtnActive[btnId] = false
                end,
            }
        end

        makeHold("LEFT")
        makeHold("RIGHT")
        makeHold("UP")
        makeHold("DOWN")
        makeHold("JUMP")
        makeHold("RUN")
        makeHold("FLIP")
        makeHold("SHOOT")

        b["RUN_LOCK"] = {
            isHold = false,
            onDown = function()
                self.runLock = not self.runLock
                self.touchBtnActive["RUN_LOCK"] = self.runLock
            end,
            onUp = function()
                self.touchBtnActive["RUN_LOCK"] = self.runLock
            end,
        }

        makePulse("PAUSE",       function() self.pendingTouchPause = true end)
        makePulse("EXIT",        function() self.exitPressed = true end)
        makePulse("RESUME_MINI", function() self.resumeMiniPressed = true end)
        makePulse("CONFIRM",     function() self.confirmPressed = true end)
        makePulse("CANCEL",      function() self.cancelPressed = true end)
        makePulse("ROLE0",       function() self.directRolePick = 0 end)
        makePulse("ROLE1",       function() self.directRolePick = 1 end)
        makePulse("ROLE2",       function() self.directRolePick = 2 end)
        self.touchBindings = b
    end

    function Input:BindHost(hostCtrl)
        if self.listenersBound then
            self:UnbindHost()
        end
        self:DetectDevice(true)
        self:BuildTouchBindings()
        self.hostControl = hostCtrl
        self.isSharedHost = (not (script and script.object)) or (hostCtrl ~= script.object)
        if not hostCtrl or not hostCtrl.AddKeyEventListener or not (Enum and Enum.KeyEventType) then
            return
        end

        self.listenerToken = (self.listenerToken or 0) + 1
        local myToken = self.listenerToken
        self.boundListeners = {}

        -- 备份宿主属性供退出时恢复，游玩期阻止输入穿透到 3D 场景
        self.savedHostProps = {}
        pcall(function() self.savedHostProps.disableKeyEventPassthrough = hostCtrl.disableKeyEventPassthrough end)
        pcall(function() self.savedHostProps.disableCursorEventPassthrough = hostCtrl.disableCursorEventPassthrough end)
        pcall(function() self.savedHostProps.isolateNavigation = hostCtrl.isolateNavigation end)
        pcall(function() self.savedHostProps.showCursor = hostCtrl.showCursor end)
        pcall(function() self.savedHostProps.raycastTarget = hostCtrl.raycastTarget end)
        pcall(function()
            hostCtrl.disableKeyEventPassthrough = true
            hostCtrl.disableCursorEventPassthrough = true
            hostCtrl.isolateNavigation = true
            hostCtrl.showCursor = true
            hostCtrl.raycastTarget = true
        end)

        local function attachListener(ev, cb)
            local okAdd, handle = pcall(function() return hostCtrl:AddKeyEventListener(ev, cb) end)
            if okAdd then
                self.boundListeners[#self.boundListeners + 1] = { ev = ev, fn = cb, handle = handle }
            end
        end

        local K = Enum.KeyEventType
        local function bindHoldKey(downName, upName, bucket, act, alsoConfirm, alsoCancel)
            local evD = K[downName]
            local evU = K[upName]
            local keyDownMap = (bucket == self.kbHeld) and self.kbKeyDown or self.padKeyDown
            local keyActMap  = (bucket == self.kbHeld) and self.kbKeyAct  or self.padKeyAct
            keyActMap[downName] = act
            if evD then
                attachListener(evD, function()
                    if (not self.listenersBound) or (self.listenerToken ~= myToken) or self.passthrough then
                        return false
                    end
                    if not keyDownMap[downName] then
                        keyDownMap[downName] = true
                        RecomputeDeviceBucket(bucket, keyDownMap, keyActMap)
                        if alsoConfirm then self.confirmPressed = true end
                        if alsoCancel then self.cancelPressed = true end
                    end
                    return true
                end)
            end
            if evU then
                attachListener(evU, function()
                    if (not self.listenersBound) or (self.listenerToken ~= myToken) then
                        return false
                    end
                    if keyDownMap[downName] then
                        keyDownMap[downName] = nil
                        RecomputeDeviceBucket(bucket, keyDownMap, keyActMap)
                    end
                    if self.passthrough then return false end
                    return true
                end)
            end
        end

        local function bindPulseKey(downName, fn)
            local evD = K[downName]
            local upName = string.gsub(downName, "Down$", "Up")
            local evU = (upName ~= downName) and K[upName] or nil
            if evD then
                attachListener(evD, function()
                    if (not self.listenersBound) or (self.listenerToken ~= myToken) or self.passthrough then
                        return false
                    end
                    if evU then
                        if self.pulseKeyDown[downName] then return true end
                        self.pulseKeyDown[downName] = true
                    else
                        local prev = self.pulseKeyLastSec[downName]
                        if prev and (self.clockSec - prev) < 0.25 then return true end
                        self.pulseKeyLastSec[downName] = self.clockSec
                    end
                    fn()
                    return true
                end)
            end
            if evU then
                attachListener(evU, function()
                    if (not self.listenersBound) or (self.listenerToken ~= myToken) then
                        return false
                    end
                    self.pulseKeyDown[downName] = nil
                    if self.passthrough then return false end
                    return true
                end)
            end
        end

        -- 键鼠映射
        bindHoldKey("KeyboardMoveLeftKeyDown",           "KeyboardMoveLeftKeyUp",           self.kbHeld, ACT.LEFT)  -- A
        bindHoldKey("KeyboardCraftspersonKey38Down",     "KeyboardCraftspersonKey38Up",     self.kbHeld, ACT.LEFT)  -- ←
        bindHoldKey("KeyboardMoveRightKeyDown",          "KeyboardMoveRightKeyUp",          self.kbHeld, ACT.RIGHT) -- D
        bindHoldKey("KeyboardCraftspersonKey39Down",     "KeyboardCraftspersonKey39Up",     self.kbHeld, ACT.RIGHT) -- →
        bindHoldKey("KeyboardMoveForwardKeyDown",        "KeyboardMoveForwardKeyUp",        self.kbHeld, ACT.UP)    -- W
        bindHoldKey("KeyboardCraftspersonKey36Down",     "KeyboardCraftspersonKey36Up",     self.kbHeld, ACT.UP)    -- ↑
        bindHoldKey("KeyboardMoveBackwardKeyDown",       "KeyboardMoveBackwardKeyUp",       self.kbHeld, ACT.DOWN)  -- S
        bindHoldKey("KeyboardCraftspersonKey37Down",     "KeyboardCraftspersonKey37Up",     self.kbHeld, ACT.DOWN)  -- ↓

        bindHoldKey("KeyboardJumpKeyDown",               "KeyboardJumpKeyUp",               self.kbHeld, ACT.JUMP,  true,  false) -- Space
        bindHoldKey("KeyboardCraftspersonKey19Down",     "KeyboardCraftspersonKey19Up",     self.kbHeld, ACT.JUMP,  true,  false) -- J
        bindHoldKey("KeyboardSprintKeyDown",             "KeyboardSprintKeyUp",             self.kbHeld, ACT.RUN)   -- 鼠标右键(原神冲刺)
        bindHoldKey("KeyboardCraftspersonKey20Down",     "KeyboardCraftspersonKey20Up",     self.kbHeld, ACT.RUN)   -- K
        bindHoldKey("KeyboardCraftspersonKey41Down",     "KeyboardCraftspersonKey41Up",     self.kbHeld, ACT.RUN)   -- 右Shift
        bindHoldKey("KeyboardSwitchToWalkOrRunKeyDown",  "KeyboardSwitchToWalkOrRunKeyUp",  self.kbHeld, ACT.RUN)   -- 左Ctrl

        bindHoldKey("KeyboardCharacterSkill1KeyDown",    "KeyboardCharacterSkill1KeyUp",    self.kbHeld, ACT.FLIP)  -- E
        bindHoldKey("KeyboardCraftspersonKey21Down",     "KeyboardCraftspersonKey21Up",     self.kbHeld, ACT.FLIP)  -- L
        bindHoldKey("KeyboardInteractKeyDown",           "KeyboardInteractKeyUp",           self.kbHeld, ACT.SHOOT, true,  false) -- F
        bindHoldKey("KeyboardDropKeyDown",               "KeyboardDropKeyUp",               self.kbHeld, ACT.SHOOT) -- X
        bindHoldKey("KeyboardNormalAttackKeyDown",       "KeyboardNormalAttackKeyUp",       self.kbHeld, ACT.SHOOT) -- 鼠标左键

        bindHoldKey("KeyboardCharacterSkill2KeyDown",    "KeyboardCharacterSkill2KeyUp",    self.kbHeld, ACT.SWITCH_ROLE) -- Q
        bindHoldKey("KeyboardOpenShortcutWheelKeyDown",  "KeyboardOpenShortcutWheelKeyUp",  self.kbHeld, ACT.SWITCH_ROLE) -- Tab
        bindHoldKey("KeyboardCraftspersonKey18Down",     "KeyboardCraftspersonKey18Up",     self.kbHeld, ACT.PAUSE, false, true) -- P
        bindHoldKey("KeyboardCraftspersonKey42Down",     "KeyboardCraftspersonKey42Up",     self.kbHeld, ACT.PAUSE, false, true) -- Backspace

        -- 直接切恐龙 1/2/3 与功能快捷键
        bindPulseKey("KeyboardCraftspersonKey1Down",  function() self.directRolePick = 0 end)   -- 1
        bindPulseKey("KeyboardCraftspersonKey2Down",  function() self.directRolePick = 1 end)   -- 2
        bindPulseKey("KeyboardCraftspersonKey3Down",  function() self.directRolePick = 2 end)   -- 3
        bindPulseKey("KeyboardCraftspersonKey15Down", function() self.guideShortcut = true end) -- H
        bindPulseKey("KeyboardCharacterSkill3KeyDown",function() self.restartShortcut = true end)-- R
        bindPulseKey("KeyboardCraftspersonKey23Down", function() self.debugToggle = true end)    -- F5
        bindPulseKey("KeyboardCraftspersonKey25Down", function() self.touchToggle = true end)    -- F7 (PC 触控预览)
        bindPulseKey("KeyboardCraftspersonKey26Down", function() self.fontModeToggle = true end) -- F8 (原生/点阵字体)
        bindPulseKey("KeyboardCraftspersonKey27Down", function() self.detailToggle = true end)   -- F9 (细节档位)

        -- 手柄映射
        bindHoldKey("ControllerCraftspersonKey1Down",   "ControllerCraftspersonKey1Up",   self.padHeld, ACT.LEFT)  -- 十字键左
        bindHoldKey("ControllerCharacterSkill4KeyDown", "ControllerCharacterSkill4KeyUp", self.padHeld, ACT.RIGHT) -- 十字键右
        bindHoldKey("ControllerCharacterSkill3KeyDown", "ControllerCharacterSkill3KeyUp", self.padHeld, ACT.UP)    -- 十字键上
        bindHoldKey("ControllerCraftspersonKey2Down",   "ControllerCraftspersonKey2Up",   self.padHeld, ACT.DOWN)  -- 十字键下
        bindHoldKey("ControllerJumpKeyDown",            "ControllerJumpKeyUp",            self.padHeld, ACT.JUMP,  true,  false) -- A
        bindHoldKey("ControllerSprintKeyDown",          "ControllerSprintKeyUp",          self.padHeld, ACT.RUN)   -- RB
        bindHoldKey("ControllerNormalAttackKeyDown",    "ControllerNormalAttackKeyUp",    self.padHeld, ACT.RUN)   -- B
        bindHoldKey("ControllerCharacterSkill2KeyDown", "ControllerCharacterSkill2KeyUp", self.padHeld, ACT.FLIP)  -- Y
        bindHoldKey("ControllerCharacterSkill1KeyDown", "ControllerCharacterSkill1KeyUp", self.padHeld, ACT.FLIP)  -- RT
        bindHoldKey("ControllerInteractKeyDown",        "ControllerInteractKeyUp",        self.padHeld, ACT.SHOOT) -- X
        bindHoldKey("ControllerCraftspersonKey3Down",   "ControllerCraftspersonKey3Up",   self.padHeld, ACT.SWITCH_ROLE) -- LT
        bindHoldKey("ControllerMenuBackKeyDown",        "ControllerMenuBackKeyUp",        self.padHeld, ACT.PAUSE, false, true)
        bindPulseKey("ControllerMenuConfirmKeyDown",    function() self.confirmPressed = true end)

        self.listenersBound = true
    end

    function Input:UnbindHost()
        -- 先递增令牌并关闭监听标志，确保共享根节点残留闭包立即失效并返回 false
        self.listenersBound = false
        self.listenerToken = (self.listenerToken or 0) + 1

        local hostCtrl = self.hostControl
        if hostCtrl and hostCtrl.alive ~= false then
            if (not self.isSharedHost) and hostCtrl.RemoveAllKeyEventListeners then
                pcall(function() hostCtrl:RemoveAllKeyEventListeners() end)
            elseif self.isSharedHost and hostCtrl.RemoveKeyEventListener and self.boundListeners then
                for i = 1, #self.boundListeners do
                    local item = self.boundListeners[i]
                    local okRm = pcall(function() hostCtrl:RemoveKeyEventListener(item.ev, item.fn) end)
                    if (not okRm) and item.handle ~= nil and item.handle ~= item.fn then
                        pcall(function() hostCtrl:RemoveKeyEventListener(item.handle) end)
                    end
                end
            end
            if self.savedHostProps then
                local sp = self.savedHostProps
                pcall(function() if sp.disableKeyEventPassthrough ~= nil then hostCtrl.disableKeyEventPassthrough = sp.disableKeyEventPassthrough end end)
                pcall(function() if sp.disableCursorEventPassthrough ~= nil then hostCtrl.disableCursorEventPassthrough = sp.disableCursorEventPassthrough end end)
                pcall(function() if sp.isolateNavigation ~= nil then hostCtrl.isolateNavigation = sp.isolateNavigation end end)
                pcall(function() if sp.showCursor ~= nil then hostCtrl.showCursor = sp.showCursor end end)
                pcall(function() if sp.raycastTarget ~= nil then hostCtrl.raycastTarget = sp.raycastTarget end end)
            end
        end
        self.boundListeners = {}
        self.hostControl = nil
        self.savedHostProps = nil
        self:ResetPhysicalKeys()
    end

    function Input:SampleTick()
        self.clockSec = self.clockSec + CONFIG.FIXED_DT
        self.devicePollTicks = (self.devicePollTicks or 0) + 1
        if self.devicePollTicks >= 30 then
            self.devicePollTicks = 0
            self:DetectDevice(false)
        end

        -- 非手机纯触屏时读取手柄左摇杆；纯触屏只使用离散按键
        self.stickHeld[ACT.LEFT] = false
        self.stickHeld[ACT.RIGHT] = false
        self.stickHeld[ACT.UP] = false
        self.stickHeld[ACT.DOWN] = false

        if (not self.isMobileTouch) and game and game.GetControllerLeftStickAxis then
            local ok, hx, hy = pcall(game.GetControllerLeftStickAxis)
            if ok and Util.IsFinite(hx) and Util.IsFinite(hy) then
                if hx < -0.35 then self.stickHeld[ACT.LEFT] = true end
                if hx >  0.35 then self.stickHeld[ACT.RIGHT] = true end
                if hy >  0.55 then self.stickHeld[ACT.UP] = true end
                if hy < -0.55 then self.stickHeld[ACT.DOWN] = true end
            end
        end

        local mask = 0
        for a = 0, ACT.COUNT - 1 do
            if (self.kbHeld[a] or 0) > 0 or (self.padHeld[a] or 0) > 0 or (self.touchHeld[a] or 0) > 0 or self.stickHeld[a] then
                mask = mask | (1 << a)
            end
        end
        if self.runLock then
            mask = mask | (1 << ACT.RUN)
        end
        if self.pendingTouchPause then
            mask = mask | (1 << ACT.PAUSE)
            self.pendingTouchPause = false
        end
        if self.touchBtnActive then
            self.touchBtnActive["RUN_LOCK"] = self.runLock
        end

        self.prevHeld = self.held
        self.held = mask
        self.pressed = mask & (~self.prevHeld)
        self.released = self.prevHeld & (~mask)
    end

    function Input:ConsumeEdges()
        local pick = self.directRolePick;     self.directRolePick = -1
        local conf = self.confirmPressed;     self.confirmPressed = false
        local canc = self.cancelPressed;      self.cancelPressed = false
        local dbg  = self.debugToggle;        self.debugToggle = false
        local tch  = self.touchToggle;        self.touchToggle = false
        local fnt  = self.fontModeToggle;     self.fontModeToggle = false
        local dtl  = self.detailToggle;       self.detailToggle = false
        local gde  = self.guideShortcut;      self.guideShortcut = false
        local rst  = self.restartShortcut;    self.restartShortcut = false
        local ext  = self.exitPressed;        self.exitPressed = false
        local rsm  = self.resumeMiniPressed;  self.resumeMiniPressed = false
        return pick, conf, canc, dbg, tch, gde, rst, fnt, dtl, ext, rsm
    end

    M.Input = Input

    -- 2D 音效与服务器信号桥接
    local Bridge = {}
    local sfxNowSec = 0.0
    local sfxLastPlayed = {}
    local lastSentBgmId = 0
    local pendingBgmId = 0
    local pendingBgmDelay = 0.0
    local pendingBgmRetries = 0
    local cloudLoadSynced = false
    local cloudLoadAttempts = 0
    local cloudLoadRetryTimer = 0.0
    local SFX_MIN_GAP = {
        SELECT      = 0.05,
        GEM         = 0.06,
        JUMP        = 0.08,
        STOMP       = 0.10,
        STOMP_COMBO = 0.08,
        BRICK_BREAK = 0.08,
        SWITCH      = 0.08,
        FLIP        = 0.08,
        SPLASH      = 0.14,
        BUBBLE      = 0.22,
        CHECKPOINT  = 0.15,
        HURT        = 0.15,
        WIN         = 0.30,
    }

    local function _CheckUIRoots()
        local roots = game.GetClientUIRoots()
        if roots == nil then return false end
        if type(roots) == "table" then return next(roots) ~= nil end
        return (#roots or 0) > 0
    end

    local function IsClientSceneReady()
        if sfxNowSec >= 3.2 then return true end
        if game and game.GetClientUIRoots then
            local ok, hasRoot = pcall(_CheckUIRoots)
            if ok then return hasRoot == true end
        end
        return true
    end

    function Bridge.SendStageBgmSignal(bgmId, delaySec, fromRetry)
        if not CONFIG.ENABLE_SERVER_SIGNALS then return false end
        if not bgmId or bgmId <= 0 then return false end
        if delaySec and delaySec > 0.0 then
            pendingBgmId = bgmId
            pendingBgmDelay = delaySec
            pendingBgmRetries = 0
            return true
        end
        -- 同曲目正在开局延迟队列中等待时，不提前取消延迟发包
        if (not fromRetry) and pendingBgmId == bgmId and pendingBgmDelay > 0.0 then
            return true
        end
        pendingBgmId = 0
        pendingBgmDelay = 0.0
        if not fromRetry then pendingBgmRetries = 0 end
        if bgmId == lastSentBgmId then
            pendingBgmRetries = 0
            return true
        end
        local okSent = false
        if game and game.ServerSignal then
            local endSec = (CONFIG.BGM_DURATIONS and CONFIG.BGM_DURATIONS[bgmId]) or 120.0
            okSent = pcall(function()
                local sig = game.ServerSignal("DinoStageBgm")
                if not sig then error("nil ServerSignal") end
                sig:AddInt(bgmId)
                sig:AddFloat(endSec)
                sig:SendSignal()
            end)
        end
        if okSent then
            lastSentBgmId = bgmId
            pendingBgmRetries = 0
            return true
        end
        -- 立即切歌失败时转入有限次重试队列
        if not fromRetry then
            pendingBgmId = bgmId
            pendingBgmDelay = 1.5
            pendingBgmRetries = 1
        end
        return false
    end

    function Bridge.AdvanceClock(dt)
        if dt and dt > 0.0 then
            sfxNowSec = sfxNowSec + dt
            if pendingBgmId > 0 and CONFIG.ENABLE_SERVER_SIGNALS then
                pendingBgmDelay = pendingBgmDelay - dt
                if pendingBgmDelay <= 0.0 and IsClientSceneReady() then
                    local id = pendingBgmId
                    local retries = pendingBgmRetries
                    pendingBgmId = 0
                    pendingBgmDelay = 0.0
                    local okSent = Bridge.SendStageBgmSignal(id, 0.0, true)
                    if (not okSent) and retries < 5 then
                        pendingBgmId = id
                        pendingBgmDelay = 1.5
                        pendingBgmRetries = retries + 1
                    end
                end
            end
            if CONFIG.ENABLE_SERVER_SIGNALS and CONFIG.ENABLE_CLOUD_SAVE_SIGNALS and (not cloudLoadSynced) and cloudLoadAttempts < 3 and IsClientSceneReady() then
                cloudLoadRetryTimer = cloudLoadRetryTimer - dt
                if cloudLoadRetryTimer <= 0.0 then
                    if game and game.ServerSignal then
                        local okSend = pcall(function()
                            local sig = game.ServerSignal("DinoRequestProgress")
                            if not sig then error("nil ServerSignal") end
                            sig:SendSignal()
                        end)
                        if okSend then
                            cloudLoadAttempts = cloudLoadAttempts + 1
                            cloudLoadRetryTimer = 2.5
                        else
                            cloudLoadRetryTimer = 1.0
                        end
                    else
                        cloudLoadRetryTimer = 1.0
                    end
                end
            end
        end
    end

    function Bridge.PlaySfx(name)
        local id = CONFIG.AUDIO_IDS[name]
        if id and id > 0 and game and game.PlayAudio2D then
            local gap = SFX_MIN_GAP[name] or 0.06
            local prev = sfxLastPlayed[name]
            if prev and (sfxNowSec - prev) < gap then
                return
            end
            sfxLastPlayed[name] = sfxNowSec
            pcall(game.PlayAudio2D, id)
        end
    end

    function Bridge.SendStageClearSignal(levelIdx, roleIdx, timeSec, gems, isSecret, isBoss)
        if not CONFIG.ENABLE_SERVER_SIGNALS then return end
        if not (game and game.ServerSignal) then return end
        pcall(function()
            local sig = game.ServerSignal("DinoStageClear")
            if sig then
                sig:AddInt(levelIdx + 1)
                sig:AddInt(roleIdx + 1)
                sig:AddFloat(timeSec)
                sig:AddInt(gems)
                sig:AddBool(isSecret == true)
                sig:AddBool(isBoss == true)
                sig:SendSignal()
            end
        end)
    end

    function Bridge.SendExitGameSignal()
        if not CONFIG.ENABLE_SERVER_SIGNALS then return end
        if not (game and game.ServerSignal) then return end
        pcall(function()
            local sig = game.ServerSignal("DinoExitGame")
            if sig then sig:SendSignal() end
        end)
    end

    function Bridge.IsCloudLoadSynced()
        return cloudLoadSynced
    end

    function Bridge.MarkCloudLoadSynced()
        cloudLoadSynced = true
    end

    function Bridge.SendCloudProgressSignal(g0, g1, g2, g3, g4, clearMask, secretMask)
        if not (CONFIG.ENABLE_SERVER_SIGNALS and CONFIG.ENABLE_CLOUD_SAVE_SIGNALS) then return end
        -- 必须先收到服务端初始 DinoLoadProgress 并合并后再允许写回，避免覆盖云存档
        if not cloudLoadSynced then return end
        if not (game and game.ServerSignal) then return end
        pcall(function()
            local sig = game.ServerSignal("DinoSaveProgress")
            if sig then
                sig:AddInt(g0 or 0)
                sig:AddInt(g1 or 0)
                sig:AddInt(g2 or 0)
                sig:AddInt(g3 or 0)
                sig:AddInt(g4 or 0)
                sig:AddInt(clearMask or 0)
                sig:AddInt(secretMask or 0)
                sig:SendSignal()
            end
        end)
    end

    function Bridge.DetectInitialLanguage()
        return M.LANG_ZH
    end

    M.Bridge = Bridge
end
