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
