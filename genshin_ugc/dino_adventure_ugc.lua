-- 小恐龙大冒险 — 原神千星奇域客户端 UI Lua 5.3 移植版
-- 模板索引可通过脚本变量（TextPrefabId / RectPrefabId / ClickPrefabId）覆盖，或修改下方默认值。
local CONFIG = {
    TEXT_PREFAB_ID  = 1073741847,  -- 必填：文本框模板 (ClientUITextBoxControl)
    RECT_PREFAB_ID  = 1073741854,  -- 纯白直角图片模板 (ClientUIImageControl)；填 0 时复用文本框底色
    CLICK_PREFAB_ID = 1073741850,  -- 选填：光标检测区域模板 (ClientUICursorEventAreaControl)

    -- 文字渲染模式："native" 原生高清中文 / "pixel" 点阵兜底（F8 切换，支持脚本变量 TextRenderMode 覆盖）
    TEXT_RENDER_MODE = "native",

    -- 画面与固定步长参数（按屏幕比例扩展渲染视距，支持 4:3 ~ 24:9 与安全区外出血）
    LOGIC_W = 480,
    LOGIC_H = 270,
    MAX_VIEW_W = 880,
    MAX_VIEW_H = 420,
    TILE_SIZE = 16,
    FIXED_DT = 1.0 / 60.0,
    MAX_STEPS_PER_FRAME = 2,
    FULLSCREEN_ONLY = true,

    -- 控件池容量：惰性扩容 + SetActive(false) 休眠；总上界 9,909 <= 10,000
    -- DrawWorld 在世界矩形池末尾硬性预留 120 槽给小恐龙与首领
    POOL_WORLD_RECTS          = 2400,
    POOL_WORLD_RECTS_INIT     = 180,
    POOL_WORLD_TEXTS          = 32,
    POOL_WORLD_TEXTS_INIT     = 4,
    POOL_UI_RECTS             = 240,
    POOL_UI_RECTS_INIT        = 48,
    POOL_UI_TEXTS             = 4200,
    POOL_UI_TEXTS_INIT        = 220,
    POOL_UI_TEXTS_NATIVE_INIT = 36,
    POOL_CLICK_AREAS          = 12,
    POOL_SIGN_TEXTS           = 1050, -- 告示牌独立文字池上限（最重路牌 SIGN_8 约 852 / SIGN_5 约 810 矩形）
    POOL_TOUCH_BTN_TEXTS      = 120,  -- 单触控键独立文字池上限（16 键共 1920）

    -- 地形细节档位：1=均衡高帧率（手机端大关默认），2=完整石纹细节（PC 与首领关默认，F9 切换）
    TERRAIN_DETAIL_LEVEL = 1,
    TERRAIN_DETAIL_AUTO  = true,

    -- 服务器信号开关（通关 / 首领 / BGM）
    ENABLE_SERVER_SIGNALS = true,
    -- 跨局云存档同步信号（仅超限模式配置好局内存档节点图后开启）
    ENABLE_CLOUD_SAVE_SIGNALS = false,

    -- 2D 音效 ID 映射（0 = 静音）
    AUDIO_IDS = {
        JUMP        = 30029, -- 起跳
        STOMP       = 40203, -- 踩怪 / 命中
        STOMP_COMBO = 50923, -- 连踩 / 命中首领
        GEM         = 50916, -- 宝石 / 浆果
        BRICK_BREAK = 51074, -- 碎砖
        SWITCH      = 50937, -- 开关 / 相位 / 载具
        SPLASH      = 50493, -- 入水 / 放水
        BUBBLE      = 10035, -- 气泡补氧
        FLIP        = 40096, -- 反转重力 / 切恐龙
        CHECKPOINT  = 50935, -- 存档点 / 武器 / 红心
        HURT        = 50936, -- 受伤 / 阵亡 / 错序
        SELECT      = 50940, -- 菜单点选
        WIN         = 50220, -- 通关 / 解锁
    },

    -- 分关卡 BGM ID（通过 DinoStageBgm(bgmId, endSec) 通知节点图切换；0 = 不切歌）
    BGM_IDS = {
        TITLE  = 10096,
        LEVELS = {
            [0] = 10056,
            [1] = 10095,
            [2] = 10067,
            [3] = 10059,
            [4] = 10136,
            [5] = 10085,
        },
    },

    -- BGM 时长（秒）；节点图「设置玩家背景音乐」的结束时间传 0 会静音
    BGM_DURATIONS = {
        [10096] = 153.0,
        [10056] = 124.0,
        [10095] = 70.0,
        [10067] = 118.0,
        [10059] = 95.0,
        [10136] = 89.0,
        [10085] = 113.0,
    },

    -- 虚拟触控按键：nil 表示按 game.GetDevice() 在手机纯触屏下自动开启
    FORCE_TOUCH_UI = nil,
}

-- 共享模块表（控制单文件顶层局部变量数 < 200）
local M = {}
M.CONFIG = CONFIG

do
    local math_floor = math.floor
    local math_abs   = math.abs
    local math_huge  = math.huge
    local type_fn    = type

    local Util = {}

    function Util.Clamp(v, lo, hi)
        if v < lo then return lo end
        if v > hi then return hi end
        return v
    end

    function Util.Min(a, b)
        return (a < b) and a or b
    end

    function Util.Max(a, b)
        return (a > b) and a or b
    end

    function Util.Abs(v)
        return math_abs(v)
    end

    function Util.Lerp(a, b, t)
        return a + (b - a) * t
    end

    function Util.FastFloor(x)
        return math_floor(x)
    end

    function Util.IsFinite(n)
        return type_fn(n) == "number" and n == n and n ~= math_huge and n ~= -math_huge
    end

    -- 64 项整型正弦表 [-127, 127]（索引 1..64）
    local kSin64 = {
          0,  12,  25,  37,  49,  60,  71,  81,
         90,  98, 106, 112, 117, 122, 125, 126,
        127, 126, 125, 122, 117, 112, 106,  98,
         90,  81,  71,  60,  49,  37,  25,  12,
          0, -12, -25, -37, -49, -60, -71, -81,
        -90, -98,-106,-112,-117,-122,-125,-126,
       -127,-126,-125,-122,-117,-112,-106, -98,
        -90, -81, -71, -60, -49, -37, -25, -12,
    }
    Util.kSin64 = kSin64

    function Util.FastSin64(phase)
        return kSin64[(math_floor(phase) & 63) + 1]
    end

    function Util.FastCos64(phase)
        return kSin64[((math_floor(phase) + 16) & 63) + 1]
    end

    -- 32 位 XorShift PRNG（先截断 32 位再判零，防止 2^32 倍数锁死）
    function Util.NewRng(seed)
        local st = seed and (math_floor(seed) & 0xFFFFFFFF) or 0
        if st == 0 then st = 0x9E3779B9 end
        local rng = { state = st }
        function rng:Seed(s)
            local ns = s and (math_floor(s) & 0xFFFFFFFF) or 0
            self.state = (ns ~= 0) and ns or 0x9E3779B9
        end
        function rng:NextU32()
            local x = self.state & 0xFFFFFFFF
            x = (x ~ ((x << 13) & 0xFFFFFFFF)) & 0xFFFFFFFF
            x = (x ~ ((x >> 17) & 0xFFFFFFFF)) & 0xFFFFFFFF
            x = (x ~ ((x << 5)  & 0xFFFFFFFF)) & 0xFFFFFFFF
            self.state = x
            return x
        end
        function rng:NextInt(bound)
            if bound <= 0 then return 0 end
            return self:NextU32() % bound
        end
        function rng:NextFloat01()
            return (self:NextU32() & 0x00FFFFFF) * (1.0 / 16777216.0)
        end
        return rng
    end

    function Util.Overlaps(ax, ay, aw, ah, bx, by, bw, bh)
        return (ax < bx + bw) and (ax + aw > bx) and (ay < by + bh) and (ay + ah > by)
    end

    -- 打包 RGBA 为整数并双代缓存 ColorValue（消除终章渐变/追击红边触发的静态色驱逐风暴）
    local colorCache = {}
    local prevColorCache = {}
    local colorCacheCount = 0
    function Util.RGBA(r, g, b, a)
        a = a or 255
        return ((r & 255) << 24) | ((g & 255) << 16) | ((b & 255) << 8) | (a & 255)
    end

    function Util.RGB(r, g, b)
        return ((r & 255) << 24) | ((g & 255) << 16) | ((b & 255) << 8) | 255
    end

    function Util.UnpackRGBA(c)
        return (c >> 24) & 255, (c >> 16) & 255, (c >> 8) & 255, c & 255
    end

    function Util.WithAlpha(c, a)
        return (c & 0xFFFFFF00) | (a & 255)
    end

    function Util.LerpRGBA(c0, c1, t)
        local r0, g0, b0, a0 = (c0 >> 24) & 255, (c0 >> 16) & 255, (c0 >> 8) & 255, c0 & 255
        local r = math_floor(r0 + (((c1 >> 24) & 255) - r0) * t)
        local g = math_floor(g0 + (((c1 >> 16) & 255) - g0) * t)
        local b = math_floor(b0 + (((c1 >> 8)  & 255) - b0) * t)
        local a = math_floor(a0 + ((c1 & 255) - a0) * t)
        return ((r & 255) << 24) | ((g & 255) << 16) | ((b & 255) << 8) | (a & 255)
    end

    function Util.ToColorValue(packed)
        local cv = colorCache[packed]
        if cv ~= nil then return cv end
        cv = prevColorCache[packed]
        if cv == nil then
            local r, g, b, a = (packed >> 24) & 255, (packed >> 16) & 255, (packed >> 8) & 255, packed & 255
            if Color then
                cv = Color(r, g, b, a)
            else
                cv = { r = r, g = g, b = b, a = a }
            end
        end
        if colorCacheCount >= 1024 then
            prevColorCache = colorCache
            colorCache = {}
            colorCacheCount = 0
        end
        colorCache[packed] = cv
        colorCacheCount = colorCacheCount + 1
        return cv
    end

    M.Util = Util

    -- 角色能力位掩码与数据表
    local Abil = {
        kRun      = 1 << 0,
        kJump     = 1 << 1,
        kSwim     = 1 << 2,
        kFlipGrav = 1 << 3,
        kStomp    = 1 << 4,
        kCarry    = 1 << 5,
    }
    M.Abil = Abil

    M.ROLES = {
        [0] = {
            idx = 0, name = "classic", displayName = "REX-CLASSIC",
            abil = Abil.kRun | Abil.kJump | Abil.kStomp | Abil.kCarry,
            walkSpeed = 100.0, runSpeed = 190.0, waterSpeed = 75.0, waterBoostSpeed = 75.0,
            jumpSpeed = 360.0, gravScale = 1.00, breathMax = 0.0, styleId = 0,
        },
        [1] = {
            idx = 1, name = "diver", displayName = "AQUA-DIVER",
            abil = Abil.kRun | Abil.kJump | Abil.kSwim | Abil.kStomp,
            walkSpeed = 90.0, runSpeed = 152.0, waterSpeed = 80.0, waterBoostSpeed = 148.0,
            jumpSpeed = 310.0, gravScale = 0.25, breathMax = 60.0, styleId = 1,
        },
        [2] = {
            idx = 2, name = "antiGrav", displayName = "ASTRO-GRAV",
            abil = Abil.kRun | Abil.kJump | Abil.kFlipGrav | Abil.kStomp,
            walkSpeed = 95.0, runSpeed = 160.0, waterSpeed = 75.0, waterBoostSpeed = 75.0,
            jumpSpeed = 345.0, gravScale = 1.00, breathMax = 0.0, styleId = 2,
        },
    }

    M.ACT = {
        LEFT        = 0,
        RIGHT       = 1,
        UP          = 2,
        DOWN        = 3,
        JUMP        = 4,
        RUN         = 5,
        FLIP        = 6,
        SHOOT       = 7,
        SWITCH_ROLE = 8,
        PAUSE       = 9,
        COUNT       = 10,
    }

    M.SCR = {
        TITLE          = 0,
        ROLE_SELECT    = 1,
        ROLE_GUIDE     = 2,
        PLAYING        = 3,
        PAUSED         = 4,
        KEY_INFO       = 5,
        LEVEL_CLEAR    = 6,
        EXITED         = 7,
        ENDING_CG      = 8,
        ENDING_STATS   = 9,
        ENDING_CREDITS = 10,
    }

    local RGB = Util.RGB
    local RGBA = Util.RGBA
    M.THEMES = {
        [0] = { -- 青翠草甸
            skyTop = RGB(72, 156, 232), skyBot = RGB(186, 228, 250), hillFar = RGB(108, 184, 146),
            solidMain = RGB(142, 96, 62), solidLight = RGB(174, 124, 84), solidDark = RGB(94, 60, 38),
            grassTop = RGB(70, 190, 78), grassEdge = RGB(42, 138, 52),
            brickMain = RGB(190, 92, 56), brickMortar = RGB(110, 46, 28),
            waterSurface = RGB(66, 186, 238), waterDeep = RGB(30, 114, 184),
            woodMain = RGB(194, 140, 74), woodDark = RGB(120, 78, 36),
        },
        [1] = { -- 双潮水城 (水主题)
            skyTop = RGB(54, 174, 218), skyBot = RGB(192, 240, 244), hillFar = RGB(84, 176, 190),
            solidMain = RGB(190, 152, 114), solidLight = RGB(220, 186, 146), solidDark = RGB(132, 96, 66),
            grassTop = RGB(78, 204, 154), grassEdge = RGB(44, 150, 112),
            brickMain = RGB(208, 118, 88), brickMortar = RGB(128, 64, 46),
            waterSurface = RGB(52, 202, 242), waterDeep = RGB(22, 106, 172),
            woodMain = RGB(178, 126, 74), woodDark = RGB(110, 72, 38),
        },
        [2] = { -- 相位圣殿 (星夜主题)
            skyTop = RGB(34, 30, 70), skyBot = RGB(78, 68, 130), hillFar = RGB(54, 48, 96),
            solidMain = RGB(122, 120, 148), solidLight = RGB(160, 158, 188), solidDark = RGB(74, 72, 98),
            grassTop = RGB(130, 188, 224), grassEdge = RGB(80, 130, 176),
            brickMain = RGB(140, 94, 162), brickMortar = RGB(80, 50, 98),
            waterSurface = RGB(72, 166, 218), waterDeep = RGB(32, 86, 146),
            woodMain = RGB(158, 142, 180), woodDark = RGB(94, 82, 118),
        },
        [3] = { -- 节拍轨殿 (矿井主题)
            skyTop = RGB(26, 35, 48), skyBot = RGB(58, 76, 94), hillFar = RGB(38, 52, 68),
            solidMain = RGB(98, 92, 88), solidLight = RGB(134, 126, 118), solidDark = RGB(58, 54, 52),
            grassTop = RGB(110, 162, 142), grassEdge = RGB(64, 112, 96),
            brickMain = RGB(168, 108, 66), brickMortar = RGB(98, 58, 32),
            waterSurface = RGB(48, 178, 190), waterDeep = RGB(22, 94, 114),
            woodMain = RGB(172, 122, 64), woodDark = RGB(104, 68, 32),
        },
        [4] = { -- 追击要塞 / 霸王龙竞技场
            skyTop = RGB(58, 28, 58), skyBot = RGB(154, 66, 66), hillFar = RGB(94, 40, 62),
            solidMain = RGB(82, 76, 94), solidLight = RGB(128, 118, 142), solidDark = RGB(46, 40, 56),
            grassTop = RGB(228, 184, 76), grassEdge = RGB(160, 116, 36),
            brickMain = RGB(190, 132, 62), brickMortar = RGB(112, 68, 28),
            waterSurface = RGB(66, 196, 240), waterDeep = RGB(28, 102, 168),
            woodMain = RGB(208, 162, 82), woodDark = RGB(128, 88, 40),
        },
    }

    -- 暗色调极简 UI 设计令牌（与 C++ UiCol 逐值对齐）
    M.UICOL = {
        BG0        = RGB(20, 20, 19),
        BG1        = RGB(27, 26, 24),
        BG2        = RGB(38, 37, 33),
        BG3        = RGB(48, 46, 41),
        GLASS      = RGBA(20, 20, 19, 192),
        GLASS_DEEP = RGBA(20, 20, 19, 232),
        LINE       = RGB(52, 50, 46),
        LINE_HI    = RGB(80, 77, 70),
        INK        = RGB(244, 242, 236),
        MID        = RGB(172, 168, 158),
        LOW        = RGB(118, 114, 106),
        ACCENT     = RGB(217, 119, 87),
        ACCENT_TXT = RGB(20, 20, 19),
        OK         = RGB(92, 196, 139),
        DANGER     = RGB(223, 93, 88),
        WARN       = RGB(232, 164, 72),
        GHOST_HP   = RGB(246, 238, 232),
        SECRET     = RGB(188, 146, 246),
        ROLE = {
            [0] = RGB(104, 202, 120),
            [1] = RGB(82, 187, 230),
            [2] = RGB(174, 130, 242),
        },
    }

    M.HAZARD = {
        OUTLINE = RGB(16, 12, 18),
        FILL    = RGB(242, 52, 42),
        GLINT   = RGB(255, 250, 232),
        STRIPE  = RGB(255, 206, 42),
    }

    M.DINO_PAL = {
        [0] = {
            outline = RGB(18, 36, 20), body = RGB(68, 198, 78), highlight = RGB(126, 236, 118),
            belly = RGB(246, 240, 196), spike = RGB(252, 148, 38), accent = RGB(234, 48, 48),
            eyeW = RGB(255, 255, 255), pupil = RGB(20, 24, 34),
        },
        [1] = {
            outline = RGB(14, 32, 48), body = RGB(46, 176, 234), highlight = RGB(118, 224, 255),
            belly = RGB(216, 248, 255), spike = RGB(255, 214, 52), accent = RGB(255, 226, 68),
            eyeW = RGB(255, 255, 255), pupil = RGB(16, 26, 44),
        },
        [2] = {
            outline = RGB(26, 14, 44), body = RGB(154, 82, 234), highlight = RGB(204, 148, 255),
            belly = RGB(242, 226, 255), spike = RGB(58, 244, 255), accent = RGB(82, 252, 255),
            eyeW = RGB(255, 255, 255), pupil = RGB(26, 14, 48),
        },
    }

    -- 简体中文文本表
    local TEXTS = {
        GAME_TITLE       = "小恐龙大冒险",
        GAME_SUBTITLE    = "三只恐龙 · 六大关卡 · 机关解谜与首领战",
        MENU_PLAY        = "开始冒险",
        MENU_GUIDE       = "角色与玩法指南",
        MENU_KEYS        = "操作说明",
        MENU_TOUCH       = "触控按键",
        MENU_DETAIL      = "画面细节",
        MENU_DETAIL_PC   = "画面细节",
        MENU_EXIT        = "退出游戏",
        MENU_EXIT_DONE   = "完成结算并退出",
        TITLE_HINT_1     = "A/D移动  空格/J跳跃  右键/K冲刺  E反转  F/左键火球  1-3/Q切恐龙",
        TITLE_HINT_2     = "P 暂停   R 重开本关",
        TITLE_HINT_M1    = "点击菜单开始 · 左下移动，右下跳跃/冲刺/火球",
        TITLE_HINT_M2    = "长按冲刺或点【锁冲】持续加速 · 右侧随时切换恐龙",

        ROLE_SELECT_HDR  = "选择恐龙与关卡（局内可随时切换角色）",
        ROLE_SEL_DONE_HDR = "选择恐龙与关卡（奇域已完成，可随时结算）",
        ROLE_START_TAG   = "【已选】",
        ROLE_SELECT_HINT = "A/D 选恐龙   W/S 选关卡   空格 开始   P 返回",
        ROLE_SEL_HINT_M  = "点击选择恐龙与关卡，再点关卡或【开始冒险】出发",

        ROLE_NAME_0      = "经典恐龙",
        ROLE_NAME_1      = "潜水恐龙",
        ROLE_NAME_2      = "反重力恐龙",
        ROLE_TAG_0       = "高跳 + 顶碎红砖",
        ROLE_TAG_1       = "60秒氧气 + 水下冲刺",
        ROLE_TAG_2       = "随时反转 + 踩反刺",

        LVL_NAME_0       = "第1关：青翠草甸",
        LVL_NAME_1       = "第2关：相位圣殿",
        LVL_NAME_2       = "第3关：双潮水城",
        LVL_NAME_3       = "第4关：节拍轨殿",
        LVL_NAME_4       = "第5关：追击要塞",
        LVL_NAME_5       = "第6关：霸王龙首领",

        -- 战斗顶部 HUD 精简关卡名
        HUD_LVL_0        = "第1关·青翠草甸",
        HUD_LVL_1        = "第2关·相位圣殿",
        HUD_LVL_2        = "第3关·双潮水城",
        HUD_LVL_3        = "第4关·节拍轨殿",
        HUD_LVL_4        = "第5关·追击要塞",
        HUD_LVL_5        = "第6关·霸王龙首领",

        GUIDE_HDR_P1     = "角色能力指南（1/3）",
        GUIDE_HDR_P2     = "基础玩法与谜题（2/3）",
        GUIDE_HDR_P3     = "机关、隐藏路线与首领战（3/3）",
        GUIDE_FOOTER     = "A/D 翻页   空格/P 返回",
        GUIDE_FOOTER_M   = "点击左右翻页 · 点击左上【返回】退出",
        GUIDE_R0_D1      = "特点：陆地跳跃最高、冲刺最快",
        GUIDE_R0_D2      = "能力：头顶可撞碎红砖块",
        GUIDE_R0_D3      = "注意：不可入水，落水会回到存档点",
        GUIDE_R0_ST      = "高跳 · 疾跑 · 破砖",
        GUIDE_R1_D1      = "特点：唯一可自由游泳与下潜的角色",
        GUIDE_R1_D2      = "能力：可穿过水栅栏，长按冲刺水下加速",
        GUIDE_R1_D3      = "提示：触碰水中气泡可立即补满氧气",
        GUIDE_R1_ST      = "潜水 · 穿栅 · 水冲",
        GUIDE_R2_D1      = "特点：可自由反转重力，倒立行走",
        GUIDE_R2_D2      = "能力：地面与空中均可随时反转重力",
        GUIDE_R2_D3      = "技巧：尖刺背面可踩，可站悬空台下方",
        GUIDE_R2_ST      = "反转重力 · 踩刺背",

        GUIDE_M1_T       = "【1. 跳跃、连踩与火球】",
        GUIDE_M1_B       = "轻点低跳、长按高跳，空中连踩敌人可弹得更高。顶开 [?] 砖获得火球武器，可远程击败敌人并触发机关。",
        GUIDE_M2_T       = "【2. 关卡谜题与开关】",
        GUIDE_M2_B       = "双色开关可全图反转红青方块与桥面；开启水阀可蓄水升浮台；踩下踏板等待3秒双门同开。",
        GUIDE_M3_T       = "【3. 载具、隐藏路线与机关】",
        GUIDE_M3_B       = "关卡高处藏有宝石与紫色隐藏出口；站上矿车或气垫艇自动前进；开启水阀可升起浮台，触发水晶可反转水流。",
        GUIDE_M4_T       = "【4. 霸王龙首领战】",
        GUIDE_M4_B       = "首领战共分3个阶段，地形与招式会逐步升级。先顶 [?] 砖获得火球，趁首领头冠变绿时踩击或用火球进攻！",

        KEYS_TITLE       = "操作说明",
        KEYS_BACK        = "按 空格 或 P 返回",
        KEYS_BACK_M      = "点击【返回】或【确认返回】离开",

        PAUSE_TITLE      = "游戏已暂停",
        PAUSE_TITLE_DONE = "已暂停（奇域已完成）",
        PAUSE_RESUME     = "继续游戏",
        PAUSE_RESTART    = "重开本关",
        PAUSE_RESTART_M  = "重开本关",
        PAUSE_GUIDE      = "角色与玩法指南",
        PAUSE_KEYS       = "操作说明",
        PAUSE_TOUCH      = "触控按键",
        PAUSE_LEVEL_SEL  = "返回选关",
        PAUSE_TITLE_SCR  = "返回主菜单",
        PAUSE_EXIT       = "退出游戏",
        EXITED_HINT      = "请点左上角原神菜单退出",
        EXITED_HINT_DONE = "已达成完成条件！请点左上角原神菜单完成结算",
        RESUME_DINO_BTN  = "返回小恐龙",

        CLEAR_TITLE          = "关卡通过！",
        CLEAR_SECRET         = "隐藏出口完美通关！",
        CLEAR_BOSS           = "霸王龙首领已击败！",
        CLEAR_WONDERLAND_OK  = "已达成奇域完成条件！可随时结算退出，或继续游玩",
        CLEAR_NEXT           = "进入下一关",
        CLEAR_FINISH_EXIT    = "完成结算并退出",
        CLEAR_REPLAY         = "重玩本关",
        CLEAR_SELECT         = "返回选关",

        END_SKIP_HINT        = "按 空格 / 点击 跳过",
        END_EYEBROW          = "冒险终章 · 统计总览",
        END_TITLE            = "霸王龙首领已击败！",
        END_BOSS_TIME        = "首领战用时",
        END_STAGE_PROG       = "六关全角色进度",
        END_GEM_TOTAL        = "全关宝石总收集",
        END_HERO_USED        = "本次出战恐龙",
        END_TO_CREDITS       = "查看制作与鸣谢 →",
        END_STATS_HINT       = "空格 / 点击 进入鸣谢 · 返回键 直达终章按钮",
        CRED_PRODUCER_ROLE   = "制 作 人",
        CRED_PRODUCER_NAME   = "赵相机b",
        CRED_DEV_ROLE        = "维护和前端设计",
        CRED_DEV_NAME        = "模拟咔嚓",
        CRED_SPEC_ROLE       = "特 别 鸣 谢",
        CRED_SPEC_NAME       = "8itlab/genshin-miliastra-mcp",
        CRED_SPEC_NOTE       = "千星奇域媒体目录与实测文档参考",
        CRED_PLAYER_ROLE     = "致 谢 玩 家",
        CRED_PLAYER_L1       = "感谢每一只跳上终点的像素小恐龙，",
        CRED_PLAYER_L2       = "也欢迎反馈建议！",
        CRED_FIN             = "FIN · 感谢游玩",
        CRED_ACCEL_HINT      = "按住方向键 / 点击可加速 · 返回键跳过",
        CRED_ACCEL_ON        = "加速滚动中 >>",
        CRED_BTN_EXIT        = "完成结算并退出",
        CRED_BTN_STAGE1      = "重返第 1 关",
        CRED_BTN_BOSS        = "再战首领",
        CRED_BTN_SELECT      = "返回选关",

        HUD_FIRE_OK      = "[F]火球就绪",
        HUD_FIRE_OK_M    = "火球就绪",
        HUD_CD_FMT       = "火球:%.1f秒",
        HUD_GEM_FMT      = "宝石:%d/%d",
        HUD_BOSS         = "首领",
        HUD_BOOST        = "冲刺!",
        HUD_O2           = "氧气",

        BANNER_CD        = "火球冷却中（%.1f 秒）",
        BANNER_DELAY     = "机关开启倒计时：%.1f 秒",
        BANNER_CP            = "已激活存档点，生命已回满",
        BANNER_WONDERLAND_OK = "已达成奇域完成条件！随时可结算退出",
        BANNER_SHOWCASE  = "前方有多条路线，可自由探索",
        BANNER_WEAPON    = "获得火球！按 F 或左键发射",
        BANNER_WEAPON_M  = "获得火球！点击右下【火球】发射",
        BANNER_VALVE_ON  = "水阀开启，浮台正在上升",
        BANNER_VALVE_OFF = "水阀关闭，水池已排空",
        BANNER_PUZ_OK    = "谜题已解开，大门已开启！",
        BANNER_SEQ_ERR   = "顺序错误，已重置",
        BANNER_CRYSTAL   = "水流方向已反转",
        BANNER_TOG_A     = "机关切换：A门开 / B门关",
        BANNER_TOG_B     = "机关切换：B门开 / A门关",
        BANNER_DEL_START = "踏板已触发，3秒后开门",
        BANNER_DEL_OPEN  = "机关大门已开启！",
        BANNER_WATER_RST = "请切换潜水恐龙后再入水",
        BANNER_AUTO_AG   = "本关初始倒置重力，已自动切换为反重力恐龙",
        BANNER_BOSS_IN   = "先顶 [?] 拿火球，趁首领头冠变绿反击！",
        BANNER_BOSS_P2   = "首领进入二阶段！注意脚下裂口与暗流",
        BANNER_BOSS_P3   = "首领进入最终阶段！注意尖刺与连续攻击",
        BANNER_BOSS_ARMOR = "请趁首领头冠变绿时再踩击！",
        BANNER_CHASE     = "追击者启动，快向前冲刺！",
        BANNER_VEHICLE   = "载具启动，注意躲避障碍！",
        BANNER_SWAP_CD   = "切换冷却中（%.1f 秒）",
        BANNER_SWAP_AIR  = "请站稳后再切换恐龙",
        BANNER_SWAP_WTR  = "水中无法切换为其他恐龙",
        BANNER_SWAP_INV  = "倒置重力下无法切换，请先恢复正常重力",

        CLUE_SEQ_T       = "按顺序触发符文",
        CLUE_SEQ_H       = "顺序：%d -> %d -> %d（%d/3）",
        CLUE_3SAT_T      = "电路锁",
        CLUE_SUB_T       = "砝码锁：凑出目标总和",
        CLUE_SUB_H       = "当前：%02d / %02d  %s",
        CLUE_OPEN        = "【已解锁】",
        CLUE_LOCK        = "【锁定中】",

        SIGN_TITLE       = "【提示】",
        SIGN_0           = "轻点低跳、长按高跳，按住冲刺持续加速。踩怪可连跳，站稳后可随时切换三只恐龙。",
        SIGN_1           = "顶开 [?] 砖获得火球武器！拍开关可开启铁门，击中水晶可反转地下暗流方向。",
        SIGN_2           = "切换潜水恐龙可经水栅潜入地下暗流并水下冲刺，暗流深处连通开场可见的紫色隐藏出口！",
        SIGN_3           = "拍双色开关可全图反转红青方块与桥面：实心与空框即时互换，配合相位切换直达顶层并开启密门。",
        SIGN_4           = "仅潜水恐龙可入水。排空水池可下底破砖；开水阀蓄满后浮台同步升桥，配合双色开关可进水下隐藏出口。",
        SIGN_5           = "切换反重力恐龙可反转重力（每次起跳可空中反转一次，落地或踏板重置），尖刺背面安全可踩。",
        SIGN_6           = "踩下橙色踏板后等待3秒会自动开紫门；双色开关会交替切换两组机关门与桥面。",
        SIGN_7           = "尖刺背面可安全通行。组合双色开关与3秒踏板乘矿车过渊；跳过主终点上高处尖刺桥可解锁底部隐藏出口！",
        SIGN_8           = "踩下踏板后3秒双门同开，追击者会破笼而出并全程实时追击！全速冲刺连破开关门与相位桥，乘矿车过暗流即可通关！",
        SIGN_9           = "首领战：先顶左右 [?] 砖拿火球，趁首领头冠变绿时踩击或用火球进攻！",
    }

    M.LANG_ZH = 1

    function M.IsPixelTextMode()
        return CONFIG.TEXT_RENDER_MODE ~= "native"
    end

    function M.Tr(lang, key)
        return TEXTS[key] or key
    end
end

-- 内嵌 6 关 ASCII 地图数据（与 levels/level1..6 同步）
do
    M.LEVEL_DATA = {
        [0] = [[
NAME: 1. MEADOW SLUICE
THEME: 0
TAG: V9 WORLD 1-1 + SUNKEN RIVER Q
SIGN_BASE: 0
ENTITY: berry 30 10
MAP_BEGIN
|..................................................................................................................|
|.................................................................#####.....................#######################|
|.................................................................#####.........................3..................|
|.................................................................#####............................................|
|.................................................................#####............................................|
|.................................................................#####............................................|
|.................................................................#####............................................|
|.................................................................#####............................................|
|.................................................................#####............................................|
|..........................#####..................................#####............................................|
|#########..........*......#.1.#..................................#####.................................f..........|
|#.......#.................#...#..................................#####.............................*..............|
|#.......#.........?B?.....#BBB#.....**........**...............S...D.............Q................................|
|#.......#..........................................................D..............................GGGG............|
|#..Y....#.P............e..................h..........C.........*...D........................C...e.####...e.....X..|
|#GGGGG==#GGGGGGGGGGGGGGGGGGGGGGGGGG.**.GGGGGG....GGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGG...GGGGGGGGG####GGGGGGGGGGGG|
|######~~###########################GGGG######~~~~#####################################===#########################|
|######>>>>>>>>>>>>>*>>>>>>>>>>>>>>>>>>>>>>>>>>2>>>>>>>>>>>>>>>>>>*>>>>>>>>>>>>>>>>>>>>>>>#########################|
|######>>>>>O>>>>>>>>>>>O>>>>>>>>>>>O>>>>>>>>>>>O>>>>>>>>>>>O>>>>>>>>>>>O>>>>>>>>>>>O>>>>>#########################|
|##################################################################################################################|
MAP_END
]],
        [1] = [[
NAME: 2. PHASE CLOCKTOWER
THEME: 2
TAG: V9 WHOLE-MAP PHASE STATE MACHINE
SIGN_BASE: 4
ENTITY: berry 56 18
MAP_BEGIN
|..............................................................|
|##############################################################|
|........D..................................d..................|
|........D..................................d..................|
|........D.....................K............d..................|
|........D..................................d..................|
|...Y.*..D..................................d.............X....|
|##########dddddd##############################################|
|........................d.....................................|
|........................d.....................................|
|...........DDDDD....K...d.....K...............................|
|........................d.....................................|
|........................d............e.....C..................|
|##############################################DDDDDDD#########|
|...................................D..........................|
|...................................D..........................|
|...............................K...D....K....ddddd............|
|...................................D..........................|
|#######..............C.....e.......D.....*....................|
|...3...###ddddddd#############################################|
|...................#..1..#....................................|
|...................#.....#....................................|
|.......?.....DDDDD.#BBBBB#....K...............................|
|..............................................................|
|...P..........................................................|
|GGGFGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGG===============GGGGGG|
|#########################################~~O~~~~2~~~~O~~######|
|##############################################################|
MAP_END
]],
        [2] = [[
NAME: 3. TIDAL LOCK CITADEL
THEME: 1
TAG: V9 TICK TOCK 4-STATE v x K x Q
INIT_FLOOD: 0
SIGN_BASE: 5
ENTITY: berry 33 2
MAP_BEGIN
|..............................................................|
|##############################################################|
|..............................3......D........................|
|.....................................D........................|
|.....................................D........................|
|.................................K...D........................|
|.....................................D........................|
|..................h..................D.....e.............X....|
|#########DDDDDDGGGGGGGGGdddddddGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGG|
|#########..............D......................................|
|#########.dddd.........D.........K..v.........................|
|#########..............D......................................|
|#########..........e...D.....................*.........C......|
|#########VVVVVVVVVVVVVVVVGGGGGGGGGGGGVVVVVVVVVVVVVVVVVGGGG....|
|......................................................####....|
|......................................................d.......|
|....?.v.Q.....................K..v....................d...GGGG|
|......................................................d...####|
|..P........................C.......*..................d...####|
|GGGGGGGGG::::::::::::::::GGGGGGGGGGGG:::::::::::::::::GGGGGGGG|
|#.*Y....#::::::::::::::::############:::::::::::::::::########|
|#GGGG<2<D:::::::::::::::::::::::::::::::::::::::::::::########|
|#####O<<DDD:::::::::::::::::::#######:::::::::::::::::########|
|#########:::::::::::::::::::::#..1..#w::::::::::::::::########|
|#########:::::::::::::::::::::#.....#:::::::::::::::::########|
|#########::DD:::::::::::::K:::#BBBBB#:::::::::::::::::########|
|#########:::::::::::::::::::::::::::::::::::::::::::::########|
|#########::::R:::::R::::::::::::::::::::R::::::R::::::########|
|#########GGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGGG########|
|##############################################################|
MAP_END
]],
        [3] = [[
NAME: 4. PULSE RAIL SANCTUM
THEME: 3
TAG: V9.1 BEEP BLOCK RAIL x SECRET VAULT
INIT_GRAV: 1
SIGN_BASE: 7
ENTITY: berry 17 8
ENTITY: berry 110 8
MAP_BEGIN
|..............................................................................................................|
|##############################################################################################################|
|#################################.........3........####################################.......................|
|#################################.......*...*......####################################.......................|
|#################################..................####################################.......................|
|#################################..................####################################.......................|
|#################################..................####################################.....................K.|
|.............#...#..............#..................####################################..................f....|
|.............#.1.#..............#..................####################################.......................|
|.............#...#..............#..................####################################...............#VVVVVGG|
|.......S.....#BBB#..............#..................####################################...............#.....##|
|...............**...............#..................#.........................#......#..........X....h.#.....##|
|................................#..................#.........................#......#........GGGG...GG#.....##|
|###########VVVVVVVVVV######.....#..................#.........................#......#........####...###.....##|
|................................#................#####.....................############......####...###AAAAA##|
|.....?......................h...D.....K............D..............K..........d......Z.......GGGGGGGGGG########|
|...............**..........GGG..D..................D..*.*....................d...*..Z.*...............D.......|
|..P........................###..D..C.....M.........D.........C......M........d......Z.................D.**.Y..|
|GGGGGGGGGGGGGGGAAGGGGGGGGGG###GGGGGGGGGGGGG=~~~~~~~A~~~~~~=GGGGG@GGGGG=~~~~~~A~~~~~~A~~~=GGGGGGGGGGGGGGGGGGGGG|
|###########################################~~~~2~~~#~~~~~~~###########~~~~~~~#~~~~~~#~~~~#####################|
|###########################################~~O~~~~~#~O~~~O~###########~~~O~~~#~~O~~~#~O~~#####################|
|##############################################################################################################|
MAP_END
]],
        [4] = [[
NAME: 5. CHRONO REAPER FORTRESS
THEME: 4
TAG: V9.1 NON-STOP 62-TILE A* CHASE
INIT_FLOOD: 0
SIGN_BASE: 8
MAP_BEGIN
|..............................................................................................................................|
|##############################################################################################################################|
|#######################################################################################.......................................|
|#######################################################################################.......................................|
|#######################################################################################.......................................|
|#######################################################################################.......................................|
|#######################################################################################.......................................|
|#######################################################################################.......................................|
|###############################################################################################AAAAAAAAAAAAAAAA#####..........|
|#######################################################################################................3...........#..........|
|#######################################################################################............................#.*.Y......|
|#######################################################################################............................GGGGGGG....|
|#####################..#####.....................######################################............................#######....|
|#####################..#...#.....................######################################.......................................|
|#####################..#.1.#.....................#################....................#.......................................|
|##########VVVVVVVVVV#..#...#.....................#################....................D...............Q.......................|
|.....?..v..............#BBB#.....................#################.................K..D.......................................|
|.................................................#################....................D...*.*............*...*................|
|..P..................................C..*........#################.............e......D...........M...........................|
|GGGGGGGGGG..........GGGGGGGGGG....GGGGGGGGG......#################....GGGGAAGGGGGGGGGGGGdddddddGFGGG=<<<<AAAAA<<<<=GG.........|
|##########::::::::::##########....#########......#.........#..........##################.......#####<<<<<#####<<<<<##.........|
|##########::::::::::#.............###.....Z......Z.........D........GG##################.......#####<<<<<<<<<<<<<<<##GG.......|
|##########GG::::::::#...........GG###.....Z......Z......S..D........####################.......#####<<<<<<<<<<<<<<<####.......|
|############::::::::#...........#####.....Z......Z.........D..**..GG####################.......#####<<<<<<<<<<<<<<<####GG.....|
|############R:::R:::#...........#####.H...Z....*.Z.........D......######################.......#####<<<O<<<O<<<O<<<######m.X..|
|##########GGGGGGGGGGG==~~~~~~==GGGGGGGGGGGGGG@GGGGGGAAGGGGGGGVVVVG######################AAAAAAA#####<<<<<<<<<<<<<<<######GGGGG|
|#####################~~O~~2~O~~##############################....#############################################################|
|##############################################################################################################################|
MAP_END
]],
        [5] = [[
NAME: 6. OVERLORD ARENA
THEME: 4
TAG: 3-PHASE MARKOV BOSS
BOSS: 1
SIGN_BASE: 9
MAP_BEGIN
|############################|
|############################|
|............................|
|............................|
|............................|
|............................|
|............................|
|............................|
|............----............|
|....--?..............?--....|
|...n.P......................|
|...-GGGGGGGGGGGGGGGGGGGG-...|
|~~~~~~~~~~~~~~~~~~~~~~~~~~~~|
|~~~~~~~~~~~~~~~~~~~~~~~~~~~~|
|~~O~~~~~~~~~~~~~~~~~~~~~~O~~|
|~~~~~~~~~~~~~~O~~~~~~~~~~~~~|
|############################|
MAP_END
]],
    }
    M.MAX_LEVELS = 6
end

-- TileId、TileMap、谜题求解与关卡解析器
do
    local Util = M.Util
    local Abil = M.Abil
    local TILE_SIZE = M.CONFIG.TILE_SIZE
    local math_abs = math.abs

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
        INTACT         = 0,
        BOUNCE_MAX     = 10,
        BROKEN         = 13,
        SPENT          = 14,
        GATE_OPEN      = 15,
        SWITCH_ON      = 16,
        GATE_PERM_OPEN = 17,
    }
    M.Dyn = Dyn

    function M.IsGateOpen(d)
        return d == Dyn.GATE_OPEN or d == Dyn.GATE_PERM_OPEN
    end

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
        self.goals = {}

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
        if ty < 0 then return Tile.EMPTY end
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
        local signs = self.signs
        local n = #signs
        if activeSignIdx ~= nil and activeSignIdx >= 0 then
            for i = 1, n do
                local s = signs[i]
                if s.textIdx == activeSignIdx then
                    local sx = s.tx * TILE_SIZE + 8.0
                    local sy = s.ty * TILE_SIZE + 8.0
                    if math_abs(px - sx) <= 38.0 and math_abs(py - sy) <= 32.0 then
                        return activeSignIdx
                    end
                    break
                end
            end
        end
        for i = 1, n do
            local s = signs[i]
            local sx = s.tx * TILE_SIZE + 8.0
            local sy = s.ty * TILE_SIZE + 8.0
            if math_abs(px - sx) <= 24.0 and math_abs(py - sy) <= 22.0 then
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

    function TileMap:IsDryBasinBubble(tx, ty)
        if self.floodActive then return false end
        local w = self.width
        if tx < 0 or tx >= w or ty <= 0 or ty >= self.height then return false end
        if self.baseTiles[ty * w + tx + 1] ~= Tile.BUBBLE then return false end
        return self.baseTiles[(ty - 1) * w + tx + 1] == Tile.FLOOD_ZONE
    end

    function TileMap:IsDrainedFloodTile(tx, ty)
        if self.floodActive then return false end
        local w = self.width
        if tx < 0 or tx >= w or ty < 0 or ty >= self.height then return false end
        return self.baseTiles[ty * w + tx + 1] == Tile.FLOOD_ZONE
    end

    function TileMap:IsOpenGateInWater(tx, ty)
        local w = self.width
        if tx < 0 or tx >= w or ty < 0 or ty >= self.height then return false end
        local idx = ty * w + tx + 1
        if self.baseTiles[idx] ~= Tile.GATE or (not M.IsGateOpen(self.dynState[idx] or 0)) then return false end
        return self:IsDirectWater(tx - 1, ty) or self:IsDirectWater(tx + 1, ty) or self:IsDirectWater(tx, ty - 1)
    end

    function TileMap:IsOpenGateInDrainedBasin(tx, ty)
        if self.floodActive then return false end
        local w = self.width
        if tx < 0 or tx >= w or ty < 0 or ty >= self.height then return false end
        local idx = ty * w + tx + 1
        if self.baseTiles[idx] ~= Tile.GATE or (not M.IsGateOpen(self.dynState[idx] or 0)) then return false end
        return self:GetBase(tx - 1, ty) == Tile.FLOOD_ZONE
            or self:GetBase(tx + 1, ty) == Tile.FLOOD_ZONE
            or self:GetBase(tx, ty - 1) == Tile.FLOOD_ZONE
    end

    -- 38 格编译期快速分类查表：0=永不为实心/水, 1=恒为实心/水, 2=需动态判定
    local kSolidQuick = {
        [0] = 0, [1] = 1, [2] = 1, [3] = 0, [4] = 2, [5] = 1, [6] = 0, [7] = 0,
        [8] = 0, [9] = 0, [10] = 2, [11] = 1, [12] = 1, [13] = 1, [14] = 1, [15] = 2,
        [16] = 2, [17] = 1, [18] = 1, [19] = 1, [20] = 1, [21] = 1, [22] = 1, [23] = 1,
        [24] = 1, [25] = 1, [26] = 1, [27] = 0, [28] = 0, [29] = 2, [30] = 0, [31] = 0,
        [32] = 0, [33] = 1, [34] = 2, [35] = 1, [36] = 0, [37] = 0,
    }
    local kDirectWaterQuick = {
        [0] = 0, [1] = 0, [2] = 0, [3] = 0, [4] = 0, [5] = 0, [6] = 1, [7] = 1,
        [8] = 1, [9] = 1, [10] = 1, [11] = 0, [12] = 0, [13] = 0, [14] = 0, [15] = 0,
        [16] = 0, [17] = 0, [18] = 0, [19] = 0, [20] = 0, [21] = 0, [22] = 0, [23] = 0,
        [24] = 0, [25] = 0, [26] = 0, [27] = 0, [28] = 2, [29] = 2, [30] = 0, [31] = 0,
        [32] = 0, [33] = 0, [34] = 0, [35] = 0, [36] = 0, [37] = 0,
    }
    local kWaterQuick = {
        [0] = 0, [1] = 0, [2] = 0, [3] = 2, [4] = 0, [5] = 0, [6] = 1, [7] = 1,
        [8] = 1, [9] = 1, [10] = 2, [11] = 0, [12] = 0, [13] = 0, [14] = 0, [15] = 0,
        [16] = 0, [17] = 0, [18] = 0, [19] = 0, [20] = 0, [21] = 0, [22] = 0, [23] = 0,
        [24] = 0, [25] = 0, [26] = 0, [27] = 0, [28] = 2, [29] = 2, [30] = 0, [31] = 0,
        [32] = 0, [33] = 0, [34] = 0, [35] = 0, [36] = 0, [37] = 0,
    }

    function TileMap:IsSolidFor(tx, ty, actorAbil, gravDir)
        local w = self.width
        if tx < 0 or tx >= w then return true end
        if ty < 0 or ty >= self.height then return false end
        local idx = ty * w + tx + 1
        local t = self.baseTiles[idx] or 0
        local sc = kSolidQuick[t]
        if sc == 0 then return false end
        if sc == 1 then return true end
        if t == 15 then local d = self.dynState[idx] or 0; return d ~= 15 and d ~= 17 end
        if t == 16 then return self.toggleChannelB end
        if t == 4 then return (self.dynState[idx] or 0) ~= 13 end
        if t == 10 then return (actorAbil & Abil.kSwim) == 0 end
        if t == 34 then
            local d = self.dynState[idx] or 0
            return not (self.puzzleSolved or self.delayCompleted or d == 15 or d == 17)
        end
        if t == 29 then return self:IsDryBasinBubble(tx, ty) end
        return false
    end

    function TileMap:IsOneWay(tx, ty)
        local w = self.width
        if tx < 0 or tx >= w or ty < 0 or ty >= self.height then return false end
        return self.baseTiles[ty * w + tx + 1] == 3
    end

    function TileMap:IsDirectWater(tx, ty)
        local w = self.width
        if tx < 0 or tx >= w or ty < 0 or ty >= self.height then return false end
        local t = self.baseTiles[ty * w + tx + 1] or 0
        local wc = kDirectWaterQuick[t]
        if wc == 0 then return false end
        if wc == 1 then return true end
        if t == 28 then return self.floodActive end
        return not self:IsDryBasinBubble(tx, ty)
    end

    function TileMap:IsSubmergedOneway(tx, ty)
        local w = self.width
        if tx < 0 or tx >= w or ty < 0 or ty >= self.height then return false end
        local base = self.baseTiles
        local rowOff = ty * w + 1
        if base[rowOff + tx] ~= 3 then return false end
        if self:IsDirectWater(tx, ty - 1) then return true end
        local lx = tx - 1
        while lx >= 0 and base[rowOff + lx] == 3 do lx = lx - 1 end
        if not self:IsDirectWater(lx, ty) then return false end
        local rx = tx + 1
        while rx < w and base[rowOff + rx] == 3 do rx = rx + 1 end
        return self:IsDirectWater(rx, ty)
    end

    function TileMap:IsDrainedBasinOneway(tx, ty)
        if self.floodActive then return false end
        local w = self.width
        if tx < 0 or tx >= w or ty < 0 or ty >= self.height then return false end
        local base = self.baseTiles
        local rowOff = ty * w + 1
        if base[rowOff + tx] ~= 3 then return false end
        if ty > 0 and base[(ty - 1) * w + tx + 1] == 28 then return true end
        local lx = tx - 1
        while lx >= 0 and base[rowOff + lx] == 3 do lx = lx - 1 end
        if lx < 0 or base[rowOff + lx] ~= 28 then return false end
        local rx = tx + 1
        while rx < w and base[rowOff + rx] == 3 do rx = rx + 1 end
        return rx < w and base[rowOff + rx] == 28
    end

    function TileMap:IsWater(tx, ty, actorAbil)
        local w = self.width
        if tx < 0 or tx >= w or ty < 0 or ty >= self.height then return false end
        local t = self.baseTiles[ty * w + tx + 1] or 0
        local wc = kWaterQuick[t]
        if wc == 0 then return false end
        if wc == 1 then return true end
        if t == 10 then return (actorAbil & Abil.kSwim) ~= 0 end
        if t == 28 then return self.floodActive end
        if t == 3 then return self:IsSubmergedOneway(tx, ty) end
        return not self:IsDryBasinBubble(tx, ty)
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

    function TileMap:SetNearbyGates(sx, radiusX, open, permanent)
        local x0 = Util.Max(0, sx - radiusX)
        local x1 = Util.Min(self.width - 1, sx + radiusX)
        local st = permanent and Dyn.GATE_PERM_OPEN or (open and Dyn.GATE_OPEN or Dyn.INTACT)
        local waterAdjacentChanged = false
        for y = 0, self.height - 1 do
            local row = y * self.width + 1
            for x = x0, x1 do
                if self.baseTiles[row + x] == Tile.GATE then
                    local cur = self.dynState[row + x] or Dyn.INTACT
                    if (not permanent) and cur == Dyn.GATE_PERM_OPEN then
                        -- 保留 S/T 一次性开启的常开闸门，防止 K 相位开关误关导致软锁死
                    elseif cur ~= st then
                        self.dynState[row + x] = st
                        if self.floodActive or self:IsDirectWater(x - 1, y) or self:IsDirectWater(x + 1, y)
                            or self:IsDirectWater(x, y - 1) or self:IsDirectWater(x, y + 1) then
                            waterAdjacentChanged = true
                        end
                    end
                end
            end
        end
        if waterAdjacentChanged then
            self.terrainVersion = self.terrainVersion + 1
        end
    end

    function TileMap:SyncGlobalSwitchIndicators(tileKind, on)
        local st = on and Dyn.SWITCH_ON or Dyn.INTACT
        local total = self.width * self.height
        for i = 1, total do
            if self.baseTiles[i] == tileKind then
                self.dynState[i] = st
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
                    if #self.activeBounceTiles < 16 then
                        self.dynState[idx] = Dyn.BOUNCE_MAX
                        self:AddActiveBounce(idx)
                    else
                        self.dynState[idx] = Dyn.BROKEN
                    end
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
                if #self.activeBounceTiles < 16 then
                    self.dynState[idx] = Dyn.BOUNCE_MAX
                    self:AddActiveBounce(idx)
                else
                    self.dynState[idx] = Dyn.SPENT
                end
                self.visualVersion = self.visualVersion + 1
                return 2
            end
            return 0
        end

        if t == Tile.SWITCH_FLOOR and (gravDir > 0 or fromProjectile) then
            if d == Dyn.INTACT then
                self.dynState[idx] = Dyn.SPENT
                self:SetNearbyGates(tx, 26, true, true)
                self.visualVersion = self.visualVersion + 1
                return 3
            end
            return 0
        end

        if t == Tile.SWITCH_CEIL and (actorAbil & Abil.kFlipGrav) ~= 0 and (gravDir < 0 or fromProjectile) then
            if d == Dyn.INTACT then
                self.dynState[idx] = Dyn.SPENT
                self:SetNearbyGates(tx, 26, true, true)
                self.visualVersion = self.visualVersion + 1
                return 3
            end
            return 0
        end

        if t == Tile.SWITCH_TOGGLE then
            self.toggleChannelB = not self.toggleChannelB
            self:SyncGlobalSwitchIndicators(Tile.SWITCH_TOGGLE, self.toggleChannelB)
            self:SetNearbyGates(tx, 32, self.toggleChannelB, false)
            self.visualVersion = self.visualVersion + 1
            return 9
        end

        if t == Tile.VALVE then
            self.floodActive = not self.floodActive
            self:SyncGlobalSwitchIndicators(Tile.VALVE, self.floodActive)
            self.visualVersion = self.visualVersion + 1
            self.terrainVersion = self.terrainVersion + 1
            return 5
        end

        if t == Tile.SHOOT_TARGET then
            self.currentsReversed = not self.currentsReversed
            self:SyncGlobalSwitchIndicators(Tile.SHOOT_TARGET, self.currentsReversed)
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
                elseif len > 0 and string.sub(rawLine, 1, 1) ~= ";" and string.sub(rawLine, 1, 2) ~= "//"
                    and string.sub(rawLine, 1, 7) ~= "ENTITY:" and #mapRows < 32 then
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

        local OVERLAY_WATER_CARRIERS = { ["*"] = true, ["1"] = true, ["2"] = true, ["3"] = true, ["w"] = true }
        local function inferWaterTile(row, rw, x, defaultWater)
            local leftT = Tile.EMPTY
            for lx = x - 1, 0, -1 do
                local ch = string.sub(row, lx + 1, lx + 1)
                if not OVERLAY_WATER_CARRIERS[ch] then
                    if WATER_CHARS[ch] then
                        if ch == ">" then leftT = Tile.CURRENT_R
                        elseif ch == "<" then leftT = Tile.CURRENT_L
                        elseif ch == "^" then leftT = Tile.CURRENT_U
                        elseif ch == ":" then leftT = Tile.FLOOD_ZONE
                        else leftT = Tile.WATER end
                    end
                    break
                end
            end
            local rightT = Tile.EMPTY
            for rx = x + 1, rw - 1 do
                local ch = string.sub(row, rx + 1, rx + 1)
                if not OVERLAY_WATER_CARRIERS[ch] then
                    if WATER_CHARS[ch] then
                        if ch == ">" then rightT = Tile.CURRENT_R
                        elseif ch == "<" then rightT = Tile.CURRENT_L
                        elseif ch == "^" then rightT = Tile.CURRENT_U
                        elseif ch == ":" then rightT = Tile.FLOOD_ZONE
                        else rightT = Tile.WATER end
                    end
                    break
                end
            end
            if leftT == Tile.CURRENT_R or leftT == Tile.CURRENT_L or leftT == Tile.CURRENT_U then return leftT end
            if rightT == Tile.CURRENT_R or rightT == Tile.CURRENT_L or rightT == Tile.CURRENT_U then return rightT end
            if leftT == Tile.WATER then return leftT end
            if rightT == Tile.WATER then return rightT end
            if leftT ~= Tile.EMPTY then return leftT end
            if rightT ~= Tile.EMPTY then return rightT end
            return defaultWater and Tile.WATER or Tile.EMPTY
        end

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
                    tid = inferWaterTile(row, rw, x, false)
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
                    tid = inferWaterTile(row, rw, x, true)
                elseif c == "h" then
                    outPool:Spawn(EntKind.HEART_PICKUP, x * TILE_SIZE + 3.0, y * TILE_SIZE + 3.0, 10.0, 10.0, 0.0, 0.0)
                    tid = Tile.EMPTY
                elseif c == "m" then
                    if #bonusSlots < 16 then bonusSlots[#bonusSlots + 1] = { tx = x, ty = y } end
                    tid = Tile.EMPTY
                elseif c == "R" then
                    outPool:Spawn(EntKind.FLOAT_RAFT, x * TILE_SIZE, y * TILE_SIZE + 6.0, 32.0, 10.0, 0.0, 0.0)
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
                if tid == Tile.GOAL or tid == Tile.SECRET_GOAL then
                    local gn = #outMap.goals
                    outMap.goals[gn + 1] = x * TILE_SIZE + 8.0
                    outMap.goals[gn + 2] = y * TILE_SIZE + 8.0
                end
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
            if pe.tx and pe.ty and pe.tx >= 0 and pe.tx < maxRowW and pe.ty >= 0 and pe.ty < rowCount then
                local px, py = pe.tx * TILE_SIZE + 1.0, pe.ty * TILE_SIZE + 2.0
                if pe.kind == EntKind.WALKER then outPool:Spawn(EntKind.WALKER, px, py, 14.0, 14.0, -45.0, 0.0)
                elseif pe.kind == EntKind.FLYER then outPool:Spawn(EntKind.FLYER, px, py, 14.0, 12.0, 0.0, 0.0)
                elseif pe.kind == EntKind.SWIMMER then outPool:Spawn(EntKind.SWIMMER, px, py, 14.0, 12.0, -42.0, 0.0)
                elseif pe.kind == EntKind.HEART_PICKUP then outPool:Spawn(EntKind.HEART_PICKUP, px + 2.0, py + 1.0, 10.0, 10.0, 0.0, 0.0)
                elseif pe.kind == EntKind.BERRY_PICKUP then outPool:Spawn(EntKind.BERRY_PICKUP, px + 2.0, py + 1.0, 10.0, 10.0, 0.0, 0.0)
                elseif pe.kind == EntKind.FLOAT_RAFT then outPool:Spawn(EntKind.FLOAT_RAFT, pe.tx * TILE_SIZE, pe.ty * TILE_SIZE + 6.0, 32.0, 10.0, 0.0, 0.0)
                elseif pe.kind == EntKind.CHASER then outPool:Spawn(EntKind.CHASER, pe.tx * TILE_SIZE, pe.ty * TILE_SIZE - 4.0, 20.0, 20.0, 0.0, 0.0)
                elseif pe.kind == EntKind.VEHICLE then outPool:Spawn(EntKind.VEHICLE, pe.tx * TILE_SIZE, pe.ty * TILE_SIZE + 6.0, 32.0, 10.0, 0.0, 0.0)
                end
            end
        end

        outMap.visualVersion = outMap.visualVersion + 1
        outMap.terrainVersion = (outMap.terrainVersion or 0) + 1
        return true
    end
end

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

-- 霸王龙首领 3 阶段混合神经 AI（9x7x4 Conv + 16 维 GRU + MLP + 12 拍推演 + 马尔可夫/意图预测）
do
    local Util      = M.Util
    local Abil      = M.Abil
    local ACT       = M.ACT
    local Tile      = M.Tile
    local EntKind   = M.EntKind
    local EFlag     = M.EFlag
    local PhysConst = M.PhysConst
    local TILE_SIZE = M.CONFIG.TILE_SIZE
    local INV_TILE  = 1.0 / TILE_SIZE
    local FIXED_DT  = M.CONFIG.FIXED_DT
    local math_sqrt = math.sqrt
    local math_log  = math.log
    local math_floor = math.floor
    local math_abs   = math.abs

    local PA = { LEFT = 0, RIGHT = 1, JUMP = 2, SPRINT = 3, STOP = 4, DIVE = 5, FLIP = 6, SHOOT = 7, COUNT = 8 }
    local Intent = { APPROACH = 0, RETREAT = 1, PREPARE_JUMP = 2, FLANK = 3 }
    local BM = {
        SHOCKWAVE = 0, ANTI_AIR_ARC = 1, DEPTH_CHARGE = 2, CEILING_BEAM = 3,
        DASH_CHARGE = 4, METEOR_LEAP = 5, SUMMON_MINIONS = 6, ARENA_LOCKDOWN = 7, COUNT = 8,
    }
    local BPhase = { IDLE = 0, TELEGRAPH = 1, EXECUTE = 2, RECOVER = 3 }

    M.BossMove = BM
    M.BossPhase = BPhase
    M.BossIntent = Intent

    local INTENT_NAMES = { [0] = "APPROACH", [1] = "RETREAT", [2] = "PREP_JUMP", [3] = "FLANK" }
    local MOVE_NAMES   = {
        [0] = "SHOCKWAVE", [1] = "ANTI_AIR", [2] = "DEPTH_MINE", [3] = "CEIL_BEAM",
        [4] = "DASH", [5] = "METEOR", [6] = "SUMMON", [7] = "LOCKDOWN",
    }

    local W_TUNED = {
        baseScore = { [0] = 0.85, [1] = 1.05, [2] = 1.20, [3] = 1.35, [4] = 0.88, [5] = 0.95, [6] = 1.10, [7] = 1.15 },
        repeatPenalty = 2.85, entropyReg = 0.18, jitterAmp = 0.45,
        telegraphSec = 0.42, recoverBaseSec = 0.78, idleBaseSec = 0.48,
    }

    local kIntentWeights = {
        [0] = { -2.4,  0.1, -0.3,  0.1, -0.2, -0.4 },
        [1] = {  2.5,  0.1,  0.9, -0.1,  0.0, -0.5 },
        [2] = { -0.2, -2.6,  0.2,  1.1, -0.8,  0.2 },
        [3] = { -0.3, -0.2, -0.4,  0.4,  1.3,  2.3 },
    }
    local kIntentBias = { [0] = 0.25, [1] = 0.0, [2] = 0.15, [3] = 0.05 }

    local kCos16Deg = 0.9612617
    local kSin16Deg = 0.2756374
    local kComboShortTelegraphSec = 0.22

    -- 离线标定 int8 权重（强陪练 Grandmaster MPC Bot 对练重训，与 src/boss/boss_net_weights_data.hpp 逐字节同步）
    local NET = {
        sDw = 0.0156250, sPw = 0.0156250, sGru = 0.0156250, sMlp = 0.0156250, sPos = 0.0156250, sAct = 0.0156250,
        wNetPrior = 0.9342, wRollout = 1.5493, wSoftHit = 1.0391, wLaneZone = 0.7778, wBossRisk = 1.1185, wDodgeThresh = 0.6637,
        dwW = {
            {  4,  8,  4,  8, 20,  8,  4,  8,  4 },
            {  4,  8,  4,  9, 20,  8,  4,  8,  4 },
            { -8,-14, -8,  0,  0,  0,  8, 14,  8 },
            { -8,  0,  8,-14,  0, 14, -8,  0,  7 },
        },
        dwB = { 0, 0, 0, 0 },
        pwW = {
            { 48,  0,  0,  0 },
            {  0, 48,  0,  0 },
            {  0,  0, 48,  0 },
            {  0,  0,  0, 48 },
            {-16,  0,  0, 56 },
            {  0, 48,  0, 24 },
            {  0,  0, 52, 28 },
            { 44,  0, 24,  0 },
        },
        pwB = { 0, 0, 0, 0, 0, 0, 0, 0 },
        gruWz = {
            {  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0 },
            {  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  1,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0, -1, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  1,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0 },
            {  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0, -1,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0, -1,  0,  0 },
            {  0,  0,  0,  1,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0 },
        },
        gruBz = { -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32, -32 },
        gruWr = {
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  1,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  1,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  1,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
        },
        gruBr = { 32, 32, 31, 32, 32, 32, 32, 32, 32, 31, 32, 32, 33, 32, 32, 32 },
        gruWg = {
            { 24,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  1, 24,  0,  0,  0,  0, -1,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1 },
            {  0,  0, 24,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0, 28,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0, 24,  0,  0,  0, -1,  0,  0,  0, 52,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0, 24,  0,  1,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0, -1,  0,  0, -1,  0,  0,  1,  0,  1, 28,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  1,  0,  0,  0,  0, 24,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  1,  0, -1,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0,  0,  0,  2,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0, 24,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0, -1,  0, 24,  0, -1,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 28,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 53,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0, -1, -1,  0, -1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  1,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0 },
            {  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  0,  1,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, -1,  0,  0,  1,  0,  1,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0 },
            {  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 52,  0,  0,  0,  0,  0,  0,  0,  0, -1,  2,  3,  0,  0,  1,  0, -1,  0,  1,  0,  2,  0,  1,  1,  2 },
        },
        gruBg = { 1, -1, 0, -1, 0, 0, 0, 0, 0, -2, 0, 1, 4, 1, 1, -2 },
        mlpW = {
            { 42,  2, -1,  0, -1,  0, -1, -3, -4,  2,  6, -1,  6,  0,  0,  0, 36,  2,  0,  2,  0,  2,  0, -3,  5,  0,  3, -1, -5,  1,  0, -2 },
            {  0, 43, -1, -4,  2, -4,  0,  0,  2, -1, -1, -1, -4,  1,  1,  0, -4, 39,  1, -4, -3,  0,  0, -2,  1, -1,  3, -1, -1,  0,  0,  0 },
            {  1, -3, 42,  3,  2, -3, -2,  1,  6,  0, -3,  0,  1,  5, -1,  0,  0,  0, 37,  1,  0, -1,  0, -3,  2,  5,  0,  1,  0,  2,  3,  0 },
            { -5, -4, -3, 42, -1,  0,  0, -1, -2, -3,  5,  0, -1,  0, -1,  2,  0,  0,  0, 36,  1, -4, -2,  2, -1, -1, -1, -3,  4,  3, -1, -3 },
            { -2,  0,  0,  1, 42,  0,  0, -2,  4,  1, -1, -1, -3,  2,  2, -2,  4,  0,  3,  2, 35, -2,  2,  1,  0,  0, -3, -1, -1,  1, -1,  1 },
            {  2,  1, -4,  0,  1, 43,  6, -1,  1,  2, -1, -1,  1,  1,  2, -1,  0,  0,  1,  5,  2, 36,  1,  0,  1,  0, -3, -2, -2,  2, -2, -1 },
            { -2, -7,  1,  0,  2, -3, 42,  0, -4,  0, -1, -4, -2,  0,  0, -1,  1,  0,  0, -1, -1,  2, 32,  1,  0, -2, -6, -4, -1, -1,  2,  0 },
            { -1,  1,  0,  5,  0,  0, -1, 42,  1,  1, -4,  1,  2, -5,  0, -1, -1,  4,  0,  0,  1,  2, -1, 35,  5, -4,  0, -2,  1, -3,  2,  1 },
            { -1, -1,  0,  4, -1, -2,  1,  1, 42,  0,  0,  1, -4, -2,  0,  0, -1, -3,  2, -4, -6, -3,  0, -4, 37,  1,  1, -1,  3,  0,  0, -5 },
            {  1, -2,  0,  1,  3,  0, -1, -1, -1, 46,  0,  0,  0, -5, -1, -1,  0, -1,  0,  1,  1,  3,  3, -2,  0, 37,  1, -1,  0,  0, -1,  0 },
            {  1, -1,  0,  0, -1,  0, -1, -1, -1,  0, 41, -2,  2,  2,  0, -1,  0,  0,  2,  0,  0,  0,  2, -5,  0, -4, 38, -1,  0,  0, -1, -1 },
            { -2,  0, -1, -2, -4,  1,  0,  0,  3, -2, -2, 39,  0,  1, -4, -1, -1,  2,  1,  0,  0,  0, -1, -4,  0,  0,  0, 33,  1, -1,  0,  6 },
            { -1,  0, -1, -1,  1, -1,  0, -3,  4, -2, -2, -2, 35,  1,  0, -2,  2, -1, -1,  2,  7,  2, -3,  1,  0, -2, -2,  0, 27,  0,  0,  0 },
            {  0,  5,  1,  0,  0,  1, -2,  0, -2,  0, -3,  0,  1, 44,  1, -2, -4,  0,  0, -6, -2, -1,  4,  0,  3,  0,  2, -2, -1, 33,  3,  1 },
            {  1,  1,  0,  6, -2, -1,  0,  0, -2,  0,  1,  2,  0,  1, 42, -3,  2,  2,  0,  0,  0,  2,  0, -1,  1,  1, -1,  2,  0,  0, 36,  0 },
            {  5,  0,  1, -2,  0,  0,-10, -1,  3,  5,  0,  0,  1,  2,  1, 42,  3, -2, -3,  1, -1,  1, -7,  2,  1,  1, -2,  0,  2, -1, -1, 35 },
            {-43, -1,  2,  3,  1, -3, -1, -4,  2, -1, -1,  3, -2,  0, -1,  0,-32, -1,  2, -3,  1, -2,  1,  0, -3, -2,  0, -2, -2, -1, -1, -3 },
            { -1,-42,  0,  0,  3,  0,  0, -2, -1,  0,  0, -1,  2, -3,  0, -1,  0,-38,  1,  0,  0,  0,  0,  2,  2, -1, -2,  1, -1, -2, -3, -3 },
            {  0,  1,-41,  0,  1,  1,  1,  1,  3,  7, -2,  0, -1, -2, -5,  1, -1,  1,-36, -3,  0,  0,  0, -2, -2, -4, -3, -2,  0,  4,  0,  1 },
            {  1,  1,  1,-41,  0,  1,  0,  2,  2, -2, -7,  1, -1,  0,  4,  1,  1,  0,  3,-36,  0,  0,  0,  1, -3, -2, -1,  1,  0,  0,  3, -1 },
            {  0,  0,  4,  0,-41, -4,  0, -1, -2,  1,  0,  2,  0,  0,  4,  0,  1, -1,  0,  0,-36,  0,  0, -2,  0, -4, -1, -1,  0,  1, -3, -1 },
            {  0, -4, -1,  2,  6,-43, -4,  1, -1, -2,  0, -2, -7, -1,  0,  0,  1,  0,  3, -2,  0,-32,  0,  5,  0, -4,  1, -2,  4,  4,  0,  0 },
            {  0,  0, -5, -3, -1,  0,-43, -3,  0, -2,  0,  0, -1, -1,  1, -2,  1,  0,  1, -1,  0, 11,-35, -4,  0,  0,  1,  1, -2,  1,  0,  0 },
            {  0,  1,  3,  0,  4,  0, -3,-42,  0,  0,  0, -4,  4,  1,  0,  2, -4,  0, -3, -1,  1, -3,  0,-38,  0,  0, -2,  0, -3,  3,  0, -1 },
        },
        mlpB = { -1, 0, -1, 0, -1, -2, 0, -1, 2, -3, 0, -2, 0, 0, 4, 3, 0, 3, 0, 1, 1, -2, 1, 0 },
        posW = {
            { 43,  0,  0,  4,-42,  0, -2,  2, -2, -6,-31,  4,  0,  1, -1, -2,-34,  7,  3, -1, 49,  0,  3,  1 },
            {  0, -1, -1,  2, -1,  0,  0, -1,  2, 46, 14, 73, -2,  3,  1,  3, -1,  1, -2,  4, -4, -4, -7,  1 },
            { -1,  1, -2, -2,  0,  0, -1,  2, -2, -3, -3, -1,  0, -3, -1, -4,  0, -4,  1,  6,  0,  3, -1, -1 },
        },
        posB = { 4, -6, 1 },
        actW = {
            { -2, -1,  1,  2, -3,  5, -2,-50, -1, -1, -3, -1, 38,  1,  0, 27,  5, -2,  0,  0,  0,  0,  4,  0 },
            { -5, -1,  2,  1,  2, -4, 28,  0, 52,  0,  0, -4, -4, 50, 62, -4,  2,  0,  0, -2, -4,  0,  1,  3 },
            { 10, -3,  1,  0, -3,  0, -2,100, -2,  5, -1,-27,  3,  0,  5, 21,  1,  0,  1,  3, -7, -1,  2, -1 },
            { 17,  0,  1,  1,  1,  1, -2, -2, 91,  0,  3,  2,  2,  0, 35,  2,  0, -4,  0, -5, -1,  1,  2, -2 },
            { -2,  3, -3, -2,  5, -5, -1, -1,  2, -4,  0,-27, 35, 38,  1,  0,  5, -1, -1, -4, -2,  3,  2, -1 },
            { -1,  1, -2, -2, -1,  0, -3,  2,  0, 57,  1, 56,  2, 34,  2, -3, -3,  3, -1,  1, -2, -3, -1, -5 },
            { -2,  0,  0, -1,  1,  3, 24, 36, -2,  1,  1,  0,  1, 31,  0, -1,  1, -1, -1, -2, -2, -2,  2,  2 },
            {  2,  4,  1, -3,  0,  3, 30, 34, 47, -3, -1,  2, -2,  1, 10, 51, -1,  5, -3,  0, -4, -1, -3,  1 },
            {  2, -1, 25,  3,  1,  0, -1, -4, -1, -1,  0, -1,  0, -2,  1,  0,  0, -1, 27,  0,  3,  0, -7, -3 },
            {  1, -2, -1, 24,  1,  0,  1, -5, -1, -1, -2, -3,  1, -1, -1,  0, -1,  2,  4,-27,  3, -5,  1, -4 },
        },
        actB = { 1, 2, -18, -3, -8, 0, 1, 0, 0, -6 },
    }

    local function HardSigmoid(x) return Util.Clamp(x * 0.25 + 0.5, 0.0, 1.0) end
    local function HardTanh(x) return Util.Clamp(x, -1.0, 1.0) end
    local function ReLU(x) return (x > 0.0) and x or 0.0 end

    local function RectGapDist(ax, ay, aw, ah, bx, by, bw, bh)
        local dx = 0.0
        if ax + aw < bx then dx = bx - (ax + aw)
        elseif bx + bw < ax then dx = ax - (bx + bw) end
        local dy = 0.0
        if ay + ah < by then dy = by - (ay + ah)
        elseif by + bh < ay then dy = ay - (by + bh) end
        if dx == 0.0 then return dy
        elseif dy == 0.0 then return dx end
        return math_sqrt(dx * dx + dy * dy)
    end

    local function CountArenaMinions(entities)
        local n = 0
        for i = 1, entities.activeCount do
            local id = entities.denseList[i]
            if entities:IsEnemy(id) and (entities.flags[id] & EFlag.SQUASHED) == 0 then
                n = n + 1
            end
        end
        return n
    end

    local function ComputeMirroredFlipTarget(boss, target, leadSec)
        local tCx = target.x + target.w * 0.5
        local arenaMinX = boss.arenaLeftX + 18.0
        local arenaMaxX = boss.arenaRightX + boss.w - 18.0
        local predX = Util.Clamp(tCx + target.vx * leadSec * 0.85, arenaMinX, arenaMaxX)
        if target.gravDir > 0 then
            return predX, boss.ceilingY + 14.0, -1
        end
        return predX, boss.floorY - 12.0, 1
    end

    local Boss = {}
    Boss.__index = Boss

    function Boss.New()
        local self = setmetatable({}, Boss)
        self.active = false
        self.defeated = false
        return self
    end

    function Boss:Reset(spawnX, spawnY, map)
        self.active = map.isBossArena
        self.defeated = false
        self.x = spawnX; self.y = spawnY
        self.prevX = spawnX; self.prevY = spawnY
        self.vx = 0.0; self.vy = 0.0
        self.w = 34.0; self.h = 34.0
        self.facing = -1
        self.hp = 30; self.maxHp = 30
        self.arenaPhase = 1
        self.hurtTimer = 0.0; self.invulnTimer = 0.0

        self.arenaLeftX = 24.0
        self.arenaRightX = (map.width - 2) * TILE_SIZE - self.w
        self.ceilingY = 2.0 * TILE_SIZE
        self.floorRow = Util.Max(6, map.height - 6)
        self.waterRow = Util.Max(self.floorRow + 1, map.height - 5)
        self.floorY = self.floorRow * TILE_SIZE
        self.waterLineY = self.waterRow * TILE_SIZE

        local midX = Util.FastFloor(map.width / 2)
        local foundFloor, foundWater = false, false
        for y = 2, map.height - 2 do
            local t = map:GetBase(midX, y)
            if (not foundFloor) and (t == Tile.SOLID or t == Tile.GRASS) then
                self.floorRow = y; self.floorY = y * TILE_SIZE; foundFloor = true
            end
            if (not foundWater) and M.IsTileWaterBase(t) then
                self.waterRow = y; self.waterLineY = y * TILE_SIZE; foundWater = true
            end
        end

        self.phase = BPhase.IDLE
        self.currentMove = BM.SHOCKWAVE
        self.lastMove = BM.COUNT
        self.prevMove2 = BM.COUNT
        self.comboStep = 0
        self.queuedComboMove = BM.COUNT
        self.queuedComboAimX = spawnX - 100.0
        self.queuedComboAimY = spawnY
        self.activeLockdownGrav = 1
        self.queuedLockdownGrav = 1
        self.aimMirrorFlip = false
        self.phaseTimer = 0.48
        self.moveFired = false
        self.tailPhase = 0

        self.trans = {}
        for r = 0, PA.COUNT - 1 do
            self.trans[r] = {}
            for c = 0, PA.COUNT - 1 do self.trans[r][c] = 0 end
        end
        self.recentActs = {}
        for i = 0, 9 do self.recentActs[i] = PA.STOP end
        self.recentHead = 0
        self.sampleDiv = 0
        self.prevAct = PA.STOP
        self.predNextAct = PA.STOP
        self.predNextProb = 0.125

        self.prevDistToPlayer = 150.0
        self.intent = Intent.APPROACH
        self.intentScores = { [0] = 0.0, [1] = 0.0, [2] = 0.0, [3] = 0.0 }
        self.predTargetX = spawnX - 100.0
        self.predTargetY = spawnY

        self.moveUsage = {}
        for m = 0, BM.COUNT - 1 do self.moveUsage[m] = 0 end
        self.totalMovesUsed = 0

        self.nnTickDiv = 0
        self.lastScoredMove = BM.COUNT
        self.convMapVer = -1
        self.dodgeCooldown = 0.0
        self.moveEvalTimer = 0.0
        self.navVelCmd = 0.0
        self.navDodgeCmd = 0.0
        self.navAggroCmd = 0.5
        self.aimLeadScale = 1.0
        self.aimOffsetY = 0.0
        self.lastRolloutScore = 0.0

        self.gruH = {}
        for i = 1, 16 do self.gruH[i] = 0.0 end
        self.convFeat = {}
        for i = 1, 8 do self.convFeat[i] = 0.0 end
        self.moveHitEma = {}
        for m = 0, BM.COUNT - 1 do self.moveHitEma[m] = 0.0 end
    end

    function Boss:TakeDamage(dmg)
        if (not self.active) or self.defeated or self.invulnTimer > 0.0 then return false end
        self.hp = self.hp - dmg
        self.hurtTimer = 0.22
        self.invulnTimer = 0.25
        if self.lastScoredMove < BM.COUNT and self.moveEvalTimer > 0.0 then
            self.moveHitEma[self.lastScoredMove] = Util.Clamp(self.moveHitEma[self.lastScoredMove] - 0.28, -1.0, 1.0)
        end
        if self.hp <= 0 then
            self.hp = 0
            self.defeated = true
            self.active = false
        end
        return true
    end

    function Boss:NotifyMoveHit(reward)
        if self.lastScoredMove < BM.COUNT and self.moveEvalTimer > 0.0 then
            self.moveHitEma[self.lastScoredMove] =
                Util.Clamp(self.moveHitEma[self.lastScoredMove] * 0.65 + (reward or 1.0) * 0.45, -1.0, 1.0)
        end
    end

    function Boss:ComputeMoveEntropy()
        if self.totalMovesUsed == 0 then return 0.0 end
        local H = 0.0
        local invN = 1.0 / self.totalMovesUsed
        for m = 0, BM.COUNT - 1 do
            if self.moveUsage[m] > 0 then
                local p = self.moveUsage[m] * invN
                H = H - p * math_log(p, 2)
            end
        end
        return H
    end

    function Boss:IntentName() return INTENT_NAMES[self.intent] or "?" end
    function Boss:MoveName() return MOVE_NAMES[self.currentMove] or "?" end

    -- 12 粗拍推演模拟器（单招与三阶段联合连招，全零分配复用缓冲）
    local _ai = {
        stepEv   = { didShiftPhase2 = false, didShiftPhase3 = false },
        phaseEv  = { didShiftPhase2 = false, didShiftPhase3 = false },
        initSnap = {
            threats = {
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false },
            },
            threatCount = 0,
        },
        simSnap  = {
            shots = {
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false, hitCd = 0.0 },
            },
            shotCount = 0,
            threats = {
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false },
                { x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, w = 0.0, h = 0.0, age = 0.0, flags = 0, active = false },
            },
            threatCount = 0,
        },
        st        = { bossWasHit = false, hitCount = 0, minShotDist = 260.0, lanePressure = 0.0, bodyHitCd = 0.0 },
        preScores = {},
        topCands  = { 0, 0, 0, 0 },
        fUps      = { 0, 0 },
        arena = { map = nil, ver = -1, w = 0, h = 0, hasP2 = false, flags = {}, p0 = {}, p1 = {}, p2 = {} },
    }

    local function EnsureArenaCache(map)
        local ac = _ai.arena
        local ver = map.visualVersion or 0
        if ac.map == map and ac.ver == ver then return ac end
        local w, h = map.width, map.height
        ac.map = map; ac.ver = ver; ac.w = w; ac.h = h
        local flg, ap0, ap1, ap2 = ac.flags, ac.p0, ac.p1, ac.p2
        local base = map.baseTiles
        local hasP2 = false
        for ty = 0, h - 1 do
            local rowOff = ty * w + 1
            for tx = 0, w - 1 do
                local idx = rowOff + tx
                local f = 0
                local sol0 = map:IsSolidFor(tx, ty, 0, 1)
                if sol0 then f = f | 1 end
                if map:IsSolidFor(tx, ty, Abil.kSwim, 1) then f = f | 2 end
                local ow = map:IsOneWay(tx, ty)
                if ow then f = f | 4 end
                if map:IsWater(tx, ty, 0) then f = f | 8 end
                local watS = map:IsWater(tx, ty, Abil.kSwim)
                if watS then f = f | 16 end
                flg[idx] = f

                local b = base[idx] or 0
                ap0[idx] = ow and 1 or (sol0 and 2 or 0)
                if b == 7 then ap1[idx] = 3
                elseif b == 8 then ap1[idx] = 1
                elseif watS then ap1[idx] = 2
                else ap1[idx] = 0 end
                if b == 13 then ap2[idx] = 2; hasP2 = true
                elseif b == 14 then ap2[idx] = -2; hasP2 = true
                else ap2[idx] = 0 end
            end
        end
        ac.hasP2 = hasP2
        return ac
    end

    local function CopySnap(dst, src)
        dst.bx = src.bx; dst.by = src.by; dst.bvx = src.bvx; dst.bvy = src.bvy
        dst.bw = src.bw; dst.bh = src.bh; dst.bFacing = src.bFacing
        dst.ox = src.ox; dst.oy = src.oy; dst.ovx = src.ovx; dst.ovy = src.ovy
        dst.ow = src.ow; dst.oh = src.oh
        dst.oGrav = src.oGrav; dst.oInWater = src.oInWater; dst.oOnGround = src.oOnGround
        dst.oAbil = src.oAbil; dst.oJumpSpd = src.oJumpSpd; dst.oMoveSpd = src.oMoveSpd
        dst.shotCount = 0
        local dShots = dst.shots
        for i = 1, 6 do dShots[i].active = false end
        local tc = src.threatCount
        dst.threatCount = tc
        local dThreats, sThreats = dst.threats, src.threats
        for i = 1, tc do
            local st, dt = sThreats[i], dThreats[i]
            dt.x = st.x; dt.y = st.y; dt.vx = st.vx; dt.vy = st.vy
            dt.w = st.w; dt.h = st.h; dt.age = st.age; dt.flags = st.flags; dt.active = true
        end
        return dst
    end

    local function FillInitialSimSnap(snap, boss, target, role, entities)
        snap.bx = boss.x; snap.by = boss.y; snap.bvx = boss.vx; snap.bvy = boss.vy
        snap.bw = boss.w; snap.bh = boss.h
        snap.bFacing = ((target.x + target.w * 0.5) < (boss.x + boss.w * 0.5)) and -1 or 1
        snap.ox = target.x; snap.oy = target.y; snap.ovx = target.vx; snap.ovy = target.vy
        snap.ow = target.w; snap.oh = target.h
        snap.oGrav = target.gravDir; snap.oInWater = target.inWater; snap.oOnGround = target.onGround
        snap.oAbil = role.abil; snap.oJumpSpd = role.jumpSpeed; snap.oMoveSpd = role.runSpeed
        local tc = 0
        local threats = snap.threats
        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        for i = 1, entities.activeCount do
            if tc >= 2 then break end
            local id = entities.denseList[i]
            if entities.active[id] and entities.kind[id] == EntKind.PLAYER_SHOT and (entities.flags[id] & EFlag.SQUASHED) == 0 then
                local ddx = (entities.posX[id] + entities.w[id] * 0.5) - bCx
                local ddy = (entities.posY[id] + entities.h[id] * 0.5) - bCy
                if math_abs(ddx) < 180.0 and math_abs(ddy) < 96.0 then
                    tc = tc + 1
                    local th = threats[tc]
                    th.x = entities.posX[id]; th.y = entities.posY[id]
                    th.vx = entities.velX[id]; th.vy = entities.velY[id]
                    th.w = entities.w[id]; th.h = entities.h[id]
                    th.age = entities.timer[id]; th.flags = entities.flags[id]; th.active = true
                end
            end
        end
        snap.threatCount = tc
        return snap
    end

    local function AddSimShot(s, x, y, w, h, vx, vy, flg)
        local shots = s.shots
        local sh = nil
        if s.shotCount < 6 then
            s.shotCount = s.shotCount + 1
            sh = shots[s.shotCount]
        else
            for i = 1, 6 do
                if not shots[i].active then
                    sh = shots[i]
                    break
                end
            end
        end
        if sh then
            sh.x = x; sh.y = y; sh.vx = vx; sh.vy = vy
            sh.w = w; sh.h = h; sh.age = 0.0; sh.flags = flg
            sh.active = true; sh.hitCd = 0.0
        end
    end

    local function SpawnSimShots(s, boss, move, aimX, aimY, lockGrav, forceWaterSummon)
        local bCx, bCy = s.bx + s.bw * 0.5, s.by + s.bh * 0.5
        local oCx = s.ox + s.ow * 0.5
        local arenaMinX = boss.arenaLeftX + 16.0
        local arenaMaxX = boss.arenaRightX + boss.w - 16.0

        if move == BM.SHOCKWAVE then
            AddSimShot(s, bCx - 16.0, boss.floorY - 12.0, 12.0, 12.0, -162.0, 0.0, EFlag.BOSS_WAVE)
            AddSimShot(s, bCx + 4.0,  boss.floorY - 12.0, 12.0, 12.0,  162.0, 0.0, EFlag.BOSS_WAVE)
        elseif move == BM.ANTI_AIR_ARC then
            local tx, ty = aimX - bCx, aimY - (bCy - 6.0)
            local len = math_sqrt(tx * tx + ty * ty)
            if len < 1.0 then len = 1.0 end
            local ux, uy = tx / len, ty / len
            local spd = (boss.arenaPhase >= 3) and 182.0 or 166.0
            local flg = (s.oInWater or aimY >= boss.waterLineY - 4.0) and EFlag.BOSS_DEPTH or 0
            AddSimShot(s, bCx - 5.0, bCy - 10.0, 10.0, 10.0, ux * spd, uy * spd, flg)
            if boss.arenaPhase >= 2 then
                AddSimShot(s, bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg - uy * kSin16Deg) * spd, (ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
                AddSimShot(s, bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg + uy * kSin16Deg) * spd, (-ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
            end
        elseif move == BM.DEPTH_CHARGE then
            local targetX = Util.Clamp(aimX, arenaMinX + 20.0, arenaMaxX - 20.0)
            local spawnY = boss.waterLineY + 4.0
            local vxHome = Util.Clamp((oCx - targetX) * 0.65, -42.0, 42.0)
            AddSimShot(s, Util.Clamp(targetX - 24.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome - 24.0, 16.0, EFlag.BOSS_DEPTH)
            AddSimShot(s, Util.Clamp(targetX + 16.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome + 24.0, 16.0, EFlag.BOSS_DEPTH)
            local sweepX  = (oCx > (arenaMinX + arenaMaxX) * 0.5) and (arenaMinX + 8.0) or (arenaMaxX - 18.0)
            local sweepVx = (oCx > (arenaMinX + arenaMaxX) * 0.5) and 118.0 or -118.0
            AddSimShot(s, sweepX, boss.waterLineY + 26.0, 12.0, 10.0, sweepVx, -12.0, EFlag.BOSS_DEPTH)
        elseif move == BM.CEILING_BEAM then
            local leadSpan = (boss.arenaPhase >= 2) and 32.0 or 24.0
            local lead = (s.ovx >= 0.0) and leadSpan or -leadSpan
            AddSimShot(s, Util.Clamp(aimX - 5.0, arenaMinX, arenaMaxX - 12.0), boss.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
            AddSimShot(s, Util.Clamp(aimX + lead - 5.0, arenaMinX, arenaMaxX - 12.0), boss.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
            if boss.arenaPhase >= 3 then
                AddSimShot(s, Util.Clamp(aimX - lead - 5.0, arenaMinX, arenaMaxX - 12.0), boss.ceilingY + 2.0, 10.0, 12.0, 0.0, 192.0, EFlag.BOSS_BEAM)
            end
        elseif move == BM.DASH_CHARGE then
            s.bvx = s.bFacing * ((boss.arenaPhase >= 3) and 204.0 or 184.0)
        elseif move == BM.METEOR_LEAP then
            s.bvx = Util.Clamp((aimX - bCx) * 1.45, -180.0, 180.0)
            s.bvy = -345.0
        elseif move == BM.SUMMON_MINIONS then
            if s.oInWater or forceWaterSummon then
                local sx = Util.Clamp(aimX + ((oCx > bCx) and -42.0 or 42.0), arenaMinX + 16.0, arenaMaxX - 24.0)
                AddSimShot(s, sx, boss.waterLineY + 18.0, 14.0, 12.0, (oCx >= sx) and 54.0 or -54.0, 0.0, EFlag.BOSS_DEPTH)
            else
                local sx = Util.Clamp(bCx + s.bFacing * 28.0, boss.arenaLeftX + 56.0, boss.arenaRightX - 56.0)
                AddSimShot(s, sx, boss.floorY - 14.0, 14.0, 14.0, s.bFacing * 58.0, 0.0, EFlag.BOSS_WAVE)
            end
        elseif move == BM.ARENA_LOCKDOWN then
            local flankDir = (oCx >= bCx) and 1.0 or -1.0
            local bx = Util.Clamp(aimX + flankDir * 22.0 - 7.0, arenaMinX + 24.0, arenaMaxX - 32.0)
            local effG = (lockGrav ~= 0) and lockGrav or s.oGrav
            if s.oInWater then
                AddSimShot(s, bx, boss.waterLineY + 2.0, 14.0, 58.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
            elseif effG < 0 then
                AddSimShot(s, bx, boss.ceilingY, 14.0, 68.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
            else
                AddSimShot(s, bx, boss.floorY - 64.0, 14.0, 64.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
            end
        end
    end

    local function StepSimOpponent(s, boss, map, dt, evasive, moveFired, activeTeleMove)
        if evasive then
            local oCx, oCy = s.ox + s.ow * 0.5, s.oy + s.oh * 0.5
            local bestD = 999.0
            local threatX, threatY = s.bx + s.bw * 0.5, s.by + s.bh * 0.5
            local shots = s.shots
            for i = 1, s.shotCount do
                local sh = shots[i]
                if sh.active then
                    local sx, sy = sh.x + sh.w * 0.5, sh.y + sh.h * 0.5
                    local d = math_abs(sx - oCx) + math_abs(sy - oCy)
                    if d < bestD then bestD = d; threatX = sx; threatY = sy end
                end
            end
            if (not s.oInWater) and (s.oAbil & Abil.kFlipGrav) ~= 0 then
                local groundTele = (activeTeleMove == BM.SHOCKWAVE or activeTeleMove == BM.DASH_CHARGE or activeTeleMove == BM.METEOR_LEAP)
                local ceilTele = (activeTeleMove == BM.CEILING_BEAM)
                if s.oGrav > 0 and s.oOnGround and groundTele then
                    s.oGrav = -1; s.ovy = -110.0; s.oOnGround = false
                elseif s.oGrav < 0 and (ceilTele or (moveFired and bestD < 95.0 and threatY < oCy + 16.0)) then
                    s.oGrav = 1; s.ovy = 110.0; s.oOnGround = false
                end
            end
            if moveFired and (bestD < 130.0 or math_abs(s.bvx) > 120.0) then
                local awayDir = (oCx < threatX) and -1.0 or 1.0
                local evAccel = (activeTeleMove == BM.CEILING_BEAM) and 320.0 or 260.0
                local nvx = s.ovx + awayDir * evAccel * dt
                local mspd = s.oMoveSpd
                if nvx < -mspd then nvx = -mspd elseif nvx > mspd then nvx = mspd end
                s.ovx = nvx
                if s.oInWater then
                    local awayY = (oCy < threatY) and -115.0 or 115.0
                    local nvy = s.ovy + awayY * dt * 4.0
                    if nvy < -140.0 then nvy = -140.0 elseif nvy > 140.0 then nvy = 140.0 end
                    s.ovy = nvy
                elseif s.oOnGround and (threatY >= oCy - 20.0 or activeTeleMove == BM.SHOCKWAVE) and (s.oAbil & Abil.kFlipGrav) == 0 then
                    s.ovy = -s.oGrav * s.oJumpSpd * 0.85
                    s.oOnGround = false
                end
            end
        else
            if (not s.oInWater) and (s.oAbil & Abil.kFlipGrav) ~= 0 and boss.predNextAct == PA.FLIP and boss.predNextProb > 0.25 then
                s.oGrav = -s.oGrav; s.ovy = s.oGrav * 110.0; s.oOnGround = false
            elseif (not s.oInWater) and s.oOnGround and boss.predNextAct == PA.JUMP and boss.predNextProb > 0.28 then
                s.ovy = -s.oGrav * s.oJumpSpd * 0.80; s.oOnGround = false
            end
        end

        local ac = _ai.arena
        local mw, mh, aFlags = ac.w, ac.h, ac.flags
        local isSwimmer = (s.oAbil & Abil.kSwim) ~= 0
        local sBit = isSwimmer and 2 or 1
        local wBit = isSwimmer and 16 or 8

        local cTx = math_floor((s.ox + s.ow * 0.5) * INV_TILE)
        local cTy = math_floor((s.oy + s.oh * 0.5) * INV_TILE)
        s.oInWater = (cTx >= 0 and cTx < mw and cTy >= 0 and cTy < mh) and ((aFlags[cTy * mw + cTx + 1] & wBit) ~= 0)

        if s.oInWater then
            s.ovy = (s.ovy + PhysConst.GRAV_FALL * 0.35 * dt) * 0.72
            s.ovx = s.ovx * 0.90
        else
            local nvy = s.ovy + s.oGrav * PhysConst.GRAV_FALL * dt
            local mf = PhysConst.MAX_FALL_SPEED
            if nvy < -mf then nvy = -mf elseif nvy > mf then nvy = mf end
            s.ovy = nvy
        end

        local minOx, maxOx = boss.arenaLeftX + 4.0, boss.arenaRightX + boss.w - s.ow - 4.0
        local nx = s.ox + s.ovx * dt
        if nx < minOx then nx = minOx elseif nx > maxOx then nx = maxOx end
        local txH = math_floor(((s.ovx >= 0.0) and (nx + s.ow - 0.5) or (nx + 0.5)) * INV_TILE)
        local tyM = math_floor((s.oy + s.oh * 0.5) * INV_TILE)
        local solidH
        if txH < 0 or txH >= mw then solidH = true
        elseif tyM < 0 or tyM >= mh then solidH = false
        else solidH = ((aFlags[tyM * mw + txH + 1] & sBit) ~= 0) end
        if not solidH then s.ox = nx else s.ovx = 0.0 end

        local prevTop, prevBottom = s.oy, s.oy + s.oh
        local minOy, maxOy = boss.ceilingY, boss.waterLineY + 62.0
        local ny = s.oy + s.ovy * dt
        if ny < minOy then ny = minOy elseif ny > maxOy then ny = maxOy end
        s.oOnGround = false
        local txC = math_floor((s.ox + s.ow * 0.5) * INV_TILE)
        local txIn = (txC >= 0 and txC < mw)
        if s.ovy > 0.0 then
            local ty0 = math_floor((prevBottom - 0.5) * INV_TILE)
            local ty1 = math_floor((ny + s.oh - 0.5) * INV_TILE)
            for ty = ty0, ty1 do
                local hit = false
                if not txIn then
                    hit = true
                elseif ty >= 0 and ty < mh then
                    local f = aFlags[ty * mw + txC + 1]
                    hit = ((f & sBit) ~= 0) or (s.oGrav > 0 and (f & 4) ~= 0 and prevBottom <= ty * TILE_SIZE + 4.0)
                end
                if hit then
                    ny = ty * TILE_SIZE - s.oh; s.ovy = 0.0
                    if s.oGrav > 0 then s.oOnGround = true end
                    break
                end
            end
        elseif s.ovy < 0.0 then
            local ty0 = math_floor((prevTop + 0.5) * INV_TILE)
            local ty1 = math_floor((ny + 0.5) * INV_TILE)
            for ty = ty0, ty1, -1 do
                local hit = (not txIn) or (ty >= 0 and ty < mh and (aFlags[ty * mw + txC + 1] & sBit) ~= 0)
                if hit then
                    ny = (ty + 1) * TILE_SIZE; s.ovy = 0.0
                    if s.oGrav < 0 then s.oOnGround = true end
                    break
                end
            end
        end
        s.oy = ny
    end

    local function StepSimProj(s, map, dt, checkBody, st)
        local ac = _ai.arena
        local mw, mh, aFlags = ac.w, ac.h, ac.flags
        local bx, by, bw, bh = s.bx, s.by, s.bw, s.bh
        local ox, oy, ow, oh = s.ox, s.oy, s.ow, s.oh
        local ox2, oy2 = ox + ow, oy + oh
        local threats = s.threats
        for i = 1, s.threatCount do
            local th = threats[i]
            if th.active then
                th.age = th.age + dt
                local thx, thy = th.x + th.vx * dt, th.y + th.vy * dt
                th.x = thx; th.y = thy
                local ttx = math_floor((thx + th.w * 0.5) * INV_TILE)
                local tty = math_floor((thy + th.h * 0.5) * INV_TILE)
                if ttx < 0 or ttx >= mw or tty < 0 or tty >= mh or (aFlags[tty * mw + ttx + 1] & 2) ~= 0 then
                    th.active = false
                elseif bx < thx + th.w and bx + bw > thx and by < thy + th.h and by + bh > thy then
                    st.bossWasHit = true; th.active = false
                end
            end
        end
        if st.bodyHitCd > 0.0 then
            local ncd = st.bodyHitCd - dt
            st.bodyHitCd = (ncd > 0.0) and ncd or 0.0
        end
        if checkBody then
            local dx = (bx + bw < ox) and (ox - (bx + bw)) or ((ox2 < bx) and (bx - ox2) or 0.0)
            local dy = (by + bh < oy) and (oy - (by + bh)) or ((oy2 < by) and (by - oy2) or 0.0)
            local thresh = (st.minShotDist > 1.0) and st.minShotDist or 1.0
            if dx <= thresh and dy <= thresh then
                local dBody = (dx == 0.0) and dy or ((dy == 0.0) and dx or math_sqrt(dx * dx + dy * dy))
                if dBody < st.minShotDist then st.minShotDist = dBody end
                if dBody <= 1.0 and st.bodyHitCd <= 0.0 then
                    st.hitCount = st.hitCount + 1
                    st.bodyHitCd = PhysConst.INVULN_TIME
                end
            end
        end
        local shots = s.shots
        for i = 1, s.shotCount do
            local sh = shots[i]
            if sh.active then
                sh.age = sh.age + dt
                if sh.hitCd > 0.0 then
                    local ncd = sh.hitCd - dt
                    sh.hitCd = (ncd > 0.0) and ncd or 0.0
                end
                local flg = sh.flags
                if (flg & EFlag.BOSS_BARRIER) ~= 0 then
                    local sx, sy = sh.x, sh.y
                    local dx = (sx + sh.w < ox) and (ox - (sx + sh.w)) or ((ox2 < sx) and (sx - ox2) or 0.0)
                    local dy = (sy + sh.h < oy) and (oy - (sy + sh.h)) or ((oy2 < sy) and (sy - oy2) or 0.0)
                    local thresh = (st.minShotDist > 38.0) and st.minShotDist or 38.0
                    if dx < thresh and dy < thresh then
                        local dBar = (dx == 0.0) and dy or ((dy == 0.0) and dx or math_sqrt(dx * dx + dy * dy))
                        if dBar < 38.0 then st.lanePressure = st.lanePressure + 0.16 end
                        if sh.age >= 0.55 then
                            if dBar < st.minShotDist then st.minShotDist = dBar end
                            if dBar <= 1.0 and sh.hitCd <= 0.0 then
                                st.hitCount = st.hitCount + 1
                                sh.hitCd = PhysConst.INVULN_TIME
                            end
                        end
                    end
                else
                    if (flg & EFlag.BOSS_DEPTH) ~= 0 and sh.vy < 78.0 then
                        local nvy = sh.vy + 95.0 * dt
                        sh.vy = (nvy < 78.0) and nvy or 78.0
                    end
                    local sx, sy = sh.x + sh.vx * dt, sh.y + sh.vy * dt
                    sh.x = sx; sh.y = sy
                    local stx = math_floor((sx + sh.w * 0.5) * INV_TILE)
                    local sty = math_floor((sy + sh.h * 0.5) * INV_TILE)
                    local hitWall
                    if stx < 0 or stx >= mw or sty < 0 or sty >= mh then hitWall = true
                    elseif (flg & EFlag.BOSS_WAVE) ~= 0 then hitWall = (stx <= 0 or stx >= mw - 1)
                    elseif (flg & EFlag.BOSS_DEPTH) ~= 0 then hitWall = (stx <= 0 or stx >= mw - 1 or sty >= mh - 1)
                    else hitWall = ((aFlags[sty * mw + stx + 1] & 2) ~= 0) end
                    if hitWall then
                        sh.active = false
                    else
                        local dx = (sx + sh.w < ox) and (ox - (sx + sh.w)) or ((ox2 < sx) and (sx - ox2) or 0.0)
                        local dy = (sy + sh.h < oy) and (oy - (sy + sh.h)) or ((oy2 < sy) and (sy - oy2) or 0.0)
                        local thresh = (st.minShotDist > 44.0) and st.minShotDist or 44.0
                        if dx < thresh and dy < thresh then
                            local d = (dx == 0.0) and dy or ((dy == 0.0) and dx or math_sqrt(dx * dx + dy * dy))
                            if d < st.minShotDist then st.minShotDist = d end
                            if d < 44.0 then st.lanePressure = st.lanePressure + 0.08 end
                            if d <= 1.0 then st.hitCount = st.hitCount + 1; sh.active = false end
                        end
                    end
                end
            end
        end
    end

    local function RunRollout12(initSnap, boss, map, candMove, aimX, aimY, lockGrav, teleSec, evasive, forceWaterSummon)
        EnsureArenaCache(map)
        local s = CopySnap(_ai.simSnap, initSnap)
        local teleBeatDt = teleSec * 0.25; if teleBeatDt < 0.04 then teleBeatDt = 0.04 end
        local execBeatDt = 5.0 * FIXED_DT
        local fired = false
        local st = _ai.st
        st.bossWasHit = false; st.hitCount = 0; st.minShotDist = 260.0; st.lanePressure = 0.0; st.bodyHitCd = 0.0
        local minBX, maxBX = boss.arenaLeftX + 48.0, boss.arenaRightX - 48.0
        local maxFall = PhysConst.MAX_FALL_SPEED

        for beat = 0, 11 do
            local dt = (beat < 4) and teleBeatDt or execBeatDt
            if beat == 4 and not fired then
                fired = true
                SpawnSimShots(s, boss, candMove, aimX, aimY, lockGrav, forceWaterSummon)
            end
            if not fired then s.bvx = s.bvx * 0.72
            elseif candMove == BM.DASH_CHARGE and beat >= 10 then s.bvx = s.bvx * 0.45 end
            local nbvy = s.bvy + PhysConst.GRAV_FALL * dt
            s.bvy = (nbvy < maxFall) and nbvy or maxFall
            local nbx = s.bx + s.bvx * dt
            if nbx < minBX then nbx = minBX elseif nbx > maxBX then nbx = maxBX end
            s.bx = nbx
            s.by = s.by + s.bvy * dt
            if s.by + s.bh > boss.floorY then s.by = boss.floorY - s.bh; s.bvy = 0.0 end
            StepSimOpponent(s, boss, map, dt, evasive, fired, candMove)
            StepSimProj(s, map, dt, fired and (candMove == BM.DASH_CHARGE or candMove == BM.METEOR_LEAP), st)
        end

        local hitVal
        if st.hitCount > 0 then
            local extra = (st.hitCount - 1) * 0.3
            hitVal = 3.2 + ((extra < 0.6) and extra or 0.6)
        else
            hitVal = 1.75 / (1.0 + st.minShotDist / 28.0)
        end
        local zoneVal = (st.lanePressure < 1.5) and st.lanePressure or 1.5
        if candMove == BM.SUMMON_MINIONS then zoneVal = zoneVal + 0.70 end
        local risk = st.bossWasHit and 2.1 or 0.0
        if math_abs((s.ox + s.ow * 0.5) - (s.bx + s.bw * 0.5)) < 26.0 and s.oy + s.oh <= s.by + 8.0 and s.ovy >= 0.0 then
            risk = risk + 1.35
        end
        if candMove == BM.DEPTH_CHARGE and (not s.oInWater) and (s.oy + s.oh) < boss.waterLineY - 12.0 then
            hitVal = hitVal * 0.15; zoneVal = zoneVal * 0.20
        end
        return NET.wSoftHit * hitVal + NET.wLaneZone * zoneVal - NET.wBossRisk * risk
    end

    local function EvalCandidate12Snap(snap, boss, target, role, map, candMove, aimX, aimY, lockGrav)
        local teleSec = (boss.arenaPhase >= 3) and (W_TUNED.telegraphSec * 0.80) or W_TUNED.telegraphSec
        local drySwim = (not target.inWater) and ((role.abil & Abil.kSwim) ~= 0)
        local sHab = RunRollout12(snap, boss, map, candMove, aimX, aimY, lockGrav, teleSec, false, false)
        local sEva = RunRollout12(snap, boss, map, candMove, aimX, aimY, lockGrav, teleSec, true, drySwim)
        return 0.55 * sHab + 0.45 * sEva
    end

    local function RunJointCombo12(initSnap, boss, map, move1, aim1X, aim1Y, lg1, move2, tele1Sec, evasive, forceWaterSummon)
        EnsureArenaCache(map)
        local s = CopySnap(_ai.simSnap, initSnap)
        local tele1Dt = tele1Sec / 3.0; if tele1Dt < 0.05 then tele1Dt = 0.05 end
        local midDt = 5.0 * FIXED_DT
        local fired1, fired2 = false, false
        local st = _ai.st
        st.bossWasHit = false; st.hitCount = 0; st.minShotDist = 260.0; st.lanePressure = 0.0; st.bodyHitCd = 0.0
        local minBX, maxBX = boss.arenaLeftX + 48.0, boss.arenaRightX - 48.0
        local maxFall = PhysConst.MAX_FALL_SPEED
        local outAim2X, outAim2Y, outLG2 = aim1X, aim1Y, s.oGrav

        for beat = 0, 11 do
            local dt = (beat < 3) and tele1Dt or midDt
            local curTele = (not fired1) and move1 or move2
            if beat == 3 and not fired1 then
                fired1 = true
                SpawnSimShots(s, boss, move1, aim1X, aim1Y, lg1, forceWaterSummon)
            elseif beat == 7 and not fired2 then
                fired2 = true
                s.bFacing = ((s.ox + s.ow * 0.5) < (s.bx + s.bw * 0.5)) and -1 or 1
                local a2x = s.ox + s.ow * 0.5 + s.ovx * 0.28
                local loX, hiX = boss.arenaLeftX + 18.0, boss.arenaRightX + boss.w - 18.0
                if a2x < loX then a2x = loX elseif a2x > hiX then a2x = hiX end
                local a2y = s.oy + s.oh * 0.5 + s.ovy * 0.14
                local loY, hiY = boss.ceilingY + 8.0, boss.waterLineY + 56.0
                if a2y < loY then a2y = loY elseif a2y > hiY then a2y = hiY end
                outAim2X = a2x; outAim2Y = a2y; outLG2 = s.oGrav
                SpawnSimShots(s, boss, move2, outAim2X, outAim2Y, outLG2, forceWaterSummon)
            end
            if (not fired1) or (beat >= 5 and not fired2) then
                s.bvx = s.bvx * 0.72
            elseif fired2 and move2 == BM.DASH_CHARGE and beat >= 10 then
                s.bvx = s.bvx * 0.45
            end
            local nbvy = s.bvy + PhysConst.GRAV_FALL * dt
            s.bvy = (nbvy < maxFall) and nbvy or maxFall
            local nbx = s.bx + s.bvx * dt
            if nbx < minBX then nbx = minBX elseif nbx > maxBX then nbx = maxBX end
            s.bx = nbx
            s.by = s.by + s.bvy * dt
            if s.by + s.bh > boss.floorY then s.by = boss.floorY - s.bh; s.bvy = 0.0 end
            StepSimOpponent(s, boss, map, dt, evasive, fired1, curTele)
            local bodyMove = (fired1 and (not fired2) and (move1 == BM.DASH_CHARGE or move1 == BM.METEOR_LEAP))
                          or (fired2 and (move2 == BM.DASH_CHARGE or move2 == BM.METEOR_LEAP))
            StepSimProj(s, map, dt, bodyMove, st)
        end

        local hitVal = (st.hitCount >= 2) and 4.35 or ((st.hitCount == 1) and 3.35 or (1.85 / (1.0 + st.minShotDist / 28.0)))
        local zoneVal = (st.lanePressure < 2.0) and st.lanePressure or 2.0
        if move1 == BM.SUMMON_MINIONS or move2 == BM.SUMMON_MINIONS then zoneVal = zoneVal + 0.65 end
        local risk = st.bossWasHit and 2.1 or 0.0
        if math_abs((s.ox + s.ow * 0.5) - (s.bx + s.bw * 0.5)) < 26.0 and s.oy + s.oh <= s.by + 8.0 and s.ovy >= 0.0 then
            risk = risk + 1.35
        end
        if (move1 == BM.DEPTH_CHARGE or move2 == BM.DEPTH_CHARGE) and (not s.oInWater) and (s.oy + s.oh) < boss.waterLineY - 12.0 then
            hitVal = hitVal * 0.35
        end
        return NET.wSoftHit * hitVal + NET.wLaneZone * zoneVal - NET.wBossRisk * risk, outAim2X, outAim2Y, outLG2
    end

    local function EvalCombo12Snap(snap, boss, target, role, map, m1, aim1X, aim1Y, lg1, m2)
        local teleSec = W_TUNED.telegraphSec * 0.80
        local drySwim = (not target.inWater) and ((role.abil & Abil.kSwim) ~= 0)
        local sHab = RunJointCombo12(snap, boss, map, m1, aim1X, aim1Y, lg1, m2, teleSec, false, false)
        local sEva, a2X, a2Y, lg2 = RunJointCombo12(snap, boss, map, m1, aim1X, aim1Y, lg1, m2, teleSec, true, drySwim)
        return 0.50 * sHab + 0.50 * sEva, a2X, a2Y, lg2
    end

    -- 9x7x4 深度可分离卷积 + 16 维 Micro-GRU + 32->24 MLP（复用缓冲区避免 GC）
    local _p0, _p1, _p2, _p3 = {}, {}, {}, {}
    local _patches = { _p0, _p1, _p2, _p3 }
    local _dw1, _dw2, _dw3, _dw4 = {}, {}, {}, {}
    local _dw = { _dw1, _dw2, _dw3, _dw4 }
    local _nnX, _nnCat, _nnNewH, _nnMlpIn, _nnHid, _nnActOut, _nnMovePrior = {}, {}, {}, {}, {}, {}, {}
    local _mkWin = { [0] = 0, [1] = 0, [2] = 0, [3] = 0, [4] = 0, [5] = 0, [6] = 0, [7] = 0 }
    local _inFeat = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 }
    -- 启动时预编译稀疏非零权重索引表（GRU 92.7% 为 0、pwW 62.5% 为 0），数学等价零精度损失
    local _sp = { gruWz = {}, gruWr = {}, gruWgX = {}, gruWgH = {}, pw = {}, mlp = {} }
    do
        local function packSparse(mat, rows, c0, c1, scale)
            local out = {}
            for r = 1, rows do
                local src = mat[r]
                local dst = {}
                local n = 0
                for j = c0, c1 do
                    local v = src[j]
                    if v ~= 0 then
                        n = n + 1; dst[n] = j - c0 + 1
                        n = n + 1; dst[n] = scale and (v * scale) or v
                    end
                end
                out[r] = dst
            end
            return out
        end
        _sp.gruWz  = packSparse(NET.gruWz, 16, 1, 48, nil)
        _sp.gruWr  = packSparse(NET.gruWr, 16, 1, 48, nil)
        _sp.gruWgX = packSparse(NET.gruWg, 16, 1, 32, nil)
        _sp.gruWgH = packSparse(NET.gruWg, 16, 33, 48, nil)
        _sp.pw     = packSparse(NET.pwW,    8, 1,  4, NET.sPw)
        _sp.mlp    = packSparse(NET.mlpW,  24, 1, 32, nil)
    end

    local function ComputeLocalConv(boss, target, map, entities)
        local ac = EnsureArenaCache(map)
        local mapW, mapH = ac.w, ac.h
        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        local tCx, tCy = target.x + target.w * 0.5, target.y + target.h * 0.5
        local cTx = math_floor(((bCx + tCx) * 0.5) * INV_TILE)
        local cTy = math_floor(((bCy + tCy) * 0.5) * INV_TILE)
        if mapW >= 9 then
            if cTx < 4 then cTx = 4 elseif cTx > mapW - 5 then cTx = mapW - 5 end
        end
        if mapH >= 7 then
            if cTy < 3 then cTy = 3 elseif cTy > mapH - 4 then cTy = mapH - 4 end
        end
        local x0, y0 = cTx - 4, cTy - 3

        local p0, p1, p2, p3 = _p0, _p1, _p2, _p3
        local ap0, ap1, ap2 = ac.p0, ac.p1, ac.p2
        local p2NonZero = ac.hasP2
        for gy = 0, 6 do
            local ty = y0 + gy
            local rowOff = gy * 9
            if ty < 0 or ty >= mapH then
                for gx = 0, 8 do
                    local idx = rowOff + gx + 1
                    p0[idx] = 2; p1[idx] = 0; p2[idx] = 0; p3[idx] = 0
                end
            else
                local mRow = ty * mapW + 1
                for gx = 0, 8 do
                    local tx = x0 + gx
                    local idx = rowOff + gx + 1
                    p3[idx] = 0
                    if tx < 0 or tx >= mapW then
                        p0[idx] = 2; p1[idx] = 0; p2[idx] = 0
                    else
                        local midx = mRow + tx
                        p0[idx] = ap0[midx]
                        p1[idx] = ap1[midx]
                        p2[idx] = ap2[midx]
                    end
                end
            end
        end

        local tgx = math_floor(tCx * INV_TILE) - x0
        local tgy = math_floor(tCy * INV_TILE) - y0
        if tgx >= 0 and tgx < 9 and tgy >= 0 and tgy < 7 then p3[tgy * 9 + tgx + 1] = 3 end
        local bgx = math_floor(bCx * INV_TILE) - x0
        local bgy = math_floor(bCy * INV_TILE) - y0
        if bgx >= 0 and bgx < 9 and bgy >= 0 and bgy < 7 then p3[bgy * 9 + bgx + 1] = -3 end

        local threatDx, threatDy, threatLow, hasThreat = 0.0, 0.0, false, false
        local bestThreatDist = 9999.0

        local eActive, eFlags, eKind = entities.active, entities.flags, entities.kind
        local ePosX, ePosY, eVelX, eW, eH = entities.posX, entities.posY, entities.velX, entities.w, entities.h
        local eDense = entities.denseList
        for i = 1, entities.activeCount do
            local id = eDense[i]
            if eActive[id] and (eFlags[id] & EFlag.SQUASHED) == 0 then
                local ex = ePosX[id] + eW[id] * 0.5
                local ey = ePosY[id] + eH[id] * 0.5
                local egx = math_floor(ex * INV_TILE) - x0
                local egy = math_floor(ey * INV_TILE) - y0
                local ek = eKind[id]
                local isThreat = (ek == EntKind.PLAYER_SHOT)

                if ek == EntKind.BOSS_SHOT and (eFlags[id] & EFlag.BOSS_BARRIER) ~= 0 then
                    if egx >= 0 and egx < 9 then
                        local ysRaw = math_floor(ePosY[id] * INV_TILE) - y0
                        local yeRaw = math_floor((ePosY[id] + eH[id]) * INV_TILE) - y0
                        if yeRaw >= 0 and ysRaw <= 6 then
                            local ys = (ysRaw > 0) and ysRaw or 0
                            local ye = (yeRaw < 6) and yeRaw or 6
                            for gy = ys, ye do p2[gy * 9 + egx + 1] = 3 end
                            p2NonZero = true
                        end
                    end
                end
                if egx >= 0 and egx < 9 and egy >= 0 and egy < 7 then
                    local idx = egy * 9 + egx + 1
                    local nv = p3[idx] + (isThreat and 2 or -1)
                    if nv < -4 then nv = -4 elseif nv > 4 then nv = 4 end
                    p3[idx] = nv
                end
                if isThreat then
                    local ddx, ddy = ex - bCx, ey - bCy
                    local adx, ady = math_abs(ddx), math_abs(ddy)
                    if adx < 155.0 and ady < 68.0 and (ddx * eVelX[id] < 24.0) then
                        local d = adx + ady * 0.7
                        if d < bestThreatDist then
                            bestThreatDist = d
                            hasThreat = true
                            threatDx, threatDy = ddx, ddy
                            threatLow = (ey >= bCy - 14.0 and ey <= boss.floorY + 8.0 and math_abs(eVelX[id]) > 25.0)
                        end
                    end
                end
            end
        end

        local patches = _patches
        local dw = _dw
        local sDw = NET.sDw
        for c = 1, 4 do
            local dc = dw[c]
            local kb = NET.dwB[c]
            if c == 3 and (not p2NonZero) and kb <= 0 then
                for k = 1, 35 do dc[k] = 0.0 end
            else
                local kw, pc = NET.dwW[c], patches[c]
                local k1, k2, k3, k4, k5, k6, k7, k8, k9 = kw[1], kw[2], kw[3], kw[4], kw[5], kw[6], kw[7], kw[8], kw[9]
                if k4 == 0 and k5 == 0 and k6 == 0 then
                    for y = 0, 4 do
                        local r0, r2, dyOff = y * 9, (y + 2) * 9, y * 7
                        for x = 0, 6 do
                            local acc = kb + pc[r0 + x + 1] * k1 + pc[r0 + x + 2] * k2 + pc[r0 + x + 3] * k3
                                           + pc[r2 + x + 1] * k7 + pc[r2 + x + 2] * k8 + pc[r2 + x + 3] * k9
                            local v = acc * sDw
                            dc[dyOff + x + 1] = (v > 0.0) and v or 0.0
                        end
                    end
                elseif k2 == 0 and k5 == 0 and k8 == 0 then
                    for y = 0, 4 do
                        local r0, r1, r2, dyOff = y * 9, (y + 1) * 9, (y + 2) * 9, y * 7
                        for x = 0, 6 do
                            local acc = kb + pc[r0 + x + 1] * k1 + pc[r0 + x + 3] * k3
                                           + pc[r1 + x + 1] * k4 + pc[r1 + x + 3] * k6
                                           + pc[r2 + x + 1] * k7 + pc[r2 + x + 3] * k9
                            local v = acc * sDw
                            dc[dyOff + x + 1] = (v > 0.0) and v or 0.0
                        end
                    end
                else
                    for y = 0, 4 do
                        local r0, r1, r2, dyOff = y * 9, (y + 1) * 9, (y + 2) * 9, y * 7
                        for x = 0, 6 do
                            local acc = kb
                                + pc[r0 + x + 1] * k1 + pc[r0 + x + 2] * k2 + pc[r0 + x + 3] * k3
                                + pc[r1 + x + 1] * k4 + pc[r1 + x + 2] * k5 + pc[r1 + x + 3] * k6
                                + pc[r2 + x + 1] * k7 + pc[r2 + x + 2] * k8 + pc[r2 + x + 3] * k9
                            local v = acc * sDw
                            dc[dyOff + x + 1] = (v > 0.0) and v or 0.0
                        end
                    end
                end
            end
        end

        local sPw = NET.sPw
        local spPw = _sp.pw
        for oc = 1, 8 do
            local spRow = spPw[oc]
            local spLen = #spRow
            local b = NET.pwB[oc] * sPw
            local sum = 0.0
            if spLen == 2 then
                local d1, w1 = dw[spRow[1]], spRow[2]
                if oc <= 4 then
                    for idx = 1, 35 do
                        local acc = b + d1[idx] * w1
                        if acc > 0.0 then sum = sum + acc end
                    end
                elseif oc <= 6 then
                    for y = 0, 4 do
                        local dyOff = y * 7
                        for x = 0, 2 do local acc = b + d1[dyOff + x + 1] * w1; if acc > 0.0 then sum = sum - acc end end
                        for x = 4, 6 do local acc = b + d1[dyOff + x + 1] * w1; if acc > 0.0 then sum = sum + acc end end
                    end
                else
                    for idx = 1, 14  do local acc = b + d1[idx] * w1; if acc > 0.0 then sum = sum + acc end end
                    for idx = 22, 35 do local acc = b + d1[idx] * w1; if acc > 0.0 then sum = sum - acc end end
                end
            elseif spLen == 4 then
                local d1, w1, d2, w2 = dw[spRow[1]], spRow[2], dw[spRow[3]], spRow[4]
                if oc <= 4 then
                    for idx = 1, 35 do
                        local acc = b + d1[idx] * w1 + d2[idx] * w2
                        if acc > 0.0 then sum = sum + acc end
                    end
                elseif oc <= 6 then
                    for y = 0, 4 do
                        local dyOff = y * 7
                        for x = 0, 2 do local i = dyOff + x + 1; local acc = b + d1[i] * w1 + d2[i] * w2; if acc > 0.0 then sum = sum - acc end end
                        for x = 4, 6 do local i = dyOff + x + 1; local acc = b + d1[i] * w1 + d2[i] * w2; if acc > 0.0 then sum = sum + acc end end
                    end
                else
                    for idx = 1, 14  do local acc = b + d1[idx] * w1 + d2[idx] * w2; if acc > 0.0 then sum = sum + acc end end
                    for idx = 22, 35 do local acc = b + d1[idx] * w1 + d2[idx] * w2; if acc > 0.0 then sum = sum - acc end end
                end
            else
                for y = 0, 4 do
                    local dyOff = y * 7
                    for x = 0, 6 do
                        local idx = dyOff + x + 1
                        local acc = b
                        for k = 1, spLen, 2 do acc = acc + dw[spRow[k]][idx] * spRow[k + 1] end
                        if acc > 0.0 then
                            if oc <= 4 then sum = sum + acc
                            elseif oc <= 6 then
                                if x >= 4 then sum = sum + acc elseif x <= 2 then sum = sum - acc end
                            else
                                if y <= 1 then sum = sum + acc elseif y >= 3 then sum = sum - acc end
                            end
                        end
                    end
                end
            end
            local norm = (oc <= 4) and (1.0 / 35.0) or ((oc <= 6) and (1.0 / 15.0) or (1.0 / 14.0))
            local sv = sum * norm
            if sv < -1.0 then sv = -1.0 elseif sv > 1.0 then sv = 1.0 end
            boss.convFeat[oc] = sv
        end

        return threatDx, threatDy, threatLow, hasThreat
    end

    local function RunHybridNetworkStep(boss, target, map, entities, updateMemory, computeMoveHead)
        local threatDx, threatDy, threatLow, hasThreat = ComputeLocalConv(boss, target, map, entities)

        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        local tCx, tCy = target.x + target.w * 0.5, target.y + target.h * 0.5
        local midArenaX = (boss.arenaLeftX + boss.arenaRightX + boss.w) * 0.5

        local x = _nnX
        for i = 1, 8 do x[i] = boss.convFeat[i] end
        x[9]  = Util.Clamp((tCx - bCx) / 220.0, -1.0, 1.0)
        x[10] = Util.Clamp((tCy - bCy) / 140.0, -1.0, 1.0)
        x[11] = Util.Clamp(target.vx / 200.0, -1.0, 1.0)
        x[12] = Util.Clamp(target.vy / 350.0, -1.0, 1.0)
        x[13] = Util.Clamp((bCx - midArenaX) / 180.0, -1.0, 1.0)
        x[14] = Util.Clamp(boss.hp / Util.Max(1, boss.maxHp), 0.0, 1.0)
        x[15] = (boss.arenaPhase - 1) * 0.5
        x[16] = target.inWater and 1.0 or 0.0
        x[17] = (target.gravDir < 0) and 1.0 or 0.0
        x[18] = target.hasWeapon and Util.Clamp(1.0 - target.weaponCooldown, 0.0, 1.0) or -1.0
        x[19] = hasThreat and Util.Clamp(threatDx / 150.0, -1.0, 1.0) or 0.0
        x[20] = hasThreat and (threatLow and 1.0 or -1.0) or 0.0
        for c = 0, 3 do x[21 + c] = Util.Clamp(boss.intentScores[c] * 0.35, -1.0, 1.0) end
        for m = 0, 7 do x[25 + m] = Util.Clamp(boss.moveHitEma[m], -1.0, 1.0) end

        if updateMemory then
            local cat = _nnCat
            for i = 1, 32 do cat[i] = x[i] end
            for i = 1, 16 do cat[32 + i] = boss.gruH[i] end
            local newH = _nnNewH
            local sGru = NET.sGru
            local spWz, spWr, spWgX, spWgH = _sp.gruWz, _sp.gruWr, _sp.gruWgX, _sp.gruWgH
            for i = 1, 16 do
                local az = NET.gruBz[i]
                local rz = spWz[i]
                for k = 1, #rz, 2 do az = az + rz[k + 1] * cat[rz[k]] end
                local ar = NET.gruBr[i]
                local rr = spWr[i]
                for k = 1, #rr, 2 do ar = ar + rr[k + 1] * cat[rr[k]] end
                local z = HardSigmoid(az * sGru)
                local r = HardSigmoid(ar * sGru)
                local ag = NET.gruBg[i]
                local rgx = spWgX[i]
                for k = 1, #rgx, 2 do ag = ag + rgx[k + 1] * x[rgx[k]] end
                local rgh = spWgH[i]
                for k = 1, #rgh, 2 do ag = ag + rgh[k + 1] * (r * boss.gruH[rgh[k]]) end
                newH[i] = (1.0 - z) * boss.gruH[i] + z * HardTanh(ag * sGru)
            end
            for i = 1, 16 do boss.gruH[i] = newH[i] end
        end

        local mlpIn = _nnMlpIn
        for i = 1, 16 do mlpIn[i] = boss.gruH[i]; mlpIn[16 + i] = x[8 + i] end
        local hid = _nnHid
        local sMlp = NET.sMlp
        local spMlp = _sp.mlp
        for h = 1, 24 do
            local rm = spMlp[h]
            local a = NET.mlpB[h]
            for k = 1, #rm, 2 do a = a + rm[k + 1] * mlpIn[rm[k]] end
            hid[h] = ReLU(a * sMlp)
        end

        local sPos = NET.sPos
        local p0, p1, p2 = NET.posB[1], NET.posB[2], NET.posB[3]
        local pw1, pw2, pw3 = NET.posW[1], NET.posW[2], NET.posW[3]
        for h = 1, 24 do
            local hh = hid[h]
            p0 = p0 + pw1[h] * hh; p1 = p1 + pw2[h] * hh; p2 = p2 + pw3[h] * hh
        end
        boss.navVelCmd   = HardTanh(p0 * sPos) * ((boss.arenaPhase >= 3) and 98.0 or 82.0)
        boss.navDodgeCmd = HardSigmoid(p1 * sPos)
        boss.navAggroCmd = HardSigmoid(p2 * sPos)

        local movePrior = nil
        if computeMoveHead then
            movePrior = _nnMovePrior
            local sAct = NET.sAct
            local actOut = _nnActOut
            for o = 1, 10 do
                local aw = NET.actW[o]
                local a = NET.actB[o]
                for h = 1, 24 do a = a + aw[h] * hid[h] end
                actOut[o] = a * sAct
            end
            for m = 0, 7 do movePrior[m] = actOut[m + 1] end
            boss.aimLeadScale = Util.Clamp(1.0 + HardTanh(actOut[9]) * 0.45, 0.55, 1.45)
            boss.aimOffsetY   = HardTanh(actOut[10]) * 18.0
        end

        return movePrior, threatDx, threatDy, threatLow, hasThreat
    end

    local function GetComboFollowUps(move1, inWater, flipRole, activeMinions)
        if inWater then
            local a = (move1 == BM.DEPTH_CHARGE) and BM.ARENA_LOCKDOWN or BM.DEPTH_CHARGE
            local b = (move1 == BM.ANTI_AIR_ARC) and BM.SUMMON_MINIONS or BM.ANTI_AIR_ARC
            if b == BM.SUMMON_MINIONS and activeMinions >= 3 then b = BM.ARENA_LOCKDOWN end
            return a, b
        end
        if flipRole then
            if move1 == BM.CEILING_BEAM   then return BM.ANTI_AIR_ARC, BM.DASH_CHARGE end
            if move1 == BM.SHOCKWAVE      then return BM.ANTI_AIR_ARC, BM.CEILING_BEAM end
            if move1 == BM.ARENA_LOCKDOWN then return BM.ANTI_AIR_ARC, BM.SHOCKWAVE end
            if move1 == BM.ANTI_AIR_ARC   then return BM.CEILING_BEAM, BM.ARENA_LOCKDOWN end
            if move1 == BM.METEOR_LEAP    then return BM.ANTI_AIR_ARC, BM.ARENA_LOCKDOWN end
            return BM.ANTI_AIR_ARC, BM.CEILING_BEAM
        end
        if move1 == BM.ARENA_LOCKDOWN then return BM.SHOCKWAVE, BM.ANTI_AIR_ARC end
        if move1 == BM.CEILING_BEAM   then return BM.DASH_CHARGE, BM.SHOCKWAVE end
        if move1 == BM.SHOCKWAVE      then return BM.ANTI_AIR_ARC, BM.METEOR_LEAP end
        if move1 == BM.DASH_CHARGE    then return BM.SHOCKWAVE, BM.ANTI_AIR_ARC end
        if move1 == BM.METEOR_LEAP    then return BM.SHOCKWAVE, BM.ARENA_LOCKDOWN end
        if move1 == BM.ANTI_AIR_ARC   then return BM.DASH_CHARGE, BM.ARENA_LOCKDOWN end
        return BM.ANTI_AIR_ARC, BM.SHOCKWAVE
    end

    local function ApplyArenaPhase(boss, map, ev)
        if (not boss.active) or boss.defeated or (not map.isBossArena) then return end
        local midX = Util.FastFloor(map.width / 2)
        local fRow, wRow = boss.floorRow, boss.waterRow

        if boss.arenaPhase < 2 and boss.hp <= Util.FastFloor((boss.maxHp * 2) / 3) then
            boss.arenaPhase = 2
            ev.didShiftPhase2 = true
            for dx = -4, -3 do map:SetBaseTile(midX + dx, fRow, Tile.ONEWAY) end
            for dx = 3, 4 do map:SetBaseTile(midX + dx, fRow, Tile.ONEWAY) end
            map:SetBaseTile(midX - 5, fRow - 3, Tile.ONEWAY)
            map:SetBaseTile(midX - 4, fRow - 3, Tile.ONEWAY)
            map:SetBaseTile(midX + 4, fRow - 3, Tile.ONEWAY)
            map:SetBaseTile(midX + 5, fRow - 3, Tile.ONEWAY)
            if wRow < map.height - 1 then
                for x = 3, midX - 1 do
                    if map:GetBase(x, wRow) == Tile.WATER then map:SetBaseTile(x, wRow, Tile.CURRENT_L) end
                end
                for x = midX, map.width - 4 do
                    if map:GetBase(x, wRow) == Tile.WATER then map:SetBaseTile(x, wRow, Tile.CURRENT_R) end
                end
            end
        end

        if boss.arenaPhase < 3 and boss.hp <= Util.FastFloor(boss.maxHp / 3) then
            boss.arenaPhase = 3
            ev.didShiftPhase3 = true
            for dx = -6, -4 do map:SetBaseTile(midX + dx, 4, Tile.SPIKE_UP) end
            for dx = 4, 6 do map:SetBaseTile(midX + dx, 4, Tile.SPIKE_UP) end
            if fRow > 5 then
                map:SetBaseTile(midX - 1, fRow - 5, Tile.SPIKE_DOWN)
                map:SetBaseTile(midX,     fRow - 5, Tile.SPIKE_DOWN)
            elseif fRow > 4 then
                map:SetBaseTile(midX - 1, fRow - 4, Tile.SPIKE_DOWN)
                map:SetBaseTile(midX,     fRow - 4, Tile.SPIKE_DOWN)
            end
        end
    end

    function Boss:ApplyArenaPhaseNow(map)
        local ev = _ai.phaseEv
        ev.didShiftPhase2 = false
        ev.didShiftPhase3 = false
        ApplyArenaPhase(self, map, ev)
        return ev
    end

    local function DiscretizeAction(player, input)
        if input:IsPressed(ACT.FLIP) then return PA.FLIP end
        if input:IsPressed(ACT.SHOOT) and player.hasWeapon then return PA.SHOOT end
        if input:IsPressed(ACT.JUMP) then return PA.JUMP end
        if player.inWater then return PA.DIVE end
        if input:IsHeld(ACT.RUN) and (input:IsHeld(ACT.LEFT) or input:IsHeld(ACT.RIGHT)) then return PA.SPRINT end
        if input:IsHeld(ACT.LEFT) then return PA.LEFT end
        if input:IsHeld(ACT.RIGHT) then return PA.RIGHT end
        return PA.STOP
    end

    local function UpdateMarkov(boss, act)
        boss.recentActs[boss.recentHead] = act
        boss.recentHead = (boss.recentHead + 1) % 10
        boss.sampleDiv = boss.sampleDiv + 1
        if act ~= boss.prevAct or boss.sampleDiv >= 6 then
            boss.sampleDiv = 0
            if boss.trans[boss.prevAct][act] < 60000 then
                boss.trans[boss.prevAct][act] = boss.trans[boss.prevAct][act] + 1
            end
            boss.prevAct = act
        end

        local rowSum = 0
        for k = 0, PA.COUNT - 1 do rowSum = rowSum + boss.trans[act][k] + 1 end
        local win = _mkWin
        for k = 0, 7 do win[k] = 0 end
        for i = 0, 9 do local a = boss.recentActs[i]; win[a] = win[a] + 1 end

        local bestK, bestP = PA.STOP, -1.0
        for k = 0, PA.COUNT - 1 do
            local score = 0.72 * ((boss.trans[act][k] + 1) / rowSum) + 0.28 * ((win[k] + 1) / 18.0)
            if score > bestP then bestP = score; bestK = k end
        end
        boss.predNextAct = bestK
        boss.predNextProb = bestP
    end

    local function ClassifyIntent(boss, player, map, dt)
        local pCx, pCy = player.x + player.w * 0.5, player.y + player.h * 0.5
        local bCx, bCy = boss.x + boss.w * 0.5, boss.y + boss.h * 0.5
        local dx, dy = pCx - bCx, pCy - bCy
        local dist = math_sqrt(dx * dx + dy * dy)
        local dDistDt = (dt > 0.0001) and ((dist - boss.prevDistToPlayer) / dt) or 0.0
        boss.prevDistToPlayer = dist

        local f0 = Util.Clamp(dDistDt / 180.0, -1.0, 1.0)
        local f1 = Util.Clamp((player.vy * player.gravDir) / 360.0, -1.0, 1.0)
        local f2 = (pCx < boss.arenaLeftX + 24.0 or pCx > boss.arenaRightX + boss.w - 24.0) and 1.0 or 0.0
        local frontTx = math_floor((pCx + player.facing * 14.0) * INV_TILE)
        local supportProbeY = (player.gravDir > 0) and (player.y + player.h + 4.0) or (player.y - 4.0)
        local belowTy = math_floor(supportProbeY * INV_TILE)
        local edgeAhead = player.onGround and (not map:IsSolidFor(frontTx, belowTy, 0, player.gravDir)) and (not map:IsOneWay(frontTx, belowTy))
        local f3 = (edgeAhead or math_abs(pCy - boss.waterLineY) < 20.0) and 1.0 or 0.0
        local f4 = player.inWater and 1.0 or 0.0
        local behind = (dx * boss.facing < -4.0)
        local overhead = (player.gravDir < 0) or (pCy < bCy - 48.0 and math_abs(dx) < 60.0)
        local f5 = (behind or overhead) and 1.0 or 0.0

        local feat = _inFeat
        feat[1] = f0; feat[2] = f1; feat[3] = f2; feat[4] = f3; feat[5] = f4; feat[6] = f5
        local bestC, bestS = 0, -1e9
        for c = 0, 3 do
            local s = kIntentBias[c]
            local kw = kIntentWeights[c]
            for j = 1, 6 do s = s + kw[j] * feat[j] end
            if c == Intent.PREPARE_JUMP and boss.predNextAct == PA.JUMP then s = s + 0.45 end
            if c == Intent.FLANK and (boss.predNextAct == PA.FLIP or boss.predNextAct == PA.DIVE) then s = s + 0.45 end
            boss.intentScores[c] = s
            if s > bestS then bestS = s; bestC = c end
        end
        boss.intent = bestC
    end

    local function PredictPos3Role(boss, player, role, leadSec)
        local x, y = player.x + player.w * 0.5, player.y + player.h * 0.5
        local vx, vy = player.vx, player.vy
        if player.inWater or ((role.abil & Abil.kSwim) ~= 0 and boss.predNextAct == PA.DIVE) then
            local ticks = Util.Clamp(Util.FastFloor(leadSec * 60.0), 1, 36)
            local simY, simVy = y, vy
            local gravW = PhysConst.GRAV_FALL * role.gravScale
            for _ = 1, ticks do
                simVy = (simVy + gravW * FIXED_DT) * PhysConst.WATER_DRAG_TICK
                simY = simY + simVy * FIXED_DT
                if simY < boss.waterLineY then simY = boss.waterLineY - 8.0; break end
            end
            return Util.Clamp(x + vx * leadSec * 0.90, boss.arenaLeftX, boss.arenaRightX + boss.w),
                   Util.Clamp(simY, boss.ceilingY, boss.waterLineY + 64.0)
        end
        local predG = player.gravDir
        if (role.abil & Abil.kFlipGrav) ~= 0 and boss.predNextAct == PA.FLIP and boss.predNextProb > 0.25 then
            predG = -player.gravDir; vy = 0.0
        end
        if predG < 0 then
            return Util.Clamp(x + vx * leadSec, boss.arenaLeftX, boss.arenaRightX + boss.w),
                   Util.Clamp(y + vy * leadSec - 0.5 * PhysConst.GRAV_FALL * leadSec * leadSec, boss.ceilingY + 8.0, boss.floorY)
        end
        if player.onGround and boss.predNextAct == PA.JUMP and boss.predNextProb > 0.26 then
            vy = -role.jumpSpeed * 0.85
        end
        local g = (vy < 0.0) and PhysConst.GRAV_RISE or PhysConst.GRAV_FALL
        return Util.Clamp(x + vx * leadSec, boss.arenaLeftX, boss.arenaRightX + boss.w),
               Util.Clamp(y + vy * leadSec + 0.5 * g * leadSec * leadSec, boss.ceilingY + 8.0, boss.floorY)
    end

    function Boss:StepAI(player, playerInput, role, map, entities, rng, dt)
        -- 保持首领出招静音，仅保留阶段切换事件（复用事件表避免每帧分配）
        local ev = _ai.stepEv
        ev.didShiftPhase2 = false
        ev.didShiftPhase3 = false
        if (not self.active) or self.defeated then return ev end

        ApplyArenaPhase(self, map, ev)

        self.prevX = self.x; self.prevY = self.y
        self.tailPhase = (self.tailPhase + ((self.arenaPhase >= 3) and 5 or 3)) & 0xFFFF
        if self.hurtTimer > 0.0 then self.hurtTimer = Util.Max(0.0, self.hurtTimer - dt) end
        if self.invulnTimer > 0.0 then self.invulnTimer = Util.Max(0.0, self.invulnTimer - dt) end
        if self.dodgeCooldown > 0.0 then self.dodgeCooldown = Util.Max(0.0, self.dodgeCooldown - dt) end
        if self.moveEvalTimer > 0.0 then
            self.moveEvalTimer = Util.Max(0.0, self.moveEvalTimer - dt)
            if self.lastScoredMove < BM.COUNT then
                self.moveHitEma[self.lastScoredMove] = self.moveHitEma[self.lastScoredMove] * 0.996
            end
        end

        UpdateMarkov(self, DiscretizeAction(player, playerInput))
        ClassifyIntent(self, player, map, dt)

        local keepCommittedAim = (self.phase == BPhase.TELEGRAPH)
                              or (self.phase == BPhase.EXECUTE and (not self.moveFired))
        if self.aimMirrorFlip and (role.abil & Abil.kFlipGrav) ~= 0 and keepCommittedAim then
            if player.gravDir ~= self.activeLockdownGrav then
                local mx, my = ComputeMirroredFlipTarget(self, player, 0.32 * self.aimLeadScale)
                self.predTargetX, self.predTargetY = mx, my
            else
                self.predTargetX, self.predTargetY = PredictPos3Role(self, player, role, 0.28 * self.aimLeadScale)
            end
        elseif keepCommittedAim and self.comboStep > 0 then
            -- 连招第2招短预警及出招拍保留 Rollout 算出的预瞄点 queuedComboAim
        else
            local px, py = PredictPos3Role(self, player, role, 0.36 * self.aimLeadScale)
            self.predTargetX = px
            self.predTargetY = Util.Clamp(py + self.aimOffsetY, self.ceilingY + 6.0, self.waterLineY + 60.0)
        end

        local pCx, pCy = player.x + player.w * 0.5, player.y + player.h * 0.5
        local bCx, bCy = self.x + self.w * 0.5, self.y + self.h * 0.5

        local threatDx, threatDy, threatLow, hasThreat = 0.0, 0.0, false, false
        local shotImminent = player.hasWeapon and (player.weaponCooldown <= 0.15)
                         and (not player.inWater) and math_abs(pCy - bCy) < 42.0 and math_abs(pCx - bCx) < 190.0

        self.nnTickDiv = self.nnTickDiv + 1
        if self.nnTickDiv >= 4 or self.convMapVer ~= map.visualVersion then
            self.nnTickDiv = 0
            self.convMapVer = map.visualVersion
            _, threatDx, threatDy, threatLow, hasThreat = RunHybridNetworkStep(self, player, map, entities, true, false)
        elseif self.phase == BPhase.IDLE and self.dodgeCooldown <= 0.0 then
            for i = 1, entities.activeCount do
                local id = entities.denseList[i]
                if entities.active[id] and entities.kind[id] == EntKind.PLAYER_SHOT then
                    local ex = entities.posX[id] + entities.w[id] * 0.5
                    local ey = entities.posY[id] + entities.h[id] * 0.5
                    local ddx = ex - bCx
                    if math_abs(ddx) < 106.0 and ddx * entities.velX[id] < 12.0 and ey >= bCy - 14.0 and ey <= self.floorY + 6.0 and math_abs(entities.velX[id]) > 25.0 then
                        _, threatDx, threatDy, threatLow, hasThreat = RunHybridNetworkStep(self, player, map, entities, false, false)
                        break
                    end
                end
            end
        end

        local nvyB = self.vy + PhysConst.GRAV_FALL * dt
        self.vy = (nvyB < PhysConst.MAX_FALL_SPEED) and nvyB or PhysConst.MAX_FALL_SPEED
        self.x = self.x + self.vx * dt
        self.y = self.y + self.vy * dt
        local bossOnFloor = false
        if self.y + self.h >= self.floorY then
            self.y = self.floorY - self.h; self.vy = 0.0; bossOnFloor = true
        end
        local minBossX, maxBossX = self.arenaLeftX + 48.0, self.arenaRightX - 48.0
        if self.x < minBossX then self.x = minBossX; self.vx = 0.0
        elseif self.x > maxBossX then self.x = maxBossX; self.vx = 0.0 end

        self.phaseTimer = self.phaseTimer - dt

        if self.phase == BPhase.IDLE then
            self.facing = (pCx < bCx) and -1 or 1
            local targetVx = self.navVelCmd
            if math_abs(pCx - bCx) < 34.0 and (player.y + player.h) < self.y + 4.0 then
                targetVx = (pCx >= bCx) and -96.0 or 96.0
            end
            self.vx = self.vx * 0.72 + targetVx * 0.28

            local reactDodge = hasThreat and threatLow and math_abs(threatDx) < 104.0 and self.navDodgeCmd >= NET.wDodgeThresh
            local preDodge   = shotImminent and self.navDodgeCmd >= (NET.wDodgeThresh * 0.85)
            if bossOnFloor and self.dodgeCooldown <= 0.0 and (reactDodge or preDodge) then
                self.vy = -274.0
                self.dodgeCooldown = 0.72
            end

            if self.phaseTimer <= 0.0 then
                local activeMinions = CountArenaMinions(entities)
                local avgUse = (self.totalMovesUsed > 0) and (self.totalMovesUsed / BM.COUNT) or 0.0
                self.comboStep = 0
                self.queuedComboMove = BM.COUNT
                self.activeLockdownGrav = player.gravDir
                self.queuedLockdownGrav = player.gravDir
                self.aimMirrorFlip = false

                local netPrior = RunHybridNetworkStep(self, player, map, entities, false, true)
                local baseAimX, baseAimY = PredictPos3Role(self, player, role, 0.36 * self.aimLeadScale)
                baseAimY = Util.Clamp(baseAimY + self.aimOffsetY, self.ceilingY + 6.0, self.waterLineY + 60.0)
                local mirrorAimX, mirrorAimY, mirrorGrav = ComputeMirroredFlipTarget(self, player, 0.40 * self.aimLeadScale)

                local preScores = _ai.preScores
                for m = 0, BM.COUNT - 1 do
                    local s = W_TUNED.baseScore[m] * 0.45 + NET.wNetPrior * netPrior[m] + self.moveHitEma[m] * 0.70
                    if player.hasWeapon and player.weaponCooldown <= 0.15 and (not player.inWater) and m == BM.METEOR_LEAP then
                        s = s + 1.45
                    end
                    if (role.abil & Abil.kFlipGrav) ~= 0 then
                        if m == BM.ANTI_AIR_ARC then s = s + ((self.arenaPhase >= 2) and 1.85 or 1.15) end
                        if m == BM.CEILING_BEAM then s = s + ((player.gravDir < 0 or self.predNextAct == PA.FLIP) and 1.65 or 0.55) end
                        if m == BM.ARENA_LOCKDOWN then s = s + 1.05 end
                    end
                    if player.inWater or ((role.abil & Abil.kSwim) ~= 0 and self.predNextAct == PA.DIVE) then
                        if m == BM.DEPTH_CHARGE then s = s + 1.55 end
                        if m == BM.ANTI_AIR_ARC then s = s + 0.85 end
                    end
                    if m == BM.SUMMON_MINIONS and activeMinions >= 3 then s = s - 4.5 end
                    if m == BM.DEPTH_CHARGE and (not player.inWater) and (player.y + player.h) < self.waterLineY - 12.0 then
                        s = s - 2.8
                    end
                    if m == self.lastMove then s = s - W_TUNED.repeatPenalty
                    elseif m == self.prevMove2 then s = s - 1.35 end
                    s = s - (self.moveUsage[m] - avgUse) * W_TUNED.entropyReg
                    s = s + rng:NextFloat01() * W_TUNED.jitterAmp
                    preScores[m] = s
                end

                local topCands = _ai.topCands
                for k = 1, 4 do
                    local bi, bs = -1, -1e9
                    for m = 0, BM.COUNT - 1 do
                        local used = false
                        for p = 1, k - 1 do if topCands[p] == m then used = true end end
                        if (not used) and preScores[m] > bs then bs = preScores[m]; bi = m end
                    end
                    topCands[k] = (bi >= 0) and bi or (k - 1)
                end

                local bestFinal = -1e9
                local bestM = topCands[1]
                local bestAimX, bestAimY = baseAimX, baseAimY
                local bestLockGrav = player.gravDir
                local bestMirror = false
                local bestCombo2 = BM.COUNT
                local bestComboAim2X, bestComboAim2Y = baseAimX, baseAimY
                local bestComboLG2 = player.gravDir
                local decisionSnap = FillInitialSimSnap(_ai.initSnap, self, player, role, entities)

                if self.arenaPhase >= 2 then
                    local fUps = _ai.fUps
                    for k = 1, 4 do
                        local m1 = topCands[k]
                        local a1X, a1Y, lg1, mir1 = baseAimX, baseAimY, player.gravDir, false
                        if (role.abil & Abil.kFlipGrav) ~= 0 and (m1 == BM.ANTI_AIR_ARC or m1 == BM.CEILING_BEAM or m1 == BM.ARENA_LOCKDOWN) then
                            local sDir = EvalCandidate12Snap(decisionSnap, self, player, role, map, m1, baseAimX, baseAimY, player.gravDir)
                            local sMir = EvalCandidate12Snap(decisionSnap, self, player, role, map, m1, mirrorAimX, mirrorAimY, mirrorGrav)
                            if sMir > sDir then a1X, a1Y, lg1, mir1 = mirrorAimX, mirrorAimY, mirrorGrav, true end
                        end
                        fUps[1], fUps[2] = GetComboFollowUps(m1, player.inWater, (role.abil & Abil.kFlipGrav) ~= 0, activeMinions)
                        for j = 1, 2 do
                            local m2 = fUps[j]
                            if m2 ~= m1 then
                                local cScore, a2X, a2Y, lg2 = EvalCombo12Snap(decisionSnap, self, player, role, map, m1, a1X, a1Y, lg1, m2)
                                local total = preScores[m1] + 0.35 * preScores[m2] + NET.wRollout * cScore
                                if total > bestFinal then
                                    bestFinal = total; bestM = m1; bestAimX = a1X; bestAimY = a1Y
                                    bestLockGrav = lg1; bestMirror = mir1
                                    bestCombo2 = m2; bestComboAim2X = a2X; bestComboAim2Y = a2Y; bestComboLG2 = lg2
                                end
                            end
                        end
                    end
                else
                    for k = 1, 4 do
                        local m = topCands[k]
                        local rScore = EvalCandidate12Snap(decisionSnap, self, player, role, map, m, baseAimX, baseAimY, player.gravDir)
                        local total = preScores[m] + NET.wRollout * rScore
                        if total > bestFinal then
                            bestFinal = total; bestM = m; bestAimX = baseAimX; bestAimY = baseAimY
                            bestLockGrav = player.gravDir; bestMirror = false
                        end
                        if (role.abil & Abil.kFlipGrav) ~= 0 and (m == BM.ANTI_AIR_ARC or m == BM.CEILING_BEAM or m == BM.ARENA_LOCKDOWN) then
                            local rMir = EvalCandidate12Snap(decisionSnap, self, player, role, map, m, mirrorAimX, mirrorAimY, mirrorGrav)
                            local totalMir = preScores[m] + NET.wRollout * rMir
                            if totalMir > bestFinal then
                                bestFinal = totalMir; bestM = m; bestAimX = mirrorAimX; bestAimY = mirrorAimY
                                bestLockGrav = mirrorGrav; bestMirror = true
                            end
                        elseif k == 1 and (m == BM.ANTI_AIR_ARC or m == BM.CEILING_BEAM or m == BM.METEOR_LEAP) then
                            local altX, altY = PredictPos3Role(self, player, role, 0.52)
                            local rAlt = EvalCandidate12Snap(decisionSnap, self, player, role, map, m, altX, altY, player.gravDir)
                            local totalAlt = preScores[m] + NET.wRollout * rAlt
                            if totalAlt > bestFinal then
                                bestFinal = totalAlt; bestM = m; bestAimX = altX; bestAimY = altY
                                bestLockGrav = player.gravDir; bestMirror = false; self.aimLeadScale = 1.44
                            end
                        end
                    end
                end

                self.predTargetX = bestAimX; self.predTargetY = bestAimY
                self.activeLockdownGrav = bestLockGrav
                self.aimMirrorFlip = bestMirror
                self.queuedComboMove = bestCombo2
                self.queuedComboAimX = bestComboAim2X; self.queuedComboAimY = bestComboAim2Y
                self.queuedLockdownGrav = bestComboLG2
                self.lastRolloutScore = bestFinal

                self.prevMove2 = self.lastMove
                self.currentMove = bestM
                self.lastMove = bestM
                self.lastScoredMove = bestM
                self.moveEvalTimer = 1.35
                self.moveUsage[bestM] = self.moveUsage[bestM] + 1
                self.totalMovesUsed = self.totalMovesUsed + 1

                self.phase = BPhase.TELEGRAPH
                self.phaseTimer = W_TUNED.telegraphSec * ((self.arenaPhase >= 3) and 0.80 or 1.0)
                self.moveFired = false
                self.vx = 0.0
            end

        elseif self.phase == BPhase.TELEGRAPH then
            self.facing = (pCx < bCx) and -1 or 1
            self.vx = self.vx * 0.8
            if self.phaseTimer <= 0.0 then
                self.phase = BPhase.EXECUTE
                self.moveFired = false
                self.phaseTimer = (self.currentMove == BM.DASH_CHARGE or self.currentMove == BM.METEOR_LEAP) and 0.56 or 0.32
            end

        elseif self.phase == BPhase.EXECUTE then
            if not self.moveFired then
                self.moveFired = true
                local arenaMinX = self.arenaLeftX + 16.0
                local arenaMaxX = self.arenaRightX + self.w - 16.0
                local m = self.currentMove

                if m == BM.SHOCKWAVE then
                    entities:Spawn(EntKind.BOSS_SHOT, bCx - 16.0, self.floorY - 12.0, 12.0, 12.0, -162.0, 0.0, EFlag.BOSS_WAVE)
                    entities:Spawn(EntKind.BOSS_SHOT, bCx + 4.0,  self.floorY - 12.0, 12.0, 12.0,  162.0, 0.0, EFlag.BOSS_WAVE)
                elseif m == BM.ANTI_AIR_ARC then
                    local tx, ty = self.predTargetX - bCx, self.predTargetY - (bCy - 6.0)
                    local len = math_sqrt(tx * tx + ty * ty)
                    if len < 1.0 then len = 1.0 end
                    local ux, uy = tx / len, ty / len
                    local spd = (self.arenaPhase >= 3) and 182.0 or 166.0
                    local flg = (player.inWater or self.predTargetY >= self.waterLineY - 4.0) and EFlag.BOSS_DEPTH or 0
                    entities:Spawn(EntKind.BOSS_SHOT, bCx - 5.0, bCy - 10.0, 10.0, 10.0, ux * spd, uy * spd, flg)
                    if self.arenaPhase >= 2 then
                        entities:Spawn(EntKind.BOSS_SHOT, bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg - uy * kSin16Deg) * spd, (ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
                        entities:Spawn(EntKind.BOSS_SHOT, bCx - 5.0, bCy - 10.0, 10.0, 10.0, (ux * kCos16Deg + uy * kSin16Deg) * spd, (-ux * kSin16Deg + uy * kCos16Deg) * spd, flg)
                    end
                elseif m == BM.DEPTH_CHARGE then
                    local targetX = Util.Clamp(self.predTargetX, arenaMinX + 20.0, arenaMaxX - 20.0)
                    local spawnY = self.waterLineY + 4.0
                    local vxHome = Util.Clamp((pCx - targetX) * 0.65, -42.0, 42.0)
                    entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(targetX - 24.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome - 24.0, 16.0, EFlag.BOSS_DEPTH)
                    entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(targetX + 16.0, arenaMinX, arenaMaxX - 12.0), spawnY, 11.0, 11.0, vxHome + 24.0, 16.0, EFlag.BOSS_DEPTH)
                    local sweepX  = (pCx > (arenaMinX + arenaMaxX) * 0.5) and (arenaMinX + 8.0) or (arenaMaxX - 18.0)
                    local sweepVx = (pCx > (arenaMinX + arenaMaxX) * 0.5) and 118.0 or -118.0
                    entities:Spawn(EntKind.BOSS_SHOT, sweepX, self.waterLineY + 26.0, 12.0, 10.0, sweepVx, -12.0, EFlag.BOSS_DEPTH)
                elseif m == BM.CEILING_BEAM then
                    local leadSpan = (self.arenaPhase >= 2) and 32.0 or 24.0
                    local lead = (player.vx >= 0.0) and leadSpan or -leadSpan
                    entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(self.predTargetX - 5.0, arenaMinX, arenaMaxX - 12.0), self.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
                    entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(self.predTargetX + lead - 5.0, arenaMinX, arenaMaxX - 12.0), self.ceilingY + 2.0, 10.0, 12.0, 0.0, 174.0, EFlag.BOSS_BEAM)
                    if self.arenaPhase >= 3 then
                        entities:Spawn(EntKind.BOSS_SHOT, Util.Clamp(self.predTargetX - lead - 5.0, arenaMinX, arenaMaxX - 12.0), self.ceilingY + 2.0, 10.0, 12.0, 0.0, 192.0, EFlag.BOSS_BEAM)
                    end
                elseif m == BM.DASH_CHARGE then
                    self.vx = self.facing * ((self.arenaPhase >= 3) and 204.0 or 184.0)
                elseif m == BM.METEOR_LEAP then
                    self.vx = Util.Clamp((self.predTargetX - bCx) * 1.45, -180.0, 180.0)
                    self.vy = -345.0
                elseif m == BM.SUMMON_MINIONS then
                    if CountArenaMinions(entities) < 3 then
                        if player.inWater or ((role.abil & Abil.kSwim) ~= 0 and rng:NextInt(2) == 0) then
                            local sx = Util.Clamp(self.predTargetX + ((pCx > bCx) and -42.0 or 42.0), arenaMinX + 16.0, arenaMaxX - 24.0)
                            entities:Spawn(EntKind.SWIMMER, sx, self.waterLineY + 18.0, 14.0, 12.0, (pCx >= sx) and 54.0 or -54.0, 0.0)
                        else
                            local sx = Util.Clamp(bCx + self.facing * 28.0, minBossX + 8.0, maxBossX - 8.0)
                            entities:Spawn(EntKind.WALKER, sx, self.floorY - 16.0, 14.0, 14.0, self.facing * 58.0, 0.0)
                        end
                    end
                elseif m == BM.ARENA_LOCKDOWN then
                    local flankDir = (pCx >= bCx) and 1.0 or -1.0
                    local bx = Util.Clamp(self.predTargetX + flankDir * 22.0 - 7.0, arenaMinX + 24.0, arenaMaxX - 32.0)
                    if player.inWater then
                        entities:Spawn(EntKind.BOSS_SHOT, bx, self.waterLineY + 2.0, 14.0, 58.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
                    elseif self.activeLockdownGrav < 0 then
                        entities:Spawn(EntKind.BOSS_SHOT, bx, self.ceilingY, 14.0, 68.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
                    else
                        entities:Spawn(EntKind.BOSS_SHOT, bx, self.floorY - 64.0, 14.0, 64.0, 0.0, 0.0, EFlag.BOSS_BARRIER)
                    end
                end
            end

            if self.phaseTimer <= 0.0 then
                local doCombo = false
                if self.comboStep == 0 then
                    if self.arenaPhase >= 3 then doCombo = true
                    elseif self.arenaPhase == 2 then doCombo = (self.navAggroCmd >= 0.44) end
                end
                if doCombo then
                    local nextM = self.queuedComboMove
                    local nextAimX, nextAimY = self.queuedComboAimX, self.queuedComboAimY
                    local nextLG = self.queuedLockdownGrav
                    local lx, ly = PredictPos3Role(self, player, role, 0.26 * self.aimLeadScale)
                    ly = Util.Clamp(ly + self.aimOffsetY * 0.65, self.ceilingY + 6.0, self.waterLineY + 60.0)
                    if nextM >= BM.COUNT or nextM == self.currentMove then
                        local f1, f2 = GetComboFollowUps(self.currentMove, player.inWater, (role.abil & Abil.kFlipGrav) ~= 0, CountArenaMinions(entities))
                        local comboSnap = FillInitialSimSnap(_ai.initSnap, self, player, role, entities)
                        local s1 = EvalCandidate12Snap(comboSnap, self, player, role, map, f1, lx, ly, player.gravDir)
                        local s2 = EvalCandidate12Snap(comboSnap, self, player, role, map, f2, lx, ly, player.gravDir)
                        nextM = (s2 > s1) and f2 or f1
                        nextAimX, nextAimY, nextLG = lx, ly, player.gravDir
                    elseif not self.aimMirrorFlip then
                        nextAimX = lx * 0.65 + nextAimX * 0.35
                        nextAimY = ly * 0.65 + nextAimY * 0.35
                        nextLG   = player.gravDir
                    end
                    self.comboStep = 1
                    self.prevMove2 = self.lastMove
                    self.currentMove = nextM
                    self.lastMove = nextM
                    self.lastScoredMove = nextM
                    self.moveEvalTimer = 1.35
                    self.predTargetX = nextAimX; self.predTargetY = nextAimY
                    self.activeLockdownGrav = nextLG
                    self.aimMirrorFlip = false
                    self.moveUsage[nextM] = self.moveUsage[nextM] + 1
                    self.totalMovesUsed = self.totalMovesUsed + 1

                    self.phase = BPhase.TELEGRAPH
                    self.phaseTimer = kComboShortTelegraphSec
                    self.moveFired = false
                    self.vx = self.vx * 0.25
                else
                    self.comboStep = 0
                    self.queuedComboMove = BM.COUNT
                    self.aimMirrorFlip = false
                    self.phase = BPhase.RECOVER
                    self.vx = self.vx * 0.25
                    local pm = (self.arenaPhase >= 3) and 0.80 or ((self.arenaPhase == 2) and 0.90 or 1.0)
                    self.phaseTimer = W_TUNED.recoverBaseSec * pm
                end
            end

        elseif self.phase == BPhase.RECOVER then
            self.vx = self.vx * 0.85
            if self.phaseTimer <= 0.0 then
                self.phase = BPhase.IDLE
                local pm = (self.arenaPhase >= 3) and 0.80 or ((self.arenaPhase == 2) and 0.88 or 1.0)
                self.phaseTimer = W_TUNED.idleBaseSec * pm
            end
        end

        return ev
    end

    M.Boss = Boss
end

-- Precompiled bitmap glyph rectangles, 4 bit x / 5 bit y,w,h per rectangle.
-- Coordinates are in the 16x22 em cell; generated from all non-ASCII Lua string literals.
M.CJK_RASTER = {
        ["·"] = "128610aca3",
        ["、"] = "0bc410c061144611c821",
        ["。"] = "13c410c083",
        ["「"] = "510a25184d54c21",
        ["」"] = "2104d0c4a2",
        ["【"] = "490c1494a14988149c684bc824c4a14c8c1",
        ["】"] = "090c1114a11988121c681bc82144a10c8c1",
        ["一"] = "02e010b1c1",
        ["三"] = "095c212d8204602",
        ["上"] = "314643252232c6604602",
        ["下"] = "0120231863324a1328e132c6752c815b0816b421",
        ["不"] = "091c23986131c622a48152421229011ad41130813b0475b0610b48163461038816b8610bc416bc41",
        ["与"] = "18c421958211c62125a262c640356263c423c4e13c8c1",
        ["专"] = "30c4129062099c222061026021ac41131a21b841538811bd212c0c13c4c154841",
        ["两"] = "010a22902b3102a390424902c5102a590a209c4d19c2221c2a39c4259c4269c2d71c2c3b0465b0441b425644235c822",
        ["个"] = "38c6131081294c1218614986119c6149c810a081520a1024813a44a624810a8416a841",
        ["中"] = "38c4409dc20a4613a443624610a8426a8420b1c20b8613b84563861",
        ["为"] = "10c4130c64110621982101de2324426a4422aca162c622b0c12b4414b4c12386253821638641c061144610c881448c204c810d041",
        ["主"] = "38c413106139441099c23a04312d823b44404602",
        ["乘"] = "48cc1091c11156101a0109de10a0a23a04352041524a122841528c11ad4172c41032010b5c11b8613b845538410bc815bc6104081640810c4216c441",
        ["也"] = "38c4d1144d49862618497182321c62020424a041224214b42153442738216bc6224021245621c821",
        ["二"] = "095c2042020c9c1",
        ["于"] = "091c23986402a023b0643c041344611c8c2",
        ["互"] = "091c2198421a162128635a863135625bc4204602",
        ["井"] = "20c4450c6409dc22244352463032021b86253866140610c4810c86114c21",
        ["人"] = "38c4a31c274a4262ac2553024234245b4241b82413c2463c236bc240c02374023",
        ["件"] = "18c3020c2350c5031027390261142e4142141c4261c820a0252a023028232b0a263082",
        ["会"] = "38c6131081294c1218614986119c6151c610a08152081026010a841229016a8410b1c223861538421bc8114081540611458264c41",
        ["位"] = "18c4248c431144f2142259421299420a0223244262445028437282132c213ac455b0224b8215b84353c222c562",
        ["低"] = "18c3120c245102c5902e610621142f2944e3942d414420a0254244262482028234b826638257382543c247bc236c42254821",
        ["住"] = "18c3120c2448c501142f5942e29882618620a0250282332c6262c622c48264482",
        ["体"] = "18c3120c2240c71110302186239827598266186209c260282332827628242b0246b02523424734243bc225bc427bc21",
        ["作"] = "18c3120c2438c2540c311142f314254944f594a209c2529c2402423224215a4825b482",
        ["佳"] = "18c4248c62114623152211c4149c620a061024832a5624ac6213047335224bc622c562",
        ["使"] = "1904149041115c211c4149c410a0622a142028832a8424a8426a8422b14213444338414b84133ca13c0a1145c1148412c8615c881",
        ["依"] = "18c3020c2348c2750c29410211142e298624182c59828618820a0253a42a6a42372422028236282632c242b023234216b424738234bc2353c227bc2134421",
        ["侧"] = "10c5068c502102b2902f310624902a0982d5984939c2a0202432c2743c234c02354021244225c442",
        ["保"] = "18c3020c231102f290483902b410826102c690480a025420264a04b5a02602823228227a822334246b8232bc2373c23240217c021",
        ["倒"] = "10c4168c50111025942b11841298424182209c6d49c21220c25242202823228414a82132c4823442434424404224442448215c8426cc21",
        ["值"] = "18c4148c41111c111442295414984109c6229d42024832a4416a4412a9460b0652c0416c0410c5e2",
        ["停"] = "18c4148c411104f2104131123790212942109c2231c4261c6202443325047242122c4372c432b9424c0613c4825c421",
        ["像"] = "10c5038c453102b4902c5102f590446902129426218216982b7182709c263a429424275a4226242602823230242b0275b02673c23340227c0212442244442",
        ["先"] = "38c64190411146209dc2124213a46202e02234634b44573c211c0626c062148614c8c10cc6154ca10d041",
        ["光"] = "390461142161441098615988111c6151c811a0615a0412242102a0223063430656b8411bc626bc62144614c4416c441048a14c8c20cc41",
        ["入"] = "288233082c20c21390284142649c262a82552825230255b0241b425634256b82513c240c0237402204421",
        ["全"] = "38c6131081294c1218614986119c6151c610a0815a081026010a841229016a8413ac42135823bc420c5c2",
        ["关"] = "20c2150c4119061510612146149461099c23a04202a02330812b4a12b8414b8411bc814bc611408154081044a15c4a10c8416c841",
        ["具"] = "1118612842628421318203a021c0614c0810c4a14c4c10c86164861",
        ["典"] = "28c4248c42095c209c6129c4149c4161c610a1c20a8642a8444a8446286403a021c0614c0e1044a1644610c841",
        ["内"] = "38c4a0984e19882498826982e7182d328254ac232b02453024234235b4231b82163821644234c82154842",
        ["再"] = "091e1095c13984111d82124413a4416244112982130423b0426304203a0214044640424c8a14cc81",
        ["冒"] = "0904519143690451a1411284922903628492390124502",
        ["冠"] = "091c26184109de10a0c1420e1624444a82102d61031014b041134432b4454b4a153821638415bc810c0624c0e2048612c9410cc2134d21",
        ["冲"] = "48c5009024014211142c2984939842598426984919c22220211a82422c213b0425b0420b42503c22",
        ["冷"] = "40c61090214108101461394c109861318615986111c2121cc161c811a081420416a0612244142461724214a821131a10b5c10b861338215b8610bc412bce1040613c0a10c4414c4815c841",
        ["出"] = "3904509464614440a5a23ac460b4446b4440c5c26cc41",
        ["击"] = "38c43099c23a04202a023b04513444634441458264c41",
        ["切"] = "10c4f310424102f4902c51062690307102f22062024422b423238233b82664024344244c8622cc21",
        ["则"] = "0904a190222104d3106a690307102f5144b1b42533c23140233c0240c423444220482154862",
        ["初"] = "10c2218c322102a310424102e4902c51062690307102f0186229823324221282b2a8250ac2303022334223b42764024344242c8224c862",
        ["刺"] = "20c5168c3170c3001422094291142c19424314243944949422518491b024330240bc243bc2243c23040224c02154862",
        ["前"] = "18c6650c62014220944f3146e494e2520496a04b1a8621b86264421248425486234c416cc21",
        ["力"] = "28c2e30c2b38c2609882418826184e7182c230261bc25140250c8234488204c21",
        ["加"] = "10c3018c2d49050590426905101842218423182e3982d0bc262c0245c042048221c842",
        ["动"] = "48c43090c239902021024a0456a048128420b0622b043434620b84103d410c1216406134461544a13c84154881",
        ["化"] = "2083228823408314883218c31694241182e618247182259c240a02452024024233a82432c242b0226b8467bc22544235c842",
        ["区"] = "0906f21022290263112221c2231c2459c233a0275202662021424254a424330245b023634232b8256b82123c212442234542",
        ["十"] = "394440260232c813b047",
        ["千"] = "40cc1091c1095413984402a02330813b446",
        ["升"] = "20c2f28c2d30c2338c4250c71090624902102882328826a8621b426140240c422",
        ["半"] = "11021390460946161441118615988119c6151c811a0415a0210a9c23b04203a023c044",
        ["单"] = "20c4550c4519021610213142349423098683984e61868224624a462230624b06203ce24bce2",
        ["南"] = "38c4101202099c20a0472a0434a0436a04722d023b4420bdc20c4433c44364461548a154c81",
        ["卡"] = "30c70494c2024c24a4e24b0435b4436b82373c21",
        ["即"] = "0904f190623104a4904f590426904c1a0621b0622b8423bc215bc421c0a2440216c021",
        ["却"] = "18c6949050590426904c018210984231842028623286213043230212b4423b8220bc4133c215bc42041226c0210c8413c841",
        ["卷"] = "18c2138c4360c2111061590611944151461099c22a061026021ac6152c610b1a1036010b8211b8624b841738213bc8163c42240413c061245412c901",
        ["原"] = "111c2118474184129d442ac416ac412b1420b4634b84333c2163c410c0422c06164061244614446164481049616c8410cc2124cc1",
        ["双"] = "010a22902d31027390c2690287102641c2449c2b61c2b0a02312025220281a827528265ac26138243382443c236bc240c0233c02374023044217c421",
        ["反"] = "48cc1111a11156111842121a21284432821628612ac615ac62330613b4c10b8633b8a13bcc12c141045015c4a10c821248416c841",
        ["发"] = "30c4358c2109062510615946109841298616184109de222461229411ad61130a15b061134c1534610b861338c103c613bca104041241410c4211c4a1544c11c8416c841",
        ["变"] = "38c4201601099c119c2129c4149c4161c21120a14a0a10a4612a4424a44262461028616a8610ac2172c211316223841538612bce12c0c11c541048e14c8e10cc615cc81",
        ["口"] = "0946f215026146f24102",
        ["召"] = "091c2218626186141c2159c6112081420c10a4810a861131821384263842141821484164841",
        ["可"] = "012025986c11d02124453a4651390113ce114041448c144ca1",
        ["台"] = "30c2338c2229024214265942619825518216182511c2469c240a023720242a4c27a82113048231026304824502",
        ["右"] = "30c623144101a02220621a86a12c2132cc262c49030620b821344c2",
        ["号"] = "11182118615986111d8202a021b041135825bc62344e2",
        ["合"] = "31082298c119c8149c811208152081026010a9c11318213843638431458214c4164c41",
        ["后"] = "40c2348ca270c21110301902d21082221822b0483b0a2630680b825044223c4a2",
        ["向"] = "30c420944f195426944e224683a4424a4673b842644214c8826cc21",
        ["含"] = "38c6131081294c1198814988111c8139c4151c8102081320615a0a10a4413a4416a4411a9424b0611358213c4263c4214582",
        ["启"] = "38c44490231142d1942a214625144261466225020b027230673b0a2630673c0a204421",
        ["命"] = "31081294c12190111c8151ca1022010a441225016a4410acc242ce20b4632b443434636b44263c610c0c2440e1444c10c86144862",
        ["和"] = "28c2330c22110231904f39021094224144e514626944e02042120272a0622ac23330420b42403c2254062",
        ["唤"] = "40c413906109482394e13190109ce159c610a08532122328434a8636a8430b5e20bc8143ca10c0413c0615c0612c48164481348416c841",
        ["器"] = "091c209841298c16984109dc23a4415a44102a010adc1230614b061034a1534c10b9c20c0412c0c16c0410c5c2",
        ["回"] = "090501914269050220673a0424a0673b4421c542",
        ["图"] = "0905019042290e4610226905021c211a0a14a04122421324a21a8625a84232c214ac412b0824b44223d041c42264422",
        ["土"] = "394440a5c232c813b04504602",
        ["圣"] = "091c2198615188121c6149c812a0c11a541028e1429010ac613ac425ac81135823bc4204602",
        ["在"] = "28c62095e221c4331c211a0224a46a1286a0ac2432c6262c62030222c48264482",
        ["地"] = "48c4c1104d3144d6984659c42020422202142022224425a4215b0610b821238427382103c426bc62444c2744213c821",
        ["场"] = "10c44311024988101cc241c813a08112446325223ac4152c436ac46330622b8614b8610bd4104161044a13c5013c84154881",
        ["坐"] = "38c5019046610266902259426118252a023520246a0230a423324224a422724237a821134a24b4a2044e24c4e2",
        ["垫"] = "1904241062099a20a121620410a4a13a461624811a8413a92112c6132c6152c2162c620b061330410b4413b441139823c04104602",
        ["城"] = "10c4e50c4368c2161021690422996201c4221c222a049520436a4443a8224284652c225ac486b422238250bc213bc2273c440404244021540242c4234c8236c82144c2164c61",
        ["域"] = "08c6650c4368c21690422996252043025226a4420ac642ac4242c2252ca1530822b48253861738430bc813bcc1041a104441245814484164862",
        ["基"] = "18c4258c42095c219d411a061520611a5411a8615a84102e021b4413b4415b4610b9e103c6123d0173c210c0213c0410c5c2",
        ["塞"] = "38c41091c20984121861498616984109dc1220614a06112581228614a8610ade10b1c1134613b4415b4610b841239610bc2123d0173c213c0410c5c114981",
        ["填"] = "10c4d48c41291447902101842218223204a6a04b424a142ca1434a10b821238222b82503c4243ca27bc2314021444215c44134821",
        ["墙"] = "10c4e48c2d50c2a58c2d3104f41022610226904f01c4221c2241c2961c292a0227a021238232b8220bc2353c2104022444a2",
        ["增"] = "08c2e10c4d38c4460c2468c3059023294273142e4944b7142e01c2221c223a02b42028620215a826628292342303c2244482",
        ["复"] = "10c61111c1015e1019c109c8161c41121811244162441129811ac61131810b4a1534810b84123861538612bc614bc612c0e10c5e10c8c1548a10cc616cc41",
        ["多"] = "29061215411198109ca149c810a04122101125010a9410ac613ad012b1411b4815b4610b8e14b88113c2133cc11c0e10c4e10c881",
        ["大"] = "38c4a01cc231c2849c2851cc22b02453024238235b8231bc2363c230c0436c04304421",
        ["天"] = "091c23984202202328822b0c1234624b4414b8611bc6153c610c0815c08104481644610c8416c821",
        ["失"] = "18c4138c4311062119a109dc10a0613a0431242102e02334812b8c123c614bc6114081540810c4815c4810c8416c821",
        ["头"] = "1902141063194612186111c2129cc10a08132021420641248122841032023b86133cc11c1610c4c15c4810c8616c841",
        ["奇"] = "38c41091c2298c209c8259c6c71c24025627a42213047230623b066240624c8425cc41",
        ["好"] = "10c2c18c2820c22410826102f69025710247902201842218222982c318275a02c0a4253ac6252c236ac62230251b42514023340230c4233c421544230482144842",
        ["如"] = "10c2b18c2720c224146e594426944e01842218222982b31828398240a424230251b42513c2333c230c0233c0215c04204421",
        ["始"] = "10c3018c2648c2650c2458c2201822098282182c2982d318264182e618286982e3a02c7202c4a8647a8211b425340220c4234c48204821",
        ["子"] = "091c25188141c813a06202a023b0643c0411c4c2",
        ["字"] = "38c4139061095c109843698430a5c14a86142c41032013b4643c441248a1",
        ["存"] = "290412146101a021a06112461325220a88102c8252c81530410b5e1139c113c4453c414c0613c4a13c881",
        ["学"] = "18c2138c4360c211102119042310215904269021099c20a0426a0422252242c625ac213b021036023bc62244a2",
        ["它"] = "38c42095c109842698420a0811a443624214a8613ac611b0811b4436b82163c611c0616404124521",
        ["守"] = "30c6139041095c209c4269c41520a15246102a021b02153065134611b86123c612c021344c13c8a1",
        ["安"] = "38c4139061095c209c4269c42320412a46102a0223041530611b4614b4611b9212bcc11c16104501544a10c8816c841",
        ["完"] = "38c42095c209c4169c41125820b5e223c6143c62240416c041144814c4416c4610c8814c8c20cc41",
        ["定"] = "38c42095c209c4169c410a5e10a9c13ac421b041134633b5023bc42140810c5e10c8412c94104c610d021",
        ["宝"] = "30c2138c42095c209c4169c410a5c23ac41131823b8435b8436bc2104602",
        ["客"] = "38c4139061095c209c4121c6169c411a141125610a8422a8e12acc1031c10b4a1534c10b9c113d81140615c0611458214c615cc61",
        ["家"] = "38c42095c209c4169c411a142228a1628410ad0152ca10b1820b861338815b8611bd0163c61040c144061640810c4612c4a26c441",
        ["密"] = "30c62095c209c4131c6169c410a10152041124a14a4610a842228c16284122c8152ca2030e10b5612b8c10bc623bc4263c620c5c1149a1",
        ["察"] = "38c42095c209c4141c4169c411a181124c14a4c10a8c14a8a10ac211ac8152c611318103481334a1634810b981738211bd41140813c0415c0810c5016c4410c8412c881",
        ["对"] = "60c50010a22902c31026398a2718237982209c2311c251a42722426424243a8214a82452c2333424138240bc243bc21044214c462",
        ["封"] = "18c5060c6f09442294624188279822024622a4624a444428215b022034210b4422b462534212c082044624c8a2",
        ["射"] = "18c4660c5170c2e0944a294243142f3942e41c8279c221a8624a82552826034221b425234242b4235b423140230c42304821248424c862",
        ["将"] = "18c5140c6139122014423142239821498226186209c4341c214a0826a02142421328624a84162842130212b162034623b842638450bc214bc22440224c86264c21",
        ["小"] = "38c5148c2e11c2919c2621c2359c2361c276a0290ac2572c26038217b82224862",
        ["尖"] = "38c48210211946159421118615186109c8159c610a061620620a4416a8213b0410360233ca11c0a14c081044e1544a10c86164861",
        ["就"] = "18c6650c2d58c3060c2268c240142209448314484142171422420224a02a620821ac2222c292ac2862c290b824138263384243c2573c257bc24040211c4233c4226c822",
        ["局"] = "1102f1902c2110261027690307102421c2429c4b39c4649c4a59c247242a0b0283bc4264423048214c82154842",
        ["层"] = "111a1114426944211da1120452a921135c10b844338615b8212bc6153c61240815c061244615c4810c821248a16c841",
        ["展"] = "0906b211626984121d623244152441229623304153041235627b4210bc432bc4143c615bc632c0825402124421744220c8212c8216c821",
        ["峰"] = "10c4248c41410e20946129421018c3398616184139c2149c813a121025216a461028c5528413ad01530413b5015384103e010c0a13c1012c42154442",
        ["巅"] = "110213904169021095c27982119c6251c440a04b320421a8613288662841728265ac216ac211b0615b0661b86153c21040221c0a24c04244421744412c8614c82174821",
        ["左"] = "28c62095e221c62224411a9821306143065134410b86103c610c0221c5a2",
        ["巧"] = "0120211866418433a5026ac44130a10b4c1038c103c6163c61440e1444c1",
        ["已"] = "091a2598641204212982130446b0416b4631406164061145a11c961",
        ["并"] = "20c4158c2119081510612146149461099c2220435206302e0223441534671b863144610c88114c41",
        ["序"] = "38c62095e209dc10a0642a141324415a46132861528613aca10b1e20b843438636b84204461344a10c82134881",
        ["应"] = "38c62095e209c6822042420456a042228222a845628467282252c223b4234b4620bc4233c215bc2264021046020cc21",
        ["度"] = "38c61091e209841298415984109dc20a4432a4415a4412a9020b1a10b444235412b8615b86133ce13c0a10446124541049015c8a10cc2124c216cc41",
        ["延"] = "68c41011e211843218215184a0a0263a04862062124221a4482a423130264b822638620bc242c042044213c5027c421",
        ["开"] = "091c2218455186502e0223441534671b8630c4810c86114c21",
        ["式"] = "40c6360c216104201a02420614a4450a8e21b0644b86273c210c1616c0620452154441048c1548a15cc81",
        ["引"] = "60c5109102398420a1020a8620b1023b84234062148e11cca1",
        ["弧"] = "58c81011c271041198633184b4984c618460a0461a4411b0466b0455b8215bc432c022440237c0220c44234422744221c8214c821",
        ["弱"] = "090c2410e2298416984109cc249cc1420e10a441424610a9c20b0612b0624b0416b042134414b4610b9c103de1040612c04164061144a14c4c11488154881",
        ["强"] = "011e2198c16186119d810a0a13a1010a481325220a84102c6132c424ac626ac42030a2335221b8444bc626bc424c4c104a010cc6134cc174c41",
        ["归"] = "20c2f28c2e30c29390c2690500944a3a8c21c02414423344e2",
        ["当"] = "390451144261442218415184119c4159c410a5626246b0b5620c562",
        ["形"] = "68c27090221102e1902c210423104f4102261027710215142859427498227182379c210244222442424224a42372c236b0247b021634240b8255b8244bc444402104421",
        ["待"] = "18c2448c6811024210220942431462614621a02c224a26242b6a42a724421282a0ac24030222b422334233b4444b462734425c4234c842",
        ["得"] = "18c24210223102d3902f410a26902f7102c114240982401c2141ca2220231a42b2a4211282a428294a8666282a0ac24030222b0247b0217b8225c4234c842",
        ["循"] = "18c2450c6a68c4211024210212902f3102c390620982301c2139c2241c4c69c4c79c211a02b220221242a0a82302c215386223c2354462",
        ["心"] = "38c2431021410254942421c2b29c4c51c2161c2469c27120281a0240a427724257b021038215b82553c2463c233c462",
        ["快"] = "10c5048c2c50c2d314424142c5942261468098252184301c242ac625ac267ac223b82433c2463c232c0236c0232442174422",
        ["怪"] = "11042291413146261461118615986109ca139ce1020c1420a1024813a4e102a0102c812ac815ac81130472b04153021730214b4613392133d014c0612c5412c961",
        ["总"] = "20c4150c61210624906211982120625a062129823b0410b4a23b4626b4415b8820bc4123c4243c2104061540c10c42124501744212c8e1",
        ["恐"] = "010c1390c20948111843398415984231c812a1017204202502524615a8a10ac2132c4162c613b0410b441234413b461634410b8a143841638610bc4123c4243c2153cc204061044412450274421",
        ["恒"] = "10c5029142098262182401c2529c2231c4941ca269c49428a2438a22c562",
        ["恢"] = "10c5038c2940c2a2942231429494225142b5942a6148201c4521c222a0226a42372422628212ac244ac26234236342443c236bc233c02374023344217c421",
        ["意"] = "38c41091c2198814988101e010a1c112581128416284112d811304163041135813b8413bca10c0422404144021540416c042245012c8c1",
        ["感"] = "48c2550c3060c2468c285902a0942d1142c194262142d2942e314263942b4142e714426202972021728297ac22330224b0226b026034211b8214bc215bc23344424c4227c421",
        ["戏"] = "40c6460c2161061014c26942121d610a021221810246122441424630a8a26ac21130614b0c1134824b4a1438a1738210bd616bc6204062241012c4213c441544a10c8215c881",
        ["成"] = "48c2b50c2e60c2268c25710240982d1182c1982a218a2598427982222442324283a4276a42472422628255ac282b8237382623c224bc237bc234402364024044213c4226c423",
        ["或"] = "40c6260c420160249c4b0a0471a0422a0666a02162443724215b028630221b4422b8414402174021044c13c4426c46104861648637c821",
        ["战"] = "18c4a48c4b60c4271021694212986259ca23a0425a4216a8430ac4a2ac695ac29630236b421538244bc2244022740221c442644217c42264863",
        ["户"] = "39044494231182c1982a2186251842618236984822d0262c230b82504421",
        ["手"] = "48ca1091c109541398620a1c23a863036023bc63248a2",
        ["技"] = "10c5148c683146261462794210184221842324223a4254242a6242a6a425724230a8232284202c22330214b4255b425538233c023344236c443048210c8222c8217c821",
        ["投"] = "10c43390e2018c2398426184312044320613244162481329220b0a163061034c13b4415b461038813b8c113c4243ca13c0e1044812c5610c8612c86164861",
        ["报"] = "10c503104f410826102d6902a71024018422184249c2151c2b59c24424234a425724230a8232284202c225b4244bc246bc234402374023044210c4227c421",
        ["抵"] = "10c3118c305102d5902f610623142f3942e4144201c4221c422a82342842628820ac2322c2203022638264bc2573c252c023440237c02304842548216c822",
        ["拍"] = "110504904401842218423186e598426984e22c232ac224ac82030424c482048210c822",
        ["招"] = "10c51310424102649025510626903071027018422184239c243242b624252a822528440ac2322c22030223b0284304273028444a204842",
        ["择"] = "1104231122018c2398416184139c6159c6112043420a13a4e12a8a15a8a112cc16ac41030c14b0610348133522138444bc612c162048814c8620cc61",
        ["拿"] = "30c81290c1114a1494a101a0109c4169c411a1411a4415a4411a9410b1c13b4610b9c13bc610420134481248a124c81",
        ["持"] = "10c4348c6231521019e101cc149c62120432a56212c6162c410320103481335411384433861638423bc61440215c062048814c8a10cc614cc81",
        ["指"] = "1104f310253902f610236904f41482018422184279c21420a4228423282902c42434a2440a2044210c422",
        ["按"] = "10c4348c414906131521019e101d4169c4112042320a1424410a9e102e01030813b0416304113444334615b461338e143ca13c0e1044822c4a1644812c8616c841",
        ["挑"] = "10c3118c3040c2f48c2c58c512942331425714240184221822698247982139c23228230ac233ac286ac230302233023730282b4227b4217bc2434423048422c8216c822",
        ["挡"] = "01841030410484110c3018c2f2182122c21294212c5013102332461334e13942348c475a44161822690236a44a71421",
        ["换"] = "10c5040c4239021394e201842218213182121c8159c412a021321220244222821328434a8436a8430ac212358243c813c0424c0215c042344216c421048422c8423c8216488114c216cc41",
        ["捷"] = "10c4448c422954201ca231d22124432a56232d21030a2331014b4410b8612b8424b8c213c422c0614c041046010486124841448e1",
        ["排"] = "10c3118c3038c7158c51018422186269862228626a8420ac2303022238626b86204842",
        ["探"] = "10c4329142019215988201d41120433a04162041324416a441328214a861728210ade10320103481434a1138433b8c133d012c0614c0646c041144a16c461048822c82174821",
        ["接"] = "10c4448c41490613152201cc239c4161c413a0615a061124422a5620ac8142c4103201034812b56113844338615b86133c815bc413c0c13c4e1048822c8a1648612cc616cc41",
        ["控"] = "10c4348c4229541019e101d2159c81120433a0615a06132461624612a8616a8410ac8132c2172c21030a13312203481138444b8432c5620488104c61",
        ["推"] = "10c5138c4350c4301842218223184e418425186d69842798212a024428426a84222c22030420b821438426b842444426c462048410cc21",
        ["提"] = "10c3118c303104a410a26904a01c4221c2241ca2428244a86a628240ac2322c22030222b0227b02233c253bc2463c622c423444220484264882",
        ["摇"] = "10c5050ca22902331046410420184221822498426984341c2159c215202162022424216a421028423292222c230b0212b0414b0412b5622bc624bc426bc422c421345220484214c21",
        ["撞"] = "10c4348c4131122018a1398415986101e0112042321212a541128c14a8616a84102de1030812b0614b0616b041134452b5414b8612bd414c0614c441048812c96104c612cd41",
        ["操"] = "10c4431102318416184101ca231d02124422a5412a841428e112ca142c816ac41131a1034a14b461038812b9610bc612bd41140423c0c1344414c44364441048812c8416c86104c612cc2174c21",
        ["支"] = "38c42095c239c42125821ac4152c621b061234614b4612b8c214181044c14c4c10c86164861",
        ["收"] = "20c5040c2a48c2f50c250942c1142b39825598226182c69827718237982232022530451b422038223c023440226c043344217c421",
        ["攻"] = "40c2a48c25014421142d1944c29422394265184261828698267184231c252a4224a8275ac26530242b824338250bc2343c2363c23040223c0226c0437c421",
        ["放"] = "18c4248c62194614944101a02120413a0616a04212501129216286112c412ac4642c6162c420b0624b0414b4a10b842538614bca104061440e104561644810c8211c8614482174821",
        ["敌"] = "2108151041094c14946119862498e149c4169c42021610a541624631a8423a88142c610b0e24b0a20b8432b8635386153c814c0e10c5e10c92174821",
        ["教"] = "18c4250c4209561099e119c4131c4149ce1021616a0430a541029610adc10b04123061530840b421234410390103d21240414c0c1144813c4816c461148614484174821",
        ["散"] = "10c4228c4250c4201581098e1498e211c4129c41021626a0430a9410ace352ca1530820b841338415b8610bce253c814c0a10c44334521248e16c86124c614cc2174c21",
        ["文"] = "38c420160219c6251c622244152441228624a86142c612b0c1334812b8c11bd410c0c14c0c10c4815c4810c8416c841",
        ["斥"] = "48ca1111a11156111842121c2128434a8422ac412b0c10b463334c1438e14bcc1040624c0436c04114821",
        ["新"] = "18c4160c6119061490e101501494a1098e14984311c2129c61120412a0410260202d014ac4562c690b0e303d01040c13c0811c46144441148813c86114c6144c41",
        ["方"] = "38c423946101a022206222942230425b0661b862140620c8613c8c204c610d041",
        ["无"] = "091c2318630260232c412b0a223862438436bc41140816c0620c4814446104881448e10cc414ccc1",
        ["时"] = "60c5170c2f0904f190422904f398a279822424231a8423a8214a82452c245b4211c0424c862",
        ["明"] = "4102f4902b51062690307102f0944d194222146c520621a822530623b8271bc22644233482254842",
        ["星"] = "1118311c6161c4112182128613a86112da10b1c1034613b4610b9c11bd613c061046010c9e1",
        ["显"] = "11182118416184111d82124416244112982130212b0454b0456b0210b42113443634437342123c215bc211c0216402104602",
        ["晶"] = "11182118416184111d821244162441129820b1c40c0412c0c16c0410c5c2",
        ["暂"] = "10c4160c61011e101561098414190109dc10a0c1420416204402541028e1428411ac614ac2113586",
        ["暗"] = "48c2a50c440944d194222144d314213944e614286942e714233242a524447242a7a4221a8224b8821bc224c482",
        ["暴"] = "1118111461594611198111c4161c4112181224614a4610a9c122c614ac61032011b46153461138e15388103e010c1c1144e15c4612c88134c41",
        ["更"] = "01201095c111982120413a041620411258212c413ac4162c41131821b8413b841638411bcc1240e10c5e10c881448e1",
        ["最"] = "1118111461594611198111c4161c411218102a020b1c10b461334414b4c10b8e14b8416b8410bc6233c424bca154081045e10c8e14c8416488174c21",
        ["有"] = "28c620160221c411a04c2a0e26204c124210a84202c222ace20b0212b8e24c862",
        ["未"] = "38c43099c23a04202a0233081234e11b8613b8455386113c615bc8104081640810c4416c441",
        ["本"] = "38c43099c2320812a4c1229011ac613ac4352c61130615b0610b4616346103a010bc2123d016bc413c044",
        ["机"] = "10c513902f4102c490425905001842218420a826228232ac2232c210342333826738267b8252c4226c423",
        ["权"] = "10c50310223902741029490826902771025018422184231c2161c264a4280a825228235a8272ac2252c250302343824638243bc236bc2334023740232c4217c421",
        ["杆"] = "10c6339102018c25184412061124810a9e2030e153047034a113865",
        ["条"] = "20c6119161095a109841218615186109c2129ce122101026010a8a1528a10ac413ac4162c610b1c2238213b844538611bc615bc6114061640610c4616c46104861248a1748210cc212cc61",
        ["板"] = "10c5058c6370c223102e3902c41062790210184221842420a26a026720240a825228232ac2242c214ac2352c2762c27030235b4242bc246bc24440234c02274023244213c421",
        ["极"] = "10c50310223902c4102949042590476902401842218420a426224244a4256a426724242a823328280302353026630265b4242bc24440234c0226c02274023244213c4217c421",
        ["柄"] = "10c51310624902c5102a5902b6108201c4221c423204c42022620226a04c0a824228232ac22030234342363423548215c842",
        ["染"] = "08c4138c6111061390410144119541018812990111c2139c4159c431a04132061720421246132441028812a8615a8a10ac212ac8162c61032022b8c11bc613bc4453c61140615c08104481644810c82174821",
        ["查"] = "38c42095c211d61020a13a0415a0a10a5c11298112c4162c4113182138416384113d8204601049e1",
        ["栅"] = "10c442914229841418846984401ce2124412a4410a9e2030822b046430866b0460382113844149a114c412cc213cc4154c2164c41",
        ["标"] = "10c5031122018422182229824320624a04b5a02a620820a4242242302c232ac2132c253ac2462c226ac25730252b8227bc213c442",
        ["栏"] = "10c7138c4168c213902141043610437102101842298225982131d420a8222ac21030432b14234542",
        ["核"] = "10c4348c41490613154101a0101cc139c61120413a0415a0410a481325010a9c102ca142d01030823b08163061334815b461138452b8815386133c214bca13c08164061344616c4613484174821",
        ["根"] = "10c503104f410a26904b018422184241ca20a42222821428a202c4322c424b0422b4215b421538646bc2444021444427444174821",
        ["格"] = "10c5140c2948c2439025514426142f69424714230184221842318234a0245a0240a42552422228236a82a2ac2232c4972c297ac2203023434274b4624c462",
        ["框"] = "10c503104f410e279021018422184241c6259c4969c420a42522823428214a8426a84202c232ac21438626b84244502",
        ["档"] = "1105049067314233942669423714226182101c4221c4241c2432422624226a44b0a824228232ac2203023334e22c502",
        ["桥"] = "10c4358c8131121314e1018a14986101e0112041321410a482424a13a8615a86102d2162c81031415b08103421134613b4615b466138453b842340612c46134821",
        ["械"] = "10c5150c2758c3060c3168c257102401842218423182d398224184e798220a42622423724242a82a6a825030233b0225302273c257bc24540246c42324821",
        ["检"] = "10c4348c6141081414a1018c1398615986101d2161c61120412a1610a481325210a8a14a84402cc16ac41030822b06163062334411384533861538823bc415c0612c562",
        ["模"] = "1104f3904161041294213154201c4221c42320243a1050a8242282122c42030234b4412b9427b8213c0424c0215c021640422c44174441348416c841",
        ["橙"] = "10c5150c4168c22291027142231821418615986401c4221c4131c6349c2122021720232a4227a4210a82422823328e36ac23030233344163421339023c0425c0422c9427c821",
        ["次"] = "390410944131461098613194109de1120c14a0426a0412a441624611a8214286212c6113041430810b4613b4c103861338615b8610bc412bc6163c6124061640812c42174421",
        ["正"] = "091c23986141c4312069428e24304504602",
        ["武"] = "490235102c5902e6902309502614217142502142620427a0222ac480b0673b0424b02163825738257bc23240233c02344042044226c422",
        ["段"] = "21045310220946d4144c514426144931c223a42172442228825284272c22234625344103822538636bc21340416c0427c0213c441",
        ["殿"] = "0904e190c25106269046398415184119d0259c217a0224a441228871ac2142c214acc24b4416b4411b821438215388473821040221c0224402174023244213c4617c4210c8214c821",
        ["气"] = "19041115a209c61021c102461225410a82112d625b44473c425c4a164861",
        ["氧"] = "11061115a10986109da10a5a21ac413ac415ac610b1a12b4415b4610b9a12bc4163c81042010c541644812c8416c841",
        ["水"] = "3902e4102d498256982309c6221c2629c2459c2661c2371c21520241a82462c24130236b023034220b4237342323c2333c232c022",
        ["汐"] = "11022410440942119442398245186269826718247982209c2331c2402021120432a4236242522821428234a8273ac2152c255ac24130271b0240b825438233bc232c0430442124421",
        ["池"] = "09022110234904b194222942d3144e59843698287182741c220a0232202202421124231a8215b02163022134261b424738240bc246bc247bc22444a2",
        ["法"] = "090424904319423118212182129d420a023024211242b4a4421a82122d821b0253b4434b4215b8430bc2533c216bc222c06174021245812c8a16c841",
        ["泡"] = "090423102f3902519422214212982c41823498285182959842698297182d21c230a02302421124231a8213b04263023134261b4245b4220bc247bc223c0236c023444a2",
        ["注"] = "09041490410946149461119a119c2129d410a0414a0630a461128412ad42130424b4640b8620c04324582",
        ["活"] = "08c2210c2350c2b58c8219023290824902a2142109c23020211202c220a25a0a21a4282b0483b0425b0426b0480bc253c4c2",
        ["流"] = "08c2240c421102151021115a209c4231c6161c211a0212a0675a0611242122421424e27a82112c426ac41430485b0470b4471b422738442bc432442104821248426c84264c21",
        ["测"] = "09022110286904f1942221449314624942909c2359c4902021320491a821134261b4230bc242bc2343c234c02324422544215c442",
        ["浮"] = "08c2150ca209042210c21942269421118213182441842618447182129c220a0423a0214a0425a0211a421128212a92213021530810b4471b4224b461239824c04204821348a2",
        ["涌"] = "08c221102129142114423182139844598446982149c4d0a0422a04c6a04b1a421128213ac425ac42130211b0230b4473b8425b842048215c8426cc21",
        ["深"] = "08c41091c11144129541398415984109c2131c6159c61020612a061620610a4612a4414a4416a441129c112c432ad613b0a13b4c10b861338414b845638410bc422bc4163c61240616c061044612c421744210c841",
        ["混"] = "08c2228c5038cc268c4b1102319422398c209c2302021120231a4213a8424a8275284962824130271b0230b4263b8254382473c247c022044212442164442",
        ["渊"] = "04421090220a0220b027110231242213026194211c0222102f2902d3182133822398233a8213b42341c22428254904e59c225a8415b02361822638216904f",
        ["渲"] = "49041095e1098c16986121c6139d0279c210a0212a021024210a4622a864428816286443081134442b9420bc241442224981",
        ["游"] = "08c2210c2328c2230c2850c2758c241902139024614822182e2982c4184209c2302021120235a0226202c6a02b720231a4213a42b4242a0b427134264b462734421b8211c4215c423048223482254822",
        ["源"] = "08c2210c2319022210212902f3102d39042490295104f610820982401c2111c2439c2541c2b61c661a42113027230281b4220b8253b8234b821638226b82373c237c0214c4221c821",
        ["满"] = "08c4130c6158c4109021111c209c2121d8202081124213a4465a421624232286a4a822528466a849130424b422634230b8461b8223bc224c041544215c8426cc21",
        ["演"] = "0904149041095e1119c121d810a0212a1210248132501128212a943130422b4424b4426b4420b8622bd420c043244a15c4a1248616c841",
        ["潜"] = "08c4130c4158c41091c11144129481514a12196109c2121ca151ca1020612a081520810a5616a4411288142821528216a86122d61130422b1212b441634410b8622b9220c0432c041640412c522",
        ["潮"] = "0902231025390265102f5902d610216904f11422194212144241422494210a023220272a02a420270242112423624211a82132c410b4261342563421338451c041440214c0220442164821",
        ["激"] = "0902211023310445902b6102519421214262942e4142e4942651c2469c2c71c2779c220a023024211242b1a821328460b0281b0424b02763026240245c02374024544237c422048211c82134842",
        ["火"] = "38c4a118246982309c2219c2561c2371c21320275a02322422524214a8252b02453423238235b8231bc2363c230c0436c04304421",
        ["点"] = "38c47494e21202b1a029220624a06262046231020bc252bc2433c254bc4563c226bc254402174024048213c8225c821",
        ["熵"] = "1102e1902c4904329423314223942e4142d5944c6942371422794210182509826218244a02a2a44a524226a44a53422238230bc2454021044215c841",
        ["版"] = "0902f1102e2104761043710223942e4142d49462794214a0225202a5a0426a02a720251a422324224ac221b022230475b045340224c02374023044217c421",
        ["牌"] = "090301102e21047490235102a394284142c5942f61422694484a022620221a422324224ac2662c291b022230483b82333c2253c226bc6204422",
        ["狂"] = "08c2720c24010211102529021310624906f610621942f020212202b328626286212c230b024038212bc212c42134462644820c842",
        ["狼"] = "09026210234904201421114251942e294213144e4142159421614226942d7142a02022420a22242912c2342c214ac2352c275ac2662c210b0230342263824440234c022740237c0212c4210c841",
        ["猛"] = "0902621023310213910211448294215188149c642a0816208102421228233a8213ac810b02403422134211b5821bc8243c425bc226bc42145a20c8217c821",
        ["王"] = "091c239844129823b04504602",
        ["玩"] = "010c23910211843321410a5e10a8a13a8635a84812c443b44213ce173c4304121044812c461248615c8822cc41",
        ["环"] = "011e2118444984242061424a1028c23a8e21304333121334414b4666b4412b8616b86113ca173c21040c1044a1",
        ["球"] = "48c5158c3060c2268c25010421104f2104271028318626182279822324223a4236a4287a42102842228424282162c25430233b4233382373c240c023240232c022044227c4213c842",
        ["理"] = "011e21184331841498616984131d22025024a4626a44212c4432d224b461339210bc612bd41040c14c061046012c961",
        ["生"] = "38c631904111461119a109dc10a0613a063024610a8221ad823b4640c5e2",
        ["用"] = "1102f1902d210623906f510426104f7102e220625204223062530420b42554442",
        ["由"] = "3904f09c6d21c6249c6261c6d230624b062244624c462",
        ["电"] = "30c6f0944b19462494626144a1a4624a4621b4624b4626bc624c4c23c841",
        ["甸"] = "18c2f20c43310e2690307102f1142d09c2321c4231c4a41c2249c4a59c290202122c4242c2223c4243c2264423448214c862",
        ["界"] = "110482106239048490626102b690287102721c6249c62228282a827328244a869134426b4427b421038210b8221c02314422",
        ["的"] = "18c4550c454902b1142f0982e2986e618226982e7182d41c241ac4243021530245b4221c442644234c862",
        ["直"] = "38c4101021091c2790213984111d82124486244822901231012390104602",
        ["看"] = "091c329c61022010a5c1129810ada1031c10b4211b441634411b9611bc4263c421c562",
        ["瞬"] = "50ca10904f191811942121423314434142149442598216984141c2151c2161c411a1a2228282a86162849728423ac6452c215ac261b02233021730212b442538232bc213bc4273c421c0222c46134821",
        ["石"] = "091e2298433982121c221a46b12824328c26284a0b023344c2",
        ["矿"] = "01041110442106151042614213984b498c2798210a04a1a0232244802c2233c231c0222c4213c422",
        ["码"] = "011c2118446184539c660a4210a8c952c626ac48030223bca2644214c8826cc21",
        ["砖"] = "48c4258c21010e239504118221982531c2279c220a04a224493a46202c223ad023b42263461438425b8446b8211bc2253c224c0216c42264821",
        ["砝"] = "51042014c1098a13990211c410a062520430a8a102e0103062230443b101434610b843438415b8613bc6163c62240a10c5e10c841348a16c841",
        ["破"] = "50c4801021090221102e19027210423142e3942d4144261422694437942209c2b22448424244a426624226a426724240282253026630265b4241bc22440436c0437c421",
        ["础"] = "50c5001021090221102f19027210423142139446694460a02b2244a4a4226242202823330476b0671c0224444264422",
        ["确"] = "40c4101021090a2390e21182219825318415986129c2131c8251c4d61c2269c4d0a04a224880282342c4262c221bc2243c4263c22344422c8216482234c21",
        ["碎"] = "48c2150c4401421094221142e19426214c2614820a02b420446204402423224493a4245a42b5282a7282332c217ac2133882638821bc22",
        ["碑"] = "49023510295902f094221142e194272142229421314273944b61422694484a026620210a4292284802c2362c2833c214bc2153c226bc611c022",
        ["碰"] = "40c2160c42010c2390214104f710215944e694211184131842518226986209c4c1a4222244a324217244202823328446ac443b8211c02234442544226c462",
        ["示"] = "11182026023ac671b0415b042134625b8610bc6163c62040610c4416c461248a26c841",
        ["神"] = "10c4348c7121021018c23184b41822618226984b1a0411244b2242142822628220ac2122c2103042230424382263822",
        ["离"] = "390410160211c4229c4149c4161c63320811252112881528a112da1131810b5c20bc4123c614bc416bc420c1610c4432456124821548a15cc61",
        ["种"] = "18c5028c2250c5001021090221102f3984949822618226986901c4229c422ac230b024330224b0226302203822",
        ["秒"] = "18c6148c6b010421106f2904161442398447182769c22020422a0427a021328426a8240ac2403022630232b4212b8425b82253c224404234442",
        ["秘"] = "18c3120c4248c310102109022110305102361047594214182d31c2839c2602042220425a025720257a8230ac2522c4352c24034236b8253bc2373c2234023640242c42154842",
        ["积"] = "18c61010c1391020948111861398416984501d22124623a4420aca13ad01031e1034c11386543841638213bc615bc6134062640616c461348416c841",
        ["移"] = "28c2248c2f50c241106f4102b0142109422394235942261426694257142331823020422a0225a026524290ac2532c4203023630256b024730237b022338425bc222c42134462",
        ["稳"] = "18c6140c41010c13906109481394e1118623190131c4159c61021e212861329210aca16ac410b1c1034a1335210b8813b8a16b84213d41141026408214862448a1748414cc61",
        ["空"] = "38c420160201c6129c2149c4169c61220614a0611248152481028815a8810ade11b1813b44404602",
        ["穿"] = "38c420160201c6121c6149ce1120814a0a10a5c212c4152c41131c2338c123c8153c41140a14c061044a13c4a10c8413c881",
        ["立"] = "38c4331021099c21a4425a444128216a8211ac2222c45530225b422338214b8434402104602",
        ["竖"] = "20c460904639102398e141ca1420c122561228413a842628610b1c1135a11b8625386153c41240414c06104602",
        ["站"] = "18c4350c4a1102101902618822a0430a44522c4832c223ac6962c226ac491b023138210c063340220442254462",
        ["竞"] = "30c6139041095c221c4151c410220212d82134416344113982240614c042740411c4616c461048a14c8c10cc6154ca1",
        ["端"] = "10c2148c640906131043690431144201de202442325411a9810ac854ac4133122338825b8841410104541048613484164862",
        ["符"] = "10c2618c2420c2548c2650c2458c2629425314426142f69462098244182402021320216a0211a44b1282a6a8292ac2232c243ac2542c8272c420b02403422438235c423448214c842",
        ["第"] = "10c6148c61110c1490e1095c10186129841418416184109dc1121a13a44162461129a20b0613b0410b5c223ca16bc42140813c04304481544a10c84154881",
        ["笼"] = "1904149061114c1494c1098a1398e109c4121c4141c4161c410a0212a042520416a021524610a9c122cc162c4223042430425b4611b861438a17382113c613bca173c410c12174021045416c4410c841448c1",
        ["等"] = "10c6250c4149061095e1019e109c2121c4141c4161c213a0410a5c202e020b5c21bc6153c4324061244413c8a2",
        ["简"] = "10c6148c41090e1490e1015e109821398214184259821618421a042320c4620226a04b0a8492a8222b046530473b4623c062648215cc61",
        ["管"] = "10c6150c41091e1015e10982121841398616184109dc21258212c4162c41131811356113982140416404114582",
        ["素"] = "38c41091c311d81022010a5c1128815286112d412b0a11b4a1534610b9c113c813bc616bc41240213c0425c021144615c461048812c882648610cc2174c21",
        ["索"] = "38c41091c40a0c16a0421a5211a94122d61130c15b06113581139411bc413bc4353c610c06164061044616c4610c8212c881748212cc61",
        ["紫"] = "20c6348c420904369021494c1219217182109d4171c41021014a0c1024812a461524a11a8814a86112d01130c153041135811b8413b8436b8411bc615bc216bc2114061540810c4412c482644610c8216c841",
        ["红"] = "18c2520c231102f31062490235104f6106209c2429c242202432021024211a42a0b4262344224042044223448264482",
        ["级"] = "10c2f18c2321021310223902c4102849042590466902309824218252982331c21020221a02a4a0256a0267202532c2752c2762c260b023230262b022034215b4242bc246bc2304042440234c022740233c4217c421",
        ["线"] = "18c4140c4458c4111061590611144161441098616186109c4121d6102161024c142501128623294132ca16ac210b0614b041630610b4a14b4a1038c14b8810bca14bc6173c21040c13c0a16c061045e1348415c881",
        ["组"] = "18c2420c221102f3904f490626106f09824298233182221c24020211a02a4a0620b023230464b0620342104043344224c4627c422",
        ["经"] = "18c421102f3112219422098215986101c4321c4351c631a027320214a0213a4626a44222821328227a8213ac2172c210b024331222344203821538431c06204442345421c821",
        ["继"] = "10c4258c42290a2710210946159481098412196101de1021015a041125a20ac622ac6252c814b0c1035415b4a10b8e15b8427382113cc2046010486134941",
        ["绪"] = "18c4140c6211061710211144131521098612994109c4121c4141c6161c410206122181025e1128624286132d210b1c10b501634610b8613b9020c0a13c04164061044c13c50204861",
        ["续"] = "10c4248c6131121095c109841218414986101e01020a132141024813a441524617244112841428e10ac4132c4152c420b0813b041036010b8413394113c8143ca1041415c061044612c4816c4613482174821",
        ["维"] = "10c4338c4358c215106159441098422198121d61021215a041025e10a8612a94112ce15ac420b08233061335220b84133c615bc420c10104601048813494134c61",
        ["绿"] = "10c4331102098426184121c6139ce2020a32a021624236a4292a8824a8687284212c410b06333041730222342263424438212bc6173c2304082240217c0213c882",
        ["编"] = "10c4348c42295420986109c4121c6169c41021e2128422a9420b0e24b0225b08203861239610bdc1041024c0225c082248213484164862",
        ["置"] = "091c109461294424944261461098416984109dc132061026010a9c112d83138416384113d811404164041046010c9c1",
        ["美"] = "20c4150c412106149061095e1099c139c41121a1125813a84102e023b44103a010bdc12c0c1144a14c481048c1548c10cc6164c61",
        ["翠"] = "091c1094e1494c11186131841498616984111cc149cc10a081320c16a0410a5c222c4152c411b061530610b5c10b8612b841438616386113c213bc616bc21042010c5c13c841",
        ["翻"] = "30c2809030110271904f290213902341042510305902f610226905041c4361c23020212a0233a02c02c214ac2362c24130282b02333028430232c422448214c82264822",
        ["者"] = "30c4269021095c11198131c4159c41022022a8a112d81031c10b4816344113982140616404114582",
        ["而"] = "091c131461318420a1c10a44a2a4494a4496a4495c861",
        ["联"] = "410234902669026014220944c194222146e61425714215182159c281a0223a04252028720223ac424ac2762c266ac621b02503c2243c246bc23740233c4227c421",
        ["背"] = "2904641024490265102d6902371027094825944279c226a02b5a44b12c4922cc644862",
        ["能"] = "190282102249026510271142f694423182e5984209c2d29c2539c2202021220246a0435a4427a4213a8294b027530286b023730221b464634225b822740246c4237c421248425c842",
        ["脚"] = "38c2f40c2c090301102d1902221030590506902d7102c29842498421a0222a8424a8421b022334264b4252bc2453c2344022044221c42314821",
        ["自"] = "30c621144f215026146f225022350224502",
        ["至"] = "091c2218815184121c6151c611208152081125a23ac426ac410b5c23bc4204602",
        ["艇"] = "10c611104169041095e1099a109ca341c4161c423a042524a10a8412296102d4262c430b5210b8a23b9220c021240413c081044412458104901548a11cc4134c21",
        ["色"] = "20c612110119521118614986109c6149c41021c10a5a1128423a842628421318213842738216bc61140616c041145a11c961",
        ["节"] = "20c6248c620160221c6149c610a5c222c6962c61630435bc61440c1444a1",
        ["花"] = "20c4250c420160221c4151c41224424244a6a4421a8216282312c696ac210b02453042034223b8215382133c4273c212c0226c0623442154421548a24cc21",
        ["英"] = "20c4250c420160221c4151c413a0411258212c423ac425ac62036022bcc11c0814c0810c4a1544a10c86164861",
        ["草"] = "21061490610160221c6149c611218413041630411358203e023c443",
        ["获"] = "21061510410160211c2129c2151c410a0c1124814a4a1128614a8c102ca132d410b0211b1a1134814b4610b8a1438a103c6123c413bc615bc610c021240c1640620c5010c8813c8216c841",
        ["菜"] = "21061510410160249cc10a1c10a5215a462128413a84102e022b4c11b8613b8455384113c615bc6104081640810c4216c441",
        ["落"] = "2106149061095c27942109c4121ca10a02112044321032a4230a8222282142c8262c21130213b0212b4815b46113822239821bc230c0442c041640412c522048212cc41",
        ["蓄"] = "20c4250c4201601018e1498e111d622a4a15a4411a8a15a8810adc11302113581138413b8416384113d81140413c04164041145811484164841",
        ["藏"] = "20c6148c4101202098415984c7182709cc839c6551c2369c2279c216a82502c2252c243b0214b0223b822438450bc231bc830402154022740213c4226c4621c82134821648216cc41",
        ["行"] = "20c23190212902139102094620182109c4121c210a0211a062325421286a0ac245ac48030223c821448625cc21",
        ["补"] = "10c2218c3048c702102f01862298233182262023124253a4226a4230a824328257282302c232ac227ac213b422",
        ["裂"] = "09161690460950151444118e109d010a0211a041320611a4a112881528a112c413ac4152c810320223861438416384113c814bca1041a10c441244a15c4a1248616c841",
        ["要"] = "01201095c1298414984109dc20a4412a4414a4416a4410a9c2032021b861538411bd212c0c11c5410c8c15c8810cc616cc21",
        ["观"] = "3106a490826904a014822142c2942551c2b59c2d0a023124281a4264a428634270b8252b82343c2373c25040223c0237c022344236c4232c821",
        ["规"] = "10c2f18c2d3104b4102e490826902a7102f018422184251c2b59c254a0290284222842234235b426634212b8240bc247bc22340436404304421",
        ["览"] = "20c4448c410904541102398c121ca259c61620212248112982130445b0633b4413386133c8173c212c0a17404114481444416c461048a1448e20cc41",
        ["角"] = "2102c290431942d39442494651182e09c23020212a0423a04c6204c2ac424ac622b8424b8620c0234c82154842",
        ["解"] = "10c4220c21410e20948c2944201822498426984229c2231c4b420e1424415a4612ac2242c435ac48530226b0422b82243c626bc62040220c4221c4612c841",
        ["触"] = "10c2e18c2358c3060c2f2102e29025310300942f0182241848518226982c7182e19c2b39c2c2a822530222b8225402304422444427c4232c822",
        ["言"] = "38c4139061016021218212d8213982140416404114582",
        ["警"] = "1104129041510410160109861498c109da11202122141124c14a4c13a8816a84102e011358113d81140416404114581148415c861",
        ["计"] = "10c2348c700902119023214212a08262082024421242a1a4292b42323823",
        ["认"] = "10c2348c2c50c2a090211902321421020421202b1a02a5a028428262b02363025234233b8246b82433c242c022740230c421",
        ["让"] = "10c2318c2548c4f214225a08202442124492b42423823340625c0a2",
        ["设"] = "10c2109061311021144111861318625986219c212a0615a0a10248232421624612a94212c433304163041334615b461138613b8c113c8143c810c1a1145015c4a12c8416c841",
        ["试"] = "090231102f5102a5902e6102269025194227142421cc261c2c79c22020220a02a1a0292a822328484284223823738257b82343c234bc222c0226c023",
        ["语"] = "08c410906229142118413986129d4132121024823a442624620ade10b0632b161335220bc8233c426bc420c461345221482134c416cc41",
        ["误"] = "10c21090612914211441298616984129d4132121024822a5420ac634ac412b1620b883438a13bc615bc4134061640611442124481644812c84174821",
        ["说"] = "10c2438c3060c3168c22090221902d310214102559025218215182329c4649c2269c46020220a0291202a42c274ac2252c285ac2923423738267bc23340242c4236c42324821",
        ["请"] = "08c4248c420946129561118424186129d414206102601028810ac662ad432b861638612bd412c061640620c4e24c8a10cc612cc4154c6115021",
        ["调"] = "09042291026904f1944111821298444984439c4159c41020220a049420215a0212a8e4628211b4411b8c2538434bc21240443c0610c4211c8215c8426cc21",
        ["谜"] = "09042210415106221461414217142109861298414190111c4129c2141ce15208102461225810a84422861428e12ac424ac81430c12b5410b9e10bcc243c2153c6273c210c5c1248213c921",
        ["败"] = "48c42090e2494e1098423194131c8269c420a086324a2624616284232c434ac414b0a1534620b8a113ca14bca10c1c104461344816c4610c8214482174821",
        ["资"] = "08c4130c410906129141115a129841418616984219c2129c2141c810a081320c1025215a4610a8212a8416288112da113181134433b4426344333c812c1211c4814c4a1048c15c8810cc616cc41",
        ["走"] = "39042119823a0420a9e10adc1134633b5023bc620c0a1046010c8212c941",
        ["起"] = "18c2820c50410a26904609442314424a04b5a04202462324620b02813026330426b027730247b4211bc235bc440442234462744227c421",
        ["趁"] = "1904149081094c1414a1099216186119c4239c4159ca13a0215206172021024e142461624210a8c1428415a8610ac4422c4152c6172c2123063430816b0614344163461538810bca243ca13c08104541644610c8211c9a1",
        ["跃"] = "58c2b60c2368c42090451904229045390625102b19c4a3a462624286a4620a828128272ac424b0256b8242bc4243c23040223c023740237c421",
        ["路"] = "48c42090c241021414e2098442188241c4261c4271c211a04b2a042520214a483428216a8210ac2832c626ac497ac212b0223b46753462140232c04204422544622c821",
        ["跳"] = "40c3048c2d58c5109046190222102e2902631424714233982369824798211a02a0ac483ac296ac232b02233023730287b425044222c421344226c423",
        ["踏"] = "50c2a58c2709046190222102f2902671023314223942e414254942369425618231a02b324224a4247242a7a4210ac2842c285ac426ac282b0424b882140232c042044224c482",
        ["踩"] = "58c81091c1095210984221842498426984239c210a0a23a04252081624411a8410ac8152c410b1e10b5c10b881438c10bdc104101540436c061044413442174421",
        ["躲"] = "1904341027490255104261046094291142c2942e3182c1a021220243a023724411a821528493b021430254b024630246b061034211b423234226b8233bc2373c23040427c0211c442",
        ["车"] = "28c6129041095c219c611a0413a06212461129823b06203a023c064",
        ["轨"] = "10c4340c4e01822098481988232042520225a04c1a84b02c232b044138217384503c623bc26444236c4233482274c21",
        ["转"] = "1104249062019e20a0414a0410a4813a522028a102ce242d021b4416b441038e26386143c415bc611c043440a15448164841",
        ["轻"] = "10c4239101015e1018e15986109c8451c614a0813a501328816288102c411ac413ac2172c21031e1034c13b5011b8415384303ce21c44334542",
        ["载"] = "20c4148c4160c42091426944121841498416982101e021a4424a4626a44202dc10b101530810b44123441534620b9010bd8173c212412174041045415c4a10c8a15c88164c61",
        ["辑"] = "11026190243904f490826905001822098272186249c6561c281a44b324227a4220282312c222ac224b46103c622bc2233c247bc224c02354062",
        ["输"] = "10c2718c2148c3150c2358c260902941027610250142219442294236942f3184e7182e51c2c79c211a04c028235a84712c222ac224302203c622bc2243c22448225c842",
        ["达"] = "08c4140c63090611144229942020824206212845428813acc133061530612b4815b4612b861638610bc6133c216bc21040c1046010c8212c941",
        ["过"] = "08c4158c43090621184129962320215a047024822a4613284112c4532c613b0423bcc1040a144081046010c82124961",
        ["返"] = "10c2150ca1090622914129501118c111c4129d42024822a4a26246212c422ac424aca2134a14b48113881438c113c412bc213bc6263c610c0816c041044c13c42174421048411c9a10cc212cd41",
        ["还"] = "08c422914209461118614186211c413a0c2024823290112c412ac614ac4562c61130c16b061134a173421138422b8210c0a10460104841249610cc21",
        ["进"] = "08c4238c4358c430946111841299423a0435a0430248212dc213443334615b444338412bc610c081340410460104841249610cc21",
        ["连"] = "10c2140c41090623906129541119a111c4131c61320414a062024822a4612a94212c454b0612b5624bc610c081046010c841249610cc21",
        ["迟"] = "08c42311220946111861318436984311c41024823252212c4332c4152c212b0624b0814b4a1138a15b8a113c4133c2163c610c0a16c061045e104841248c10cc21",
        ["追"] = "08c2310c2540c4450c21194232944e3942251442614286942e02442124493a4a472c283bcc40c02424023044227c421",
        ["退"] = "08c41090622912211841298416184129d2402082128452ac424ac4162c614b0a12b5212b8a1638610bce16bc210420104441245610c821",
        ["选"] = "11021310424904209461119a111c4129d414a041024822a56212c453ac4152c43330626b4412b861538a133c215bc810c0810c5e10c82124961",
        ["透"] = "08c4150c810906229121314a11184129942320414a081024812a4614a44162441028e16a86112d6172c2113044331213b4416b442338412bc6153c810c0c15c0410460104841249610cc21",
        ["逐"] = "08c42291420946111842398616982131c8161c61220814a04162041024822a421424a1328615286112cc14ac81130422b021430e133461534426b461138c17382113c813bca10c0813c0810460104841249610cc21",
        ["递"] = "08c2310c2530c4460c2419023410235902321421294224944e694452a025320273a0425a04202442124493ac2442c235ac426ac2572c242b8225b8420c02424023044222c4825c4a2",
        ["通"] = "08c41090622914211841398c129d440248212c452ac414ac416ac412b1422b8424b8416b8414bca10c0810460104841249610cc21",
        ["速"] = "08c4148c41090622914411841020822a0424a0426a042128452a9423b081334e12b8614b842638610bc612bc4173c21040a1044411c5a10c8212c941",
        ["逻"] = "08c432914219421118422984241882698422a0223212402442124492ac232302133021630413b4415b4413b821438625b8210c0243c06104422245627c421",
        ["道"] = "0904131041590420946131461118212196129d43024822a8416a84112c452ad422b442634616b8412bd410c1a10460104841249610cc21",
        ["避"] = "09042210c16104121581118a2418e141c8169c412216102601028c1528c112d0162c41131c1134a2434e1438416384213d010c1210460104841249610cc21",
        ["部"] = "18c6449070610226902e7102579022094221142f3144f414220a0211a0262a02662024028220a82a228244282272c277b424640221c462",
        ["配"] = "010621902a2102229029310e26904809c4d21c2231c2239c2d4a8295282a5a84232c231bc8473c257c0225c4236c42364822",
        ["重"] = "40ce1091a13944101a0109dc112181124413a441624411298112c423ac4262c42135813b8410bdc13c041046010c9c1",
        ["量"] = "1118111441614411198111c4161c411218102a010ac613ac4162c4113181134423b442634420bdc13c04104601",
        ["鉴"] = "090452106241061415012196121ca159c61220c1620212a4c1128a14a8a102e010b0412b0c16b0413b441139821c0413c0415c0410c5c2",
        ["铁"] = "10c4250c4339042094a23990101c6131d2102102520421284232942030c24b082138412b821438c113c813bc6163c41141016406114441344616c461148213c82174821",
        ["锁"] = "10c4248c62310426904109461494c1099616982109ca139c2149c610206132121025e1028a1328626a84512c4152c410318213842338c133ce1140813c0e11450164481148613484174821",
        ["错"] = "10c4240c4260c42095c209c4141c4161c41022021284832c684ac826ac4803042230222b0254b88223c234c48214821",
        ["键"] = "10c2450c4d0902e29022310273902419442414214942a6146a0182329c2441c2579c211202b1a0423a42902c221ac422b02833026434211bc2323c25440224c023544a27c421",
        ["长"] = "10c6660c2159061514614188139c81320610260212c6442c41430614b4613b8415388113ce15bca1140c16c0411c441",
        ["门"] = "18c4119061391020944f214426984b64461448e14cca1",
        ["闭"] = "18c41190623910209849218416984349c4222561229016a8483ac81330a12b4614b443238610bca10c081440610c443344a13c90154c81",
        ["间"] = "18c2220c2329022390c2690307102f0944f21c6b39c4249c4a59c293ac423bc424c82154862",
        ["阀"] = "18c43390c26904f294220984e218214182129c6241c4a51c42224493a4245a4421a8233282252821534473b82333c2163c22648226cc21",
        ["阶"] = "48c2550c2358c2409050190222102d290263102241424614246982e39c2c1a02432023720237a022428284a8255a84a2ac261bc22344232c821",
        ["陆"] = "50c5009050190222102c2902431482614621a02332882628822ac24334466b4471b8224444264422",
        ["险"] = "48c62090a2414a10984121841398615986109d0161c610a1e10a482325214a8430ace16ac410b0422308163061234e1634410b8a13b842538820bc810c0435c0612c562",
        ["随"] = "30c4458c4109050190222102d2902251041414224944f594446944c7942119c25420232a4223244a5a8422b0245b4421bc225c0412c4234442364441248215c8827c821",
        ["隐"] = "40c41090a239061394e1098422194121c8159c410a1c10a482325220aca16ac420b04323041235620bd22640610c4432c4414444164481449014cc81",
        ["集"] = "18c4138c411106139061095c1018813986101dc10a1c1124423a46212da2036010b9c123ca153c41140613c0435c06104481644810c8416c841",
        ["雷"] = "091c111581099c20a0a13a043520a1128815288113184140413c0416404114582",
        ["需"] = "091c111581099c20a0a13a043520a11288152881032010b5c1139a2140442c0424c04264061644415c862",
        ["霸"] = "08dc139041095c109841398416984109dc112441324214a4475a4426a449028210a8e5428225b0415b8411bc6404061340213c0625c442448416c821",
        ["青"] = "38c41090a131085510a1098a1518a1020c1520c11298213048630472350123d015c0214c86264c21",
        ["非"] = "28c5148c71014a2614820a88262862038a263882",
        ["面"] = "012023186109dc20a4482a4484a4486a4483a8423b4420c5c20cc416cc41",
        ["页"] = "012023186111d8212445624463a84333461338a12bd21140a1540810c4a1644810c8616c841",
        ["顶"] = "012021186a4984131d22324456a4454ac6443ca1140413c0e1044822c481644813484174821",
        ["顺"] = "0902f1102c2904f3906251045610821944d41c4861c2269c485a827628245342563c22040224c0236c022740233c421444227c421",
        ["预"] = "0120209821218415184109ca139d0212061025226a4465284412c462ac822b4213b4413b8a14bc81440e104482344816c4613c84174821",
        ["领"] = "18c411108139121115c109841298415184101c8129d41020a13a1010a4211a4413a4426a446528440ad02234413b4410b8a13b8a10bc814bc8114061440e11c4e164481248213c84174821",
        ["题"] = "091e1094c2414e15184109c4129c4141ce20a0c2424415a4226a444029410acc142c820b0a10b4c2534614b8c10bca13bc8163c81040c13c0617402104441245810c82134921",
        ["首"] = "20c4450c4431026490230148239445614821204c220424a0626204c22d022390224502",
        ["高"] = "390410160111d81120615a061125810ac481ad416ac471b021234653b461534464b8213c061644226c821",
        ["鼠"] = "20c620904f1902141023490646102f6903019862318211a423224443244b424234a4445a4271b82123842438214b842740241c4422c421444234c4425c4217c422",
        ["龙"] = "20c4450c2149061514615984101e0222443424446a82162c611b0615b0611b442434a1438617382113d0273c416c0620c4414444104861448e10cc214cca1",
        ["！"] = "194651a8431b843",
        ["（"] = "69423714216182459c2b5242763c246c42374c21",
        ["）"] = "09421114231982421c2b2a4271bc24144230cc21",
        ["，"] = "1bc4214442",
        ["："] = "1a0631b863",
        ["；"] = "120631bc4214442",
        ["结"] = "118214182209c2222121024211a42142422028610ac222ace1034812b4e12b8225b82213c41040412c0e12c4215c421",
        ["算"] = "11421394410998101c4119c2131c2149c411212112421524211292112c2152c211312113421534211392123c214bc21041a1244214c42214841",
        ["均"] = "118233982131c41320c1024a1324215a424128252a8413ac21430214b461238213b8615b8230bc612bc41040213c4a1",
        ["胜"] = "09861318224182209c2219c222a0e10a4612a421424230a8231a8411ac222b0c10b461434240b8221b8230404104421144412c4e1",
        ["利"] = "218615982b01c8141c291a022028e11ac21130610b4211b4252b421038413382103c214c461",
        ["到"] = "4942a39827014c1020c102cc11b461038613b8411182109c2121c211a8211b021",
        ["底"] = "099411a90109c261a0c11ac2443861294412ac4123022034221a42132421330212b4213b4215342133821",
        ["兜"] = "09921228c109c24220813388149c23038612302233022530222942121c2139c2112421224213a4211b421",
        ["衡"] = "4a0271982629c260a42639c2521461494413182232c22114210982101c2121c21120214202152021224213242102c2122c21234213b4211b82143821",
        ["画"] = "015610b52109c2649c2619ca11a4a11aca11a0212a0213a0211a8212a8213a8214b821",
        ["见"] = "11501118264982629c25328253b88122c2253022134410b841",
        ["精"] = "1102b19501224e121cc13b4622a82532c81020410a8221ac220302239021014210982119821398211a0213a0214a8214b02133421",
        ["浏"] = "4982911cc13a0242a4240ac231a02221421098212982102021320210a42122821230211b42133421038211382143821",
        ["松"] = "1142a2b4a1298234982322023314224142201c41520220a4223282202c222384119c211a4213a42142c212b0214b02153821",
        ["细"] = "2142a4942a314290288102061394413a44113041034413b44111421294210982101c2119c210a4212a4212b421",
        ["义"] = "2ac424182311822298221a0223a422228221b4413b4410b8414b84121421",
        ["阵"] = "0942a218e1420271146119c232a4612b0614a44122822130414b0413942131c212a021",
        ["质"] = "09d41094e11a4e10a025410611a8234a8231386132c22034223b4414b8410982131821320212b421",
        ["且"] = "0c1a11942b5942b214e1224e1230e1",
        ["交"] = "09da1334624a861394222a8224ac2223c414bc41140415c0412a0214a02122421524211a82112c2162c213302143021",
        ["亮"] = "099a112d611a1212b4a14c08119c4151c411a44152441238414b8226b8221bc4114041394211302163021",
        ["仅"] = "19c2a219214304331c235a42361c22124220a8223a82252c223b82264041214215382133c215bc212c021",
        ["他"] = "3182b4942a19c2a3c0c1620253a042214225204112422224410a822530416b82263c21",
        ["六"] = "0a1a1398222ac2223022530225b42213c2263c224ac211b821",
        ["共"] = "214484944831c610b061330615b06111c4159c411bc4153c410c0412b8214b82164021",
        ["其"] = "194495144929ca12a4a12aca12b4a11bc614bc6109c4161c410b441634410c04164041",
        ["凑"] = "21921229212a1012b0e12b8e1130233bc61240611182219c225c0414142141c213a4211ac2132c2152c21234214342163421",
        ["分"] = "0a94152c25340812ac2329422498221a0225a441628414142121c215202112421238211bc2114021",
        ["只"] = "59448195011ad01198255384113c415bc410c0411b0212b4214b4212382164021",
        ["唯"] = "31c4a5142b118292182959c615a4615b0615bc613942241c41424414304143c41198212a4211b421",
        ["块"] = "59c4519429414282ac6131c4149c410a041220414ac41234413b4220b841338222bc226ac214b421538215bc212402164021",
        ["处"] = "4942a3c0e119424320242b02412423220415a8410ac221ac22234225242162c211bc2133c2114021",
        ["常"] = "11d6112561135611ad21138423b8234bc6119441394221a8415284159421218215182112021620213b02163821",
        ["平"] = "0ada111561398253b02559c222202219c21520214a421",
        ["弹"] = "49c2a31c2661c262142522c250a0422b88153881094610ac610c06141822518223a441524413ac4152c41394215942139c2159c211a0210a821",
        ["悬"] = "0ada11b5411952119d211a5212c0c1238422304113c2219821598211a0215a0211a8215a821530213bc2153c2163c216c021",
        ["替"] = "0a1a1119611ad211b5211bd211a461328614a441214215142121c2112821628211b0215b0211b8215b8211c0215c021",
        ["步"] = "0a9a11984439cc123c813ac2314061394223a022230225344143841630211b42113821",
        ["泳"] = "41c4929c612a86152823138233944119822620225a4221b022330222b4223c04111421498210a021124211a8215b4216382123c216bc21",
        ["灭"] = "095a13982632c2242c222b4220c04112021620211a4215a42122821528214b42123821538211bc215bc2164021",
        ["灯"] = "5142c194293148129c24594613c06109c2212422230222b4221382233c210c021",
        ["特"] = "1944c2a52133101318e15b424440611182249c220a02212c224942129c212a8215ac210b0213b42143821",
        ["疾"] = "199611b1612a50119c2512022428221b422434411382253c41240414142109c21320212a82112c210b0213b8214b82133c2164021",
        ["盏"] = "0c1a14982a11ce1124e112ce1518431b4c153042294223a8415284162c221b82233822438225b822320214202162021",
        ["目"] = "1942c5942c214e1220e122ce123ce1",
        ["碍"] = "2244732d0133501098e1394c139cc13a4c11282619c235b8230ac224c041618213a021620215b0211b8213b821",
        ["程"] = "0a181215212c1211a42832901334e10988131842618222282212c222ac224ac224b82219c210b421",
        ["终"] = "398c10a46112c2343c611942221c2231c4159c414a4413a841528412ac4162c411b04143041534413384113c413942111c210a02132021420215a0212a4211a8210b421238210c0215c021",
        ["跑"] = "220283a4284a44461c2712c261142539ca1440a1294244b8611944141422320222ac416b8221bc222bc41398211a02142421430215b42163c210c021",
        ["远"] = "2214124141295011a427524263a42363023198220a44133022114212b8215b82113c2123c21",
        ["障"] = "1142c2a1212b92131901328e1330e122824214231a0224bc22194214942159c21324216242132c2162c211b4214b421",
        ["？"] = "118811b84231c23228232a42211c2129c211b021",
        ["—"] = "021a1",
        ["→"] = "02162418224284149c2142c21",
        ["别"] = "58c2c41028024e108ca1098a1128243282409022290220b422238414b8411a0211a82103821",
        ["嚓"] = "010291102921101298c12a4c12acc1214613b02321c4139c4151c222b0222342238c21090214142122021320214a021228215a8210ac211ac214b021534211b821338215b821",
        ["参"] = "01d8111501028a10b8a12a4612ac611306120c4119041390411a0413a841528414ac223344109821298214982142021124214a42143021",
        ["服"] = "20c2c30c2c08c293a0a138c815102342423524230302310c41118411244143422498214b021534211b8213b8215b821",
        ["改"] = "020e1318c102426010a149c24214231b86138c2229c413244142c221b0413b0220b4414b44153841314213a82133421",
        ["告"] = "0218109541129011350110c2230c223182212c224ac2209821138214b821",
        ["滚"] = "09161224a1520242ac245184101c4149c220a041428220ac221b0410342200c2138c212942149421218213982119c2131c2159c212a021328214b0213b42153421338215b821",
        ["护"] = "10c2c31427394a13a4a1598232b02340c220184119841024411a4410b82123821",
        ["欢"] = "12044314c13a443010a130c41198225182209c2241c220ac2222c22330222b4225344131021214213182129c214b02103421238215b821",
        ["监"] = "039a10a94108c2620c26394a1318610ac2322c233ac2352c2338c4131c223902149c212a02152021",
        ["建"] = "38c2c41862120252984242c814388101061410610982322461424610ac2322c6123861290411b4411142151421020211a0210282103821",
        ["咔"] = "38c2c0102919029420814146122061090414a8220ac4152c225b021",
        ["考"] = "01d811a501110c122cc13388102861490412942241441220414b02228c21398212a821",
        ["馈"] = "0a027290c1298c12a062014814a0423a8242a8232386108c220182219822528224b4415384140c2129421414215142141c21220215a0214242142c211b02113421",
        ["烈"] = "50c2b00ce141026118811a04201c610ac232302329c22128413b0225b42219021114210202102c214ac21038212b82143821",
        ["录"] = "08d21021211150132426128234b4614982252041428410344123841490210a4211a82122c213ac211b021430215b821",
        ["率"] = "011810318119c812a8422b4423246128c41514220984149c22120225244129421218213982109c212a0213a0210a42122421028211a82142821",
        ["媒"] = "2110122901298c12a0c109025198241282442c420242232c222344143422534411b84110c2128c2150c212942151421018211182129c2151c21424210a8211b0210b421038215b821",
        ["每"] = "02581111411b501198e1128234a8233b8610942249c2218c210182119c2129c2112021320212a82132c21",
        ["免"] = "0196112901190c1338c111c2351c2322c61038612a0221b041330221344120c21114213942101c2131c215b421",
        ["鸣"] = "0102919028290c1328c1230c129425514245ac230904139841420410ac414b84138c2139c21",
        ["拟"] = "10c2b50c2a2902938c2301441024414ac22430223b4225b42230c2119421414211a0213a82132c21230210b82133821",
        ["钮"] = "5102b3902811c28238c10948129041410410182242441028411a8413302210c21090215902109c2119c21324211b4210b8215b821",
        ["实"] = "0118102d815144239824038812b06128c4109422198220a0411244123441434415384121c2132821",
        ["是"] = "0258110d011150111d012b8e10b4c132ca1128230384111021490211182149821328211b02133021",
        ["听"] = "0102930c281902849c2838ca12a8240904139c4151c410a841234221b821",
        ["同"] = "00c4c58c2c10d21119011a0442a0812ac813a4224b841",
        ["统"] = "195214a42632425028810348101c6138c410902249c412a0223a4412b4225b42210c2101821198213982131c2112021520210a4215a421230212382153821",
        ["纹"] = "294e14982401c8131c24028813ac42198611b86138c410902213041034412b4414b4415384110c21410211942101821120210a42142821",
        ["务"] = "0a941190e1298243a0814ac2412061024610386118c4141422524412ac22230223b8411142121421098213982131c213242152c211b421",
        ["限"] = "00c2c28c2c50c2830c81314811a0243208108c6142423190221182212c224ac22534413b421338215b821",
        ["相"] = "10c2c30c2c58c2c38c8139c813a8813b4810a0230184119841028221a02122421",
        ["谢"] = "50c2c3902b2102709c272a82328c2229841418412a0414202212c22138412b8414b82200c2109021310215982101c211a821328214a82123421",
        ["信"] = "21ce210c2c294c12acc12b4c10942201c2238c212b021530212b82153821",
        ["以"] = "0902a48c271b86120c2250c2229022428224ac22530222b4415b42231821228211ac21130213b02103421",
        ["议"] = "09c474942538c2442424298231b86108c22324221ac413ac22330224b4415384130c2111021510212142101c211b0212b4210b821",
        ["迎"] = "38c4a50c4820c292390109c2708c2328c412a8414ac411344100c2148c2101c2103821",
        ["章"] = "12922019810358108d411212128821194214142112421524213302133821",
        ["赵"] = "18c2b2b8e150c244142302061220610a8230302339022094412144149c224242252422228413ac215ac211302123421",
        ["帧"] = "10c2c2184601428318c159c254108142024194411ac223b022334225344140c2109421414214b0212b8215b821",
        ["整"] = "010c2039811a4a209c82330a14108141c42428615142201822298410a8411302218c2140c213102139421198214182129c2152021024215a42132c2133421",
        ["止"] = "0358130c2a1182739c81",
        ["制"] = "18c2c58c2c414270104202824328242146101c6121c610a841228414b84111421018212b421",
        ["致"] = "01ce100cc112026394a149c253a0231b46138c2231841028411a84142c224b4412b8415384109021114210982121821518210202122021320212a4210b4213b42103821",
}

-- 客户端 UI 像素渲染器：2D 最小矩形合批、双模式文字引擎（原生/点阵）、分块地形缓存与触控叠层
do
    local Util    = M.Util
    local Abil    = M.Abil
    local Tile    = M.Tile
    local Dyn     = M.Dyn
    local PuzMode = M.PuzMode
    local EntKind = M.EntKind
    local EFlag   = M.EFlag
    local BPhase  = M.BossPhase
    local BIntent = M.BossIntent
    local CONFIG  = M.CONFIG
    local LOGIC_W = CONFIG.LOGIC_W
    local LOGIC_H = CONFIG.LOGIC_H
    local HALF_LOGIC_W = LOGIC_W * 0.5
    local HALF_LOGIC_H = LOGIC_H * 0.5
    local TILE_SIZE = CONFIG.TILE_SIZE
    local INV_TILE  = 1.0 / TILE_SIZE
    local RGB     = Util.RGB
    local RGBA    = Util.RGBA
    local ToColor = Util.ToColorValue
    local math_floor = math.floor
    local math_abs   = math.abs

    local _rc = {
        RUNE_SW_COLS    = { [0] = RGB(84, 214, 118), [1] = RGB(72, 198, 255), [2] = RGB(214, 112, 255), [3] = RGB(255, 178, 62), [4] = RGB(255, 108, 148) },
        RUNE_TAG_NUM    = { [0] = "1", [1] = "2", [2] = "3", [3] = "4", [4] = "5" },
        RUNE_TAG_SAT3   = { [0] = "X1", [1] = "X2", [2] = "X3", [3] = "X4", [4] = "X5" },
        RUNE_TAG_SUB    = { [0] = "+2", [1] = "+4", [2] = "+5", [3] = "+7", [4] = "+9" },
        SAT3_OK         = { "[亮] 1: X1 或 X2", "[亮] 2: 非X1 或 X3", "[亮] 3: 非X2 或 非X3", "[亮] 4: X1 且 X3" },
        SAT3_NO         = { "[灭] 1: X1 或 X2", "[灭] 2: 非X1 或 X3", "[灭] 3: 非X2 或 非X3", "[灭] 4: X1 且 X3" },
        ROLE_NAME_KEYS  = { [0] = "ROLE_NAME_0", [1] = "ROLE_NAME_1", [2] = "ROLE_NAME_2" },
        HUD_LVL_KEYS    = { [0] = "HUD_LVL_0", [1] = "HUD_LVL_1", [2] = "HUD_LVL_2", [3] = "HUD_LVL_3", [4] = "HUD_LVL_4", [5] = "HUD_LVL_5" },
        SIGN_KEYS       = { [0] = "SIGN_0", [1] = "SIGN_1", [2] = "SIGN_2", [3] = "SIGN_3", [4] = "SIGN_4", [5] = "SIGN_5", [6] = "SIGN_6", [7] = "SIGN_7", [8] = "SIGN_8", [9] = "SIGN_9" },
        TOUCH_ROLE_IDS  = { [0] = "ROLE0", [1] = "ROLE1", [2] = "ROLE2" },
        TOUCH_NAMES_NAT = { [0] = "1经典", [1] = "2潜水", [2] = "3反重" },
        TOUCH_NAMES_PIX = { [0] = "1经", [1] = "2潜", [2] = "3反" },
        BOSS_BAR_HI_P3  = Util.LerpRGBA(RGB(236, 86, 138), M.UICOL.INK, 0.28),
        BOSS_BAR_HI_NM  = Util.LerpRGBA(M.UICOL.DANGER, M.UICOL.INK, 0.28),
        WATER_GRATE_BARS = { 0, 7, 14 },
        themeCols       = {},
        wtBuf           = {},
        wtCount         = 0,
        kSin64          = Util.kSin64,
        type_fn         = type,
        tostring_fn     = tostring,
        endingDay       = nil,
        C = {
            TRANS       = RGBA(0, 0, 0, 0),
            BG_DEF      = RGB(14, 18, 32),
            WHITE       = RGB(255, 255, 255),
            BLACK_SHD   = RGBA(16, 15, 14, 105),
            BOSS_SHD    = RGBA(14, 12, 16, 110),
            HEART_ON    = RGB(246, 54, 72),
            HEART_OFF   = RGB(74, 62, 76),
            HEART_SHD   = RGB(18, 12, 22),
            HEART_HI    = RGB(255, 200, 210),
            ARROW_PAD   = RGB(255, 255, 130),
            ARROW_CYAN  = RGB(72, 248, 255),
            WPN_GLOW    = RGB(255, 198, 48),
            WPN_CORE    = RGB(255, 255, 230),
            CUR_REV     = RGB(255, 236, 128),
            CUR_NORM    = RGB(180, 246, 255),
            CUR_UP      = RGB(198, 252, 255),
            BUB_MAIN    = RGB(168, 248, 255),
            STAR_A      = RGB(218, 214, 255),
            STAR_B      = RGB(126, 118, 176),
            MINE_CHAIN  = RGB(72, 76, 86),
            MINE_LAMP   = RGB(226, 166, 86),
            FORT_SLIT   = RGB(198, 124, 72),
            SIDE_COL    = RGB(48, 50, 60),
            SIDE_EDGE   = RGB(22, 22, 28),
            SIDE_HI     = RGB(68, 70, 82),
            BOSS_BAR_P3 = RGB(236, 86, 138),
            FADE_255    = RGBA(20, 20, 19, 255),
            FADE_196    = RGBA(20, 20, 19, 196),
            FADE_118    = RGBA(20, 20, 19, 118),
            FADE_48     = RGBA(20, 20, 19, 48),
            CH_GLOW_RGB = RGB(236, 28, 36) & (~255),
        },
    }

    function _rc.GetTouchId(evData) return evData.touchId end
    function _rc.GetUiPos(evData)   return evData:GetUIPos() end
    function _rc.GetXY(v)           return v.x, v.y end
    function _rc.InitRectImg(ctrl)
        ctrl.raycastTarget = false
        ctrl.enableMask = false
        ctrl.enableSoftEdge = false
    end
    function _rc.InitRectTxt(ctrl)
        ctrl.raycastTarget = false
        ctrl.text = ""
        ctrl.enableOutline = false
    end
    function _rc.InitTextSlot(ctrl)
        ctrl.raycastTarget = false
        ctrl.text = ""
        ctrl.bgColor = ToColor(_rc.C.TRANS)
        ctrl.enableOutline = false
        ctrl.adaptiveFontSize = true
        ctrl.minimumFontSize = 10
        if Enum and Enum.TextVerticalAlignment then
            ctrl.verticalAlignment = Enum.TextVerticalAlignment.Middle
        end
    end
    function _rc.InitNativeAlign(c)
        c.adaptiveFontSize = true
        if Enum and Enum.TextVerticalAlignment then
            c.verticalAlignment = Enum.TextVerticalAlignment.Middle
        end
    end
    function _rc.CalcGlowPeakA(d, pulse)
        local prox = 1.0 - d * (1.0 / 384.0)
        if prox < 0.38 then prox = 0.38 elseif prox > 1.0 then prox = 1.0 end
        local a = math_floor(prox * pulse * 172.0)
        if a < 42 then return 42 elseif a > 178 then return 178 end
        return a
    end
    function _rc.GetEndingDayCols()
        if _rc.endingDay then return _rc.endingDay end
        local th0 = M.THEMES[0]
        local sky = {}
        for b = 0, 5 do
            sky[b] = Util.LerpRGBA(th0.skyTop, th0.skyBot, (b + 0.5) / 6.0)
        end
        _rc.endingDay = {
            topCol = th0.skyTop,
            sky    = sky,
            cHi    = RGB(246, 251, 255),
            cSh    = RGB(190, 214, 232),
            hFill  = th0.hillFar,
            sFill  = Util.LerpRGBA(th0.hillFar, th0.grassEdge, 0.56),
            gHi    = th0.grassTop,
            gLo    = th0.grassEdge,
            dirt   = th0.solidMain,
        }
        return _rc.endingDay
    end

    function _rc.GetThemeCols(theme)
        local t = theme or 0
        local c = _rc.themeCols[t]
        if c then return c end
        local pal = M.THEMES[t] or M.THEMES[0]
        local sky4, sky6 = {}, {}
        for b = 1, 3 do sky4[b] = Util.LerpRGBA(pal.skyTop, pal.skyBot, (b + 0.5) / 4.0) end
        for b = 1, 5 do sky6[b] = Util.LerpRGBA(pal.skyTop, pal.skyBot, (b + 0.5) / 6.0) end
        c = {
            waterDeep = Util.LerpRGBA(pal.skyBot, pal.waterDeep, 0.86),
            waterSurf = Util.WithAlpha(pal.waterSurface, 255),
            brickHi   = Util.LerpRGBA(pal.brickMain, RGB(255, 235, 200), 75.0 / 256.0),
            spot      = Util.LerpRGBA(pal.hillFar, pal.grassEdge, 0.38),
            arch      = Util.LerpRGBA(pal.skyBot, pal.hillFar, 0.50),
            plinth    = Util.LerpRGBA(pal.skyBot, pal.hillFar, 0.62),
            spire     = Util.LerpRGBA(pal.skyTop, pal.hillFar, 0.62),
            colD      = Util.LerpRGBA(pal.skyTop, RGB(16, 22, 30), 0.44),
            farT      = Util.LerpRGBA(pal.skyTop, RGB(24, 12, 26), 0.45),
            nearT     = Util.LerpRGBA(pal.skyTop, RGB(18, 10, 20), 0.62),
            sky4      = sky4,
            sky6      = sky6,
        }
        _rc.themeCols[t] = c
        return c
    end

    local Renderer = {}
    Renderer.__index = Renderer

    -- 2D 最小矩形覆盖编译器（比较横合、纵合、贪心三种策略取最少矩形数）
    local function CompileGridHoriz(grid, w, h)
        local rects = {}
        local prev = {}
        for y = 1, h do
            local row = grid[y]
            local cur = {}
            local x = 1
            while x <= w do
                local c = row and row[x]
                if c ~= nil and c ~= 0 then
                    local x0 = x
                    while x <= w and row[x] == c do x = x + 1 end
                    local rw = x - x0
                    local key = x0 * 64 + rw
                    local pr = prev[key]
                    if pr and pr.c == c then
                        pr.h = pr.h + 1
                        cur[key] = pr
                    else
                        local r = { x = x0 - 1, y = y - 1, w = rw, h = 1, c = c }
                        rects[#rects + 1] = r
                        cur[key] = r
                    end
                else
                    x = x + 1
                end
            end
            prev = cur
        end
        return rects
    end

    local function CompileGridVert(grid, w, h)
        local rects = {}
        local prev = {}
        for x = 1, w do
            local cur = {}
            local y = 1
            while y <= h do
                local row = grid[y]
                local c = row and row[x]
                if c ~= nil and c ~= 0 then
                    local y0 = y
                    while y <= h and grid[y] and grid[y][x] == c do y = y + 1 end
                    local rh = y - y0
                    local key = y0 * 64 + rh
                    local pr = prev[key]
                    if pr and pr.c == c then
                        pr.w = pr.w + 1
                        cur[key] = pr
                    else
                        local r = { x = x - 1, y = y0 - 1, w = 1, h = rh, c = c }
                        rects[#rects + 1] = r
                        cur[key] = r
                    end
                else
                    y = y + 1
                end
            end
            prev = cur
        end
        return rects
    end

    local function CompileGridGreedy(grid, w, h)
        local rem = {}
        local leftCount = 0
        for y = 1, h do
            rem[y] = {}
            local row = grid[y]
            for x = 1, w do
                local c = row and row[x]
                if c ~= nil and c ~= 0 then
                    rem[y][x] = c
                    leftCount = leftCount + 1
                end
            end
        end
        local rects = {}
        while leftCount > 0 do
            local bestArea, bx, by, bw, bh, bc = 0, 1, 1, 1, 1, nil
            for y = 1, h do
                local ry = rem[y]
                for x = 1, w do
                    local c = ry[x]
                    if c ~= nil then
                        local maxW = 0
                        while x + maxW <= w and ry[x + maxW] == c do maxW = maxW + 1 end
                        local curW = maxW
                        local dy = 0
                        while y + dy <= h and curW > 0 do
                            local r2 = rem[y + dy]
                            local rowW = 0
                            while rowW < curW and r2[x + rowW] == c do rowW = rowW + 1 end
                            if rowW == 0 then break end
                            curW = rowW
                            dy = dy + 1
                            local area = curW * dy
                            if area > bestArea then
                                bestArea = area
                                bx, by, bw, bh, bc = x, y, curW, dy, c
                            end
                        end
                    end
                end
            end
            if bestArea <= 0 then break end
            rects[#rects + 1] = { x = bx - 1, y = by - 1, w = bw, h = bh, c = bc }
            for yy = by, by + bh - 1 do
                local ryy = rem[yy]
                for xx = bx, bx + bw - 1 do
                    ryy[xx] = nil
                end
            end
            leftCount = leftCount - bestArea
        end
        return rects
    end

    local function CompileGrid2D(grid, w, h)
        local a = CompileGridHoriz(grid, w, h)
        local b = CompileGridVert(grid, w, h)
        local best = (#b < #a) and b or a
        if w * h <= 256 then
            local g = CompileGridGreedy(grid, w, h)
            if #g < #best then best = g end
        end
        return best
    end

    -- 3x5 ASCII 点阵字库
    local PIXEL_RASTER = {
        ["A"] = ".#./#.#/###/#.#/#.#",
        ["B"] = "##./#.#/##./#.#/##.",
        ["C"] = ".##/#../#../#../.##",
        ["D"] = "##./#.#/#.#/#.#/##.",
        ["E"] = "###/#../##./#../###",
        ["F"] = "###/#../##./#../#..",
        ["G"] = ".##/#../#.#/#.#/.##",
        ["H"] = "#.#/#.#/###/#.#/#.#",
        ["I"] = "###/.#./.#./.#./###",
        ["J"] = "..#/..#/..#/#.#/.#.",
        ["K"] = "#.#/#.#/##./#.#/#.#",
        ["L"] = "#../#../#../#../###",
        ["M"] = "#.#/###/###/#.#/#.#",
        ["N"] = "##./#.#/#.#/#.#/#.#",
        ["O"] = ".#./#.#/#.#/#.#/.#.",
        ["P"] = "##./#.#/##./#../#..",
        ["Q"] = ".#./#.#/#.#/#.#/.##",
        ["R"] = "##./#.#/##./#.#/#.#",
        ["S"] = ".##/#../.#./..#/##.",
        ["T"] = "###/.#./.#./.#./.#.",
        ["U"] = "#.#/#.#/#.#/#.#/###",
        ["V"] = "#.#/#.#/#.#/#.#/.#.",
        ["W"] = "#.#/#.#/###/###/#.#",
        ["X"] = "#.#/#.#/.#./#.#/#.#",
        ["Y"] = "#.#/#.#/.#./.#./.#.",
        ["Z"] = "###/..#/.#./#../###",
        ["0"] = "###/#.#/#.#/#.#/###",
        ["1"] = ".#./##./.#./.#./###",
        ["2"] = "##./..#/.#./#../###",
        ["3"] = "##./..#/.#./..#/##.",
        ["4"] = "#.#/#.#/###/..#/..#",
        ["5"] = "###/#../##./..#/##.",
        ["6"] = ".##/#../##./#.#/##.",
        ["7"] = "###/..#/..#/.#./.#.",
        ["8"] = "###/#.#/###/#.#/###",
        ["9"] = "##./#.#/.##/..#/##.",
        ["."] = ".../.../.../.../.#.",
        [","] = ".../.../.../.#./#..",
        [":"] = ".../.#./.../.#./...",
        [";"] = ".../.#./.../.#./#..",
        ["!"] = ".#./.#./.#./.../.#.",
        ["?"] = "##./..#/.#./.../.#.",
        ["'"] = ".#./.#./.../.../...",
        ['"'] = "#.#/#.#/.../.../...",
        ["-"] = ".../.../###/.../...",
        ["+"] = ".../.#./###/.#./...",
        ["="] = ".../###/.../###/...",
        ["_"] = ".../.../.../.../###",
        ["/"] = "..#/..#/.#./#../#..",
        ["\\"] = "#../#../.#./..#/..#",
        ["("] = ".##/#../#../#../.##",
        [")"] = "##./..#/..#/..#/##.",
        ["["] = ".##/#../#../#../.##",
        ["]"] = "##./..#/..#/..#/##.",
        ["{"] = "..#/.#./#../.#./..#",
        ["}"] = "#../.#./..#/.#./#..",
        ["<"] = "..#/.#./#../.#./..#",
        [">"] = "#../.#./..#/.#./#..",
        ["*"] = ".../#.#/.#./#.#/...",
        ["#"] = "#.#/###/#.#/###/#.#",
        ["%"] = "#.#/..#/.#./#../#.#",
        ["&"] = ".#./#.#/.#./#.#/##.",
        ["@"] = "###/#.#/###/#../###",
        ["|"] = ".#./.#./.#./.#./.#.",
        ["~"] = ".../.#./#.#/.../...",
        ["^"] = ".#./#.#/.../.../...",
    }

    local PIXEL_RECTS = {}
    for ch, pattern in pairs(PIXEL_RASTER) do
        local g = {}
        local r = 0
        for line in string.gmatch(pattern .. "/", "(.-)/") do
            r = r + 1
            g[r] = {}
            for c = 1, 3 do
                if line:sub(c, c) == "#" then g[r][c] = 1 end
            end
        end
        PIXEL_RECTS[ch] = CompileGrid2D(g, 3, 5)
    end

    -- 惰性解码 CJK 点阵字库：仅在切至 pixel 模式时按需解码
    local CJK_RECTS, CJK_INK = {}, {}
    local cjkCompiled = false
    local function EnsureCjkCompiled()
        if cjkCompiled then return end
        cjkCompiled = true
        if M.CJK_RASTER then
            for ch, packed in pairs(M.CJK_RASTER) do
                local rects = {}
                local maxX = 0
                for i = 1, #packed, 5 do
                    local v = tonumber(string.sub(packed, i, i + 4), 16)
                    local x = (v >> 15) & 31
                    local y = (v >> 10) & 31
                    local w = (v >> 5) & 31
                    local h = v & 31
                    rects[#rects + 1] = { x = x, y = y, w = w, h = h }
                    if x + w > maxX then maxX = x + w end
                end
                CJK_RECTS[ch] = rects
                CJK_INK[ch] = maxX
            end
        end
    end

    -- 预编译精灵（14x12 小恐龙、红心、宝石、问号砖、水阀、靶水晶、重力箭头）
    local DINO_BODY_ROWS = {
        "....OOOOOO....",
        "...OAAAAAAO...",
        "..OSOHHHHAAO..",
        "..OOBBBWWBBO..",
        ".OSOBBBWEBBO..",
        "..OOBBBBBBBBO.",
        ".OSOBBBBBBO...",
        "..OOBBBBCCBO..",
        ".OSOBBBCCCBO..",
        "..OOBBBCCCBO..",
        "..OOBBBCCBO...",
        "...OOBBBBO....",
    }

    local DINO_COMPILED = {}
    for styleId = 0, 2 do
        DINO_COMPILED[styleId] = {}
        local p = M.DINO_PAL[styleId]
        for blinkIdx = 0, 1 do
            local blink = (blinkIdx == 1)
            local grid = {}
            for sy = 0, 11 do
                local rowStr = DINO_BODY_ROWS[sy + 1]
                local gr = {}
                grid[sy + 1] = gr
                for sx = 0, 13 do
                    local ch = rowStr:sub(sx + 1, sx + 1)
                    if ch ~= "." then
                        local col = p.body
                        if ch == "O" then col = p.outline
                        elseif ch == "B" then col = p.body
                        elseif ch == "H" then col = p.highlight
                        elseif ch == "C" then col = p.belly
                        elseif ch == "S" then col = p.spike
                        elseif ch == "A" then
                            if styleId == 1 and sy == 1 and (sx < 5 or sx > 9) then col = p.body
                            else col = p.accent end
                        elseif ch == "W" then
                            col = blink and p.body or ((styleId == 1) and RGB(196, 250, 255) or p.eyeW)
                        elseif ch == "E" then
                            col = blink and p.outline or p.pupil
                        end
                        if styleId == 1 and sy == 3 and (sx == 6 or sx == 9) then col = p.accent end
                        if styleId == 1 and sy == 2 and (sx == 7 or sx == 8) then col = p.accent end
                        if styleId == 0 and sy == 2 and sx >= 9 and sx <= 11 then col = p.accent end
                        gr[sx + 1] = col
                    end
                end
            end
            DINO_COMPILED[styleId][blinkIdx] = CompileGrid2D(grid, 14, 12)
        end
    end

    local HEART_SPR = {
        ".##.##.",
        "#######",
        "#######",
        "#######",
        ".#####.",
        "..###..",
        "...#...",
    }
    local HEART_RECTS = (function()
        local g = {}
        for y = 1, 7 do
            g[y] = {}
            local s = HEART_SPR[y]
            for x = 1, 7 do
                if s:sub(x, x) == "#" then g[y][x] = 1 end
            end
        end
        return CompileGrid2D(g, 7, 7)
    end)()

    -- 9x9 菱形宝石（画家算法 8 矩形）
    local GEM_COMPILED = {}
    do
        local gemCols = {
            [0] = { main = RGB(255, 214, 48), hi = RGB(255, 252, 200) },
            [1] = { main = RGB(62, 234, 98),  hi = RGB(214, 255, 224) },
            [2] = { main = RGB(54, 218, 255), hi = RGB(220, 252, 255) },
            [3] = { main = RGB(198, 92, 255), hi = RGB(246, 214, 255) },
        }
        local edgeC = RGB(20, 18, 28)
        for kind = 0, 3 do
            local gc = gemCols[kind]
            GEM_COMPILED[kind] = {
                { x = 3, y = 0, w = 3, h = 9, c = edgeC },
                { x = 0, y = 3, w = 9, h = 3, c = edgeC },
                { x = 2, y = 1, w = 5, h = 7, c = edgeC },
                { x = 1, y = 2, w = 7, h = 5, c = edgeC },
                { x = 3, y = 1, w = 3, h = 7, c = gc.main },
                { x = 1, y = 3, w = 7, h = 3, c = gc.main },
                { x = 2, y = 2, w = 5, h = 5, c = gc.main },
                { x = 2, y = 2, w = 2, h = 2, c = gc.hi },
            }
        end
    end

    local QGLYPH_RECTS = (function()
        local rows = {
            ".####.",
            "##..##",
            "....##",
            "..###.",
            "..##..",
            "......",
            "..##..",
            "..##..",
        }
        local g = {}
        for y = 1, 8 do
            g[y] = {}
            for x = 1, 6 do
                if rows[y]:sub(x, x) == "#" then g[y][x] = 1 end
            end
        end
        return CompileGrid2D(g, 6, 8)
    end)()

    local VALVE_WHEEL_RECTS = (function()
        local g = {}
        for y = 0, 15 do
            g[y + 1] = {}
            for x = 0, 15 do
                if x > 0 and x < 15 and y > 0 and y < 15 then
                    local dx, dy = x - 8, y - 8
                    local r2 = dx * dx + dy * dy
                    if (r2 >= 18 and r2 <= 36) or (dx == 0 and r2 <= 36) or (dy == 0 and r2 <= 36) then
                        g[y + 1][x + 1] = 1
                    end
                end
            end
        end
        return CompileGrid2D(g, 16, 16)
    end)()

    local TARGET_CRYSTAL_RECTS = (function()
        local g = {}
        local cGold, cRed, cWht = RGB(255, 208, 62), RGB(255, 72, 58), RGB(255, 250, 220)
        for y = 0, 15 do
            g[y + 1] = {}
            for x = 0, 15 do
                if x > 0 and x < 15 and y > 0 and y < 15 then
                    local dx, dy = x - 8, y - 8
                    local r2 = dx * dx + dy * dy
                    if r2 <= 8 then g[y + 1][x + 1] = cWht
                    elseif r2 <= 24 then g[y + 1][x + 1] = cRed
                    elseif r2 <= 44 then g[y + 1][x + 1] = cGold end
                end
            end
        end
        return CompileGrid2D(g, 16, 16)
    end)()

    local FLIP_CHEVRON_UP, FLIP_CHEVRON_DN = (function()
        local gUp, gDn = {}, {}
        for y = 0, 15 do
            gUp[y + 1] = {}; gDn[y + 1] = {}
            for x = 0, 15 do
                local dx = (x < 8) and (7 - x) or (x - 8)
                if y >= 6 and y <= 11 and (y - 6 == dx or y - 7 == dx) then gUp[y + 1][x + 1] = 1 end
                if y >= 4 and y <= 9 and (9 - y == dx or 8 - y == dx) then gDn[y + 1][x + 1] = 1 end
            end
        end
        return CompileGrid2D(gUp, 16, 16), CompileGrid2D(gDn, 16, 16)
    end)()

    function Renderer.New()
        return setmetatable({
            root = nil,
            rectPrefabId = 0,
            textPrefabId = 0,
            clickPrefabId = 0,
            rectIsImage = false,
            ready = false,

            canvasW = 1920.0,
            canvasH = 1080.0,
            scale = 4.0,
            isMobileDevice = false,
            safeW = LOGIC_W,
            safeH = LOGIC_H,
            safeX0 = 0.0,
            safeX1 = LOGIC_W,
            safeY0 = 0.0,
            safeY1 = LOGIC_H,
            camViewW = LOGIC_W,
            camViewH = LOGIC_H,
            bleedX = 0.0,
            bleedY = 0.0,
            viewW = LOGIC_W,
            viewH = LOGIC_H,
            viewX0 = 0.0,
            viewX1 = LOGIC_W,
            viewY0 = 0.0,
            viewY1 = LOGIC_H,
            effMinX = 0.0,
            effMaxX = LOGIC_W,
            canvasPollCounter = 0,

            -- 6 个不可见层级锚点，锁定 7 层单调 Z 序
            anchorWorldText = nil,
            anchorUiRect    = nil,
            anchorUiText    = nil,
            anchorSignText  = nil,
            anchorTouchVis  = nil,
            anchorClicks    = nil,

            worldRects = {}, worldRectUsed = 0, prevWorldRectUsed = 0, wrActiveHigh = 0, wrIdleFrames = 0,
            worldTexts = {}, worldTextUsed = 0, prevWorldTextUsed = 0, wtActiveHigh = 0, wtIdleFrames = 0,
            uiRects    = {}, uiRectUsed    = 0, prevUiRectUsed    = 0, urActiveHigh = 0, urIdleFrames = 0,
            uiTexts    = {}, uiTextUsed    = 0, prevUiTextUsed    = 0, utActiveHigh = 0, utIdleFrames = 0,
            -- 告示牌独立文字池（逐帧流式展现，隔离 HUD 与触控键）
            signTexts = {}, signActiveThisFrame = false, signActiveHigh = 0,
            signKeyIdx = -1, signKeyLang = -1, signKeyTouch = false, signKeyScale = -1.0, signKeyMode = -1,
            signTitleLay = nil, signBodyLay = nil,
            signBoxX = 0, signBoxY = 0, signTitleCount = 0, signTotalSlots = 0,
            signRevealed = 0, signIdleFrames = 0,
            clickSlots = {}, clickUsed     = 0, prevClickUsed     = 0,
            -- 手机端独立视觉层与固定触控槽（与 HUD/菜单池隔离）
            touchVisBtns = {}, touchVisList = {},
            touchSlots = {}, touchSlotList = {}, touchFrameMark = {}, touchFrameGen = 0,
            dirMidX = 60.0,
            allowDirSlide = false,
            clickCtrlType = "NONE",
            rectCtrlType = "NONE",
            rectImageId = "none",
            rectImageType = "none",
            effectiveDetail = 1,
            minimized = false,
            textOverflowCount = 0,
            uiTextPeak = 0,
            worldTextPeak = 0,
            textOverflowPeak = 0,

            -- 分块 2D 静态地形缓存（核心块、装饰微粒、动态特殊块与暗流分离）与世界池波段水位
            cacheMap = nil, cacheMapVer = -1, cacheDetail = -1, cacheTheme = -1,
            cacheStaticChunks = {}, cacheDetailChunks = {}, cacheSpecialChunks = {}, cacheCurrentChunks = {}, cacheGemChunks = {}, cacheNumChunks = 0,
            cacheMaxChunkCore = 0, cacheMaxChunkAll = 0,
            wrStaticBandEnd = 64, wrStaticIdle = 0,
            wrDynBandEnd = 64, wrDynIdle = 0,
            prevFrameDrawWorld = false, curFrameDrawWorld = false,
            b1Theme = -1, b1Detail = -1, b1CamX = -99999, b1CamY = -99999,
            b1Vx0 = -99999, b1Vx1 = -99999, b1Vy0 = -99999, b1Vy1 = -99999,
            b1Scale = -1, b1MapH = -1, b1Boss = false, b1AnimKey = -1,
            b2Map = nil, b2MapVer = -1, b2Detail = -1, b2Theme = -1,
            b2CamX = -99999, b2CamY = -99999, b2Vx0 = -99999, b2Vx1 = -99999,
            b2Vy0 = -99999, b2Vy1 = -99999, b2SafeX0 = -99999, b2SafeX1 = -99999, b2Scale = -1,
            b2Anchored = false, b2AnchorBuckets = 0, b2AnchorStride = 0, b2BucketChunk = {},
            worldRectSoftLimit = CONFIG.POOL_WORLD_RECTS,
            deferWorldText = false,
            pendingPuzzleMap = nil, pendingPuzzleSx = 0, pendingPuzzleSy = 0, pendingPuzzleLang = 1,

            uiTextQueue = {}, uiTextCmdCount = 0,
            prevUiTextQueue = {}, prevUiTextCmdCount = 0,
            prevUiTextScale = -1.0, prevUiTextMode = "",
            uiTextDirty = true,
            inGameplayMode = false,
            lastLang = 1,

            backdropCtrl = nil,
            backdropSiblingIdx = 0,
            backdropColor = 0,
        }, Renderer)
    end

    local function SetupBaseTransform(ctrl, startActive)
        ctrl:SetActive(true)
        ctrl:SetAnchorMin(0.5, 0.5)
        ctrl:SetAnchorMax(0.5, 0.5)
        ctrl:SetPivot(0.5, 0.5)
        ctrl:SetLocalScale(1.0, 1.0, 1.0)
        ctrl:SetLocalRotation(0.0, 0.0, 0.0)
        ctrl:SetVisible(false)
        if not startActive then
            ctrl:SetActive(false)
        end
    end

    local function SafeInstantiateUI(prefabId, parent)
        if not (game and game.InstantiateClientUIControl and prefabId and prefabId > 0 and parent) then
            return nil
        end
        local ok, ctrl = pcall(game.InstantiateClientUIControl, prefabId, parent)
        if ok and ctrl then return ctrl end
        return nil
    end

    local function CreateAnchor(prefabId, parent)
        local ctrl = SafeInstantiateUI(prefabId, parent)
        if not ctrl then return nil end
        SetupBaseTransform(ctrl, true)
        pcall(function()
            ctrl.raycastTarget = false
            ctrl.text = ""
            ctrl.bgColor = ToColor(RGBA(0, 0, 0, 0))
            ctrl.enableOutline = false
            ctrl:SetSizeDelta(0.0, 0.0)
            ctrl:SetActive(false)
            -- 若非激活控件不返回有效 SiblingIndex，则保持激活不可见
            local idx = ctrl.GetSiblingIndex and ctrl:GetSiblingIndex() or -1
            if type(idx) ~= "number" or idx < 0 then
                ctrl:SetActive(true)
                ctrl:SetVisible(false)
            end
        end)
        return ctrl
    end

    local function InsertBeforeAnchor(ctrl, anchor)
        if anchor and anchor.alive and anchor.GetSiblingIndex and ctrl.SetSiblingIndex then
            local ok, idx = pcall(anchor.GetSiblingIndex, anchor)
            if ok and type(idx) == "number" and idx >= 0 then
                pcall(ctrl.SetSiblingIndex, ctrl, idx)
                return true
            end
        end
        return false
    end

    -- TextBox 读 imageColor 会静默返回 nil，必须通过写回探测是否为 ImageControl
    local function DetectIsImage(ctrl)
        if typeof then
            local ok, tn = pcall(typeof, ctrl)
            if ok and type(tn) == "string" and string.find(tn, "Image", 1, true) then
                return true
            end
        end
        return pcall(function()
            local current = ctrl.imageColor
            ctrl.imageColor = current
        end)
    end

    local function CreateRectSlot(prefabId, parent, isImageHint, startActive)
        local ctrl = SafeInstantiateUI(prefabId, parent)
        if not ctrl then return nil, false end
        SetupBaseTransform(ctrl, true)
        local isImg = isImageHint
        if isImg == nil then isImg = DetectIsImage(ctrl) end
        if isImg then
            -- 关闭遮罩与柔边以保持直角像素边缘锐利（命名回调零闭包分配）
            pcall(_rc.InitRectImg, ctrl)
        else
            pcall(_rc.InitRectTxt, ctrl)
        end
        local act = (startActive == true)
        if not act then ctrl:SetActive(false) end
        return {
            ctrl = ctrl, isImg = isImg, active = act, vis = false,
            x = -99999, y = -99999, w = -1, h = -1, col = -1,
        }, isImg
    end

    local function CreateTextSlot(prefabId, parent, startActive)
        local ctrl = SafeInstantiateUI(prefabId, parent)
        if not ctrl then return nil end
        SetupBaseTransform(ctrl, true)
        pcall(_rc.InitTextSlot, ctrl)
        local act = (startActive == true)
        if not act then ctrl:SetActive(false) end
        return {
            ctrl = ctrl, isImg = false, active = act, vis = false, mode = 0,
            x = -99999, y = -99999, w = -1, h = -1,
            col = -1, text = "", fs = -1, minFs = 10, fc = -1, bg = _rc.C.TRANS,
            align = -1, valign = 1, outOn = false, outCol = -1,
        }
    end

    local function EnsureRectSlot(self, pool, idx, maxCap, isUiRect)
        local s = pool[idx]
        if s then return s end
        if idx > maxCap or not self.root then return nil end
        local anchor = isUiRect and self.anchorUiText or self.anchorWorldText
        -- 保持数组零空洞与严格升序 Sibling Z 序，支持分块锚定桶安全跳跃写入
        local curLen = #pool
        if idx > curLen + 1 then
            for fill = curLen + 1, idx - 1 do
                local gap = CreateRectSlot(self.rectPrefabId, self.root, self.rectIsImage, false)
                if not gap then return nil end
                pool[fill] = gap
                InsertBeforeAnchor(gap.ctrl, anchor)
            end
        end
        local created = CreateRectSlot(self.rectPrefabId, self.root, self.rectIsImage, true)
        if not created then return nil end
        pool[idx] = created
        InsertBeforeAnchor(created.ctrl, anchor)
        return created
    end

    local function EnsureTextSlot(self, pool, idx, maxCap, isUiText)
        local s = pool[idx]
        if s then return s end
        if idx > maxCap or not self.root then return nil end
        local created = CreateTextSlot(self.textPrefabId, self.root, true)
        if not created then return nil end
        pool[idx] = created
        InsertBeforeAnchor(created.ctrl, isUiText and self.anchorSignText or self.anchorUiRect)
        return created
    end

    function Renderer:HasActiveTouches()
        for i = 1, #self.touchSlotList do
            local ts = self.touchSlotList[i]
            if ts and ts.activeTouches and next(ts.activeTouches) ~= nil then
                return true
            end
        end
        return false
    end

    function Renderer:ReleaseAllTouches()
        for i = 1, #self.touchSlotList do
            local ts = self.touchSlotList[i]
            if ts and ts.activeTouches then
                for tid in pairs(ts.activeTouches) do
                    ts.activeTouches[tid] = nil
                    if ts.downPosX then ts.downPosX[tid] = nil; ts.downPosY[tid] = nil end
                    if ts.onUp then ts.onUp(tid) end
                end
            end
        end
        for i = 1, #self.clickSlots do
            local cs = self.clickSlots[i]
            if cs then
                local wasPressed = cs.pressed
                cs.pressed = false
                cs.downX = nil
                cs.downY = nil
                if wasPressed and cs.onUp then cs.onUp() end
                if cs.activeTouches then
                    for tid in pairs(cs.activeTouches) do
                        cs.activeTouches[tid] = nil
                        if cs.onUp then cs.onUp(tid) end
                    end
                end
            end
        end
    end

    function Renderer:SetMinimized(minFlag)
        self.minimized = (minFlag == true)
        local bg = self.backdropCtrl
        if bg and bg.ctrl and bg.ctrl.alive then
            if self.minimized then
                bg.ctrl:SetVisible(false)
                bg.ctrl:SetActive(false)
                bg.vis = false
                bg.active = false
            else
                bg.ctrl:SetActive(true)
                bg.ctrl:SetVisible(true)
                bg.vis = true
                bg.active = true
            end
        end
        self.uiTextDirty = true
        self.prevFrameDrawWorld = false
        self.curFrameDrawWorld = false
        self.b1Theme = -1
        self.b2Map = nil
        self.b2Anchored = false
    end

    -- 增量隐藏 (used+1 .. prevUsed) 避免空扫
    local function HideUnused(pool, used, prevUsed)
        local hi = Util.Min(#pool, prevUsed or #pool)
        for i = used + 1, hi do
            local s = pool[i]
            if s and s.vis then
                s.vis = false
                if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end
                if s.pressed then
                    s.pressed = false
                    s.downX = nil
                    s.downY = nil
                    if s.onUp then s.onUp() end
                end
                if s.activeTouches then
                    for tid in pairs(s.activeTouches) do
                        s.activeTouches[tid] = nil
                        if s.onUp then s.onUp(tid) end
                    end
                    s.onDown = nil; s.onUp = nil; s.onClick = nil
                end
            end
        end
    end

    -- 使用 SetActive(false) 休眠闲置槽位，不销毁重建、不扰动 Z 序
    local function HibernatePool(pool, keepActiveTo, curHigh, maxPerCall)
        local hi = Util.Min(#pool, curHigh or #pool)
        if hi <= keepActiveTo then return hi end
        local stopAt = keepActiveTo
        if maxPerCall and (hi - keepActiveTo) > maxPerCall then
            stopAt = hi - maxPerCall
        end
        for i = hi, stopAt + 1, -1 do
            local s = pool[i]
            if s and s.active and not s.vis then
                s.active = false
                if s.ctrl and s.ctrl.alive then s.ctrl:SetActive(false) end
            end
        end
        return stopAt
    end

    function Renderer:TrimPools(isPlaying, lang)
        self.inGameplayMode = (isPlaying == true)
        if lang then self.lastLang = lang end
        local isNative = not M.IsPixelTextMode()
        local wrKeep = isPlaying and 220 or 160
        local wtKeep = isNative and (isPlaying and 6 or 4) or (isPlaying and 16 or 8)
        local urKeep = isPlaying and 48  or 36
        local utKeep = isNative and (isPlaying and 12 or 40) or (isPlaying and 340 or 600)

        HideUnused(self.worldRects, wrKeep, self.prevWorldRectUsed)
        HideUnused(self.worldTexts, wtKeep, self.prevWorldTextUsed)
        HideUnused(self.uiRects,    urKeep, self.prevUiRectUsed)
        HideUnused(self.uiTexts,    utKeep, self.prevUiTextUsed)
        self.prevWorldRectUsed = Util.Min(self.prevWorldRectUsed or 0, wrKeep)
        self.prevWorldTextUsed = Util.Min(self.prevWorldTextUsed or 0, wtKeep)
        self.prevUiRectUsed    = Util.Min(self.prevUiRectUsed or 0, urKeep)
        self.prevUiTextUsed    = Util.Min(self.prevUiTextUsed or 0, utKeep)
        self.uiTextDirty = true
        self.wrActiveHigh = HibernatePool(self.worldRects, wrKeep, self.wrActiveHigh, nil)
        self.wtActiveHigh = HibernatePool(self.worldTexts, wtKeep, self.wtActiveHigh, nil)
        self.urActiveHigh = HibernatePool(self.uiRects,    urKeep, self.urActiveHigh, nil)
        self.utActiveHigh = HibernatePool(self.uiTexts,    utKeep, self.utActiveHigh, nil)

        if not isPlaying then
            self:HideSignTextsNow()
            self.signActiveHigh = HibernatePool(self.signTexts, 0, self.signActiveHigh, nil)
            self.signKeyIdx = -1
            self.signIdleFrames = 0
        elseif isNative and self.signActiveHigh > 4 then
            -- 原生模式仅需 2 个告示牌文本框，立即休眠多余点阵槽
            self.signActiveHigh = HibernatePool(self.signTexts, 2, self.signActiveHigh, nil)
        end
        self.wrIdleFrames = 0
        self.wtIdleFrames = 0
        self.urIdleFrames = 0
        self.utIdleFrames = 0
        self.prevFrameDrawWorld = false
        self.curFrameDrawWorld = false
        self.b1Theme = -1
        self.b2Map = nil
        self.b2Anchored = false
    end

    function Renderer:ResetTextPools()
        self.uiTextPeak = 0
        self.worldTextPeak = 0
        self.textOverflowPeak = 0
        self.uiTextDirty = true
        self.prevUiTextCmdCount = 0
        local function resetPool(pool)
            local clearCol = ToColor(RGBA(0, 0, 0, 0))
            for i = 1, #pool do
                local s = pool[i]
                if s and s.ctrl and s.ctrl.alive then
                    if s.active or s.vis then
                        pcall(function()
                            s.ctrl.text = ""
                            s.ctrl.bgColor = clearCol
                            s.ctrl.enableOutline = false
                            s.ctrl:SetVisible(false)
                        end)
                        s.text = ""
                        s.outOn = false
                    else
                        -- 休眠槽影子状态置 nil，确保唤醒切模式时必清空旧文本与描边
                        s.text = nil
                        s.outOn = nil
                    end
                    s.vis = false
                    s.mode = 0
                    s.col = -1
                    s.fs = -1
                    s.minFs = -1
                    s.fc = -1
                    s.bg = -1
                    s.align = -1
                    s.valign = -1
                    s.outCol = -1
                end
            end
        end
        resetPool(self.worldTexts)
        resetPool(self.uiTexts)
        resetPool(self.signTexts)
        for i = 1, #self.touchVisList do
            local tb = self.touchVisList[i]
            if tb then
                resetPool(tb.textSlots)
                tb.usedText = 0
                tb.lastLbl = nil
                tb.lastMode = ""
            end
        end
        self.worldTextUsed = 0
        self.uiTextUsed = 0
        self.prevWorldTextUsed = 0
        self.prevUiTextUsed = 0
        self.signRevealed = 0
        self.signKeyIdx = -1
    end

    function Renderer:RefreshCanvasMetrics()
        local isMob = false
        if game and game.GetDevice and Enum and Enum.Device then
            local okD, dev = pcall(game.GetDevice)
            if okD and dev ~= nil and ((Enum.Device.Mobile ~= nil and dev == Enum.Device.Mobile) or (Enum.Device.MobileController ~= nil and dev == Enum.Device.MobileController)) then
                isMob = true
            end
        end
        self.isMobileDevice = isMob

        local cw, ch = 1920.0, 1080.0
        if game and game.GetUICanvasSize then
            local ok, w, h = pcall(game.GetUICanvasSize)
            if ok and Util.IsFinite(w) and Util.IsFinite(h) and w > 64 and h > 64 then
                cw, ch = w, h
            end
        end
        local prevScale, prevVx0, prevVx1, prevVy0, prevVy1 = self.scale, self.viewX0, self.viewX1, self.viewY0, self.viewY1
        self.canvasW = cw
        self.canvasH = ch
        self.scale = Util.Min(cw / LOGIC_W, ch / LOGIC_H)
        local sc = Util.Max(0.1, self.scale)

        -- 1. 安全区逻辑视口（HUD、面板与触控按键避让刘海/挖孔区）
        local safeW = Util.Clamp(cw / sc, LOGIC_W, 720.0)
        local safeH = Util.Clamp(ch / sc, LOGIC_H, 360.0)
        self.safeW  = safeW
        self.safeH  = safeH
        self.safeX0 = (LOGIC_W - safeW) * 0.5
        self.safeX1 = self.safeX0 + safeW
        self.safeY0 = (LOGIC_H - safeH) * 0.5
        self.safeY1 = self.safeY0 + safeH

        -- 2. 全出血世界渲染视口（GetUICanvasSize 在移动端已扣安全区，外延 bleedX/bleedY 填满屏幕边缘）
        local bleedX = isMob and 84.0 or 16.0
        local bleedY = isMob and 24.0 or 8.0
        self.bleedX = bleedX
        self.bleedY = bleedY
        self.viewX0 = self.safeX0 - bleedX
        self.viewX1 = self.safeX1 + bleedX
        self.viewY0 = self.safeY0 - bleedY
        self.viewY1 = self.safeY1 + bleedY
        self.viewW  = self.viewX1 - self.viewX0
        self.viewH  = self.viewY1 - self.viewY0
        self.effMinX = self.viewX0
        self.effMaxX = self.viewX1
        if self.scale ~= prevScale or self.viewX0 ~= prevVx0 or self.viewX1 ~= prevVx1
            or self.viewY0 ~= prevVy0 or self.viewY1 ~= prevVy1 then
            self.prevFrameDrawWorld = false
            self.curFrameDrawWorld = false
            self.b1Theme = -1
            self.b2Map = nil
            self.b2Anchored = false
        end

        -- 3. 镜头裁剪视口（宽屏手机补偿左右安全区边距，使关卡边缘贴合屏幕边）
        local camNotchPad = (isMob and safeW > LOGIC_W + 2.0) and 26.0 or 0.0
        self.camViewW = safeW + camNotchPad * 2.0
        self.camViewH = safeH
    end

    function Renderer:Init(root, rectPrefabId, textPrefabId, clickPrefabId)
        self.root = root
        self.textPrefabId = textPrefabId or 0
        self.rectPrefabId = (rectPrefabId and rectPrefabId > 0) and rectPrefabId or self.textPrefabId
        self.clickPrefabId = clickPrefabId or 0
        self:RefreshCanvasMetrics()

        if self.textPrefabId <= 0 or not root then
            self.ready = false
            return false
        end

        local bgSlot, isImg = CreateRectSlot(self.rectPrefabId, root, nil, true)
        if not bgSlot then
            self.ready = false
            return false
        end
        self.rectIsImage = isImg
        self.rectCtrlType = isImg and "ClientUIImageControl" or "ClientUITextBoxControl"
        pcall(function()
            if typeof then
                local tn = typeof(bgSlot.ctrl)
                if tn then self.rectCtrlType = tostring(tn) end
            end
            if isImg then
                if bgSlot.ctrl.imageId ~= nil then self.rectImageId = tostring(bgSlot.ctrl.imageId) end
                if bgSlot.ctrl.imageType ~= nil then self.rectImageType = tostring(bgSlot.ctrl.imageType) end
            end
        end)
        self.backdropCtrl = bgSlot
        bgSlot.ctrl:SetVisible(true)
        bgSlot.vis = true
        bgSlot.active = true
        self.backdropSiblingIdx = 0
        pcall(function()
            if bgSlot.ctrl.GetSiblingIndex then
                self.backdropSiblingIdx = bgSlot.ctrl:GetSiblingIndex() or 0
            end
        end)

        -- 按 7 层顺序初始化休眠池与 6 个层级锚点
        local wrInit = Util.Min(CONFIG.POOL_WORLD_RECTS, CONFIG.POOL_WORLD_RECTS_INIT or 180)
        local wtInit = Util.Min(CONFIG.POOL_WORLD_TEXTS, CONFIG.POOL_WORLD_TEXTS_INIT or 8)
        local urInit = Util.Min(CONFIG.POOL_UI_RECTS,    CONFIG.POOL_UI_RECTS_INIT or 36)
        local utInit = M.IsPixelTextMode()
            and Util.Min(CONFIG.POOL_UI_TEXTS, CONFIG.POOL_UI_TEXTS_INIT or 220)
            or  Util.Min(CONFIG.POOL_UI_TEXTS, CONFIG.POOL_UI_TEXTS_NATIVE_INIT or 36)

        -- Layer 1: worldRects
        for i = 1, wrInit do
            local s = CreateRectSlot(self.rectPrefabId, root, isImg, false)
            if not s then break end
            self.worldRects[i] = s
        end
        self.anchorWorldText = CreateAnchor(self.textPrefabId, root)

        -- Layer 2: worldTexts
        for i = 1, wtInit do
            local s = CreateTextSlot(self.textPrefabId, root, false)
            if not s then break end
            self.worldTexts[i] = s
        end
        self.anchorUiRect = CreateAnchor(self.textPrefabId, root)

        -- Layer 3: uiRects
        for i = 1, urInit do
            local s = CreateRectSlot(self.rectPrefabId, root, isImg, false)
            if not s then break end
            self.uiRects[i] = s
        end
        self.anchorUiText = CreateAnchor(self.textPrefabId, root)

        -- Layer 4: uiTexts
        for i = 1, utInit do
            local s = CreateTextSlot(self.textPrefabId, root, false)
            if not s then break end
            self.uiTexts[i] = s
        end
        self.anchorSignText = CreateAnchor(self.textPrefabId, root)

        -- Layer 5: signTexts（惰性创建）
        self.anchorTouchVis = CreateAnchor(self.textPrefabId, root)

        -- Layer 6: 手机触控键独立视觉层（16 键边框/底色）
        local TOUCH_KEYS = {
            "LEFT", "RIGHT", "DOWN", "JUMP", "RUN", "RUN_LOCK",
            "FLIP", "SHOOT", "ROLE0", "ROLE1", "ROLE2",
            "PAUSE", "EXIT", "CONFIRM", "CANCEL", "RESUME_MINI",
        }
        for kIdx = 1, #TOUCH_KEYS do
            local btnId = TOUCH_KEYS[kIdx]
            local bdrSlot  = CreateRectSlot(self.rectPrefabId, root, isImg, false)
            local fillSlot = CreateRectSlot(self.rectPrefabId, root, isImg, false)
            if bdrSlot and fillSlot then
                local tb = {
                    key = btnId, bdrSlot = bdrSlot, fillSlot = fillSlot,
                    textSlots = {}, usedText = 0, textActiveHigh = 0,
                    vis = false, lastLx = -99999, lastLy = -99999, lastLw = -1, lastLh = -1,
                    lastFill = -1, lastBdr = -1, lastLbl = nil, lastTCol = -1, lastFs = -1,
                    lastScale = -1, lastMode = "",
                }
                self.touchVisBtns[btnId] = tb
                self.touchVisList[#self.touchVisList + 1] = tb
            end
        end
        self.anchorClicks = CreateAnchor(self.textPrefabId, root)

        -- Layer 7: clickSlots + touchSlots（最顶层热区，零每事件闭包分配）
        if self.clickPrefabId > 0 then
            local function readTouchId(evData)
                if evData ~= nil then
                    local ok, tid = pcall(_rc.GetTouchId, evData)
                    if ok and tid ~= nil then return tid end
                end
                return 0
            end

            local function readUiPos(evData)
                if not evData or not evData.GetUIPos then return nil, nil end
                local ok, a, b = pcall(_rc.GetUiPos, evData)
                if not ok then return nil, nil end
                if Util.IsFinite(a) and Util.IsFinite(b) then return a, b end
                if type(a) == "table" or type(a) == "userdata" then
                    local ok2, vx, vy = pcall(_rc.GetXY, a)
                    if ok2 and Util.IsFinite(vx) and Util.IsFinite(vy) then return vx, vy end
                end
                return nil, nil
            end

            -- 7A. 菜单直点区池
            for i = 1, CONFIG.POOL_CLICK_AREAS do
                local ctrl = SafeInstantiateUI(self.clickPrefabId, root)
                if not ctrl then break end
                if i == 1 and typeof then
                    local okT, tn = pcall(typeof, ctrl)
                    if okT and tn then self.clickCtrlType = tostring(tn) end
                end
                SetupBaseTransform(ctrl, true)
                pcall(function()
                    ctrl.raycastTarget = true
                    ctrl.interactable = true
                end)
                local slot = {
                    ctrl = ctrl, active = true, vis = false, x = -99999, y = -99999, w = -1, h = -1,
                    lw = 0, lh = 0, downX = nil, downY = nil,
                    onDown = nil, onUp = nil, onClick = nil, activeTouches = {}, pressed = false,
                }
                if ctrl.AddCursorEventListener and Enum and Enum.CursorEventType then
                    local CE = Enum.CursorEventType
                    ctrl:AddCursorEventListener(CE.CursorDown, function(evData)
                        if not slot.vis then return end
                        if not slot.pressed then
                            slot.pressed = true
                            local dx, dy = readUiPos(evData)
                            slot.downX = dx
                            slot.downY = dy
                            if slot.onDown then slot.onDown(evData) end
                        end
                    end)
                    ctrl:AddCursorEventListener(CE.CursorUp, function(evData)
                        if not slot.vis or not slot.pressed then return end
                        local dx, dy = slot.downX, slot.downY
                        slot.pressed = false
                        slot.downX = nil
                        slot.downY = nil
                        if slot.onUp then slot.onUp(evData) end
                        -- 相对按下点位移保护：明显拖离按钮区域后释放则取消点击
                        if dx and dy and self.scale > 0.01 then
                            local ux, uy = readUiPos(evData)
                            if ux and uy then
                                local limX = Util.Clamp((slot.lw or 0) * 0.5 + 10.0, 20.0, 64.0)
                                local limY = Util.Clamp((slot.lh or 0) * 0.65 + 10.0, 18.0, 48.0)
                                if (Util.Abs(ux - dx) / self.scale) > limX or (Util.Abs(uy - dy) / self.scale) > limY then
                                    return
                                end
                            end
                        end
                        if slot.onClick then slot.onClick(evData) end
                    end)
                    if CE.CursorCancel then
                        ctrl:AddCursorEventListener(CE.CursorCancel, function(evData)
                            local wasPressed = slot.pressed
                            slot.pressed = false
                            slot.downX = nil
                            slot.downY = nil
                            if wasPressed and slot.onUp then slot.onUp(evData) end
                        end)
                    end
                    ctrl:AddCursorEventListener(CE.CursorClick, function(evData)
                        if not slot.vis then return end
                        if slot.pressed then
                            local dx, dy = slot.downX, slot.downY
                            slot.pressed = false
                            slot.downX = nil
                            slot.downY = nil
                            if slot.onUp then slot.onUp(evData) end
                            if dx and dy and self.scale > 0.01 then
                                local ux, uy = readUiPos(evData)
                                if ux and uy then
                                    local limX = Util.Clamp((slot.lw or 0) * 0.5 + 10.0, 20.0, 64.0)
                                    local limY = Util.Clamp((slot.lh or 0) * 0.65 + 10.0, 18.0, 48.0)
                                    if (Util.Abs(ux - dx) / self.scale) > limX or (Util.Abs(uy - dy) / self.scale) > limY then
                                        return
                                    end
                                end
                            end
                            if slot.onClick then slot.onClick(evData) end
                        end
                    end)
                end
                self.clickSlots[i] = slot
            end

            -- 7B. 手机端固定触控槽（不绑定 CursorExit，保证多指同时按下与稳定长按）
            for kIdx = 1, #TOUCH_KEYS do
                local btnId = TOUCH_KEYS[kIdx]
                local ctrl = SafeInstantiateUI(self.clickPrefabId, root)
                if not ctrl then break end
                SetupBaseTransform(ctrl, true)
                pcall(function()
                    ctrl.raycastTarget = true
                    ctrl.interactable = true
                end)
                local isDir = (btnId == "LEFT" or btnId == "RIGHT")
                local isRun = (btnId == "RUN")
                local slot = {
                    key = btnId, ctrl = ctrl, active = true, vis = false,
                    x = -99999, y = -99999, w = -1, h = -1,
                    lx = 0, ly = 0, lw = 0, lh = 0,
                    onDown = nil, onUp = nil, onSlide = nil,
                    activeTouches = {}, downPosX = {}, downPosY = {},
                }
                local function releaseSlotTouch(evData)
                    local tid = readTouchId(evData)
                    if slot.activeTouches[tid] then
                        slot.activeTouches[tid] = nil
                        slot.downPosX[tid] = nil; slot.downPosY[tid] = nil
                        if slot.onUp then slot.onUp(tid) end
                    elseif next(slot.activeTouches) ~= nil then
                        for k in pairs(slot.activeTouches) do
                            slot.activeTouches[k] = nil
                            slot.downPosX[k] = nil; slot.downPosY[k] = nil
                            if slot.onUp then slot.onUp(k) end
                        end
                    end
                end
                if ctrl.AddCursorEventListener and Enum and Enum.CursorEventType then
                    local CE = Enum.CursorEventType
                    ctrl:AddCursorEventListener(CE.CursorDown, function(evData)
                        if not slot.vis then return end
                        local tid = readTouchId(evData)
                        if slot.activeTouches[tid] then return end
                        slot.activeTouches[tid] = true
                        if isRun then
                            local dx, dy = readUiPos(evData)
                            if dx and dy then slot.downPosX[tid] = dx; slot.downPosY[tid] = dy end
                        end
                        if slot.onDown then slot.onDown(tid, evData) end
                    end)
                    ctrl:AddCursorEventListener(CE.CursorUp, releaseSlotTouch)
                    if CE.CursorCancel then
                        ctrl:AddCursorEventListener(CE.CursorCancel, releaseSlotTouch)
                    end
                    if isDir and CE.CursorDrag then
                        ctrl:AddCursorEventListener(CE.CursorDrag, function(evData)
                            if (not self.allowDirSlide) or (not slot.vis) or (not slot.onSlide) or (not evData) then return end
                            local tid = readTouchId(evData)
                            if not slot.activeTouches[tid] then return end
                            local ux = readUiPos(evData)
                            if ux and self.scale > 0.01 then
                                local lx = LOGIC_W * 0.5 + (ux - self.canvasW * 0.5) / self.scale
                                if lx < self.dirMidX - 3.0 then
                                    slot.onSlide(tid, "LEFT")
                                elseif lx > self.dirMidX + 3.0 then
                                    slot.onSlide(tid, "RIGHT")
                                end
                            end
                        end)
                    elseif isRun and CE.CursorDrag then
                        -- 冲刺防粘滞：拇指大幅滑离按下点 (>56 逻辑像素) 时释放
                        ctrl:AddCursorEventListener(CE.CursorDrag, function(evData)
                            if not slot.vis or not evData then return end
                            local tid = readTouchId(evData)
                            if not slot.activeTouches[tid] then return end
                            local dpx, dpy = slot.downPosX[tid], slot.downPosY[tid]
                            if not dpx then return end
                            local ux, uy = readUiPos(evData)
                            if ux and uy and self.scale > 0.01 then
                                local maxDrag = 56.0
                                if (Util.Abs(ux - dpx) / self.scale) > maxDrag or (Util.Abs(uy - dpy) / self.scale) > maxDrag then
                                    slot.activeTouches[tid] = nil
                                    slot.downPosX[tid] = nil; slot.downPosY[tid] = nil
                                    if slot.onUp then slot.onUp(tid) end
                                end
                            end
                        end)
                    end
                end
                self.touchSlots[btnId] = slot
                self.touchSlotList[#self.touchSlotList + 1] = slot
            end
        end

        self.ready = true
        return true
    end

    function Renderer:Destroy()
        local function destroyPool(list)
            for i = 1, #list do
                local s = list[i]
                if s and s.ctrl and s.ctrl.alive then
                    pcall(game.DestroyClientUIControl, s.ctrl)
                end
                list[i] = nil
            end
        end
        local function destroyOne(ctrl)
            if ctrl and ctrl.alive then pcall(game.DestroyClientUIControl, ctrl) end
        end
        if self.backdropCtrl and self.backdropCtrl.ctrl and self.backdropCtrl.ctrl.alive then
            pcall(game.DestroyClientUIControl, self.backdropCtrl.ctrl)
        end
        self.backdropCtrl = nil
        destroyPool(self.worldRects)
        destroyPool(self.worldTexts)
        destroyPool(self.uiRects)
        destroyPool(self.uiTexts)
        destroyPool(self.signTexts)
        for i = 1, #self.touchVisList do
            local tb = self.touchVisList[i]
            if tb then
                if tb.bdrSlot then destroyOne(tb.bdrSlot.ctrl) end
                if tb.fillSlot then destroyOne(tb.fillSlot.ctrl) end
                destroyPool(tb.textSlots)
            end
            self.touchVisList[i] = nil
        end
        self.touchVisBtns = {}
        destroyOne(self.anchorWorldText); self.anchorWorldText = nil
        destroyOne(self.anchorUiRect);    self.anchorUiRect = nil
        destroyOne(self.anchorUiText);    self.anchorUiText = nil
        destroyOne(self.anchorSignText);  self.anchorSignText = nil
        destroyOne(self.anchorTouchVis);  self.anchorTouchVis = nil
        destroyOne(self.anchorClicks);    self.anchorClicks = nil
        destroyPool(self.clickSlots)
        destroyPool(self.touchSlotList)
        self.touchSlots = {}
        self.signRevealed = 0
        self.signKeyIdx = -1
        self.prevFrameDrawWorld = false
        self.curFrameDrawWorld = false
        self.b1Theme = -1
        self.b2Map = nil
        self.b2Anchored = false
        self.ready = false
    end

    function Renderer:BeginFrame(backdropPackedColor)
        -- 每 60 帧复查一次画布尺寸，减少桥接调用
        self.canvasPollCounter = self.canvasPollCounter + 1
        if self.canvasPollCounter >= 60 then
            self.canvasPollCounter = 0
            self:RefreshCanvasMetrics()
        end
        self.prevFrameDrawWorld = self.curFrameDrawWorld
        self.curFrameDrawWorld  = false
        self.worldRectUsed = 0
        self.worldTextUsed = 0
        self.uiRectUsed    = 0
        self.uiTextUsed    = 0
        self.uiTextCmdCount = 0
        self.clickUsed     = 0
        self.textOverflowCount = 0
        self.signActiveThisFrame = false
        self.worldRectSoftLimit = CONFIG.POOL_WORLD_RECTS
        self.worldClipX0 = nil
        self.worldClipX1 = nil
        self.effMinX = self.viewX0
        self.effMaxX = self.viewX1
        self.deferWorldText = false
        _rc.wtCount = 0
        self.pendingPuzzleMap = nil
        self.touchFrameGen = (self.touchFrameGen or 0) + 1

        local bg = self.backdropCtrl
        if (not self.minimized) and bg and bg.ctrl and bg.ctrl.alive then
            if not bg.vis then
                bg.ctrl:SetActive(true)
                bg.ctrl:SetVisible(true)
                bg.vis = true
                bg.active = true
            end
            -- 超大背景底板覆盖宽屏与安全区外延，遮挡背后 3D 场景
            local cw, ch = self.canvasW * 2.0 + 1200.0, self.canvasH * 2.0 + 1200.0
            if bg.w ~= cw or bg.h ~= ch then
                bg.ctrl:SetAnchoredPosition(0.0, 0.0)
                bg.ctrl:SetSizeDelta(cw, ch)
                bg.w = cw; bg.h = ch
            end
            local col = backdropPackedColor or _rc.C.BG_DEF
            if bg.col ~= col then
                bg.col = col
                if bg.isImg then bg.ctrl.imageColor = ToColor(col)
                else bg.ctrl.bgColor = ToColor(col) end
            end
        end
    end

    -- 逻辑坐标 (左上角原点, Y向下) -> 千星奇域 UI 坐标 (父中心原点, Y向上)
    local function ApplyRectSlot(self, s, lx, ly, lw, lh, col)
        if lw <= 0.0 or lh <= 0.0 then return end
        local sc = self.scale
        local ux = (lx + lw * 0.5 - HALF_LOGIC_W) * sc
        local uy = (HALF_LOGIC_H - (ly + lh * 0.5)) * sc
        local uw = lw * sc
        local uh = lh * sc
        local c = s.ctrl
        if not s.active then c:SetActive(true); s.active = true end
        if not s.vis then c:SetVisible(true); s.vis = true end
        if s.x ~= ux or s.y ~= uy then c:SetAnchoredPosition(ux, uy); s.x = ux; s.y = uy end
        if s.w ~= uw or s.h ~= uh then c:SetSizeDelta(uw, uh); s.w = uw; s.h = uh end
        if s.col ~= col then
            s.col = col
            if s.isImg then c.imageColor = ToColor(col)
            else c.bgColor = ToColor(col) end
        end
    end

    local function HideWorldSlotRange(wrs, i0, i1)
        for k = i0, i1 do
            local s = wrs[k]
            if s and s.vis then
                s.vis = false
                if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end
            end
        end
    end

    -- 固定槽位写入（视差背景环与分块地形锚定桶专用：离屏只隐藏该槽，永不牵连后序槽位位移）
    local function PlaceFixedWorldRect(self, slotIdx, lx, ly, lw, lh, col)
        local minX = self.effMinX
        local maxX = self.effMaxX
        local x0 = (lx > minX) and lx or minX
        local vy0 = self.viewY0
        local y0 = (ly > vy0) and ly or vy0
        local rx1 = lx + lw
        local x1 = (rx1 < maxX) and rx1 or maxX
        local ry1 = ly + lh
        local vy1 = self.viewY1
        local y1 = (ry1 < vy1) and ry1 or vy1
        if x1 <= x0 or y1 <= y0 then
            local s = self.worldRects[slotIdx]
            if s and s.vis then
                s.vis = false
                if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end
            end
            return
        end
        local s = EnsureRectSlot(self, self.worldRects, slotIdx, CONFIG.POOL_WORLD_RECTS, false)
        if not s then return end
        ApplyRectSlot(self, s, x0, y0, x1 - x0, y1 - y0, col)
    end

    -- 横跨全屏宽度的背景条（用于标题页宽屏天空与地面无缝铺满）
    function Renderer:FullSpanWorldRect(ly, lh, col)
        local sc = Util.Max(0.1, self.scale)
        local fullW = Util.Max(self.viewW + 120.0, (self.canvasW / sc) + 280.0)
        local x0 = (LOGIC_W - fullW) * 0.5
        local idx = self.worldRectUsed + 1
        local s = EnsureRectSlot(self, self.worldRects, idx, CONFIG.POOL_WORLD_RECTS, false)
        if not s then return end
        self.worldRectUsed = idx
        ApplyRectSlot(self, s, x0, ly, fullW, lh, col)
    end

    function Renderer:WorldRect(lx, ly, lw, lh, col)
        local minX = self.effMinX
        local maxX = self.effMaxX
        local x0 = (lx > minX) and lx or minX
        local vy0 = self.viewY0
        local y0 = (ly > vy0) and ly or vy0
        local rx1 = lx + lw
        local x1 = (rx1 < maxX) and rx1 or maxX
        local ry1 = ly + lh
        local vy1 = self.viewY1
        local y1 = (ry1 < vy1) and ry1 or vy1
        if x1 <= x0 or y1 <= y0 then return end
        local idx = self.worldRectUsed + 1
        local lim = self.worldRectSoftLimit or CONFIG.POOL_WORLD_RECTS
        if idx > lim then return end
        local s = EnsureRectSlot(self, self.worldRects, idx, CONFIG.POOL_WORLD_RECTS, false)
        if not s then return end
        self.worldRectUsed = idx
        ApplyRectSlot(self, s, x0, y0, x1 - x0, y1 - y0, col)
    end

    function Renderer:WorldBorderOnly(lx, ly, lw, lh, col, t)
        t = t or 1.0
        self:WorldRect(lx, ly, lw, t, col)
        self:WorldRect(lx, ly + lh - t, lw, t, col)
        self:WorldRect(lx, ly, t, lh, col)
        self:WorldRect(lx + lw - t, ly, t, lh, col)
    end

    function Renderer:WorldOutlineBox(lx, ly, lw, lh, fillCol, borderCol, borderPx)
        local b = borderPx or 1.2
        if borderCol then
            self:WorldRect(lx, ly, lw, lh, borderCol)
            self:WorldRect(lx + b, ly + b, lw - b * 2, lh - b * 2, fillCol)
        else
            self:WorldRect(lx, ly, lw, lh, fillCol)
        end
    end

    function Renderer:UiRect(lx, ly, lw, lh, col)
        -- 零宽/零高矩形不占用槽位，由 HideUnused 隐藏旧帧避免残留
        if lw <= 0.0 or lh <= 0.0 then return end
        local idx = self.uiRectUsed + 1
        local s = EnsureRectSlot(self, self.uiRects, idx, CONFIG.POOL_UI_RECTS, true)
        if not s then return end
        self.uiRectUsed = idx
        ApplyRectSlot(self, s, lx, ly, lw, lh, col)
    end

    -- 横跨全屏宽度的 UI 底条/遮罩
    function Renderer:FullSpanUiRect(ly, lh, col)
        local sc = Util.Max(0.1, self.scale)
        local fullW = Util.Max(self.viewW + 120.0, (self.canvasW / sc) + 280.0)
        local x0 = (LOGIC_W - fullW) * 0.5
        self:UiRect(x0, ly, fullW, lh, col)
    end

    function Renderer:UiOutlineBox(lx, ly, lw, lh, fillCol, borderCol, borderPx)
        local b = borderPx or 1.2
        if borderCol then
            self:UiRect(lx, ly, lw, lh, borderCol)
            self:UiRect(lx + b, ly + b, lw - b * 2, lh - b * 2, fillCol)
        else
            self:UiRect(lx, ly, lw, lh, fillCol)
        end
    end

    function Renderer:UiBorderOnly(lx, ly, lw, lh, col, t)
        t = t or 1.0
        self:UiRect(lx, ly, lw, t, col)
        self:UiRect(lx, ly + lh - t, lw, t, col)
        self:UiRect(lx, ly, t, lh, col)
        self:UiRect(lx + lw - t, ly, t, lh, col)
    end

    -- 双模式文字引擎（native 原生文本 / pixel 点阵合批）
    local function PushPixelRect(self, pool, usedField, lx, ly, lw, lh, col)
        local idx = self[usedField] + 1
        local isUi = (usedField == "uiTextUsed")
        local maxCap = isUi and CONFIG.POOL_UI_TEXTS or CONFIG.POOL_WORLD_TEXTS
        local s = EnsureTextSlot(self, pool, idx, maxCap, isUi)
        if not s then
            self.textOverflowCount = self.textOverflowCount + 1
            return false
        end
        self[usedField] = idx
        if s.mode ~= 1 then
            s.mode = 1
            s.bg = -1
            if s.text ~= "" then s.ctrl.text = ""; s.text = "" end
            if s.outOn ~= false then s.ctrl.enableOutline = false; s.outOn = false end
        end
        ApplyRectSlot(self, s, lx, ly, lw, lh, col)
        return true
    end

    local function PixelPiece(txt, i)
        local b = string.byte(txt, i)
        if b < 128 then return string.char(b), i + 1 end
        if b >= 240 then return string.sub(txt, i, i + 3), i + 4 end
        if b >= 224 then return string.sub(txt, i, i + 2), i + 3 end
        if b >= 192 then return string.sub(txt, i, i + 1), i + 2 end
        return "?", i + 1
    end

    local function NormalizePixelText(txt)
        local chars = {}
        local i, n = 1, #txt
        while i <= n do
            local b = string.byte(txt, i)
            if b == 10 then
                chars[#chars + 1] = "\n"
                i = i + 1
            elseif b == 13 then
                i = i + 1
            elseif b < 128 then
                local ch = string.char(b)
                if b >= 97 and b <= 122 then ch = string.upper(ch) end
                if ch == " " or PIXEL_RECTS[ch] then chars[#chars + 1] = ch else chars[#chars + 1] = "?" end
                i = i + 1
            else
                local ch, nextI = PixelPiece(txt, i)
                if ch == "\194\160" then ch = " "
                elseif not CJK_RECTS[ch] then ch = "?" end
                chars[#chars + 1] = ch
                i = nextI
            end
        end
        return table.concat(chars)
    end

    -- Widths are in 1/16 em units; ASCII keeps the original 3x5 proportions.
    local function PixelAdvance(ch)
        return (#ch == 1 and (string.byte(ch) or 128) < 128) and 12.8 or 17.0
    end

    local function PixelInk(ch)
        if #ch == 1 and (string.byte(ch) or 128) < 128 then return 9.6 end
        return CJK_INK[ch] or 15.0
    end

    local ClosingPixel = {
        ["，"] = true, ["。"] = true, ["！"] = true, ["？"] = true, ["；"] = true, ["："] = true,
        ["、"] = true, ["）"] = true, ["】"] = true, ["」"] = true, [","] = true, ["."] = true,
        ["!"] = true, ["?"] = true, [";"] = true, [":"] = true, [")"] = true, ["]"] = true,
    }

    local function WrapPixelText(text, maxUnits)
        local result = {}
        for para in string.gmatch(text .. "\n", "(.-)\n") do
            local cur, curW = {}, 0.0
            local i, n = 1, #para
            while i <= n do
                local ch
                ch, i = PixelPiece(para, i)
                local w = PixelAdvance(ch)
                if #cur > 0 and curW + w > maxUnits + 0.000001 and not ClosingPixel[ch] then
                    local br = 0
                    if ch ~= " " then
                        for k = #cur, 2, -1 do
                            if cur[k] == " " then br = k; break end
                        end
                    end
                    if br > 1 then
                        local head, tail = {}, {}
                        for k = 1, br - 1 do head[#head + 1] = cur[k] end
                        for k = br + 1, #cur do tail[#tail + 1] = cur[k] end
                        result[#result + 1] = table.concat(head)
                        cur = tail
                        curW = 0.0
                        for k = 1, #cur do curW = curW + PixelAdvance(cur[k]) end
                    else
                        result[#result + 1] = table.concat(cur)
                        cur = {}
                        curW = 0.0
                    end
                end
                if #cur == 0 and ch == " " then
                    -- A space at a wrapped boundary must not indent the next line.
                elseif #cur > 0 and curW + w > maxUnits + 0.000001 and not ClosingPixel[ch] then
                    result[#result + 1] = table.concat(cur)
                    cur = { ch }
                    curW = w
                else
                    cur[#cur + 1] = ch
                    curW = curW + w
                end
            end
            result[#result + 1] = table.concat(cur)
        end
        return result
    end

    local NATIVE_OUTLINE_COL = RGBA(10, 14, 28, 228)

    local function ApplyNativeTextSlot(self, s, lx, ly, lw, lh, txt, col, fontSizeLogic, align, bgCol, outline)
        local sc = self.scale
        local fLogic = fontSizeLogic or 8.0
        local fs = Util.Clamp(Util.FastFloor(fLogic * sc + 0.5), 12, 96)
        local minFs = Util.Clamp(Util.FastFloor(fs * 0.55), 10, fs)
        local ux = (lx + lw * 0.5 - LOGIC_W * 0.5) * sc
        local uy = (LOGIC_H * 0.5 - (ly + lh * 0.5)) * sc
        local uw = Util.Max(lw * sc, fs * 1.2)
        local uh = Util.Max(lh * sc, fs * 1.38)
        local bg = bgCol or RGBA(0, 0, 0, 0)
        local al = align or 1
        -- 引擎超长文本 (>2166) 开描边会不显示，安全上限限制在 #txt <= 512
        local wantOutline = (outline == true or (outline == nil and fLogic >= 8.5)) and (#txt <= 512)

        local c = s.ctrl
        if s.mode ~= 2 then
            s.mode = 2
            -- 失效 col/bg 缓存，防止从点阵色块切回原生文本时残留底色
            s.col = -1
            s.bg = -1
            s.outOn = nil
            s.outCol = -1
            pcall(_rc.InitNativeAlign, c)
            s.valign = 1
        end
        if not s.active then c:SetActive(true); s.active = true end
        if not s.vis then c:SetVisible(true); s.vis = true end
        if s.x ~= ux or s.y ~= uy then c:SetAnchoredPosition(ux, uy); s.x = ux; s.y = uy end
        if s.w ~= uw or s.h ~= uh then c:SetSizeDelta(uw, uh); s.w = uw; s.h = uh end
        -- 先设样式属性再写 text，避免同帧重复重建字形网格
        if s.fs ~= fs then c.fontSize = fs; s.fs = fs end
        if s.minFs ~= minFs then c.minimumFontSize = minFs; s.minFs = minFs end
        if s.fc ~= col then c.fontColor = ToColor(col); s.fc = col end
        if s.bg ~= bg then c.bgColor = ToColor(bg); s.bg = bg end
        if s.outOn ~= wantOutline then
            s.outOn = wantOutline
            c.enableOutline = wantOutline
        end
        if wantOutline and s.outCol ~= NATIVE_OUTLINE_COL then
            s.outCol = NATIVE_OUTLINE_COL
            c.outlineColor = ToColor(NATIVE_OUTLINE_COL)
        end
        if s.align ~= al then
            s.align = al
            if Enum and Enum.TextHorizontalAlignment then
                local H = Enum.TextHorizontalAlignment
                c.horizontalAlignment = (al == 0) and H.Left or ((al == 2) and H.Right or H.Middle)
            end
        end
        if s.text ~= txt then c.text = txt; s.text = txt end
    end

    local function PushNativeTextToPool(self, pool, usedField, lx, ly, lw, lh, txt, col, fontSizeLogic, align, bgCol, outline)
        local idx = self[usedField] + 1
        local isUi = (usedField == "uiTextUsed")
        local maxCap = isUi and CONFIG.POOL_UI_TEXTS or CONFIG.POOL_WORLD_TEXTS
        local s = EnsureTextSlot(self, pool, idx, maxCap, isUi)
        if not s then
            self.textOverflowCount = self.textOverflowCount + 1
            return
        end
        self[usedField] = idx
        ApplyNativeTextSlot(self, s, lx, ly, lw, lh, txt, col, fontSizeLogic, align, bgCol, outline)
    end

    -- 文本排版缓存（扁平步长-5 数组）
    local textLayoutCache = {}
    local textLayoutCacheCount = 0

    local function BuildAsciiLayout(rawText, lw, lh, fontSizeLogic, align, outline)
        local unit = (fontSizeLogic or 8.0) / 5.0
        local chars = {}
        local i, n = 1, #rawText
        while i <= n do
            local b = string.byte(rawText, i)
            if b == 10 then chars[#chars + 1] = "\n"; i = i + 1
            elseif b == 13 then i = i + 1
            else
                local ch = string.char(b)
                if b >= 97 and b <= 122 then ch = string.upper(ch) end
                if ch == " " or PIXEL_RECTS[ch] then chars[#chars + 1] = ch else chars[#chars + 1] = "?" end
                i = i + 1
            end
        end
        local text = table.concat(chars)
        local maxCols = Util.FastFloor((lw / unit + 1.0) / 4.0 + 0.000001)
        if maxCols < 1 then maxCols = 1 end
        local lines = {}
        for para in string.gmatch(text .. "\n", "(.-)\n") do
            if #para <= maxCols then
                lines[#lines + 1] = para
            else
                local rest = para
                while #rest > maxCols do
                    local cut, spacePos = maxCols, nil
                    for j = cut, Util.Max(1, Util.FastFloor(cut * 0.55)), -1 do
                        if rest:sub(j, j) == " " then spacePos = j; break end
                    end
                    if spacePos and spacePos > 1 then
                        lines[#lines + 1] = rest:sub(1, spacePos - 1)
                        rest = rest:sub(spacePos + 1)
                    else
                        lines[#lines + 1] = rest:sub(1, cut)
                        rest = rest:sub(cut + 1)
                    end
                end
                lines[#lines + 1] = rest
            end
        end
        local lineStep = unit * 7.0
        local totalH = (#lines - 1) * lineStep + unit * 5.0
        local startY = (lh - totalH) * 0.5
        if totalH > lh then startY = 0.0 end
        local al = align or 1
        local dropShadow = (outline ~= false) and ((fontSizeLogic or 8.0) >= 13.0)
        local lay = {}
        local p = 0
        for li = 1, #lines do
            local line = lines[li]
            local len = #line
            if len > 0 then
                local lineW = (len * 4 - 1) * unit
                local startX = 0.0
                if al == 1 then startX = (lw - lineW) * 0.5
                elseif al == 2 then startX = lw - lineW end
                local y = startY + (li - 1) * lineStep
                if dropShadow then
                    for k = 1, len do
                        local rects = PIXEL_RECTS[line:sub(k, k)]
                        if rects then
                            local gx = startX + (k - 1) * 4 * unit + 1.2
                            for j = 1, #rects do
                                local r = rects[j]
                                lay[p + 1] = gx + r.x * unit
                                lay[p + 2] = y + r.y * unit + 1.2
                                lay[p + 3] = r.w * unit + 0.04
                                lay[p + 4] = r.h * unit + 0.04
                                lay[p + 5] = 1
                                p = p + 5
                            end
                        end
                    end
                end
                for k = 1, len do
                    local rects = PIXEL_RECTS[line:sub(k, k)]
                    if rects then
                        local gx = startX + (k - 1) * 4 * unit
                        for j = 1, #rects do
                            local r = rects[j]
                            lay[p + 1] = gx + r.x * unit
                            lay[p + 2] = y + r.y * unit
                            lay[p + 3] = r.w * unit + 0.04
                            lay[p + 4] = r.h * unit + 0.04
                            lay[p + 5] = 0
                            p = p + 5
                        end
                    end
                end
            end
        end
        return lay
    end

    local function AppendCjkLineToLayout(lay, p, line, startX, y, unit, dx, dy, shFlag)
        local scaleAscii = unit * 3.2
        local cx = startX + dx
        local i, n = 1, #line
        while i <= n do
            local ch
            ch, i = PixelPiece(line, i)
            local rects = (#ch == 1) and PIXEL_RECTS[ch] or CJK_RECTS[ch]
            if rects then
                if #ch == 1 then
                    local gy = y + dy
                    for j = 1, #rects do
                        local r = rects[j]
                        lay[p + 1] = cx + r.x * scaleAscii
                        lay[p + 2] = gy + r.y * scaleAscii
                        lay[p + 3] = r.w * scaleAscii + 0.04
                        lay[p + 4] = r.h * scaleAscii + 0.04
                        lay[p + 5] = shFlag
                        p = p + 5
                    end
                else
                    for j = 1, #rects do
                        local r = rects[j]
                        lay[p + 1] = cx + r.x * unit
                        lay[p + 2] = y + dy + (r.y - 4) * unit
                        lay[p + 3] = r.w * unit + 0.04
                        lay[p + 4] = r.h * unit + 0.04
                        lay[p + 5] = shFlag
                        p = p + 5
                    end
                end
            end
            cx = cx + PixelAdvance(ch) * unit
        end
        return p
    end

    local function BuildCjkLayout(rawText, lw, lh, fontSizeLogic, align, outline)
        EnsureCjkCompiled()
        local unit = (fontSizeLogic or 8.0) / 16.0
        local text = NormalizePixelText(rawText)
        local maxUnits = lw / unit + 0.000001
        local lines = WrapPixelText(text, maxUnits)
        local lineStep = unit * 22.4
        local totalH = (#lines - 1) * lineStep + unit * 16.0
        local startY = (lh - totalH) * 0.5
        if totalH > lh then startY = 0.0 end
        local al = align or 1
        local dropShadow = (outline ~= false) and ((fontSizeLogic or 8.0) >= 13.0)
        local lay = {}
        local p = 0
        for li = 1, #lines do
            local line = lines[li]
            if #line > 0 then
                local lineW, lastAdv, lastInk = 0.0, 0.0, 0.0
                local pi, pn = 1, #line
                while pi <= pn do
                    local ch
                    ch, pi = PixelPiece(line, pi)
                    lastAdv = PixelAdvance(ch) * unit
                    lineW = lineW + lastAdv
                    lastInk = PixelInk(ch) * unit
                end
                lineW = lineW - lastAdv + lastInk
                local startX = 0.0
                if al == 1 then startX = (lw - lineW) * 0.5
                elseif al == 2 then startX = lw - lineW end
                local y = startY + (li - 1) * lineStep
                if dropShadow then
                    p = AppendCjkLineToLayout(lay, p, line, startX, y, unit, 1.2, 1.2, 1)
                end
                p = AppendCjkLineToLayout(lay, p, line, startX, y, unit, 0.0, 0.0, 0)
            end
        end
        return lay
    end

    local function GetCompiledTextLayout(rawText, lw, lh, fontSizeLogic, align, outline)
        local key = string.format("%s\0%.1f\0%.1f\0%.2f\0%d\0%d",
            rawText, lw, lh, fontSizeLogic or 8.0, align or 1, (outline ~= false) and 1 or 0)
        local cached = textLayoutCache[key]
        if cached then return cached end
        if textLayoutCacheCount >= 220 then
            textLayoutCache = {}
            textLayoutCacheCount = 0
        end
        local lay
        if not string.find(rawText, "[\128-\255]") then
            lay = BuildAsciiLayout(rawText, lw, lh, fontSizeLogic, align, outline)
        else
            lay = BuildCjkLayout(rawText, lw, lh, fontSizeLogic, align, outline)
        end
        textLayoutCache[key] = lay
        textLayoutCacheCount = textLayoutCacheCount + 1
        return lay
    end

    local function PushTextToPool(self, pool, usedField, lx, ly, lw, lh, txt, col, fontSizeLogic, align, bgCol, outline)
        if not txt or txt == "" then return end
        if not M.IsPixelTextMode() then
            PushNativeTextToPool(self, pool, usedField, lx, ly, lw, lh, tostring(txt), col, fontSizeLogic, align, bgCol, outline)
            return
        end
        if lw <= 0.0 or lh <= 0.0 or (fontSizeLogic or 8.0) <= 0.0 then return end
        if bgCol and (bgCol & 255) > 0 then
            if not PushPixelRect(self, pool, usedField, lx, ly, lw, lh, bgCol) then return end
        end
        local lay = GetCompiledTextLayout(tostring(txt), lw, lh, fontSizeLogic, align, outline)
        local shadowCol = RGB(14, 18, 32)
        for p = 1, #lay, 5 do
            local rc = (lay[p + 4] == 1) and shadowCol or col
            if not PushPixelRect(self, pool, usedField, lx + lay[p], ly + lay[p + 1], lay[p + 2], lay[p + 3], rc) then
                return
            end
        end
    end

    function Renderer:WorldText(lx, ly, lw, lh, txt, col, fs, align, bgCol)
        if self.suppressWorldUi then return end
        if lx + lw < self.safeX0 - 16.0 or lx > self.safeX1 + 16.0 or ly + lh < 18.0 or ly > self.safeY1 then return end
        if self.deferWorldText then
            local n = _rc.wtCount
            if n < 16 then
                local base = n * 9
                local buf = _rc.wtBuf
                buf[base + 1] = lx; buf[base + 2] = ly; buf[base + 3] = lw; buf[base + 4] = lh
                buf[base + 5] = txt; buf[base + 6] = col; buf[base + 7] = fs; buf[base + 8] = align; buf[base + 9] = bgCol
                _rc.wtCount = n + 1
            end
            return
        end
        -- 走 UiText 层加描边绘制符文/砝码/倒计时，避免被高层遮挡或矮字框裁剪
        self:UiText(lx, ly, lw, lh, txt, col, fs, align, bgCol, true)
    end

    -- 文本增量队列：native 模式按槽独立脏对比；pixel 模式使用静态前缀跳过
    function Renderer:UiText(lx, ly, lw, lh, txt, col, fs, align, bgCol, outline)
        if not txt or txt == "" then return end
        local n = self.uiTextCmdCount + 1
        self.uiTextCmdCount = n
        local rec = self.uiTextQueue[n]
        if not rec then
            rec = {}
            self.uiTextQueue[n] = rec
        end
        rec.lx = lx; rec.ly = ly; rec.lw = lw; rec.lh = lh
        rec.txt = (_rc.type_fn(txt) == "string") and txt or _rc.tostring_fn(txt)
        rec.col = col
        rec.fs = fs or 8.0
        rec.align = align or 1
        rec.bgCol = bgCol or 0
        rec.outline = outline
        rec.endSlot = 0
    end

    function Renderer:FlushUiTextQueue()
        local curMode = CONFIG.TEXT_RENDER_MODE
        local curN = self.uiTextCmdCount
        local prevN = self.prevUiTextCmdCount
        local canReuse = (not self.uiTextDirty) and (self.scale == self.prevUiTextScale) and (curMode == self.prevUiTextMode)
        local q = self.uiTextQueue
        local pq = self.prevUiTextQueue

        if not M.IsPixelTextMode() then
            local used = 0
            for k = 1, curN do
                local a = q[k]
                local b = canReuse and (k <= prevN) and pq[k] or nil
                local curSlot = self.uiTexts[k]
                local same = b ~= nil and curSlot ~= nil and curSlot.vis and curSlot.mode == 2
                    and a.txt == b.txt and a.col == b.col and a.lx == b.lx and a.ly == b.ly
                    and a.lw == b.lw and a.lh == b.lh and a.fs == b.fs
                    and a.align == b.align and a.bgCol == b.bgCol and a.outline == b.outline
                if same then
                    used = k
                    a.endSlot = k
                else
                    local s = EnsureTextSlot(self, self.uiTexts, k, CONFIG.POOL_UI_TEXTS, true)
                    if s then
                        used = k
                        a.endSlot = k
                        ApplyNativeTextSlot(self, s, a.lx, a.ly, a.lw, a.lh, a.txt, a.col, a.fs, a.align,
                            (a.bgCol ~= 0) and a.bgCol or nil, a.outline)
                    else
                        self.textOverflowCount = self.textOverflowCount + 1
                        a.endSlot = used
                        break
                    end
                end
            end
            self.uiTextUsed = used
            HideUnused(self.uiTexts, used, self.prevUiTextUsed)
            self.prevUiTextQueue, self.uiTextQueue = self.uiTextQueue, self.prevUiTextQueue
            self.prevUiTextCmdCount = curN
            self.prevUiTextUsed = used
            self.prevUiTextScale = self.scale
            self.prevUiTextMode = curMode
            self.uiTextDirty = false
            return
        end

        local matchK = 0
        if canReuse then
            local lim = Util.Min(curN, prevN)
            for k = 1, lim do
                local a, b = q[k], pq[k]
                if a.txt == b.txt and a.col == b.col and a.lx == b.lx and a.ly == b.ly
                    and a.lw == b.lw and a.lh == b.lh and a.fs == b.fs
                    and a.align == b.align and a.bgCol == b.bgCol and a.outline == b.outline then
                    a.endSlot = b.endSlot
                    matchK = k
                else
                    break
                end
            end
        end

        if matchK == curN and curN == prevN and not self.uiTextDirty then
            self.uiTextUsed = self.prevUiTextUsed
            return
        end

        self.uiTextUsed = (matchK > 0) and q[matchK].endSlot or 0
        for k = matchK + 1, curN do
            local c = q[k]
            PushTextToPool(self, self.uiTexts, "uiTextUsed",
                c.lx, c.ly, c.lw, c.lh, c.txt, c.col, c.fs, c.align,
                (c.bgCol ~= 0) and c.bgCol or nil, c.outline)
            c.endSlot = self.uiTextUsed
        end

        HideUnused(self.uiTexts, self.uiTextUsed, self.prevUiTextUsed)
        self.prevUiTextQueue, self.uiTextQueue = self.uiTextQueue, self.prevUiTextQueue
        self.prevUiTextCmdCount = curN
        self.prevUiTextUsed = self.uiTextUsed
        self.prevUiTextScale = self.scale
        self.prevUiTextMode = curMode
        self.uiTextDirty = false
    end

    local function EnsureSignSlot(self, idx)
        local s = self.signTexts[idx]
        if s then return s end
        if idx > (CONFIG.POOL_SIGN_TEXTS or 1050) or not self.root then return nil end
        local created = CreateTextSlot(self.textPrefabId, self.root, true)
        if not created then return nil end
        self.signTexts[idx] = created
        -- 插入在 anchorTouchVis 之前，保持 Z 序在触控键之下
        InsertBeforeAnchor(created.ctrl, self.anchorTouchVis)
        return created
    end

    function Renderer:HideSignTextsNow()
        local n = Util.Min(self.signRevealed, #self.signTexts)
        for i = 1, n do
            local s = self.signTexts[i]
            if s and s.vis then
                s.vis = false
                if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end
            end
        end
        self.signRevealed = 0
    end

    -- 告示牌独立流式渲染：点阵模式下每帧限额创建 <=44 槽、展现 <=200 笔画
    function Renderer:DrawSignpostPopup(signIdx, showTouchPad, lang)
        -- 触控开启时置于顶部横幅下方居中，避开左右按钮与下方角色视野
        local sy = showTouchPad and 42 or 222
        local sx = showTouchPad and 78 or 16
        local sw = showTouchPad and 324 or 448
        local U = M.UICOL
        self:UiOutlineBox(sx, sy, sw, 42, U.GLASS_DEEP, U.LINE_HI, 1.0)
        self:UiRect(sx, sy + 4, 2.0, 34, U.ACCENT)
        self.signActiveThisFrame = true
        self.signIdleFrames = 0

        local titleTxt = M.Tr(lang, "SIGN_TITLE")
        local bodyTxt  = M.Tr(lang, _rc.SIGN_KEYS[signIdx] or ("SIGN_" .. tostring(signIdx)))
        local titleCol = U.ACCENT
        local bodyCol  = U.INK
        local isTouch  = (showTouchPad == true)
        local curMode  = M.IsPixelTextMode() and 1 or 0
        local keyMatch = (self.signKeyIdx == signIdx and self.signKeyLang == lang
                      and self.signKeyTouch == isTouch and self.signKeyMode == curMode
                      and math_abs(self.signKeyScale - self.scale) < 0.0005)

        if curMode == 0 then
            if (not keyMatch) or self.signRevealed < 2 then
                self:HideSignTextsNow()
                self.signKeyIdx   = signIdx
                self.signKeyLang  = lang
                self.signKeyTouch = isTouch
                self.signKeyScale = self.scale
                self.signKeyMode  = 0
                local s1 = EnsureSignSlot(self, 1)
                local s2 = EnsureSignSlot(self, 2)
                if s1 and s2 then
                    ApplyNativeTextSlot(self, s1, sx + 6, sy + 2,  sw - 12, 11, tostring(titleTxt), titleCol, 6.2, 1, nil, true)
                    ApplyNativeTextSlot(self, s2, sx + 6, sy + 13, sw - 12, 27, tostring(bodyTxt),  bodyCol,  5.8, 1, nil, false)
                    self.signRevealed = 2
                end
            end
            return
        end

        if not keyMatch then
            self:HideSignTextsNow()
            local layT = GetCompiledTextLayout(tostring(titleTxt), sw - 12, 11, 6.0, 1, true)
            local layB = GetCompiledTextLayout(tostring(bodyTxt),  sw - 12, 27, 5.6, 1, true)
            self.signKeyIdx     = signIdx
            self.signKeyLang    = lang
            self.signKeyTouch   = isTouch
            self.signKeyScale   = self.scale
            self.signKeyMode    = 1
            self.signTitleLay   = layT
            self.signBodyLay    = layB
            self.signBoxX       = sx + 6
            self.signBoxY       = sy
            self.signTitleCount = math_floor(#layT * 0.2)
            self.signTotalSlots = self.signTitleCount + math_floor(#layB * 0.2)
            self.signRevealed   = 0
        end

        if self.signRevealed >= self.signTotalSlots then return end

        local newBudget  = 44
        local showBudget = 200
        local tCount = self.signTitleCount
        local layT   = self.signTitleLay
        local layB   = self.signBodyLay
        local bx     = self.signBoxX
        local byT    = self.signBoxY + 2
        local byB    = self.signBoxY + 13

        while self.signRevealed < self.signTotalSlots and showBudget > 0 do
            local nextIdx = self.signRevealed + 1
            local s = self.signTexts[nextIdx]
            if not s then
                if newBudget <= 0 then break end
                s = EnsureSignSlot(self, nextIdx)
                if not s then break end
                newBudget = newBudget - 1
            end
            if s.mode ~= 1 then
                s.mode = 1
                s.bg = -1
                if s.text ~= "" then s.ctrl.text = ""; s.text = "" end
                if s.outOn ~= false then s.ctrl.enableOutline = false; s.outOn = false end
            end
            local rx, ry, rw, rh, rc
            if nextIdx <= tCount then
                local p = (nextIdx - 1) * 5 + 1
                rx, ry, rw, rh = bx + layT[p], byT + layT[p + 1], layT[p + 2], layT[p + 3]
                rc = (layT[p + 4] == 1) and RGB(14, 16, 26) or titleCol
            else
                local p = (nextIdx - tCount - 1) * 5 + 1
                rx, ry, rw, rh = bx + layB[p], byB + layB[p + 1], layB[p + 2], layB[p + 3]
                rc = (layB[p + 4] == 1) and RGB(14, 16, 26) or bodyCol
            end
            ApplyRectSlot(self, s, rx, ry, rw, rh, rc)
            self.signRevealed = nextIdx
            showBudget = showBudget - 1
        end
    end

    local function HideTouchVisBtn(tb)
        if not tb or not tb.vis then return end
        tb.vis = false
        if tb.bdrSlot and tb.bdrSlot.vis then
            tb.bdrSlot.vis = false
            tb.bdrSlot.active = false
            if tb.bdrSlot.ctrl and tb.bdrSlot.ctrl.alive then
                tb.bdrSlot.ctrl:SetVisible(false)
                tb.bdrSlot.ctrl:SetActive(false)
            end
        end
        if tb.fillSlot and tb.fillSlot.vis then
            tb.fillSlot.vis = false
            tb.fillSlot.active = false
            if tb.fillSlot.ctrl and tb.fillSlot.ctrl.alive then
                tb.fillSlot.ctrl:SetVisible(false)
                tb.fillSlot.ctrl:SetActive(false)
            end
        end
        for i = 1, #tb.textSlots do
            local s = tb.textSlots[i]
            if s and (s.vis or s.active) then
                s.vis = false
                s.active = false
                if s.ctrl and s.ctrl.alive then
                    s.ctrl:SetVisible(false)
                    s.ctrl:SetActive(false)
                end
            end
        end
        tb.usedText = 0
        tb.lastLbl = nil
    end

    function Renderer:EndFrame()
        self:FlushUiTextQueue()

        if self.worldRectUsed > self.wrActiveHigh then self.wrActiveHigh = self.worldRectUsed end
        if self.worldTextUsed > self.wtActiveHigh then self.wtActiveHigh = self.worldTextUsed end
        if self.uiRectUsed    > self.urActiveHigh then self.urActiveHigh = self.uiRectUsed end
        if self.uiTextUsed    > self.utActiveHigh then self.utActiveHigh = self.uiTextUsed end
        if self.signRevealed  > self.signActiveHigh then self.signActiveHigh = self.signRevealed end

        -- 离开告示牌立即隐藏；超过 2 秒后分批 SetActive(false) 休眠
        if not self.signActiveThisFrame then
            if self.signRevealed > 0 then
                self:HideSignTextsNow()
            end
            if self.signActiveHigh > 0 then
                self.signIdleFrames = self.signIdleFrames + 1
                if self.signIdleFrames >= 120 then
                    self.signActiveHigh = HibernatePool(self.signTexts, 0, self.signActiveHigh, 36)
                end
            end
        end

        if self.uiTextUsed > (self.uiTextPeak or 0) then self.uiTextPeak = self.uiTextUsed end
        if self.worldTextUsed > (self.worldTextPeak or 0) then self.worldTextPeak = self.worldTextUsed end
        if (self.textOverflowCount or 0) > (self.textOverflowPeak or 0) then self.textOverflowPeak = self.textOverflowCount end

        HideUnused(self.worldRects, self.worldRectUsed, self.prevWorldRectUsed)
        HideUnused(self.worldTexts, self.worldTextUsed, self.prevWorldTextUsed)
        HideUnused(self.uiRects,    self.uiRectUsed,    self.prevUiRectUsed)
        HideUnused(self.clickSlots, self.clickUsed,     self.prevClickUsed)
        for ci = self.clickUsed + 1, Util.Min(#self.clickSlots, self.prevClickUsed or #self.clickSlots) do
            local cs = self.clickSlots[ci]
            if cs then cs.pressed = false; cs.onClick = nil; cs.onDown = nil; cs.onUp = nil end
        end

        local tGen = self.touchFrameGen
        for i = 1, #self.touchVisList do
            local tb = self.touchVisList[i]
            if tb and tb.vis and self.touchFrameMark[tb.key] ~= tGen then
                HideTouchVisBtn(tb)
            end
        end
        for i = 1, #self.touchSlotList do
            local ts = self.touchSlotList[i]
            if ts and ts.vis and self.touchFrameMark[ts.key] ~= tGen then
                ts.vis = false
                if ts.ctrl and ts.ctrl.alive then ts.ctrl:SetVisible(false) end
                for tid in pairs(ts.activeTouches) do
                    ts.activeTouches[tid] = nil
                    if ts.downPosX then ts.downPosX[tid] = nil; ts.downPosY[tid] = nil end
                    if ts.onUp then ts.onUp(tid) end
                end
            end
        end

        self.prevWorldRectUsed = self.worldRectUsed
        self.prevWorldTextUsed = self.worldTextUsed
        self.prevUiRectUsed    = self.uiRectUsed
        self.prevClickUsed     = self.clickUsed

        -- 闲置槽位分批 SetActive(false) 休眠（战斗态加大迟滞，杜绝弹幕/粒子起伏反复唤醒休眠）
        local wrMargin = self.inGameplayMode and 96 or 40
        local wrKeepPad = self.inGameplayMode and 64 or 24
        if self.wrActiveHigh > self.worldRectUsed + wrMargin then
            self.wrIdleFrames = self.wrIdleFrames + 1
            local waitF = self.inGameplayMode and 180 or ((self.wrActiveHigh - self.worldRectUsed > 160) and 20 or 75)
            if self.wrIdleFrames >= waitF then
                self.wrActiveHigh = HibernatePool(self.worldRects, self.worldRectUsed + wrKeepPad, self.wrActiveHigh, 36)
            end
        else
            self.wrIdleFrames = 0
        end
        local utPad = M.IsPixelTextMode() and 60 or 8
        local utKeepMargin = M.IsPixelTextMode() and 40 or 6
        if self.utActiveHigh > self.uiTextUsed + utPad then
            self.utIdleFrames = self.utIdleFrames + 1
            local waitF = (self.utActiveHigh - self.uiTextUsed > (utPad * 3)) and 20 or 60
            if self.utIdleFrames >= waitF then
                self.utActiveHigh = HibernatePool(self.uiTexts, self.uiTextUsed + utKeepMargin, self.utActiveHigh, 64)
            end
        else
            self.utIdleFrames = 0
        end
        if self.urActiveHigh > self.uiRectUsed + 16 then
            self.urIdleFrames = self.urIdleFrames + 1
            if self.urIdleFrames >= 60 then
                self.urActiveHigh = HibernatePool(self.uiRects, self.uiRectUsed + 8, self.urActiveHigh, 16)
            end
        else
            self.urIdleFrames = 0
        end
    end

    function Renderer:AddClickArea(lx, ly, lw, lh, onDown, onUp, onClick)
        if #self.clickSlots == 0 then return end
        local idx = self.clickUsed + 1
        local s = self.clickSlots[idx]
        if not s then return end
        self.clickUsed = idx
        local sc = self.scale
        local ux = (lx + lw * 0.5 - HALF_LOGIC_W) * sc
        local uy = (HALF_LOGIC_H - (ly + lh * 0.5)) * sc
        local uw = lw * sc
        local uh = lh * sc
        local c = s.ctrl
        local wasHidden = not s.vis
        local geomChanged = (math_abs(s.x - ux) > 0.5 or math_abs(s.y - uy) > 0.5 or math_abs(s.w - uw) > 0.5 or math_abs(s.h - uh) > 0.5)
        if not s.active then c:SetActive(true); s.active = true end
        if not s.vis then c:SetVisible(true); s.vis = true end
        if s.x ~= ux or s.y ~= uy then c:SetAnchoredPosition(ux, uy); s.x = ux; s.y = uy end
        if s.w ~= uw or s.h ~= uh then c:SetSizeDelta(uw, uh); s.w = uw; s.h = uh end
        s.lw = lw
        s.lh = lh
        -- 仅在直点槽由隐藏变显示或几何变化时重置 pressed；
        -- 不可按 onClick 闭包引用判等（每帧会构造新匿名函数，会导致按住超 1 帧后失灵）
        if wasHidden or geomChanged then
            if s.pressed and s.onUp then s.onUp() end
            s.pressed = false
            s.downX = nil
            s.downY = nil
        end
        s.onDown = onDown
        s.onUp = onUp
        s.onClick = onClick
    end

    function Renderer:PlaceTouchSlot(btnId, lx, ly, lw, lh, bind, padPx)
        local s = self.touchSlots[btnId]
        if not s then return end
        self.touchFrameMark[btnId] = self.touchFrameGen
        s.lx = lx; s.ly = ly; s.lw = lw; s.lh = lh
        local pad = padPx or 0.0
        s.padPx = pad
        local hx, hy, hw, hh = lx - pad, ly - pad, lw + pad * 2.0, lh + pad * 2.0
        local sc = self.scale
        local ux = (hx + hw * 0.5 - HALF_LOGIC_W) * sc
        local uy = (HALF_LOGIC_H - (hy + hh * 0.5)) * sc
        local uw = hw * sc
        local uh = hh * sc
        local c = s.ctrl
        if not s.active then c:SetActive(true); s.active = true end
        if not s.vis then c:SetVisible(true); s.vis = true end
        if s.x ~= ux or s.y ~= uy then c:SetAnchoredPosition(ux, uy); s.x = ux; s.y = uy end
        if s.w ~= uw or s.h ~= uh then c:SetSizeDelta(uw, uh); s.w = uw; s.h = uh end
        if bind then
            s.onDown = bind.onDown
            s.onUp = bind.onUp
            s.onSlide = bind.onSlide
        end
    end

    function Renderer:DrawHeartIcon(x, y, filled, inWorld)
        local C = _rc.C
        local col = filled and C.HEART_ON or C.HEART_OFF
        local shd = C.HEART_SHD
        -- 恒定发射高光槽（空心时以底色填充零视觉差异），杜绝受伤扣血牵连后序全部 HUD 槽位错位
        local hiCol = filled and C.HEART_HI or C.HEART_OFF
        if inWorld then
            for i = 1, #HEART_RECTS do
                local r = HEART_RECTS[i]
                self:WorldRect(x + r.x + 1, y + r.y + 1, r.w + 0.04, r.h + 0.04, shd)
            end
            for i = 1, #HEART_RECTS do
                local r = HEART_RECTS[i]
                self:WorldRect(x + r.x, y + r.y, r.w + 0.04, r.h + 0.04, col)
            end
            self:WorldRect(x + 1, y + 1, 1.2, 1.2, hiCol)
        else
            for i = 1, #HEART_RECTS do
                local r = HEART_RECTS[i]
                self:UiRect(x + r.x + 1, y + r.y + 1, r.w + 0.04, r.h + 0.04, shd)
            end
            for i = 1, #HEART_RECTS do
                local r = HEART_RECTS[i]
                self:UiRect(x + r.x, y + r.y, r.w + 0.04, r.h + 0.04, col)
            end
            self:UiRect(x + 1, y + 1, 1.2, 1.2, hiCol)
        end
    end

    function Renderer:DrawGem(sx, sy, kind, frameTick)
        local sin64 = _rc.kSin64
        local ph = (((frameTick >> 1) + math_floor(sx)) & 63) + 1
        local bob = math_floor((sin64[ph] * 2) * (1.0 / 128.0))
        local gx = sx + 4
        local gy = sy + 4 + bob
        local rects = GEM_COMPILED[kind] or GEM_COMPILED[0]
        for i = 1, #rects do
            local r = rects[i]
            self:WorldRect(gx + r.x, gy + r.y, r.w + 0.04, r.h + 0.04, r.c)
        end
    end

    function Renderer:DrawBrickTile(sx, sy, pal, themeId)
        if (self.effectiveDetail or CONFIG.TERRAIN_DETAIL_LEVEL or 1) >= 2 then
            local hi = _rc.GetThemeCols(themeId or self.cacheTheme or 0).brickHi
            self:WorldRect(sx, sy, 16, 16, pal.brickMain)
            self:WorldRect(sx, sy + 1, 16, 1, hi)
            self:WorldRect(sx, sy + 9, 16, 1, hi)
            self:WorldRect(sx, sy, 16, 1, pal.brickMortar)
            self:WorldRect(sx, sy + 7, 16, 2, pal.brickMortar)
            self:WorldRect(sx, sy + 15, 16, 1, pal.brickMortar)
            self:WorldRect(sx, sy + 1, 1, 6, pal.brickMortar)
            self:WorldRect(sx + 8, sy + 1, 1, 6, pal.brickMortar)
            self:WorldRect(sx + 4, sy + 9, 1, 6, pal.brickMortar)
            self:WorldRect(sx + 12, sy + 9, 1, 6, pal.brickMortar)
        else
            self:WorldRect(sx, sy, 16, 16, pal.brickMain)
            self:WorldRect(sx, sy + 7, 16, 1.5, pal.brickMortar)
            self:WorldRect(sx, sy + 15, 16, 1.0, pal.brickMortar)
            self:WorldRect(sx + 8, sy, 1.0, 7, pal.brickMortar)
            self:WorldRect(sx + 4, sy + 8.5, 1.0, 6.5, pal.brickMortar)
            self:WorldRect(sx + 12, sy + 8.5, 1.0, 6.5, pal.brickMortar)
        end
    end

    function Renderer:DrawQBlockTile(sx, sy, spent, frameTick)
        if spent then
            local bdr = RGB(58, 44, 34)
            self:WorldRect(sx, sy, 16, 16, bdr)
            self:WorldRect(sx + 1, sy + 1, 14, 14, RGB(118, 96, 76))
            self:WorldRect(sx + 1, sy + 1, 14, 1.05, RGB(148, 124, 100))
            self:WorldRect(sx + 2, sy + 2, 1.1, 1.1, bdr)
            self:WorldRect(sx + 13, sy + 2, 1.1, 1.1, bdr)
            self:WorldRect(sx + 2, sy + 13, 1.1, 1.1, bdr)
            self:WorldRect(sx + 13, sy + 13, 1.1, 1.1, bdr)
            return
        end
        local bdr = RGB(118, 68, 18)
        local ultra = ((self.effectiveDetail or CONFIG.TERRAIN_DETAIL_LEVEL or 1) >= 2)
        local pulse = frameTick and (((frameTick >> 4) & 3)) or 0
        local topHi = (pulse == 1) and RGB(255, 250, 198) or ((pulse == 3) and RGB(226, 166, 36) or RGB(255, 236, 134))
        self:WorldRect(sx, sy, 16, 16, bdr)
        if ultra then
            self:WorldRect(sx + 1, sy + 1, 14, 14, RGB(188, 122, 24))
            self:WorldRect(sx + 1, sy + 1, 13, 13, topHi)
            self:WorldRect(sx + 2, sy + 2, 12, 12, RGB(246, 188, 42))
            self:WorldRect(sx + 2, sy + 2, 1.1, 1.1, bdr)
            self:WorldRect(sx + 13, sy + 2, 1.1, 1.1, bdr)
            self:WorldRect(sx + 2, sy + 13, 1.1, 1.1, bdr)
            self:WorldRect(sx + 13, sy + 13, 1.1, 1.1, bdr)
            for i = 1, #QGLYPH_RECTS do
                local r = QGLYPH_RECTS[i]
                self:WorldRect(sx + 6 + r.x, sy + 5 + r.y, r.w + 0.04, r.h + 0.04, bdr)
            end
        else
            self:WorldRect(sx + 1, sy + 1, 14, 14, RGB(246, 188, 42))
            self:WorldRect(sx + 1, sy + 1, 14, 1.1, topHi)
        end
        for i = 1, #QGLYPH_RECTS do
            local r = QGLYPH_RECTS[i]
            self:WorldRect(sx + 5 + r.x, sy + 4 + r.y, r.w + 0.04, r.h + 0.04, RGB(255, 252, 236))
        end
    end

    function Renderer:DrawSpikeTile(sx, sy, pointDown)
        local outC = M.HAZARD.OUTLINE
        local filC = M.HAZARD.FILL
        local glnC = M.HAZARD.GLINT
        local ultra = ((self.effectiveDetail or CONFIG.TERRAIN_DETAIL_LEVEL or 1) >= 2)
        if not pointDown then
            self:WorldRect(sx, sy + 15, 16, 1.1, outC)
            for sp = 0, 1 do
                local ox = sx + sp * 8
                if ultra then
                    self:WorldRect(ox, sy + 11, 8, 4.1, outC)
                    self:WorldRect(ox + 1, sy + 8, 6, 3.1, outC)
                    self:WorldRect(ox + 2, sy + 5, 4, 3.1, outC)
                    self:WorldRect(ox + 3, sy + 2, 2, 3.1, outC)
                    self:WorldRect(ox + 1, sy + 11, 6, 4.0, filC)
                    self:WorldRect(ox + 2, sy + 8, 4, 3.1, filC)
                    self:WorldRect(ox + 3, sy + 5, 2, 3.1, filC)
                    self:WorldRect(ox + 3, sy + 5, 1.0, 7.0, glnC)
                else
                    self:WorldRect(ox, sy + 10, 8, 5.1, outC)
                    self:WorldRect(ox + 2, sy + 5, 4, 5.1, outC)
                    self:WorldRect(ox + 3, sy + 2, 2, 3.1, outC)
                    self:WorldRect(ox + 1, sy + 10, 6, 5.0, filC)
                    self:WorldRect(ox + 3, sy + 5, 2, 5.1, filC)
                    self:WorldRect(ox + 3, sy + 5, 1.0, 6.0, glnC)
                end
            end
        else
            self:WorldRect(sx, sy, 16, 1.1, outC)
            for sp = 0, 1 do
                local ox = sx + sp * 8
                if ultra then
                    self:WorldRect(ox, sy + 1, 8, 4.1, outC)
                    self:WorldRect(ox + 1, sy + 5, 6, 3.1, outC)
                    self:WorldRect(ox + 2, sy + 8, 4, 3.1, outC)
                    self:WorldRect(ox + 3, sy + 11, 2, 3.1, outC)
                    self:WorldRect(ox + 1, sy + 1, 6, 4.0, filC)
                    self:WorldRect(ox + 2, sy + 5, 4, 3.1, filC)
                    self:WorldRect(ox + 3, sy + 8, 2, 3.1, filC)
                    self:WorldRect(ox + 3, sy + 4, 1.0, 7.0, glnC)
                else
                    self:WorldRect(ox, sy + 1, 8, 5.1, outC)
                    self:WorldRect(ox + 2, sy + 6, 4, 5.1, outC)
                    self:WorldRect(ox + 3, sy + 11, 2, 3.1, outC)
                    self:WorldRect(ox + 1, sy + 1, 6, 5.0, filC)
                    self:WorldRect(ox + 3, sy + 6, 2, 5.1, filC)
                    self:WorldRect(ox + 3, sy + 5, 1.0, 6.0, glnC)
                end
            end
        end
    end

    local function DrawDinoFoot(self, baseX, baseY, flipX, flipY, p, fx, fy)
        local rx0 = flipX and (14 - (fx + 3)) or fx
        local ry0 = flipY and (15 - (fy + 3)) or fy
        self:WorldRect(baseX + rx0, baseY + ry0, 3.04, 3.04, p.outline)
        local bx = flipX and (14 - (fx + 3)) or (fx + 1)
        local by = flipY and (15 - (fy + 2)) or fy
        self:WorldRect(baseX + bx, baseY + by, 2.04, 2.04, p.body)
        local cx = flipX and (13 - (fx + 2)) or (fx + 2)
        local cy = flipY and (14 - (fy + 2)) or (fy + 2)
        self:WorldRect(baseX + cx, baseY + cy, 1.04, 1.04, p.belly)
    end

    -- 14x15 像素小恐龙 + 4 段 LUT 摆尾
    function Renderer:DrawLittleDino(sx, sy, facing, gravDir, styleId, walkPhase, tailPhase, vx, vy, onGround, inWater, tailExcite, frameTick, showGravArrow, onFlipPad, hasWeaponReady)
        local sid = (styleId >= 0 and styleId <= 2) and styleId or 0
        local p = M.DINO_PAL[sid]
        local C = _rc.C
        local sin64 = _rc.kSin64
        local flipX = (facing < 0)
        local flipY = (gravDir < 0)
        local fsx = math_floor(sx)
        local fsy = math_floor(sy)
        local baseX = fsx - 1
        local baseY = flipY and fsy or (fsy - 1)

        -- 4 段摆尾（相邻段垂直差钳制 <= 1px 防断裂）
        local hipX = flipX and 10 or 3
        local hipY = flipY and 4 or 10
        local dirBack = flipX and 1 or -1
        local dirUp   = flipY and 1 or -1

        local absVx = math_abs(vx)
        local amp = inWater and 3 or ((absVx > 45.0) and 3 or 2)
        if tailExcite > 0 then amp = amp + 1 end
        local velLag = math_floor((vy * gravDir) * (1.0 / 140.0))
        if velLag < -2 then velLag = -2 elseif velLag > 2 then velLag = 2 end
        local w0 = math_floor((sin64[(tailPhase & 63) + 1] * amp) * (1.0 / 256.0))
        local w1 = math_floor((sin64[((tailPhase - 8) & 63) + 1] * amp) * (1.0 / 128.0))
        if w1 < w0 - 1 then w1 = w0 - 1 elseif w1 > w0 + 1 then w1 = w0 + 1 end
        local w2 = math_floor((sin64[((tailPhase - 16) & 63) + 1] * (amp + 1)) * (1.0 / 128.0)) + math_floor(velLag * 0.5)
        if w2 < w1 - 1 then w2 = w1 - 1 elseif w2 > w1 + 1 then w2 = w1 + 1 end
        local w3 = math_floor((sin64[((tailPhase - 24) & 63) + 1] * (amp + 2)) * (1.0 / 128.0)) + velLag
        if w3 < w2 - 1 then w3 = w2 - 1 elseif w3 > w2 + 1 then w3 = w2 + 1 end

        local t0x, t0y = baseX + hipX + dirBack,     baseY + hipY + dirUp * w0
        local t1x, t1y = baseX + hipX + dirBack * 3, baseY + hipY + dirUp * w1
        local t2x, t2y = baseX + hipX + dirBack * 5, baseY + hipY + dirUp * w2
        local t3x, t3y = baseX + hipX + dirBack * 7, baseY + hipY + dirUp * w3

        self:WorldRect(t0x - 1, t0y - 2, 4, 5, p.outline)
        self:WorldRect(t1x - 1, t1y - 2, 4, 5, p.outline)
        self:WorldRect(t2x - 1, t2y - 1, 4, 4, p.outline)
        self:WorldRect(t3x - 1, t3y - 1, 3, 3, p.outline)
        self:WorldRect(t0x, t0y - 1, 2, 3, p.body)
        self:WorldRect(t1x, t1y - 1, 2, 3, p.body)
        self:WorldRect(t1x, t1y - dirUp * 2, 1.1, 1.1, p.spike)
        self:WorldRect(t2x, t2y, 2, 2, p.body)
        self:WorldRect(t2x, t2y - dirUp, 1.1, 1.1, p.highlight)
        self:WorldRect(t3x, t3y, 1.1, 1.1, p.highlight)
        self:WorldRect(t3x + dirBack, t3y, 1.1, 1.1, p.body)

        if sid == 1 then
            local snX = baseX + (flipX and 11 or 2)
            local snY = baseY + (flipY and 9 or 2)
            self:WorldRect(snX, snY, 2, 4, p.accent)
            self:WorldRect(snX, flipY and (snY + 4) or (snY - 1), 1.1, 1.1, C.WHITE)
        end

        local blinkIdx = ((frameTick & 127) >= 122) and 1 or 0
        local bodyRects = DINO_COMPILED[sid][blinkIdx]
        for i = 1, #bodyRects do
            local r = bodyRects[i]
            local rx = flipX and (14 - r.x - r.w) or r.x
            local ry = flipY and (15 - r.y - r.h) or r.y
            self:WorldRect(baseX + rx, baseY + ry, r.w + 0.04, r.h + 0.04, r.c)
        end

        local legFrame = (not onGround) and 3 or ((absVx > 8.0) and ((walkPhase >> 3) & 3) or 0)
        local l1x, l1y, l2x, l2y = 4, 12, 8, 12
        if inWater then
            local kick = ((walkPhase >> 3) & 1) == 1 and 1 or -1
            l1x = 3; l1y = 12 + ((kick > 0) and 1 or 0)
            l2x = 7; l2y = 12 + ((kick < 0) and 1 or 0)
        elseif legFrame == 3 then l1x = 3; l1y = 11; l2x = 8; l2y = 12
        elseif legFrame == 1 then l1x = 2; l1y = 12; l2x = 9; l2y = 12
        elseif legFrame == 2 then l1x = 5; l1y = 12; l2x = 7; l2y = 12 end

        DrawDinoFoot(self, baseX, baseY, flipX, flipY, p, l1x, l1y)
        DrawDinoFoot(self, baseX, baseY, flipX, flipY, p, l2x, l2y)

        if showGravArrow then
            local ax = fsx + 6
            local pulse = ((frameTick >> 3) & 1)
            local ay = (gravDir > 0) and (fsy + 16 + pulse) or (fsy - 5 - pulse)
            local ac = onFlipPad and C.ARROW_PAD or C.ARROW_CYAN
            if gravDir > 0 then
                self:WorldRect(ax - 2, ay, 5, 1.1, ac)
                self:WorldRect(ax - 1, ay + 1, 3, 1.1, ac)
                self:WorldRect(ax, ay + 2, 1.1, 1.1, C.WHITE)
            else
                self:WorldRect(ax, ay, 1.1, 1.1, C.WHITE)
                self:WorldRect(ax - 1, ay + 1, 3, 1.1, ac)
                self:WorldRect(ax - 2, ay + 2, 5, 1.1, ac)
            end
        end

        if hasWeaponReady then
            local fx = fsx + ((facing > 0) and 13 or -2)
            local fy = fsy + ((gravDir > 0) and 5 or 8)
            self:WorldRect(fx, fy, 3, 3, C.WPN_GLOW)
            self:WorldRect(fx + 1, fy + 1, 1.1, 1.1, C.WPN_CORE)
        end
    end

    -- 分块 2D 静态地形缓存与世界主渲染
    local function IsWaterLikeTile(t, floodActive)
        return t == Tile.WATER or t == Tile.CURRENT_R or t == Tile.CURRENT_L
            or t == Tile.CURRENT_U or t == Tile.BUBBLE or (t == Tile.FLOOD_ZONE and floodActive)
    end

    local function IsWaterLikeTileAt(map, tx, ty, floodActive)
        local t = map:GetBase(tx, ty)
        if t == Tile.BUBBLE and map:IsDryBasinBubble(tx, ty) then return false end
        return IsWaterLikeTile(t, floodActive)
    end

    local function PushChunkRect(list, x, y, w, h, col)
        local n = #list
        list[n + 1] = x
        list[n + 2] = y
        list[n + 3] = w
        list[n + 4] = h
        list[n + 5] = col
    end

    -- 仅在载入关卡、水阀切换、首领地形变化或切换画质时重建；32 格宽分块覆盖 30 格首领竞技场
    local CHUNK_TILES = 32
    function Renderer:BuildTerrainCache(map, pal, detail)
        detail = detail or CONFIG.TERRAIN_DETAIL_LEVEL or 1
        local ultra = (detail >= 2)
        local w, h = map.width, map.height
        local numChunks = Util.FastFloor((w - 1) / CHUNK_TILES) + 1
        local staticChunks  = {}
        local detailChunks  = {}
        local specialChunks = {}
        local currentChunks = {}
        local gemChunks     = {}

        local waterDeepCol = Util.LerpRGBA(pal.skyBot, pal.waterDeep, 0.86)
        local waterSurfCol = Util.WithAlpha(pal.waterSurface, 255)
        local waterSheen   = Util.LerpRGBA(pal.waterDeep, pal.waterSurface, 0.55)
        local grassHiCol   = Util.LerpRGBA(pal.grassTop, RGB(246, 255, 200), 0.30)
        local woodHiCol    = Util.LerpRGBA(pal.woodMain, RGB(255, 245, 210), 0.35)
        local dryFloodCol  = RGB(36, 42, 56)
        local dryFloodLine = RGB(52, 58, 72)
        local bdrOutCol    = RGB(24, 24, 30)
        local bdrInCol     = RGB(44, 46, 54)
        local bdrStripeCol = RGB(114, 100, 58)
        local floodOn      = map.floodActive
        local baseTiles    = map.baseTiles
        local maxChunkCore = 0
        local maxChunkAll  = 0

        for c = 0, numChunks - 1 do
            local cx0 = c * CHUNK_TILES
            local cx1 = Util.Min(w - 1, cx0 + CHUNK_TILES - 1)
            local rects   = {}
            local details = {}
            local specs   = {}
            local curs    = {}
            local gems    = {}
            staticChunks[c]  = rects
            detailChunks[c]  = details
            specialChunks[c] = specs
            currentChunks[c] = curs
            gemChunks[c]     = gems

            -- 1. 2D 合并大块 SOLID+GRASS 泥土底 / WATER+水下ONEWAY底 / DRY FLOOD_ZONE+干池ONEWAY底
            local prevMerge = {}
            for ty = 0, h - 1 do
                local curMerge = {}
                local rowOff = ty * w
                local tx = cx0
                while tx <= cx1 do
                    local t = baseTiles[rowOff + tx + 1] or 0
                    local mKind = 0
                    if t == Tile.SOLID or t == Tile.GRASS or (t == Tile.BUBBLE and map:IsDryBasinBubble(tx, ty)) then mKind = 1
                    elseif IsWaterLikeTileAt(map, tx, ty, floodOn) or (t == Tile.ONEWAY and map:IsSubmergedOneway(tx, ty)) then mKind = 2
                    elseif t == Tile.FLOOD_ZONE or (t == Tile.ONEWAY and map:IsDrainedBasinOneway(tx, ty)) then mKind = 3 end
                    if mKind ~= 0 then
                        local x0 = tx
                        tx = tx + 1
                        while tx <= cx1 do
                            local nt = baseTiles[rowOff + tx + 1] or 0
                            local nk = 0
                            if nt == Tile.SOLID or nt == Tile.GRASS or (nt == Tile.BUBBLE and map:IsDryBasinBubble(tx, ty)) then nk = 1
                            elseif IsWaterLikeTileAt(map, tx, ty, floodOn) or (nt == Tile.ONEWAY and map:IsSubmergedOneway(tx, ty)) then nk = 2
                            elseif nt == Tile.FLOOD_ZONE or (nt == Tile.ONEWAY and map:IsDrainedBasinOneway(tx, ty)) then nk = 3 end
                            if nk ~= mKind then break end
                            tx = tx + 1
                        end
                        local sw = (tx - x0) * TILE_SIZE + ((tx > cx1 and tx < w) and 0.15 or 0.0)
                        local key = (mKind * 4096) + ((x0 - cx0) * 64) + (tx - x0)
                        local pr = prevMerge[key]
                        if pr then
                            rects[pr + 3] = rects[pr + 3] + TILE_SIZE
                            curMerge[key] = pr
                        else
                            local col = (mKind == 1) and pal.solidMain or ((mKind == 2) and waterDeepCol or dryFloodCol)
                            local baseIdx = #rects + 1
                            PushChunkRect(rects, x0 * TILE_SIZE, ty * TILE_SIZE, sw, TILE_SIZE, col)
                            curMerge[key] = baseIdx
                        end
                    else
                        tx = tx + 1
                    end
                end
                prevMerge = curMerge
            end

            -- 2. 水平合并 GRASS 草顶、ONEWAY 木板、水面浪花、静态尖刺/水栅/翻转板与 SOLID 顶/底边
            for ty = 0, h - 1 do
                local py = ty * TILE_SIZE
                local tx = cx0
                while tx <= cx1 do
                    local t = map:GetBase(tx, ty)
                    if t == Tile.GRASS then
                        local x0 = tx
                        tx = tx + 1
                        while tx <= cx1 and map:GetBase(tx, ty) == Tile.GRASS do tx = tx + 1 end
                        local px, sw = x0 * TILE_SIZE, (tx - x0) * TILE_SIZE + ((tx > cx1 and tx < w) and 0.15 or 0.0)
                        PushChunkRect(rects, px, py, sw, 1.05, grassHiCol)
                        PushChunkRect(rects, px, py + 1.0, sw, 2.0, pal.grassTop)
                        PushChunkRect(rects, px, py + 3.0, sw, 1.6, pal.grassEdge)
                    elseif t == Tile.ONEWAY then
                        local x0 = tx
                        local subOw = map:IsSubmergedOneway(x0, ty)
                        local aboveSub = subOw and (map:IsDirectWater(x0, ty - 1) or map:IsSubmergedOneway(x0, ty - 1)) or false
                        tx = tx + 1
                        while tx <= cx1 and map:GetBase(tx, ty) == Tile.ONEWAY do
                            local nSub = map:IsSubmergedOneway(tx, ty)
                            if nSub ~= subOw then break end
                            if subOw then
                                local nAbove = map:IsDirectWater(tx, ty - 1) or map:IsSubmergedOneway(tx, ty - 1)
                                if nAbove ~= aboveSub then break end
                            end
                            tx = tx + 1
                        end
                        local px, sw = x0 * TILE_SIZE, (tx - x0) * TILE_SIZE + ((tx > cx1 and tx < w) and 0.15 or 0.0)
                        if subOw and not aboveSub then
                            PushChunkRect(rects, px, py, sw, 2.0, waterSurfCol)
                        end
                        PushChunkRect(rects, px, py, sw, 1.05, woodHiCol)
                        PushChunkRect(rects, px, py + 1.0, sw, 3.05, pal.woodMain)
                        PushChunkRect(rects, px, py + 4.0, sw, 1.05, pal.woodDark)
                    elseif t == Tile.BUBBLE and map:IsDryBasinBubble(tx, ty) then
                        local px = tx * TILE_SIZE
                        PushChunkRect(rects, px, py, TILE_SIZE, 1.05, grassHiCol)
                        PushChunkRect(rects, px, py + 1.0, TILE_SIZE, 2.0, pal.grassTop)
                        PushChunkRect(rects, px, py + 3.0, TILE_SIZE, 1.6, pal.grassEdge)
                        PushChunkRect(rects, px + 2.0, py + 1.0, 12.0, 3.0, RGB(46, 54, 68))
                        PushChunkRect(rects, px + 4.0, py + 2.0, 2.0, 1.0, RGB(112, 152, 178))
                        PushChunkRect(rects, px + 10.0, py + 2.0, 2.0, 1.0, RGB(112, 152, 178))
                        tx = tx + 1
                    elseif t == Tile.WATER_GRATE then
                        local x0 = tx
                        local aboveW = map:IsDirectWater(x0, ty - 1) or map:IsSubmergedOneway(x0, ty - 1)
                        tx = tx + 1
                        while tx <= cx1 and map:GetBase(tx, ty) == Tile.WATER_GRATE do
                            local nAbove = map:IsDirectWater(tx, ty - 1) or map:IsSubmergedOneway(tx, ty - 1)
                            if nAbove ~= aboveW then break end
                            tx = tx + 1
                        end
                        local px, sw = x0 * TILE_SIZE, (tx - x0) * TILE_SIZE
                        PushChunkRect(rects, px, py, sw, 16, waterDeepCol)
                        if not aboveW then PushChunkRect(rects, px, py, sw, 2.0, waterSurfCol) end
                        PushChunkRect(rects, px, py, sw, 1.1, RGB(52, 92, 118))
                        PushChunkRect(rects, px, py + 15, sw, 1.1, RGB(52, 92, 118))
                        local bars = _rc.WATER_GRATE_BARS
                        for gx = x0, tx - 1 do
                            local gpx = gx * TILE_SIZE
                            for bi = 1, 3 do
                                local bx = bars[bi]
                                PushChunkRect(rects, gpx + bx, py, 1.05, 16, RGB(52, 92, 118))
                                PushChunkRect(rects, gpx + bx + 1, py, 1.05, 16, RGB(158, 224, 242))
                            end
                        end
                    elseif t == Tile.FLIP_FLOOR or t == Tile.FLIP_CEIL then
                        local isFloor = (t == Tile.FLIP_FLOOR)
                        local px = tx * TILE_SIZE
                        PushChunkRect(rects, px, py, 16, 16, RGB(56, 36, 98))
                        PushChunkRect(rects, px + 1, py, 14, 16, RGB(94, 58, 158))
                        if isFloor then
                            PushChunkRect(rects, px, py, 16, 1.1, RGB(214, 255, 255))
                            PushChunkRect(rects, px, py + 1, 16, 3.0, RGB(54, 232, 255))
                            PushChunkRect(rects, px, py + 15, 16, 1.0, RGB(54, 232, 255))
                        else
                            PushChunkRect(rects, px, py, 16, 1.0, RGB(54, 232, 255))
                            PushChunkRect(rects, px, py + 12, 16, 3.0, RGB(54, 232, 255))
                            PushChunkRect(rects, px, py + 15, 16, 1.1, RGB(214, 255, 255))
                        end
                        local chev = isFloor and FLIP_CHEVRON_UP or FLIP_CHEVRON_DN
                        for ci = 1, #chev do
                            local r = chev[ci]
                            PushChunkRect(rects, px + r.x, py + r.y, r.w + 0.04, r.h + 0.04, RGB(154, 248, 255))
                        end
                        tx = tx + 1
                    elseif t == Tile.SPIKE_UP or t == Tile.SPIKE_DOWN then
                        -- 连续尖刺的底边与底托轮廓合并为 1 条通长矩形（100% 像素一致，单关最高省 131 矩形）
                        local x0 = tx
                        local pointDown = (t == Tile.SPIKE_DOWN)
                        tx = tx + 1
                        while tx <= cx1 and map:GetBase(tx, ty) == t do tx = tx + 1 end
                        local outC, filC, glnC = M.HAZARD.OUTLINE, M.HAZARD.FILL, M.HAZARD.GLINT
                        local px, sw = x0 * TILE_SIZE, (tx - x0) * TILE_SIZE
                        if not pointDown then
                            PushChunkRect(rects, px, py + (ultra and 11 or 10), sw, ultra and 5.1 or 6.1, outC)
                            for sxT = x0, tx - 1 do
                                local sx = sxT * TILE_SIZE
                                for sp = 0, 1 do
                                    local ox = sx + sp * 8
                                    if ultra then
                                        PushChunkRect(rects, ox + 1, py + 8, 6, 3.1, outC)
                                        PushChunkRect(rects, ox + 2, py + 5, 4, 3.1, outC)
                                        PushChunkRect(rects, ox + 3, py + 2, 2, 3.1, outC)
                                        PushChunkRect(rects, ox + 1, py + 11, 6, 4.0, filC)
                                        PushChunkRect(rects, ox + 2, py + 8, 4, 3.1, filC)
                                        PushChunkRect(rects, ox + 3, py + 5, 2, 3.1, filC)
                                        PushChunkRect(rects, ox + 3, py + 5, 1.0, 7.0, glnC)
                                    else
                                        PushChunkRect(rects, ox + 2, py + 5, 4, 5.1, outC)
                                        PushChunkRect(rects, ox + 3, py + 2, 2, 3.1, outC)
                                        PushChunkRect(rects, ox + 1, py + 10, 6, 5.0, filC)
                                        PushChunkRect(rects, ox + 3, py + 5, 2, 5.1, filC)
                                        PushChunkRect(rects, ox + 3, py + 5, 1.0, 6.0, glnC)
                                    end
                                end
                            end
                        else
                            PushChunkRect(rects, px, py, sw, ultra and 5.1 or 6.1, outC)
                            for sxT = x0, tx - 1 do
                                local sx = sxT * TILE_SIZE
                                for sp = 0, 1 do
                                    local ox = sx + sp * 8
                                    if ultra then
                                        PushChunkRect(rects, ox + 1, py + 5, 6, 3.1, outC)
                                        PushChunkRect(rects, ox + 2, py + 8, 4, 3.1, outC)
                                        PushChunkRect(rects, ox + 3, py + 11, 2, 3.1, outC)
                                        PushChunkRect(rects, ox + 1, py + 1, 6, 4.0, filC)
                                        PushChunkRect(rects, ox + 2, py + 5, 4, 3.1, filC)
                                        PushChunkRect(rects, ox + 3, py + 8, 2, 3.1, filC)
                                        PushChunkRect(rects, ox + 3, py + 4, 1.0, 7.0, glnC)
                                    else
                                        PushChunkRect(rects, ox + 2, py + 6, 4, 5.1, outC)
                                        PushChunkRect(rects, ox + 3, py + 11, 2, 3.1, outC)
                                        PushChunkRect(rects, ox + 1, py + 1, 6, 5.0, filC)
                                        PushChunkRect(rects, ox + 3, py + 6, 2, 5.1, filC)
                                        PushChunkRect(rects, ox + 3, py + 5, 1.0, 6.0, glnC)
                                    end
                                end
                            end
                        end
                    else
                        tx = tx + 1
                    end
                end

                -- 合并悬空 GRASS 底缘暗线
                tx = cx0
                while tx <= cx1 do
                    if map:GetBase(tx, ty) == Tile.GRASS and map:GetBase(tx, ty + 1) ~= Tile.SOLID then
                        local x0 = tx
                        tx = tx + 1
                        while tx <= cx1 and map:GetBase(tx, ty) == Tile.GRASS and map:GetBase(tx, ty + 1) ~= Tile.SOLID do
                            tx = tx + 1
                        end
                        PushChunkRect(rects, x0 * TILE_SIZE, py + 15.0, (tx - x0) * TILE_SIZE, 1.05, pal.solidDark)
                    else
                        tx = tx + 1
                    end
                end

                tx = cx0
                while tx <= cx1 do
                    if IsWaterLikeTileAt(map, tx, ty, floodOn)
                        and not (map:IsDirectWater(tx, ty - 1) or map:IsSubmergedOneway(tx, ty - 1) or map:IsOpenGateInWater(tx, ty - 1)) then
                        local x0 = tx
                        tx = tx + 1
                        while tx <= cx1 and IsWaterLikeTileAt(map, tx, ty, floodOn)
                            and not (map:IsDirectWater(tx, ty - 1) or map:IsSubmergedOneway(tx, ty - 1) or map:IsOpenGateInWater(tx, ty - 1)) do
                            tx = tx + 1
                        end
                        local px, sw = x0 * TILE_SIZE, (tx - x0) * TILE_SIZE + ((tx > cx1 and tx < w) and 0.15 or 0.0)
                        PushChunkRect(rects, px, py, sw, 2.0, waterSurfCol)
                        if ultra then PushChunkRect(rects, px, py + 2.0, sw, 1.0, waterSheen) end
                    else
                        tx = tx + 1
                    end
                end

                tx = cx0
                while tx <= cx1 do
                    local t = map:GetBase(tx, ty)
                    local upT = (t == Tile.SOLID) and ((ty == 0) and Tile.SOLID or map:GetBase(tx, ty - 1)) or Tile.SOLID
                    local exposed = (t == Tile.SOLID) and (upT ~= Tile.SOLID and upT ~= Tile.GRASS and upT ~= Tile.BOUNDARY)
                    if exposed then
                        local x0 = tx
                        tx = tx + 1
                        while tx <= cx1 and map:GetBase(tx, ty) == Tile.SOLID do
                            local nu = (ty == 0) and Tile.SOLID or map:GetBase(tx, ty - 1)
                            if nu == Tile.SOLID or nu == Tile.GRASS or nu == Tile.BOUNDARY then break end
                            tx = tx + 1
                        end
                        PushChunkRect(rects, x0 * TILE_SIZE, py, (tx - x0) * TILE_SIZE, 1.05, pal.solidLight)
                    else
                        tx = tx + 1
                    end
                end

                tx = cx0
                while tx <= cx1 do
                    local t = map:GetBase(tx, ty)
                    local dnT = (t == Tile.SOLID) and ((ty >= h - 1) and Tile.SOLID or map:GetBase(tx, ty + 1)) or Tile.SOLID
                    if t == Tile.SOLID and dnT ~= Tile.SOLID and dnT ~= Tile.GRASS and dnT ~= Tile.BOUNDARY then
                        local x0 = tx
                        local dryBelow = not IsWaterLikeTile(dnT, floodOn)
                        tx = tx + 1
                        while tx <= cx1 and map:GetBase(tx, ty) == Tile.SOLID do
                            local nd = (ty >= h - 1) and Tile.SOLID or map:GetBase(tx, ty + 1)
                            if nd == Tile.SOLID or nd == Tile.GRASS or nd == Tile.BOUNDARY then break end
                            if (not IsWaterLikeTile(nd, floodOn)) ~= dryBelow then break end
                            tx = tx + 1
                        end
                        local sw = (tx - x0) * TILE_SIZE
                        PushChunkRect(rects, x0 * TILE_SIZE, py + 15.0, sw, 1.05, pal.solidDark)
                    elseif (not floodOn) and t == Tile.FLOOD_ZONE then
                        local x0 = tx
                        tx = tx + 1
                        while tx <= cx1 and map:GetBase(tx, ty) == Tile.FLOOD_ZONE do tx = tx + 1 end
                        PushChunkRect(rects, x0 * TILE_SIZE, py, (tx - x0) * TILE_SIZE, 1.0, dryFloodLine)
                    else
                        tx = tx + 1
                    end
                end
            end

            -- 3. 纵向合并 BOUNDARY 与 SOLID 左右边
            for tx = cx0, cx1 do
                local px = tx * TILE_SIZE
                local ty = 0
                while ty < h do
                    if map:GetBase(tx, ty) == Tile.BOUNDARY then
                        local y0 = ty
                        ty = ty + 1
                        while ty < h and map:GetBase(tx, ty) == Tile.BOUNDARY do ty = ty + 1 end
                        local rh = (ty - y0) * TILE_SIZE
                        local py = y0 * TILE_SIZE
                        PushChunkRect(rects, px, py, 16, rh, bdrOutCol)
                        PushChunkRect(rects, px + 1, py, 14, rh, bdrInCol)
                        local step = ultra and 1 or 2
                        for by = y0, ty - 1, step do
                            local bsy = by * TILE_SIZE
                            if ultra then
                                PushChunkRect(rects, px + 1, bsy + 1, 5, 3, bdrStripeCol)
                                PushChunkRect(rects, px + 1, bsy + 9, 11, 3, bdrStripeCol)
                                PushChunkRect(rects, px + 6, bsy + 5, 9, 3, bdrStripeCol)
                                PushChunkRect(rects, px + 10, bsy + 13, 5, 3, bdrStripeCol)
                            else
                                PushChunkRect(rects, px + 1, bsy + 4, 14, 4, bdrStripeCol)
                            end
                        end
                    else
                        ty = ty + 1
                    end
                end

                ty = 0
                while ty < h do
                    local t = map:GetBase(tx, ty)
                    local lt = (t == Tile.SOLID) and map:GetBase(tx - 1, ty) or Tile.SOLID
                    if t == Tile.SOLID and lt ~= Tile.SOLID and lt ~= Tile.GRASS and lt ~= Tile.BOUNDARY then
                        local y0 = ty
                        ty = ty + 1
                        while ty < h and map:GetBase(tx, ty) == Tile.SOLID do
                            local nlt = map:GetBase(tx - 1, ty)
                            if nlt == Tile.SOLID or nlt == Tile.GRASS or nlt == Tile.BOUNDARY then break end
                            ty = ty + 1
                        end
                        PushChunkRect(rects, px, y0 * TILE_SIZE, 1.05, (ty - y0) * TILE_SIZE, pal.solidLight)
                    else
                        ty = ty + 1
                    end
                end
                ty = 0
                while ty < h do
                    local t = map:GetBase(tx, ty)
                    local rt = (t == Tile.SOLID) and map:GetBase(tx + 1, ty) or Tile.SOLID
                    if t == Tile.SOLID and rt ~= Tile.SOLID and rt ~= Tile.GRASS and rt ~= Tile.BOUNDARY then
                        local y0 = ty
                        ty = ty + 1
                        while ty < h and map:GetBase(tx, ty) == Tile.SOLID do
                            local nrt = map:GetBase(tx + 1, ty)
                            if nrt == Tile.SOLID or nrt == Tile.GRASS or nrt == Tile.BOUNDARY then break end
                            ty = ty + 1
                        end
                        PushChunkRect(rects, px + 15.0, y0 * TILE_SIZE, 1.05, (ty - y0) * TILE_SIZE, pal.solidDark)
                    else
                        ty = ty + 1
                    end
                end
            end

            -- 4. 装饰微粒（进 detailChunks；扁平无表分配存宝石/暗流/交互块）
            local gemIdxMap = map.gemIndexMap
            local gemKMap   = map.gemKindMap
            local gN, cN, sN = 0, 0, 0
            for ty = 0, h - 1 do
                local py = ty * TILE_SIZE
                local rowOff = ty * w
                for tx = cx0, cx1 do
                    local px = tx * TILE_SIZE
                    local mIdx = rowOff + tx + 1
                    local t = baseTiles[mIdx] or 0
                    if gemIdxMap[mIdx] ~= nil then
                        gems[gN + 1] = tx
                        gems[gN + 2] = ty
                        gems[gN + 3] = mIdx
                        gems[gN + 4] = gemKMap[mIdx] or 0
                        gN = gN + 4
                    end
                    if t == Tile.GRASS then
                        if ultra then
                            PushChunkRect(details, px + 1, py + 4, 4.05, 1.1, pal.grassEdge)
                            PushChunkRect(details, px + 8, py + 4, 5.05, 1.1, pal.grassEdge)
                            if ((tx & 1) == 0) then PushChunkRect(details, px + 5, py + 9, 1.2, 1.2, pal.solidDark) end
                        end
                    elseif t == Tile.ONEWAY then
                        if ultra then
                            PushChunkRect(details, px + 7, py + 1, 1.5, 3.5, pal.woodDark)
                            PushChunkRect(details, px + 2, py + 5, 1.1, 1.1, pal.woodDark)
                            PushChunkRect(details, px + 13, py + 5, 1.1, 1.1, pal.woodDark)
                        end
                    elseif t ~= Tile.EMPTY and t ~= Tile.SOLID and t ~= Tile.BOUNDARY
                        and t ~= Tile.WATER and t ~= Tile.FLOOD_ZONE and t ~= Tile.SHOWCASE
                        and t ~= Tile.SPIKE_UP and t ~= Tile.SPIKE_DOWN and t ~= Tile.WATER_GRATE
                        and t ~= Tile.FLIP_FLOOR and t ~= Tile.FLIP_CEIL then
                        if t == Tile.CURRENT_R or t == Tile.CURRENT_L or t == Tile.CURRENT_U then
                            -- 暗流独立分流，避免 1↔2 矩形脉动拖累静态/动态槽位整体位移
                            if ultra or (((tx + ty) & 1) == 0) then
                                curs[cN + 1] = tx
                                curs[cN + 2] = ty
                                curs[cN + 3] = t
                                cN = cN + 3
                            end
                        elseif not (t == Tile.BUBBLE and map:IsDryBasinBubble(tx, ty)) then
                            specs[sN + 1] = tx
                            specs[sN + 2] = ty
                            specs[sN + 3] = t
                            specs[sN + 4] = mIdx
                            sN = sN + 4
                        end
                    end
                end
            end
            -- SOLID 石纹微粒集中追加在草/木细节之后，保证同尺寸同色矩形连续排布
            if ultra then
                local sdCol = pal.solidDark
                for ty = 0, h - 1 do
                    local py = ty * TILE_SIZE
                    local rowOff = ty * w
                    for tx = cx0, cx1 do
                        if (baseTiles[rowOff + tx + 1] or 0) == Tile.SOLID then
                            local px = tx * TILE_SIZE
                            if ((tx + ty) & 1) == 0 then
                                PushChunkRect(details, px + 3, py + 4, 1.2, 1.2, sdCol)
                            else
                                PushChunkRect(details, px + 11, py + 10, 1.2, 1.2, sdCol)
                            end
                        end
                    end
                end
            end

            local nCore = #rects // 5
            local nAll  = nCore + (#details // 5)
            if nCore > maxChunkCore then maxChunkCore = nCore end
            if nAll  > maxChunkAll  then maxChunkAll  = nAll  end
        end

        self.cacheMap = map
        self.cacheMapVer = map.terrainVersion or map.visualVersion or 0
        self.cacheDetail = detail
        self.cacheTheme = map.themeId
        self.cacheStaticChunks = staticChunks
        self.cacheDetailChunks = detailChunks
        self.cacheSpecialChunks = specialChunks
        self.cacheCurrentChunks = currentChunks
        self.cacheGemChunks = gemChunks
        self.cacheNumChunks = numChunks
        self.cacheMaxChunkCore = maxChunkCore
        self.cacheMaxChunkAll  = maxChunkAll
        self.wrStaticBandEnd = 64
        self.wrStaticIdle = 0
        self.wrDynBandEnd = 64
        self.wrDynIdle = 0
        self.b2Anchored = false
        self.b2AnchorBuckets = 0
        self.b2AnchorStride = 0
        self.b2BucketChunk = {}
        self.b2Map = nil
        self.b1Theme = -1
        self.prevFrameDrawWorld = false
    end

    function Renderer:SealWorldBand(endField, idleField, minEnd, maxEnd)
        local used = self.worldRectUsed
        local bandEnd = self[endField] or minEnd
        if bandEnd < minEnd then bandEnd = minEnd end
        local need = used
        if need < minEnd then need = minEnd end
        local quant = ((need + 31) >> 5) << 5
        if quant > maxEnd then quant = maxEnd end
        if quant > bandEnd then
            bandEnd = quant
            self[idleField] = 0
        elseif bandEnd - quant >= 64 then
            local idle = (self[idleField] or 0) + 1
            if idle >= 30 then
                bandEnd = quant
                idle = 0
            end
            self[idleField] = idle
        else
            self[idleField] = 0
        end
        if bandEnd < used then bandEnd = used end
        if bandEnd > maxEnd then bandEnd = maxEnd end
        self[endField] = bandEnd
        local wrs = self.worldRects
        for k = used + 1, bandEnd do
            local s = wrs[k]
            if s and s.vis then
                s.vis = false
                if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end
            end
        end
        self.worldRectUsed = bandEnd
    end

    function Renderer:SealWorldBandFixed(fixedEnd)
        local used = self.worldRectUsed
        if fixedEnd < used then return end
        local wrs = self.worldRects
        for k = used + 1, fixedEnd do
            local s = wrs[k]
            if s and s.vis then
                s.vis = false
                if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end
            end
        end
        self.worldRectUsed = fixedEnd
    end

    function Renderer:DrawSpecialTile(map, pal, tx, ty, sx, sy, t, d, frameTick, lang)
        -- 按运行时高频优先顺序分派（静态图块已在分块缓存烘焙，保留兜底分支）
        if t == Tile.BRICK then
            if d ~= Dyn.BROKEN then
                local lift = (d > Dyn.INTACT and d <= Dyn.BOUNCE_MAX) and ((d > 5) and (Dyn.BOUNCE_MAX - d) or d) or 0
                self:DrawBrickTile(sx, sy - lift, pal, map.themeId)
            end
        elseif t == Tile.QBLOCK then
            local lift = (d > Dyn.INTACT and d <= Dyn.BOUNCE_MAX) and ((d > 5) and (Dyn.BOUNCE_MAX - d) or d) or 0
            self:DrawQBlockTile(sx, sy - lift, d == Dyn.SPENT, frameTick)
        elseif t == Tile.GATE then
            if M.IsGateOpen(d) then
                if map:IsOpenGateInWater(tx, ty) then
                    local tc = _rc.GetThemeCols(map.themeId or 0)
                    self:WorldRect(sx, sy, 16, 16, tc.waterDeep)
                    if not (map:IsDirectWater(tx, ty - 1) or map:IsOpenGateInWater(tx, ty - 1)) then
                        self:WorldRect(sx, sy, 16, 2.0, tc.waterSurf)
                    end
                elseif map:IsOpenGateInDrainedBasin(tx, ty) then
                    self:WorldRect(sx, sy, 16, 16, RGB(36, 42, 56))
                end
                local col = RGB(255, 196, 68)
                self:WorldRect(sx, sy, 16, 1.5, col)
                self:WorldRect(sx, sy + 14.5, 16, 1.5, col)
                self:WorldRect(sx, sy, 1.5, 16, col)
                self:WorldRect(sx + 14.5, sy, 1.5, 16, col)
            else
                self:WorldRect(sx, sy, 16, 16, RGB(34, 38, 46))
                self:WorldRect(sx + 1, sy + 1, 14, 14, RGB(78, 84, 98))
                self:WorldRect(sx + 4, sy + 1, 1.2, 14, RGB(138, 146, 166))
                self:WorldRect(sx + 11, sy + 1, 1.2, 14, RGB(138, 146, 166))
                self:WorldRect(sx + 2, sy + 4, 12, 2, M.HAZARD.STRIPE)
                self:WorldRect(sx + 2, sy + 10, 12, 2, M.HAZARD.STRIPE)
            end
        elseif t == Tile.GATE_PUZZLE then
            if map.puzzleSolved or map.delayCompleted or M.IsGateOpen(d) then
                local col = RGB(255, 220, 82)
                self:WorldRect(sx, sy, 16, 1.5, col)
                self:WorldRect(sx, sy + 14.5, 16, 1.5, col)
                self:WorldRect(sx, sy, 1.5, 16, col)
                self:WorldRect(sx + 14.5, sy, 1.5, 16, col)
            else
                self:WorldRect(sx, sy, 16, 16, RGB(42, 22, 58))
                self:WorldRect(sx + 1, sy + 1, 14, 14, RGB(118, 56, 162))
                self:WorldRect(sx + 7, sy + 1, 2, 14, RGB(255, 206, 68))
                self:WorldRect(sx + 1, sy + 7, 14, 2, RGB(255, 206, 68))
            end
        elseif t == Tile.GATE_B then
            if not map.toggleChannelB then
                local col = RGB(72, 238, 255)
                self:WorldRect(sx, sy, 16, 1.5, col)
                self:WorldRect(sx, sy + 14.5, 16, 1.5, col)
                self:WorldRect(sx, sy, 1.5, 16, col)
                self:WorldRect(sx + 14.5, sy, 1.5, 16, col)
            else
                self:WorldRect(sx, sy, 16, 16, RGB(22, 42, 58))
                self:WorldRect(sx + 1, sy + 1, 14, 14, RGB(46, 86, 112))
                self:WorldRect(sx + 2, sy + 4, 12, 2, RGB(72, 238, 255))
                self:WorldRect(sx + 2, sy + 10, 12, 2, RGB(72, 238, 255))
            end
        elseif t == Tile.BUBBLE then
            if map:IsDryBasinBubble(tx, ty) then return end
            local C = _rc.C
            local b1y = sy + 14 - ((frameTick >> 1) % 14)
            self:WorldRect(sx + 5, b1y, 4, 4, C.BUB_MAIN)
            self:WorldRect(sx + 6, b1y + 1, 1.1, 1.1, C.WHITE)
            if (self.effectiveDetail or CONFIG.TERRAIN_DETAIL_LEVEL or 1) >= 2 then
                local b2y = sy + 14 - (((frameTick >> 1) + 7) % 14)
                self:WorldRect(sx + 10, b2y, 3, 3, C.BUB_MAIN)
            end
        elseif t == Tile.CHECKPOINT then
            local act = (d == Dyn.SPENT)
            self:WorldRect(sx + 7, sy + 1, 2, 15, RGB(226, 226, 236))
            self:WorldRect(sx + 7, sy, 1.2, 1.2, RGB(255, 240, 120))
            self:WorldRect(sx + 9, sy + 2 + ((frameTick >> 3) & 1), 6, 5, act and RGB(62, 244, 118) or RGB(246, 178, 52))
        elseif t == Tile.SWITCH_FLOOR or t == Tile.SWITCH_CEIL or t == Tile.SWITCH_TOGGLE then
            local on = (t == Tile.SWITCH_TOGGLE) and map.toggleChannelB or (d == Dyn.SPENT or d == Dyn.SWITCH_ON)
            if t == Tile.SWITCH_TOGGLE then
                self:WorldRect(sx, sy, 16, 16, RGB(30, 32, 42))
                self:WorldRect(sx + 1, sy + 1, 7, 14, RGB(246, 188, 42))
                self:WorldRect(sx + 8, sy + 1, 7, 14, RGB(58, 224, 252))
                self:WorldRect(sx + 6, sy + 6, 4, 4, on and RGB(78, 252, 134) or _rc.C.WHITE)
            else
                local isCeil = (t == Tile.SWITCH_CEIL)
                self:WorldRect(sx, sy, 16, 16, isCeil and RGB(34, 24, 58) or RGB(42, 48, 56))
                self:WorldRect(sx + 1, sy + 1, 14, 14, isCeil and RGB(118, 68, 198) or RGB(236, 178, 42))
                self:WorldRect(sx + 3, sy + 11, 10, 4, isCeil and RGB(58, 248, 255) or RGB(246, 72, 58))
                self:WorldRect(sx + 5, sy + (isCeil and 5 or 6), 6, 1.2, _rc.C.WHITE)
                if on then self:WorldRect(sx + 4, sy + 4, 8, 8, RGB(78, 252, 134)) end
            end
        elseif M.IsTileRuneSwitch(t) then
            local swIdx = t - Tile.RUNE_SW_1
            local on = (d == Dyn.SPENT or d == Dyn.SWITCH_ON)
            self:WorldRect(sx, sy, 16, 16, RGB(24, 22, 34))
            self:WorldRect(sx + 1, sy + 1, 14, 14, RGB(62, 66, 86))
            self:WorldRect(sx + 3, sy + 3, 10, 10, _rc.RUNE_SW_COLS[swIdx] or RGB(84, 214, 118))
            if on then self:WorldRect(sx + 4, sy + 4, 8, 8, RGB(78, 252, 134)) end
            local tag
            if map.puzzleMode == PuzMode.SAT3 then tag = _rc.RUNE_TAG_SAT3[swIdx] or "X1"
            elseif map.puzzleMode == PuzMode.SUBSET_SUM then tag = _rc.RUNE_TAG_SUB[swIdx] or "+2"
            else tag = _rc.RUNE_TAG_NUM[swIdx] or "1" end
            self:WorldText(sx - 12, sy - 16, 40, 15, tag, on and RGB(96, 255, 148) or RGB(255, 242, 160), 6.6, 1)
        elseif t == Tile.VALVE then
            self:WorldRect(sx, sy, 16, 16, RGB(20, 44, 62))
            self:WorldRect(sx + 1, sy + 1, 14, 14, RGB(44, 96, 134))
            for i = 1, #VALVE_WHEEL_RECTS do
                local r = VALVE_WHEEL_RECTS[i]
                self:WorldRect(sx + r.x, sy + r.y, r.w + 0.04, r.h + 0.04, RGB(102, 244, 255))
            end
            if map.floodActive then
                self:WorldRect(sx + 4, sy + 4, 8, 8, RGB(78, 252, 134))
            end
        elseif t == Tile.SHOOT_TARGET then
            self:WorldRect(sx, sy, 16, 16, RGB(24, 18, 34))
            self:WorldRect(sx + 1, sy + 1, 14, 14, RGB(52, 42, 68))
            for i = 1, #TARGET_CRYSTAL_RECTS do
                local r = TARGET_CRYSTAL_RECTS[i]
                self:WorldRect(sx + r.x, sy + r.y, r.w + 0.04, r.h + 0.04, r.c)
            end
            if map.currentsReversed then
                self:WorldRect(sx + 4, sy + 4, 8, 8, RGB(78, 252, 134))
            end
        elseif t == Tile.DELAY_PAD then
            self:WorldRect(sx, sy, 16, 16, pal.solidDark)
            self:WorldRect(sx + 1, sy + 4, 14, 11, pal.solidMain)
            self:WorldRect(sx, sy, 16, 4, RGB(255, 168, 42))
            self:WorldRect(sx, sy, 16, 1.05, RGB(255, 242, 168))
            if map.delayTriggered and not map.delayCompleted then
                local dt10 = math_floor(map.delayTimer * 10.0 + 0.5)
                if self.lastDelayPadKey ~= dt10 then
                    self.lastDelayPadKey = dt10
                    self.lastDelayPadStr = string.format("%.1fS", dt10 * 0.1)
                end
                self:WorldText(sx - 12, sy - 16, 40, 15, self.lastDelayPadStr, RGB(255, 226, 72), 6.6, 1)
            end
        elseif t == Tile.GOAL or t == Tile.SECRET_GOAL then
            local isSec = (t == Tile.SECRET_GOAL)
            local pulse = math_floor((_rc.kSin64[((frameTick >> 1) & 63) + 1] * 2) * (1.0 / 128.0))
            self:WorldRect(sx + 1, sy - 14, 14, 30, isSec and RGB(48, 16, 72) or RGB(42, 28, 68))
            self:WorldRect(sx + 3, sy - 12, 10, 26, isSec and RGB(214, 88, 255) or RGB(255, 206, 56))
            self:WorldRect(sx + 5, sy - 10 + (pulse // 2), 6, 22, isSec and RGB(255, 224, 96) or RGB(118, 248, 255))
            self:WorldRect(sx + 7, sy - 6, 2, 14, _rc.C.WHITE)
        elseif t == Tile.SIGN then
            self:WorldRect(sx + 7, sy + 10, 2.0, 6, RGB(98, 64, 32))
            self:WorldRect(sx + 1, sy + 2, 14, 9, RGB(68, 42, 20))
            self:WorldRect(sx + 2, sy + 3, 12, 7, RGB(198, 148, 82))
            self:WorldRect(sx + 3, sy + 4, 10, 1.0, RGB(255, 244, 198))
            self:WorldRect(sx + 3, sy + 7, 10, 1.0, RGB(255, 244, 198))
            if not (map.isBossArena and self.bossSignDismissed) then
                self:WorldRect(sx + 6, sy - 4 - ((frameTick >> 4) & 1), 4, 3, RGB(255, 232, 92))
            end
        elseif t == Tile.CLUE_WALL then
            if not self.suppressWorldUi then self:DrawPuzzleBoard(map, sx, sy, lang) end
        elseif t == Tile.CURRENT_R or t == Tile.CURRENT_L then
            if sx < self.safeX0 - 40.0 or sx > self.safeX1 + 40.0 then return end
            local dir = ((t == Tile.CURRENT_R) ~= map.currentsReversed) and 1 or -1
            local shift = ((frameTick >> 1) + ((ty & 1) * 7)) & 15
            local p = (dir > 0) and shift or ((15 - shift) & 15)
            local cy1 = sy + (((tx + ty) & 1) == 0 and 6 or 10)
            local col = map.currentsReversed and _rc.C.CUR_REV or _rc.C.CUR_NORM
            local s1 = (16 - p < 4) and (16 - p) or 4
            self:WorldRect(sx + p, cy1, s1, 2, col)
            if s1 < 4 then self:WorldRect(sx, cy1, 4 - s1, 2, col) end
        elseif t == Tile.CURRENT_U then
            if sx < self.safeX0 - 40.0 or sx > self.safeX1 + 40.0 then return end
            local shift = ((frameTick >> 1) + ((tx & 1) * 7)) & 15
            local p = (15 - shift) & 15
            local s1 = (16 - p < 4) and (16 - p) or 4
            self:WorldRect(sx + 6, sy + p, 2, s1, _rc.C.CUR_UP)
            if s1 < 4 then self:WorldRect(sx + 6, sy, 2, 4 - s1, _rc.C.CUR_UP) end
        elseif t == Tile.WATER_GRATE then
            local aboveW = map:IsDirectWater(tx, ty - 1) or map:IsSubmergedOneway(tx, ty - 1)
            local tc = _rc.GetThemeCols(map.themeId or 0)
            self:WorldRect(sx, sy, 16, 16, tc.waterDeep)
            if not aboveW then self:WorldRect(sx, sy, 16, 2.0, tc.waterSurf) end
            self:WorldRect(sx, sy, 16, 1.1, RGB(52, 92, 118))
            self:WorldRect(sx, sy + 15, 16, 1.1, RGB(52, 92, 118))
            local bars = _rc.WATER_GRATE_BARS
            for i = 1, 3 do
                local bx = bars[i]
                self:WorldRect(sx + bx, sy, 1.05, 16, RGB(52, 92, 118))
                self:WorldRect(sx + bx + 1, sy, 1.05, 16, RGB(158, 224, 242))
            end
        elseif t == Tile.FLIP_FLOOR or t == Tile.FLIP_CEIL then
            local isFloor = (t == Tile.FLIP_FLOOR)
            self:WorldRect(sx, sy, 16, 16, RGB(56, 36, 98))
            self:WorldRect(sx + 1, sy, 14, 16, RGB(94, 58, 158))
            if isFloor then
                self:WorldRect(sx, sy, 16, 1.1, RGB(214, 255, 255))
                self:WorldRect(sx, sy + 1, 16, 3.0, RGB(54, 232, 255))
                self:WorldRect(sx, sy + 15, 16, 1.0, RGB(54, 232, 255))
            else
                self:WorldRect(sx, sy, 16, 1.0, RGB(54, 232, 255))
                self:WorldRect(sx, sy + 12, 16, 3.0, RGB(54, 232, 255))
                self:WorldRect(sx, sy + 15, 16, 1.1, RGB(214, 255, 255))
            end
            local chev = isFloor and FLIP_CHEVRON_UP or FLIP_CHEVRON_DN
            for i = 1, #chev do
                local r = chev[i]
                self:WorldRect(sx + r.x, sy + r.y, r.w + 0.04, r.h + 0.04, RGB(154, 248, 255))
            end
        elseif t == Tile.SPIKE_UP or t == Tile.SPIKE_DOWN then
            self:DrawSpikeTile(sx, sy, t == Tile.SPIKE_DOWN)
        end
    end

    local BG_STAR_X = { 24, 96, 168, 224, 296 }
    local BG_STAR_Y = { 40, 82, 54, 114, 66 }
    local CLOUD_HI_COL = RGB(246, 251, 255)

    -- 轻量云朵与山丘固定槽位写入（视差模环绑定，卷屏穿越边缘零槽位错位）
    local function DrawParallaxCloud(self, slot, cx, cy, w)
        PlaceFixedWorldRect(self, slot,     cx + 5, cy,     w - 10, 4, CLOUD_HI_COL)
        PlaceFixedWorldRect(self, slot + 1, cx,     cy + 4, w,      6, CLOUD_HI_COL)
    end

    local function DrawParallaxHill(self, slot, cx, baseY, hw, h, fill, spot, ultra)
        PlaceFixedWorldRect(self, slot,     cx - hw,        baseY - h * 0.42, hw * 2,    h * 0.42, fill)
        PlaceFixedWorldRect(self, slot + 1, cx - hw * 0.68, baseY - h * 0.78, hw * 1.36, h * 0.38, fill)
        PlaceFixedWorldRect(self, slot + 2, cx - hw * 0.34, baseY - h,        hw * 0.68, h * 0.24, fill)
        if ultra and spot and h >= 36 then
            PlaceFixedWorldRect(self, slot + 3, cx - hw * 0.20, baseY - h + 9, 3, 5, spot)
        else
            local s = self.worldRects[slot + 3]
            if s and s.vis then s.vis = false; if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end end
        end
    end

    function Renderer:DrawParallaxBackdrop(theme, camX, camY, mapHeightTiles, floodActive, isBossArena, vx0, vx1, vy0, vy1, frameTick, ultra)
        local pal = M.THEMES[theme] or M.THEMES[0]
        local tc  = _rc.GetThemeCols(theme)
        local C   = _rc.C
        local wrs = self.worldRects

        if theme == 0 then
            local drift = math_floor(frameTick / 10)
            local cloudShiftY = Util.Clamp(math_floor(camY / 6), 0, 14)
            local cSpan = 360
            local cScroll = math_floor(camX / 7) + drift
            local c0 = math_floor((vx0 + cScroll) / cSpan)
            local c1 = math_floor((vx1 + cScroll) / cSpan)
            if c1 - c0 + 1 > 4 then c1 = c0 + 3 end
            local mask = 0
            for cid = c0, c1 do
                local r = cid % 4
                mask = mask | (1 << r)
                local ox = cid * cSpan - cScroll
                local sb = 6 + r * 4
                DrawParallaxCloud(self, sb,     ox + 34,  32 - cloudShiftY, 34)
                DrawParallaxCloud(self, sb + 2, ox + 210, 44 - cloudShiftY, 30)
            end
            for r = 0, 3 do
                if (mask & (1 << r)) == 0 then HideWorldSlotRange(wrs, 6 + r * 4, 9 + r * 4) end
            end

            local worldGroundY = (mapHeightTiles <= 17) and (14 * TILE_SIZE) or (16 * TILE_SIZE)
            local horizonY = Util.Clamp(worldGroundY - math_floor((camY * 3) / 4), 152, vy1 - 10)
            local spot = tc.spot
            -- 连续远景草甸底带，山丘稳落在地平线上（永不悬空）
            PlaceFixedWorldRect(self, 22, vx0, horizonY, vx1 - vx0, vy1 - horizonY, pal.hillFar)
            local hSpan = 320
            local hScroll = math_floor(camX / 5)
            local h0 = math_floor((vx0 + hScroll) / hSpan)
            local h1 = math_floor((vx1 + hScroll) / hSpan)
            if h1 - h0 + 1 > 4 then h1 = h0 + 3 end
            mask = 0
            for cid = h0, h1 do
                local r = cid % 4
                mask = mask | (1 << r)
                local ox = cid * hSpan - hScroll
                local sb = 23 + r * 8
                DrawParallaxHill(self, sb,     ox + 68,  horizonY, 54, 52, pal.hillFar, spot, ultra)
                DrawParallaxHill(self, sb + 4, ox + 218, horizonY, 68, 66, pal.hillFar, spot, ultra)
            end
            for r = 0, 3 do
                if (mask & (1 << r)) == 0 then HideWorldSlotRange(wrs, 23 + r * 8, 30 + r * 8) end
            end
            return 54
        elseif theme == 1 then
            local drift = math_floor(frameTick / 12)
            local cloudShiftY = Util.Clamp(math_floor(camY / 6), 0, 12)
            local cSpan = 360
            local cScroll = math_floor(camX / 7) + drift
            local c0 = math_floor((vx0 + cScroll) / cSpan)
            local c1 = math_floor((vx1 + cScroll) / cSpan)
            if c1 - c0 + 1 > 4 then c1 = c0 + 3 end
            local mask = 0
            for cid = c0, c1 do
                local r = cid % 4
                mask = mask | (1 << r)
                local ox = cid * cSpan - cScroll
                local sb = 6 + r * 4
                DrawParallaxCloud(self, sb,     ox + 42,  26 - cloudShiftY, 34)
                DrawParallaxCloud(self, sb + 2, ox + 224, 38 - cloudShiftY, 28)
            end
            for r = 0, 3 do
                if (mask & (1 << r)) == 0 then HideWorldSlotRange(wrs, 6 + r * 4, 9 + r * 4) end
            end

            -- 远景水殿拱柱永久锚定主运河/海港常水面（第 12 行），避免开关水阀时背景拱门悬空跳位
            local waterWorldY = (mapHeightTiles <= 17) and (8 * TILE_SIZE) or (12 * TILE_SIZE)
            local waterSurfY = Util.Clamp(waterWorldY - camY, 92, vy1 - 20)
            local arch = tc.arch
            local plinth = tc.plinth
            PlaceFixedWorldRect(self, 22, vx0, waterSurfY - 4, vx1 - vx0, 4, plinth)
            local aSpan = 280
            local aScroll = math_floor(camX / 5)
            local a0 = math_floor((vx0 + aScroll) / aSpan)
            local a1 = math_floor((vx1 + aScroll) / aSpan)
            if a1 - a0 + 1 > 5 then a1 = a0 + 4 end
            mask = 0
            for cid = a0, a1 do
                local r = cid % 5
                mask = mask | (1 << r)
                local ox = cid * aSpan - aScroll
                local sb = 23 + r * 6
                PlaceFixedWorldRect(self, sb,     ox + 40,  waterSurfY - 48, 12, 48, arch)
                PlaceFixedWorldRect(self, sb + 1, ox + 92,  waterSurfY - 48, 12, 48, arch)
                PlaceFixedWorldRect(self, sb + 2, ox + 36,  waterSurfY - 53, 72, 7,  arch)
                PlaceFixedWorldRect(self, sb + 3, ox + 178, waterSurfY - 38, 10, 38, arch)
                PlaceFixedWorldRect(self, sb + 4, ox + 218, waterSurfY - 38, 10, 38, arch)
                PlaceFixedWorldRect(self, sb + 5, ox + 174, waterSurfY - 43, 58, 6,  arch)
            end
            for r = 0, 4 do
                if (mask & (1 << r)) == 0 then HideWorldSlotRange(wrs, 23 + r * 6, 28 + r * 6) end
            end
            return 52
        elseif theme == 2 then
            local sSpan = 340
            local starColA, starColB = C.STAR_A, C.STAR_B
            local sScroll = math_floor(camX / 8)
            local s0 = math_floor((vx0 + sScroll) / sSpan)
            local s1 = math_floor((vx1 + sScroll) / sSpan)
            if s1 - s0 + 1 > 4 then s1 = s0 + 3 end
            local ftShift = frameTick >> 4
            local mask = 0
            for cid = s0, s1 do
                local r = cid % 4
                mask = mask | (1 << r)
                local ox = cid * sSpan - sScroll
                local sb = 5 + r * 5
                for i = 1, 5 do
                    local br = (((ftShift + i) & 3) == 0)
                    local sz = br and 2.0 or 1.2
                    PlaceFixedWorldRect(self, sb + i, ox + BG_STAR_X[i], BG_STAR_Y[i], sz, sz, br and starColA or starColB)
                end
            end
            for r = 0, 3 do
                if (mask & (1 << r)) == 0 then HideWorldSlotRange(wrs, 6 + r * 5, 10 + r * 5) end
            end

            local spire = tc.spire
            local tSpan = 280
            local tScroll = math_floor(camX / 5)
            PlaceFixedWorldRect(self, 26, vx0, vy1 - 18, vx1 - vx0, 18, spire)
            local t0 = math_floor((vx0 + tScroll) / tSpan)
            local t1 = math_floor((vx1 + tScroll) / tSpan)
            if t1 - t0 + 1 > 5 then t1 = t0 + 4 end
            mask = 0
            for cid = t0, t1 do
                local r = cid % 5
                mask = mask | (1 << r)
                local ox = cid * tSpan - tScroll
                local sb = 27 + r * 4
                PlaceFixedWorldRect(self, sb,     ox + 48,  vy1 - 76, 22, 76, spire)
                PlaceFixedWorldRect(self, sb + 1, ox + 54,  vy1 - 90, 10, 14, spire)
                PlaceFixedWorldRect(self, sb + 2, ox + 178, vy0,      18, 58, spire)
                PlaceFixedWorldRect(self, sb + 3, ox + 183, vy0 + 58, 8,  12, spire)
            end
            for r = 0, 4 do
                if (mask & (1 << r)) == 0 then HideWorldSlotRange(wrs, 27 + r * 4, 30 + r * 4) end
            end
            return 46
        elseif theme == 3 then
            local colD  = tc.colD
            local chain = C.MINE_CHAIN
            local lamp  = C.MINE_LAMP
            local beamY = Util.Clamp(24 - math_floor(camY / 6), 8, 40)
            local mSpan = 240
            local mScroll = math_floor(camX / 4)
            local m0 = math_floor((vx0 + mScroll) / mSpan)
            local m1 = math_floor((vx1 + mScroll) / mSpan)
            if m1 - m0 + 1 > 5 then m1 = m0 + 4 end
            local fullH = vy1 - vy0
            local mask = 0
            for cid = m0, m1 do
                local r = cid % 5
                mask = mask | (1 << r)
                local ox = cid * mSpan - mScroll
                local sb = 6 + r * 5
                PlaceFixedWorldRect(self, sb,     ox + 28,  vy0,        18,  fullH, colD)
                PlaceFixedWorldRect(self, sb + 1, ox + 132, vy0,        24,  fullH, colD)
                PlaceFixedWorldRect(self, sb + 2, ox + 28,  beamY,      128, 6,     colD)
                PlaceFixedWorldRect(self, sb + 3, ox + 88,  beamY + 6,  1.2, 8,     chain)
                PlaceFixedWorldRect(self, sb + 4, ox + 87,  beamY + 14, 3,   4,     lamp)
            end
            for r = 0, 4 do
                if (mask & (1 << r)) == 0 then HideWorldSlotRange(wrs, 6 + r * 5, 10 + r * 5) end
            end
            return 30
        else
            local farT  = tc.farT
            local nearT = tc.nearT
            local slit  = C.FORT_SLIT
            local baseY = isBossArena and Util.Clamp(12 * TILE_SIZE - camY, 120, vy1 - 30) or vy1
            local wallTop = isBossArena and (baseY - 12) or Util.Clamp(228 - math_floor((camY * 2) / 3), 156, vy1 - 14)
            PlaceFixedWorldRect(self, 6, vx0, wallTop, vx1 - vx0, baseY - wallTop, farT)
            local fSpan = 280
            local fScroll = math_floor(camX / 5)
            local f0 = math_floor((vx0 + fScroll) / fSpan)
            local f1 = math_floor((vx1 + fScroll) / fSpan)
            if f1 - f0 + 1 > 5 then f1 = f0 + 4 end
            local t1Top = wallTop - 58
            local t2Top = wallTop - 42
            local mask = 0
            for cid = f0, f1 do
                local r = cid % 5
                mask = mask | (1 << r)
                local ox = cid * fSpan - fScroll
                local sb = 7 + r * 2
                PlaceFixedWorldRect(self, sb,     ox + 24,  t1Top, 36, baseY - t1Top, farT)
                PlaceFixedWorldRect(self, sb + 1, ox + 146, t2Top, 46, baseY - t2Top, farT)
            end
            for r = 0, 4 do
                if (mask & (1 << r)) == 0 then HideWorldSlotRange(wrs, 7 + r * 2, 8 + r * 2) end
            end

            local nSpan = 240
            local nScroll = math_floor((camX * 2) / 5)
            local n0 = math_floor((vx0 + nScroll) / nSpan)
            local n1 = math_floor((vx1 + nScroll) / nSpan)
            if n1 - n0 + 1 > 5 then n1 = n0 + 4 end
            local n1Top = wallTop - 32
            local n2Top = wallTop - 26
            mask = 0
            for cid = n0, n1 do
                local r = cid % 5
                mask = mask | (1 << r)
                local ox = cid * nSpan - nScroll
                local sb = 17 + r * 4
                PlaceFixedWorldRect(self, sb,     ox + 20,  n1Top,     56, baseY - n1Top, nearT)
                PlaceFixedWorldRect(self, sb + 1, ox + 46,  n1Top + 8, 4,  9,             slit)
                PlaceFixedWorldRect(self, sb + 2, ox + 132, n2Top,     62, baseY - n2Top, nearT)
                PlaceFixedWorldRect(self, sb + 3, ox + 161, n2Top + 7, 4,  9,             slit)
            end
            for r = 0, 4 do
                if (mask & (1 << r)) == 0 then HideWorldSlotRange(wrs, 17 + r * 4, 20 + r * 4) end
            end
            return 36
        end
    end

    -- 四向离屏追击者警示泛红（按实际方位在左/右/上/下屏幕边缘渲染，零闭包分配；存在追击者时独占固定 28 槽防 HUD 槽位抖动）
    function Renderer:DrawChaserEdgeGlow(entities, camXi, camYi, alpha, frameTick, vx0, vx1, vy0, vy1)
        local hasAnyChaser = false
        local sx0 = self.worldClipX0 and Util.Max(self.safeX0, self.worldClipX0) or self.safeX0
        local sx1 = self.worldClipX1 and Util.Min(self.safeX1, self.worldClipX1) or self.safeX1
        local sy0, sy1 = self.safeY0, self.safeY1
        local viewL, viewR = camXi + sx0, camXi + sx1
        local viewT, viewB = camYi + sy0, camYi + sy1
        local offL, offR, offT, offB = false, false, false, false
        local distL, distR, distT, distB = 1e9, 1e9, 1e9, 1e9
        for i = 1, entities.activeCount do
            local id = entities.denseList[i]
            if entities.kind[id] == EntKind.CHASER then
                hasAnyChaser = true
                if (entities.flags[id] & EFlag.ACTIVE_MECH) ~= 0 then
                    local chL = Util.Lerp(entities.prevX[id], entities.posX[id], alpha)
                    local chR = chL + entities.w[id]
                    local chT = Util.Lerp(entities.prevY[id], entities.posY[id], alpha)
                    local chB = chT + entities.h[id]
                    local isL = (chR <= viewL + 2.0)
                    local isR = (chL >= viewR - 2.0)
                    local isT = (chB <= viewT + 2.0)
                    local isB = (chT >= viewB - 2.0)
                    if isL or isR or isT or isB then
                        local dx = Util.Max(0.0, Util.Max(viewL - chR, chL - viewR))
                        local dy = Util.Max(0.0, Util.Max(viewT - chB, chT - viewB))
                        local d = dx + dy
                        if isL and ((not offL) or d < distL) then offL = true; distL = d end
                        if isR and ((not offR) or d < distR) then offR = true; distR = d end
                        if isT and ((not offT) or d < distT) then offT = true; distT = d end
                        if isB and ((not offB) or d < distB) then offB = true; distB = d end
                    end
                end
            end
        end
        if not hasAnyChaser then return end
        local bandStart = self.uiRectUsed
        local bandEnd = bandStart + 28
        if offL or offR or offT or offB then
            local pulse = 0.72 + 0.28 * (Util.FastSin64(frameTick * 3) / 127.0)
            local edgeW, edgeH = vx1 - vx0, vy1 - vy0
            local calcPeakA = _rc.CalcGlowPeakA
            if offL then
                local a = calcPeakA(distL, pulse)
                if sx0 > vx0 then self:UiRect(vx0, vy0, sx0 - vx0, edgeH, RGBA(236, 28, 36, a)) end
                self:UiRect(sx0,      vy0, 2.0, edgeH, RGBA(236, 28, 36, a))
                self:UiRect(sx0 + 2,  vy0, 3.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.80)))
                self:UiRect(sx0 + 5,  vy0, 4.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.58)))
                self:UiRect(sx0 + 9,  vy0, 5.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.38)))
                self:UiRect(sx0 + 14, vy0, 6.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.22)))
                self:UiRect(sx0 + 20, vy0, 8.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.10)))
            end
            if offR then
                local a = calcPeakA(distR, pulse)
                if vx1 > sx1 then self:UiRect(sx1, vy0, vx1 - sx1, edgeH, RGBA(236, 28, 36, a)) end
                self:UiRect(sx1 - 2,  vy0, 2.0, edgeH, RGBA(236, 28, 36, a))
                self:UiRect(sx1 - 5,  vy0, 3.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.80)))
                self:UiRect(sx1 - 9,  vy0, 4.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.58)))
                self:UiRect(sx1 - 14, vy0, 5.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.38)))
                self:UiRect(sx1 - 20, vy0, 6.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.22)))
                self:UiRect(sx1 - 28, vy0, 8.0, edgeH, RGBA(236, 28, 36, math_floor(a * 0.10)))
            end
            if offT then
                local a = calcPeakA(distT, pulse)
                if sy0 > vy0 then self:UiRect(vx0, vy0, edgeW, sy0 - vy0, RGBA(236, 28, 36, a)) end
                self:UiRect(vx0, sy0,      edgeW, 2.0, RGBA(236, 28, 36, a))
                self:UiRect(vx0, sy0 + 2,  edgeW, 3.0, RGBA(236, 28, 36, math_floor(a * 0.78)))
                self:UiRect(vx0, sy0 + 5,  edgeW, 4.0, RGBA(236, 28, 36, math_floor(a * 0.52)))
                self:UiRect(vx0, sy0 + 9,  edgeW, 5.0, RGBA(236, 28, 36, math_floor(a * 0.30)))
                self:UiRect(vx0, sy0 + 14, edgeW, 8.0, RGBA(236, 28, 36, math_floor(a * 0.12)))
            end
            if offB then
                local a = calcPeakA(distB, pulse)
                if vy1 > sy1 then self:UiRect(vx0, sy1, edgeW, vy1 - sy1, RGBA(236, 28, 36, a)) end
                self:UiRect(vx0, sy1 - 2,  edgeW, 2.0, RGBA(236, 28, 36, a))
                self:UiRect(vx0, sy1 - 5,  edgeW, 3.0, RGBA(236, 28, 36, math_floor(a * 0.78)))
                self:UiRect(vx0, sy1 - 9,  edgeW, 4.0, RGBA(236, 28, 36, math_floor(a * 0.52)))
                self:UiRect(vx0, sy1 - 14, edgeW, 5.0, RGBA(236, 28, 36, math_floor(a * 0.30)))
                self:UiRect(vx0, sy1 - 22, edgeW, 8.0, RGBA(236, 28, 36, math_floor(a * 0.12)))
            end
        end
        local urs = self.uiRects
        for k = self.uiRectUsed + 1, bandEnd do
            local s = urs[k]
            if s and s.vis then
                s.vis = false
                if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end
            end
        end
        if #urs >= bandEnd and self.uiRectUsed < bandEnd then
            self.uiRectUsed = bandEnd
        end
    end

    local BG_SLOT_RESERVE = 64

    function Renderer:DrawWorld(map, player, role, entities, particles, boss, camX, camY, alpha, frameTick, hud, lang)
        local pal = M.THEMES[map.themeId] or M.THEMES[0]
        local C   = _rc.C
        self:BeginFrame(pal.skyTop)
        self.curFrameDrawWorld = true
        self.worldClipX0 = hud and hud.worldClipX0 or nil
        self.worldClipX1 = hud and hud.worldClipX1 or nil
        self.effMinX = (self.worldClipX0 and self.worldClipX0 > self.viewX0) and self.worldClipX0 or self.viewX0
        self.effMaxX = (self.worldClipX1 and self.worldClipX1 < self.viewX1) and self.worldClipX1 or self.viewX1
        self.suppressWorldUi = (hud and (hud.isPaused == true or hud.hideHud == true))
        self.bossSignDismissed = (hud and hud.bossSignDismissed == true)
        self.showTouchPadThisFrame = (hud and hud.showTouchPad == true)

        -- 首领竞技场宽仅 30 格，默认启用细节档 2；其余关卡按设备档位
        local detail = (map.isBossArena and 2) or (CONFIG.TERRAIN_DETAIL_LEVEL or 1)
        self.effectiveDetail = detail
        local themeId = map.themeId or 0
        local tVer = map.terrainVersion or map.visualVersion or 0
        if self.cacheMap ~= map or self.cacheMapVer ~= tVer or self.cacheDetail ~= detail or self.cacheTheme ~= themeId then
            self:BuildTerrainCache(map, pal, detail)
        end

        local vx0, vx1 = self.effMinX, self.effMaxX
        local vy0, vy1 = self.viewY0, self.viewY1
        local camXi = math_floor(camX)
        local camYi = math_floor(camY)
        local tx0 = Util.Max(0, math_floor((camXi + vx0) * INV_TILE))
        local tx1 = Util.Min(map.width - 1, math_floor((camXi + vx1) * INV_TILE))
        local c0 = Util.Max(0, math_floor(tx0 / CHUNK_TILES))
        local c1 = Util.Min(self.cacheNumChunks - 1, math_floor(tx1 / CHUNK_TILES))
        local wrs = self.worldRects

        -- 分级槽位上限：末尾预留 120 槽给首领与小恐龙，防止密集地形挤掉主角
        local poolCap      = CONFIG.POOL_WORLD_RECTS
        local limitCore    = poolCap - 320
        local limitDetail  = poolCap - 480
        local limitSpecial = poolCap - 260
        local limitCurrent = poolCap - 380
        local limitEntity  = poolCap - 140
        local limitPart    = poolCap - 120

        -- Band 1（槽 1..64）：静镜头 O(1) 全跳过 + 视差模环定槽写入
        local mapH = map.height or 20
        local isBoss = (map.isBossArena == true)
        local b1AnimKey = (themeId == 0) and math_floor(frameTick / 10)
                       or ((themeId == 1) and math_floor(frameTick / 12)
                       or ((themeId == 2) and ((frameTick >> 4) & 3) or 0))
        local canReuseWorld = self.prevFrameDrawWorld and (not self.minimized)
        if canReuseWorld and (#wrs >= BG_SLOT_RESERVE)
            and self.b1Theme == themeId and self.b1Detail == detail
            and self.b1CamX == camXi and self.b1CamY == camYi
            and self.b1Vx0 == vx0 and self.b1Vx1 == vx1 and self.b1Vy0 == vy0 and self.b1Vy1 == vy1
            and self.b1Scale == self.scale and self.b1MapH == mapH and self.b1Boss == isBoss
            and self.b1AnimKey == b1AnimKey then
            self.worldRectUsed = BG_SLOT_RESERVE
        else
            self.worldRectSoftLimit = BG_SLOT_RESERVE
            local tc = _rc.GetThemeCols(themeId)
            local bands = (detail >= 2) and 6 or 4
            local skyCols = (detail >= 2) and tc.sky6 or tc.sky4
            local bandH = (vy1 - vy0) / bands
            for b = 1, bands - 1 do
                PlaceFixedWorldRect(self, b, vx0, vy0 + b * bandH, vx1 - vx0, bandH + 0.6, skyCols[b])
            end
            if bands < 6 then HideWorldSlotRange(wrs, bands, 5) end
            local bgEnd = self:DrawParallaxBackdrop(themeId, camXi, camYi, mapH, map.floodActive == true, isBoss, vx0, vx1, vy0, vy1, frameTick, detail >= 2)
            HideWorldSlotRange(wrs, bgEnd + 1, BG_SLOT_RESERVE)
            self.worldRectUsed = BG_SLOT_RESERVE
            self.b1Theme = themeId; self.b1Detail = detail
            self.b1CamX = camXi; self.b1CamY = camYi
            self.b1Vx0 = vx0; self.b1Vx1 = vx1; self.b1Vy0 = vy0; self.b1Vy1 = vy1
            self.b1Scale = self.scale; self.b1MapH = mapH; self.b1Boss = isBoss; self.b1AnimKey = b1AnimKey
        end

        -- Band 2（静态地形+装饰微粒+出血封边）：静镜头 O(1) 全跳过 + 卷屏分块锚定桶零级联位移
        if canReuseWorld and (#wrs >= self.wrStaticBandEnd)
            and self.b2Map == map and self.b2MapVer == tVer and self.b2Detail == detail and self.b2Theme == themeId
            and self.b2CamX == camXi and self.b2CamY == camYi
            and self.b2Vx0 == vx0 and self.b2Vx1 == vx1 and self.b2Vy0 == vy0 and self.b2Vy1 == vy1
            and self.b2SafeX0 == self.safeX0 and self.b2SafeX1 == self.safeX1 and self.b2Scale == self.scale then
            self.worldRectUsed = self.wrStaticBandEnd
        else
            local detX0 = (vx0 > self.safeX0 - 40.0) and vx0 or (self.safeX0 - 40.0)
            local detX1 = (vx1 < self.safeX1 + 40.0) and vx1 or (self.safeX1 + 40.0)
            local numC = self.cacheNumChunks
            local maxVisC = math_floor((vx1 - vx0) / (CHUNK_TILES * TILE_SIZE)) + 2
            if maxVisC > numC then maxVisC = numC end
            if maxVisC < 1 then maxVisC = 1 end
            local maxCore = self.cacheMaxChunkCore
            local maxAll  = self.cacheMaxChunkAll
            local anchorBoth = (maxAll > 0)
                and (BG_SLOT_RESERVE + maxVisC * maxAll + 12 <= limitDetail)
                and ((maxAll - maxCore) * maxVisC <= 420)
            local anchorCoreOnly = (not anchorBoth) and (maxCore > 0)
                and (BG_SLOT_RESERVE + maxVisC * maxCore + 12 <= limitCore)
            local useAnchor = (anchorBoth or anchorCoreOnly) and ((c1 - c0 + 1) <= maxVisC)

            if useAnchor then
                local stride = anchorBoth and maxAll or maxCore
                local anchorEnd = BG_SLOT_RESERVE + maxVisC * stride
                if (not self.b2Anchored) or self.b2AnchorBuckets ~= maxVisC or self.b2AnchorStride ~= stride then
                    HideWorldSlotRange(wrs, BG_SLOT_RESERVE + 1, Util.Max(self.wrStaticBandEnd, anchorEnd))
                    self.b2Anchored = true
                    self.b2AnchorBuckets = maxVisC
                    self.b2AnchorStride = stride
                    self.b2BucketChunk = {}
                end
                local seenMask = 0
                for c = c0, c1 do
                    local b = c % maxVisC
                    seenMask = seenMask | (1 << b)
                    local bBase = BG_SLOT_RESERVE + b * stride
                    local slot = bBase
                    local rects = self.cacheStaticChunks[c]
                    if rects then
                        for i = 1, #rects, 5 do
                            slot = slot + 1
                            local sx = rects[i] - camXi
                            local rw = rects[i + 2]
                            if sx + rw > vx0 and sx < vx1 then
                                local sy = rects[i + 1] - camYi
                                local rh = rects[i + 3]
                                if sy + rh > vy0 and sy < vy1 then
                                    PlaceFixedWorldRect(self, slot, sx, sy, rw, rh, rects[i + 4])
                                else
                                    local s = wrs[slot]
                                    if s and s.vis then s.vis = false; if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end end
                                end
                            else
                                local s = wrs[slot]
                                if s and s.vis then s.vis = false; if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end end
                            end
                        end
                    end
                    if anchorBoth then
                        local details = self.cacheDetailChunks[c]
                        if details then
                            for i = 1, #details, 5 do
                                slot = slot + 1
                                local sx = details[i] - camXi
                                local rw = details[i + 2]
                                if sx + rw > detX0 and sx < detX1 then
                                    local sy = details[i + 1] - camYi
                                    local rh = details[i + 3]
                                    if sy + rh > vy0 and sy < vy1 then
                                        PlaceFixedWorldRect(self, slot, sx, sy, rw, rh, details[i + 4])
                                    else
                                        local s = wrs[slot]
                                        if s and s.vis then s.vis = false; if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end end
                                    end
                                else
                                    local s = wrs[slot]
                                    if s and s.vis then s.vis = false; if s.ctrl and s.ctrl.alive then s.ctrl:SetVisible(false) end end
                                end
                            end
                        end
                    end
                    if self.b2BucketChunk[b] ~= c then
                        HideWorldSlotRange(wrs, slot + 1, bBase + stride)
                        self.b2BucketChunk[b] = c
                    end
                end
                for b = 0, maxVisC - 1 do
                    if (seenMask & (1 << b)) == 0 and self.b2BucketChunk[b] ~= -1 then
                        HideWorldSlotRange(wrs, BG_SLOT_RESERVE + b * stride + 1, BG_SLOT_RESERVE + (b + 1) * stride)
                        self.b2BucketChunk[b] = -1
                    end
                end
                self.worldRectUsed = anchorEnd
                if not anchorBoth then
                    self.worldRectSoftLimit = limitDetail
                    for c = c0, c1 do
                        local details = self.cacheDetailChunks[c]
                        if details then
                            for i = 1, #details, 5 do
                                if self.worldRectUsed >= limitDetail then break end
                                local sx = details[i] - camXi
                                local rw = details[i + 2]
                                if sx + rw > detX0 and sx < detX1 then
                                    local sy = details[i + 1] - camYi
                                    local rh = details[i + 3]
                                    if sy + rh > vy0 and sy < vy1 then
                                        self:WorldRect(sx, sy, rw, rh, details[i + 4])
                                    end
                                end
                            end
                        end
                    end
                end
            else
                if self.b2Anchored then
                    self.b2Anchored = false
                    self.b2BucketChunk = {}
                end
                self.worldRectSoftLimit = limitCore
                for c = c0, c1 do
                    local rects = self.cacheStaticChunks[c]
                    if rects then
                        for i = 1, #rects, 5 do
                            local sx = rects[i] - camXi
                            local rw = rects[i + 2]
                            if sx + rw > vx0 and sx < vx1 then
                                local sy = rects[i + 1] - camYi
                                local rh = rects[i + 3]
                                if sy + rh > vy0 and sy < vy1 then
                                    self:WorldRect(sx, sy, rw, rh, rects[i + 4])
                                end
                            end
                        end
                    end
                end
                self.worldRectSoftLimit = limitDetail
                for c = c0, c1 do
                    local details = self.cacheDetailChunks[c]
                    if details then
                        for i = 1, #details, 5 do
                            if self.worldRectUsed >= limitDetail then break end
                            local sx = details[i] - camXi
                            local rw = details[i + 2]
                            if sx + rw > detX0 and sx < detX1 then
                                local sy = details[i + 1] - camYi
                                local rh = details[i + 3]
                                if sy + rh > vy0 and sy < vy1 then
                                    self:WorldRect(sx, sy, rw, rh, details[i + 4])
                                end
                            end
                        end
                    end
                end
            end

            self.worldRectSoftLimit = limitCore
            -- 地图外出血封边（首领关延展同主题要塞石墙，常规关延展暗石壁）
            local mapL = -camXi
            local mapR = map.width * TILE_SIZE - camXi
            local mapT = -camYi
            local mapB = map.height * TILE_SIZE - camYi
            local sideCol  = isBoss and pal.solidMain or C.SIDE_COL
            local sideEdge = isBoss and pal.solidDark or C.SIDE_EDGE
            local sideHi   = isBoss and pal.solidLight or C.SIDE_HI
            if mapL > vx0 + 0.5 then
                local lw = mapL - vx0
                self:WorldRect(vx0, vy0, lw, vy1 - vy0, sideCol)
                self:WorldRect(mapL - 2.0, vy0, 2.0, vy1 - vy0, sideEdge)
                if isBoss then
                    local sy0 = math_floor((vy0 + camYi) * INV_TILE) * 16 - camYi
                    for my = sy0, vy1, 16 do
                        self:WorldRect(vx0, my, lw, 1.05, pal.solidDark)
                    end
                end
            end
            if mapR < vx1 - 0.5 then
                local rw = vx1 - mapR
                self:WorldRect(mapR, vy0, rw, vy1 - vy0, sideCol)
                self:WorldRect(mapR, vy0, 2.0, vy1 - vy0, sideHi)
                if isBoss then
                    local sy0 = math_floor((vy0 + camYi) * INV_TILE) * 16 - camYi
                    for my = sy0, vy1, 16 do
                        self:WorldRect(mapR, my, rw, 1.05, pal.solidDark)
                    end
                end
            end
            if (isBoss or themeId >= 2) and mapT > vy0 + 0.5 then
                self:WorldRect(vx0, vy0, vx1 - vx0, mapT - vy0, pal.solidDark)
            end
            if mapB < vy1 - 0.5 then
                self:WorldRect(vx0, mapB, vx1 - vx0, vy1 - mapB, pal.solidDark)
            end

            -- 封存 Band 2（静态地形+微粒+出血封边），隔离卷屏变化免于扰动后续交互块与角色槽位
            self:SealWorldBand("wrStaticBandEnd", "wrStaticIdle", BG_SLOT_RESERVE, limitCore)
            self.b2Map = map; self.b2MapVer = tVer; self.b2Detail = detail; self.b2Theme = themeId
            self.b2CamX = camXi; self.b2CamY = camYi
            self.b2Vx0 = vx0; self.b2Vx1 = vx1; self.b2Vy0 = vy0; self.b2Vy1 = vy1
            self.b2SafeX0 = self.safeX0; self.b2SafeX1 = self.safeX1; self.b2Scale = self.scale
        end

        -- 延迟 WorldText 与谜题板至顶部 HUD 静态文案之后，消除 HUD 文本槽位位移与 TMP 重建
        self.deferWorldText = not self.suppressWorldUi
        _rc.wtCount = 0
        self.pendingPuzzleMap = nil

        -- 交互图块与宝石（扁平数组零哈希查找）；额外扫描左侧相邻 1 块内的 CLUE_WALL
        self.worldRectSoftLimit = limitSpecial
        if c0 > 0 and not self.suppressWorldUi and map.puzzleMode ~= PuzMode.NONE then
            local leftSpecs = self.cacheSpecialChunks[c0 - 1]
            if leftSpecs then
                for i = 1, #leftSpecs, 4 do
                    if leftSpecs[i + 2] == Tile.CLUE_WALL then
                        local sx = leftSpecs[i] * TILE_SIZE - camXi
                        if sx > vx0 - 256.0 and sx < vx1 then
                            local sy = leftSpecs[i + 1] * TILE_SIZE - camYi
                            if sy > vy0 - 32.0 and sy < vy1 + 16.0 then
                                self.pendingPuzzleMap = map; self.pendingPuzzleSx = sx; self.pendingPuzzleSy = sy; self.pendingPuzzleLang = lang
                            end
                        end
                    end
                end
            end
        end
        local dynState   = map.dynState
        local gemPresent = map.gemPresent
        for c = c0, c1 do
            local gems = self.cacheGemChunks[c]
            if gems then
                for i = 1, #gems, 4 do
                    if gemPresent[gems[i + 2]] then
                        local sx = gems[i] * TILE_SIZE - camXi
                        if sx > vx0 - 16.0 and sx < vx1 then
                            local sy = gems[i + 1] * TILE_SIZE - camYi
                            if sy > vy0 - 16.0 and sy < vy1 then
                                self:DrawGem(sx, sy, gems[i + 3], frameTick)
                            end
                        end
                    end
                end
            end
            local specs = self.cacheSpecialChunks[c]
            if specs then
                for i = 1, #specs, 4 do
                    local tx, ty, t = specs[i], specs[i + 1], specs[i + 2]
                    local sx = tx * TILE_SIZE - camXi
                    local minSx = (t == Tile.CLUE_WALL) and (vx0 - 256.0) or (vx0 - 16.0)
                    if sx > minSx and sx < vx1 then
                        local sy = ty * TILE_SIZE - camYi
                        if sy > vy0 - 32.0 and sy < vy1 + 16.0 then
                            if t == Tile.CLUE_WALL then
                                if not self.suppressWorldUi then
                                    self.pendingPuzzleMap = map; self.pendingPuzzleSx = sx; self.pendingPuzzleSy = sy; self.pendingPuzzleLang = lang
                                end
                            else
                                self:DrawSpecialTile(map, pal, tx, ty, sx, sy, t, dynState[specs[i + 3]] or 0, frameTick, lang)
                            end
                        end
                    end
                end
            end
        end

        -- 暗流两趟内联展开：Pass 1 每格恒定 1 槽（零回绕级联位移），Pass 2 集中绘回绕尾段
        self.worldRectSoftLimit = limitCurrent
        local curRev  = map.currentsReversed
        local curColH = curRev and C.CUR_REV or C.CUR_NORM
        local curColU = C.CUR_UP
        local ftHalf  = frameTick >> 1
        local curMinX = ((vx0 - 16.0) > (self.safeX0 - 40.0)) and (vx0 - 16.0) or (self.safeX0 - 40.0)
        local curMaxX = (vx1 < (self.safeX1 + 40.0)) and vx1 or (self.safeX1 + 40.0)
        local hasCurWrap = false
        for c = c0, c1 do
            local curs = self.cacheCurrentChunks[c]
            if curs then
                for i = 1, #curs, 3 do
                    local tx, ty, t = curs[i], curs[i + 1], curs[i + 2]
                    local sx = tx * TILE_SIZE - camXi
                    if sx > curMinX and sx < curMaxX then
                        local sy = ty * TILE_SIZE - camYi
                        if sy > vy0 - 32.0 and sy < vy1 + 16.0 then
                            if t == Tile.CURRENT_U then
                                local p = (15 - ((ftHalf + ((tx & 1) * 7)) & 15)) & 15
                                local s1 = (16 - p < 4) and (16 - p) or 4
                                if p > 12 then hasCurWrap = true end
                                self:WorldRect(sx + 6, sy + p, 2, s1, curColU)
                            else
                                local shift = (ftHalf + ((ty & 1) * 7)) & 15
                                local p = ((t == Tile.CURRENT_R) ~= curRev) and shift or ((15 - shift) & 15)
                                local cy1 = sy + ((((tx + ty) & 1) == 0) and 6 or 10)
                                local s1 = (16 - p < 4) and (16 - p) or 4
                                if p > 12 then hasCurWrap = true end
                                self:WorldRect(sx + p, cy1, s1, 2, curColH)
                            end
                        end
                    end
                end
            end
        end
        if hasCurWrap then
            for c = c0, c1 do
                local curs = self.cacheCurrentChunks[c]
                if curs then
                    for i = 1, #curs, 3 do
                        local tx, ty, t = curs[i], curs[i + 1], curs[i + 2]
                        local sx = tx * TILE_SIZE - camXi
                        if sx > curMinX and sx < curMaxX then
                            local sy = ty * TILE_SIZE - camYi
                            if sy > vy0 - 32.0 and sy < vy1 + 16.0 then
                                if t == Tile.CURRENT_U then
                                    local p = (15 - ((ftHalf + ((tx & 1) * 7)) & 15)) & 15
                                    if p > 12 then self:WorldRect(sx + 6, sy, 2, p - 12, curColU) end
                                else
                                    local shift = (ftHalf + ((ty & 1) * 7)) & 15
                                    local p = ((t == Tile.CURRENT_R) ~= curRev) and shift or ((15 - shift) & 15)
                                    if p > 12 then
                                        local cy1 = sy + ((((tx + ty) & 1) == 0) and 6 or 10)
                                        self:WorldRect(sx, cy1, p - 12, 2, curColH)
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        self.worldRectSoftLimit = limitEntity
        local eDense, eKind = entities.denseList, entities.kind
        local ePosX, ePosY, ePrevX, ePrevY, eW, eH = entities.posX, entities.posY, entities.prevX, entities.prevY, entities.w, entities.h
        for i = 1, entities.activeCount do
            local id = eDense[i]
            local skipDormant = false
            if eKind[id] == EntKind.SWIMMER then
                local stx = math_floor((ePosX[id] + eW[id] * 0.5) * INV_TILE)
                local sty = math_floor((ePosY[id] + eH[id] * 0.5) * INV_TILE)
                if map:IsDrainedFloodTile(stx, sty) then skipDormant = true end
            end
            if not skipDormant then
                local px0, py0 = ePrevX[id], ePrevY[id]
                local ex = math_floor(px0 + (ePosX[id] - px0) * alpha - camXi + 0.5)
                local ey = math_floor(py0 + (ePosY[id] - py0) * alpha - camYi + 0.5)
                if ex + eW[id] >= vx0 - 16 and ex <= vx1 + 16 and ey + eH[id] >= vy0 - 16 and ey <= vy1 + 16 then
                    self:DrawEntity(entities, id, ex, ey, frameTick)
                end
            end
        end

        self.worldRectSoftLimit = limitPart
        local pCnt = particles.count
        if pCnt > 0 then
            local pxA, pyA, psA, pcA = particles.x, particles.y, particles.size, particles.color
            for i = 1, pCnt do
                self:WorldRect(math_floor(pxA[i] - camXi + 0.5), math_floor(pyA[i] - camYi + 0.5), psA[i], psA[i], pcA[i])
            end
        end

        -- 封存 Band 3（交互块+暗流+实体+粒子），使首领与小恐龙槽位永不受暗流/弹幕/粒子数量波动抖动
        self:SealWorldBand("wrDynBandEnd", "wrDynIdle", self.wrStaticBandEnd, limitPart)

        -- 首领与小恐龙独占末尾保留波段（仅在实心支撑面上绘 1px 接触影，悬崖/水隙上绝不悬空出影）
        self.worldRectSoftLimit = poolCap
        if boss and boss.active and not boss.defeated then
            if (boss.y + boss.h) >= (boss.floorY - 2.0) then
                local bwx = boss.prevX + (boss.x - boss.prevX) * alpha
                local bwy = boss.prevY + (boss.y - boss.prevY) * alpha
                local btx = math_floor((bwx + boss.w * 0.5) * INV_TILE)
                local bty = math_floor((bwy + boss.h + 1.0) * INV_TILE)
                if map:IsSolidFor(btx, bty, 0, 1) or map:IsOneWay(btx, bty) then
                    self:WorldRect(math_floor(bwx) - camXi + 4, math_floor(bwy) - camYi + boss.h, boss.w - 8, 1.2, C.BOSS_SHD)
                end
            end
            self:DrawBoss(boss, camXi, camYi, alpha, frameTick)
        end

        if player.alive then
            local flashHide = (player.invulnTimer > 0.0) and (((frameTick >> 2) & 1) ~= 0)
            if not flashHide then
                local pwx = player.prevX + (player.x - player.prevX) * alpha
                local pwy = player.prevY + (player.y - player.prevY) * alpha
                local px = pwx - camXi
                local py = pwy - camYi
                if player.onGround and (not player.inWater) then
                    local footTx = math_floor((pwx + player.w * 0.5) * INV_TILE)
                    local footTy = (player.gravDir > 0)
                        and math_floor((pwy + player.h + 1.0) * INV_TILE)
                        or  math_floor((pwy - 1.0) * INV_TILE)
                    if map:IsSolidFor(footTx, footTy, role.abil, player.gravDir) or map:IsOneWay(footTx, footTy) then
                        local shY = (player.gravDir > 0) and (py + player.h) or (py - 1.0)
                        self:WorldRect(px + 2, shY, 8, 1.2, C.BLACK_SHD)
                    end
                end
                self:DrawLittleDino(
                    px, py, player.facing, player.gravDir, role.styleId,
                    player.walkPhase, player.tailPhase, player.vx, player.vy,
                    player.onGround, player.inWater, player.tailExcite, frameTick,
                    (role.abil & Abil.kFlipGrav) ~= 0, player.onFlipPad,
                    player.hasWeapon and player.weaponCooldown <= 0.0
                )
            end
        end

        -- 追击者离开画面时，按实际方位在屏幕对应边缘渲染脉动泛红警示
        if player.alive and not (hud and (hud.hideHud or hud.isPaused)) then
            self:DrawChaserEdgeGlow(entities, camXi, camYi, alpha, frameTick, vx0, vx1, vy0, vy1)
        end

        self.worldClipX0 = nil
        self.worldClipX1 = nil
        self.effMinX = self.viewX0
        self.effMaxX = self.viewX1
        if not (hud and (hud.hideHud or hud.isPaused)) then
            self:DrawHud(map, player, role, entities, boss, camXi, camYi, hud, lang)
        end
    end

    function Renderer:DrawEntity(pool, id, sx, sy, frameTick)
        local k = pool.kind[id]
        local sq = (pool.flags[id] & EFlag.SQUASHED) ~= 0
        local faceL = (pool.flags[id] & EFlag.FACING_L) ~= 0

        if k == EntKind.WALKER then
            if sq then
                self:WorldRect(sx, sy + 9, 14, 5, M.HAZARD.OUTLINE)
                self:WorldRect(sx + 1, sy + 10, 12, 3, M.HAZARD.FILL)
                return
            end
            self:WorldRect(sx + 1, sy + 2, 12, 10, M.HAZARD.OUTLINE)
            self:WorldRect(sx + 2, sy + 3, 10, 8, M.HAZARD.FILL)
            self:WorldRect(sx + 3, sy + 3, 4, 2, M.HAZARD.GLINT)
            local ex = faceL and (sx + 3) or (sx + 8)
            self:WorldRect(ex, sy + 6, 3, 3, RGB(255, 255, 255))
            self:WorldRect(faceL and ex or (ex + 2), sy + 7, 1.1, 1.1, RGB(16, 12, 20))
            local step = ((frameTick >> 3) & 1)
            self:WorldRect(sx + 2 + step, sy + 12, 3, 2, M.HAZARD.OUTLINE)
            self:WorldRect(sx + 9 - step, sy + 12, 3, 2, M.HAZARD.OUTLINE)
        elseif k == EntKind.FLYER then
            if sq then self:WorldRect(sx + 1, sy + 6, 12, 4, M.HAZARD.FILL); return end
            local wy = (((frameTick >> 2) & 1) == 1) and (sy - 2) or (sy + 2)
            self:WorldRect(sx - 2, wy, 5, 4, RGB(248, 248, 255))
            self:WorldRect(sx + 11, wy, 5, 4, RGB(248, 248, 255))
            self:WorldRect(sx + 1, sy + 1, 12, 10, M.HAZARD.OUTLINE)
            self:WorldRect(sx + 2, sy + 2, 10, 8, RGB(255, 118, 38))
            self:WorldRect(sx + 4, sy + 3, 6, 2, M.HAZARD.GLINT)
            self:WorldRect(sx + 4, sy + 6, 2, 2, RGB(255, 255, 255))
            self:WorldRect(sx + 8, sy + 6, 2, 2, RGB(255, 255, 255))
        elseif k == EntKind.SWIMMER then
            if sq then self:WorldRect(sx + 1, sy + 6, 12, 4, M.HAZARD.FILL); return end
            local wag = (((frameTick >> 3) & 1) == 1) and 1 or -1
            self:WorldRect(faceL and (sx + 13) or (sx - 2), sy + 4 + wag, 3, 4, M.HAZARD.STRIPE)
            self:WorldRect(sx + 1, sy + 1, 12, 10, M.HAZARD.OUTLINE)
            self:WorldRect(sx + 2, sy + 2, 10, 8, M.HAZARD.FILL)
            self:WorldRect(sx + 3, sy + 2, 5, 2, M.HAZARD.GLINT)
            self:WorldRect(sx + 6, sy, 1.1, 1.1, M.HAZARD.GLINT)
            self:WorldRect(sx + 6, sy + 11, 1.1, 1.1, M.HAZARD.GLINT)
            local ex = faceL and (sx + 3) or (sx + 9)
            self:WorldRect(ex, sy + 4, 2, 2, RGB(255, 255, 255))
            self:WorldRect(ex, sy + 5, 1.1, 1.1, RGB(16, 12, 18))
        elseif k == EntKind.HEART_PICKUP then
            local bob = Util.FastFloor((Util.FastSin64(frameTick >> 1) * 2) / 128.0)
            self:DrawHeartIcon(sx + 1, sy + 1 + bob, true, true)
        elseif k == EntKind.BERRY_PICKUP then
            local bob = Util.FastFloor((Util.FastSin64(frameTick >> 1) * 2) / 128.0)
            self:WorldRect(sx + 1, sy + 2 + bob, 8, 7, RGB(24, 18, 32))
            self:WorldRect(sx + 2, sy + 3 + bob, 6, 5, RGB(255, 68, 178))
            self:WorldRect(sx + 3, sy + 1 + bob, 4, 2, RGB(72, 224, 96))
            self:WorldRect(sx + 3, sy + 4 + bob, 1.2, 1.2, RGB(255, 232, 248))
        elseif k == EntKind.PLAYER_SHOT then
            local pulse = ((frameTick >> 1) & 1)
            self:WorldRect(sx - 1, sy - 1, 10, 10, RGB(220, 62, 24))
            self:WorldRect(sx, sy, 8, 8, RGB(255, 168, 36))
            self:WorldRect(sx + 2, sy + 2 - pulse, 4, 4, RGB(255, 252, 210))
        elseif k == EntKind.BOSS_SHOT then
            local bw, bh = pool.w[id], pool.h[id]
            if (pool.flags[id] & EFlag.BOSS_BARRIER) ~= 0 then
                if pool.timer[id] < 0.55 then
                    if ((frameTick >> 1) & 1) == 1 then
                        self:WorldBorderOnly(sx, sy, bw, bh, RGB(255, 236, 72), 1.0)
                        self:WorldRect(sx + bw * 0.5 - 1, sy, 2, bh, RGB(255, 180, 56))
                    end
                else
                    self:WorldRect(sx, sy, bw, bh, RGB(82, 16, 48))
                    self:WorldRect(sx + 2, sy, bw - 4, bh, RGB(255, 58, 148))
                    local glow = (((frameTick >> 1) & 1) == 1) and 4 or 3
                    self:WorldRect(sx + glow, sy, Util.Max(2, bw - glow * 2), bh, RGB(255, 240, 210))
                end
            else
                local core = M.HAZARD.FILL
                if (pool.flags[id] & EFlag.BOSS_DEPTH) ~= 0 then core = RGB(62, 218, 255)
                elseif (pool.flags[id] & EFlag.BOSS_BEAM) ~= 0 then core = RGB(214, 72, 255)
                elseif (pool.flags[id] & EFlag.BOSS_WAVE) ~= 0 then core = RGB(255, 148, 38) end
                self:WorldRect(sx, sy, bw, bh, M.HAZARD.OUTLINE)
                self:WorldRect(sx + 1, sy + 1, bw - 2, bh - 2, core)
                self:WorldRect(sx + 3, sy + 2, Util.Max(2, bw - 6), Util.Max(2, bh - 6), M.HAZARD.GLINT)
            end
        elseif k == EntKind.FLOAT_RAFT then
            local rw, rh = pool.w[id], pool.h[id]
            self:WorldRect(sx, sy, rw, rh, RGB(52, 34, 18))
            self:WorldRect(sx + 1, sy + 1, rw - 2, 4, RGB(224, 168, 82))
            self:WorldRect(sx + 2, sy + 5, rw - 4, rh - 6, RGB(98, 224, 242))
            local px = sx + 6
            while px < sx + rw - 4 do
                self:WorldRect(px, sy + 1, 2, 4, RGB(118, 74, 34))
                px = px + 8
            end
        elseif k == EntKind.VEHICLE then
            local vw, vh = pool.w[id], pool.h[id]
            local act = (pool.flags[id] & EFlag.ACTIVE_MECH) ~= 0
            self:WorldRect(sx, sy, vw, vh, RGB(28, 32, 44))
            self:WorldRect(sx + 1, sy + 1, vw - 2, 4, RGB(255, 196, 52))
            self:WorldRect(sx + 2, sy + 5, vw - 4, vh - 6, RGB(84, 134, 198))
            local jc = act and ((((frameTick >> 1) & 1) == 1) and RGB(92, 255, 255) or RGB(255, 220, 72)) or RGB(128, 138, 158)
            self:WorldRect(sx + 3, sy + vh - 2, 6, 3, jc)
            self:WorldRect(sx + vw - 9, sy + vh - 2, 6, 3, jc)
            if act then self:WorldRect(sx - 4, sy + 4, 4, 3, RGB(255, 180, 48)) end
        elseif k == EntKind.CHASER then
            local cw, ch = pool.w[id], pool.h[id]
            local act = (pool.flags[id] & EFlag.ACTIVE_MECH) ~= 0
            local roaring = act and (pool.timer[id] < 0.45)
            local rx = sx + (roaring and ((((frameTick >> 1) & 1) == 1) and 2 or -2) or 0)
            local spin = (frameTick >> 1) & 3
            local bodyCol = roaring and RGB(255, 112, 48) or (act and RGB(236, 48, 42) or RGB(126, 62, 68))
            local eyeCol  = roaring and RGB(255, 255, 224) or (act and RGB(255, 236, 62) or RGB(180, 140, 92))
            self:WorldRect(rx, sy, cw, ch, M.HAZARD.OUTLINE)
            self:WorldRect(rx + 2, sy + 2, cw - 4, ch - 4, bodyCol)
            self:WorldRect(rx + 5, sy + 5, cw - 10, ch - 10, RGB(42, 22, 34))
            self:WorldRect(rx + (faceL and 5 or 8) + (spin & 1), sy + 7, 6, 5, eyeCol)
            self:WorldRect(rx - 2, sy + 4 + spin * 2, 3, 3, M.HAZARD.GLINT)
            self:WorldRect(rx + cw - 1, sy + 4 + (3 - spin) * 2, 3, 3, M.HAZARD.GLINT)
            self:WorldRect(rx + 4 + spin * 2, sy - 2, 3, 3, M.HAZARD.GLINT)
        end
    end

    function Renderer:DrawBoss(boss, camX, camY, alpha, frameTick)
        local sx = Util.FastFloor(Util.Lerp(boss.prevX, boss.x, alpha)) - camX
        local sy = Util.FastFloor(Util.Lerp(boss.prevY, boss.y, alpha)) - camY
        local dirBack = (boss.facing < 0) and 1 or -1
        local w0 = Util.FastFloor((Util.FastSin64(boss.tailPhase) * 2) / 128.0)
        local w1 = Util.Clamp(Util.FastFloor((Util.FastSin64(boss.tailPhase - 14) * 4) / 128.0), w0 - 2, w0 + 2)
        local tx0 = sx + ((boss.facing < 0) and 31 or -5)
        local ty0 = sy + 20 + w0
        local tx1 = tx0 + dirBack * 6
        local ty1 = sy + 20 + w1
        self:WorldRect(tx0, ty0, 9, 8, RGB(26, 16, 34))
        self:WorldRect(tx0 + 1, ty0 + 1, 7, 6, (boss.arenaPhase >= 3) and RGB(218, 42, 62) or RGB(168, 38, 56))
        self:WorldRect(tx1, ty1, 8, 6, RGB(26, 16, 34))
        self:WorldRect(tx1 + 1, ty1 + 1, 6, 4, RGB(246, 188, 52))

        local hurtFlash = (boss.hurtTimer > 0.0) and (((frameTick >> 1) & 1) ~= 0)
        local baseArmor = (boss.arenaPhase >= 3) and RGB(210, 32, 48) or ((boss.arenaPhase == 2) and RGB(178, 42, 78) or RGB(164, 36, 54))
        local armor = hurtFlash and RGB(255, 255, 255) or baseArmor
        local trim  = hurtFlash and RGB(255, 232, 160) or RGB(246, 182, 48)
        local dark  = RGB(24, 16, 30)

        local crownCol = (boss.phase == BPhase.RECOVER) and RGB(96, 255, 168)
                      or ((boss.phase == BPhase.TELEGRAPH) and RGB(255, 250, 120) or trim)
        self:WorldRect(sx + 7, sy - 3, 20, 5, dark)
        self:WorldRect(sx + 8, sy - 2, 18, 3, crownCol)
        self:WorldRect(sx, sy, 34, 30, dark)
        self:WorldRect(sx + 2, sy + 2, 30, 26, armor)
        self:WorldRect(sx + 6, sy + 14, 22, 12, RGB(62, 52, 74))

        local visorCol = RGB(255, 58, 58)
        if boss.intent == BIntent.RETREAT then visorCol = RGB(68, 178, 255)
        elseif boss.intent == BIntent.PREPARE_JUMP then visorCol = RGB(255, 236, 62)
        elseif boss.intent == BIntent.FLANK then visorCol = RGB(62, 252, 236) end
        local vx = (boss.facing < 0) and (sx + 4) or (sx + 18)
        self:WorldRect(vx, sy + 6, 12, 5, dark)
        self:WorldRect(vx + 1, sy + 7, 10, 3, visorCol)

        local st = ((frameTick >> 3) & 1)
        self:WorldRect(sx + 4, sy + 29 + st, 9, 5, dark)
        self:WorldRect(sx + 21, sy + 29 + (1 - st), 9, 5, dark)
    end

    -- 终章首领击破闪烁帧（简洁爆裂消散，无滑稽彩蛋）
    function Renderer:DrawBossDefeated(boss, camX, camY, alpha, frameTick)
        if not boss.active then return end
        local jitterX = (((frameTick >> 1) & 1) ~= 0) and 2 or -2
        local sx = Util.FastFloor(Util.Lerp(boss.prevX, boss.x, alpha)) - camX + jitterX
        local sy = Util.FastFloor(Util.Lerp(boss.prevY, boss.y, alpha)) - camY
        local dirBack = (boss.facing < 0) and 1 or -1
        local w0 = Util.FastFloor((Util.FastSin64(boss.tailPhase) * 2) / 128.0)
        local w1 = Util.Clamp(Util.FastFloor((Util.FastSin64(boss.tailPhase - 14) * 3) / 128.0), w0 - 2, w0 + 2)
        local tx0 = sx + ((boss.facing < 0) and 31 or -5)
        local ty0 = sy + 20 + w0
        local tx1 = tx0 + dirBack * 6
        local ty1 = sy + 20 + w1
        local dark = RGB(24, 16, 30)
        self:WorldRect(tx0, ty0, 9, 8, dark)
        self:WorldRect(tx0 + 1, ty0 + 1, 7, 6, RGB(168, 38, 56))
        self:WorldRect(tx1, ty1, 8, 6, dark)
        self:WorldRect(tx1 + 1, ty1 + 1, 6, 4, RGB(246, 188, 52))

        local hurtFlash = (((frameTick >> 1) & 1) ~= 0)
        local armor = hurtFlash and RGB(255, 248, 236) or RGB(168, 38, 58)
        local crown = hurtFlash and RGB(255, 236, 170) or RGB(94, 90, 102)
        self:WorldRect(sx + 7, sy - 3, 20, 5, dark)
        self:WorldRect(sx + 8, sy - 2, 18, 3, crown)
        self:WorldRect(sx, sy, 34, 30, dark)
        self:WorldRect(sx + 2, sy + 2, 30, 26, armor)
        self:WorldRect(sx + 6, sy + 14, 22, 12, RGB(62, 52, 74))

        local vx = (boss.facing < 0) and (sx + 4) or (sx + 18)
        self:WorldRect(vx, sy + 6, 12, 5, dark)
        self:WorldRect(vx + 1, sy + 7, 10, 3, hurtFlash and RGB(255, 255, 255) or RGB(140, 126, 148))

        self:WorldRect(sx + 4, sy + 29, 9, 5, dark)
        self:WorldRect(sx + 21, sy + 29, 9, 5, dark)
    end

    -- 终章破晓草坡背景（暮红 -> 暖陶破晓 -> 晴空蓝天 + 飘云 + 起伏绿丘 + 草地）
    function Renderer:DrawEndingMeadowBackdrop(dawnProgress, frameTick, groundY)
        local p = (dawnProgress < 0.0) and 0.0 or ((dawnProgress > 1.0) and 1.0 or dawnProgress)
        local fullDay = (p >= 1.0)
        local dayCols = fullDay and _rc.GetEndingDayCols() or nil
        local th0 = M.THEMES[0]
        local topCol, botCol
        if fullDay then
            topCol = dayCols.topCol
        elseif p < 0.5 then
            local k = p * 2.0
            topCol = Util.LerpRGBA(RGB(48, 26, 46), RGB(82, 74, 134), k)
            botCol = Util.LerpRGBA(RGB(106, 46, 56), RGB(226, 134, 92), k)
        else
            local k = (p - 0.5) * 2.0
            topCol = Util.LerpRGBA(RGB(82, 74, 134), th0.skyTop, k)
            botCol = Util.LerpRGBA(RGB(226, 134, 92), th0.skyBot, k)
        end

        self:BeginFrame(topCol)
        local bands = 6
        local topY = self.viewY0 - 12.0
        local bandH = (groundY - topY) / bands
        if fullDay then
            local sky = dayCols.sky
            for b = 0, bands - 1 do
                self:FullSpanWorldRect(topY + b * bandH, bandH + 1.0, sky[b])
            end
        else
            for b = 0, bands - 1 do
                self:FullSpanWorldRect(topY + b * bandH, bandH + 1.0, Util.LerpRGBA(topCol, botCol, (b + 0.5) / bands))
            end
        end

        -- 破晓残留星点（锚定可见安全区上沿）
        if p < 0.78 then
            local sCol = Util.LerpRGBA(topCol, RGB(250, 246, 224), 1.0 - p / 0.78)
            local syBase = (self.safeY0 or 0.0) + 14.0
            local sySpan = Util.Max(1, math_floor(groundY - syBase - 42.0))
            local vwInt  = Util.Max(1, math_floor(self.viewW))
            for s = 0, 11 do
                local sx = self.viewX0 + ((s * 67 + 23) % vwInt)
                local sy = syBase + ((s * 37 + 11) % sySpan)
                local sz = ((((frameTick >> 4) + s) & 3) == 0) and 2 or 1
                self:WorldRect(sx, sy, sz, sz, sCol)
            end
        end

        -- 飘动白云（极轻量矩形）
        local cHi = fullDay and dayCols.cHi or Util.LerpRGBA(RGB(248, 218, 198), RGB(246, 251, 255), p)
        local cSh = fullDay and dayCols.cSh or Util.LerpRGBA(RGB(212, 146, 124), RGB(190, 214, 232), p)
        local drift = (frameTick >> 3) % 360
        local xStart = math_floor((self.viewX0 - 360) / 360) * 360
        local xEnd = self.viewX0 + self.viewW + 60
        local ox = xStart
        while ox <= xEnd do
            local bx = ox - drift
            self:WorldRect(bx + 30, 30, 26, 5, cHi); self:WorldRect(bx + 26, 34, 34, 6, cHi); self:WorldRect(bx + 28, 39, 30, 2, cSh)
            self:WorldRect(bx + 162, 18, 20, 5, cHi); self:WorldRect(bx + 158, 22, 28, 6, cHi); self:WorldRect(bx + 160, 27, 24, 2, cSh)
            self:WorldRect(bx + 276, 42, 30, 5, cHi); self:WorldRect(bx + 272, 46, 38, 6, cHi); self:WorldRect(bx + 274, 51, 34, 2, cSh)
            ox = ox + 360
        end

        -- 经典阶梯绿丘远景
        local hFill = fullDay and dayCols.hFill or Util.LerpRGBA(RGB(72, 92, 84), th0.hillFar, p)
        local sFill = fullDay and dayCols.sFill or Util.LerpRGBA(hFill, th0.grassEdge, 0.56)
        local hDrift = (frameTick // 20) % 320
        local hx = math_floor((self.viewX0 - 320) / 320) * 320
        while hx <= xEnd do
            local cx1 = hx - hDrift + 68
            local cx2 = hx - hDrift + 216
            self:WorldRect(cx1 - 54, groundY - 20, 108, 20, hFill)
            self:WorldRect(cx1 - 38, groundY - 38, 76, 18, hFill)
            self:WorldRect(cx1 - 20, groundY - 50, 40, 12, hFill)
            self:WorldRect(cx2 - 68, groundY - 24, 136, 24, hFill)
            self:WorldRect(cx2 - 48, groundY - 46, 96, 22, hFill)
            self:WorldRect(cx2 - 24, groundY - 62, 48, 16, hFill)
            self:WorldRect(cx1 + 32, groundY - 12, 44, 12, sFill)
            self:WorldRect(cx2 - 92, groundY - 16, 54, 16, sFill)
            hx = hx + 320
        end

        -- 草地与泥土底层
        local gHi  = fullDay and dayCols.gHi  or Util.LerpRGBA(RGB(62, 144, 72), th0.grassTop, p)
        local gLo  = fullDay and dayCols.gLo  or Util.LerpRGBA(RGB(44, 108, 56), th0.grassEdge, p)
        local dirt = fullDay and dayCols.dirt or Util.LerpRGBA(RGB(106, 72, 46), th0.solidMain, p)
        self:FullSpanWorldRect(groundY, 4.0, gHi)
        self:FullSpanWorldRect(groundY + 4.0, 2.0, gLo)
        self:FullSpanWorldRect(groundY + 6.0, (self.viewY0 + self.viewH + 30.0) - (groundY + 6.0), dirt)
    end

    -- 暗边渐隐幕布（渐隐带严格锚定安全区 safeY0/safeY1，实心黑边外延覆盖全出血区）
    function Renderer:DrawDarkEdgeFade(topSolidH, topFadeH, botFadeH, botSolidH)
        local topOuter  = self.viewY0 - 16.0
        local botOuter  = self.viewY1 + 16.0
        local topAnchor = self.safeY0 or 0.0
        local botAnchor = self.safeY1 or LOGIC_H
        if topSolidH > 0 then
            self:FullSpanUiRect(topOuter, (topAnchor + topSolidH) - topOuter, RGBA(20, 20, 19, 255))
        elseif topFadeH > 0 and topAnchor > topOuter then
            self:FullSpanUiRect(topOuter, topAnchor - topOuter, RGBA(20, 20, 19, 255))
        end
        if topFadeH > 0 then
            local step = topFadeH / 3.0
            local y0 = topAnchor + topSolidH
            self:FullSpanUiRect(y0,            step + 0.5, RGBA(20, 20, 19, 196))
            self:FullSpanUiRect(y0 + step,     step + 0.5, RGBA(20, 20, 19, 118))
            self:FullSpanUiRect(y0 + step * 2, step + 0.5, RGBA(20, 20, 19, 48))
        end
        if botFadeH > 0 then
            local step = botFadeH / 3.0
            local yBase = botAnchor - botSolidH - botFadeH
            self:FullSpanUiRect(yBase,            step + 0.5, RGBA(20, 20, 19, 48))
            self:FullSpanUiRect(yBase + step,     step + 0.5, RGBA(20, 20, 19, 118))
            self:FullSpanUiRect(yBase + step * 2, step + 0.5, RGBA(20, 20, 19, 196))
        end
        if botSolidH > 0 then
            local yS = botAnchor - botSolidH
            self:FullSpanUiRect(yS, botOuter - yS, RGBA(20, 20, 19, 255))
        elseif botFadeH > 0 and botOuter > botAnchor then
            self:FullSpanUiRect(botAnchor, botOuter - botAnchor, RGBA(20, 20, 19, 255))
        end
    end

    function Renderer:DrawParticlesOnly(particles, camX, camY)
        local cx = camX or 0
        local cy = camY or 0
        for i = 1, particles.count do
            self:WorldRect(
                Util.FastFloor(particles.x[i] - cx + 0.5),
                Util.FastFloor(particles.y[i] - cy + 0.5),
                particles.size[i], particles.size[i], particles.color[i]
            )
        end
    end

    -- 谜题板、暗色极简三胶囊 HUD 与调试叠加层
    function Renderer:DrawPuzzleBoard(map, sx, sy, lang)
        local U = M.UICOL
        local boardW = (map.puzzleMode == PuzMode.SAT3) and 216
                    or ((map.puzzleMode == PuzMode.SUBSET_SUM) and 206 or 190)
        local maxBx = self.safeX1 - boardW - 8
        if self.showTouchPadThisFrame then
            local halfWLogic = (self.canvasW * 0.5) / Util.Max(0.1, self.scale)
            local extraSide = Util.Clamp(halfWLogic - LOGIC_W * 0.5, 0.0, 48.0)
            local touchRoleLeft = LOGIC_W + extraSide * 0.65 - 52.0
            maxBx = Util.Min(maxBx, touchRoleLeft - boardW)
        end
        local minBx = self.safeX0 + 8
        if maxBx < minBx then maxBx = minBx end
        local bx = Util.Clamp(sx - 20, minBx, maxBx)
        local topOff = (map.puzzleMode == PuzMode.SAT3) and 14 or ((map.puzzleMode == PuzMode.SUBSET_SUM) and 4 or 0)
        local by = Util.Clamp(sy - 62, Util.Max(22, self.safeY0 + 22) + topOff, self.safeY1 - 76)
        if map.puzzleMode == PuzMode.SEQUENCE then
            self:UiOutlineBox(bx, by, 190, 30, U.GLASS_DEEP, U.LINE_HI, 1.0)
            self:UiRect(bx, by + 3, 2.0, 24, map.puzzleSolved and U.OK or U.ACCENT)
            self:UiText(bx + 6, by + 2, 180, 12, M.Tr(lang, "CLUE_SEQ_T"), U.ACCENT, 6.0, 1)
            local sKey = (lang or 0) * 16384 + (map.seqExpected[0] or 0) * 256 + (map.seqExpected[1] or 0) * 64 + (map.seqExpected[2] or 0) * 16 + (map.seqProgress or 0)
            if self.lastPuzSeqKey ~= sKey then
                self.lastPuzSeqKey = sKey
                self.lastPuzSeqStr = string.format(M.Tr(lang, "CLUE_SEQ_H"),
                    map.seqExpected[0] + 1, map.seqExpected[1] + 1, map.seqExpected[2] + 1, map.seqProgress)
            end
            self:UiText(bx + 6, by + 15, 180, 13, self.lastPuzSeqStr, map.puzzleSolved and U.OK or U.INK, 6.4, 1)
        elseif map.puzzleMode == PuzMode.SAT3 then
            self:UiOutlineBox(bx, by - 14, 216, 62, U.GLASS_DEEP, map.puzzleSolved and U.OK or U.LINE_HI, 1.0)
            self:UiRect(bx, by - 11, 2.0, 56, map.puzzleSolved and U.OK or U.ACCENT)
            local hKey = (lang or 0) * 64 + (map.satMask & 7) * 2 + (map.puzzleSolved and 1 or 0)
            if self.lastPuzSatKey ~= hKey then
                self.lastPuzSatKey = hKey
                self.lastPuzSatStr = string.format("%s X1=%d X2=%d X3=%d %s",
                    M.Tr(lang, "CLUE_3SAT_T"),
                    (map.satMask & 1) ~= 0 and 1 or 0, (map.satMask & 2) ~= 0 and 1 or 0, (map.satMask & 4) ~= 0 and 1 or 0,
                    M.Tr(lang, map.puzzleSolved and "CLUE_OPEN" or "CLUE_LOCK"))
            end
            self:UiText(bx + 6, by - 12, 206, 12, self.lastPuzSatStr, map.puzzleSolved and U.OK or U.ACCENT, 5.4, 1)
            local okCls, noCls = _rc.SAT3_OK, _rc.SAT3_NO
            for i = 0, 3 do
                local ok = map:Eval3SatClause(i)
                local col = ok and U.INK or U.MID
                local lampCol = ok and U.OK or U.DANGER
                local ly = by + 2 + i * 11
                self:UiRect(bx + 8, ly + 2.5, 4.5, 4.5, lampCol)
                self:UiText(bx + 17, ly, 192, 10, ok and okCls[i + 1] or noCls[i + 1], col, 5.6, 0)
            end
        elseif map.puzzleMode == PuzMode.SUBSET_SUM then
            self:UiOutlineBox(bx, by - 4, 206, 32, U.GLASS_DEEP, map.puzzleSolved and U.OK or U.LINE_HI, 1.0)
            self:UiRect(bx, by - 1, 2.0, 26, map.puzzleSolved and U.OK or U.ACCENT)
            self:UiText(bx + 6, by - 2, 196, 12, M.Tr(lang, "CLUE_SUB_T"), U.ACCENT, 6.0, 1)
            local curSum = map:CurrentSubsetSum()
            local subKey = (lang or 0) * 65536 + curSum * 256 + (map.subsetTarget or 0) * 2 + (map.puzzleSolved and 1 or 0)
            if self.lastPuzSubKey ~= subKey then
                self.lastPuzSubKey = subKey
                self.lastPuzSubStr = string.format(M.Tr(lang, "CLUE_SUB_H"), curSum, map.subsetTarget,
                    M.Tr(lang, map.puzzleSolved and "CLUE_OPEN" or "CLUE_LOCK"))
            end
            self:UiText(bx + 6, by + 12, 196, 14, self.lastPuzSubStr, map.puzzleSolved and U.OK or U.INK, 6.4, 1)
        end
    end

    function Renderer:DrawHud(map, player, role, entities, boss, camX, camY, hud, lang)
        local U = M.UICOL

        -- 左上悬浮胶囊：红心 + 角色色点 + 角色名 + 火球/宝石
        self:UiOutlineBox(6, 4, 186, 15, U.GLASS, U.LINE, 1.0)
        for h = 0, player.maxHp - 1 do
            self:DrawHeartIcon(10 + h * 9, 8, h < player.hp, false)
        end
        self:UiRect(38, 7, 1.0, 9, U.LINE_HI)
        self:UiRect(43, 9.5, 3.5, 3.5, U.ROLE[hud.roleIdx] or U.ACCENT)

        local rKey = _rc.ROLE_NAME_KEYS[hud.roleIdx] or "ROLE_NAME_0"
        local rTxt
        if hud.swapCooldown > 0.0 then
            local sw10 = math_floor(hud.swapCooldown * 10.0 + 0.5)
            local swKey = (lang or 0) * 4096 + (hud.roleIdx or 0) * 1024 + sw10
            if self.lastHudSwapKey ~= swKey then
                self.lastHudSwapKey = swKey
                self.lastHudSwapStr = string.format("%s(%.1f)", M.Tr(lang, rKey), sw10 * 0.1)
            end
            rTxt = self.lastHudSwapStr
        else
            rTxt = M.Tr(lang, rKey)
        end
        self:UiText(49, 4, 72, 15, rTxt, U.INK, 5.8, 0)

        self:UiRect(122, 7, 1.0, 9, U.LINE_HI)
        if player.hasWeapon then
            if player.weaponCooldown <= 0.0 then
                self:UiText(126, 4, 64, 15, M.Tr(lang, hud.showTouchPad and "HUD_FIRE_OK_M" or "HUD_FIRE_OK"), U.ACCENT, 5.6, 0)
            else
                local cd10 = math_floor(player.weaponCooldown * 10.0 + 0.5)
                local cdKey = (lang or 0) * 1024 + cd10
                if self.lastHudCdKey ~= cdKey then
                    self.lastHudCdKey = cdKey
                    self.lastHudCdStr = string.format(M.Tr(lang, "HUD_CD_FMT"), cd10 * 0.1)
                end
                self:UiText(126, 4, 64, 15, self.lastHudCdStr, U.DANGER, 5.6, 0)
            end
        else
            local gKey = (lang or 0) * 65536 + (hud.gemsCollected or 0) * 256 + (hud.gemsTotal or 0)
            if self.lastHudGemKey ~= gKey then
                self.lastHudGemKey = gKey
                self.lastHudGemStr = string.format(M.Tr(lang, "HUD_GEM_FMT"), hud.gemsCollected, hud.gemsTotal)
            end
            self:UiText(126, 4, 64, 15, self.lastHudGemStr, U.WARN, 5.6, 0)
        end

        -- 右上悬浮胶囊：首领白色残影血条 / 氧气条 / 关卡名（静态文本排在计时器前以利点阵前缀跳过）
        if boss and boss.active then
            self:UiOutlineBox(290, 4, 184, 15, U.GLASS, U.LINE, 1.0)
            local lampCol = (boss.phase == BPhase.RECOVER) and U.OK or U.WARN
            self:UiRect(296, 9.5, 4.0, 4.0, lampCol)
            local bpKey = (lang or 0) * 16 + (boss.arenaPhase or 1)
            if self.lastBossPhKey ~= bpKey then
                self.lastBossPhKey = bpKey
                self.lastBossPhStr = string.format("%s P%d", M.Tr(lang, "HUD_BOSS"), boss.arenaPhase)
            end
            self:UiText(303, 4, 46, 15, self.lastBossPhStr, U.MID, 5.6, 0)
            local bx, by, bw, bh = 352, 9, 116, 5
            self:UiRect(bx, by, bw, bh, U.BG1)
            local ghostHp = (hud.bossGhostHp and hud.bossGhostHp > boss.hp) and hud.bossGhostHp or boss.hp
            local invMax = 1.0 / Util.Max(1, boss.maxHp)
            local gw = math_floor(ghostHp * bw * invMax * 4.0 + 0.5) * 0.25
            local fw = math_floor(boss.hp * bw * invMax * 4.0 + 0.5) * 0.25
            local barCol = (boss.arenaPhase >= 3) and _rc.C.BOSS_BAR_P3 or U.DANGER
            -- 恒定槽位布局（残影消失时重叠于血条下层零视觉差异），杜绝首领扣血牵连后序 HUD 槽位位移
            self:UiRect(bx, by, (gw > 0.0) and gw or 0.01, bh, (gw > fw) and U.GHOST_HP or barCol)
            self:UiRect(bx, by, (fw > 0.0) and fw or 0.01, bh, (fw > 0.0) and barCol or U.BG1)
            self:UiRect(bx, by, (fw > 0.0) and fw or 0.01, 1.0, (fw > 0.0) and ((boss.arenaPhase >= 3) and _rc.BOSS_BAR_HI_P3 or _rc.BOSS_BAR_HI_NM) or U.BG1)
            -- 1/3（P3: 10HP）与 2/3（P2: 20HP）阶段刻度线（取整对齐避免次像素模糊）
            self:UiRect(math_floor(bx + bw / 3.0 + 0.5),       by, 1.0, bh, U.BG0)
            self:UiRect(math_floor(bx + (bw * 2.0) / 3.0 + 0.5), by, 1.0, bh, U.BG0)
        elseif (role.abil & Abil.kSwim) ~= 0 and (player.inWater or player.breath < role.breathMax - 0.5) then
            self:UiOutlineBox(314, 4, 160, 15, U.GLASS, U.LINE, 1.0)
            local o2Txt = player.waterBoosting and M.Tr(lang, "HUD_BOOST") or M.Tr(lang, "HUD_O2")
            local o2Col = player.waterBoosting and U.WARN or U.ROLE[1]
            self:UiText(318, 4, 42, 15, o2Txt, o2Col, 5.6, 2)
            self:UiRect(364, 9, 104, 5, U.BG1)
            local ratio = Util.Clamp(player.breath / Util.Max(1.0, role.breathMax), 0.0, 1.0)
            local o2W = math_floor(104.0 * ratio * 4.0 + 0.5) * 0.25
            self:UiRect(364, 9, o2W, 5, (player.breath < 12.0) and U.DANGER or U.ROLE[1])
        else
            self:UiOutlineBox(342, 4, 132, 15, U.GLASS, U.LINE, 1.0)
            self:UiText(346, 4, 122, 15, M.Tr(lang, _rc.HUD_LVL_KEYS[hud.levelIdx] or "HUD_LVL_0"), U.MID, 5.6, 2)
        end

        -- 居中极简计时胶囊先于动态横幅/告示牌入槽，避免横幅显隐引起计时胶囊位移
        self:UiOutlineBox(214, 4, 52, 15, U.GLASS, U.LINE, 1.0)
        local totalSec = Util.FastFloor(hud.levelTimeSec)
        if self.lastHudTimerSec ~= totalSec then
            self.lastHudTimerSec = totalSec
            local mins = Util.FastFloor(totalSec / 60)
            local secs = totalSec % 60
            self.lastHudTimerStr = string.format("%02d:%02d", mins, secs)
        end
        self:UiText(214, 4, 52, 15, self.lastHudTimerStr, U.MID, 5.8, 1)

        -- 冲刷延迟的世界文字与谜题板（排在顶部 HUD 之后，保持 HUD 槽位 100% 稳定）
        self.deferWorldText = false
        if self.pendingPuzzleMap then
            self:DrawPuzzleBoard(self.pendingPuzzleMap, self.pendingPuzzleSx, self.pendingPuzzleSy, self.pendingPuzzleLang)
            self.pendingPuzzleMap = nil
        end
        local wtCnt = _rc.wtCount
        if wtCnt > 0 then
            local buf = _rc.wtBuf
            for wi = 0, wtCnt - 1 do
                local base = wi * 9
                self:UiText(buf[base + 1], buf[base + 2], buf[base + 3], buf[base + 4],
                            buf[base + 5], buf[base + 6], buf[base + 7], buf[base + 8], buf[base + 9], true)
            end
            _rc.wtCount = 0
        end

        if not hud.isPaused then
            local bTxt, bAccent, bCol = nil, nil, nil
            if player.cooldownWarnTimer > 0.0 then
                local bcd10 = math_floor(player.weaponCooldown * 10.0 + 0.5)
                local bcdKey = (lang or 0) * 1024 + bcd10
                if self.lastBannerCdKey ~= bcdKey then
                    self.lastBannerCdKey = bcdKey
                    self.lastBannerCdStr = string.format(M.Tr(lang, "BANNER_CD"), bcd10 * 0.1)
                end
                bTxt = self.lastBannerCdStr
                bAccent, bCol = U.DANGER, U.INK
            elseif map.delayTriggered and not map.delayCompleted then
                local bdl10 = math_floor(map.delayTimer * 10.0 + 0.5)
                local bdlKey = (lang or 0) * 1024 + bdl10
                if self.lastBannerDelKey ~= bdlKey then
                    self.lastBannerDelKey = bdlKey
                    self.lastBannerDelStr = string.format(M.Tr(lang, "BANNER_DELAY"), bdl10 * 0.1)
                end
                bTxt = self.lastBannerDelStr
                bAccent, bCol = U.WARN, U.INK
            elseif hud.puzzleBannerT > 0.0 and hud.puzzleBannerText and #hud.puzzleBannerText > 0 then
                bTxt = hud.puzzleBannerText
                bAccent, bCol = U.ACCENT, U.INK
            elseif hud.checkpointBannerT > 0.0 then
                bTxt = M.Tr(lang, "BANNER_CP")
                bAccent, bCol = U.OK, U.OK
            elseif hud.showcaseBannerT > 0.0 then
                bTxt = M.Tr(lang, "BANNER_SHOWCASE")
                bAccent, bCol = U.LINE_HI, U.INK
            end
            if bTxt then
                local bx = hud.showTouchPad and 82 or 68
                local bw = hud.showTouchPad and 324 or 344
                self:UiOutlineBox(bx, 22, bw, 16, U.GLASS_DEEP, U.LINE_HI, 1.0)
                self:UiRect(bx, 24, 2.0, 12, bAccent)
                self:UiText(bx + 6, 23, bw - 12, 14, bTxt, bCol, 5.8, 1)
            end

            if hud.nearbySignIdx >= 0 and hud.nearbySignIdx < 10 then
                self:DrawSignpostPopup(hud.nearbySignIdx, hud.showTouchPad, lang)
            end
        end

        if hud.isPaused then return end

        if hud.debugOverlay then
            self:UiBorderOnly(Util.FastFloor(player.x) - camX, Util.FastFloor(player.y) - camY, player.w, player.h, RGB(64, 255, 96), 1.0)
            for i = 1, entities.activeCount do
                local id = entities.denseList[i]
                local ex = Util.FastFloor(entities.posX[id]) - camX
                local ey = Util.FastFloor(entities.posY[id]) - camY
                if ex + entities.w[id] >= self.viewX0 and ex <= self.viewX1 and ey + entities.h[id] >= self.viewY0 and ey <= self.viewY1 then
                    self:UiBorderOnly(ex, ey, entities.w[id], entities.h[id], RGB(255, 64, 64), 1.0)
                end
            end
            if boss and boss.active then
                local tx = Util.FastFloor(boss.predTargetX) - camX
                local ty = Util.FastFloor(boss.predTargetY) - camY
                self:UiBorderOnly(tx - 5, ty - 5, 11, 11, RGB(72, 252, 255), 1.0)
                self:UiRect(tx - 7, ty, 15, 1.0, RGB(72, 252, 255))
                self:UiRect(tx, ty - 7, 1.0, 15, RGB(72, 252, 255))
            end

            self:UiOutlineBox(6, 22, 266, 62, RGBA(10, 12, 22, 218), RGB(72, 232, 142), 1.0)
            local modeTag = M.IsPixelTextMode() and "PIX" or "NAT"
            local dtTag = ((CONFIG.TERRAIN_DETAIL_LEVEL or 1) >= 2) and "U" or "F"
            local touchAct = 0
            for ti = 1, #self.touchVisList do
                local tb = self.touchVisList[ti]
                if tb and tb.vis then touchAct = touchAct + 2 + (tb.usedText or 0) end
            end
            local activeTotal = 1 + 6 + self.wrActiveHigh + self.wtActiveHigh + self.urActiveHigh + self.utActiveHigh + self.signActiveHigh + touchAct + #self.clickSlots + #self.touchSlotList
            local l0 = string.format("FPS:%.0f WR:%d UT:%d ACT:%d [%s/%s]",
                hud.fps or 60, self.worldRectUsed, self.prevUiTextUsed, activeTotal, modeTag, dtTag)
            local l1 = string.format("POS:%d,%d VEL:%d,%d G:%+d GND:%d WTR:%d",
                Util.FastFloor(player.x), Util.FastFloor(player.y),
                Util.FastFloor(player.vx), Util.FastFloor(player.vy),
                player.gravDir, player.onGround and 1 or 0, player.inWater and 1 or 0)
            self:UiText(10, 25, 258, 12, l0, RGB(130, 255, 160), 5.3, 0)
            self:UiText(10, 39, 258, 12, l1, RGB(255, 242, 160), 5.3, 0)
            if boss and boss.active then
                local l2 = string.format("BOSS P%d [HYB12] ROLL:%+.2f INT:%s", boss.arenaPhase, boss.lastRolloutScore, boss:IntentName())
                local l3 = string.format("MOVE:%s ENTROPY:%.2f BITS", boss:MoveName(), boss:ComputeMoveEntropy())
                self:UiText(10, 53, 258, 12, l2, RGB(118, 248, 255), 5.3, 0)
                self:UiText(10, 67, 258, 12, l3, RGB(255, 196, 128), 5.3, 0)
            else
                local l2 = string.format("BST:%d WPN:%d FLD:%d REV:%d PK:%d OVF:%d",
                    player.waterBoosting and 1 or 0, player.hasWeapon and 1 or 0,
                    map.floodActive and 1 or 0, map.currentsReversed and 1 or 0,
                    self.uiTextPeak or 0, self.textOverflowPeak or 0)
                self:UiText(10, 53, 258, 12, l2, RGB(118, 248, 255), 5.3, 0)
                self:UiText(10, 67, 258, 12, "F5:DBG F7:TCH F8:FNT F9:DTL", RGB(148, 236, 255), 5.3, 0)
            end
        end
    end

    -- 手机端独立视觉层半透明离散按键
    local function EnsureTouchBtnTextSlot(self, tb, idx)
        local s = tb.textSlots[idx]
        if s then return s end
        if idx > (CONFIG.POOL_TOUCH_BTN_TEXTS or 120) or not self.root then return nil end
        local created = CreateTextSlot(self.textPrefabId, self.root, true)
        if not created then return nil end
        tb.textSlots[idx] = created
        -- 插入在 anchorClicks 之前，保持在游戏画面之上、点击热区之下
        InsertBeforeAnchor(created.ctrl, self.anchorClicks)
        return created
    end

    local function RenderTouchBtn(self, id, lx, ly, lw, lh, label, fill, bdr, textCol, fs, bind, padPx)
        local tb = self.touchVisBtns[id]
        local geomChanged = true
        if tb then
            local sc = self.scale
            local curMode = CONFIG.TEXT_RENDER_MODE
            local tcol = textCol or RGBA(245, 250, 255, 238)
            local fsz = fs or 7.0
            geomChanged = (not tb.vis) or tb.lastLx ~= lx or tb.lastLy ~= ly
                or tb.lastLw ~= lw or tb.lastLh ~= lh or tb.lastScale ~= sc

            if geomChanged or tb.lastBdr ~= bdr then
                ApplyRectSlot(self, tb.bdrSlot, lx, ly, lw, lh, bdr)
                tb.lastBdr = bdr
            end
            if geomChanged or tb.lastFill ~= fill then
                ApplyRectSlot(self, tb.fillSlot, lx + 1.1, ly + 1.1, lw - 2.2, lh - 2.2, fill)
                tb.lastFill = fill
            end

            if geomChanged or tb.lastLbl ~= label or tb.lastTCol ~= tcol or tb.lastFs ~= fsz or tb.lastMode ~= curMode then
                local used = 0
                if not M.IsPixelTextMode() then
                    local s = EnsureTouchBtnTextSlot(self, tb, 1)
                    if s then
                        used = 1
                        ApplyNativeTextSlot(self, s, lx, ly, lw, lh, tostring(label), tcol, fsz, 1, nil, true)
                    end
                else
                    local lay = GetCompiledTextLayout(tostring(label), lw, lh, fsz, 1, true)
                    for p = 1, #lay, 5 do
                        local idx = used + 1
                        local s = EnsureTouchBtnTextSlot(self, tb, idx)
                        if not s then break end
                        used = idx
                        if s.mode ~= 1 then
                            s.mode = 1
                            s.bg = -1
                            if s.text ~= "" then s.ctrl.text = ""; s.text = "" end
                            if s.outOn ~= false then s.ctrl.enableOutline = false; s.outOn = false end
                        end
                        local rc = (lay[p + 4] == 1) and RGB(14, 16, 26) or tcol
                        ApplyRectSlot(self, s, lx + lay[p], ly + lay[p + 1], lay[p + 2], lay[p + 3], rc)
                    end
                end
                for hi = used + 1, #tb.textSlots do
                    local hs = tb.textSlots[hi]
                    if hs and (hs.vis or hs.active) then
                        hs.vis = false
                        hs.active = false
                        if hs.ctrl and hs.ctrl.alive then
                            hs.ctrl:SetVisible(false)
                            hs.ctrl:SetActive(false)
                        end
                    end
                end
                tb.usedText = used
                tb.lastLbl = label; tb.lastTCol = tcol; tb.lastFs = fsz; tb.lastMode = curMode
            end

            tb.vis = true
            tb.lastLx = lx; tb.lastLy = ly; tb.lastLw = lw; tb.lastLh = lh; tb.lastScale = sc
        end

        self.touchFrameMark[id] = self.touchFrameGen
        if bind then
            local ts = self.touchSlots[id]
            local pad = padPx or 0.0
            if geomChanged or (not ts) or (not ts.vis) or ts.padPx ~= pad
                or ts.onDown ~= bind.onDown or ts.onUp ~= bind.onUp or ts.onSlide ~= bind.onSlide then
                self:PlaceTouchSlot(id, lx, ly, lw, lh, bind, padPx)
            end
        end
    end

    local function DrawTouchBtnHelper(self, touchHeld, touchBindings, id, lx, ly, lw, lh, label, baseFill, activeFill, borderCol, textCol, fs, padPx)
        local pressed = touchHeld[id] == true
        local fill = pressed and activeFill or baseFill
        local bdr  = pressed and RGBA(255, 255, 255, 235) or borderCol
        RenderTouchBtn(self, id, lx, ly, lw, lh, label, fill, bdr, textCol, fs, touchBindings[id], padPx)
    end

    function Renderer:DrawMobileTouchOverlay(screen, player, role, selectedRole, swapCooldown, touchHeld, touchBindings, lang, wonderlandCompleted)
        local isPlaying = (screen == M.SCR.PLAYING)
        local isExited  = (screen == M.SCR.EXITED)
        local doneFlag  = (wonderlandCompleted == true)
        self.allowDirSlide = isPlaying

        local halfWLogic = (self.canvasW * 0.5) / Util.Max(0.1, self.scale)
        local extraSide = Util.Clamp(halfWLogic - LOGIC_W * 0.5, 0.0, 48.0)
        local edgeShift = extraSide * 0.65
        local L0 = -edgeShift
        local R0 = LOGIC_W + edgeShift

        -- 克制暗玻璃半透明触控主题：中性暖曜黑 + 1px 细白线，仅火球键用陶土橙强调
        local U = M.UICOL
        local darkIdle  = RGBA(20, 20, 19, 108)
        local darkMuted = RGBA(20, 20, 19, 76)
        local pressAct  = RGBA(217, 119, 87, 178)
        local softBdr   = RGBA(244, 242, 236, 76)
        local dimBdr    = RGBA(244, 242, 236, 46)
        local inkTxt    = RGBA(244, 242, 236, 228)
        local midTxt    = RGBA(196, 192, 184, 212)
        local exitLbl   = doneFlag and "结算" or "退出"
        local exitIdle  = doneFlag and RGBA(32, 92, 64, 148) or darkIdle
        local exitAct   = doneFlag and RGBA(92, 196, 139, 215) or RGBA(223, 93, 88, 195)
        local exitBdr   = doneFlag and RGBA(92, 196, 139, 175) or softBdr

        if isExited then
            local boxW = doneFlag and 292 or 228
            local boxX = (LOGIC_W - boxW) * 0.5
            self:UiOutlineBox(boxX, 232, boxW, 32, U.GLASS_DEEP, doneFlag and U.OK or U.LINE_HI, 1.0)
            self:UiText(boxX + 4, 233, boxW - 8, 12, M.Tr(lang, doneFlag and "EXITED_HINT_DONE" or "EXITED_HINT"),
                doneFlag and U.OK or U.MID, 5.2, 1)
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "RESUME_MINI", 182, 246, 116, 16, M.Tr(lang, "RESUME_DINO_BTN"),
                RGBA(217, 119, 87, 210), RGBA(236, 144, 112, 238), U.ACCENT, U.ACCENT_TXT, 5.8, 4.0)
            return
        end

        if isPlaying then
            local nat = not M.IsPixelTextMode()
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "PAUSE", L0 + 6,  22, 24, 19, "||", darkIdle, pressAct, softBdr, inkTxt, 7.2, 2.0)
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "EXIT",  L0 + 34, 22, 34, 19, exitLbl, exitIdle, exitAct, exitBdr, doneFlag and U.OK or midTxt, 5.8, 2.0)

            self.dirMidX = L0 + 55.0
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "LEFT",  L0 + 6,   216, 46, 46, "<", darkIdle, pressAct, softBdr, inkTxt, 11.5, 3.0)
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "RIGHT", L0 + 58,  216, 46, 46, ">", darkIdle, pressAct, softBdr, inkTxt, 11.5, 3.0)
            local diveFill = player.inWater and RGBA(52, 132, 168, 116) or darkMuted
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "DOWN",  L0 + 110, 224, 34, 36, nat and "下潜" or "潜", diveFill, pressAct, player.inWater and softBdr or dimBdr, midTxt, nat and 6.8 or 8.2, 2.5)

            local fireLbl, fireFill, fireBdr, fireTxt
            if not player.hasWeapon then
                fireLbl, fireFill, fireBdr, fireTxt = nat and "火球" or "火", darkMuted, dimBdr, RGBA(150, 146, 138, 168)
            elseif player.weaponCooldown > 0.0 then
                local f10 = math_floor(player.weaponCooldown * 10.0 + 0.5)
                if self.lastTouchFireCdKey ~= f10 then
                    self.lastTouchFireCdKey = f10
                    self.lastTouchFireCdStr = string.format("%.1f", f10 * 0.1)
                end
                fireLbl, fireFill, fireBdr, fireTxt = self.lastTouchFireCdStr, RGBA(92, 36, 32, 124), RGBA(223, 93, 88, 160), inkTxt
            else
                fireLbl, fireFill, fireBdr, fireTxt = nat and "火球" or "火", RGBA(217, 119, 87, 132), RGBA(238, 152, 122, 196), RGB(255, 248, 242)
            end
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "SHOOT", R0 - 58, 214, 52, 48, fireLbl, fireFill, RGBA(235, 138, 102, 210), fireBdr, fireTxt, nat and 8.4 or 10.0, 2.5)

            local jumpLbl = player.inWater and (nat and "上浮" or "浮") or (nat and "跳跃" or "跳")
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "JUMP", R0 - 54, 160, 48, 46, jumpLbl, RGBA(28, 28, 26, 116), pressAct, softBdr, inkTxt, nat and 8.0 or 9.6, 2.5)

            local runLocked = (touchHeld["RUN_LOCK"] == true)
            local runFillIdle = runLocked and RGBA(217, 119, 87, 138) or darkIdle
            local runBdrIdle  = runLocked and RGBA(238, 152, 122, 196) or softBdr
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "RUN", R0 - 112, 216, 48, 46, nat and "冲刺" or "冲",
                runFillIdle, pressAct, runBdrIdle, inkTxt, nat and 7.8 or 9.4, 2.5)

            local lockLbl = runLocked and (nat and "锁冲·开" or "锁开") or (nat and "锁冲" or "锁")
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "RUN_LOCK", R0 - 112, 190, 48, 20, lockLbl,
                runLocked and RGBA(217, 119, 87, 122) or darkMuted, pressAct,
                runLocked and RGBA(238, 152, 122, 190) or dimBdr,
                runLocked and inkTxt or midTxt, nat and 5.8 or 6.8, 1.5)

            local canFlip = ((role.abil & Abil.kFlipGrav) ~= 0) and (not player.inWater)
            local flipFill = canFlip and RGBA(92, 68, 136, 112) or darkMuted
            local flipBdr  = canFlip and RGBA(174, 130, 242, 148) or dimBdr
            DrawTouchBtnHelper(self, touchHeld, touchBindings, "FLIP", R0 - 110, 140, 46, 42, nat and "反转" or "反", flipFill, pressAct, flipBdr, canFlip and inkTxt or midTxt, nat and 7.6 or 9.2, 2.5)

            local shortNames = nat and _rc.TOUCH_NAMES_NAT or _rc.TOUCH_NAMES_PIX
            local roleIds = _rc.TOUCH_ROLE_IDS
            local sw10 = (swapCooldown > 0.0) and math_floor(swapCooldown * 10.0 + 0.5) or 0
            if sw10 > 0 and self.lastTouchSwapCdKey ~= sw10 then
                self.lastTouchSwapCdKey = sw10
                if not self.lastTouchSwapStrs then self.lastTouchSwapStrs = {} end
                local v = sw10 * 0.1
                self.lastTouchSwapStrs[0] = string.format("1(%.1f)", v)
                self.lastTouchSwapStrs[1] = string.format("2(%.1f)", v)
                self.lastTouchSwapStrs[2] = string.format("3(%.1f)", v)
            end
            for r = 0, 2 do
                local isCur = (r == selectedRole)
                local rCol = U.ROLE[r] or U.ACCENT
                local fill = isCur and RGBA(38, 37, 33, 185) or darkMuted
                local bdr  = isCur and rCol or dimBdr
                local lbl  = ((not isCur) and sw10 > 0) and self.lastTouchSwapStrs[r] or shortNames[r]
                DrawTouchBtnHelper(self, touchHeld, touchBindings, roleIds[r], R0 - 48, 36 + r * 24, 42, 20, lbl, fill, pressAct, bdr, isCur and inkTxt or midTxt, nat and 5.4 or 6.2, 1.5)
            end
        else
            -- 菜单页克制触控快捷条：暂停页与终章页不叠加冗余返回键防遮挡
            if screen == M.SCR.TITLE or screen == M.SCR.PAUSED or screen == M.SCR.ENDING_STATS or screen == M.SCR.ENDING_CREDITS then
                DrawTouchBtnHelper(self, touchHeld, touchBindings, "EXIT", R0 - 48, 6, 42, 19, exitLbl, exitIdle, exitAct, exitBdr, doneFlag and U.OK or midTxt, 5.8, 3.0)
            elseif screen == M.SCR.ENDING_CG then
                DrawTouchBtnHelper(self, touchHeld, touchBindings, "CONFIRM", R0 - 54, 6, 48, 19, "跳过 >>", darkIdle, pressAct, softBdr, midTxt, 5.8, 3.0)
            else
                DrawTouchBtnHelper(self, touchHeld, touchBindings, "CANCEL", L0 + 6, 6, 44, 19, "< 返回", darkIdle, pressAct, softBdr, midTxt, 5.8, 3.0)
                DrawTouchBtnHelper(self, touchHeld, touchBindings, "EXIT", R0 - 48, 6, 42, 19, exitLbl, exitIdle, exitAct, exitBdr, doneFlag and U.OK or midTxt, 5.8, 3.0)
            end
            if screen == M.SCR.ROLE_SELECT then
                DrawTouchBtnHelper(self, touchHeld, touchBindings, "CONFIRM", R0 - 68, 244, 62, 20, "开始冒险",
                    RGBA(217, 119, 87, 215), RGBA(238, 146, 112, 240), U.ACCENT, U.ACCENT_TXT, 6.2, 3.0)
            elseif screen == M.SCR.ROLE_GUIDE then
                DrawTouchBtnHelper(self, touchHeld, touchBindings, "LEFT",  L0 + 8,  244, 54, 19, "< 翻页", darkIdle, pressAct, softBdr, midTxt, 6.0, 3.0)
                DrawTouchBtnHelper(self, touchHeld, touchBindings, "RIGHT", R0 - 62, 244, 54, 19, "翻页 >", darkIdle, pressAct, softBdr, midTxt, 6.0, 3.0)
            elseif screen == M.SCR.KEY_INFO then
                DrawTouchBtnHelper(self, touchHeld, touchBindings, "CONFIRM", R0 - 64, 244, 58, 19, "确认返回",
                    RGBA(217, 119, 87, 210), RGBA(238, 146, 112, 240), U.ACCENT, U.ACCENT_TXT, 6.0, 3.0)
            end
        end
    end

    M.Renderer = Renderer
end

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

