#pragma once

#include <cstdint>

namespace dino {

// Native Win32 BI_RGB 32-bit pixel format: 0x00RRGGBB
constexpr inline uint32_t RGB32(uint8_t r, uint8_t g, uint8_t b) noexcept {
    return (static_cast<uint32_t>(r) << 16) | (static_cast<uint32_t>(g) << 8) | static_cast<uint32_t>(b);
}

constexpr inline uint32_t LerpColor(uint32_t c0, uint32_t c1, int t256) noexcept {
    int r0 = (c0 >> 16) & 0xFF, g0 = (c0 >> 8) & 0xFF, b0 = c0 & 0xFF;
    int r1 = (c1 >> 16) & 0xFF, g1 = (c1 >> 8) & 0xFF, b1 = c1 & 0xFF;
    int r = r0 + (((r1 - r0) * t256) >> 8);
    int g = g0 + (((g1 - g0) * t256) >> 8);
    int b = b0 + (((b1 - b0) * t256) >> 8);
    return RGB32(static_cast<uint8_t>(r), static_cast<uint8_t>(g), static_cast<uint8_t>(b));
}

// 50/50 bit-shift blend
constexpr inline uint32_t BlendHalf(uint32_t dst, uint32_t src) noexcept {
    return ((dst & 0x00FEFEFEu) >> 1) + ((src & 0x00FEFEFEu) >> 1);
}

// 25% src over 75% dst tint (water overlay)
constexpr inline uint32_t BlendWater(uint32_t dst, uint32_t src) noexcept {
    uint32_t half = BlendHalf(dst, src);
    return BlendHalf(dst, half);
}

struct ThemePalette {
    uint32_t skyTop;
    uint32_t skyBot;
    uint32_t hillFar;
    uint32_t solidMain;
    uint32_t solidLight;
    uint32_t solidDark;
    uint32_t grassTop;
    uint32_t grassEdge;
    uint32_t brickMain;
    uint32_t brickMortar;
    uint32_t waterSurface;
    uint32_t waterDeep;
    uint32_t woodMain;
    uint32_t woodDark;
};

constexpr ThemePalette kThemes[5] = {
    // 0: Green Meadow (classic Mario clarity)
    {
        RGB32(72, 156, 232), RGB32(186, 228, 250), RGB32(108, 184, 146),
        RGB32(142, 96, 62),  RGB32(174, 124, 84),  RGB32(94, 60, 38),
        RGB32(70, 190, 78),  RGB32(42, 138, 52),
        RGB32(190, 92, 56),  RGB32(110, 46, 28),
        RGB32(66, 186, 238), RGB32(30, 114, 184),
        RGB32(194, 140, 74), RGB32(120, 78, 36)
    },
    // 1: Shallow Waterway
    {
        RGB32(54, 174, 218), RGB32(192, 240, 244), RGB32(84, 176, 190),
        RGB32(190, 152, 114),RGB32(220, 186, 146), RGB32(132, 96, 66),
        RGB32(78, 204, 154), RGB32(44, 150, 112),
        RGB32(208, 118, 88), RGB32(128, 64, 46),
        RGB32(52, 202, 242), RGB32(22, 106, 172),
        RGB32(178, 126, 74), RGB32(110, 72, 38)
    },
    // 2: Inverted Corridor
    {
        RGB32(34, 30, 70),   RGB32(78, 68, 130),   RGB32(54, 48, 96),
        RGB32(122, 120, 148),RGB32(160, 158, 188), RGB32(74, 72, 98),
        RGB32(130, 188, 224),RGB32(80, 130, 176),
        RGB32(140, 94, 162), RGB32(80, 50, 98),
        RGB32(72, 166, 218), RGB32(32, 86, 146),
        RGB32(158, 142, 180),RGB32(94, 82, 118)
    },
    // 3: Tidal Mine
    {
        RGB32(26, 35, 48),   RGB32(58, 76, 94),    RGB32(38, 52, 68),
        RGB32(98, 92, 88),   RGB32(134, 126, 118), RGB32(58, 54, 52),
        RGB32(110, 162, 142),RGB32(64, 112, 96),
        RGB32(168, 108, 66), RGB32(98, 58, 32),
        RGB32(48, 178, 190), RGB32(22, 94, 114),
        RGB32(172, 122, 64), RGB32(104, 68, 32)
    },
    // 4: Final Tower (hue-shifted deep violet to castle crimson)
    {
        RGB32(58, 28, 58),   RGB32(154, 66, 66),   RGB32(94, 40, 62),
        RGB32(82, 76, 94),   RGB32(128, 118, 142), RGB32(46, 40, 56),
        RGB32(228, 184, 76), RGB32(160, 116, 36),
        RGB32(190, 132, 62), RGB32(112, 68, 28),
        RGB32(66, 196, 240), RGB32(28, 102, 168),
        RGB32(208, 162, 82), RGB32(128, 88, 40)
    }
};

// Shared Claude-Dark ultra-minimalist UI design tokens.
namespace UiCol {
    constexpr uint32_t BG0        = RGB32(20, 20, 19);    // #141413 Warm obsidian base
    constexpr uint32_t BG1        = RGB32(27, 26, 24);    // #1B1A18 Card surface
    constexpr uint32_t BG2        = RGB32(38, 37, 33);    // #262521 Active / lifted row
    constexpr uint32_t BG3        = RGB32(48, 46, 41);    // #302E29 Strong focus lift
    constexpr uint32_t LINE       = RGB32(52, 50, 46);    // #34322E Hairline border
    constexpr uint32_t LINE_HI    = RGB32(80, 77, 70);    // #504D46 Elevated hairline
    constexpr uint32_t INK        = RGB32(244, 242, 236); // #F4F2EC Primary warm white
    constexpr uint32_t MID        = RGB32(172, 168, 158); // #ACA89E Secondary copy
    constexpr uint32_t LOW        = RGB32(118, 114, 106); // #76726A Muted metadata
    constexpr uint32_t ACCENT     = RGB32(217, 119, 87);  // #D97757 Terracotta primary
    constexpr uint32_t ACCENT_TXT = RGB32(20, 20, 19);    // Dark ink on terracotta CTA
    constexpr uint32_t OK         = RGB32(92, 196, 139);  // #5CC48B Soft emerald
    constexpr uint32_t DANGER     = RGB32(223, 93, 88);   // #DF5D58 Muted coral red
    constexpr uint32_t WARN       = RGB32(232, 164, 72);  // #E8A448 Warm amber
    constexpr uint32_t GHOST_HP   = RGB32(246, 238, 232); // White trailing HP bar
    constexpr uint32_t SECRET     = RGB32(188, 146, 246); // Soft violet secret clear
    constexpr uint32_t ROLE[3]    = {
        RGB32(104, 202, 120),
        RGB32(82, 187, 230),
        RGB32(174, 130, 242)
    };
}

namespace HazardCol {
    constexpr uint32_t OUTLINE = RGB32(16, 12, 18);
    constexpr uint32_t FILL    = RGB32(242, 52, 42);
    constexpr uint32_t GLINT   = RGB32(255, 250, 232);
    constexpr uint32_t STRIPE  = RGB32(255, 206, 42);
}

struct DinoPalette {
    uint32_t outline;
    uint32_t body;
    uint32_t highlight;
    uint32_t belly;
    uint32_t spike;
    uint32_t accent; // Cap / goggles / crown
    uint32_t eyeW;
    uint32_t pupil;
};

constexpr DinoPalette kDinoPalettes[3] = {
    // 0: Classic
    {
        RGB32(18, 36, 20),  RGB32(68, 198, 78),  RGB32(126, 236, 118),
        RGB32(246, 240, 196), RGB32(252, 148, 38), RGB32(234, 48, 48),
        RGB32(255, 255, 255), RGB32(20, 24, 34)
    },
    // 1: Diver
    {
        RGB32(14, 32, 48),  RGB32(46, 176, 234), RGB32(118, 224, 255),
        RGB32(216, 248, 255), RGB32(255, 214, 52), RGB32(255, 226, 68),
        RGB32(255, 255, 255), RGB32(16, 26, 44)
    },
    // 2: AntiGrav
    {
        RGB32(26, 14, 44),  RGB32(154, 82, 234), RGB32(204, 148, 255),
        RGB32(242, 226, 255), RGB32(58, 244, 255), RGB32(82, 252, 255),
        RGB32(255, 255, 255), RGB32(26, 14, 48)
    }
};

} // namespace dino
