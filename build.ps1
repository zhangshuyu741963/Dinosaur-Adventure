# One-command build & verify script (auto-detects Visual Studio via vswhere + Windows SDK via registry)
param(
    [switch]$Asan,
    [switch]$BuildOnly,
    [switch]$Clean,
    [switch]$Run
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Push-Location $Root
try {

# 1. Locate Visual Studio with C++ x64 toolset using official vswhere.exe (works on any drive/edition/version!)
$vsRoot = $null
$vswhereCandidates = @(
    (Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"),
    (Join-Path $env:ProgramFiles "Microsoft Visual Studio\Installer\vswhere.exe")
) | Where-Object { $_ -and (Test-Path $_) }

$vswhere = $vswhereCandidates | Select-Object -First 1
if ($vswhere) {
    $vsRoot = & $vswhere -latest -products * `
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
        -property installationPath 2>$null | Select-Object -First 1
    if ($vsRoot) { $vsRoot = $vsRoot.Trim() }
}

# Fallback to common VS installation roots if vswhere is absent or minimal BuildTools layout is used
if (-not $vsRoot -or -not (Test-Path "$vsRoot\VC\Tools\MSVC")) {
    $fallbackRoots = @()
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, "D:\Program Files")) {
        if (-not $base) { continue }
        foreach ($ver in @("2022", "18", "2026", "2019")) {
            foreach ($ed in @("Community", "Professional", "Enterprise", "BuildTools", "Preview")) {
                $fallbackRoots += Join-Path $base "Microsoft Visual Studio\$ver\$ed"
            }
        }
    }
    $vsRoot = $fallbackRoots | Where-Object { Test-Path "$_\VC\Tools\MSVC" } | Select-Object -First 1
}

if (-not $vsRoot -or -not (Test-Path "$vsRoot\VC\Tools\MSVC")) {
    throw "Could not locate Visual Studio C++ (MSVC x64) toolset. Please install Visual Studio 2022+ (or Build Tools) with 'Desktop development with C++' and Windows 10/11 SDK."
}

$msvcVer = (Get-ChildItem "$vsRoot\VC\Tools\MSVC" -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName

# Locate CMake and Ninja (prefer VS bundled tools, fall back to PATH)
$cmake = "$vsRoot\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
if (-not (Test-Path $cmake)) {
    $cmd = Get-Command cmake -ErrorAction SilentlyContinue
    if ($cmd) { $cmake = $cmd.Source } else { throw "Could not locate cmake.exe. Install the 'C++ CMake tools for Windows' component in Visual Studio Installer." }
}

$ninja = "$vsRoot\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe"
if (-not (Test-Path $ninja)) {
    $cmd = Get-Command ninja -ErrorAction SilentlyContinue
    if ($cmd) { $ninja = $cmd.Source } else { throw "Could not locate ninja.exe. Install Ninja or the VS C++ CMake tools component." }
}

# 2. Locate Windows 10/11 SDK via official registry keys (works on any drive!), with path fallback
$sdkRoot = $null
foreach ($regPath in @(
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots",
    "HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots"
)) {
    if (Test-Path $regPath) {
        $val = (Get-ItemProperty -Path $regPath -Name "KitsRoot10" -ErrorAction SilentlyContinue).KitsRoot10
        if ($val) {
            $val = $val.TrimEnd('\')
            if (Test-Path "$val\Include") { $sdkRoot = $val; break }
        }
    }
}
if (-not $sdkRoot) {
    $sdkCandidates = @(
        (Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10"),
        (Join-Path $env:ProgramFiles "Windows Kits\10"),
        "D:\Windows Kits\10"
    ) | Where-Object { $_ -and (Test-Path "$_\Include") }
    $sdkRoot = $sdkCandidates | Select-Object -First 1
}
if (-not $sdkRoot) {
    throw "Could not locate Windows 10/11 SDK. Please install Windows 10/11 SDK via Visual Studio Installer."
}
$sdkVer = (Get-ChildItem "$sdkRoot\Include" -Directory | Where-Object { $_.Name -match '^\d+\.' } | Sort-Object Name -Descending | Select-Object -First 1).Name
if (-not $sdkVer) {
    throw "Found Windows Kits at '$sdkRoot', but no versioned SDK headers under Include\."
}

$env:PATH    = "$msvcVer\bin\Hostx64\x64;$sdkRoot\bin\$sdkVer\x64;$env:PATH"
$env:INCLUDE = "$msvcVer\include;$sdkRoot\Include\$sdkVer\ucrt;$sdkRoot\Include\$sdkVer\um;$sdkRoot\Include\$sdkVer\shared;$sdkRoot\Include\$sdkVer\winrt"
$env:LIB     = "$msvcVer\lib\x64;$sdkRoot\Lib\$sdkVer\ucrt\x64;$sdkRoot\Lib\$sdkVer\um\x64"

$buildDir = if ($Asan) { "$Root\build_asan" } else { "$Root\build" }
$asanFlag = if ($Asan) { "-DDINO_ENABLE_ASAN=ON" } else { "-DDINO_ENABLE_ASAN=OFF" }

if ($Clean -and (Test-Path $buildDir)) {
    Get-ChildItem -Path $buildDir -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}

& $cmake -S $Root -B $buildDir -G Ninja `
    "-DCMAKE_MAKE_PROGRAM=$ninja" `
    "-DCMAKE_BUILD_TYPE=Release" `
    "-DCMAKE_POLICY_DEFAULT_CMP0141=NEW" `
    "-DCMAKE_MSVC_DEBUG_INFORMATION_FORMAT=Embedded" `
    "-DCMAKE_TRY_COMPILE_CONFIGURATION=Release" `
    $asanFlag
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if ($Clean) {
    & $cmake --build $buildDir --clean-first
} else {
    & $cmake --build $buildDir
}
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if ($BuildOnly) { exit 0 }

Write-Host "`n--- Running Unit Tests (FR-01..FR-24 + Zero-Alloc + 512-Entity Perf) ---"
& "$buildDir\unit_tests.exe"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "`n--- Running 3-Role Level Self-Checker (FR-20 + LR-01..LR-18) ---"
& "$buildDir\level_check.exe" "$Root\levels"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "`n--- Running 1000-Match New-vs-Old Boss AI Showdown & Replay Benchmark ---"
& "$buildDir\boss_sim.exe" "$Root\levels\level6_boss.txt"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

if ($Run) {
    Start-Process "$buildDir\dino_mario.exe" -WorkingDirectory $Root
}
} finally {
    Pop-Location
}
