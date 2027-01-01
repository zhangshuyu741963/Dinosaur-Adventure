#include "platform/win32_platform.hpp"
#include "core/log.hpp"
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <cwchar>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <GL/gl.h>
#include <mmsystem.h>
#include <xinput.h>
#endif
#if defined(_M_X64) || defined(_M_AMD64) || defined(__SSE2__)
#include <emmintrin.h>
#define DINO_WIN_SSE2 1
#else
#define DINO_WIN_SSE2 0
#endif

#ifndef CREATE_WAITABLE_TIMER_HIGH_RESOLUTION
#define CREATE_WAITABLE_TIMER_HIGH_RESOLUTION 0x00000002
#endif

#ifndef GL_BGRA_EXT
#define GL_BGRA_EXT 0x80E1
#endif
#ifndef GL_CLAMP_TO_EDGE
#define GL_CLAMP_TO_EDGE 0x812F
#endif

namespace dino {

#ifdef _WIN32

namespace {

Win32Platform* g_platformInstance = nullptr;

inline COLORREF ToColorRef(uint32_t rgb32) noexcept {
    return RGB((rgb32 >> 16) & 0xFFu, (rgb32 >> 8) & 0xFFu, rgb32 & 0xFFu);
}

inline int Utf8ToWide(const char* utf8, wchar_t* outW, int outCap) noexcept {
    if (!utf8 || !outW || outCap <= 1) return 0;
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, outW, outCap);
    if (n <= 0) {
        outW[0] = L'\0';
        return 0;
    }
    return n - 1;
}

// Convert UTF-8 path (or legacy ANSI CLI arg) to UTF-16 for Unicode Win32 APIs.
inline int PathToWide(const char* path, wchar_t* outW, int outCap) noexcept {
    if (!path || !outW || outCap <= 1) return 0;
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, outW, outCap);
    if (n <= 0) {
        n = MultiByteToWideChar(CP_ACP, 0, path, -1, outW, outCap);
    }
    if (n <= 0) {
        outW[0] = L'\0';
        return 0;
    }
    return n - 1;
}

inline int WideToUtf8(const wchar_t* wide, char* outUtf8, int outCap) noexcept {
    if (!wide || !outUtf8 || outCap <= 1) return 0;
    int n = WideCharToMultiByte(CP_UTF8, 0, wide, -1, outUtf8, outCap, nullptr, nullptr);
    if (n <= 0) {
        outUtf8[0] = '\0';
        return 0;
    }
    return n - 1;
}

void EnableDpiAwareness() noexcept {
    HMODULE u32 = GetModuleHandleA("user32.dll");
    if (u32) {
        using SetDpiCtxFn = BOOL(WINAPI*)(HANDLE);
        auto fn = reinterpret_cast<SetDpiCtxFn>(GetProcAddress(u32, "SetProcessDpiAwarenessContext"));
        if (fn) {
            // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = (HANDLE)-4
            if (fn(reinterpret_cast<HANDLE>(static_cast<intptr_t>(-4)))) return;
        }
        using SetDpiAwareFn = BOOL(WINAPI*)();
        auto fnLegacy = reinterpret_cast<SetDpiAwareFn>(GetProcAddress(u32, "SetProcessDPIAware"));
        if (fnLegacy) fnLegacy();
    }
}

void AdjustWindowRectForWindowDpi(HWND h, RECT* rc, DWORD style, DWORD exStyle = 0) noexcept {
    HMODULE u32 = GetModuleHandleA("user32.dll");
    if (u32 && h) {
        using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
        using AdjustForDpiFn    = BOOL(WINAPI*)(LPRECT, DWORD, BOOL, DWORD, UINT);
        auto fnGetDpi = reinterpret_cast<GetDpiForWindowFn>(GetProcAddress(u32, "GetDpiForWindow"));
        auto fnAdjDpi = reinterpret_cast<AdjustForDpiFn>(GetProcAddress(u32, "AdjustWindowRectExForDpi"));
        if (fnGetDpi && fnAdjDpi) {
            UINT dpi = fnGetDpi(h);
            if (dpi >= 96u && fnAdjDpi(rc, style, FALSE, exStyle, dpi)) return;
        }
    }
    AdjustWindowRectEx(rc, style, FALSE, exStyle);
}

void DisableWindowIme(HWND h) noexcept {
    if (!h) return;
    HMODULE imm = LoadLibraryW(L"imm32.dll");
    if (!imm) return;
    using ImmAssocFn = void*(WINAPI*)(HWND, void*);
    auto fn = reinterpret_cast<ImmAssocFn>(GetProcAddress(imm, "ImmAssociateContext"));
    if (fn) fn(h, nullptr);
    FreeLibrary(imm);
}

void FillSolidRectGdi(HDC dc, int x, int y, int w, int h, uint32_t col) noexcept {
    if (w <= 0 || h <= 0) return;
    RECT r = {x, y, x + w, y + h};
    SetDCBrushColor(dc, ToColorRef(col));
    FillRect(dc, &r, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
}

void DrawOutlineRectGdi(HDC dc, int x, int y, int w, int h, int thick, uint32_t col) noexcept {
    if (w <= 0 || h <= 0 || thick <= 0) return;
    SetDCBrushColor(dc, ToColorRef(col));
    HBRUSH br = static_cast<HBRUSH>(GetStockObject(DC_BRUSH));
    RECT rTop = {x, y, x + w, y + thick};
    RECT rBot = {x, y + h - thick, x + w, y + h};
    RECT rLft = {x, y, x + thick, y + h};
    RECT rRgt = {x + w - thick, y, x + w, y + h};
    FillRect(dc, &rTop, br);
    FillRect(dc, &rBot, br);
    FillRect(dc, &rLft, br);
    FillRect(dc, &rRgt, br);
}

void BlendHalfRectPixels(uint32_t* bits, int bw, int bh, int x, int y, int w, int h, uint32_t col) noexcept {
    if (!bits || w <= 0 || h <= 0) return;
    int x0 = (x < 0) ? 0 : x;
    int y0 = (y < 0) ? 0 : y;
    int x1 = (x + w > bw) ? bw : (x + w);
    int y1 = (y + h > bh) ? bh : (y + h);
    uint32_t cHalf = (col >> 1) & 0x007F7F7Fu;
    for (int py = y0; py < y1; ++py) {
        uint32_t* row = bits + py * bw;
        for (int px = x0; px < x1; ++px) {
            row[px] = ((row[px] >> 1) & 0x007F7F7Fu) + cHalf;
        }
    }
}

// Transparent sentinel used by GlPresenter's alpha-composited UI texture.
constexpr uint32_t kUiTransparentSentinel = 0x00010203u;

void FillAlphaRectPixels(uint32_t* bits, int bw, int bh, int x, int y, int w, int h, uint32_t argb) noexcept {
    if (!bits || w <= 0 || h <= 0) return;
    int x0 = (x < 0) ? 0 : x;
    int y0 = (y < 0) ? 0 : y;
    int x1 = (x + w > bw) ? bw : (x + w);
    int y1 = (y + h > bh) ? bh : (y + h);
    for (int py = y0; py < y1; ++py) {
        uint32_t* row = bits + py * bw;
        for (int px = x0; px < x1; ++px) row[px] = argb;
    }
}

void DrawOutlineAlphaPixels(uint32_t* bits, int bw, int bh, int x, int y, int w, int h, int thick, uint32_t argb) noexcept {
    FillAlphaRectPixels(bits, bw, bh, x, y, w, thick, argb);
    FillAlphaRectPixels(bits, bw, bh, x, y + h - thick, w, thick, argb);
    FillAlphaRectPixels(bits, bw, bh, x, y, thick, h, argb);
    FillAlphaRectPixels(bits, bw, bh, x + w - thick, y, thick, h, argb);
}

// Fast split-band integer rounded-rect rasterizer: middle rows skip all corner distance checks.
void DrawRoundedBoxPixels(
    uint32_t* bits, int bw, int bh,
    int x, int y, int w, int h,
    int radius, uint32_t fillRgb, uint8_t fillAlpha,
    uint32_t borderRgb, int borderPx, bool transparentAlphaMode
) noexcept {
    if (!bits || w <= 0 || h <= 0) return;
    int maxR = ((w < h) ? w : h) / 2;
    int r = (radius < 0) ? 0 : ((radius > maxR) ? maxR : radius);
    int x0 = (x < 0) ? 0 : x;
    int y0 = (y < 0) ? 0 : y;
    int x1 = (x + w > bw) ? bw : (x + w);
    int y1 = (y + h > bh) ? bh : (y + h);
    if (x0 >= x1 || y0 >= y1) return;

    const int r2 = r * r;
    const int ri = (r > borderPx) ? (r - borderPx) : 0;
    const int ri2 = ri * ri;
    const uint32_t fr = (fillRgb >> 16) & 0xFFu;
    const uint32_t fg = (fillRgb >> 8)  & 0xFFu;
    const uint32_t fb =  fillRgb        & 0xFFu;
    const uint32_t fa = fillAlpha;
    const uint32_t invFa = 255u - fa;
    const uint32_t frA = fr * fa;
    const uint32_t fgA = fg * fa;
    const uint32_t fbA = fb * fa;
    const uint32_t frbA = (frA << 16) | fbA;
    const uint32_t fgA8 = fgA << 8;
    const uint32_t bdrVal  = transparentAlphaMode ? (0xFF000000u | (borderRgb & 0x00FFFFFFu)) : (borderRgb & 0x00FFFFFFu);
    const uint32_t fillVal = transparentAlphaMode ? ((fa << 24) | (fillRgb & 0x00FFFFFFu)) : (fillRgb & 0x00FFFFFFu);
    const bool hasBdr  = (borderRgb != 0u && borderPx > 0);
    const bool hasFill = (fillRgb != 0u && fa > 0u);
    const bool directFill = transparentAlphaMode || (fa >= 255u);

    auto fillConst = [](uint32_t* dst, int n, uint32_t val) noexcept {
        int i = 0;
#if DINO_WIN_SSE2
        if (n >= 4) {
            const __m128i vc = _mm_set1_epi32(static_cast<int>(val));
            for (; i + 8 <= n; i += 8) {
                _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i), vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i + 4), vc);
            }
            if (i + 4 <= n) {
                _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i), vc);
                i += 4;
            }
        }
#endif
        for (; i < n; ++i) dst[i] = val;
    };

#if DINO_WIN_SSE2
    const __m128i vZero   = _mm_setzero_si128();
    const __m128i vInvFa  = _mm_set1_epi16(static_cast<short>(invFa));
    const __m128i vFillA  = _mm_set_epi16(
        0, static_cast<short>(frA), static_cast<short>(fgA), static_cast<short>(fbA),
        0, static_cast<short>(frA), static_cast<short>(fgA), static_cast<short>(fbA));
    const __m128i vRgbMsk = _mm_set1_epi32(0x00FFFFFF);
#endif

    auto fillSpan = [&](uint32_t* row, int sx0, int sx1) noexcept {
        if (!hasFill || sx0 >= sx1) return;
        const int n = sx1 - sx0;
        uint32_t* dst = row + sx0;
        if (directFill) {
            fillConst(dst, n, fillVal);
        } else {
            int i = 0;
#if DINO_WIN_SSE2
            for (; i + 4 <= n; i += 4) {
                __m128i px = _mm_loadu_si128(reinterpret_cast<const __m128i*>(dst + i));
                __m128i lo = _mm_srli_epi16(_mm_add_epi16(_mm_mullo_epi16(_mm_unpacklo_epi8(px, vZero), vInvFa), vFillA), 8);
                __m128i hi = _mm_srli_epi16(_mm_add_epi16(_mm_mullo_epi16(_mm_unpackhi_epi8(px, vZero), vInvFa), vFillA), 8);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i), _mm_and_si128(_mm_packus_epi16(lo, hi), vRgbMsk));
            }
#endif
            for (; i < n; ++i) {
                const uint32_t d  = dst[i];
                const uint32_t rb = (d & 0x00FF00FFu) * invFa + frbA;
                const uint32_t g  = (d & 0x0000FF00u) * invFa + fgA8;
                dst[i] = ((rb >> 8) & 0x00FF00FFu) | ((g >> 8) & 0x0000FF00u);
            }
        }
    };

    const int topCornerEnd = (y + r < y1) ? (y + r) : y1;
    const int botCornerBeg = (y + h - r > y0) ? (y + h - r) : y0;
    const int midY0 = (topCornerEnd > y0) ? topCornerEnd : y0;
    const int midY1 = (botCornerBeg < y1) ? botCornerBeg : y1;

    auto drawCornerRow = [&](int py, int dy) noexcept {
        uint32_t* row = bits + py * bw;
        const bool yEdge = hasBdr && (py < y + borderPx || py >= y + h - borderPx);
        const int leftEnd  = (x + r < x1) ? (x + r) : x1;
        const int rightBeg = (x + w - r > x0) ? (x + w - r) : x0;
        const int midX0 = (leftEnd > x0) ? leftEnd : x0;
        const int midX1 = (rightBeg < x1) ? rightBeg : x1;
        const int dy2 = dy * dy;

        for (int px = x0; px < midX0; ++px) {
            int dx = (x + r) - px - 1;
            int d2 = dx * dx + dy2;
            if (d2 > r2) continue;
            if (yEdge || (hasBdr && (px < x + borderPx || d2 >= ri2))) {
                row[px] = bdrVal;
            } else if (hasFill) {
                if (directFill) row[px] = fillVal;
                else fillSpan(row, px, px + 1);
            }
        }
        if (midX0 < midX1) {
            if (yEdge) {
                for (int px = midX0; px < midX1; ++px) row[px] = bdrVal;
            } else {
                fillSpan(row, midX0, midX1);
            }
        }
        for (int px = midX1; px < x1; ++px) {
            int dx = px - (x + w - r);
            int d2 = dx * dx + dy2;
            if (d2 > r2) continue;
            if (yEdge || (hasBdr && (px >= x + w - borderPx || d2 >= ri2))) {
                row[px] = bdrVal;
            } else if (hasFill) {
                if (directFill) row[px] = fillVal;
                else fillSpan(row, px, px + 1);
            }
        }
    };

    for (int py = y0; py < midY0; ++py) {
        drawCornerRow(py, (y + r) - py - 1);
    }
    const int bdrL1 = hasBdr ? ((x + borderPx < x1) ? (x + borderPx) : x1) : x0;
    const int bdrR0 = hasBdr ? ((x + w - borderPx > x0) ? (x + w - borderPx) : x0) : x1;
    const int inX0  = (bdrL1 > x0) ? bdrL1 : x0;
    const int inX1  = (bdrR0 < x1) ? bdrR0 : x1;
    for (int py = midY0; py < midY1; ++py) {
        uint32_t* row = bits + py * bw;
        const bool yEdge = hasBdr && (py < y + borderPx || py >= y + h - borderPx);
        if (yEdge) {
            for (int px = x0; px < x1; ++px) row[px] = bdrVal;
        } else {
            for (int px = x0; px < inX0; ++px) row[px] = bdrVal;
            fillSpan(row, inX0, inX1);
            for (int px = inX1; px < x1; ++px) row[px] = bdrVal;
        }
    }
    for (int py = midY1; py < y1; ++py) {
        drawCornerRow(py, py - (y + h - r));
    }
}

inline void FillSpan32Win(uint32_t* dst, int n, uint32_t val) noexcept {
    int i = 0;
#if DINO_WIN_SSE2
    if (n >= 4) {
        const __m128i vc = _mm_set1_epi32(static_cast<int>(val));
        for (; i + 8 <= n; i += 8) {
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i), vc);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i + 4), vc);
        }
        if (i + 4 <= n) {
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i), vc);
            i += 4;
        }
    }
#endif
    for (; i < n; ++i) dst[i] = val;
}

inline void MixU64(uint64_t& h, uint64_t v) noexcept {
    h ^= v;
    h *= 0x9E3779B97F4A7C15ull;
    h ^= (h >> 30);
}

inline void MixCstr(uint64_t& h, const char* s) noexcept {
    const uint8_t* p = reinterpret_cast<const uint8_t*>(s);
    uint64_t acc = 0;
    int sh = 0;
    while (*p) {
        acc |= static_cast<uint64_t>(*p++) << sh;
        sh += 8;
        if (sh == 64) {
            MixU64(h, acc);
            acc = 0;
            sh = 0;
        }
    }
    if (sh > 0) MixU64(h, acc | (static_cast<uint64_t>(sh) << 56));
    MixU64(h, 0xFFull);
}

uint64_t HashSingleUiCmd(const UiOverlay& ui, const UiCmd& c) noexcept {
    uint64_t h = 14695981039346656037ull;
    // Hash contiguous zero-padded header prefix (up to text[]) in 8-byte words (~6 mixes vs 48 byte-wise FNV steps).
    static_assert(offsetof(UiCmd, text) % 8 == 0, "UiCmd header must be 8-byte aligned");
    const uint64_t* words = reinterpret_cast<const uint64_t*>(&c);
    constexpr size_t kWordCount = offsetof(UiCmd, text) / sizeof(uint64_t);
    for (size_t i = 0; i < kWordCount; ++i) {
        MixU64(h, words[i]);
    }
    if (c.type == UI_CMD_TEXT) {
        MixCstr(h, c.text);
    } else if (c.type == UI_CMD_AUTOBOX_LINES) {
        const UiAutoLine* lines = ui.GetPanelLines(c);
        if (lines) {
            for (int k = 0; k < c.lineCount; ++k) {
                MixU64(h, (static_cast<uint64_t>(lines[k].color) << 32) | static_cast<uint64_t>(lines[k].dotColor));
                MixU64(h, static_cast<uint64_t>(lines[k].scale));
                MixCstr(h, lines[k].text);
            }
        }
    }
    return h;
}

uint64_t HashUiOverlayAndCmds(
    const UiOverlay& ui, int dstX, int dstY, int dstW, int dstH, int fbW, int fbH,
    uint64_t outCmdHashes[UiOverlay::MAX_CMDS]
) noexcept {
    uint64_t h = 14695981039346656037ull;
    MixU64(h, (static_cast<uint64_t>(static_cast<uint32_t>(dstX)) << 32) | static_cast<uint32_t>(dstY));
    MixU64(h, (static_cast<uint64_t>(static_cast<uint32_t>(dstW)) << 32) | static_cast<uint32_t>(dstH));
    MixU64(h, (static_cast<uint64_t>(static_cast<uint32_t>(fbW))  << 32) | static_cast<uint32_t>(fbH));
    MixU64(h, static_cast<uint64_t>(ui.count));
    for (int i = 0; i < ui.count; ++i) {
        const uint64_t ch = HashSingleUiCmd(ui, ui.cmds[i]);
        outCmdHashes[i] = ch;
        MixU64(h, ch);
    }
    return h;
}

void CreateScaledFonts(HFONT outFonts[6], int dstH, int fbH = LOGIC_H, bool grayscaleAA = false) noexcept {
    // Base pixel heights calibrated for 1080p: 0..3 sans (17, 22, 34, 54 px), 4..5 editorial serif (34, 54 px)
    constexpr float kHeightsAt270[4] = { 4.4f, 5.7f, 8.8f, 13.8f };
    constexpr int kMinPx[4] = { 9, 11, 13, 16 };
    float scaleY = static_cast<float>(dstH) / static_cast<float>((fbH > 0) ? fbH : LOGIC_H);
    for (int i = 0; i < 4; ++i) {
        int pxH = static_cast<int>(kHeightsAt270[i] * scaleY + 0.5f);
        if (pxH < kMinPx[i]) pxH = kMinPx[i];
        outFonts[i] = CreateFontW(
            -pxH, 0, 0, 0,
            (i >= 2) ? FW_SEMIBOLD : FW_MEDIUM,
            FALSE, FALSE, FALSE,
            DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS,
            CLIP_DEFAULT_PRECIS,
            grayscaleAA ? ANTIALIASED_QUALITY : CLEARTYPE_QUALITY,
            DEFAULT_PITCH | FF_SWISS,
            L"Microsoft YaHei UI"
        );
    }
    for (int s = 0; s < 2; ++s) {
        int pxH = static_cast<int>(kHeightsAt270[s + 2] * scaleY + 0.5f);
        if (pxH < 14) pxH = 14;
        outFonts[4 + s] = CreateFontW(
            -pxH, 0, 0, 0,
            FW_SEMIBOLD,
            FALSE, FALSE, FALSE,
            DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS,
            CLIP_DEFAULT_PRECIS,
            grayscaleAA ? ANTIALIASED_QUALITY : CLEARTYPE_QUALITY,
            DEFAULT_PITCH | FF_ROMAN,
            L"SimSun"
        );
    }
}

// Five mathematically disjoint zones (zero overlap -> safe for alpha-blended compositing & partial upload):
//   0..2: Top HUD strip [0, topCutY) split into 3 disjoint X columns [0, xCut1), [xCut1, xCut2), [xCut2, bufW)
//   3:    Upper-mid band [topCutY, midY)
//   4:    Lower half [midY, bufH)
struct UiDirtyBands {
    static constexpr int kCount = 5;
    int x0[kCount] = {};
    int y0[kCount] = {};
    int x1[kCount] = {};
    int y1[kCount] = {};
    int topCutY = 0;
    int midY    = 0;
    int xCut1   = 0;
    int xCut2   = 0;

