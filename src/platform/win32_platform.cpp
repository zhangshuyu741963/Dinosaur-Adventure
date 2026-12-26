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
}

void FillSolidRectGdi(HDC dc, int x, int y, int w, int h, uint32_t col) noexcept {
    if (w <= 0 || h <= 0) return;
    RECT r = {x, y, x + w, y + h};
    HBRUSH br = CreateSolidBrush(ToColorRef(col));
    FillRect(dc, &r, br);
    DeleteObject(br);
}

void DrawOutlineRectGdi(HDC dc, int x, int y, int w, int h, int thick, uint32_t col) noexcept {
    if (w <= 0 || h <= 0 || thick <= 0) return;
    HBRUSH br = CreateSolidBrush(ToColorRef(col));
    RECT rTop = {x, y, x + w, y + thick};
    RECT rBot = {x, y + h - thick, x + w, y + h};
    RECT rLft = {x, y, x + thick, y + h};
    RECT rRgt = {x + w - thick, y, x + w, y + h};
    FillRect(dc, &rTop, br);
    FillRect(dc, &rBot, br);
    FillRect(dc, &rLft, br);
    FillRect(dc, &rRgt, br);
    DeleteObject(br);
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
    const uint32_t bdrVal  = transparentAlphaMode ? (0xFF000000u | (borderRgb & 0x00FFFFFFu)) : (borderRgb & 0x00FFFFFFu);
    const uint32_t fillVal = transparentAlphaMode ? ((fa << 24) | (fillRgb & 0x00FFFFFFu)) : (fillRgb & 0x00FFFFFFu);
    const bool hasBdr  = (borderRgb != 0u && borderPx > 0);
    const bool hasFill = (fillRgb != 0u && fa > 0u);
    const bool directFill = transparentAlphaMode || (fa >= 255u);

    auto fillSpan = [&](uint32_t* row, int sx0, int sx1) noexcept {
        if (!hasFill || sx0 >= sx1) return;
        if (directFill) {
            for (int px = sx0; px < sx1; ++px) row[px] = fillVal;
        } else {
            for (int px = sx0; px < sx1; ++px) {
                uint32_t dst = row[px];
                uint32_t dr = ((dst >> 16) & 0xFFu) * invFa + fr * fa;
                uint32_t dg = ((dst >> 8)  & 0xFFu) * invFa + fg * fa;
                uint32_t db = ( dst        & 0xFFu) * invFa + fb * fa;
                row[px] = ((dr >> 8) << 16) | ((dg >> 8) << 8) | (db >> 8);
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

uint64_t HashUiOverlay(const UiOverlay& ui, int dstX, int dstY, int dstW, int dstH, int fbW, int fbH) noexcept {
    uint64_t h = 14695981039346656037ull;
    auto mix = [&](const void* data, size_t len) noexcept {
        const uint8_t* p = static_cast<const uint8_t*>(data);
        for (size_t i = 0; i < len; ++i) {
            h ^= static_cast<uint64_t>(p[i]);
            h *= 1099511628211ull;
        }
    };
    mix(&dstX, sizeof(dstX));
    mix(&dstY, sizeof(dstY));
    mix(&dstW, sizeof(dstW));
    mix(&dstH, sizeof(dstH));
    mix(&fbW, sizeof(fbW));
    mix(&fbH, sizeof(fbH));
    mix(&ui.count, sizeof(ui.count));
    for (int i = 0; i < ui.count; ++i) {
        const UiCmd& c = ui.cmds[i];
        mix(&c.type, sizeof(c.type));
        mix(&c.align, sizeof(c.align));
        mix(&c.shadow, sizeof(c.shadow));
        mix(&c.alphaHalf, sizeof(c.alphaHalf));
        mix(&c.anchorCenterX, sizeof(c.anchorCenterX));
        mix(&c.anchorBottom, sizeof(c.anchorBottom));
        mix(&c.scale, sizeof(c.scale));
        mix(&c.lineCount, sizeof(c.lineCount));
        mix(&c.style, sizeof(c.style));
        mix(&c.subY8, sizeof(c.subY8));
        mix(&c.x, sizeof(c.x));
        mix(&c.y, sizeof(c.y));
        mix(&c.w, sizeof(c.w));
        mix(&c.h, sizeof(c.h));
        mix(&c.fillCol, sizeof(c.fillCol));
        mix(&c.borderCol, sizeof(c.borderCol));
        mix(&c.textCol, sizeof(c.textCol));
        if (c.type == UI_CMD_TEXT) {
            mix(c.text, std::strlen(c.text));
        } else if (c.type == UI_CMD_AUTOBOX_LINES) {
            for (int k = 0; k < c.lineCount; ++k) {
                mix(&c.lines[k].color, sizeof(c.lines[k].color));
                mix(&c.lines[k].dotColor, sizeof(c.lines[k].dotColor));
                mix(&c.lines[k].scale, sizeof(c.lines[k].scale));
                mix(c.lines[k].text, std::strlen(c.lines[k].text));
            }
        }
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
    int* outDirtyY0 = nullptr,
    int* outDirtyY1 = nullptr,
    int* outDirtyX0 = nullptr,
    int* outDirtyX1 = nullptr
) noexcept {
    if (outDirtyY0) *outDirtyY0 = 0;
    if (outDirtyY1) *outDirtyY1 = 0;
    if (outDirtyX0) *outDirtyX0 = 0;
    if (outDirtyX1) *outDirtyX1 = 0;
    if (ui.count <= 0) return;

    const float sx = static_cast<float>(dstW) / static_cast<float>((fbW > 0) ? fbW : LOGIC_W);
    const float sy = static_cast<float>(dstH) / static_cast<float>((fbH > 0) ? fbH : LOGIC_H);
    const int borderPx = (sx >= 4.5f) ? 2 : 1;
    const int shadowOff = (sx >= 3.0f) ? 2 : 1;
    const int roundR = (sx >= 2.5f) ? 6 : 3;

    auto pickFont = [&](uint8_t scale, uint8_t style) noexcept -> HFONT {
        if (style == UI_STYLE_SERIF) {
            if (scale >= 3 && fonts[5]) return fonts[5];
            if (fonts[4]) return fonts[4];
        }
        uint8_t sc = (scale < 4) ? scale : 1;
        return fonts[sc];
    };

    SetBkMode(dc, TRANSPARENT);
    HGDIOBJ oldFont = SelectObject(dc, fonts[1]);

    auto mapX = [&](int lx) -> int { return dstX + static_cast<int>(lx * sx + 0.5f); };
    auto mapY = [&](int ly, uint8_t subY8 = 0) -> int {
        return dstY + static_cast<int>((static_cast<float>(ly) + static_cast<float>(subY8) * (1.0f / 256.0f)) * sy + 0.5f);
    };
    auto mapW = [&](int lw) -> int { return static_cast<int>(lw * sx + 0.5f); };
    auto mapH = [&](int lh) -> int { return static_cast<int>(lh * sy + 0.5f); };

    wchar_t wbuf[256];
    struct AlphaFillRect { int x0, y0, x1, y1; uint8_t alpha; };
    struct TextScanRect  { int x0, y0, x1, y1; };
    AlphaFillRect fillBoxes[64];
    int fillBoxCount = 0;
    TextScanRect textBoxes[64];
    int textBoxCount = 0;
    int dirtyX0 = bufW, dirtyX1 = 0;
    int dirtyY0 = bufH, dirtyY1 = 0;
    // In non-transparent mode (GdiPresenter / BMP snapshot), StretchDIBits just queued GDI ops on dc.
    bool gdiDirty = !transparentAlphaMode;
    auto markDirtyRect = [&](int x0, int y0, int x1, int y1) noexcept {
        int cx0 = (x0 - 2 < 0) ? 0 : (x0 - 2);
        int cy0 = (y0 - 2 < 0) ? 0 : (y0 - 2);
        int cx1 = (x1 + 2 > bufW) ? bufW : (x1 + 2);
        int cy1 = (y1 + 2 > bufH) ? bufH : (y1 + 2);
        if (cx0 < dirtyX0) dirtyX0 = cx0;
        if (cx1 > dirtyX1) dirtyX1 = cx1;
        if (cy0 < dirtyY0) dirtyY0 = cy0;
        if (cy1 > dirtyY1) dirtyY1 = cy1;
    };
    auto recordTextScan = [&](int x0, int y0, int x1, int y1) noexcept {
        int cx0 = (x0 - 2 < 0) ? 0 : (x0 - 2);
        int cy0 = (y0 - 2 < 0) ? 0 : (y0 - 2);
        int cx1 = (x1 + 2 > bufW) ? bufW : (x1 + 2);
        int cy1 = (y1 + 2 > bufH) ? bufH : (y1 + 2);
        if (cx1 > cx0 && cy1 > cy0) {
            markDirtyRect(cx0, cy0, cx1, cy1);
            if (textBoxCount < 64) textBoxes[textBoxCount++] = {cx0, cy0, cx1, cy1};
        }
    };
    auto recordFillAlpha = [&](int x, int y, int w, int h, uint8_t alpha) noexcept {
        if (fillBoxCount >= 64 || w <= 0 || h <= 0 || alpha == 0u) return;
        int x0 = (x < 0) ? 0 : x;
        int y0 = (y < 0) ? 0 : y;
        int x1 = (x + w > bufW) ? bufW : (x + w);
        int y1 = (y + h > bufH) ? bufH : (y + h);
        if (x1 > x0 && y1 > y0) fillBoxes[fillBoxCount++] = {x0, y0, x1, y1, alpha};
    };

    for (int i = 0; i < ui.count; ++i) {
        const UiCmd& c = ui.cmds[i];

        if (c.type == UI_CMD_BOX) {
            int rx = mapX(c.x), ry = mapY(c.y, c.subY8), rw = mapW(c.w), rh = mapH(c.h);
            markDirtyRect(rx, ry, rx + rw, ry + rh);
            int rRad = 0;
            if (c.style == UI_STYLE_ROUND) rRad = roundR;
            else if (c.style == UI_STYLE_PILL || c.style == UI_STYLE_GLASS) rRad = rh / 2;
            uint8_t fAlpha = c.alphaHalf ? 128u : ((c.style == UI_STYLE_GLASS) ? 214u : 255u);
            if (dibBits && (rRad > 0 || transparentAlphaMode || c.alphaHalf || c.style == UI_STYLE_GLASS)) {
                if (gdiDirty) { GdiFlush(); gdiDirty = false; }
                DrawRoundedBoxPixels(dibBits, bufW, bufH, rx, ry, rw, rh, rRad,
                                     c.fillCol, fAlpha, c.borderCol, borderPx, transparentAlphaMode);
                if (transparentAlphaMode && c.fillCol != 0u && fAlpha > 0u) {
                    int pad = (rRad > 1) ? (rRad / 2) : (c.borderCol != 0u ? borderPx : 0);
                    recordFillAlpha(rx + pad, ry + pad, rw - pad * 2, rh - pad * 2, fAlpha);
                }
            } else {
                if (c.fillCol != 0u) FillSolidRectGdi(dc, rx, ry, rw, rh, c.fillCol);
                if (c.borderCol != 0u) DrawOutlineRectGdi(dc, rx, ry, rw, rh, borderPx, c.borderCol);
                gdiDirty = true;
            }
        } else if (c.type == UI_CMD_TEXT) {
            int wlen = Utf8ToWide(c.text, wbuf, 256);
            if (wlen <= 0) continue;
            SelectObject(dc, pickFont(c.scale, c.style));

            int tx = mapX(c.x);
            int ty = mapY(c.y, c.subY8);
            int maxPxW = (c.w > 0) ? mapW(c.w) : (dstX + dstW - tx - 4);
            if (maxPxW < 24) maxPxW = 24;

            UINT dtFlags = DT_NOPREFIX | DT_WORDBREAK;
            if (c.align == UI_ALIGN_CENTER) dtFlags |= DT_CENTER;
            else if (c.align == UI_ALIGN_RIGHT) dtFlags |= DT_RIGHT;
            else dtFlags |= DT_LEFT;

            // Measure single-line text without explicit maxW so alignment anchors cleanly.
            RECT r = {tx, ty, tx + maxPxW, dstY + dstH - 2};
            if (c.w <= 0) {
                SIZE sz = {};
                GetTextExtentPoint32W(dc, wbuf, wlen, &sz);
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
                DrawTextW(dc, wbuf, wlen, &calc, DT_CALCRECT | DT_WORDBREAK | DT_NOPREFIX);
                r.bottom = ty + calc.bottom + 4;
            }

            if (c.shadow) {
                RECT rs = {r.left + shadowOff, r.top + shadowOff, r.right + shadowOff, r.bottom + shadowOff};
                SetTextColor(dc, RGB(12, 11, 10));
                DrawTextW(dc, wbuf, wlen, &rs, dtFlags);
            }
            SetTextColor(dc, ToColorRef(c.textCol));
            DrawTextW(dc, wbuf, wlen, &r, dtFlags);
            gdiDirty = true;
            recordTextScan(r.left, r.top, r.right + (c.shadow ? shadowOff : 0), r.bottom + (c.shadow ? shadowOff : 0));
        } else if (c.type == UI_CMD_AUTOBOX_LINES) {
            if (c.lineCount == 0) continue;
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
                const UiAutoLine& ln = c.lines[k];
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

            // Clamp inside viewport (minY takes precedence on small windows).
            int minX = dstX + 4;
            int maxX = dstX + dstW - boxW - 4;
            int minY = dstY + 4;
            int maxY = dstY + dstH - boxH - 4;
            if (bx > maxX) bx = maxX;
            if (bx < minX) bx = minX;
            if (by > maxY) by = maxY;
            if (by < minY) by = minY;
            markDirtyRect(bx, by, bx + boxW, by + boxH);
            recordTextScan(bx, by, bx + boxW, by + boxH);

            int panelR = (c.style == UI_STYLE_ROUND) ? roundR : 0;
            if (dibBits) {
                if (gdiDirty) { GdiFlush(); gdiDirty = false; }
                DrawRoundedBoxPixels(dibBits, bufW, bufH, bx, by, boxW, boxH, panelR,
                                     c.fillCol, 240u, c.borderCol, borderPx, transparentAlphaMode);
                if (transparentAlphaMode) {
                    int pad = (panelR > 1) ? (panelR / 2) : (c.borderCol != 0u ? borderPx : 0);
                    recordFillAlpha(bx + pad, by + pad, boxW - pad * 2, boxH - pad * 2, 240u);
                }
            } else {
                FillSolidRectGdi(dc, bx, by, boxW, boxH, c.fillCol);
                if (c.borderCol != 0u) DrawOutlineRectGdi(dc, bx, by, boxW, boxH, borderPx, c.borderCol);
                gdiDirty = true;
            }

            // Pass 2: render lines strictly clipped inside panel bounds so nothing leaks outside dirtyY0..dirtyY1.
            const int maxContentY = by + boxH - padY;
            int curY = by + padY;
            for (int k = 0; k < c.lineCount; ++k) {
                if (curY >= maxContentY) break;
                const UiAutoLine& ln = c.lines[k];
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

    if (dirtyX0 > dirtyX1) { dirtyX0 = 0; dirtyX1 = 0; }
    if (dirtyY0 > dirtyY1) { dirtyY0 = 0; dirtyY1 = 0; }
    if (outDirtyY0) *outDirtyY0 = dirtyY0;
    if (outDirtyY1) *outDirtyY1 = dirtyY1;
    if (outDirtyX0) *outDirtyX0 = dirtyX0;
    if (outDirtyX1) *outDirtyX1 = dirtyX1;

    if (transparentAlphaMode && dibBits && dirtyY1 > dirtyY0) {
        if (gdiDirty) GdiFlush();
        // Restore panel alpha only on pixels whose alpha GDI DrawTextW zeroed (eliminates glass halos & 3px autobox seams).
        for (int b = 0; b < fillBoxCount; ++b) {
            const AlphaFillRect& fb = fillBoxes[b];
            const uint32_t aMask = static_cast<uint32_t>(fb.alpha) << 24;
            for (int y = fb.y0; y < fb.y1; ++y) {
                uint32_t* row = dibBits + y * bufW;
                for (int x = fb.x0; x < fb.x1; ++x) {
                    if ((row[x] & 0xFF000000u) == 0u) {
                        row[x] = aMask | (row[x] & 0x00FFFFFFu);
                    }
                }
            }
        }
        // Coverage alpha scan strictly inside each drawn text rect instead of full-width empty gaps!
        for (int t = 0; t < textBoxCount; ++t) {
            const TextScanRect& tb = textBoxes[t];
            for (int y = tb.y0; y < tb.y1; ++y) {
                uint32_t* row = dibBits + y * bufW;
                for (int x = tb.x0; x < tb.x1; ++x) {
                    uint32_t p = row[x];
                    if ((p & 0xFF000000u) == 0u && (p & 0x00FFFFFFu) != kUiTransparentSentinel) {
                        uint32_t r = (p >> 16) & 0xFFu;
                        uint32_t g = (p >> 8)  & 0xFFu;
                        uint32_t b =  p        & 0xFFu;
                        uint32_t mx = (r > g) ? ((r > b) ? r : b) : ((g > b) ? g : b);
                        uint32_t a  = (mx < 32u) ? ((mx * 255u) / 32u) : 255u;
                        row[x] = (a << 24) | (p & 0x00FFFFFFu);
                    }
                }
            }
        }
    }
}

// Double-buffered GDI software presenter fallback.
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

        if (backDC_ && (dstX > 0 || dstY > 0)) {
            FillSolidRectGdi(targetDC, 0, 0, clientW_, clientH_, 0x00080A10u);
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

        if (ui && ui->count > 0) {
            EnsureFonts(dstH, fbH);
            RenderUiOverlayGdi(targetDC, backBits_, backW_, backH_,
                               dstX, dstY, dstW, dstH, fonts_, *ui, false, fbW, fbH);
        }

        if (backDC_) {
            BitBlt(winDC_, 0, 0, clientW_, clientH_, targetDC, 0, 0, SRCCOPY);
        }
    }

    void Shutdown() noexcept override {
        ReleaseFonts();
        ReleaseBackbuffer();
        winDC_ = nullptr;
    }

private:
    HDC       winDC_      = nullptr;
    HDC       backDC_     = nullptr;
    HBITMAP   backBmp_    = nullptr;
    HGDIOBJ   backBmpOld_ = nullptr;
    uint32_t* backBits_   = nullptr;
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

    void EnsureFonts(int dstH, int fbH = LOGIC_H) noexcept {
        if (dstH < 120) dstH = 120;
        if (fbH < 1) fbH = LOGIC_H;
        if (fonts_[0] && fontScaleH_ == dstH && fontFbH_ == fbH) return;
        ReleaseFonts();
        CreateScaledFonts(fonts_, dstH, fbH);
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

        glBindTexture(GL_TEXTURE_2D, worldTex_);
        glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, fbW, fbH, GL_BGRA_EXT, GL_UNSIGNED_BYTE, framebuffer);

        glViewport(0, 0, clientW_, clientH_);
        glMatrixMode(GL_PROJECTION);
        glLoadIdentity();
        glOrtho(0.0, static_cast<double>(clientW_), static_cast<double>(clientH_), 0.0, -1.0, 1.0);
        glMatrixMode(GL_MODELVIEW);
        glLoadIdentity();

        glClearColor(0.031f, 0.039f, 0.063f, 1.0f);
        glClear(GL_COLOR_BUFFER_BIT);
        glEnable(GL_TEXTURE_2D);

        glDisable(GL_BLEND);
        glColor4f(1.0f, 1.0f, 1.0f, 1.0f);
        const float uMax = static_cast<float>(fbW) / 1024.0f;
        const float vMax = static_cast<float>(fbH) / 512.0f;
        glBegin(GL_QUADS);
            glTexCoord2f(0.0f, 0.0f); glVertex2i(dstX,        dstY);
            glTexCoord2f(uMax, 0.0f); glVertex2i(dstX + dstW, dstY);
            glTexCoord2f(uMax, vMax); glVertex2i(dstX + dstW, dstY + dstH);
            glTexCoord2f(0.0f, vMax); glVertex2i(dstX,        dstY + dstH);
        glEnd();

        // Composite cached UI overlay (re-rasterized only when hash changes).
        if (ui && ui->count > 0) {
            EnsureUiSurface(clientW_, clientH_);
            if (uiDC_ && uiBits_ && uiTex_) {
                // Scale destination rect into clamped uiW_ x uiH_ texture so >4096px windows stay within GL limits.
                const int uDstX = (clientW_ > 0) ? static_cast<int>((static_cast<int64_t>(dstX) * uiW_) / clientW_) : 0;
                const int uDstY = (clientH_ > 0) ? static_cast<int>((static_cast<int64_t>(dstY) * uiH_) / clientH_) : 0;
                const int uDstW = (clientW_ > 0) ? static_cast<int>((static_cast<int64_t>(dstW) * uiW_) / clientW_) : uiW_;
                const int uDstH = (clientH_ > 0) ? static_cast<int>((static_cast<int64_t>(dstH) * uiH_) / clientH_) : uiH_;
                uint64_t hUi = HashUiOverlay(*ui, uDstX, uDstY, uDstW, uDstH, fbW, fbH);
                if (!uiValid_ || hUi != lastUiHash_) {
                    const int clrX0 = uiValid_ ? uiPrevDirtyX0_ : 0;
                    const int clrX1 = uiValid_ ? uiPrevDirtyX1_ : uiW_;
                    const int clrY0 = uiValid_ ? uiPrevDirtyY0_ : 0;
                    const int clrY1 = uiValid_ ? uiPrevDirtyY1_ : uiH_;
                    if (clrY1 > clrY0 && clrX1 > clrX0) {
                        for (int y = clrY0; y < clrY1; ++y) {
                            uint32_t* row = uiBits_ + y * uiW_;
                            for (int x = clrX0; x < clrX1; ++x) row[x] = kUiTransparentSentinel;
                        }
                    }
                    EnsureFonts(uDstH, fbH);
                    int newY0 = 0, newY1 = 0, newX0 = 0, newX1 = 0;
                    RenderUiOverlayGdi(uiDC_, uiBits_, uiW_, uiH_,
                                       uDstX, uDstY, uDstW, uDstH, fonts_, *ui, true, fbW, fbH,
                                       &newY0, &newY1, &newX0, &newX1);
                    int upX0 = clrX0, upX1 = clrX1;
                    int upY0 = clrY0, upY1 = clrY1;
                    if (newY1 > newY0 && newX1 > newX0) {
                        if (upY1 <= upY0 || upX1 <= upX0) {
                            upX0 = newX0; upX1 = newX1; upY0 = newY0; upY1 = newY1;
                        } else {
                            if (newX0 < upX0) upX0 = newX0;
                            if (newX1 > upX1) upX1 = newX1;
                            if (newY0 < upY0) upY0 = newY0;
                            if (newY1 > upY1) upY1 = newY1;
                        }
                    }
                    if (upY1 > upY0 && upX1 > upX0) {
                        glBindTexture(GL_TEXTURE_2D, uiTex_);
                        glPixelStorei(GL_UNPACK_ROW_LENGTH, uiW_);
                        glTexSubImage2D(GL_TEXTURE_2D, 0, upX0, upY0, upX1 - upX0, upY1 - upY0,
                                        GL_BGRA_EXT, GL_UNSIGNED_BYTE, uiBits_ + upY0 * uiW_ + upX0);
                        glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
                    }
                    uiPrevDirtyX0_ = newX0;
                    uiPrevDirtyX1_ = newX1;
                    uiPrevDirtyY0_ = newY0;
                    uiPrevDirtyY1_ = newY1;
                    lastUiHash_ = hUi;
                    uiValid_ = true;
                }
                glEnable(GL_BLEND);
                glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
                glBindTexture(GL_TEXTURE_2D, uiTex_);
                const float uu = static_cast<float>(uiW_) / static_cast<float>(uiTexW_);
                const float vv = static_cast<float>(uiH_) / static_cast<float>(uiTexH_);
                glBegin(GL_QUADS);
                    glTexCoord2f(0.0f, 0.0f); glVertex2i(0,        0);
                    glTexCoord2f(uu,   0.0f); glVertex2i(clientW_, 0);
                    glTexCoord2f(uu,   vv);   glVertex2i(clientW_, clientH_);
                    glTexCoord2f(0.0f, vv);   glVertex2i(0,        clientH_);
                glEnd();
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
    uint64_t  lastUiHash_ = 0;
    int       uiPrevDirtyX0_ = 0;
    int       uiPrevDirtyX1_ = 0;
    int       uiPrevDirtyY0_ = 0;
    int       uiPrevDirtyY1_ = 0;
    GLint     uiTexFilter_   = 0;
    bool      uiValid_    = false;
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
        uiValid_ = false;
        uiPrevDirtyY0_ = 0;
        uiPrevDirtyY1_ = surfH;
        const int totalPx = surfW * surfH;
        for (int i = 0; i < totalPx; ++i) uiBits_[i] = kUiTransparentSentinel;

        int tw = NextPot(surfW, maxUiTexDim_);
        int th = NextPot(surfH, maxUiTexDim_);
        if (!uiTex_ || tw != uiTexW_ || th != uiTexH_) {
            if (!uiTex_) glGenTextures(1, &uiTex_);
            uiTexW_ = tw; uiTexH_ = th;
            glBindTexture(GL_TEXTURE_2D, uiTex_);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
            glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, tw, th, 0, GL_BGRA_EXT, GL_UNSIGNED_BYTE, nullptr);
        } else {
            glBindTexture(GL_TEXTURE_2D, uiTex_);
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
        uiW_ = 0; uiH_ = 0; uiValid_ = false;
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

void GetExeSiblingPath(const char* filename, char* outPath, size_t outCap) noexcept {
    wchar_t wExe[520] = {};
    if (GetModuleFileNameW(nullptr, wExe, 520) > 0) {
        wchar_t* slash = std::wcsrchr(wExe, L'\\');
        if (slash) {
            *slash = L'\0';
            char dirUtf8[520] = {};
            if (WideToUtf8(wExe, dirUtf8, sizeof(dirUtf8)) > 0) {
                std::snprintf(outPath, outCap, "%s\\%s", dirUtf8, filename);
                return;
            }
        }
    }
    std::snprintf(outPath, outCap, "%s", filename);
}

bool GetAppDataSiblingPath(const char* filename, char* outPath, size_t outCap, bool createDir) noexcept {
    wchar_t wBase[520] = {};
    DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", wBase, 520);
    if (n == 0 || n >= 520) {
        n = GetEnvironmentVariableW(L"APPDATA", wBase, 520);
    }
    if (n == 0 || n >= 520) return false;

    wchar_t wDir[520] = {};
    std::swprintf(wDir, 520, L"%ls\\DinoAdventure", wBase);
    if (createDir) {
        CreateDirectoryW(wDir, nullptr);
    }
    char dirUtf8[520] = {};
    if (WideToUtf8(wDir, dirUtf8, sizeof(dirUtf8)) <= 0) return false;
    std::snprintf(outPath, outCap, "%s\\%s", dirUtf8, filename);
    return true;
}

bool IsExistingRegularFile(const char* path) noexcept {
    if (!path || !path[0]) return false;
    wchar_t wPath[520] = {};
    if (PathToWide(path, wPath, 520) <= 0) return false;
    DWORD attr = GetFileAttributesW(wPath);
    return (attr != INVALID_FILE_ATTRIBUTES) && ((attr & FILE_ATTRIBUTE_DIRECTORY) == 0);
}

bool GetFileLastWriteTime64(const char* path, uint64_t& outFt) noexcept {
    outFt = 0;
    wchar_t wPath[520] = {};
    if (PathToWide(path, wPath, 520) <= 0) return false;
    WIN32_FILE_ATTRIBUTE_DATA fad = {};
    if (!GetFileAttributesExW(wPath, GetFileExInfoStandard, &fad)) return false;
    if ((fad.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) return false;
    outFt = (static_cast<uint64_t>(fad.ftLastWriteTime.dwHighDateTime) << 32) |
            static_cast<uint64_t>(fad.ftLastWriteTime.dwLowDateTime);
    return true;
}

bool BackupCorruptSaveWin32(const char* savePath, char* outBakPath, size_t outCap, DWORD* outErr = nullptr) noexcept {
    if (outErr) *outErr = 0;
    if (!savePath || !savePath[0]) return false;
    wchar_t wSrc[520] = {};
    if (PathToWide(savePath, wSrc, 520) <= 0) return false;

    char bakPath[540] = {};
    std::snprintf(bakPath, sizeof(bakPath), "%s.bak", savePath);
    wchar_t wBak[540] = {};
    if (PathToWide(bakPath, wBak, 540) > 0 && CopyFileW(wSrc, wBak, FALSE)) {
        if (outBakPath && outCap > 0) std::snprintf(outBakPath, outCap, "%s", bakPath);
        return true;
    }
    DWORD err1 = GetLastError();
    char appBak[520] = {};
    if (GetAppDataSiblingPath("dino_save.dat.bak", appBak, sizeof(appBak), true)) {
        wchar_t wAppBak[540] = {};
        if (PathToWide(appBak, wAppBak, 540) > 0 && CopyFileW(wSrc, wAppBak, FALSE)) {
            if (outBakPath && outCap > 0) std::snprintf(outBakPath, outCap, "%s", appBak);
            return true;
        }
        err1 = GetLastError();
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
    char tmpPath[560] = {};
    std::snprintf(tmpPath, sizeof(tmpPath), "%s.%lu.%u.tmp",
                  targetPath, static_cast<unsigned long>(GetCurrentProcessId()), static_cast<unsigned>(seq));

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
    char logPath[520] = {};
    GetExeSiblingPath("dino_log.txt", logPath, sizeof(logPath));
    Logger::SetLogFilePath(logPath);
    if (!Logger::ResetSessionLog()) {
        // Fall back to %LOCALAPPDATA%\DinoAdventure\dino_log.txt if exe dir is read-only.
        char fallbackPath[520] = {};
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
        case WM_DESTROY:
            running_ = false;
            PostQuitMessage(0);
            return 0;
        case WM_SIZE: {
            if (wp == SIZE_MINIMIZED) return 0;
            int nw = static_cast<int>(LOWORD(lp));
            int nh = static_cast<int>(HIWORD(lp));
            if (nw < 1 || nh < 1) return 0;
            clientW_ = nw;
            clientH_ = nh;
            if (presenter_) presenter_->Resize(clientW_, clientH_);
            return 0;
        }
        case WM_ACTIVATEAPP:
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
        case WM_KILLFOCUS:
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
        SetWindowPos(h, HWND_TOP, monX, monY, monW, monH, SWP_FRAMECHANGED | SWP_SHOWWINDOW);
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

    // XInput Gamepad support (plug-and-play controller 0, throttled to 1 Hz when disconnected)
    if (xinputConnected_ || xinputRetryCounter_ == 0) {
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
    if (!presenter_ || !framebuffer) return;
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

    BITMAPINFO srcBmi = {};
    srcBmi.bmiHeader.biSize        = sizeof(BITMAPINFOHEADER);
    srcBmi.bmiHeader.biWidth       = LOGIC_W;
    srcBmi.bmiHeader.biHeight      = -LOGIC_H;
    srcBmi.bmiHeader.biPlanes      = 1;
    srcBmi.bmiHeader.biBitCount    = 32;
    srcBmi.bmiHeader.biCompression = BI_RGB;

    SetStretchBltMode(memDC, COLORONCOLOR);
    StretchDIBits(memDC, 0, 0, W, H, 0, 0, LOGIC_W, LOGIC_H, framebuffer, &srcBmi, DIB_RGB_COLORS, SRCCOPY);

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
    if (remain > 0.002) {
        Sleep(static_cast<DWORD>((remain - 0.0015) * 1000.0));
    }
    while ((NowSeconds() - frameStartSec) < TARGET_SEC) {
        // Power-friendly yield during the sub-1.5 ms pacing tail.
        YieldProcessor();
    }
}

void Win32Platform::SleepMs(uint32_t ms) const noexcept {
    Sleep(ms);
}

bool Win32Platform::ResolveAssetPath(const char* relPath, char* outPath, size_t outCap) noexcept {
    if (!relPath || !relPath[0] || !outPath || outCap < 16) return false;

    // Normalize '/' -> '\\' into a stack buffer (zero heap alloc)
    char normRel[520] = {};
    size_t len = 0;
    for (; relPath[len] && len + 1 < sizeof(normRel); ++len) {
        normRel[len] = (relPath[len] == '/') ? '\\' : relPath[len];
    }
    normRel[len] = '\0';

    auto canonicalizeOut = [&](const char* candidate) -> bool {
        wchar_t wCand[520] = {};
        wchar_t wFull[520] = {};
        if (PathToWide(candidate, wCand, 520) > 0) {
            DWORD n = GetFullPathNameW(wCand, 520, wFull, nullptr);
            if (n > 0 && n < 520) {
                char fullUtf8[520] = {};
                if (WideToUtf8(wFull, fullUtf8, sizeof(fullUtf8)) > 0 && std::strlen(fullUtf8) < outCap) {
                    std::snprintf(outPath, outCap, "%s", fullUtf8);
                    return true;
                }
            }
        }
        std::snprintf(outPath, outCap, "%s", candidate);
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
    char exeDir[520] = {};
    wchar_t wExe[520] = {};
    if (GetModuleFileNameW(nullptr, wExe, 520) > 0) {
        wchar_t* slash = std::wcsrchr(wExe, L'\\');
        if (slash) *slash = L'\0';
        if (WideToUtf8(wExe, exeDir, sizeof(exeDir)) > 0) {
            const char* prefixes[4] = {"", "\\..", "\\..\\..", "\\..\\..\\.."};
            char cand[640] = {};
            for (int i = 0; i < 4; ++i) {
                std::snprintf(cand, sizeof(cand), "%s%s\\%s", exeDir, prefixes[i], normRel);
                if (IsExistingRegularFile(cand)) {
                    return canonicalizeOut(cand);
                }
            }
        }
    }

    // 2. Fallback: check current working directory.
    if (IsExistingRegularFile(normRel)) {
        canonicalizeOut(normRel);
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

bool Win32Platform::LoadSaveDataAt(
    const char* savePath,
    SaveData& outSave,
    SaveLoadStatus* outStatus,
    uint32_t* outFromVersion
) noexcept {
    outSave.SetDefaults();
    if (outStatus)      *outStatus      = SAVE_LOAD_NOT_FOUND;
    if (outFromVersion) *outFromVersion = 0u;

    if (!savePath || !savePath[0] || !IsExistingRegularFile(savePath)) {
        LogInfo("No existing save at '%s'; using fresh defaults (v%u, Chinese default)",
                savePath ? savePath : "(null)", SaveData::CURRENT_VERSION);
        return false;
    }

    wchar_t wSavePath[520] = {};
    if (PathToWide(savePath, wSavePath, 520) <= 0) {
        if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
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
        char bakPath[540] = {};
        DWORD bakErr = 0;
        if (BackupCorruptSaveWin32(savePath, bakPath, sizeof(bakPath), &bakErr)) {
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
        char bakPath[540] = {};
        DWORD bakErr = 0;
        if (BackupCorruptSaveWin32(savePath, bakPath, sizeof(bakPath), &bakErr)) {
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
            // Also seamlessly upgrade v3-sized payload tagged version 2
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
            // Upgrade on disk atomically (best-effort at same path; caller may also persist via fallback)
            if (!WriteSaveDataAt(savePath, outSave)) {
                char appPath[520] = {};
                if (GetAppDataSiblingPath("dino_save.dat", appPath, sizeof(appPath), true)) {
                    WriteSaveDataAt(appPath, outSave);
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
            if (!WriteSaveDataAt(savePath, outSave)) {
                char appPath[520] = {};
                if (GetAppDataSiblingPath("dino_save.dat", appPath, sizeof(appPath), true)) {
                    WriteSaveDataAt(appPath, outSave);
                }
            }
            return true;
        }
    }

    // 4. Corrupt or unsupported version: back up as .bak and reset.
    char bakPath[540] = {};
    DWORD bakErr = 0;
    if (BackupCorruptSaveWin32(savePath, bakPath, sizeof(bakPath), &bakErr)) {
        LogWarn("Incompatible/corrupt save '%s' (bytes=%lu, magic=0x%08X, ver=%u, current=%u); backed up to '%s' and reset to defaults",
                savePath, static_cast<unsigned long>(bytesRead), hdr.magic, hdr.version, SaveData::CURRENT_VERSION, bakPath);
    } else {
        LogWarn("Incompatible/corrupt save '%s' (bytes=%lu, magic=0x%08X, ver=%u, current=%u); backup failed (err=%lu), reset to defaults",
                savePath, static_cast<unsigned long>(bytesRead), hdr.magic, hdr.version, SaveData::CURRENT_VERSION, static_cast<unsigned long>(bakErr));
    }
    if (outStatus) *outStatus = SAVE_LOAD_RESET_CORRUPT;
    return false;
}

bool Win32Platform::LoadSaveData(SaveData& outSave, SaveLoadStatus* outStatus, uint32_t* outFromVersion) noexcept {
    char exeSave[520] = {};
    char appSave[520] = {};
    GetExeSiblingPath("dino_save.dat", exeSave, sizeof(exeSave));
    bool hasAppPath = GetAppDataSiblingPath("dino_save.dat", appSave, sizeof(appSave), false);

    uint64_t exeTime = 0, appTime = 0;
    bool hasExe = GetFileLastWriteTime64(exeSave, exeTime);
    bool hasApp = hasAppPath && GetFileLastWriteTime64(appSave, appTime);

    if (hasExe && hasApp) {
        // Prefer newer save; fall back to sibling copy on error.
        const char* firstPath  = (appTime > exeTime) ? appSave : exeSave;
        const char* secondPath = (appTime > exeTime) ? exeSave : appSave;
        SaveLoadStatus firstStatus = SAVE_LOAD_NOT_FOUND;
        uint32_t firstVer = 0u;
        if (LoadSaveDataAt(firstPath, outSave, &firstStatus, &firstVer)) {
            if (outStatus) *outStatus = firstStatus;
            if (outFromVersion) *outFromVersion = firstVer;
            return true;
        }
        SaveLoadStatus secondStatus = SAVE_LOAD_NOT_FOUND;
        uint32_t secondVer = 0u;
        if (LoadSaveDataAt(secondPath, outSave, &secondStatus, &secondVer)) {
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
    if (hasExe) return LoadSaveDataAt(exeSave, outSave, outStatus, outFromVersion);
    if (hasApp) return LoadSaveDataAt(appSave, outSave, outStatus, outFromVersion);

    outSave.SetDefaults();
    if (outStatus)      *outStatus      = SAVE_LOAD_NOT_FOUND;
    if (outFromVersion) *outFromVersion = 0u;
    LogInfo("No existing save in '%s' or LocalAppData; using fresh defaults (v%u, Chinese default)",
            exeSave, SaveData::CURRENT_VERSION);
    return false;
}

bool Win32Platform::WriteSaveData(const SaveData& save) noexcept {
    char exeSave[520] = {};
    GetExeSiblingPath("dino_save.dat", exeSave, sizeof(exeSave));

    DWORD errExe = 0;
    if (AtomicWriteFileRaw(exeSave, &save, sizeof(SaveData), &errExe)) {
        LogInfo("Saved v%u data atomically to '%s' (%zu bytes)", save.version, exeSave, sizeof(SaveData));
        return true;
    }

    // Fall back to %LOCALAPPDATA%\DinoAdventure\dino_save.dat if exe directory is read-only.
    LogWarn("Atomic save to exe dir '%s' failed (Win32 error %lu); trying %%LOCALAPPDATA%%\\DinoAdventure fallback",
            exeSave, static_cast<unsigned long>(errExe));

    char appSave[520] = {};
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
