#pragma once

#include "core/types.hpp"
#include <cstdint>
#include <cstdio>
#include <cstring>

namespace dino {

enum UiCmdType : uint8_t {
    UI_CMD_BOX = 0,
    UI_CMD_TEXT,
    UI_CMD_AUTOBOX_LINES // Auto-sized multi-line panel measured against native font metrics
};

enum UiAlign : uint8_t {
    UI_ALIGN_LEFT   = 0,
    UI_ALIGN_CENTER = 1,
    UI_ALIGN_RIGHT  = 2
};

enum UiStyle : uint8_t {
    UI_STYLE_FLAT   = 0, // Crisp minimal 1px hairline box / sans body
    UI_STYLE_ROUND  = 1, // Subtle 5px rounded dark editorial card
    UI_STYLE_PILL   = 2, // Capsule HUD badge
    UI_STYLE_SERIF  = 3, // Editorial serif display typography (Georgia / Songti)
    UI_STYLE_GLASS  = 4  // 78% translucent obsidian capsule with 1px hairline
};

struct UiAutoLine {
    char     text[224];
    uint32_t color    = 0xFFFFFFFFu;
    uint32_t dotColor = 0u; // Non-zero draws a status lamp left of the line
    uint8_t  scale    = 1;  // 0=small, 1=normal, 2=medium, 3=large
};

struct UiCmd {
    UiCmdType type         = UI_CMD_BOX;
    UiAlign   align        = UI_ALIGN_LEFT;
    bool      shadow       = true;
    bool      alphaHalf    = false;
    bool      anchorCenterX= false;
    bool      anchorBottom = false;
    uint8_t   scale        = 1;
    uint8_t   lineCount    = 0;
    uint8_t   style        = UI_STYLE_FLAT;
    uint8_t   subY8        = 0; // Fractional 1/256 logical pixel Y for smooth 60Hz scrolling

    int       x            = 0;
    int       y            = 0;
    int       w            = 0;
    int       h            = 0;
    uint32_t  fillCol      = 0u;
    uint32_t  borderCol    = 0u;
    uint32_t  textCol      = 0xFFFFFFFFu;

    char      text[224];
    UiAutoLine lines[5];
};

// Fixed-capacity UI command queue specified in logical coordinates, rasterized at native resolution.
struct UiOverlay {
    static constexpr int MAX_CMDS = 56;

    UiCmd cmds[MAX_CMDS];
    int   count = 0;

    void Clear() noexcept { count = 0; }

    void PushBox(int x, int y, int w, int h, uint32_t fillCol, uint32_t borderCol = 0u,
                 bool alphaHalf = false, uint8_t style = UI_STYLE_FLAT) noexcept {
        if (count >= MAX_CMDS) return;
        UiCmd& c = cmds[count++];
        c.type      = UI_CMD_BOX;
        c.x         = x;
        c.y         = y;
        c.w         = w;
        c.h         = h;
        c.fillCol   = fillCol;
        c.borderCol = borderCol;
        c.alphaHalf = alphaHalf;
        c.style     = style;
        c.subY8     = 0;
        c.lineCount = 0;
        c.text[0]   = '\0';
    }

    void PushText(
        int x, int y,
        const char* utf8,
        uint32_t color,
        uint8_t scale = 1,
        bool shadow = true,
        UiAlign align = UI_ALIGN_LEFT,
        int maxW = 0,
        uint8_t style = UI_STYLE_FLAT,
        uint8_t subY8 = 0
    ) noexcept {
        if (count >= MAX_CMDS || !utf8 || !utf8[0]) return;
        UiCmd& c = cmds[count++];
        c.type    = UI_CMD_TEXT;
        c.x       = x;
        c.y       = y;
        c.w       = maxW;
        c.h       = 0;
        c.textCol = color;
        c.scale   = scale;
        c.shadow  = shadow;
        c.align   = align;
        c.style   = style;
        c.subY8   = subY8;
        c.lineCount = 0;
        std::snprintf(c.text, sizeof(c.text), "%s", utf8);
    }

    UiCmd* BeginAutoPanel(
        int anchorX, int anchorY,
        int maxW,
        uint32_t fillCol,
        uint32_t borderCol,
        bool centerX = true,
        bool anchorBottom = false,
        uint8_t style = UI_STYLE_ROUND
    ) noexcept {
        if (count >= MAX_CMDS) return nullptr;
        UiCmd& c = cmds[count++];
        c.type          = UI_CMD_AUTOBOX_LINES;
        c.x             = anchorX;
        c.y             = anchorY;
        c.w             = maxW;
        c.h             = 0;
        c.fillCol       = fillCol;
        c.borderCol     = borderCol;
        c.anchorCenterX = centerX;
        c.anchorBottom  = anchorBottom;
        c.style         = style;
        c.lineCount     = 0;
        c.text[0]       = '\0';
        return &c;
    }

    static void AddPanelLine(
        UiCmd* panel,
        const char* utf8,
        uint32_t color,
        uint8_t scale = 1,
        uint32_t dotColor = 0u
    ) noexcept {
        if (!panel || panel->lineCount >= 5 || !utf8) return;
        UiAutoLine& ln = panel->lines[panel->lineCount++];
        std::snprintf(ln.text, sizeof(ln.text), "%s", utf8);
        ln.color    = color;
        ln.dotColor = dotColor;
        ln.scale    = scale;
    }

    void PushBanner(int centerX, int y, int maxW, const char* utf8, uint32_t fillCol, uint32_t borderCol, uint32_t textCol, uint8_t scale = 1) noexcept {
        UiCmd* p = BeginAutoPanel(centerX, y, maxW, fillCol, borderCol, true, false);
        AddPanelLine(p, utf8, textCol, scale, 0u);
    }
};

} // namespace dino