    void ResetEmpty(int bufW, int bufH) noexcept {
        topCutY = bufH / 12;
        midY    = bufH / 2;
        if (topCutY > midY) topCutY = midY;
        xCut1   = bufW / 3;
        xCut2   = (bufW * 2) / 3;
        for (int b = 0; b < kCount; ++b) {
            x0[b] = bufW; x1[b] = 0;
            y0[b] = bufH; y1[b] = 0;
        }
    }

    void SetFull(int bufW, int bufH) noexcept {
        ResetEmpty(bufW, bufH);
        x0[0] = 0;     x1[0] = xCut1; y0[0] = 0;       y1[0] = topCutY;
        x0[1] = xCut1; x1[1] = xCut2; y0[1] = 0;       y1[1] = topCutY;
        x0[2] = xCut2; x1[2] = bufW;  y0[2] = 0;       y1[2] = topCutY;
        x0[3] = 0;     x1[3] = bufW;  y0[3] = topCutY; y1[3] = midY;
        x0[4] = 0;     x1[4] = bufW;  y0[4] = midY;    y1[4] = bufH;
        Finalize();
    }

    void AddRectClamped(int cx0, int cy0, int cx1, int cy1) noexcept {
        if (cx0 >= cx1 || cy0 >= cy1) return;
        auto accum = [&](int b, int bx0, int by0, int bx1, int by1) noexcept {
            if (bx0 >= bx1 || by0 >= by1) return;
            if (bx0 < x0[b]) x0[b] = bx0;
            if (bx1 > x1[b]) x1[b] = bx1;
            if (by0 < y0[b]) y0[b] = by0;
            if (by1 > y1[b]) y1[b] = by1;
        };
        if (cy0 < topCutY) {
            const int ty1 = (cy1 < topCutY) ? cy1 : topCutY;
            if (cx0 < xCut1) accum(0, cx0, cy0, (cx1 < xCut1) ? cx1 : xCut1, ty1);
            if (cx1 > xCut1 && cx0 < xCut2) accum(1, (cx0 > xCut1) ? cx0 : xCut1, cy0, (cx1 < xCut2) ? cx1 : xCut2, ty1);
            if (cx1 > xCut2) accum(2, (cx0 > xCut2) ? cx0 : xCut2, cy0, cx1, ty1);
        }
        if (cy1 > topCutY && cy0 < midY) {
            accum(3, cx0, (cy0 > topCutY) ? cy0 : topCutY, cx1, (cy1 < midY) ? cy1 : midY);
        }
        if (cy1 > midY) {
            accum(4, cx0, (cy0 > midY) ? cy0 : midY, cx1, cy1);
        }
    }

    void Finalize() noexcept {
        for (int b = 0; b < kCount; ++b) {
            if (x0[b] >= x1[b] || y0[b] >= y1[b]) {
                x0[b] = y0[b] = x1[b] = y1[b] = 0;
            }
        }
    }

    bool HasBand(int b) const noexcept {
        return b >= 0 && b < kCount && x1[b] > x0[b] && y1[b] > y0[b];
    }

    bool HasAny() const noexcept {
        for (int b = 0; b < kCount; ++b) {
            if (HasBand(b)) return true;
        }
        return false;
    }
};

struct UiDirtyRect {
    int x0 = 0, y0 = 0, x1 = 0, y1 = 0;
};

struct UiCmdSpan {
    uint64_t hash = 0;
    int x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    uint8_t type = 0;
};

inline HFONT PickUiFont(HFONT fonts[6], uint8_t scale, uint8_t style) noexcept {
    if (style == UI_STYLE_SERIF) {
        if (scale >= 3 && fonts[5]) return fonts[5];
        if (fonts[4]) return fonts[4];
    }
    uint8_t sc = (scale < 4) ? scale : 1;
    return fonts[sc];
}

// Compute exact GDI text rect & DrawTextW flags for UI_CMD_TEXT (shared by full & incremental paths).
inline bool MeasureUiTextCmd(
    HDC dc, HFONT fonts[6], const UiCmd& c,
    int dstX, int dstY, int dstW, int dstH, float sx, float sy,
    bool transparentAlphaMode,
    wchar_t wbuf[256], int& outWlen, RECT& outRect, UINT& outFlags
) noexcept {
    outWlen = Utf8ToWide(c.text, wbuf, 256);
    if (outWlen <= 0 || c.opacity == 0u) return false;
    SelectObject(dc, PickUiFont(fonts, c.scale, c.style));

    const int tx = dstX + static_cast<int>(c.x * sx + 0.5f);
    const int ty = dstY + static_cast<int>((static_cast<float>(c.y) + static_cast<float>(c.subY8) * (1.0f / 256.0f)) * sy + 0.5f);
    int maxPxW = (c.w > 0) ? static_cast<int>(c.w * sx + 0.5f) : (dstX + dstW - tx - 4);
    if (maxPxW < 24) maxPxW = 24;

    UINT dtFlags = DT_NOPREFIX | DT_WORDBREAK;
    if (c.align == UI_ALIGN_CENTER) dtFlags |= DT_CENTER;
    else if (c.align == UI_ALIGN_RIGHT) dtFlags |= DT_RIGHT;
    else dtFlags |= DT_LEFT;

    RECT r = {tx, ty, tx + maxPxW, dstY + dstH - 2};
    if (c.w <= 0) {
        SIZE sz = {};
        GetTextExtentPoint32W(dc, wbuf, outWlen, &sz);
        if (c.align == UI_ALIGN_CENTER) {
            r.left = tx - sz.cx / 2 - 4;
            r.right = tx + sz.cx / 2 + 4;
        } else if (c.align == UI_ALIGN_RIGHT) {
            r.left = tx - sz.cx - 4;
            r.right = tx + 2;
        } else {
            r.right = (tx + sz.cx + 6 < dstX + dstW) ? (tx + sz.cx + 6) : (dstX + dstW - 2);
        }
        r.bottom = ty + sz.cy + 4;
        dtFlags = (dtFlags & ~DT_WORDBREAK) | DT_SINGLELINE;
    } else if (transparentAlphaMode) {
        RECT calc = {0, 0, maxPxW, 0};
        DrawTextW(dc, wbuf, outWlen, &calc, DT_CALCRECT | DT_WORDBREAK | DT_NOPREFIX);
        r.bottom = ty + calc.bottom + 4;
    }
    outRect = r;
    outFlags = dtFlags;
    return true;
}

// Fast LUT-based floating text alpha recovery (0 runtime integer divisions per glyph pixel, bit-exact).
inline void RecoverFloatingTextAlphaLut(
    uint32_t* dibBits, int bufW,
    int x0, int y0, int x1, int y1,
    uint32_t textCol, uint8_t opacity, bool hasShadow
) noexcept {
    const uint32_t tr = (textCol >> 16) & 0xFFu;
    const uint32_t tg = (textCol >> 8)  & 0xFFu;
    const uint32_t tc =  textCol        & 0xFFu;
    const uint32_t textRgb = textCol & 0x00FFFFFFu;
    const uint32_t op = opacity;
    int chShift = 0;
    uint32_t bias = 3u, den = 1u;
    if (tr >= tg && tr >= tc) {
        chShift = 16; bias = 1u; den = (tr > 1u) ? (tr - 1u) : 1u;
    } else if (tg >= tc) {
        chShift = 8;  bias = 2u; den = (tg > 2u) ? (tg - 2u) : 1u;
    } else {
        chShift = 0;  bias = 3u; den = (tc > 3u) ? (tc - 3u) : 1u;
    }
    uint32_t covLut[256];
    for (uint32_t v = 0u; v < 256u; ++v) {
        const uint32_t num = (v > bias) ? (v - bias) : 0u;
        uint32_t cov = (num * 255u + den / 2u) / den;
        if (cov > 255u) cov = 255u;
        const uint32_t a = (cov * op + 127u) / 255u;
        covLut[v] = (a << 24) | textRgb;
    }
    uint32_t shLut[16];
    if (hasShadow) {
        for (uint32_t mx = 0u; mx < 16u; ++mx) {
            uint32_t cov = (mx > 3u) ? (((mx - 3u) * 220u) / 9u) : 0u;
            if (cov > 220u) cov = 220u;
            const uint32_t a = (cov * op + 127u) / 255u;
            shLut[mx] = (a << 24) | 0x000C0B0Au;
        }
    }
#if DINO_WIN_SSE2
    const __m128i vZero = _mm_setzero_si128();
    const __m128i vAMsk = _mm_set1_epi32(static_cast<int>(0xFF000000u));
    const __m128i vSent = _mm_set1_epi32(static_cast<int>(kUiTransparentSentinel));
#endif
    for (int y = y0; y < y1; ++y) {
        uint32_t* row = dibBits + y * bufW;
        int x = x0;
#if DINO_WIN_SSE2
        for (; x + 4 <= x1; x += 4) {
            const __m128i px = _mm_loadu_si128(reinterpret_cast<const __m128i*>(row + x));
            const __m128i alphaZero = _mm_cmpeq_epi32(_mm_and_si128(px, vAMsk), vZero);
            const __m128i needWork  = _mm_andnot_si128(_mm_cmpeq_epi32(px, vSent), alphaZero);
            if (_mm_movemask_epi8(needWork) == 0) continue;
            for (int k = 0; k < 4; ++k) {
                const uint32_t p = row[x + k];
                if ((p & 0xFF000000u) != 0u || p == kUiTransparentSentinel) continue;
                if (hasShadow) {
                    const uint32_t pr = (p >> 16) & 0xFFu;
                    const uint32_t pg = (p >> 8)  & 0xFFu;
                    const uint32_t pb =  p        & 0xFFu;
                    if (pr <= 15u && pg <= 15u && pb <= 15u) {
                        const uint32_t mx = (pr > pg) ? ((pr > pb) ? pr : pb) : ((pg > pb) ? pg : pb);
                        row[x + k] = shLut[mx];
                        continue;
                    }
                }
                row[x + k] = covLut[(p >> chShift) & 0xFFu];
            }
        }
#endif
        for (; x < x1; ++x) {
            const uint32_t p = row[x];
            if ((p & 0xFF000000u) != 0u || p == kUiTransparentSentinel) continue;
            if (hasShadow) {
                const uint32_t pr = (p >> 16) & 0xFFu;
                const uint32_t pg = (p >> 8)  & 0xFFu;
                const uint32_t pb =  p        & 0xFFu;
                if (pr <= 15u && pg <= 15u && pb <= 15u) {
                    const uint32_t mx = (pr > pg) ? ((pr > pb) ? pr : pb) : ((pg > pb) ? pg : pb);
                    row[x] = shLut[mx];
                    continue;
                }
            }
            row[x] = covLut[(p >> chShift) & 0xFFu];
        }
    }
}

