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
