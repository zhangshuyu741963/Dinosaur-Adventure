<#
.SYNOPSIS
    将 genshin_ugc/src/01..08 模块合并打包为千星沙箱可直接映射上传的单文件 Lua 5.3 脚本
    genshin_ugc/dino_adventure_ugc.lua，并执行全量 Lua 5.3 与 mhtakr07vej4 官方 API 规范校验。
#>
param(
    [switch]$VerifyOnly
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$srcDir = Join-Path $root 'src'
$outFile = Join-Path $root 'dino_adventure_ugc.lua'

$modules = @(
    '01_config_api.lua',
    '02_levels_data.lua',
    '03_tilemap_loader.lua',
    '04_entities_physics.lua',
    '05_boss_ai.lua',
    '05a_cjk_font.lua',
    '06_ui_renderer.lua',
    '07_input_audio_net.lua',
    '08_game_main.lua'
)

$sb = New-Object System.Text.StringBuilder
foreach ($m in $modules) {
    $p = Join-Path $srcDir $m
    if (-not (Test-Path $p)) { throw "Missing module: $p" }
    $txt = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
    [void]$sb.Append($txt.TrimEnd())
    [void]$sb.Append("`n`n")
}
$expectedBundle = $sb.ToString()

if (-not $VerifyOnly) {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($outFile, $expectedBundle, $utf8NoBom)
    Write-Host "[BUILD] Bundled -> $outFile" -ForegroundColor Green
} else {
    if (-not (Test-Path $outFile)) {
        throw "VerifyOnly failed: missing bundle $outFile"
    }
    $diskBundle = [System.IO.File]::ReadAllText($outFile, [System.Text.Encoding]::UTF8)
    if ($diskBundle -cne $expectedBundle) {
        throw "VerifyOnly failed: $outFile is out of sync with current src/ modules! Re-run build_ugc.ps1 without -VerifyOnly."
    }
    Write-Host "[CHECK] Bundle matches current src/ modules byte-for-byte." -ForegroundColor Green
}

# ============================================================================
# 精确剥离字符串与注释的词法辅助函数（先剥字符串再剥 -- 注释，避免字符串中 "--.--" 误判）
# ============================================================================
function Strip-LuaStringsAndComments([string]$line) {
    $out = New-Object System.Text.StringBuilder
    $n = $line.Length
    $i = 0
    while ($i -lt $n) {
        $ch = $line[$i]
        if ($ch -eq '"' -or $ch -eq "'") {
            $q = $ch
            [void]$out.Append('""')
            $i++
            while ($i -lt $n) {
                if ($line[$i] -eq '\' -and ($i + 1) -lt $n) { $i += 2; continue }
                if ($line[$i] -eq $q) { $i++; break }
                $i++
            }
            continue
        }
        if ($ch -eq '-' -and ($i + 1) -lt $n -and $line[$i + 1] -eq '-') {
            break
        }
        [void]$out.Append($ch)
        $i++
    }
    return $out.ToString()
}

# ============================================================================
# 全量静态与合规校验（对照 mhtakr07vej4 & mhbgxf0nynww 官方文档 & 原工程资源）
# ============================================================================
$code = [System.IO.File]::ReadAllText($outFile, [System.Text.Encoding]::UTF8)
$lines = $code -split "`n"
$errors = New-Object System.Collections.Generic.List[string]

Write-Host "[CHECK] Lines: $($lines.Count), Bytes: $([System.Text.Encoding]::UTF8.GetByteCount($code))"

# 预处理得到去除了多行字符串、普通字符串与注释的纯净代码行
$cleanLines = New-Object string[] $lines.Count
$inLongStr = $false
for ($i = 0; $i -lt $lines.Count; $i++) {
    $ln = $lines[$i]
    if ($inLongStr) {
        if ($ln -match '\]\]') { $inLongStr = $false }
        $cleanLines[$i] = ''
        continue
    }
    if ($ln -match '\[\[') {
        if (-not ($ln -match '\]\]')) { $inLongStr = $true }
        $cleanLines[$i] = ($ln -replace '\[\[.*$', '""')
        continue
    }
    $cleanLines[$i] = Strip-LuaStringsAndComments $ln
}
$cleanAll = $cleanLines -join "`n"

# 1. 禁用标准库检查（mhtakr07vej4 三、运行环境）
$forbidden = @(
    @{ Name = 'io.*';        Pat = '\bio\.' },
    @{ Name = 'coroutine.*'; Pat = '\bcoroutine\.' },
    @{ Name = 'string.dump'; Pat = '\bstring\.dump\b' },
    @{ Name = 'require()';   Pat = '\brequire\s*[\("]' },
    @{ Name = 'os.execute/remove/rename/exit'; Pat = '\bos\.(execute|remove|rename|exit|getenv|setlocale|tmpname)\b' },
    @{ Name = 'debug.*(non-traceback)'; Pat = '\bdebug\.(?!traceback\b)[A-Za-z_]' }
)
for ($i = 0; $i -lt $cleanLines.Count; $i++) {
    $cl = $cleanLines[$i]
    if ($cl.Length -eq 0) { continue }
    foreach ($f in $forbidden) {
        if ($cl -match $f.Pat) { $errors.Add("Line $($i+1): Forbidden API '$($f.Name)' -> $($lines[$i])") }
    }
}

# 2. C++ 残留语法检查
$cppLeftovers = @(
    @{ Name = '!='; Pat = '!=' },
    @{ Name = '&&'; Pat = '&&' },
    @{ Name = '||'; Pat = '\|\|' },
    @{ Name = '++'; Pat = '\+\+' },
    @{ Name = 'float suffix f'; Pat = '\b\d+\.\d+f\b' }
)
for ($i = 0; $i -lt $cleanLines.Count; $i++) {
    $cl = $cleanLines[$i]
    if ($cl.Length -eq 0) { continue }
    foreach ($c in $cppLeftovers) {
        if ($cl -match $c.Pat) { $errors.Add("Line $($i+1): Possible C++ syntax '$($c.Name)' -> $($lines[$i])") }
    }
}

# 3. 生命周期回调 & script:EnableUpdate(true) 检查
foreach ($cb in @('function OnInit()', 'function OnStart()', 'function OnEnable()', 'function OnDisable()', 'function OnUpdate(dt)', 'function OnLevelUpdate(dt)', 'function OnDestroy()')) {
    if (-not $cleanAll.Contains($cb)) { $errors.Add("Missing lifecycle callback: $cb") }
}
if (-not $cleanAll.Contains('script:EnableUpdate(true)')) {
    $errors.Add("Missing mandatory script:EnableUpdate(true)!")
}

# 4. 校验全部 6 关内嵌地图与原工程 levels/*.txt 逐字一致
$projRoot = Split-Path -Parent $root
$lvlFiles = @('level1.txt','level2.txt','level3.txt','level4.txt','level5.txt','level6_boss.txt')
for ($idx = 0; $idx -lt $lvlFiles.Count; $idx++) {
    $orig = ([System.IO.File]::ReadAllText((Join-Path (Join-Path $projRoot 'levels') $lvlFiles[$idx]), [System.Text.Encoding]::UTF8) -replace "`r`n", "`n").Trim()
    if (-not $code.Contains($orig)) { $errors.Add("Embedded level [$idx] does not match levels/$($lvlFiles[$idx])!") }
}

# 5. 校验官方 game.* / script:* / Enum.* 白名单（严格对照 mhtakr07vej4）
$allowedGameFns = @(
    'InstantiateClientUIControl','DestroyClientUIControl','GetClientUIControl',
    'FindClientUIRoot','GetClientUIRoots','GetUICanvasSize','GetCursorUIPos',
    'GetDevice','SetControllerFocus','GetControllerFocus',
    'GetControllerLeftStickAxis','GetControllerRightStickAxis',
    'Tween','TweenSequence','ServerSignal','GetGlobalCustomVariableValue',
    'PauseLevelTime','IsLevelTimePaused','PlayAudio2D','StopAudio','IsAudioAlive',
    'GetLanguageType','GetStageMode','IsTestPlay','GetText','PrintClientUITree'
)
foreach ($gm in [regex]::Matches($cleanAll, '\bgame\.([A-Za-z_][A-Za-z0-9_]*)')) {
    $fn = $gm.Groups[1].Value
    if ($allowedGameFns -notcontains $fn) { $errors.Add("Unknown game API: game.$fn") }
}

$allowedScriptFns = @(
    'GetParam','Invoke','EnableUpdate',
    'RegisterServerSignalHandler','UnregisterServerSignalHandler',
    'RegisterCustomVariableChangedHandler','UnregisterCustomVariableChangedHandler'
)
foreach ($sm in [regex]::Matches($cleanAll, '\bscript:([A-Za-z_][A-Za-z0-9_]*)')) {
    $fn = $sm.Groups[1].Value
    if ($allowedScriptFns -notcontains $fn) { $errors.Add("Unknown script method: script:$fn") }
}

$allowedEnumTypes = @(
    'EaseType','CustomVariableEntityType','Device','StageMode','LanguageType','ParamType',
    'CursorEventType','ScrollDirection','ScrollLayoutConstraint','ScrollAlignType',
    'ControllerNavigationDir','ControllerNavigationEventType','ControllerNavigationMode',
    'TextHorizontalAlignment','TextVerticalAlignment','ImageType','ImageSource',
    'ImageFillType','ImageFillHorizontalType','ImageFillVerticalType',
    'ImageFillRadial90Type','ImageFillRadialType','ImageMaskSoftEdgeMode',
    'UIAnimationLayer','KeyboardKeyCode','ControllerKeyCode','KeyEventType'
)
foreach ($em in [regex]::Matches($cleanAll, '\bEnum\.([A-Za-z_][A-Za-z0-9_]*)')) {
    $et = $em.Groups[1].Value
    if ($allowedEnumTypes -notcontains $et) { $errors.Add("Unknown Enum type: Enum.$et") }
}

# 6. 校验 Lua 块深度、括号平衡以及顶层/单函数局部变量数量 (< 200)
$depth = 0
$paren = 0; $brace = 0; $bracket = 0
$topLocals = 0
$curFnLocals = 0; $maxFnLocals = 0; $maxFnName = '<top>'
$curFnName = '<top>'

for ($i = 0; $i -lt $cleanLines.Count; $i++) {
    $cl = $cleanLines[$i]
    if ($cl.Length -eq 0) { continue }

    if ($cl -match '^\s*(local\s+)?function\s+([A-Za-z0-9_\.:]+)') {
        $curFnName = $Matches[2]
        $curFnLocals = 0
    }
    if ($cl -match '\blocal\s+(?!function\b)([^=]+)') {
        $namesPart = $Matches[1]
        $varCount = ($namesPart -split ',').Count
        if ($depth -eq 0) { $topLocals += $varCount }
        $curFnLocals += $varCount
        if ($curFnLocals -gt $maxFnLocals) { $maxFnLocals = $curFnLocals; $maxFnName = $curFnName }
    }

    foreach ($ch in $cl.ToCharArray()) {
        if ($ch -eq '(') { $paren++ } elseif ($ch -eq ')') { $paren-- }
        elseif ($ch -eq '{') { $brace++ } elseif ($ch -eq '}') { $brace-- }
        elseif ($ch -eq '[') { $bracket++ } elseif ($ch -eq ']') { $bracket-- }
    }
    $opens = ([regex]::Matches($cl, '\b(function|then|do)\b')).Count
    $elseifs = ([regex]::Matches($cl, '\belseif\b')).Count
    $closes = ([regex]::Matches($cl, '\bend\b')).Count
    $depth += ($opens - $elseifs - $closes)
    if ($depth -lt 0) {
        $errors.Add("Line $($i+1): Block depth dropped below 0! -> $($lines[$i])")
        $depth = 0
    }
}
if ($depth -ne 0)        { $errors.Add("Unbalanced Lua block depth at EOF: $depth") }
if ($paren -ne 0)        { $errors.Add("Unbalanced parentheses (): $paren") }
if ($brace -ne 0)        { $errors.Add("Unbalanced braces {}: $brace") }
if ($bracket -ne 0)      { $errors.Add("Unbalanced brackets []: $bracket") }
if ($topLocals -gt 150)  { $errors.Add("Too many top-level locals: $topLocals (Lua 5.3 limit 200)") }
if ($maxFnLocals -gt 180){ $errors.Add("Function '$maxFnName' has $maxFnLocals locals (near Lua 5.3 limit 200)") }

# 7. 检查独占全屏约束（确认无残留分辨率切换菜单）
if ($code -match 'CycleDisplayMode|ToggleFullscreen|DISP_720P|720P 紧凑窗口|1080P 清晰窗口') {
    $errors.Add("Found leftover non-fullscreen resolution switching code!")
}

# 8. 检查实机修复项、原生自定义可见文本外显链路、实体/粒子池接口一致性与控件池总量上限 (<= 10000)
if ($cleanAll -match '\bents\.(count|dense)\b' -or $cleanAll -match '\bents:Kill\s*\(') {
    $errors.Add("Invalid EntityPool access detected (use activeCount / denseList / Despawn)!")
}
if ($cleanAll -match '\bparticles\.(max|list)\b') {
    $errors.Add("Invalid ParticlePool access detected (ParticlePool is SoA: count / x / y / size / color)!")
}
if ($code -notmatch 'ctrl\.imageColor\s*=\s*current') {
    $errors.Add("Missing real-device DetectIsImage write-back probe!")
}
if ($code -notmatch 'TEXT_RENDER_MODE\s*=\s*"native"') {
    $errors.Add("Expected default TEXT_RENDER_MODE = `"native`" (Creator Lv.2 custom visible text unlocked)!")
}
if ($code -notmatch 'function ApplyNativeTextSlot\(' -or $code -notmatch 'c\.outlineColor\s*=' -or $code -notmatch 'c\.minimumFontSize\s*=') {
    $errors.Add("Missing unified optimized ApplyNativeTextSlot pipeline (outlineColor / minimumFontSize)!")
}
if ($code -notmatch 'local function EnsureCjkCompiled\(') {
    $errors.Add("Missing lazy CJK bitmap compilation guard EnsureCjkCompiled()!")
}
$poolNames = @('POOL_WORLD_RECTS','POOL_WORLD_TEXTS','POOL_UI_RECTS','POOL_UI_TEXTS','POOL_CLICK_AREAS','POOL_SIGN_TEXTS','POOL_TOUCH_BTN_TEXTS')
$pools = @{}
foreach ($pn in $poolNames) {
    if ($code -match "$pn\s*=\s*(\d+)") {
        $pools[$pn] = [int]$Matches[1]
    } else {
        $errors.Add("Missing pool config: $pn")
    }
}
$touchBtnCount = 16
$fixedControls = 1 + 6 + ($touchBtnCount * 2) + $touchBtnCount # backdrop(1) + 6 anchors + 16*2 touch visuals + 16 touch slots
$mainPoolSum = 1 + $pools['POOL_WORLD_RECTS'] + $pools['POOL_WORLD_TEXTS'] + $pools['POOL_UI_RECTS'] + $pools['POOL_UI_TEXTS'] + $pools['POOL_CLICK_AREAS']
$hardCeilingSum = $fixedControls + $pools['POOL_WORLD_RECTS'] + $pools['POOL_WORLD_TEXTS'] + $pools['POOL_UI_RECTS'] + $pools['POOL_UI_TEXTS'] + $pools['POOL_CLICK_AREAS'] + $pools['POOL_SIGN_TEXTS'] + ($touchBtnCount * $pools['POOL_TOUCH_BTN_TEXTS'])
if ($hardCeilingSum -gt 10000) {
    $errors.Add("Absolute worst-case UI control ceiling ($hardCeilingSum = main $mainPoolSum + fixed/sign/touch independent pools) exceeds Miliastra Wonderland limit 10000!")
}

# 解析 PIXEL_RASTER (ASCII 3x5) 与 CJK_RASTER (05a_cjk_font.lua, 每5位十六进制 = 1矩形)
$glyphCost = @{}
foreach ($gm in [regex]::Matches($code, '\["([^"\\]|\\"|\\\\)"\]\s*=\s*"([\.#/]+)"')) {
    $rawCh = $gm.Groups[1].Value
    $ch = if ($rawCh -eq '\"') { '"' } elseif ($rawCh -eq '\\') { '\' } else { $rawCh }
    $rows = $gm.Groups[2].Value -split '/'
    if ($rows.Count -ne 5) { continue }
    # Horizontal-first vertical merge
    $hRects = 0; $prevH = @{}
    for ($y = 0; $y -lt 5; $y++) {
        $curH = @{}; $x = 0
        while ($x -lt 3) {
            if ($rows[$y][$x] -eq '#') {
                $x0 = $x
                while ($x -lt 3 -and $rows[$y][$x] -eq '#') { $x++ }
                $k = "$x0,$($x - $x0)"
                if ($prevH.ContainsKey($k)) { $curH[$k] = $true } else { $hRects++; $curH[$k] = $true }
            } else { $x++ }
        }
        $prevH = $curH
    }
    # Vertical-first horizontal merge
    $vRects = 0; $prevV = @{}
    for ($x = 0; $x -lt 3; $x++) {
        $curV = @{}; $y = 0
        while ($y -lt 5) {
            if ($rows[$y][$x] -eq '#') {
                $y0 = $y
                while ($y -lt 5 -and $rows[$y][$x] -eq '#') { $y++ }
                $k = "$y0,$($y - $y0)"
                if ($prevV.ContainsKey($k)) { $curV[$k] = $true } else { $vRects++; $curV[$k] = $true }
            } else { $y++ }
        }
        $prevV = $curV
    }
    $glyphCost[$ch] = [Math]::Min($hRects, $vRects)
}

$cjkCost = @{}
foreach ($cm in [regex]::Matches($code, '\["([^"\\]+)"\]\s*=\s*"([0-9a-fA-F]{5,})"')) {
    $ch = $cm.Groups[1].Value
    $hex = $cm.Groups[2].Value
    if ($hex.Length % 5 -eq 0) {
        $cjkCost[$ch] = [int]($hex.Length / 5)
    }
}

# 提取当前 01_config_api.lua 的实时中文 TEXTS 表
$textsMap = @{}
if ($code -match '(?s)local TEXTS = \{(.*?)\n\s*\}') {
    foreach ($tm in [regex]::Matches($Matches[1], '([A-Z0-9_]+)\s*=\s*"((?:[^"\\]|\\.)*)"')) {
        $textsMap[$tm.Groups[1].Value] = $tm.Groups[2].Value
    }
}
function Get-Tr([string]$k) {
    if ($textsMap.ContainsKey($k)) { return $textsMap[$k] }
    return $k
}

function Measure-PixelRects([string]$s, [bool]$withShadow = $false) {
    $sum = 0
    foreach ($c in $s.ToCharArray()) {
        $cs = [string]$c
        if ([int][char]$c -lt 128) {
            $up = $cs.ToUpperInvariant()
            if ($glyphCost.ContainsKey($up)) { $sum += $glyphCost[$up] }
        } else {
            if ($cjkCost.ContainsKey($cs)) { $sum += $cjkCost[$cs] }
            elseif ($glyphCost.ContainsKey('?')) { $sum += $glyphCost['?'] }
        }
    }
    if ($withShadow) { $sum = $sum * 2 }
    return $sum
}

$avgGlyph = if ($glyphCost.Count -gt 0) {
    [Math]::Round((($glyphCost.Values | Measure-Object -Average).Average), 2)
} else { 0 }

# 用当前真实中文 TEXTS 测算所有界面在 F8 点阵模式下的主 UI 文字池峰值
$screenSamples = [ordered]@{
    'TITLE' = (Measure-PixelRects (Get-Tr 'GAME_TITLE') $true) +
              (Measure-PixelRects (Get-Tr 'GAME_SUBTITLE')) +
              (Measure-PixelRects ('> ' + (Get-Tr 'MENU_PLAY') + '  ' + (Get-Tr 'MENU_GUIDE') + '  ' + (Get-Tr 'MENU_KEYS') + '  ' + (Get-Tr 'MENU_DETAIL') + ' 【高精】  ' + (Get-Tr 'MENU_EXIT_DONE'))) +
              (Measure-PixelRects ((Get-Tr 'TITLE_HINT_M1') + (Get-Tr 'TITLE_HINT_M2')))
    'ROLE_SELECT' = (Measure-PixelRects (Get-Tr 'ROLE_SEL_DONE_HDR')) +
                    (Measure-PixelRects ((Get-Tr 'ROLE_NAME_0') + (Get-Tr 'ROLE_TAG_0') + (Get-Tr 'ROLE_START_TAG') +
                                         (Get-Tr 'ROLE_NAME_1') + (Get-Tr 'ROLE_TAG_1') +
                                         (Get-Tr 'ROLE_NAME_2') + (Get-Tr 'ROLE_TAG_2'))) +
                    (Measure-PixelRects ('> ' + (Get-Tr 'LVL_NAME_0') + ' 12.3s 全11/11 ' + (Get-Tr 'LVL_NAME_1') + ' 25.4s 全8/8 ' +
                                         (Get-Tr 'LVL_NAME_2') + ' 31.0s 全7/7 ' + (Get-Tr 'LVL_NAME_3') + ' 42.1s 全9/9 ' +
                                         (Get-Tr 'LVL_NAME_4') + ' 55.8s 全6/6 ' + (Get-Tr 'LVL_NAME_5') + ' 68.2s [通]')) +
                    (Measure-PixelRects (Get-Tr 'ROLE_SEL_HINT_M'))
    'GUIDE_P1' = (Measure-PixelRects (Get-Tr 'GUIDE_HDR_P1')) +
                 (Measure-PixelRects ('[1] ' + (Get-Tr 'ROLE_NAME_0') + (Get-Tr 'ROLE_TAG_0') + (Get-Tr 'GUIDE_R0_D1') + (Get-Tr 'GUIDE_R0_D2') + (Get-Tr 'GUIDE_R0_D3') + (Get-Tr 'GUIDE_R0_ST'))) +
                 (Measure-PixelRects ('[2] ' + (Get-Tr 'ROLE_NAME_1') + (Get-Tr 'ROLE_TAG_1') + (Get-Tr 'GUIDE_R1_D1') + (Get-Tr 'GUIDE_R1_D2') + (Get-Tr 'GUIDE_R1_D3') + (Get-Tr 'GUIDE_R1_ST'))) +
                 (Measure-PixelRects ('[3] ' + (Get-Tr 'ROLE_NAME_2') + (Get-Tr 'ROLE_TAG_2') + (Get-Tr 'GUIDE_R2_D1') + (Get-Tr 'GUIDE_R2_D2') + (Get-Tr 'GUIDE_R2_D3') + (Get-Tr 'GUIDE_R2_ST'))) +
                 (Measure-PixelRects (Get-Tr 'GUIDE_FOOTER_M'))
    'GUIDE_P2' = (Measure-PixelRects (Get-Tr 'GUIDE_HDR_P2')) +
                 (Measure-PixelRects ((Get-Tr 'GUIDE_M1_T') + (Get-Tr 'GUIDE_M1_B') + (Get-Tr 'GUIDE_M2_T') + (Get-Tr 'GUIDE_M2_B') + (Get-Tr 'GUIDE_FOOTER_M')))
    'GUIDE_P3' = (Measure-PixelRects (Get-Tr 'GUIDE_HDR_P3')) +
                 (Measure-PixelRects ((Get-Tr 'GUIDE_M3_T') + (Get-Tr 'GUIDE_M3_B') + (Get-Tr 'GUIDE_M4_T') + (Get-Tr 'GUIDE_M4_B') + (Get-Tr 'GUIDE_FOOTER_M')))
    'KEY_INFO' = (Measure-PixelRects (Get-Tr 'KEYS_TITLE')) +
                 (Measure-PixelRects '动作 键盘/鼠标 手柄 手机触控 移动/下潜 A/D/方向键/S 左摇杆/十字键 左下 < > / 下潜 跳跃/上浮 空格 / J A 右下【跳跃/上浮】 冲刺/水下加速 右键/K/右Shift RB / B 按住【冲刺】或点【锁冲】 反转重力 E / L Y / RT 右下【反转】 发射火球 F / X / 左键 X 右下【火球】 切换三只恐龙 1/2/3 或 Q/Tab LT 右侧【1经典/2潜水/3反重】 暂停与重开 P/退格 R重开 菜单返回键 左上【||】/【退出】') +
                 (Measure-PixelRects (Get-Tr 'KEYS_BACK_M'))
    'LEVEL_CLEAR' = (Measure-PixelRects (Get-Tr 'CLEAR_SECRET') $true) +
                    (Measure-PixelRects ((Get-Tr 'CLEAR_WONDERLAND_OK') + (Get-Tr 'LVL_NAME_4') + ' - ' + (Get-Tr 'ROLE_NAME_2'))) +
                    (Measure-PixelRects '用时：45.28秒 本局：11/11 最高：11/11 [全收集]') +
                    (Measure-PixelRects ((Get-Tr 'ROLE_NAME_0') + ' 最佳用时： 48.10 秒' + (Get-Tr 'ROLE_NAME_1') + ' 最佳用时： 52.30 秒' + (Get-Tr 'ROLE_NAME_2') + ' 最佳用时： 45.28 秒')) +
                    (Measure-PixelRects ('> ' + (Get-Tr 'CLEAR_NEXT') + (Get-Tr 'CLEAR_FINISH_EXIT') + (Get-Tr 'CLEAR_REPLAY') + (Get-Tr 'CLEAR_SELECT')))
    'PLAY_PEAK' = (Measure-PixelRects ('[3]' + (Get-Tr 'ROLE_NAME_2') + ' ' + (Get-Tr 'HUD_FIRE_OK') + ' 01:23.4 ' + (Get-Tr 'HUD_LVL_3'))) +
                  (Measure-PixelRects (Get-Tr 'BANNER_AUTO_AG')) +
                  (Measure-PixelRects ((Get-Tr 'CLUE_3SAT_T') + ' X1=1 X2=0 X3=1 ' + (Get-Tr 'CLUE_LOCK') + '[亮] 1: X1 或 X2 [亮] 2: 非X1 或 X3 [灭] 3: 非X2 或 非X3 [亮] 4: X1 且 X3')) +
                  (Measure-PixelRects 'FPS:60 WR:1420/2400 UT:980/4300 [PIX] POS:1240,180 VEL:160,0 G:+1 GND:1 WTR:0 BST:0 WPN:1 FLD:0 REV:0 PK:3749 OVF:0 F5:DBG F7:TCH F8:FNT F9:DTL')
    'ENDING_STATS' = (Measure-PixelRects ('跳过 >>' + (Get-Tr 'END_EYEBROW') + (Get-Tr 'END_TITLE') + (Get-Tr 'END_BOSS_TIME') + '48.45 秒最佳 48.45秒' +
                                          (Get-Tr 'END_STAGE_PROG') + '18 / 18' + (Get-Tr 'END_GEM_TOTAL') + '41 / 41[全收集]' +
                                          (Get-Tr 'END_HERO_USED') + (Get-Tr 'ROLE_NAME_2') + '首领 3/3 角色' +
                                          (Get-Tr 'END_TO_CREDITS') + (Get-Tr 'END_STATS_HINT')))
    'ENDING_CREDITS' = (Measure-PixelRects ('跳过 >>' + (Get-Tr 'CRED_PRODUCER_ROLE') + (Get-Tr 'CRED_PRODUCER_NAME') +
                                            (Get-Tr 'CRED_DEV_ROLE') + (Get-Tr 'CRED_DEV_NAME') +
                                            (Get-Tr 'CRED_SPEC_ROLE') + (Get-Tr 'CRED_SPEC_NAME') + (Get-Tr 'CRED_SPEC_NOTE') +
                                            (Get-Tr 'CRED_PLAYER_ROLE') + (Get-Tr 'CRED_PLAYER_L1') + (Get-Tr 'CRED_PLAYER_L2') +
                                            (Get-Tr 'CRED_FIN') + (Get-Tr 'CRED_ACCEL_HINT') +
                                            (Get-Tr 'CRED_BTN_EXIT') + (Get-Tr 'CRED_BTN_STAGE1') + (Get-Tr 'CRED_BTN_BOSS') + (Get-Tr 'CRED_BTN_SELECT')))
}

$maxUiTextNeed = 0; $maxScrName = ''
foreach ($kv in $screenSamples.GetEnumerator()) {
    $need = [int]$kv.Value
    if ($need -gt $maxUiTextNeed) { $maxUiTextNeed = $need; $maxScrName = $kv.Key }
    if ($pools['POOL_UI_TEXTS'] -and $need -gt $pools['POOL_UI_TEXTS']) {
        $errors.Add("Screen '$($kv.Key)' needs $need pixel text rects > POOL_UI_TEXTS ($($pools['POOL_UI_TEXTS']))!")
    }
}

# 校验独立告示牌文字池 (SIGN_0..9)
$maxSignNeed = 0; $maxSignName = ''
for ($si = 0; $si -le 9; $si++) {
    $sk = "SIGN_$si"
    $sn = Measure-PixelRects ((Get-Tr 'SIGN_TITLE') + (Get-Tr $sk))
    if ($sn -gt $maxSignNeed) { $maxSignNeed = $sn; $maxSignName = $sk }
    if ($pools['POOL_SIGN_TEXTS'] -and $sn -gt $pools['POOL_SIGN_TEXTS']) {
        $errors.Add("Sign '$sk' needs $sn pixel text rects > POOL_SIGN_TEXTS ($($pools['POOL_SIGN_TEXTS']))!")
    }
}

# 校验独立触控按钮文字池（点阵模式实际使用的最长文案）
$touchBtnSamples = [ordered]@{
    'LEFT' = '< 翻页'; 'RIGHT' = '翻页 >'; 'DOWN' = '潜'; 'JUMP' = '浮'; 'RUN' = '冲'; 'RUN_LOCK' = '锁开'
    'FLIP' = '反'; 'SHOOT' = '火'; 'ROLE0' = '>1经'; 'ROLE1' = '>2潜'; 'ROLE2' = '>3反'
    'PAUSE' = '||'; 'EXIT' = '结算'; 'CONFIRM' = '确认返回'; 'CANCEL' = '< 返回'; 'RESUME_MINI' = (Get-Tr 'RESUME_DINO_BTN')
}
$maxTouchBtnNeed = 0; $maxTouchBtnName = ''; $touchBtnPixelSum = 0
foreach ($tkv in $touchBtnSamples.GetEnumerator()) {
    $tn = Measure-PixelRects $tkv.Value
    $touchBtnPixelSum += $tn
    if ($tn -gt $maxTouchBtnNeed) { $maxTouchBtnNeed = $tn; $maxTouchBtnName = $tkv.Key }
    if ($pools['POOL_TOUCH_BTN_TEXTS'] -and $tn -gt $pools['POOL_TOUCH_BTN_TEXTS']) {
        $errors.Add("Touch button '$($tkv.Key)' ('$($tkv.Value)') needs $tn pixel text rects > POOL_TOUCH_BTN_TEXTS ($($pools['POOL_TOUCH_BTN_TEXTS']))!")
    }
}

$measuredPixelPeak = $fixedControls + $pools['POOL_WORLD_RECTS'] + $pools['POOL_WORLD_TEXTS'] + $pools['POOL_UI_RECTS'] + $maxUiTextNeed + $pools['POOL_CLICK_AREAS'] + $maxSignNeed + $touchBtnPixelSum

Write-Host "[CHECK] TopLocals=$topLocals/200, MaxFnLocals=$maxFnLocals/200 ($maxFnName), BlockDepth=$depth, ()=$paren, {}=$brace, []=$bracket"
Write-Host "[CHECK] HardCeiling=$hardCeilingSum/10000 (Main=${mainPoolSum}, WR=$($pools['POOL_WORLD_RECTS']), WT=$($pools['POOL_WORLD_TEXTS']), UR=$($pools['POOL_UI_RECTS']), UT=$($pools['POOL_UI_TEXTS']), CLK=$($pools['POOL_CLICK_AREAS']), Fixed=$fixedControls, Sign=$($pools['POOL_SIGN_TEXTS']), TouchText=16x$($pools['POOL_TOUCH_BTN_TEXTS']))"
Write-Host "[CHECK] PixelFont: ASCII=$($glyphCost.Count) (avg=$avgGlyph), CJK=$($cjkCost.Count); Peak UI=$maxUiTextNeed/$($pools['POOL_UI_TEXTS']) ($maxScrName), Sign=$maxSignNeed/$($pools['POOL_SIGN_TEXTS']) ($maxSignName), TouchBtnMax=$maxTouchBtnNeed/$($pools['POOL_TOUCH_BTN_TEXTS']) ($maxTouchBtnName), MeasuredPeak=$measuredPixelPeak/10000"

if ($errors.Count -gt 0) {
    Write-Host "[FAIL] Found $($errors.Count) issue(s):" -ForegroundColor Red
    foreach ($e in $errors) { Write-Host "  - $e" -ForegroundColor Red }
    exit 1
} else {
    Write-Host "[PASS] All Miliastra Wonderland Lua 5.3 compliance & integrity checks PASSED!" -ForegroundColor Green
}