// Renders UiOverlay commands onto a target DC + top-down DIB at native resolution.
void RenderUiOverlayGdi(
    HDC dc,
    uint32_t* dibBits,
    int bufW,
    int bufH,
    int dstX,
    int dstY,
    int dstW,
    int dstH,
    HFONT fonts[6],
    const UiOverlay& ui,
    bool transparentAlphaMode = false,
    int fbW = LOGIC_W,
    int fbH = LOGIC_H,
    UiDirtyBands* outBands = nullptr,
    UiCmdSpan* outCmdSpans = nullptr,
    const uint64_t* precomputedHashes = nullptr
) noexcept {
    if (outBands) {
        outBands->ResetEmpty(bufW, bufH);
        outBands->Finalize();
    }
    if (ui.count <= 0) return;

    const float sx = static_cast<float>(dstW) / static_cast<float>((fbW > 0) ? fbW : LOGIC_W);
    const float sy = static_cast<float>(dstH) / static_cast<float>((fbH > 0) ? fbH : LOGIC_H);
    const int borderPx = (sx >= 4.5f) ? 2 : 1;
    const int shadowOff = (sx >= 3.0f) ? 2 : 1;
    const int roundR = (sx >= 2.5f) ? 6 : 3;

    SetBkMode(dc, TRANSPARENT);
    HGDIOBJ oldFont = SelectObject(dc, fonts[1]);

    auto mapX = [&](int lx) -> int { return dstX + static_cast<int>(lx * sx + 0.5f); };
    auto mapY = [&](int ly, uint8_t subY8 = 0) -> int {
        return dstY + static_cast<int>((static_cast<float>(ly) + static_cast<float>(subY8) * (1.0f / 256.0f)) * sy + 0.5f);
    };
    auto mapW = [&](int lw) -> int { return static_cast<int>(lw * sx + 0.5f); };
    auto mapH = [&](int lh) -> int { return static_cast<int>(lh * sy + 0.5f); };

    wchar_t wbuf[256];
    struct AlphaFillRect {
        int x, y, w, h, r, borderPx;
        uint8_t fillAlpha;
        bool hasBorder;
    };
    struct TextScanRect {
        int x0, y0, x1, y1;
        uint32_t textCol;
        uint8_t opacity;
        bool hasShadow;
        int ownerFillBox; // >= 0 for UI_CMD_AUTOBOX_LINES owning panel (skips lower fillBoxes)
    };
    AlphaFillRect fillBoxes[64];
    int fillBoxCount = 0;
    TextScanRect textBoxes[64];
    int textBoxCount = 0;
    UiDirtyBands bands;
    bands.ResetEmpty(bufW, bufH);
    // In non-transparent mode (GdiPresenter / BMP snapshot), StretchDIBits just queued GDI ops on dc.
    bool gdiDirty = !transparentAlphaMode;
    auto clampDirtyRect = [&](int x0, int y0, int x1, int y1, int& outX0, int& outY0, int& outX1, int& outY1) noexcept -> bool {
        outX0 = (x0 - 2 < 0) ? 0 : (x0 - 2);
        outY0 = (y0 - 2 < 0) ? 0 : (y0 - 2);
        outX1 = (x1 + 2 > bufW) ? bufW : (x1 + 2);
        outY1 = (y1 + 2 > bufH) ? bufH : (y1 + 2);
        return outX0 < outX1 && outY0 < outY1;
    };
    auto markDirtyRect = [&](int x0, int y0, int x1, int y1, int cmdIdx = -1, uint8_t cmdType = 0) noexcept {
        int cx0, cy0, cx1, cy1;
        if (!clampDirtyRect(x0, y0, x1, y1, cx0, cy0, cx1, cy1)) return;
        bands.AddRectClamped(cx0, cy0, cx1, cy1);
        if (outCmdSpans && cmdIdx >= 0 && cmdIdx < UiOverlay::MAX_CMDS) {
            outCmdSpans[cmdIdx].x0 = cx0;
            outCmdSpans[cmdIdx].y0 = cy0;
            outCmdSpans[cmdIdx].x1 = cx1;
            outCmdSpans[cmdIdx].y1 = cy1;
            outCmdSpans[cmdIdx].type = cmdType;
        }
    };
    auto recordTextScan = [&](int x0, int y0, int x1, int y1, uint32_t textCol, uint8_t opacity, bool hasShadow, int ownerFillBox = -1, int cmdIdx = -1) noexcept {
        int cx0, cy0, cx1, cy1;
        if (clampDirtyRect(x0, y0, x1, y1, cx0, cy0, cx1, cy1)) {
            bands.AddRectClamped(cx0, cy0, cx1, cy1);
            if (outCmdSpans && cmdIdx >= 0 && cmdIdx < UiOverlay::MAX_CMDS) {
                outCmdSpans[cmdIdx].x0 = cx0;
                outCmdSpans[cmdIdx].y0 = cy0;
                outCmdSpans[cmdIdx].x1 = cx1;
                outCmdSpans[cmdIdx].y1 = cy1;
                outCmdSpans[cmdIdx].type = UI_CMD_TEXT;
            }
            if (textBoxCount < 64) textBoxes[textBoxCount++] = {cx0, cy0, cx1, cy1, textCol, opacity, hasShadow, ownerFillBox};
        }
    };
    auto recordFillBox = [&](int x, int y, int w, int h, int rRad, int bdrPx, uint8_t fillAlpha, bool hasBorder) noexcept {
        if (fillBoxCount >= 64 || w <= 0 || h <= 0 || (fillAlpha == 0u && !hasBorder)) return;
        int r = rRad;
        if (r < 0) r = 0;
        if (r > w / 2) r = w / 2;
        if (r > h / 2) r = h / 2;
        fillBoxes[fillBoxCount++] = {x, y, w, h, r, bdrPx, fillAlpha, hasBorder};
    };
    auto sampleBoxAlpha = [&](const AlphaFillRect& fb, int px, int py) noexcept -> uint8_t {
        if (px < fb.x || px >= fb.x + fb.w || py < fb.y || py >= fb.y + fb.h) return 0u;
        const int r = fb.r;
        const bool inTop   = (r > 0) && (py < fb.y + r);
        const bool inBot   = (r > 0) && (py >= fb.y + fb.h - r);
        const bool inLeft  = (r > 0) && (px < fb.x + r);
        const bool inRight = (r > 0) && (px >= fb.x + fb.w - r);
        const bool onEdge  = fb.hasBorder && (px < fb.x + fb.borderPx || px >= fb.x + fb.w - fb.borderPx ||
                                              py < fb.y + fb.borderPx || py >= fb.y + fb.h - fb.borderPx);
        if ((inTop || inBot) && (inLeft || inRight)) {
            int dx = inLeft ? ((fb.x + r) - px - 1) : (px - (fb.x + fb.w - r));
            int dy = inTop  ? ((fb.y + r) - py - 1) : (py - (fb.y + fb.h - r));
            int d2 = dx * dx + dy * dy;
            if (d2 > r * r) return 0u;
            int ri = (r > fb.borderPx) ? (r - fb.borderPx) : 0;
            if (onEdge || (fb.hasBorder && d2 >= ri * ri)) return 255u;
            return fb.fillAlpha;
        }
        if (onEdge) return 255u;
        return fb.fillAlpha;
    };

    for (int i = 0; i < ui.count; ++i) {
        const UiCmd& c = ui.cmds[i];
        if (outCmdSpans && i < UiOverlay::MAX_CMDS) {
            outCmdSpans[i].hash = precomputedHashes ? precomputedHashes[i] : HashSingleUiCmd(ui, c);
            outCmdSpans[i].x0 = outCmdSpans[i].y0 = outCmdSpans[i].x1 = outCmdSpans[i].y1 = 0;
            outCmdSpans[i].type = c.type;
        }

        if (c.type == UI_CMD_BOX) {
            int rx = mapX(c.x), ry = mapY(c.y, c.subY8), rw = mapW(c.w), rh = mapH(c.h);
            markDirtyRect(rx, ry, rx + rw, ry + rh, i, UI_CMD_BOX);
            int rRad = 0;
            if (c.style == UI_STYLE_ROUND) rRad = roundR;
            else if (c.style == UI_STYLE_PILL || c.style == UI_STYLE_GLASS) rRad = rh / 2;
            uint8_t fAlpha = c.alphaHalf ? 128u : ((c.style == UI_STYLE_GLASS) ? 214u : 255u);
            if (dibBits && (rRad > 0 || transparentAlphaMode || c.alphaHalf || c.style == UI_STYLE_GLASS)) {
                if (gdiDirty) { GdiFlush(); gdiDirty = false; }
                DrawRoundedBoxPixels(dibBits, bufW, bufH, rx, ry, rw, rh, rRad,
                                     c.fillCol, fAlpha, c.borderCol, borderPx, transparentAlphaMode);
                if (transparentAlphaMode) {
                    recordFillBox(rx, ry, rw, rh, rRad, borderPx,
                                  (c.fillCol != 0u) ? fAlpha : 0u,
                                  (c.borderCol != 0u && borderPx > 0));
                }
            } else {
                if (c.fillCol != 0u) FillSolidRectGdi(dc, rx, ry, rw, rh, c.fillCol);
                if (c.borderCol != 0u) DrawOutlineRectGdi(dc, rx, ry, rw, rh, borderPx, c.borderCol);
                gdiDirty = true;
            }
        } else if (c.type == UI_CMD_TEXT) {
            int wlen = 0;
            RECT r = {};
            UINT dtFlags = 0;
            if (!MeasureUiTextCmd(dc, fonts, c, dstX, dstY, dstW, dstH, sx, sy, transparentAlphaMode, wbuf, wlen, r, dtFlags)) {
                continue;
            }

            uint32_t drawCol = c.textCol;
            if (!transparentAlphaMode && c.opacity < 255u) {
                // Non-transparent GDI fallback: fade toward obsidian BG0 (20,20,19).
                uint32_t op = c.opacity;
                uint32_t inv = 255u - op;
                uint32_t dr = (((drawCol >> 16) & 0xFFu) * op + 20u * inv) / 255u;
                uint32_t dg = (((drawCol >> 8)  & 0xFFu) * op + 20u * inv) / 255u;
                uint32_t db = (( drawCol        & 0xFFu) * op + 19u * inv) / 255u;
                drawCol = (dr << 16) | (dg << 8) | db;
            }

            if (c.shadow) {
                RECT rs = {r.left + shadowOff, r.top + shadowOff, r.right + shadowOff, r.bottom + shadowOff};
                SetTextColor(dc, RGB(12, 11, 10));
                DrawTextW(dc, wbuf, wlen, &rs, dtFlags);
            }
            SetTextColor(dc, ToColorRef(drawCol));
            DrawTextW(dc, wbuf, wlen, &r, dtFlags);
            gdiDirty = true;
            recordTextScan(r.left, r.top, r.right + (c.shadow ? shadowOff : 0), r.bottom + (c.shadow ? shadowOff : 0),
                           c.textCol, c.opacity, c.shadow, -1, i);
        } else if (c.type == UI_CMD_AUTOBOX_LINES) {
            const UiAutoLine* lines = ui.GetPanelLines(c);
            if (c.lineCount == 0 || !lines) continue;
            int padX = static_cast<int>(6.0f * sx + 0.5f);
            int padY = static_cast<int>(4.0f * sy + 0.5f);
            int gapY = static_cast<int>(2.0f * sy + 0.5f);
            int dotSz = static_cast<int>(4.5f * sy + 0.5f);
            if (dotSz < 6) dotSz = 6;

            int maxBoxPxW = (c.w > 0) ? mapW(c.w) : (dstW - 24);
            if (maxBoxPxW > dstW - 16) maxBoxPxW = dstW - 16;
            int maxInnerW = maxBoxPxW - padX * 2;
            if (maxInnerW < 60) maxInnerW = 60;

            // Pass 1: measure lines with DrawTextW wrapping.
            int lineH[6] = {};
            int lineW[6] = {};
            int usedInnerW = 0;
            int totalInnerH = 0;

            for (int k = 0; k < c.lineCount; ++k) {
                const UiAutoLine& ln = lines[k];
                int wlen = Utf8ToWide(ln.text, wbuf, 256);
                uint8_t sc = (ln.scale < 4) ? ln.scale : 1;
                SelectObject(dc, fonts[sc]);
                int dotExtra = (ln.dotColor != 0u) ? (dotSz + padX / 2) : 0;
                int availW = maxInnerW - dotExtra;
                if (availW < 40) availW = 40;

                RECT calc = {0, 0, availW, 0};
                DrawTextW(dc, wbuf, wlen, &calc, DT_CALCRECT | DT_WORDBREAK | DT_NOPREFIX);
                lineW[k] = calc.right + dotExtra;
                lineH[k] = calc.bottom;
                if (lineW[k] > usedInnerW) usedInnerW = lineW[k];
                totalInnerH += lineH[k] + ((k > 0) ? gapY : 0);
            }

            int boxW = usedInnerW + padX * 2;
            int boxH = totalInnerH + padY * 2;
            if (boxW > dstW - 8) boxW = dstW - 8;
            if (boxH > dstH - 8) boxH = (dstH - 8 > 16) ? (dstH - 8) : 16;

            int bx = mapX(c.x);
            int by = mapY(c.y);
            if (c.anchorCenterX) bx -= boxW / 2;
            if (c.anchorBottom)  by -= boxH;

            // Clamp inside viewport while respecting optional top safe margin (e.g. HUD capsules).
            int minX = dstX + 4;
            int maxX = dstX + dstW - boxW - 4;
            int minY = dstY + 4;
            if (c.minY > 0) {
                int safeY = mapY(c.minY);
                if (safeY > minY) minY = safeY;
            }
            int maxY = dstY + dstH - boxH - 4;
            if (bx > maxX) bx = maxX;
            if (bx < minX) bx = minX;
            if (by > maxY) by = maxY;
            if (by < minY) by = minY;
            markDirtyRect(bx, by, bx + boxW, by + boxH, i, UI_CMD_AUTOBOX_LINES);

            int panelR = (c.style == UI_STYLE_ROUND) ? roundR : 0;
            int ownerIdx = -1;
            if (dibBits) {
                if (gdiDirty) { GdiFlush(); gdiDirty = false; }
                DrawRoundedBoxPixels(dibBits, bufW, bufH, bx, by, boxW, boxH, panelR,
                                     c.fillCol, 240u, c.borderCol, borderPx, transparentAlphaMode);
                if (transparentAlphaMode) {
                    int prevCount = fillBoxCount;
                    recordFillBox(bx, by, boxW, boxH, panelR, borderPx, 240u,
                                  (c.borderCol != 0u && borderPx > 0));
                    if (fillBoxCount > prevCount) ownerIdx = fillBoxCount - 1;
                }
            } else {
                FillSolidRectGdi(dc, bx, by, boxW, boxH, c.fillCol);
                if (c.borderCol != 0u) DrawOutlineRectGdi(dc, bx, by, boxW, boxH, borderPx, c.borderCol);
                gdiDirty = true;
            }
            // Tighten alpha scan to the text interior rect inside the auto-panel (skips empty outer padding/border).
            const int maxContentY = by + boxH - padY;
            const int scanX0 = (bx + padX - 1 > bx) ? (bx + padX - 1) : bx;
            const int scanY0 = (by + padY - 1 > by) ? (by + padY - 1) : by;
            const int scanX1 = (bx + boxW - padX + 2 < bx + boxW) ? (bx + boxW - padX + 2) : (bx + boxW);
            const int scanY1 = (maxContentY + 2 < by + boxH) ? (maxContentY + 2) : (by + boxH);
            recordTextScan(scanX0, scanY0, scanX1, scanY1, lines[0].color, 255u, true, ownerIdx);

            // Pass 2: render lines strictly clipped inside panel bounds so nothing leaks outside dirtyY0..dirtyY1.
            int curY = by + padY;
            for (int k = 0; k < c.lineCount; ++k) {
                if (curY >= maxContentY) break;
                const UiAutoLine& ln = lines[k];
                int wlen = Utf8ToWide(ln.text, wbuf, 256);
                uint8_t sc = (ln.scale < 4) ? ln.scale : 1;
                SelectObject(dc, fonts[sc]);

                int lx = bx + padX;
                if (ln.dotColor != 0u) {
                    int dy = curY + (lineH[k] - dotSz) / 2;
                    if (dy >= by && dy + dotSz <= by + boxH) {
                        if (transparentAlphaMode && dibBits) {
                            if (gdiDirty) { GdiFlush(); gdiDirty = false; }
                            FillAlphaRectPixels(dibBits, bufW, bufH, lx, dy, dotSz, dotSz, 0xFF000000u | (ln.dotColor & 0x00FFFFFFu));
                        } else {
                            FillSolidRectGdi(dc, lx, dy, dotSz, dotSz, ln.dotColor);
                            gdiDirty = true;
                        }
                    }
                    lx += dotSz + padX / 2;
                }
                int lineBot = curY + lineH[k] + 2;
                if (lineBot > maxContentY) lineBot = maxContentY;
                RECT tr = {lx, curY, bx + boxW - padX, lineBot};
                UINT flags = DT_NOPREFIX | DT_WORDBREAK | ((c.lineCount == 1 && c.anchorCenterX) ? DT_CENTER : DT_LEFT);

                RECT trs = {tr.left + 1, tr.top + 1, tr.right + 1, (tr.bottom + 1 <= by + boxH) ? (tr.bottom + 1) : (by + boxH)};
                SetTextColor(dc, RGB(8, 10, 18));
                DrawTextW(dc, wbuf, wlen, &trs, flags);

                SetTextColor(dc, ToColorRef(ln.color));
                DrawTextW(dc, wbuf, wlen, &tr, flags);
                gdiDirty = true;
                curY += lineH[k] + gapY;
            }
        }
    }

    SelectObject(dc, oldFont);

    bands.Finalize();
    if (outBands) *outBands = bands;

    if (transparentAlphaMode && dibBits && bands.HasAny()) {
        if (gdiDirty) GdiFlush();
        // Fast LUT-based per-pixel alpha recovery (0 runtime integer divisions per glyph pixel, bit-exact):
        //  - Fast-path topmost panel interior directly to fillAlpha without SDF evaluation.
        //  - Fast-path floating text (fillBoxCount == 0) via dedicated LUT scan.
        for (int t = 0; t < textBoxCount; ++t) {
            const TextScanRect& tb = textBoxes[t];
            if (fillBoxCount == 0) {
                RecoverFloatingTextAlphaLut(dibBits, bufW, tb.x0, tb.y0, tb.x1, tb.y1, tb.textCol, tb.opacity, tb.hasShadow);
                continue;
            }
            const bool fastTopPanel = (tb.ownerFillBox >= 0 && tb.ownerFillBox == fillBoxCount - 1);
            const AlphaFillRect* topFb = fastTopPanel ? &fillBoxes[tb.ownerFillBox] : nullptr;
            const int inX0 = topFb ? (topFb->x + ((topFb->r > topFb->borderPx) ? topFb->r : topFb->borderPx)) : 0;
            const int inX1 = topFb ? (topFb->x + topFb->w - ((topFb->r > topFb->borderPx) ? topFb->r : topFb->borderPx)) : 0;
            const int inY0 = topFb ? (topFb->y + ((topFb->r > topFb->borderPx) ? topFb->r : topFb->borderPx)) : 0;
            const int inY1 = topFb ? (topFb->y + topFb->h - ((topFb->r > topFb->borderPx) ? topFb->r : topFb->borderPx)) : 0;
            const uint32_t topA32 = topFb ? (static_cast<uint32_t>(topFb->fillAlpha) << 24) : 0u;

            // Entire text scan strictly inside topmost panel flat interior: skip covLut[256] (saves 256 divides!) and SSE2-stamp topA32.
            if (fastTopPanel && tb.x0 >= inX0 && tb.x1 <= inX1 && tb.y0 >= inY0 && tb.y1 <= inY1) {
#if DINO_WIN_SSE2
                const __m128i vZero = _mm_setzero_si128();
                const __m128i vAMsk = _mm_set1_epi32(static_cast<int>(0xFF000000u));
                const __m128i vSent = _mm_set1_epi32(static_cast<int>(kUiTransparentSentinel));
                const __m128i vTopA = _mm_set1_epi32(static_cast<int>(topA32));
#endif
                for (int y = tb.y0; y < tb.y1; ++y) {
                    uint32_t* row = dibBits + y * bufW;
                    int x = tb.x0;
#if DINO_WIN_SSE2
                    for (; x + 4 <= tb.x1; x += 4) {
                        const __m128i px = _mm_loadu_si128(reinterpret_cast<const __m128i*>(row + x));
                        const __m128i needWork = _mm_andnot_si128(_mm_cmpeq_epi32(px, vSent), _mm_cmpeq_epi32(_mm_and_si128(px, vAMsk), vZero));
                        if (_mm_movemask_epi8(needWork) == 0) continue;
                        const __m128i stamped = _mm_or_si128(px, vTopA);
                        const __m128i out = _mm_or_si128(_mm_and_si128(needWork, stamped), _mm_andnot_si128(needWork, px));
                        _mm_storeu_si128(reinterpret_cast<__m128i*>(row + x), out);
                    }
#endif
                    for (; x < tb.x1; ++x) {
                        const uint32_t p = row[x];
                        if ((p & 0xFF000000u) == 0u && p != kUiTransparentSentinel) {
                            row[x] = topA32 | (p & 0x00FFFFFFu);
                        }
                    }
                }
                continue;
            }

            const uint32_t tr = (tb.textCol >> 16) & 0xFFu;
            const uint32_t tg = (tb.textCol >> 8)  & 0xFFu;
            const uint32_t tc =  tb.textCol        & 0xFFu;
            const uint32_t textRgb = tb.textCol & 0x00FFFFFFu;
            const uint32_t op = tb.opacity;
            int chShift = 0;
            uint32_t bias = 3u, den = 1u;
            if (tr >= tg && tr >= tc) {
                chShift = 16; bias = 1u; den = (tr > 1u) ? (tr - 1u) : 1u;
            } else if (tg >= tc) {
                chShift = 8;  bias = 2u; den = (tg > 2u) ? (tg - 2u) : 1u;
            } else {
                chShift = 0;  bias = 3u; den = (tc > 3u) ? (tc - 3u) : 1u;
            }
            uint32_t covLut[256];
            for (uint32_t v = 0u; v < 256u; ++v) {
                const uint32_t num = (v > bias) ? (v - bias) : 0u;
                uint32_t cov = (num * 255u + den / 2u) / den;
                if (cov > 255u) cov = 255u;
                const uint32_t a = (cov * op + 127u) / 255u;
                covLut[v] = (a << 24) | textRgb;
            }
            uint32_t shLut[16];
            if (tb.hasShadow) {
                for (uint32_t mx = 0u; mx < 16u; ++mx) {
                    uint32_t cov = (mx > 3u) ? (((mx - 3u) * 220u) / 9u) : 0u;
                    if (cov > 220u) cov = 220u;
                    const uint32_t a = (cov * op + 127u) / 255u;
                    shLut[mx] = (a << 24) | 0x000C0B0Au;
                }
            }
            const int minBox = (tb.ownerFillBox >= 0) ? tb.ownerFillBox : 0;
            for (int y = tb.y0; y < tb.y1; ++y) {
                uint32_t* row = dibBits + y * bufW;
                const bool yFlat = fastTopPanel && (y >= inY0 && y < inY1);
                for (int x = tb.x0; x < tb.x1; ++x) {
                    const uint32_t p = row[x];
                    if ((p & 0xFF000000u) != 0u || p == kUiTransparentSentinel) continue;
                    if (yFlat && x >= inX0 && x < inX1) {
                        row[x] = topA32 | (p & 0x00FFFFFFu);
                        continue;
                    }
                    uint8_t bgA = 0u;
                    for (int b = fillBoxCount - 1; b >= minBox; --b) {
                        uint8_t a = sampleBoxAlpha(fillBoxes[b], x, y);
                        if (a > 0u) { bgA = a; break; }
                    }
                    if (bgA > 0u) {
                        row[x] = (static_cast<uint32_t>(bgA) << 24) | (p & 0x00FFFFFFu);
                        continue;
                    }
                    if (tb.hasShadow) {
                        const uint32_t pr = (p >> 16) & 0xFFu;
                        const uint32_t pg = (p >> 8)  & 0xFFu;
                        const uint32_t pb =  p        & 0xFFu;
                        if (pr <= 15u && pg <= 15u && pb <= 15u) {
                            const uint32_t mx = (pr > pg) ? ((pr > pb) ? pr : pb) : ((pg > pb) ? pg : pb);
                            row[x] = shLut[mx];
                            continue;
                        }
                    }
                    row[x] = covLut[(p >> chShift) & 0xFFu];
                }
            }
        }
    }
}

// Shared incremental + 5-zone cached transparent UI surface manager (used by both GlPresenter and GdiPresenter).
struct CachedUiSurfaceState {
    uint64_t     lastHash     = 0;
    UiDirtyBands prevBands{};
    UiCmdSpan    prevCmds[UiOverlay::MAX_CMDS]{};
    int          prevCmdCount = 0;
    int          prevDstX     = 0;
    int          prevDstY     = 0;
    int          prevDstW     = 0;
    int          prevDstH     = 0;
    int          prevFbW      = 0;
    int          prevFbH      = 0;
    bool         valid        = false;

    void Invalidate() noexcept {
        valid = false;
        prevCmdCount = 0;
        prevBands = UiDirtyBands{};
    }

    static inline bool RectsOverlap(int ax0, int ay0, int ax1, int ay1, int bx0, int by0, int bx1, int by1) noexcept {
        return ax0 < ax1 && ay0 < ay1 && bx0 < bx1 && by0 < by1 &&
               ax0 < bx1 && bx0 < ax1 && ay0 < by1 && by0 < ay1;
    }

    // Updates uiBits when UiOverlay changes; returns true if uiBits was modified and populates up to 8 upload rects.
    bool Update(
        HDC uiDC, uint32_t* uiBits, int uiW, int uiH,
        int uDstX, int uDstY, int uDstW, int uDstH, int fbW, int fbH,
        HFONT fonts[6], const UiOverlay& ui,
        UiDirtyRect outUploads[8], int& outUploadCount
    ) noexcept {
        outUploadCount = 0;
        uint64_t cmdHashes[UiOverlay::MAX_CMDS];
        const uint64_t hUi = HashUiOverlayAndCmds(ui, uDstX, uDstY, uDstW, uDstH, fbW, fbH, cmdHashes);
        if (valid && hUi == lastHash) return false;

        // Try per-command incremental fast-path (eliminates full-band rebuild & upload for 10 Hz HUD timer / counters).
        if (valid && ui.count > 0 && ui.count == prevCmdCount &&
            uDstX == prevDstX && uDstY == prevDstY && uDstW == prevDstW && uDstH == prevDstH &&
            fbW == prevFbW && fbH == prevFbH) {
            int chIdx[8];
            uint64_t chHash[8];
            int chCnt = 0;
            bool canInc = true;
            for (int i = 0; i < ui.count; ++i) {
                const uint64_t ch = cmdHashes[i];
                if (ch != prevCmds[i].hash) {
                    if (chCnt >= 8 || ui.cmds[i].type != UI_CMD_TEXT || prevCmds[i].type != UI_CMD_TEXT) {
                        canInc = false;
                        break;
                    }
                    chIdx[chCnt] = i;
                    chHash[chCnt] = ch;
                    ++chCnt;
                }
            }
            if (canInc && chCnt > 0) {
                const float sx = static_cast<float>(uDstW) / static_cast<float>((fbW > 0) ? fbW : LOGIC_W);
                const float sy = static_cast<float>(uDstH) / static_cast<float>((fbH > 0) ? fbH : LOGIC_H);
                const int shadowOff = (sx >= 3.0f) ? 2 : 1;
                wchar_t wbufs[8][256];
                int wlens[8] = {};
                RECT drawRects[8] = {};
                UINT dtFlags[8] = {};
                int newX0[8] = {}, newY0[8] = {}, newX1[8] = {}, newY1[8] = {};
                bool hasDraw[8] = {};

                SetBkMode(uiDC, TRANSPARENT);
                HGDIOBJ oldFont = SelectObject(uiDC, fonts[1]);
                for (int k = 0; k < chCnt; ++k) {
                    const UiCmd& c = ui.cmds[chIdx[k]];
                    hasDraw[k] = MeasureUiTextCmd(uiDC, fonts, c, uDstX, uDstY, uDstW, uDstH, sx, sy, true,
                                                  wbufs[k], wlens[k], drawRects[k], dtFlags[k]);
                    if (hasDraw[k]) {
                        const int padR = c.shadow ? shadowOff : 0;
                        int cx0 = drawRects[k].left - 2;
                        int cy0 = drawRects[k].top - 2;
                        int cx1 = drawRects[k].right + padR + 2;
                        int cy1 = drawRects[k].bottom + padR + 2;
                        if (cx0 < 0) cx0 = 0;
                        if (cy0 < 0) cy0 = 0;
                        if (cx1 > uiW) cx1 = uiW;
                        if (cy1 > uiH) cy1 = uiH;
                        if (cx0 < cx1 && cy0 < cy1) {
                            newX0[k] = cx0; newY0[k] = cy0; newX1[k] = cx1; newY1[k] = cy1;
                        } else {
                            hasDraw[k] = false;
                        }
                    }
                }

                // Verify strict non-overlap against all other commands (old and new bounds).
                for (int k = 0; k < chCnt && canInc; ++k) {
                    const int ci = chIdx[k];
                    const UiCmdSpan& oldS = prevCmds[ci];
                    for (int j = 0; j < ui.count; ++j) {
                        if (j == ci) continue;
                        const UiCmdSpan& oth = prevCmds[j];
                        if (RectsOverlap(oldS.x0, oldS.y0, oldS.x1, oldS.y1, oth.x0, oth.y0, oth.x1, oth.y1) ||
                            RectsOverlap(newX0[k], newY0[k], newX1[k], newY1[k], oth.x0, oth.y0, oth.x1, oth.y1)) {
                            canInc = false;
                            break;
                        }
                    }
                    for (int m = k + 1; m < chCnt && canInc; ++m) {
                        if (RectsOverlap(newX0[k], newY0[k], newX1[k], newY1[k], newX0[m], newY0[m], newX1[m], newY1[m])) {
                            canInc = false;
                            break;
                        }
                    }
                }

                if (canInc) {
                    // 1) Clear only old rects of changed text commands.
                    for (int k = 0; k < chCnt; ++k) {
                        const UiCmdSpan& oldS = prevCmds[chIdx[k]];
                        const int span = oldS.x1 - oldS.x0;
                        if (span <= 0) continue;
                        for (int y = oldS.y0; y < oldS.y1; ++y) {
                            FillSpan32Win(uiBits + y * uiW + oldS.x0, span, kUiTransparentSentinel);
                        }
                    }
                    // 2) Draw only changed text commands.
                    bool drewAny = false;
                    for (int k = 0; k < chCnt; ++k) {
                        if (!hasDraw[k]) continue;
                        const UiCmd& c = ui.cmds[chIdx[k]];
                        SelectObject(uiDC, PickUiFont(fonts, c.scale, c.style));
                        if (c.shadow) {
                            RECT rs = {drawRects[k].left + shadowOff, drawRects[k].top + shadowOff,
                                       drawRects[k].right + shadowOff, drawRects[k].bottom + shadowOff};
                            SetTextColor(uiDC, RGB(12, 11, 10));
                            DrawTextW(uiDC, wbufs[k], wlens[k], &rs, dtFlags[k]);
                        }
                        SetTextColor(uiDC, ToColorRef(c.textCol));
                        DrawTextW(uiDC, wbufs[k], wlens[k], &drawRects[k], dtFlags[k]);
                        drewAny = true;
                    }
                    SelectObject(uiDC, oldFont);
                    if (drewAny) GdiFlush();

                    // 3) LUT alpha recovery + upload rect unions + span update.
                    for (int k = 0; k < chCnt; ++k) {
                        const int ci = chIdx[k];
                        const UiCmd& c = ui.cmds[ci];
                        if (hasDraw[k]) {
                            RecoverFloatingTextAlphaLut(uiBits, uiW, newX0[k], newY0[k], newX1[k], newY1[k],
                                                        c.textCol, c.opacity, c.shadow);
                        }
                        const UiCmdSpan oldS = prevCmds[ci];
                        const bool hasOld = (oldS.x1 > oldS.x0 && oldS.y1 > oldS.y0);
                        const bool hasNew = (newX1[k] > newX0[k] && newY1[k] > newY0[k]);
                        if (hasOld || hasNew) {
                            UiDirtyRect u;
                            if (hasOld && hasNew) {
                                u.x0 = (oldS.x0 < newX0[k]) ? oldS.x0 : newX0[k];
                                u.y0 = (oldS.y0 < newY0[k]) ? oldS.y0 : newY0[k];
                                u.x1 = (oldS.x1 > newX1[k]) ? oldS.x1 : newX1[k];
                                u.y1 = (oldS.y1 > newY1[k]) ? oldS.y1 : newY1[k];
                            } else if (hasOld) {
                                u = {oldS.x0, oldS.y0, oldS.x1, oldS.y1};
                            } else {
                                u = {newX0[k], newY0[k], newX1[k], newY1[k]};
                            }
                            outUploads[outUploadCount++] = u;
                        }
                        prevCmds[ci].hash = chHash[k];
                        prevCmds[ci].x0 = newX0[k]; prevCmds[ci].y0 = newY0[k];
                        prevCmds[ci].x1 = newX1[k]; prevCmds[ci].y1 = newY1[k];
                    }
                    // 4) Recompute 5-zone bands strictly from updated command spans.
                    prevBands.ResetEmpty(uiW, uiH);
                    for (int i = 0; i < ui.count; ++i) {
                        prevBands.AddRectClamped(prevCmds[i].x0, prevCmds[i].y0, prevCmds[i].x1, prevCmds[i].y1);
                    }
                    prevBands.Finalize();
                    lastHash = hUi;
                    return true;
                }
                SelectObject(uiDC, oldFont);
            }
        }

        // Full 5-zone rebuild path.
        UiDirtyBands clearBands = prevBands;
        if (!valid) clearBands.SetFull(uiW, uiH);
        for (int b = 0; b < UiDirtyBands::kCount; ++b) {
            if (!clearBands.HasBand(b)) continue;
            const int span = clearBands.x1[b] - clearBands.x0[b];
            for (int y = clearBands.y0[b]; y < clearBands.y1[b]; ++y) {
                FillSpan32Win(uiBits + y * uiW + clearBands.x0[b], span, kUiTransparentSentinel);
            }
        }
        UiDirtyBands newBands;
        RenderUiOverlayGdi(uiDC, uiBits, uiW, uiH, uDstX, uDstY, uDstW, uDstH, fonts, ui, true, fbW, fbH, &newBands, prevCmds, cmdHashes);
        for (int b = 0; b < UiDirtyBands::kCount; ++b) {
            const bool hasP = clearBands.HasBand(b);
            const bool hasN = newBands.HasBand(b);
            if (!hasP && !hasN) continue;
            int upX0 = hasP ? clearBands.x0[b] : newBands.x0[b];
            int upX1 = hasP ? clearBands.x1[b] : newBands.x1[b];
            int upY0 = hasP ? clearBands.y0[b] : newBands.y0[b];
            int upY1 = hasP ? clearBands.y1[b] : newBands.y1[b];
            if (hasP && hasN) {
                if (newBands.x0[b] < upX0) upX0 = newBands.x0[b];
                if (newBands.x1[b] > upX1) upX1 = newBands.x1[b];
                if (newBands.y0[b] < upY0) upY0 = newBands.y0[b];
                if (newBands.y1[b] > upY1) upY1 = newBands.y1[b];
            }
            if (upY1 > upY0 && upX1 > upX0) {
                outUploads[outUploadCount++] = {upX0, upY0, upX1, upY1};
            }
        }
        prevBands    = newBands;
        prevCmdCount = ui.count;
        prevDstX = uDstX; prevDstY = uDstY; prevDstW = uDstW; prevDstH = uDstH;
        prevFbW = fbW; prevFbH = fbH;
        lastHash = hUi;
        valid    = true;
        return true;
    }
};

// Fast CPU exact-integer nearest-neighbor framebuffer upscale (bit-exact to StretchDIBits COLORONCOLOR).
bool BlitFramebufferIntegerScale(
    uint32_t* backBits, int backW, int backH,
    int dstX, int dstY, int dstW, int dstH,
    const uint32_t* fb, int fbW, int fbH
) noexcept {
    if (!backBits || !fb || fbW <= 0 || fbH <= 0) return false;
    if (dstW % fbW != 0 || dstH % fbH != 0) return false;
    const int scale = dstW / fbW;
    if (scale != dstH / fbH || scale < 1 || scale > 8) return false;
    if (dstX < 0 || dstY < 0 || dstX + dstW > backW || dstY + dstH > backH) return false;

    // Fill letterbox / pillarbox bars directly in CPU backbuffer.
    constexpr uint32_t kBarCol = 0x00080A10u;
    if (dstY > 0) {
        FillSpan32Win(backBits, dstY * backW, kBarCol);
        FillSpan32Win(backBits + (dstY + dstH) * backW, (backH - (dstY + dstH)) * backW, kBarCol);
    }
    if (dstX > 0) {
        const int rStart = dstX + dstW;
        const int rSpan  = backW - rStart;
        for (int y = dstY; y < dstY + dstH; ++y) {
            uint32_t* row = backBits + y * backW;
            FillSpan32Win(row, dstX, kBarCol);
            if (rSpan > 0) FillSpan32Win(row + rStart, rSpan, kBarCol);
        }
    }

    const size_t rowBytes = static_cast<size_t>(dstW) * sizeof(uint32_t);
    if (scale == 4) {
        for (int sy = 0; sy < fbH; ++sy) {
            const uint32_t* srow = fb + sy * fbW;
            uint32_t* d0 = backBits + (dstY + sy * 4) * backW + dstX;
            uint32_t* d1 = d0 + backW;
            uint32_t* d2 = d1 + backW;
            uint32_t* d3 = d2 + backW;
            int sx = 0;
#if DINO_WIN_SSE2
            for (; sx + 4 <= fbW; sx += 4) {
                const __m128i p  = _mm_loadu_si128(reinterpret_cast<const __m128i*>(srow + sx));
                const __m128i v0 = _mm_shuffle_epi32(p, _MM_SHUFFLE(0, 0, 0, 0));
                const __m128i v1 = _mm_shuffle_epi32(p, _MM_SHUFFLE(1, 1, 1, 1));
                const __m128i v2 = _mm_shuffle_epi32(p, _MM_SHUFFLE(2, 2, 2, 2));
                const __m128i v3 = _mm_shuffle_epi32(p, _MM_SHUFFLE(3, 3, 3, 3));
                const int ox = sx << 2;
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d0 + ox),      v0);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d0 + ox + 4),  v1);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d0 + ox + 8),  v2);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d0 + ox + 12), v3);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d1 + ox),      v0);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d1 + ox + 4),  v1);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d1 + ox + 8),  v2);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d1 + ox + 12), v3);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d2 + ox),      v0);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d2 + ox + 4),  v1);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d2 + ox + 8),  v2);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d2 + ox + 12), v3);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d3 + ox),      v0);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d3 + ox + 4),  v1);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d3 + ox + 8),  v2);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d3 + ox + 12), v3);
            }
#endif
            for (; sx < fbW; ++sx) {
                const uint32_t c = srow[sx];
                const int ox = sx << 2;
                d0[ox] = d0[ox + 1] = d0[ox + 2] = d0[ox + 3] = c;
                d1[ox] = d1[ox + 1] = d1[ox + 2] = d1[ox + 3] = c;
                d2[ox] = d2[ox + 1] = d2[ox + 2] = d2[ox + 3] = c;
                d3[ox] = d3[ox + 1] = d3[ox + 2] = d3[ox + 3] = c;
            }
        }
    } else if (scale == 2) {
        for (int sy = 0; sy < fbH; ++sy) {
            const uint32_t* srow = fb + sy * fbW;
            uint32_t* d0 = backBits + (dstY + sy * 2) * backW + dstX;
            uint32_t* d1 = d0 + backW;
            int sx = 0;
#if DINO_WIN_SSE2
            for (; sx + 4 <= fbW; sx += 4) {
                const __m128i p  = _mm_loadu_si128(reinterpret_cast<const __m128i*>(srow + sx));
                const __m128i lo = _mm_unpacklo_epi32(p, p);
                const __m128i hi = _mm_unpackhi_epi32(p, p);
                const int ox = sx << 1;
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d0 + ox),     lo);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d0 + ox + 4), hi);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d1 + ox),     lo);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(d1 + ox + 4), hi);
            }
#endif
            for (; sx < fbW; ++sx) {
                const uint32_t c = srow[sx];
                const int ox = sx << 1;
                d0[ox] = d0[ox + 1] = c;
                d1[ox] = d1[ox + 1] = c;
            }
        }
    } else if (scale == 1) {
        for (int sy = 0; sy < fbH; ++sy) {
            std::memcpy(backBits + (dstY + sy) * backW + dstX, fb + sy * fbW, rowBytes);
        }
    } else {
        for (int sy = 0; sy < fbH; ++sy) {
            const uint32_t* srow = fb + sy * fbW;
            uint32_t* d0 = backBits + (dstY + sy * scale) * backW + dstX;
            uint32_t* d = d0;
            for (int sx = 0; sx < fbW; ++sx) {
                const uint32_t c = srow[sx];
                for (int k = 0; k < scale; ++k) d[k] = c;
                d += scale;
            }
            for (int ky = 1; ky < scale; ++ky) {
                std::memcpy(d0 + ky * backW, d0, rowBytes);
            }
        }
    }
    return true;
}

// Fast SSE2 CPU alpha composite of cached transparent UI DIBSection over active disjoint bands only (100% bit-exact).
void CompositeCachedUiBandsCpu(
    uint32_t* dstBits, int dstW, int dstH,
    const uint32_t* uiBits, int uiW, int uiH,
    const UiDirtyBands& bands
) noexcept {
    if (!dstBits || !uiBits || dstW != uiW || dstH != uiH) return;
#if DINO_WIN_SSE2
    const __m128i vZero   = _mm_setzero_si128();
    const __m128i vAMsk   = _mm_set1_epi32(static_cast<int>(0xFF000000u));
    const __m128i vRgbMsk = _mm_set1_epi32(0x00FFFFFF);
    const __m128i v255    = _mm_set1_epi16(255);
    const __m128i v256    = _mm_set1_epi16(256);
#endif
    for (int b = 0; b < UiDirtyBands::kCount; ++b) {
        if (!bands.HasBand(b)) continue;
        const int x0 = bands.x0[b], x1 = bands.x1[b];
        const int y0 = bands.y0[b], y1 = bands.y1[b];
        for (int y = y0; y < y1; ++y) {
            const uint32_t* srow = uiBits + y * uiW;
            uint32_t* drow = dstBits + y * dstW;
            int x = x0;
#if DINO_WIN_SSE2
            for (; x + 4 <= x1; x += 4) {
                const __m128i sp   = _mm_loadu_si128(reinterpret_cast<const __m128i*>(srow + x));
                const __m128i aMsk = _mm_and_si128(sp, vAMsk);
                const __m128i isZero = _mm_cmpeq_epi32(aMsk, vZero);
                if (_mm_movemask_epi8(isZero) == 0xFFFF) continue;
                if (_mm_movemask_epi8(_mm_cmpeq_epi32(aMsk, vAMsk)) == 0xFFFF) {
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + x), _mm_and_si128(sp, vRgbMsk));
                    continue;
                }
                const __m128i dp   = _mm_loadu_si128(reinterpret_cast<const __m128i*>(drow + x));
                const __m128i sLo  = _mm_unpacklo_epi8(sp, vZero);
                const __m128i sHi  = _mm_unpackhi_epi8(sp, vZero);
                const __m128i dLo  = _mm_unpacklo_epi8(dp, vZero);
                const __m128i dHi  = _mm_unpackhi_epi8(dp, vZero);
                __m128i aLo = _mm_shufflehi_epi16(_mm_shufflelo_epi16(sLo, _MM_SHUFFLE(3, 3, 3, 3)), _MM_SHUFFLE(3, 3, 3, 3));
                __m128i aHi = _mm_shufflehi_epi16(_mm_shufflelo_epi16(sHi, _MM_SHUFFLE(3, 3, 3, 3)), _MM_SHUFFLE(3, 3, 3, 3));
                // Map a==255 -> 256 so inv=0 -> exact copy without 1-bit loss.
                aLo = _mm_sub_epi16(aLo, _mm_cmpeq_epi16(aLo, v255));
                aHi = _mm_sub_epi16(aHi, _mm_cmpeq_epi16(aHi, v255));
                const __m128i invLo = _mm_sub_epi16(v256, aLo);
                const __m128i invHi = _mm_sub_epi16(v256, aHi);
                const __m128i bLo   = _mm_srli_epi16(_mm_add_epi16(_mm_mullo_epi16(dLo, invLo), _mm_mullo_epi16(sLo, aLo)), 8);
                const __m128i bHi   = _mm_srli_epi16(_mm_add_epi16(_mm_mullo_epi16(dHi, invHi), _mm_mullo_epi16(sHi, aHi)), 8);
                const __m128i bl    = _mm_and_si128(_mm_packus_epi16(bLo, bHi), vRgbMsk);
                const __m128i out   = _mm_or_si128(_mm_and_si128(isZero, dp), _mm_andnot_si128(isZero, bl));
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + x), out);
            }
#endif
            for (; x < x1; ++x) {
                const uint32_t sp = srow[x];
                const uint32_t a  = sp >> 24;
                if (a == 0u) continue;
                if (a == 255u) {
                    drow[x] = sp & 0x00FFFFFFu;
                } else {
                    const uint32_t inv = 256u - a;
                    const uint32_t dp  = drow[x];
                    const uint32_t rb  = ((dp & 0x00FF00FFu) * inv + (sp & 0x00FF00FFu) * a) >> 8;
                    const uint32_t g   = ((dp & 0x0000FF00u) * inv + (sp & 0x0000FF00u) * a) >> 8;
                    drow[x] = (rb & 0x00FF00FFu) | (g & 0x0000FF00u);
                }
            }
        }
    }
}

// Double-buffered GDI software presenter fallback (fast integer CPU upscale + cached transparent UI bands).
class GdiPresenter final : public IPresenter {
public:
    bool Init(HDC winDC, int w, int h) noexcept {
        winDC_ = winDC;
        clientW_ = (w > 0) ? w : 1;
        clientH_ = (h > 0) ? h : 1;
        return winDC_ != nullptr;
    }

    PresenterKind Kind() const noexcept override { return PRESENTER_GDI_SW; }
    const char*   BackendName() const noexcept override { return "GDI-SW"; }
    bool          HasHardwareVsync() const noexcept override { return false; }

    void Resize(int w, int h) noexcept override {
        clientW_ = (w > 0) ? w : 1;
        clientH_ = (h > 0) ? h : 1;
    }

    void Present(const uint32_t* framebuffer, const UiOverlay* ui,
                 int fbW = LOGIC_W, int fbH = LOGIC_H) noexcept override {
        if (!winDC_ || !framebuffer) return;
        if (fbW < 1) fbW = LOGIC_W;
        if (fbH < 1) fbH = LOGIC_H;
        EnsureBackbuffer(clientW_, clientH_);

        HDC targetDC = backDC_ ? backDC_ : winDC_;
        int dstW = clientW_;
        int dstH = (clientW_ * fbH) / fbW;
        if (dstH > clientH_) {
            dstH = clientH_;
            dstW = (clientH_ * fbW) / fbH;
        }
        int dstX = (clientW_ - dstW) / 2;
        int dstY = (clientH_ - dstH) / 2;

        const bool usedCpuBlit = (backDC_ && backBits_) &&
            BlitFramebufferIntegerScale(backBits_, backW_, backH_, dstX, dstY, dstW, dstH, framebuffer, fbW, fbH);

        if (!usedCpuBlit) {
            if (backDC_) {
                if (dstX > 0) {
                    FillSolidRectGdi(targetDC, 0, 0, dstX, clientH_, 0x00080A10u);
                    FillSolidRectGdi(targetDC, dstX + dstW, 0, clientW_ - (dstX + dstW), clientH_, 0x00080A10u);
                }
                if (dstY > 0) {
                    FillSolidRectGdi(targetDC, dstX, 0, dstW, dstY, 0x00080A10u);
                    FillSolidRectGdi(targetDC, dstX, dstY + dstH, dstW, clientH_ - (dstY + dstH), 0x00080A10u);
                }
            }
            BITMAPINFO bmi = {};
            bmi.bmiHeader.biSize        = sizeof(BITMAPINFOHEADER);
            bmi.bmiHeader.biWidth       = fbW;
            bmi.bmiHeader.biHeight      = -fbH;
            bmi.bmiHeader.biPlanes      = 1;
            bmi.bmiHeader.biBitCount    = 32;
            bmi.bmiHeader.biCompression = BI_RGB;
            SetStretchBltMode(targetDC, COLORONCOLOR);
            StretchDIBits(targetDC, dstX, dstY, dstW, dstH, 0, 0, fbW, fbH,
                          framebuffer, &bmi, DIB_RGB_COLORS, SRCCOPY);
        }

        if (ui && ui->count > 0) {
            EnsureFonts(dstH, fbH);
            if (backDC_ && backBits_) {
                EnsureUiSurface(backW_, backH_);
                if (uiDC_ && uiBits_) {
                    UiDirtyRect dummyUps[8];
                    int dummyCnt = 0;
                    uiCache_.Update(uiDC_, uiBits_, uiW_, uiH_,
                                    dstX, dstY, dstW, dstH, fbW, fbH, fonts_, *ui, dummyUps, dummyCnt);
                    if (!usedCpuBlit) GdiFlush();
                    CompositeCachedUiBandsCpu(backBits_, backW_, backH_, uiBits_, uiW_, uiH_, uiCache_.prevBands);
                } else {
                    RenderUiOverlayGdi(targetDC, backBits_, backW_, backH_,
                                       dstX, dstY, dstW, dstH, fonts_, *ui, false, fbW, fbH);
                }
            } else {
                RenderUiOverlayGdi(targetDC, nullptr, 0, 0,
                                   dstX, dstY, dstW, dstH, fonts_, *ui, false, fbW, fbH);
            }
        }

        if (backDC_) {
            BitBlt(winDC_, 0, 0, clientW_, clientH_, targetDC, 0, 0, SRCCOPY);
        }
    }

    void Shutdown() noexcept override {
        ReleaseFonts();
        ReleaseUiSurface();
        ReleaseBackbuffer();
        winDC_ = nullptr;
    }

private:
    HDC       winDC_      = nullptr;
    HDC       backDC_     = nullptr;
    HBITMAP   backBmp_    = nullptr;
    HGDIOBJ   backBmpOld_ = nullptr;
    uint32_t* backBits_   = nullptr;
    HDC       uiDC_       = nullptr;
    HBITMAP   uiBmp_      = nullptr;
    HGDIOBJ   uiBmpOld_   = nullptr;
    uint32_t* uiBits_     = nullptr;
    int       uiW_        = 0;
    int       uiH_        = 0;
    CachedUiSurfaceState uiCache_{};
    HFONT     fonts_[6]   = {};
    int       fontScaleH_ = 0;
    int       fontFbH_    = 0;
    int       backW_      = 0;
    int       backH_      = 0;
    int       clientW_    = 1280;
    int       clientH_    = 720;

    void EnsureBackbuffer(int w, int h) noexcept {
        if (w < 1 || h < 1 || !winDC_) return;
        if (backDC_ && backW_ == w && backH_ == h) return;
        ReleaseBackbuffer();
        HDC memDC = CreateCompatibleDC(winDC_);
        if (!memDC) return;
        BITMAPINFO bmi = {};
        bmi.bmiHeader.biSize        = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth       = w;
        bmi.bmiHeader.biHeight      = -h;
        bmi.bmiHeader.biPlanes      = 1;
        bmi.bmiHeader.biBitCount    = 32;
        bmi.bmiHeader.biCompression = BI_RGB;
        void* bits = nullptr;
        HBITMAP bmp = CreateDIBSection(memDC, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
        if (!bmp || !bits) { DeleteDC(memDC); return; }
        backBmpOld_ = SelectObject(memDC, bmp);
        backDC_ = memDC; backBmp_ = bmp; backBits_ = static_cast<uint32_t*>(bits);
        backW_ = w; backH_ = h;
    }

    void ReleaseBackbuffer() noexcept {
        if (backDC_) {
            if (backBmpOld_) SelectObject(backDC_, backBmpOld_);
            if (backBmp_)    DeleteObject(backBmp_);
            DeleteDC(backDC_);
        }
        backDC_ = nullptr; backBmp_ = nullptr; backBmpOld_ = nullptr; backBits_ = nullptr;
        backW_ = 0; backH_ = 0;
    }

    void EnsureUiSurface(int w, int h) noexcept {
        if (w < 1 || h < 1 || !winDC_) return;
        if (uiDC_ && uiW_ == w && uiH_ == h) return;
        ReleaseUiSurface();
        HDC memDC = CreateCompatibleDC(winDC_);
        if (!memDC) return;
        BITMAPINFO bmi = {};
        bmi.bmiHeader.biSize        = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth       = w;
        bmi.bmiHeader.biHeight      = -h;
        bmi.bmiHeader.biPlanes      = 1;
        bmi.bmiHeader.biBitCount    = 32;
        bmi.bmiHeader.biCompression = BI_RGB;
        void* bits = nullptr;
        HBITMAP bmp = CreateDIBSection(memDC, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
        if (!bmp || !bits) { DeleteDC(memDC); return; }
        uiBmpOld_ = SelectObject(memDC, bmp);
        uiDC_ = memDC; uiBmp_ = bmp; uiBits_ = static_cast<uint32_t*>(bits);
        uiW_ = w; uiH_ = h;
        uiCache_.Invalidate();
        const int totalPx = w * h;
        for (int i = 0; i < totalPx; ++i) uiBits_[i] = kUiTransparentSentinel;
    }

    void ReleaseUiSurface() noexcept {
        if (uiDC_) {
            if (uiBmpOld_) SelectObject(uiDC_, uiBmpOld_);
            if (uiBmp_)    DeleteObject(uiBmp_);
            DeleteDC(uiDC_);
        }
        uiDC_ = nullptr; uiBmp_ = nullptr; uiBmpOld_ = nullptr; uiBits_ = nullptr;
        uiW_ = 0; uiH_ = 0;
        uiCache_.Invalidate();
    }

    void EnsureFonts(int dstH, int fbH = LOGIC_H) noexcept {
        if (dstH < 120) dstH = 120;
        if (fbH < 1) fbH = LOGIC_H;
        if (fonts_[0] && fontScaleH_ == dstH && fontFbH_ == fbH) return;
        ReleaseFonts();
        CreateScaledFonts(fonts_, dstH, fbH, true);
        fontScaleH_ = dstH;
        fontFbH_    = fbH;
    }

    void ReleaseFonts() noexcept {
        for (int i = 0; i < 6; ++i) {
            if (fonts_[i]) { DeleteObject(fonts_[i]); fonts_[i] = nullptr; }
        }
        fontScaleH_ = 0;
    }
};

// Hardware OpenGL + WGL VSync presenter.
class GlPresenter final : public IPresenter {
public:
    bool Init(HDC winDC, int w, int h) noexcept {
        char forceGdi[16] = {};
        if (GetEnvironmentVariableA("DINO_FORCE_GDI", forceGdi, sizeof(forceGdi)) > 0 && forceGdi[0] == '1') {
            LogInfo("DINO_FORCE_GDI=1 set; skipping GlPresenter and using GdiPresenter");
            return false;
        }
        if (!winDC) return false;

        // Probe hardware OpenGL on a disposable hidden window first so a failed probe
        // never mutates the main window DC's irreversible pixel format before GDI fallback.
        if (!ProbeHardwareOpenGL(maxUiTexDim_)) {
            return false;
        }

        PIXELFORMATDESCRIPTOR pfd = {};
        pfd.nSize      = sizeof(pfd);
        pfd.nVersion   = 1;
        pfd.dwFlags    = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
        pfd.iPixelType = PFD_TYPE_RGBA;
        pfd.cColorBits = 32;
        pfd.cAlphaBits = 8;
        pfd.iLayerType = PFD_MAIN_PLANE;

        int pf = ChoosePixelFormat(winDC, &pfd);
        if (pf == 0 || !SetPixelFormat(winDC, pf, &pfd)) {
            LogWarn("GlPresenter: SetPixelFormat failed (err=%lu); falling back to GdiPresenter",
                    static_cast<unsigned long>(GetLastError()));
            return false;
        }

        HGLRC rc = wglCreateContext(winDC);
        if (!rc || !wglMakeCurrent(winDC, rc)) {
            LogWarn("GlPresenter: wglCreateContext/MakeCurrent failed (err=%lu); falling back to GdiPresenter",
                    static_cast<unsigned long>(GetLastError()));
            if (rc) wglDeleteContext(rc);
            return false;
        }

        const char* rendererStr = reinterpret_cast<const char*>(glGetString(GL_RENDERER));
        const char* versionStr  = reinterpret_cast<const char*>(glGetString(GL_VERSION));
        if (!rendererStr || !versionStr || std::strstr(rendererStr, "GDI Generic") != nullptr) {
            LogInfo("GlPresenter: Unaccelerated software GL ('%s', v%s); using faster GdiPresenter",
                    rendererStr ? rendererStr : "null", versionStr ? versionStr : "?");
            wglMakeCurrent(nullptr, nullptr);
            wglDeleteContext(rc);
            return false;
        }

        GLint maxTex = 4096;
        glGetIntegerv(GL_MAX_TEXTURE_SIZE, &maxTex);
        if (maxTex < 1024) maxTex = 1024;
        if (maxTex > 8192) maxTex = 8192;
        maxUiTexDim_ = static_cast<int>(maxTex);

        winDC_   = winDC;
        glrc_    = rc;
        clientW_ = (w > 0) ? w : 1;
        clientH_ = (h > 0) ? h : 1;

        using WglSwapIntervalFn = BOOL(WINAPI*)(int);
        auto swapInterval = reinterpret_cast<WglSwapIntervalFn>(wglGetProcAddress("wglSwapIntervalEXT"));
        hasVsync_ = (swapInterval && swapInterval(1) != FALSE);

        // 1024x512 POT texture for dynamic-aspect world framebuffer (up to 720x270 / 480x360).
        glGenTextures(1, &worldTex_);
        glBindTexture(GL_TEXTURE_2D, worldTex_);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 1024, 512, 0, GL_BGRA_EXT, GL_UNSIGNED_BYTE, nullptr);

        // Set constant OpenGL pipeline state once (eliminates redundant per-frame driver state calls).
        glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
        glEnable(GL_TEXTURE_2D);
        glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
        glColor4f(1.0f, 1.0f, 1.0f, 1.0f);
        glClearColor(0.031f, 0.039f, 0.063f, 1.0f);
        lastVpW_  = 0;
        lastVpH_  = 0;
        boundTex_ = worldTex_;

        std::snprintf(backendName_, sizeof(backendName_), "%s", hasVsync_ ? "GL-GPU VSync" : "GL-GPU");
        LogInfo("GlPresenter initialized: Renderer='%s', Version='%s', VSync=%d",
                rendererStr, versionStr, hasVsync_ ? 1 : 0);
        return true;
    }

    PresenterKind Kind() const noexcept override { return PRESENTER_GL_HW; }
    const char*   BackendName() const noexcept override { return backendName_; }
    bool          HasHardwareVsync() const noexcept override { return hasVsync_; }

    void Resize(int w, int h) noexcept override {
        clientW_ = (w > 0) ? w : 1;
        clientH_ = (h > 0) ? h : 1;
    }

    void Present(const uint32_t* framebuffer, const UiOverlay* ui,
                 int fbW = LOGIC_W, int fbH = LOGIC_H) noexcept override {
        if (!winDC_ || !glrc_ || !framebuffer) return;
        if (fbW < 1) fbW = LOGIC_W;
        if (fbH < 1) fbH = LOGIC_H;
        if (wglGetCurrentContext() != glrc_) wglMakeCurrent(winDC_, glrc_);

        int dstW = clientW_;
        int dstH = (clientW_ * fbH) / fbW;
        if (dstH > clientH_) {
            dstH = clientH_;
            dstW = (clientH_ * fbW) / fbH;
        }
        int dstX = (clientW_ - dstW) / 2;
        int dstY = (clientH_ - dstH) / 2;

        if (boundTex_ != worldTex_) {
            glBindTexture(GL_TEXTURE_2D, worldTex_);
            boundTex_ = worldTex_;
        }
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, fbW, fbH, GL_BGRA_EXT, GL_UNSIGNED_BYTE, framebuffer);

        if (lastVpW_ != clientW_ || lastVpH_ != clientH_) {
            glViewport(0, 0, clientW_, clientH_);
            glMatrixMode(GL_PROJECTION);
            glLoadIdentity();
            glOrtho(0.0, static_cast<double>(clientW_), static_cast<double>(clientH_), 0.0, -1.0, 1.0);
            glMatrixMode(GL_MODELVIEW);
            glLoadIdentity();
            lastVpW_ = clientW_;
            lastVpH_ = clientH_;
        }

        if (dstX > 0 || dstY > 0 || dstW < clientW_ || dstH < clientH_) {
            glClear(GL_COLOR_BUFFER_BIT);
        }

        glDisable(GL_BLEND);
        const float uMax = static_cast<float>(fbW) / 1024.0f;
        const float vMax = static_cast<float>(fbH) / 512.0f;
        glBegin(GL_QUADS);
            glTexCoord2f(0.0f, 0.0f); glVertex2i(dstX,        dstY);
            glTexCoord2f(uMax, 0.0f); glVertex2i(dstX + dstW, dstY);
            glTexCoord2f(uMax, vMax); glVertex2i(dstX + dstW, dstY + dstH);
            glTexCoord2f(0.0f, vMax); glVertex2i(dstX,        dstY + dstH);
        glEnd();

        // Composite cached UI overlay over ONLY active disjoint bands (cuts 60 Hz iGPU UI overdraw ~95-98% in gameplay).
        if (ui && ui->count > 0) {
            EnsureUiSurface(clientW_, clientH_);
            if (uiDC_ && uiBits_ && uiTex_) {
                // Scale destination rect into clamped uiW_ x uiH_ texture so >4096px windows stay within GL limits.
                const int uDstX = (clientW_ > 0) ? static_cast<int>((static_cast<int64_t>(dstX) * uiW_) / clientW_) : 0;
                const int uDstY = (clientH_ > 0) ? static_cast<int>((static_cast<int64_t>(dstY) * uiH_) / clientH_) : 0;
                const int uDstW = (clientW_ > 0) ? static_cast<int>((static_cast<int64_t>(dstW) * uiW_) / clientW_) : uiW_;
                const int uDstH = (clientH_ > 0) ? static_cast<int>((static_cast<int64_t>(dstH) * uiH_) / clientH_) : uiH_;
                EnsureFonts(uDstH, fbH);
                UiDirtyRect uploads[8];
                int uploadCount = 0;
                if (uiCache_.Update(uiDC_, uiBits_, uiW_, uiH_,
                                    uDstX, uDstY, uDstW, uDstH, fbW, fbH, fonts_, *ui,
                                    uploads, uploadCount) && uploadCount > 0) {
                    if (boundTex_ != uiTex_) {
                        glBindTexture(GL_TEXTURE_2D, uiTex_);
                        boundTex_ = uiTex_;
                    }
                    glPixelStorei(GL_UNPACK_ROW_LENGTH, uiW_);
                    for (int u = 0; u < uploadCount; ++u) {
                        const UiDirtyRect& ur = uploads[u];
                        if (ur.y1 > ur.y0 && ur.x1 > ur.x0) {
                            glTexSubImage2D(GL_TEXTURE_2D, 0, ur.x0, ur.y0, ur.x1 - ur.x0, ur.y1 - ur.y0,
                                            GL_BGRA_EXT, GL_UNSIGNED_BYTE, uiBits_ + ur.y0 * uiW_ + ur.x0);
                        }
                    }
                    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
                }
                if (uiCache_.prevBands.HasAny()) {
                    glEnable(GL_BLEND);
                    if (boundTex_ != uiTex_) {
                        glBindTexture(GL_TEXTURE_2D, uiTex_);
                        boundTex_ = uiTex_;
                    }
                    const float invTw = 1.0f / static_cast<float>(uiTexW_);
                    const float invTh = 1.0f / static_cast<float>(uiTexH_);
                    const float vScaleX = static_cast<float>(clientW_) / static_cast<float>(uiW_);
                    const float vScaleY = static_cast<float>(clientH_) / static_cast<float>(uiH_);
                    glBegin(GL_QUADS);
                    for (int b = 0; b < UiDirtyBands::kCount; ++b) {
                        if (!uiCache_.prevBands.HasBand(b)) continue;
                        const float bx0 = static_cast<float>(uiCache_.prevBands.x0[b]);
                        const float by0 = static_cast<float>(uiCache_.prevBands.y0[b]);
                        const float bx1 = static_cast<float>(uiCache_.prevBands.x1[b]);
                        const float by1 = static_cast<float>(uiCache_.prevBands.y1[b]);
                        const float u0 = bx0 * invTw, u1 = bx1 * invTw;
                        const float v0 = by0 * invTh, v1 = by1 * invTh;
                        const float vx0 = bx0 * vScaleX, vx1 = bx1 * vScaleX;
                        const float vy0 = by0 * vScaleY, vy1 = by1 * vScaleY;
                        glTexCoord2f(u0, v0); glVertex2f(vx0, vy0);
                        glTexCoord2f(u1, v0); glVertex2f(vx1, vy0);
                        glTexCoord2f(u1, v1); glVertex2f(vx1, vy1);
                        glTexCoord2f(u0, v1); glVertex2f(vx0, vy1);
                    }
                    glEnd();
                }
            }
        }

        SwapBuffers(winDC_);
    }

    void Shutdown() noexcept override {
        ReleaseFonts();
        ReleaseUiSurface();
        if (glrc_) {
            wglMakeCurrent(winDC_, glrc_);
            if (worldTex_) { glDeleteTextures(1, &worldTex_); worldTex_ = 0; }
            if (uiTex_)    { glDeleteTextures(1, &uiTex_);    uiTex_ = 0; }
            wglMakeCurrent(nullptr, nullptr);
            wglDeleteContext(glrc_);
            glrc_ = nullptr;
        }
        boundTex_ = 0;
        lastVpW_  = 0;
        lastVpH_  = 0;
        winDC_ = nullptr;
        hasVsync_ = false;
    }

private:
    HDC       winDC_      = nullptr;
    HGLRC     glrc_       = nullptr;
    GLuint    worldTex_   = 0;
    GLuint    uiTex_      = 0;
    int       uiTexW_     = 0;
    int       uiTexH_     = 0;
    HDC       uiDC_       = nullptr;
    HBITMAP   uiBmp_      = nullptr;
    HGDIOBJ   uiBmpOld_   = nullptr;
    uint32_t* uiBits_     = nullptr;
    int       uiW_        = 0;
    int       uiH_        = 0;
    HFONT     fonts_[6]   = {};
    int       fontScaleH_ = 0;
    int       fontFbH_    = 0;
    CachedUiSurfaceState uiCache_{};
    GLint        uiTexFilter_   = 0;
    GLuint       boundTex_      = 0;
    int          lastVpW_       = 0;
    int          lastVpH_       = 0;
    bool      hasVsync_   = false;
    int       clientW_    = 1280;
    int       clientH_    = 720;
    int       maxUiTexDim_= 4096;
    char      backendName_[24] = "GL-GPU";

    static bool ProbeHardwareOpenGL(int& outMaxTex) noexcept {
        HWND dummy = CreateWindowExW(0, L"STATIC", L"", WS_POPUP, 0, 0, 16, 16,
                                     nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
        if (!dummy) return false;
        HDC ddc = GetDC(dummy);
        if (!ddc) { DestroyWindow(dummy); return false; }

        PIXELFORMATDESCRIPTOR pfd = {};
        pfd.nSize = sizeof(pfd); pfd.nVersion = 1;
        pfd.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
        pfd.iPixelType = PFD_TYPE_RGBA; pfd.cColorBits = 32; pfd.cAlphaBits = 8;
        pfd.iLayerType = PFD_MAIN_PLANE;

        bool ok = false;
        int pf = ChoosePixelFormat(ddc, &pfd);
        if (pf != 0 && SetPixelFormat(ddc, pf, &pfd)) {
            HGLRC rc = wglCreateContext(ddc);
            if (rc) {
                if (wglMakeCurrent(ddc, rc)) {
                    const char* ren = reinterpret_cast<const char*>(glGetString(GL_RENDERER));
                    const char* ver = reinterpret_cast<const char*>(glGetString(GL_VERSION));
                    if (ren && ver && std::strstr(ren, "GDI Generic") == nullptr) {
                        GLint mt = 4096;
                        glGetIntegerv(GL_MAX_TEXTURE_SIZE, &mt);
                        if (mt < 1024) mt = 1024;
                        if (mt > 8192) mt = 8192;
                        outMaxTex = static_cast<int>(mt);
                        ok = true;
                    } else {
                        LogInfo("GlPresenter probe: Unaccelerated software GL ('%s', v%s); using clean GdiPresenter",
                                ren ? ren : "null", ver ? ver : "?");
                    }
                    wglMakeCurrent(nullptr, nullptr);
                }
                wglDeleteContext(rc);
            }
        }
        ReleaseDC(dummy, ddc);
        DestroyWindow(dummy);
        return ok;
    }

    static int NextPot(int v, int maxDim) noexcept {
        int p = 256;
        while (p < v && p < maxDim) p <<= 1;
        return (p > maxDim) ? maxDim : p;
    }

    void EnsureUiSurface(int w, int h) noexcept {
        if (w < 1 || h < 1 || !winDC_) return;
        // Cap UI raster pixel area to <= 1920x1080 (2.07M px) while preserving aspect ratio (keeps 32:9 tall enough for crisp fonts).
        int surfW = w, surfH = h;
        constexpr int64_t kMaxUiPixels = 1920LL * 1080LL;
        int64_t area = static_cast<int64_t>(surfW) * static_cast<int64_t>(surfH);
        if (area > kMaxUiPixels) {
            double sc = std::sqrt(static_cast<double>(kMaxUiPixels) / static_cast<double>(area));
            surfW = static_cast<int>(static_cast<double>(surfW) * sc + 0.5);
            surfH = static_cast<int>(static_cast<double>(surfH) * sc + 0.5);
        }
        if (surfW > maxUiTexDim_) {
            surfH = static_cast<int>((static_cast<int64_t>(surfH) * maxUiTexDim_) / surfW);
            surfW = maxUiTexDim_;
        }
        if (surfH > maxUiTexDim_) {
            surfW = static_cast<int>((static_cast<int64_t>(surfW) * maxUiTexDim_) / surfH);
            surfH = maxUiTexDim_;
        }
        if (surfW < 1) surfW = 1;
        if (surfH < 1) surfH = 1;

        const GLint flt = (surfW != w || surfH != h) ? GL_LINEAR : GL_NEAREST;
        if (uiDC_ && uiW_ == surfW && uiH_ == surfH && uiTex_) {
            if (uiTexFilter_ != flt) {
                glBindTexture(GL_TEXTURE_2D, uiTex_);
                boundTex_ = uiTex_;
                glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, flt);
                glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, flt);
                uiTexFilter_ = flt;
            }
            return;
        }
        ReleaseUiSurface();
        HDC memDC = CreateCompatibleDC(winDC_);
        if (!memDC) return;
        BITMAPINFO bmi = {};
        bmi.bmiHeader.biSize        = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth       = surfW;
        bmi.bmiHeader.biHeight      = -surfH;
        bmi.bmiHeader.biPlanes      = 1;
        bmi.bmiHeader.biBitCount    = 32;
        bmi.bmiHeader.biCompression = BI_RGB;
        void* bits = nullptr;
        HBITMAP bmp = CreateDIBSection(memDC, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
        if (!bmp || !bits) { DeleteDC(memDC); return; }
        uiBmpOld_ = SelectObject(memDC, bmp);
        uiDC_ = memDC; uiBmp_ = bmp; uiBits_ = static_cast<uint32_t*>(bits);
        uiW_ = surfW; uiH_ = surfH;
        uiCache_.Invalidate();
        FillSpan32Win(uiBits_, surfW * surfH, kUiTransparentSentinel);

        int tw = NextPot(surfW, maxUiTexDim_);
        int th = NextPot(surfH, maxUiTexDim_);
        if (!uiTex_ || tw != uiTexW_ || th != uiTexH_) {
            if (!uiTex_) glGenTextures(1, &uiTex_);
            uiTexW_ = tw; uiTexH_ = th;
            glBindTexture(GL_TEXTURE_2D, uiTex_);
            boundTex_ = uiTex_;
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
            glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, tw, th, 0, GL_BGRA_EXT, GL_UNSIGNED_BYTE, nullptr);
        } else {
            glBindTexture(GL_TEXTURE_2D, uiTex_);
            boundTex_ = uiTex_;
        }
        // Clear 1-texel POT padding border right past surfW/surfH so GL_LINEAR never samples stale/uninitialized VRAM.
        if (surfW < tw) {
            glTexSubImage2D(GL_TEXTURE_2D, 0, surfW, 0, 1, surfH, GL_BGRA_EXT, GL_UNSIGNED_BYTE, uiBits_);
        }
        if (surfH < th) {
            glTexSubImage2D(GL_TEXTURE_2D, 0, 0, surfH, surfW, 1, GL_BGRA_EXT, GL_UNSIGNED_BYTE, uiBits_);
        }
        if (surfW < tw && surfH < th) {
            glTexSubImage2D(GL_TEXTURE_2D, 0, surfW, surfH, 1, 1, GL_BGRA_EXT, GL_UNSIGNED_BYTE, uiBits_);
        }
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, flt);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, flt);
        uiTexFilter_ = flt;
    }

    void ReleaseUiSurface() noexcept {
        if (uiDC_) {
            if (uiBmpOld_) SelectObject(uiDC_, uiBmpOld_);
            if (uiBmp_)    DeleteObject(uiBmp_);
            DeleteDC(uiDC_);
        }
        uiDC_ = nullptr; uiBmp_ = nullptr; uiBmpOld_ = nullptr; uiBits_ = nullptr;
        uiW_ = 0; uiH_ = 0; uiCache_.Invalidate();
    }

    void EnsureFonts(int dstH, int fbH = LOGIC_H) noexcept {
        if (dstH < 120) dstH = 120;
        if (fbH < 1) fbH = LOGIC_H;
        if (fonts_[0] && fontScaleH_ == dstH && fontFbH_ == fbH) return;
        ReleaseFonts();
        CreateScaledFonts(fonts_, dstH, fbH, true);
        fontScaleH_ = dstH;
        fontFbH_    = fbH;
    }

    void ReleaseFonts() noexcept {
        for (int i = 0; i < 6; ++i) {
            if (fonts_[i]) { DeleteObject(fonts_[i]); fonts_[i] = nullptr; }
        }
        fontScaleH_ = 0;
    }
};

GdiPresenter  g_gdiPresenter;
GlPresenter   g_glPresenter;
Win32Platform g_defaultWin32Platform;

constexpr size_t kUtf8PathCap = 1560;

bool GetExeSiblingPath(const char* filename, char* outPath, size_t outCap) noexcept {
    if (!filename || !outPath || outCap < 2) return false;
    wchar_t wExe[520] = {};
    DWORD nExe = GetModuleFileNameW(nullptr, wExe, 520);
    if (nExe > 0 && nExe < 520) {
        wchar_t* slash = std::wcsrchr(wExe, L'\\');
        if (slash) {
            *slash = L'\0';
            char dirUtf8[kUtf8PathCap] = {};
            if (WideToUtf8(wExe, dirUtf8, sizeof(dirUtf8)) > 0) {
                int w = std::snprintf(outPath, outCap, "%s\\%s", dirUtf8, filename);
                if (w > 0 && static_cast<size_t>(w) < outCap) return true;
                outPath[0] = '\0';
                return false;
            }
        }
    }
    int w = std::snprintf(outPath, outCap, "%s", filename);
    if (w > 0 && static_cast<size_t>(w) < outCap) return true;
    outPath[0] = '\0';
    return false;
}

bool GetAppDataSiblingPath(const char* filename, char* outPath, size_t outCap, bool createDir) noexcept {
    if (!filename || !outPath || outCap < 2) return false;
    wchar_t wBase[520] = {};
    DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", wBase, 520);
    if (n == 0 || n >= 520) {
        n = GetEnvironmentVariableW(L"APPDATA", wBase, 520);
    }
    if (n == 0 || n >= 520) return false;

    wchar_t wDir[540] = {};
    int wn = std::swprintf(wDir, 540, L"%ls\\DinoAdventure", wBase);
    if (wn <= 0 || wn >= 540) return false;
    if (createDir) {
        CreateDirectoryW(wDir, nullptr);
    }
    char dirUtf8[kUtf8PathCap] = {};
    if (WideToUtf8(wDir, dirUtf8, sizeof(dirUtf8)) <= 0) return false;
    int w = std::snprintf(outPath, outCap, "%s\\%s", dirUtf8, filename);
    if (w <= 0 || static_cast<size_t>(w) >= outCap) {
        outPath[0] = '\0';
        return false;
    }
    return true;
}

bool IsExistingRegularFile(const char* path) noexcept {
    if (!path || !path[0]) return false;
    wchar_t wPath[560] = {};
    if (PathToWide(path, wPath, 560) <= 0) return false;
    DWORD attr = GetFileAttributesW(wPath);
    return (attr != INVALID_FILE_ATTRIBUTES) && ((attr & FILE_ATTRIBUTE_DIRECTORY) == 0);
}

bool GetFileLastWriteTime64(const char* path, uint64_t& outFt, DWORD* outErr = nullptr) noexcept {
    outFt = 0;
    if (outErr) *outErr = ERROR_SUCCESS;
    wchar_t wPath[560] = {};
    if (PathToWide(path, wPath, 560) <= 0) {
        if (outErr) *outErr = ERROR_FILENAME_EXCED_RANGE;
        return false;
    }
    WIN32_FILE_ATTRIBUTE_DATA fad = {};
    if (!GetFileAttributesExW(wPath, GetFileExInfoStandard, &fad)) {
        if (outErr) *outErr = GetLastError();
        return false;
    }
    if ((fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        if (outErr) *outErr = ERROR_ACCESS_DENIED;
        return false;
    }
    outFt = (static_cast<uint64_t>(fad.ftLastWriteTime.dwHighDateTime) << 32) |
            static_cast<uint64_t>(fad.ftLastWriteTime.dwLowDateTime);
    return true;
}

bool BackupCorruptSaveWin32(const char* savePath, char* outBakPath, size_t outCap, DWORD* outErr = nullptr, bool allowAppDataFallback = false) noexcept {
    if (outErr) *outErr = 0;
    if (!savePath || !savePath[0]) return false;
    wchar_t wSrc[560] = {};
    if (PathToWide(savePath, wSrc, 560) <= 0) return false;

    char bakPath[kUtf8PathCap] = {};
    int bn = std::snprintf(bakPath, sizeof(bakPath), "%s.bak", savePath);
    wchar_t wBak[560] = {};
    if (bn > 0 && static_cast<size_t>(bn) < sizeof(bakPath) &&
        PathToWide(bakPath, wBak, 560) > 0 && CopyFileW(wSrc, wBak, FALSE)) {
        if (outBakPath && outCap > 0) std::snprintf(outBakPath, outCap, "%s", bakPath);
        return true;
    }
    DWORD err1 = GetLastError();
    if (allowAppDataFallback) {
        char appBak[kUtf8PathCap] = {};
        if (GetAppDataSiblingPath("dino_save.dat.bak", appBak, sizeof(appBak), true)) {
            wchar_t wAppBak[560] = {};
            if (PathToWide(appBak, wAppBak, 560) > 0 && CopyFileW(wSrc, wAppBak, FALSE)) {
                if (outBakPath && outCap > 0) std::snprintf(outBakPath, outCap, "%s", appBak);
                return true;
            }
            err1 = GetLastError();
        }
    }
    if (outErr) *outErr = err1;
    if (outBakPath && outCap > 0) outBakPath[0] = '\0';
    return false;
}

// Crash-safe atomic write: unique PID+seq temp file -> FlushFileBuffers -> MoveFileExW.
bool AtomicWriteFileRaw(const char* targetPath, const void* data, size_t bytes, DWORD* outErr = nullptr) noexcept {
    if (outErr) *outErr = 0;
    if (!targetPath || !targetPath[0] || !data || bytes == 0) {
        if (outErr) *outErr = ERROR_INVALID_PARAMETER;
        return false;
    }

    static std::atomic<uint32_t> s_tmpSeq{0u};
    const uint32_t seq = s_tmpSeq.fetch_add(1u, std::memory_order_relaxed);
    char tmpPath[kUtf8PathCap] = {};
    int tn = std::snprintf(tmpPath, sizeof(tmpPath), "%s.%lu.%u.tmp",
                           targetPath, static_cast<unsigned long>(GetCurrentProcessId()), static_cast<unsigned>(seq));
    if (tn <= 0 || static_cast<size_t>(tn) >= sizeof(tmpPath)) {
        if (outErr) *outErr = ERROR_FILENAME_EXCED_RANGE;
        return false;
    }

    wchar_t wTmp[560] = {};
    wchar_t wDst[560] = {};
    if (PathToWide(tmpPath, wTmp, 560) <= 0 || PathToWide(targetPath, wDst, 560) <= 0) {
        if (outErr) *outErr = ERROR_INVALID_NAME;
        return false;
    }

    HANDLE hFile = CreateFileW(
        wTmp,
        GENERIC_WRITE,
        0,
        nullptr,
        CREATE_ALWAYS,
        FILE_ATTRIBUTE_NORMAL,
        nullptr
    );
    if (hFile == INVALID_HANDLE_VALUE) {
        if (outErr) *outErr = GetLastError();
        return false;
    }

    const uint8_t* ptr = static_cast<const uint8_t*>(data);
    size_t remaining = bytes;
    while (remaining > 0) {
        DWORD chunk = (remaining > 65536u) ? 65536u : static_cast<DWORD>(remaining);
        DWORD written = 0;
        if (!WriteFile(hFile, ptr, chunk, &written, nullptr) || written == 0) {
            if (outErr) *outErr = GetLastError();
            CloseHandle(hFile);
            DeleteFileW(wTmp);
            return false;
        }
        ptr       += written;
        remaining -= written;
    }

    if (!FlushFileBuffers(hFile)) {
        if (outErr) *outErr = GetLastError();
        CloseHandle(hFile);
        DeleteFileW(wTmp);
        return false;
    }
    CloseHandle(hFile);

    if (!MoveFileExW(wTmp, wDst, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        if (outErr) *outErr = GetLastError();
        DeleteFileW(wTmp);
        return false;
    }
    return true;
}

} // namespace

void Win32Platform::InitSessionLogger() noexcept {
    char logPath[kUtf8PathCap] = {};
    if (GetExeSiblingPath("dino_log.txt", logPath, sizeof(logPath))) {
        Logger::SetLogFilePath(logPath);
    }
    if (!logPath[0] || !Logger::ResetSessionLog()) {
        // Fall back to %LOCALAPPDATA%\DinoAdventure\dino_log.txt if exe dir is read-only.
        char fallbackPath[kUtf8PathCap] = {};
        if (GetAppDataSiblingPath("dino_log.txt", fallbackPath, sizeof(fallbackPath), true)) {
            Logger::SetLogFilePath(fallbackPath);
            Logger::ResetSessionLog();
        }
    }
    LogInfo("Session started (Logical=%dx%d, Target=1080p 60Hz)", LOGIC_W, LOGIC_H);
}

intptr_t __stdcall Win32Platform::StaticWndProc(void* hwnd, uint32_t msg, uintptr_t wp, intptr_t lp) {
    if (g_platformInstance) {
        return g_platformInstance->HandleMessage(hwnd, msg, wp, lp);
    }
    return static_cast<intptr_t>(DefWindowProcW(static_cast<HWND>(hwnd), msg, wp, lp));
}

intptr_t Win32Platform::HandleMessage(void* hwnd, uint32_t msg, uintptr_t wp, intptr_t lp) noexcept {
    HWND h = static_cast<HWND>(hwnd);
    switch (msg) {
        case WM_CLOSE:
            running_ = false;
            PostQuitMessage(0);
            return 0;
        case WM_DESTROY:
            if (!recreatingWindow_) {
                running_ = false;
                PostQuitMessage(0);
            }
            return 0;
        case WM_GETMINMAXINFO: {
            MINMAXINFO* mmi = reinterpret_cast<MINMAXINFO*>(lp);
            if (mmi && displayMode_ != DISP_1080P_FULLSCREEN && displayMode_ != DISP_1080P_EXCLUSIVE) {
                RECT rc = {0, 0, 768, 432};
                DWORD style = h ? static_cast<DWORD>(GetWindowLongPtrW(h, GWL_STYLE)) : WS_OVERLAPPEDWINDOW;
                AdjustWindowRectForWindowDpi(h, &rc, style);
                mmi->ptMinTrackSize.x = rc.right - rc.left;
                mmi->ptMinTrackSize.y = rc.bottom - rc.top;
            }
            return 0;
        }
        case WM_SIZE: {
            if (wp == SIZE_MINIMIZED) {
                minimized_ = true;
                hasFocus_ = false;
                std::memset(keyDown_, 0, sizeof(keyDown_));
                pointerHeld_ = false;
                return 0;
            }
            minimized_ = false;
            int nw = static_cast<int>(LOWORD(lp));
            int nh = static_cast<int>(HIWORD(lp));
            if (nw < 1 || nh < 1) return 0;
            clientW_ = nw;
            clientH_ = nh;
            if (presenter_) presenter_->Resize(clientW_, clientH_);
            return 0;
        }
        case WM_ACTIVATEAPP:
            hasFocus_ = (wp != 0);
            if (!hasFocus_) {
                if (h && GetCapture() == h) ReleaseCapture();
                std::memset(keyDown_, 0, sizeof(keyDown_));
                pointerHeld_ = false;
            }
            // Restore desktop display mode and minimize on Alt+Tab out of exclusive fullscreen.
            if (displayMode_ == DISP_1080P_EXCLUSIVE) {
                if (wp == 0 && exclusiveActive_) {
                    RestoreExclusiveDisplayMode();
                    ShowWindow(h, SW_MINIMIZE);
                } else if (wp != 0 && !exclusiveActive_) {
                    ShowWindow(h, SW_RESTORE);
                    ApplyDisplayMode(DISP_1080P_EXCLUSIVE);
                }
            }
            return 0;
        case 0x02E0: { // WM_DPICHANGED: honor Per-Monitor V2 suggested rect when dragging across mixed-DPI displays
            const RECT* prc = reinterpret_cast<const RECT*>(lp);
            if (prc && displayMode_ != DISP_1080P_FULLSCREEN && displayMode_ != DISP_1080P_EXCLUSIVE) {
                SetWindowPos(h, nullptr, prc->left, prc->top,
                             prc->right - prc->left, prc->bottom - prc->top,
                             SWP_NOZORDER | SWP_NOACTIVATE);
            }
            return 0;
        }
        case 0x0281: // WM_IME_SETCONTEXT: suppress IME composition/candidate UI on game window
            return static_cast<intptr_t>(DefWindowProcW(h, msg, wp, 0));
        case WM_KEYDOWN:
        case WM_SYSKEYDOWN: {
            uint32_t vk = static_cast<uint32_t>(wp & 0xFFu);
            if (vk == 0xE5u) return 0; // Ignore VK_PROCESSKEY (CJK IME) to prevent corrupted input/remaps.
            bool repeat = (lp & (1LL << 30)) != 0;
            bool altHeld = (lp & (1LL << 29)) != 0;
            if (msg == WM_SYSKEYDOWN) {
                // Intercept only Alt+Enter; forward Alt+F4, Alt+Space, F10, etc. to DefWindowProcW.
                if (vk == VK_RETURN && altHeld) {
                    if (!repeat) fullscreenToggleQueued_ = true;
                    return 0;
                }
                return static_cast<intptr_t>(DefWindowProcW(h, msg, wp, lp));
            }
            keyDown_[vk] = 1;
            if (!repeat) {
                lastKeyDown_ = static_cast<int>(vk);
                if (vk == VK_F1)                              debugToggleQueued_      = true;
                if (vk == VK_F2)                              langToggleQueued_       = true;
                if (vk == VK_F11 || (vk == VK_RETURN && altHeld)) fullscreenToggleQueued_ = true;
                if (vk == 'M')                                muteToggleQueued_       = true;
                if (vk == 'H')                                guideShortcutQueued_    = true;
                if (vk == '1')                                directRoleQueued_       = 0;
                if (vk == '2')                                directRoleQueued_       = 1;
                if (vk == '3')                                directRoleQueued_       = 2;
                if ((vk == VK_RETURN && !altHeld) || vk == VK_SPACE || vk == 'J') confirmQueued_ = true;
                if (vk == VK_ESCAPE || vk == VK_BACK)         cancelQueued_           = true;
            }
            return 0;
        }
        case WM_KEYUP:
        case WM_SYSKEYUP: {
            uint32_t vk = static_cast<uint32_t>(wp & 0xFFu);
            keyDown_[vk] = 0;
            if (msg == WM_SYSKEYUP) {
                bool altHeld = (lp & (1LL << 29)) != 0;
                if (vk == VK_RETURN && altHeld) return 0;
                return static_cast<intptr_t>(DefWindowProcW(h, msg, wp, lp));
            }
            return 0;
        }
        case WM_LBUTTONDOWN:
            if (h) SetCapture(h);
            pointerHeld_ = true;
            pointerClickQueued_ = true;
            return 0;
        case WM_LBUTTONUP:
            if (h && GetCapture() == h) ReleaseCapture();
            pointerHeld_ = false;
            return 0;
        case WM_CAPTURECHANGED:
            pointerHeld_ = false;
            return 0;
        case WM_SETFOCUS:
            hasFocus_ = true;
            return 0;
        case WM_ENTERSIZEMOVE:
        case WM_ENTERMENULOOP:
            if (h && GetCapture() == h) ReleaseCapture();
            std::memset(keyDown_, 0, sizeof(keyDown_));
            pointerHeld_ = false;
            return static_cast<intptr_t>(DefWindowProcW(h, msg, wp, lp));
        case WM_KILLFOCUS:
            hasFocus_ = false;
            if (h && GetCapture() == h) ReleaseCapture();
            std::memset(keyDown_, 0, sizeof(keyDown_));
            pointerHeld_ = false;
            return 0;
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT: {
            PAINTSTRUCT ps;
            BeginPaint(h, &ps);
            EndPaint(h, &ps);
            return 0;
        }
        default:
            return static_cast<intptr_t>(DefWindowProcW(h, msg, wp, lp));
    }
}

PresenterKind Win32Platform::GetPresenterKind() const noexcept {
    return presenter_ ? presenter_->Kind() : PRESENTER_GDI_SW;
}

const char* Win32Platform::GetPresenterName() const noexcept {
    return presenter_ ? presenter_->BackendName() : "GDI-SW";
}

bool Win32Platform::HasHardwareVsync() const noexcept {
    return presenter_ ? presenter_->HasHardwareVsync() : false;
}

bool Win32Platform::EnterExclusiveDisplayMode(void* hMonitor, int& outW, int& outH) noexcept {
    MONITORINFOEXW mi = {};
    mi.cbSize = sizeof(mi);
    if (!GetMonitorInfoW(static_cast<HMONITOR>(hMonitor), &mi)) return false;

    auto tryMode = [&](DWORD w, DWORD h, DWORD hz) -> bool {
        DEVMODEW dm = {};
        dm.dmSize             = sizeof(dm);
        dm.dmPelsWidth        = w;
        dm.dmPelsHeight       = h;
        dm.dmBitsPerPel       = 32;
        dm.dmDisplayFrequency = hz;
        dm.dmFields           = DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL | DM_DISPLAYFREQUENCY;
        return ChangeDisplaySettingsExW(mi.szDevice, &dm, nullptr, CDS_FULLSCREEN, nullptr) == DISP_CHANGE_SUCCESSFUL;
    };

    // Prefer true 1920x1080 @ 60Hz exclusive; fall back to monitor's native mode if panel < 1080p
    DWORD targetW = 1920, targetH = 1080;
    if (!tryMode(1920, 1080, 60)) {
        DEVMODEW cur = {};
        cur.dmSize = sizeof(cur);
        if (!EnumDisplaySettingsW(mi.szDevice, ENUM_CURRENT_SETTINGS, &cur) ||
            !tryMode(cur.dmPelsWidth, cur.dmPelsHeight, cur.dmDisplayFrequency ? cur.dmDisplayFrequency : 60)) {
            LogWarn("EnterExclusiveDisplayMode failed on display; falling back to Borderless Fullscreen");
            return false;
        }
        targetW = cur.dmPelsWidth;
        targetH = cur.dmPelsHeight;
    }

    std::wcsncpy(exclusiveDev_, mi.szDevice, 31);
    exclusiveDev_[31] = L'\0';
    exclusiveActive_  = true;
    outW = static_cast<int>(targetW);
    outH = static_cast<int>(targetH);
    return true;
}

void Win32Platform::RestoreExclusiveDisplayMode() noexcept {
    if (!exclusiveActive_) return;
    ChangeDisplaySettingsExW(exclusiveDev_[0] ? exclusiveDev_ : nullptr, nullptr, nullptr, 0, nullptr);
    exclusiveActive_ = false;
    exclusiveDev_[0] = L'\0';
    LogInfo("Restored desktop display settings after exiting Exclusive Fullscreen");
}

bool Win32Platform::Init(const char* utf8Title, DisplayMode initialMode) noexcept {
    std::memset(keyDown_, 0, sizeof(keyDown_));
    g_platformInstance = this;
    EnableDpiAwareness();

    if (timeBeginPeriod(1) == TIMERR_NOERROR) {
        timerPeriod_ = true;
    }
    waitTimer_ = CreateWaitableTimerExW(nullptr, nullptr, CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, TIMER_ALL_ACCESS);

    LARGE_INTEGER freq;
    QueryPerformanceFrequency(&freq);
    qpcFreq_ = (freq.QuadPart > 0) ? freq.QuadPart : 1;

    HINSTANCE hInst = GetModuleHandleW(nullptr);
    WNDCLASSW wc = {};
    wc.style         = CS_HREDRAW | CS_VREDRAW | CS_OWNDC;
    wc.lpfnWndProc   = reinterpret_cast<WNDPROC>(&Win32Platform::StaticWndProc);
    wc.hInstance     = hInst;
    wc.hCursor       = LoadCursorW(nullptr, MAKEINTRESOURCEW(32512)); // IDC_ARROW
    wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
    wc.lpszClassName = L"DinoPlatformerWndClassW";
    auto failInitCleanup = [&]() noexcept {
        if (timerPeriod_) { timeEndPeriod(1); timerPeriod_ = false; }
        if (g_platformInstance == this) g_platformInstance = nullptr;
    };

    if (!RegisterClassW(&wc)) {
        DWORD err = GetLastError();
        if (err != ERROR_CLASS_ALREADY_EXISTS) {
            LogErr("RegisterClassW failed (Win32 error %lu)", static_cast<unsigned long>(err));
            failInitCleanup();
            return false;
        }
    }

    wchar_t wTitle[256] = L"小恐龙大冒险";
    Utf8ToWide(utf8Title, wTitle, 256);

    HWND h = CreateWindowExW(
        0, wc.lpszClassName, wTitle, WS_OVERLAPPEDWINDOW,
        CW_USEDEFAULT, CW_USEDEFAULT, 1280, 720,
        nullptr, nullptr, hInst, nullptr
    );
    if (!h) {
        DWORD err = GetLastError();
        LogErr("CreateWindowExW failed (Win32 error %lu)", static_cast<unsigned long>(err));
        failInitCleanup();
        return false;
    }

    // Disable CJK IME on game window so keys never turn into VK_PROCESSKEY (0xE5).
    DisableWindowIme(h);

    HDC dc = GetDC(h);
    if (!dc) {
        DWORD err = GetLastError();
        LogErr("GetDC failed (Win32 error %lu)", static_cast<unsigned long>(err));
        DestroyWindow(h);
        failInitCleanup();
        return false;
    }

    hwnd_    = static_cast<void*>(h);
    hdc_     = static_cast<void*>(dc);
    running_ = true;

    ApplyDisplayMode(initialMode);

    if (g_glPresenter.Init(dc, clientW_, clientH_)) {
        presenter_ = &g_glPresenter;
    } else {
        // If OpenGL init failed after SetPixelFormat on real winDC, recreate HWND/HDC cleanly for GDI.
        if (GetPixelFormat(dc) != 0) {
            LogWarn("Win32Platform: recreating window/DC cleanly after late OpenGL init failure");
            RestoreExclusiveDisplayMode();
            ReleaseDC(h, dc);
            recreatingWindow_ = true;
            DestroyWindow(h);
            recreatingWindow_ = false;
            h = CreateWindowExW(
                0, wc.lpszClassName, wTitle, WS_OVERLAPPEDWINDOW,
                CW_USEDEFAULT, CW_USEDEFAULT, 1280, 720,
                nullptr, nullptr, hInst, nullptr
            );
            if (!h) {
                hwnd_ = nullptr;
                hdc_ = nullptr;
                running_ = false;
                failInitCleanup();
                return false;
            }
            DisableWindowIme(h);
            dc = GetDC(h);
            if (!dc) {
                DestroyWindow(h);
                hwnd_ = nullptr;
                hdc_ = nullptr;
                running_ = false;
                failInitCleanup();
                return false;
            }
            hwnd_ = static_cast<void*>(h);
            hdc_  = static_cast<void*>(dc);
            ApplyDisplayMode(initialMode);
        }
        g_gdiPresenter.Init(dc, clientW_, clientH_);
        presenter_ = &g_gdiPresenter;
    }

    ShowWindow(h, SW_SHOW);
    UpdateWindow(h);
    LogInfo("Window created successfully (%dx%d, mode=%d, presenter=%s)",
            clientW_, clientH_, static_cast<int>(displayMode_), GetPresenterName());
    return true;
}

void Win32Platform::SetWindowTitleUtf8(const char* utf8Title) noexcept {
    if (!hwnd_ || !utf8Title) return;
    wchar_t wTitle[256];
    if (Utf8ToWide(utf8Title, wTitle, 256) > 0) {
        SetWindowTextW(static_cast<HWND>(hwnd_), wTitle);
    }
}

void Win32Platform::ApplyDisplayMode(DisplayMode mode) noexcept {
    if (mode >= DISP_MODE_COUNT) mode = DISP_1080P_WINDOW;
    displayMode_ = mode;
    if (!hwnd_) return;

    HWND h = static_cast<HWND>(hwnd_);
    HMONITOR mon = MonitorFromWindow(h, MONITOR_DEFAULTTOPRIMARY);

    if (mode != DISP_1080P_EXCLUSIVE && exclusiveActive_) {
        RestoreExclusiveDisplayMode();
    }

    MONITORINFO mi = {};
    mi.cbSize = sizeof(mi);
    GetMonitorInfoW(mon, &mi);

    int monX = mi.rcMonitor.left;
    int monY = mi.rcMonitor.top;
    int monW = mi.rcMonitor.right - mi.rcMonitor.left;
    int monH = mi.rcMonitor.bottom - mi.rcMonitor.top;

    int workW = mi.rcWork.right - mi.rcWork.left;
    int workH = mi.rcWork.bottom - mi.rcWork.top;

    if (mode == DISP_1080P_EXCLUSIVE) {
        int exW = monW, exH = monH;
        if (EnterExclusiveDisplayMode(mon, exW, exH)) {
            // Re-query monitor origin after exclusive mode switch
            GetMonitorInfoW(mon, &mi);
            SetWindowLongPtrW(h, GWL_STYLE, WS_POPUP | WS_VISIBLE);
            SetWindowPos(h, HWND_TOPMOST, mi.rcMonitor.left, mi.rcMonitor.top, exW, exH, SWP_FRAMECHANGED | SWP_SHOWWINDOW);
            clientW_ = exW;
            clientH_ = exH;
            if (presenter_) presenter_->Resize(clientW_, clientH_);
            LogInfo("Switched to True Exclusive Fullscreen (%dx%d @ 60Hz)", clientW_, clientH_);
            return;
        }
        // Fallback to Borderless Fullscreen if hardware driver rejects CDS_FULLSCREEN
        mode = DISP_1080P_FULLSCREEN;
        displayMode_ = mode;
    }

    if (mode == DISP_1080P_FULLSCREEN) {
        SetWindowLongPtrW(h, GWL_STYLE, WS_POPUP | WS_VISIBLE);
        SetWindowPos(h, HWND_NOTOPMOST, monX, monY, monW, monH, SWP_FRAMECHANGED | SWP_SHOWWINDOW);
        clientW_ = monW;
        clientH_ = monH;
        if (presenter_) presenter_->Resize(clientW_, clientH_);
        LogInfo("Switched to Borderless Fullscreen (%dx%d)", clientW_, clientH_);
    } else {
        DWORD style = WS_OVERLAPPEDWINDOW | WS_VISIBLE;
        SetWindowLongPtrW(h, GWL_STYLE, style);

        int reqW = (mode == DISP_720P_WINDOW) ? 1280 : 1920;
        int reqH = (mode == DISP_720P_WINDOW) ? 720  : 1080;

        // If desktop work area cannot fit full 1920x1080 window chrome, pick largest crisp 16:9 size (e.g. 1600x900 / 1440x810)
        RECT testRc = {0, 0, reqW, reqH};
        AdjustWindowRectForWindowDpi(h, &testRc, style);
        int chromeW = (testRc.right - testRc.left) - reqW;
        int chromeH = (testRc.bottom - testRc.top) - reqH;
        if (reqW + chromeW > workW || reqH + chromeH > workH) {
            int maxClientW = workW - chromeW - 16;
            int maxClientH = workH - chromeH - 16;
            if (maxClientW >= 1600 && maxClientH >= 900) {
                reqW = 1600; reqH = 900;
            } else if (maxClientW >= 1440 && maxClientH >= 810) {
                reqW = 1440; reqH = 810;
            } else if (maxClientW >= 1280 && maxClientH >= 720) {
                reqW = 1280; reqH = 720;
            } else {
                reqW = 960; reqH = 540;
            }
        }

        RECT rc = {0, 0, reqW, reqH};
        AdjustWindowRectForWindowDpi(h, &rc, style);
        int winW = rc.right - rc.left;
        int winH = rc.bottom - rc.top;
        int posX = mi.rcWork.left + (workW - winW) / 2;
        int posY = mi.rcWork.top + (workH - winH) / 2;
        if (posX < mi.rcWork.left) posX = mi.rcWork.left;
        if (posY < mi.rcWork.top)  posY = mi.rcWork.top;

        SetWindowPos(h, HWND_NOTOPMOST, posX, posY, winW, winH, SWP_FRAMECHANGED | SWP_SHOWWINDOW);
        // Read back OS-granted client area in case mixed-DPI clamping resized the window.
        RECT actualRc = {};
        if (GetClientRect(h, &actualRc) && actualRc.right > actualRc.left && actualRc.bottom > actualRc.top) {
            clientW_ = static_cast<int>(actualRc.right - actualRc.left);
            clientH_ = static_cast<int>(actualRc.bottom - actualRc.top);
        } else {
            clientW_ = reqW;
            clientH_ = reqH;
        }
        if (presenter_) presenter_->Resize(clientW_, clientH_);
        LogInfo("Switched to Windowed Mode (%dx%d)", clientW_, clientH_);
    }
}

void Win32Platform::Shutdown() noexcept {
    RestoreExclusiveDisplayMode();
    if (presenter_) {
        presenter_->Shutdown();
        presenter_ = nullptr;
    }
    if (hwnd_ && hdc_) {
        ReleaseDC(static_cast<HWND>(hwnd_), static_cast<HDC>(hdc_));
    }
    if (hwnd_) {
        DestroyWindow(static_cast<HWND>(hwnd_));
    }
    if (waitTimer_) {
        CloseHandle(static_cast<HANDLE>(waitTimer_));
        waitTimer_ = nullptr;
    }
    if (timerPeriod_) {
        timeEndPeriod(1);
        timerPeriod_ = false;
    }
    hwnd_ = nullptr;
    hdc_  = nullptr;
    g_platformInstance = nullptr;
}

bool Win32Platform::PollEvents() noexcept {
    MSG msg;
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        if (msg.message == WM_QUIT) {
            running_ = false;
            break;
        }
        // Game handles raw VK_KEYDOWN only (zero WM_CHAR usage); skip TranslateMessage to avoid IME interception.
        DispatchMessageW(&msg);
    }
    return running_;
}

uint16_t Win32Platform::SampleActionHeld(const KeyBindings& keys) const noexcept {
    uint16_t mask = 0;
    for (int a = 0; a < ACT_COUNT; ++a) {
        uint16_t k1 = keys.primary[a];
        uint16_t k2 = keys.secondary[a];
        bool down = false;
        if (k1 < 256 && keyDown_[k1]) down = true;
        if (k2 < 256 && keyDown_[k2]) down = true;
        if (k1 == VK_SHIFT || k2 == VK_SHIFT) {
            if (keyDown_[VK_LSHIFT] || keyDown_[VK_RSHIFT]) down = true;
        }
        if (down) mask |= static_cast<uint16_t>(1u << a);
    }

    // XInput Gamepad support (plug-and-play controller 0, gated on foreground focus & throttled to 1 Hz when disconnected)
    const bool allowGamepad = hasFocus_ && !minimized_;
    if (!allowGamepad) {
        prevXinputButtons_ = 0;
    } else if (xinputConnected_ || xinputRetryCounter_ == 0) {
        XINPUT_STATE xs = {};
        if (XInputGetState(0, &xs) == ERROR_SUCCESS) {
            xinputConnected_ = true;
            const WORD b = xs.Gamepad.wButtons;
            const WORD pressed = static_cast<WORD>(b & ~prevXinputButtons_);
            prevXinputButtons_ = b;
            if ((b & XINPUT_GAMEPAD_DPAD_LEFT)  || xs.Gamepad.sThumbLX < -12000) mask |= (1u << ACT_LEFT);
            if ((b & XINPUT_GAMEPAD_DPAD_RIGHT) || xs.Gamepad.sThumbLX >  12000) mask |= (1u << ACT_RIGHT);
            if ((b & XINPUT_GAMEPAD_DPAD_UP)    || xs.Gamepad.sThumbLY >  12000) mask |= (1u << ACT_UP);
            if ((b & XINPUT_GAMEPAD_DPAD_DOWN)  || xs.Gamepad.sThumbLY < -12000) mask |= (1u << ACT_DOWN);
            if (b & XINPUT_GAMEPAD_A)                                            mask |= (1u << ACT_JUMP);
            if (b & XINPUT_GAMEPAD_B)                                            mask |= (1u << ACT_RUN);
            if (b & XINPUT_GAMEPAD_X)                                            mask |= (1u << ACT_SHOOT);
            if (b & (XINPUT_GAMEPAD_Y | XINPUT_GAMEPAD_RIGHT_SHOULDER))          mask |= (1u << ACT_FLIP);
            if (b & XINPUT_GAMEPAD_LEFT_SHOULDER)                                mask |= (1u << ACT_SWITCH_ROLE);
            if (b & XINPUT_GAMEPAD_START)                                        mask |= (1u << ACT_PAUSE);
            if (pressed & XINPUT_GAMEPAD_A)                                      confirmQueued_ = true;
            if (pressed & (XINPUT_GAMEPAD_B | XINPUT_GAMEPAD_BACK))              cancelQueued_  = true;
        } else {
            xinputConnected_ = false;
            xinputRetryCounter_ = 60;
            prevXinputButtons_ = 0;
        }
    } else {
        --xinputRetryCounter_;
    }

    return mask;
}

bool Win32Platform::ConsumeDebugToggle() noexcept      { bool v = debugToggleQueued_;      debugToggleQueued_      = false; return v; }
bool Win32Platform::ConsumeMuteToggle() noexcept       { bool v = muteToggleQueued_;       muteToggleQueued_       = false; return v; }
bool Win32Platform::ConsumeLangToggle() noexcept       { bool v = langToggleQueued_;       langToggleQueued_       = false; return v; }
bool Win32Platform::ConsumeFullscreenToggle() noexcept { bool v = fullscreenToggleQueued_; fullscreenToggleQueued_ = false; return v; }
bool Win32Platform::ConsumeGuideShortcut() noexcept    { bool v = guideShortcutQueued_;    guideShortcutQueued_    = false; return v; }
bool Win32Platform::ConsumeConfirm() noexcept          { bool v = confirmQueued_;          confirmQueued_          = false; return v; }
bool Win32Platform::ConsumeCancel() noexcept           { bool v = cancelQueued_;           cancelQueued_           = false; return v; }
bool Win32Platform::IsPointerHeld() const noexcept     { return pointerHeld_; }
bool Win32Platform::ConsumePointerClick() noexcept     { bool v = pointerClickQueued_;     pointerClickQueued_     = false; return v; }
int8_t Win32Platform::ConsumeDirectRolePick() noexcept { int8_t v = directRoleQueued_;     directRoleQueued_       = -1;    return v; }
int  Win32Platform::ConsumeLastKeyDown() noexcept      { int  v = lastKeyDown_;            lastKeyDown_            = 0;     return v; }

void Win32Platform::Present(const uint32_t* framebuffer, const UiOverlay* ui, int fbW, int fbH) noexcept {
    if (!presenter_ || !framebuffer || minimized_) return;
    presenter_->Present(framebuffer, ui, fbW, fbH);
}

bool Win32Platform::RenderSnapshot1080pBmp(const char* outBmpPath, const uint32_t* framebuffer, const UiOverlay* ui) noexcept {
    if (!outBmpPath || !framebuffer) return false;
    constexpr int W = 1920;
    constexpr int H = 1080;

    HDC screenDC = GetDC(nullptr);
    HDC memDC = CreateCompatibleDC(screenDC);
    ReleaseDC(nullptr, screenDC);
    if (!memDC) return false;

    BITMAPINFO bmi = {};
    bmi.bmiHeader.biSize        = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth       = W;
    bmi.bmiHeader.biHeight      = -H;
    bmi.bmiHeader.biPlanes      = 1;
    bmi.bmiHeader.biBitCount    = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HBITMAP bmp = CreateDIBSection(memDC, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!bmp || !bits) {
        DeleteDC(memDC);
        return false;
    }
    HGDIOBJ oldBmp = SelectObject(memDC, bmp);

    if (!BlitFramebufferIntegerScale(static_cast<uint32_t*>(bits), W, H, 0, 0, W, H, framebuffer, LOGIC_W, LOGIC_H)) {
        BITMAPINFO srcBmi = {};
        srcBmi.bmiHeader.biSize        = sizeof(BITMAPINFOHEADER);
        srcBmi.bmiHeader.biWidth       = LOGIC_W;
        srcBmi.bmiHeader.biHeight      = -LOGIC_H;
        srcBmi.bmiHeader.biPlanes      = 1;
        srcBmi.bmiHeader.biBitCount    = 32;
        srcBmi.bmiHeader.biCompression = BI_RGB;

        SetStretchBltMode(memDC, COLORONCOLOR);
        StretchDIBits(memDC, 0, 0, W, H, 0, 0, LOGIC_W, LOGIC_H, framebuffer, &srcBmi, DIB_RGB_COLORS, SRCCOPY);
    }

    if (ui && ui->count > 0) {
        HFONT fnt[6] = {};
        CreateScaledFonts(fnt, H);
        RenderUiOverlayGdi(memDC, static_cast<uint32_t*>(bits), W, H, 0, 0, W, H, fnt, *ui);
        for (int i = 0; i < 6; ++i) DeleteObject(fnt[i]);
    }
    GdiFlush();

    wchar_t wOutBmp[520] = {};
    FILE* f = (PathToWide(outBmpPath, wOutBmp, 520) > 0) ? _wfopen(wOutBmp, L"wb") : nullptr;
    bool ok = false;
    if (f) {
        constexpr uint32_t rowBytes = W * 3;
        constexpr uint32_t imgBytes = rowBytes * H;
        constexpr uint32_t fileSz   = 54u + imgBytes;
        uint8_t hdr[54] = {};
        hdr[0] = 'B'; hdr[1] = 'M';
        std::memcpy(hdr + 2, &fileSz, 4);
        uint32_t off = 54u; std::memcpy(hdr + 10, &off, 4);
        uint32_t biSz = 40u; std::memcpy(hdr + 14, &biSz, 4);
        int32_t bw = W, bh = H;
        std::memcpy(hdr + 18, &bw, 4);
        std::memcpy(hdr + 22, &bh, 4);
        uint16_t planes = 1, bpp = 24;
        std::memcpy(hdr + 26, &planes, 2);
        std::memcpy(hdr + 28, &bpp, 2);

        bool writeOk = (std::fwrite(hdr, 1, 54, f) == 54);
        static uint8_t rowBuf[W * 3];
        const uint32_t* px = static_cast<const uint32_t*>(bits);
        for (int y = H - 1; writeOk && y >= 0; --y) {
            const uint32_t* srow = px + y * W;
            for (int x = 0; x < W; ++x) {
                uint32_t c = srow[x];
                rowBuf[x * 3 + 0] = static_cast<uint8_t>(c & 0xFFu);
                rowBuf[x * 3 + 1] = static_cast<uint8_t>((c >> 8) & 0xFFu);
                rowBuf[x * 3 + 2] = static_cast<uint8_t>((c >> 16) & 0xFFu);
            }
            if (std::fwrite(rowBuf, 1, rowBytes, f) != rowBytes) writeOk = false;
        }
        if (writeOk && (std::ferror(f) != 0 || std::fflush(f) != 0)) writeOk = false;
        if (std::fclose(f) != 0) writeOk = false;
        if (!writeOk) {
            DeleteFileW(wOutBmp);
        }
        ok = writeOk;
    }

    SelectObject(memDC, oldBmp);
    DeleteObject(bmp);
    DeleteDC(memDC);
    return ok;
}

double Win32Platform::NowSeconds() const noexcept {
    LARGE_INTEGER now;
    QueryPerformanceCounter(&now);
    return static_cast<double>(now.QuadPart) / static_cast<double>(qpcFreq_);
}

void Win32Platform::PaceFrame60Hz(double frameStartSec) const noexcept {
    constexpr double TARGET_SEC = FIXED_DT_D; // 16.6667 ms
    double elapsed = NowSeconds() - frameStartSec;
    if (presenter_ && presenter_->HasHardwareVsync() && elapsed >= 0.012) {
        return; // Hardware VSync already paced this frame cleanly.
    }
    double remain = TARGET_SEC - elapsed;
    if (waitTimer_ && remain > 0.0006) {
        // High-resolution waitable timer (~0.5ms granularity) shrinks busy-spin tail from ~2.0ms to ~0.4ms.
        LARGE_INTEGER due;
        due.QuadPart = -static_cast<LONGLONG>((remain - 0.0004) * 1e7);
        if (due.QuadPart < 0 && SetWaitableTimer(static_cast<HANDLE>(waitTimer_), &due, 0, nullptr, nullptr, FALSE)) {
            WaitForSingleObject(static_cast<HANDLE>(waitTimer_), 25);
        }
    } else if (remain > 0.002) {
        Sleep(static_cast<DWORD>((remain - 0.0015) * 1000.0));
    }
    while ((NowSeconds() - frameStartSec) < TARGET_SEC) {
        YieldProcessor();
    }
}

void Win32Platform::SleepMs(uint32_t ms) const noexcept {
    Sleep(ms);
}

bool Win32Platform::ResolveAssetPath(const char* relPath, char* outPath, size_t outCap) noexcept {
    if (!relPath || !relPath[0] || !outPath || outCap < 16) return false;

    // Normalize '/' -> '\\' into a stack buffer (zero heap alloc)
    char normRel[kUtf8PathCap] = {};
    size_t len = 0;
    for (; relPath[len]; ++len) {
        if (len + 1 >= sizeof(normRel)) return false;
        normRel[len] = (relPath[len] == '/') ? '\\' : relPath[len];
    }
    normRel[len] = '\0';

    auto canonicalizeOut = [&](const char* candidate) -> bool {
        wchar_t wCand[560] = {};
        wchar_t wFull[560] = {};
        if (PathToWide(candidate, wCand, 560) > 0) {
            DWORD n = GetFullPathNameW(wCand, 560, wFull, nullptr);
            if (n > 0 && n < 560) {
                char fullUtf8[kUtf8PathCap] = {};
                if (WideToUtf8(wFull, fullUtf8, sizeof(fullUtf8)) > 0) {
                    size_t fullLen = std::strlen(fullUtf8);
                    if (fullLen < outCap) {
                        std::memcpy(outPath, fullUtf8, fullLen + 1);
                        return true;
                    }
                    return false;
                }
            }
        }
        size_t candLen = std::strlen(candidate);
        if (candLen >= outCap) return false;
        std::memcpy(outPath, candidate, candLen + 1);
        return true;
    };

    // 0. If caller already provided an absolute path, verify directly.
    bool isAbsolute = ((normRel[0] != '\0' && normRel[1] == ':') ||
                       (normRel[0] == '\\' && normRel[1] == '\\'));
    if (isAbsolute) {
        if (IsExistingRegularFile(normRel)) return canonicalizeOut(normRel);
        LogErr("ResolveAssetPath: absolute path '%s' does not exist", normRel);
        return false;
    }

    // 1. Resolve relative to executable directory first.
    char exeDir[kUtf8PathCap] = {};
    wchar_t wExe[520] = {};
    DWORD nExe = GetModuleFileNameW(nullptr, wExe, 520);
    if (nExe > 0 && nExe < 520) {
        wchar_t* slash = std::wcsrchr(wExe, L'\\');
        if (slash) *slash = L'\0';
        if (WideToUtf8(wExe, exeDir, sizeof(exeDir)) > 0) {
            const char* prefixes[4] = {"", "\\..", "\\..\\..", "\\..\\..\\.."};
            char cand[kUtf8PathCap] = {};
            for (int i = 0; i < 4; ++i) {
                int cn = std::snprintf(cand, sizeof(cand), "%s%s\\%s", exeDir, prefixes[i], normRel);
                if (cn > 0 && static_cast<size_t>(cn) < sizeof(cand) && IsExistingRegularFile(cand)) {
                    return canonicalizeOut(cand);
                }
            }
        }
    }

    // 2. Fallback: check current working directory.
    if (IsExistingRegularFile(normRel) && canonicalizeOut(normRel)) {
        LogWarn("ResolveAssetPath: '%s' not found relative to exe '%s'; falling back to CWD '%s'",
                relPath, exeDir, outPath);
        return true;
    }

    LogErr("ResolveAssetPath could not locate '%s' (checked exe-dir '%s' and CWD)", relPath, exeDir);
    return false;
}

bool Win32Platform::WriteSaveDataAt(const char* savePath, const SaveData& save) noexcept {
    if (!savePath || !savePath[0]) return false;
    DWORD err = 0;
    if (!AtomicWriteFileRaw(savePath, &save, sizeof(SaveData), &err)) {
        LogErr("Atomic save write failed for '%s' (Win32 error %lu)", savePath, static_cast<unsigned long>(err));
        return false;
    }
    LogInfo("Saved v%u data atomically to '%s' (%zu bytes)", save.version, savePath, sizeof(SaveData));
    return true;
}

static bool LoadSaveDataAtImpl(
    const char* savePath,
    SaveData& outSave,
    SaveLoadStatus* outStatus,
    uint32_t* outFromVersion,
    bool allowAppDataFallback
) noexcept {
    outSave.SetDefaults();
    if (outStatus)      *outStatus      = SAVE_LOAD_NOT_FOUND;
    if (outFromVersion) *outFromVersion = 0u;

    if (!savePath || !savePath[0]) {
        LogInfo("No existing save at '(null)'; using fresh defaults (v%u, Chinese default)", SaveData::CURRENT_VERSION);
        return false;
    }

    wchar_t wSavePath[560] = {};
    if (PathToWide(savePath, wSavePath, 560) <= 0) {
        if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
        return false;
    }

    DWORD attr = GetFileAttributesW(wSavePath);
    if (attr == INVALID_FILE_ATTRIBUTES) {
        DWORD attrErr = GetLastError();
        if (attrErr == ERROR_FILE_NOT_FOUND || attrErr == ERROR_PATH_NOT_FOUND) {
            LogInfo("No existing save at '%s'; using fresh defaults (v%u, Chinese default)",
                    savePath, SaveData::CURRENT_VERSION);
            return false;
        }
        if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
        LogErr("Failed to stat save '%s' (Win32 error %lu); keeping defaults without overwriting save",
               savePath, static_cast<unsigned long>(attrErr));
        return false;
    }
    if ((attr & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
        LogErr("Save path '%s' is a directory; refusing to overwrite", savePath);
        return false;
    }

    HANDLE hFile = CreateFileW(
        wSavePath,
        GENERIC_READ,
        FILE_SHARE_READ,
        nullptr,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        nullptr
    );
    if (hFile == INVALID_HANDLE_VALUE) {
        DWORD openErr = GetLastError();
        if (openErr == ERROR_FILE_NOT_FOUND || openErr == ERROR_PATH_NOT_FOUND) {
            LogInfo("Save '%s' vanished before open (Win32 error %lu); using defaults",
                    savePath, static_cast<unsigned long>(openErr));
            if (outStatus) *outStatus = SAVE_LOAD_NOT_FOUND;
        } else {
            LogWarn("Failed to open save '%s' for reading (Win32 error %lu; access denied or locked); using defaults without marking corrupt",
                    savePath, static_cast<unsigned long>(openErr));
            if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
        }
        return false;
    }

    LARGE_INTEGER liSize = {};
    if (!GetFileSizeEx(hFile, &liSize)) {
        DWORD szErr = GetLastError();
        CloseHandle(hFile);
        LogWarn("Failed to query save '%s' size (Win32 error %lu); using defaults without marking corrupt",
                savePath, static_cast<unsigned long>(szErr));
        if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
        return false;
    }
    if (liSize.QuadPart <= 0 || liSize.QuadPart > 512) {
        CloseHandle(hFile);
        char bakPath[kUtf8PathCap] = {};
        DWORD bakErr = 0;
        if (BackupCorruptSaveWin32(savePath, bakPath, sizeof(bakPath), &bakErr, allowAppDataFallback)) {
            LogWarn("Save '%s' has invalid size (%lld bytes); backed up to '%s' and resetting to defaults",
                    savePath, static_cast<long long>(liSize.QuadPart), bakPath);
        } else {
            LogWarn("Save '%s' has invalid size (%lld bytes); backup failed (err=%lu), resetting to defaults",
                    savePath, static_cast<long long>(liSize.QuadPart), static_cast<unsigned long>(bakErr));
        }
        if (outStatus) *outStatus = SAVE_LOAD_RESET_CORRUPT;
        return false;
    }

    uint8_t raw[512] = {};
    DWORD bytesRead = 0;
    BOOL readOk = ReadFile(hFile, raw, static_cast<DWORD>(liSize.QuadPart), &bytesRead, nullptr);
    DWORD readErr = readOk ? 0u : GetLastError();
    CloseHandle(hFile);

    if (!readOk) {
        LogWarn("Save '%s' I/O read failed (Win32 error %lu); using defaults without marking corrupt",
                savePath, static_cast<unsigned long>(readErr));
        if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
        return false;
    }
    if (bytesRead < sizeof(SaveHeader)) {
        char bakPath[kUtf8PathCap] = {};
        DWORD bakErr = 0;
        if (BackupCorruptSaveWin32(savePath, bakPath, sizeof(bakPath), &bakErr, allowAppDataFallback)) {
            LogWarn("Save '%s' truncated header (%lu bytes); backed up to '%s' and resetting to defaults",
                    savePath, static_cast<unsigned long>(bytesRead), bakPath);
        } else {
            LogWarn("Save '%s' truncated header (%lu bytes); backup failed (err=%lu), resetting to defaults",
                    savePath, static_cast<unsigned long>(bytesRead), static_cast<unsigned long>(bakErr));
        }
        if (outStatus) *outStatus = SAVE_LOAD_RESET_CORRUPT;
        return false;
    }

    SaveHeader hdr = {};
    std::memcpy(&hdr, raw, sizeof(SaveHeader));
    if (outFromVersion) *outFromVersion = hdr.version;

    // 1. Native current version (v3)
    if (hdr.magic == SaveData::MAGIC && hdr.version == SaveData::CURRENT_VERSION && bytesRead == sizeof(SaveData)) {
        SaveData tmp;
        std::memcpy(&tmp, raw, sizeof(SaveData));
        tmp.Sanitize();
        outSave = tmp;
        if (outStatus) *outStatus = SAVE_LOAD_OK;
        LogInfo("Loaded save v%u from '%s' (lang=%u, mode=%u)", tmp.version, savePath, tmp.lang, tmp.displayMode);
        return true;
    }

    // 2. Migrate legacy v2 -> v3.
    if (hdr.magic == SaveData::MAGIC && hdr.version == 2u) {
        bool migrated = false;
        if (bytesRead == sizeof(SaveDataV2)) {
            SaveDataV2 oldV2 = {};
            std::memcpy(&oldV2, raw, sizeof(SaveDataV2));
            MigrateSaveV2ToV3(oldV2, outSave);
            migrated = true;
        } else if (bytesRead == sizeof(SaveData)) {
            SaveData tmp;
            std::memcpy(&tmp, raw, sizeof(SaveData));
            tmp.Sanitize();
            outSave = tmp;
            migrated = true;
        }
        if (migrated) {
            if (outStatus) *outStatus = SAVE_LOAD_MIGRATED;
            LogInfo("Migrated legacy v2 save '%s' (%lu bytes) -> v%u (all progress & keys preserved!)",
                    savePath, static_cast<unsigned long>(bytesRead), SaveData::CURRENT_VERSION);
            if (!Win32Platform::WriteSaveDataAt(savePath, outSave) && allowAppDataFallback) {
                char appPath[kUtf8PathCap] = {};
                if (GetAppDataSiblingPath("dino_save.dat", appPath, sizeof(appPath), true)) {
                    Win32Platform::WriteSaveDataAt(appPath, outSave);
                }
            }
            return true;
        }
    }

    // 3. Migrate legacy v1 -> v3.
    if (hdr.magic == SaveData::MAGIC && hdr.version == 1u) {
        bool migrated = false;
        if (bytesRead == sizeof(SaveDataV1)) {
            SaveDataV1 oldV1 = {};
            std::memcpy(&oldV1, raw, sizeof(SaveDataV1));
            MigrateSaveV1ToV3(oldV1, outSave);
            migrated = true;
        } else if (bytesRead == sizeof(SaveDataV2)) {
            SaveDataV2 oldV2 = {};
            std::memcpy(&oldV2, raw, sizeof(SaveDataV2));
            MigrateSaveV2ToV3(oldV2, outSave);
            migrated = true;
        } else if (bytesRead == sizeof(SaveData)) {
            SaveData tmp;
            std::memcpy(&tmp, raw, sizeof(SaveData));
            tmp.Sanitize();
            outSave = tmp;
            migrated = true;
        }
        if (migrated) {
            if (outStatus) *outStatus = SAVE_LOAD_MIGRATED;
            LogInfo("Migrated legacy v1 save '%s' (%lu bytes) -> v%u (all progress & keys preserved!)",
                    savePath, static_cast<unsigned long>(bytesRead), SaveData::CURRENT_VERSION);
            if (!Win32Platform::WriteSaveDataAt(savePath, outSave) && allowAppDataFallback) {
                char appPath[kUtf8PathCap] = {};
                if (GetAppDataSiblingPath("dino_save.dat", appPath, sizeof(appPath), true)) {
                    Win32Platform::WriteSaveDataAt(appPath, outSave);
                }
            }
            return true;
        }
    }

    // 4. Corrupt or unsupported version: back up as .bak and reset.
    char bakPath[kUtf8PathCap] = {};
    DWORD bakErr = 0;
    if (BackupCorruptSaveWin32(savePath, bakPath, sizeof(bakPath), &bakErr, allowAppDataFallback)) {
        LogWarn("Incompatible/corrupt save '%s' (bytes=%lu, magic=0x%08X, ver=%u, current=%u); backed up to '%s' and reset to defaults",
                savePath, static_cast<unsigned long>(bytesRead), hdr.magic, hdr.version, SaveData::CURRENT_VERSION, bakPath);
    } else {
        LogWarn("Incompatible/corrupt save '%s' (bytes=%lu, magic=0x%08X, ver=%u, current=%u); backup failed (err=%lu), reset to defaults",
                savePath, static_cast<unsigned long>(bytesRead), hdr.magic, hdr.version, SaveData::CURRENT_VERSION, static_cast<unsigned long>(bakErr));
    }
    if (outStatus) *outStatus = SAVE_LOAD_RESET_CORRUPT;
    return false;
}

bool Win32Platform::LoadSaveDataAt(
    const char* savePath,
    SaveData& outSave,
    SaveLoadStatus* outStatus,
    uint32_t* outFromVersion
) noexcept {
    // Explicit path API must never write or back up to global %LOCALAPPDATA%.
    return LoadSaveDataAtImpl(savePath, outSave, outStatus, outFromVersion, false);
}

bool Win32Platform::LoadSaveData(SaveData& outSave, SaveLoadStatus* outStatus, uint32_t* outFromVersion) noexcept {
    char exeSave[kUtf8PathCap] = {};
    char appSave[kUtf8PathCap] = {};
    bool hasExePath = GetExeSiblingPath("dino_save.dat", exeSave, sizeof(exeSave));
    bool hasAppPath = GetAppDataSiblingPath("dino_save.dat", appSave, sizeof(appSave), false);

    uint64_t exeTime = 0, appTime = 0;
    DWORD exeErr = ERROR_SUCCESS, appErr = ERROR_SUCCESS;
    bool hasExe = hasExePath && GetFileLastWriteTime64(exeSave, exeTime, &exeErr);
    bool hasApp = hasAppPath && GetFileLastWriteTime64(appSave, appTime, &appErr);

    if (hasExe && hasApp) {
        const bool appFirst = (appTime > exeTime);
        const char* firstPath  = appFirst ? appSave : exeSave;
        const char* secondPath = appFirst ? exeSave : appSave;
        SaveLoadStatus firstStatus = SAVE_LOAD_NOT_FOUND;
        uint32_t firstVer = 0u;
        if (LoadSaveDataAtImpl(firstPath, outSave, &firstStatus, &firstVer, !appFirst)) {
            if (outStatus) *outStatus = firstStatus;
            if (outFromVersion) *outFromVersion = firstVer;
            return true;
        }
        SaveLoadStatus secondStatus = SAVE_LOAD_NOT_FOUND;
        uint32_t secondVer = 0u;
        if (LoadSaveDataAtImpl(secondPath, outSave, &secondStatus, &secondVer, appFirst)) {
            LogWarn("Primary save '%s' failed (status=%u); seamlessly recovered healthy sibling save '%s'",
                    firstPath, static_cast<unsigned>(firstStatus), secondPath);
            if (outStatus) *outStatus = secondStatus;
            if (outFromVersion) *outFromVersion = secondVer;
            return true;
        }
        outSave.SetDefaults();
        if (outStatus) *outStatus = firstStatus;
        if (outFromVersion) *outFromVersion = firstVer;
        return false;
    }
    if (hasExe) return LoadSaveDataAtImpl(exeSave, outSave, outStatus, outFromVersion, true);
    if (hasApp) return LoadSaveDataAtImpl(appSave, outSave, outStatus, outFromVersion, false);

    auto isIoStatErr = [](DWORD err) noexcept -> bool {
        return err != ERROR_SUCCESS && err != ERROR_FILE_NOT_FOUND && err != ERROR_PATH_NOT_FOUND;
    };
    outSave.SetDefaults();
    if ((hasExePath && isIoStatErr(exeErr)) || (hasAppPath && isIoStatErr(appErr))) {
        if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
        if (outFromVersion) *outFromVersion = 0u;
        LogErr("Save stat I/O error (exeErr=%lu, appErr=%lu); preserving defaults without overwriting save",
               static_cast<unsigned long>(exeErr), static_cast<unsigned long>(appErr));
        return false;
    }
    if (outStatus)      *outStatus      = SAVE_LOAD_NOT_FOUND;
    if (outFromVersion) *outFromVersion = 0u;
    LogInfo("No existing save in '%s' or LocalAppData; using fresh defaults (v%u, Chinese default)",
            exeSave, SaveData::CURRENT_VERSION);
    return false;
}

bool Win32Platform::WriteSaveData(const SaveData& save) noexcept {
    char exeSave[kUtf8PathCap] = {};
    bool hasExePath = GetExeSiblingPath("dino_save.dat", exeSave, sizeof(exeSave));

    DWORD errExe = 0;
    if (hasExePath) {
        // Retry briefly on transient sharing/lock violations (e.g. antivirus scan) instead of forking saves.
        for (int attempt = 0; attempt < 3; ++attempt) {
            if (AtomicWriteFileRaw(exeSave, &save, sizeof(SaveData), &errExe)) {
                LogInfo("Saved v%u data atomically to '%s' (%zu bytes)", save.version, exeSave, sizeof(SaveData));
                return true;
            }
            if (errExe != ERROR_SHARING_VIOLATION && errExe != ERROR_LOCK_VIOLATION) break;
            Sleep(15);
        }
        if (errExe == ERROR_SHARING_VIOLATION || errExe == ERROR_LOCK_VIOLATION) {
            LogWarn("Atomic save to '%s' failed after retries due to transient lock (Win32 error %lu); avoiding AppData split",
                    exeSave, static_cast<unsigned long>(errExe));
            return false;
        }
    }

    // Fall back to %LOCALAPPDATA%\DinoAdventure\dino_save.dat only when exe directory is not writable.
    LogWarn("Atomic save to exe dir '%s' failed (Win32 error %lu); trying %%LOCALAPPDATA%%\\DinoAdventure fallback",
            exeSave, static_cast<unsigned long>(errExe));

    char appSave[kUtf8PathCap] = {};
    if (GetAppDataSiblingPath("dino_save.dat", appSave, sizeof(appSave), true)) {
        DWORD errApp = 0;
        if (AtomicWriteFileRaw(appSave, &save, sizeof(SaveData), &errApp)) {
            LogInfo("Saved v%u data atomically to AppData fallback '%s' (%zu bytes)",
                    save.version, appSave, sizeof(SaveData));
            return true;
        }
        LogErr("Atomic save fallback '%s' ALSO failed (Win32 error %lu)", appSave, static_cast<unsigned long>(errApp));
    } else {
        LogErr("Could not resolve %%LOCALAPPDATA%% for save fallback (exe dir error %lu)", static_cast<unsigned long>(errExe));
    }
    return false;
}

const char* Win32Platform::VkToShortName(uint16_t vk) noexcept {
    static constexpr char kLetters[26][2] = {
        "A","B","C","D","E","F","G","H","I","J","K","L","M",
        "N","O","P","Q","R","S","T","U","V","W","X","Y","Z"
    };
    static constexpr char kDigits[10][2] = {
        "0","1","2","3","4","5","6","7","8","9"
    };
    if (vk >= 'A' && vk <= 'Z') return kLetters[vk - 'A'];
    if (vk >= '0' && vk <= '9') return kDigits[vk - '0'];
    switch (vk) {
        case VK_SPACE:   return "SPACE";
        case VK_SHIFT:
        case VK_LSHIFT:
        case VK_RSHIFT:  return "SHIFT";
        case VK_CONTROL: return "CTRL";
        case VK_ESCAPE:  return "ESC";
        case VK_RETURN:  return "ENTER";
        case VK_LEFT:    return "LEFT";
        case VK_RIGHT:   return "RIGHT";
        case VK_UP:      return "UP";
        case VK_DOWN:    return "DOWN";
        case VK_TAB:     return "TAB";
        default:         return "KEY";
    }
}

void Win32Platform::ShowErrorBox(const char* utf8Title, const char* utf8Message) noexcept {
    wchar_t wTitle[128] = L"Error";
    wchar_t wMsg[512]   = L"Startup error.";
    Utf8ToWide(utf8Title, wTitle, 128);
    Utf8ToWide(utf8Message, wMsg, 512);
    MessageBoxW(nullptr, wMsg, wTitle, MB_OK | MB_ICONERROR);
}

IPlatform& GetDefaultPlatform() noexcept {
    return g_defaultWin32Platform;
}

namespace PlatformFS {
bool ResolveAssetPath(const char* relPath, char* outPath, size_t outCap) noexcept {
    return Win32Platform::ResolveAssetPath(relPath, outPath, outCap);
}
void InitSessionLogger() noexcept {
    Win32Platform::InitSessionLogger();
}
bool LoadSaveData(SaveData& outSave, SaveLoadStatus* outStatus, uint32_t* outFromVersion) noexcept {
    return Win32Platform::LoadSaveData(outSave, outStatus, outFromVersion);
}
bool WriteSaveData(const SaveData& save) noexcept {
    return Win32Platform::WriteSaveData(save);
}
bool LoadSaveDataAt(const char* savePath, SaveData& outSave, SaveLoadStatus* outStatus, uint32_t* outFromVersion) noexcept {
    return Win32Platform::LoadSaveDataAt(savePath, outSave, outStatus, outFromVersion);
}
bool WriteSaveDataAt(const char* savePath, const SaveData& save) noexcept {
    return Win32Platform::WriteSaveDataAt(savePath, save);
}
const char* VkToShortName(uint16_t vk) noexcept {
    return Win32Platform::VkToShortName(vk);
}
void ShowErrorBox(const char* utf8Title, const char* utf8Message) noexcept {
    Win32Platform::ShowErrorBox(utf8Title, utf8Message);
}
bool RenderSnapshot1080pBmp(const char* outBmpPath, const uint32_t* framebuffer, const UiOverlay* ui) noexcept {
    return Win32Platform::RenderSnapshot1080pBmp(outBmpPath, framebuffer, ui);
}
} // namespace PlatformFS

#endif // _WIN32

} // namespace dino
