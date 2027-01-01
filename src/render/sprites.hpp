#pragma once

#include "core/types.hpp"
#include "math/math_util.hpp"
#include "render/palette.hpp"
#include "world/tile.hpp"
#include <cstdint>
#include <cstring>
#if defined(_M_X64) || defined(_M_AMD64) || defined(__SSE2__)
#include <emmintrin.h>
#define DINO_HAS_SSE2 1
#else
#define DINO_HAS_SSE2 0
#endif

namespace dino {

inline void FillSpan32(uint32_t* dst, int n, uint32_t col) noexcept {
    int i = 0;
#if DINO_HAS_SSE2
    if (n >= 4) {
        const __m128i vc = _mm_set1_epi32(static_cast<int>(col));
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
    for (; i < n; ++i) dst[i] = col;
}

// Bit-exact SSE2 span blend: dst[i] = alphaOr | ((dst[i]*(256-a) + col*a) >> 8) per channel.
// When keepAlphaZero=true, returns 0x00RRGGBB (exact match to LerpColor); otherwise sets 0xFF000000.
inline void BlendSpanConst256(uint32_t* dst, int n, uint32_t col, uint32_t alpha256, bool keepAlphaZero = false) noexcept {
    const uint32_t a   = alpha256;
    const uint32_t inv = 256u - a;
    const uint32_t cR  = (col >> 16) & 0xFFu;
    const uint32_t cG  = (col >> 8)  & 0xFFu;
    const uint32_t cB  =  col        & 0xFFu;
    int i = 0;
#if DINO_HAS_SSE2
    if (n >= 4) {
        const __m128i zero  = _mm_setzero_si128();
        const __m128i vInv  = _mm_set1_epi16(static_cast<short>(inv));
        const __m128i vBg   = _mm_set_epi16(
            0, static_cast<short>(cR * a), static_cast<short>(cG * a), static_cast<short>(cB * a),
            0, static_cast<short>(cR * a), static_cast<short>(cG * a), static_cast<short>(cB * a));
        const __m128i vMask = _mm_set1_epi32(0x00FFFFFF);
        const __m128i vAlph = _mm_set1_epi32(static_cast<int>(0xFF000000u));
        for (; i + 4 <= n; i += 4) {
            __m128i px  = _mm_loadu_si128(reinterpret_cast<const __m128i*>(dst + i));
            __m128i lo  = _mm_unpacklo_epi8(px, zero);
            __m128i hi  = _mm_unpackhi_epi8(px, zero);
            lo = _mm_srli_epi16(_mm_add_epi16(_mm_mullo_epi16(lo, vInv), vBg), 8);
            hi = _mm_srli_epi16(_mm_add_epi16(_mm_mullo_epi16(hi, vInv), vBg), 8);
            __m128i out = _mm_packus_epi16(lo, hi);
            out = keepAlphaZero ? _mm_and_si128(out, vMask) : _mm_or_si128(out, vAlph);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i), out);
        }
    }
#endif
    const uint32_t bgRB = ((cR * a) << 16) | (cB * a);
    const uint32_t bgG8 = (cG * a) << 8;
    const uint32_t aOr  = keepAlphaZero ? 0u : 0xFF000000u;
    for (; i < n; ++i) {
        const uint32_t c  = dst[i];
        const uint32_t rb = (c & 0x00FF00FFu) * inv + bgRB;
        const uint32_t g  = (c & 0x0000FF00u) * inv + bgG8;
        dst[i] = aOr | ((rb >> 8) & 0x00FF00FFu) | ((g >> 8) & 0x0000FF00u);
    }
}

// Bit-exact SSE2 50/50 BlendHalf span (identical to ((dst & 0x00FEFEFE)>>1) + ((src & 0x00FEFEFE)>>1)).
inline void BlendSpanHalf(uint32_t* dst, int n, uint32_t srcCol) noexcept {
    const uint32_t srcHalf = (srcCol & 0x00FEFEFEu) >> 1;
    int i = 0;
#if DINO_HAS_SSE2
    if (n >= 4) {
        const __m128i vMask    = _mm_set1_epi32(0x00FEFEFE);
        const __m128i vSrcHalf = _mm_set1_epi32(static_cast<int>(srcHalf));
        for (; i + 8 <= n; i += 8) {
            __m128i p0 = _mm_loadu_si128(reinterpret_cast<const __m128i*>(dst + i));
            __m128i p1 = _mm_loadu_si128(reinterpret_cast<const __m128i*>(dst + i + 4));
            p0 = _mm_add_epi32(_mm_srli_epi32(_mm_and_si128(p0, vMask), 1), vSrcHalf);
            p1 = _mm_add_epi32(_mm_srli_epi32(_mm_and_si128(p1, vMask), 1), vSrcHalf);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i), p0);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i + 4), p1);
        }
        if (i + 4 <= n) {
            __m128i p0 = _mm_loadu_si128(reinterpret_cast<const __m128i*>(dst + i));
            p0 = _mm_add_epi32(_mm_srli_epi32(_mm_and_si128(p0, vMask), 1), vSrcHalf);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + i), p0);
            i += 4;
        }
    }
#endif
    for (; i < n; ++i) dst[i] = ((dst[i] & 0x00FEFEFEu) >> 1) + srcHalf;
}

// Pre-baked 16x16 static tile atlas; packed to 26 non-empty baked slots (alignas(16) for SSE2).
// Saves ~12.2 KB static RAM vs 38-slot sparse storage and aligns every 16-pixel tile row to 64 bytes.
struct TileAtlas {
    static constexpr int BAKED_SLOTS = 26;
    static constexpr uint8_t INVALID_SLOT = 0xFFu;

    static constexpr uint8_t kTileSlot[TILE_COUNT] = {
        /* 0 EMPTY */        0xFF, /* 1 SOLID */        0,  /* 2 GRASS */        1,  /* 3 ONEWAY */       2,
        /* 4 BRICK */        3,    /* 5 QBLOCK */       4,  /* 6 WATER */        0xFF,/* 7 CURRENT_R */    0xFF,
        /* 8 CURRENT_L */    0xFF, /* 9 CURRENT_U */    0xFF,/* 10 WATER_GRATE */5,  /* 11 FLIP_FLOOR */  6,
        /* 12 FLIP_CEIL */   7,    /* 13 SPIKE_UP */    8,  /* 14 SPIKE_DOWN */  9,  /* 15 GATE */        10,
        /* 16 GATE_B */      11,   /* 17 SWITCH_FLOOR */12, /* 18 SWITCH_CEIL */ 13, /* 19 SWITCH_TOGGLE*/14,
        /* 20 VALVE */       15,   /* 21 DELAY_PAD */   16, /* 22 RUNE_SW_1 */   17, /* 23 RUNE_SW_2 */   18,
        /* 24 RUNE_SW_3 */   19,   /* 25 RUNE_SW_4 */   20, /* 26 RUNE_SW_5 */   21, /* 27 CLUE_WALL */   0xFF,
        /* 28 FLOOD_ZONE */  0xFF, /* 29 BUBBLE */      0xFF,/* 30 CHECKPOINT */ 0xFF,/* 31 GOAL */        0xFF,
        /* 32 SHOWCASE */    0xFF, /* 33 BOUNDARY */    22, /* 34 GATE_PUZZLE */ 23, /* 35 SHOOT_TARGET */24,
        /* 36 SIGN */        25,   /* 37 SECRET_GOAL */ 0xFF
    };

    alignas(16) uint32_t pixels[BAKED_SLOTS][TILE_SIZE * TILE_SIZE];
    uint16_t opaqueRowMask[TILE_COUNT];
    uint8_t  rowFirst[TILE_COUNT];
    uint8_t  rowLast[TILE_COUNT];
    uint8_t  bakedTheme = 0xFF;

    inline const uint32_t* GetTilePixels(uint8_t t) const noexcept {
        if (t >= TILE_COUNT) return nullptr;
        uint8_t s = kTileSlot[t];
        return (s < BAKED_SLOTS) ? pixels[s] : nullptr;
    }

    void Bake(uint8_t themeId) noexcept {
        if (themeId >= 5) themeId = 0;
        if (bakedTheme == themeId) return;
        bakedTheme = themeId;

        const ThemePalette& pal = kThemes[themeId];

        // 0x00000000 = transparent sentinel; opaque pixels set alpha 0xFF.
        std::memset(pixels, 0, sizeof(pixels));

        auto put = [&](TileId t, int x, int y, uint32_t col) {
            uint8_t s = kTileSlot[t];
            pixels[s][y * 16 + x] = col | 0xFF000000u;
        };

        // Seamless interior earth/stone with scattered Mario pebble speckles (exposed edges stroked at blit time).
        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                uint32_t c = pal.solidMain;
                if ((x == 3 && y == 4) || (x == 4 && y == 4) || (x == 3 && y == 5) ||
                    (x == 11 && y == 10) || (x == 12 && y == 10) || (x == 11 && y == 11)) {
                    c = pal.solidDark;
                } else if ((x == 3 && y == 3) || (x == 11 && y == 9) ||
                           (x == 8 && y == 2) || (x == 1 && y == 12)) {
                    c = LerpColor(pal.solidMain, pal.solidLight, 140);
                } else if ((x == 7 && y == 13) || (x == 14 && y == 6)) {
                    c = LerpColor(pal.solidMain, pal.solidDark, 120);
                }
                put(TILE_SOLID, x, y, c);
            }
        }

        // Classic Mario scalloped grass overhang with warm top rim and soft lip shadow.
        const uint32_t grassHi = LerpColor(pal.grassTop, RGB32(246, 255, 200), 82);
        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                int wave = ((x & 3) == 1 || (x & 3) == 2) ? 5 : 4;
                uint32_t c = pal.solidMain;
                if (y == 0) {
                    c = grassHi;
                } else if (y < 3) {
                    c = pal.grassTop;
                } else if (y < wave) {
                    c = pal.grassEdge;
                } else if (y == wave) {
                    c = pal.solidDark;
                } else if ((x == 4 && y == 9) || (x == 5 && y == 9) || (x == 11 && y == 12)) {
                    c = pal.solidDark;
                } else if ((x == 4 && y == 8) || (x == 10 && y == 11)) {
                    c = LerpColor(pal.solidMain, pal.solidLight, 130);
                }
                put(TILE_GRASS, x, y, c);
            }
        }

        // TILE_ONEWAY: 5 px beveled wood plank + end rivets and under-pegs.
        const uint32_t woodHi = LerpColor(pal.woodMain, RGB32(255, 245, 210), 96);
        for (int y = 0; y < 6; ++y) {
            for (int x = 0; x < 16; ++x) {
                uint32_t c = (y == 0) ? woodHi : ((y == 4 || y == 5) ? pal.woodDark : pal.woodMain);
                if (y == 5 && (x == 2 || x == 13)) c = pal.woodDark;
                else if (y == 5) continue;
                if (x == 0 || x == 7 || x == 8 || x == 15) c = pal.woodDark;
                else if (y == 2 && (x == 2 || x == 13)) c = pal.woodDark;
                put(TILE_ONEWAY, x, y, c);
            }
        }

        // Classic staggered brick with warm top bevel and deep mortar.
        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                bool mortar = (y == 0 || y == 7 || y == 8 || y == 15);
                if (y < 8 && (x == 0 || x == 8)) mortar = true;
                if (y >= 8 && (x == 4 || x == 12)) mortar = true;
                uint32_t c = mortar ? pal.brickMortar : pal.brickMain;
                if (!mortar && (y == 1 || y == 9)) c = LerpColor(pal.brickMain, RGB32(255, 236, 200), 85);
                else if (!mortar && (y == 6 || y == 14)) c = LerpColor(pal.brickMain, pal.brickMortar, 90);
                put(TILE_BRICK, x, y, c);
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                uint32_t c = RGB32(246, 188, 42);
                if (x == 0 || y == 0 || x == 15 || y == 15) c = RGB32(118, 68, 18);
                else if (x == 1 || y == 1) c = RGB32(255, 236, 134);
                else if (x == 14 || y == 14) c = RGB32(188, 122, 24);
                if ((x == 2 || x == 13) && (y == 2 || y == 13)) c = RGB32(118, 68, 18);
                put(TILE_QBLOCK, x, y, c);
            }
        }
        static const char* qGlyph[8] = {
            ".####.",
            "##..##",
            "....##",
            "..###.",
            "..##..",
            "......",
            "..##..",
            "..##.."
        };
        for (int gy = 0; gy < 8; ++gy) {
            for (int gx = 0; gx < 6; ++gx) {
                if (qGlyph[gy][gx] == '#') {
                    put(TILE_QBLOCK, gx + 6, gy + 5, RGB32(118, 68, 18));
                    put(TILE_QBLOCK, gx + 5, gy + 4, RGB32(255, 252, 236));
                }
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                bool bar = (x == 0 || x == 1 || x == 7 || x == 8 || x == 14 || x == 15 || y == 0 || y == 15);
                if (bar) {
                    uint32_t c = ((x == 1 || x == 8 || x == 15) ? RGB32(158, 224, 242) : RGB32(52, 92, 118));
                    put(TILE_WATER_GRATE, x, y, c);
                }
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                uint32_t base = (x == 0 || x == 15) ? RGB32(56, 36, 98) : RGB32(94, 58, 158);
                uint32_t cf = base;
                if (y <= 3) cf = (y == 0) ? RGB32(214, 255, 255) : RGB32(54, 232, 255);
                else if (y == 15) cf = RGB32(54, 232, 255);
                int dx = (x < 8) ? (7 - x) : (x - 8);
                if (y >= 6 && y <= 11 && (y - 6 == dx || y - 7 == dx)) cf = RGB32(154, 248, 255);
                put(TILE_FLIP_FLOOR, x, y, cf);

                uint32_t cc = base;
                if (y >= 12) cc = (y == 15) ? RGB32(214, 255, 255) : RGB32(54, 232, 255);
                else if (y == 0) cc = RGB32(54, 232, 255);
                if (y >= 4 && y <= 9 && (9 - y == dx || 8 - y == dx)) cc = RGB32(154, 248, 255);
                put(TILE_FLIP_CEIL, x, y, cc);
            }
        }

        for (int spike = 0; spike < 2; ++spike) {
            int ox = spike * 8;
            for (int y = 0; y < 16; ++y) {
                for (int x = 0; x < 8; ++x) {
                    int distFromCenter = (x < 4) ? (3 - x) : (x - 4);
                    int halfW = (y - 2) / 3;
                    if (y >= 2 && distFromCenter <= halfW) {
                        uint32_t c = HazardCol::FILL;
                        if (distFromCenter == halfW || y == 15) c = HazardCol::OUTLINE;
                        else if (x == 3 && y < 12) c = HazardCol::GLINT;
                        put(TILE_SPIKE_UP, ox + x, y, c);
                        put(TILE_SPIKE_DOWN, ox + x, 15 - y, c);
                    }
                }
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                uint32_t c = RGB32(78, 84, 98);
                if (x == 0 || x == 15 || y == 0 || y == 15) c = RGB32(34, 38, 46);
                else if (((x + y) & 7) < 2) c = HazardCol::STRIPE;
                else if (x == 4 || x == 11) c = RGB32(138, 146, 166);
                put(TILE_GATE, x, y, c);
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                bool border = (x == 0 || x == 15 || y == 0 || y == 15);
                uint32_t sf = border ? RGB32(42, 48, 56) : RGB32(236, 178, 42);
                if (y >= 11 && x >= 3 && x <= 12) sf = RGB32(246, 72, 58);
                if (y == 6 && x >= 5 && x <= 10)  sf = RGB32(255, 255, 255);
                put(TILE_SWITCH_FLOOR, x, y, sf);

                uint32_t sc = border ? RGB32(34, 24, 58) : RGB32(118, 68, 198);
                if (y >= 11 && x >= 3 && x <= 12) sc = RGB32(58, 248, 255);
                if (y == 5 && x >= 5 && x <= 10)  sc = RGB32(255, 255, 255);
                put(TILE_SWITCH_CEIL, x, y, sc);
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                bool stripe = (((x + y) >> 2) & 1) == 0;
                uint32_t c = stripe ? RGB32(44, 46, 54) : RGB32(94, 84, 52);
                if (x == 0 || x == 15) c = RGB32(24, 24, 30);
                put(TILE_BOUNDARY, x, y, c);
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                uint32_t c = RGB32(46, 86, 112);
                if (x == 0 || x == 15 || y == 0 || y == 15) c = RGB32(22, 42, 58);
                else if (((x - y + 16) & 7) < 2) c = RGB32(72, 238, 255);
                put(TILE_GATE_B, x, y, c);
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                bool b = (x == 0 || x == 15 || y == 0 || y == 15);
                uint32_t c = b ? RGB32(30, 32, 42) : ((x < 8) ? RGB32(246, 188, 42) : RGB32(58, 224, 252));
                if (y >= 6 && y <= 9 && x >= 6 && x <= 9) c = RGB32(255, 255, 255);
                put(TILE_SWITCH_TOGGLE, x, y, c);
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                bool b = (x == 0 || x == 15 || y == 0 || y == 15);
                uint32_t c = b ? RGB32(20, 44, 62) : RGB32(44, 96, 134);
                int dx = x - 8, dy = y - 8;
                int r2 = dx * dx + dy * dy;
                if ((r2 >= 18 && r2 <= 36) || (dx == 0 && r2 <= 36) || (dy == 0 && r2 <= 36)) {
                    c = RGB32(102, 244, 255);
                }
                put(TILE_VALVE, x, y, c);
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                uint32_t c = (y < 4) ? RGB32(255, 168, 42) : pal.solidMain;
                if (y == 0) c = RGB32(255, 242, 168);
                if (x == 0 || x == 15 || y == 15) c = pal.solidDark;
                put(TILE_DELAY_PAD, x, y, c);
            }
        }

        const uint32_t swCols[5] = {
            RGB32(84, 214, 118), RGB32(72, 198, 255), RGB32(214, 112, 255),
            RGB32(255, 178, 62), RGB32(255, 108, 148)
        };
        for (int s = 0; s < 5; ++s) {
            TileId tid = static_cast<TileId>(TILE_RUNE_SW_1 + s);
            for (int y = 0; y < 16; ++y) {
                for (int x = 0; x < 16; ++x) {
                    bool b = (x == 0 || x == 15 || y == 0 || y == 15);
                    bool inR = (x >= 3 && x <= 12 && y >= 3 && y <= 12);
                    uint32_t c = b ? RGB32(24, 22, 34) : (inR ? swCols[s] : RGB32(62, 66, 86));
                    put(tid, x, y, c);
                }
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                bool b = (x == 0 || x == 15 || y == 0 || y == 15);
                uint32_t c = b ? RGB32(42, 22, 58) : RGB32(118, 56, 162);
                if ((x == 7 || x == 8) || (y == 7 || y == 8)) c = RGB32(255, 206, 68);
                put(TILE_GATE_PUZZLE, x, y, c);
            }
        }

        for (int y = 0; y < 16; ++y) {
            for (int x = 0; x < 16; ++x) {
                int dx = x - 8, dy = y - 8;
                int r2 = dx * dx + dy * dy;
                uint32_t c = RGB32(52, 42, 68);
                if (x == 0 || x == 15 || y == 0 || y == 15) c = RGB32(24, 18, 34);
                else if (r2 <= 8)  c = RGB32(255, 250, 220);
                else if (r2 <= 24) c = RGB32(255, 72, 58);
                else if (r2 <= 44) c = RGB32(255, 208, 62);
                put(TILE_SHOOT_TARGET, x, y, c);
            }
        }

        for (int y = 10; y < 16; ++y) {
            put(TILE_SIGN, 7, y, RGB32(82, 52, 26));
            put(TILE_SIGN, 8, y, RGB32(118, 76, 38));
        }
        for (int y = 2; y < 11; ++y) {
            for (int x = 1; x < 15; ++x) {
                bool edge = (x == 1 || x == 14 || y == 2 || y == 10);
                uint32_t c = edge ? RGB32(68, 42, 20) : RGB32(198, 148, 82);
                if (!edge && (y == 4 || y == 6 || y == 8) && x >= 3 && x <= 12) c = RGB32(255, 244, 198);
                put(TILE_SIGN, x, y, c);
            }
        }

        // Precompute tight non-empty row bounds and fully-opaque row masks for fast masked blitting.
        for (int t = 0; t < TILE_COUNT; ++t) {
            uint8_t slot = kTileSlot[t];
            if (slot >= BAKED_SLOTS) {
                rowFirst[t]      = TILE_SIZE;
                rowLast[t]       = 0;
                opaqueRowMask[t] = 0u;
                continue;
            }
            uint8_t firstR = TILE_SIZE;
            uint8_t lastR  = 0;
            uint16_t mask  = 0u;
            for (int y = 0; y < TILE_SIZE; ++y) {
                const uint32_t* row = pixels[slot] + y * TILE_SIZE;
                int nonZero = 0;
                for (int x = 0; x < TILE_SIZE; ++x) {
                    if (row[x] != 0u) ++nonZero;
                }
                if (nonZero > 0) {
                    if (firstR == TILE_SIZE) firstR = static_cast<uint8_t>(y);
                    lastR = static_cast<uint8_t>(y);
                    if (nonZero == TILE_SIZE) mask |= static_cast<uint16_t>(1u << y);
                }
            }
            rowFirst[t]      = firstR;
            rowLast[t]       = lastR;
            opaqueRowMask[t] = mask;
        }
    }
};

// 14x15 dinosaur sprite template (facing right):
// '.' transparent, 'O' outline, 'B' body, 'H' highlight, 'C' belly, 'S' spikes,
// 'A' role accent (cap / goggles / crown), 'W' eye white, 'E' eye pupil.
constexpr const char* kDinoBodyRows[15] = {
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
    "...OOB.OBO....",
    "...OO...OO....",
    ".............."
};

inline void PutPxClip(uint32_t* fb, int x, int y, uint32_t col, int fbW = LOGIC_W, int fbH = LOGIC_H) noexcept {
    if (static_cast<unsigned>(x) < static_cast<unsigned>(fbW) &&
        static_cast<unsigned>(y) < static_cast<unsigned>(fbH)) {
        fb[y * fbW + x] = col;
    }
}

inline void FillRectNoClip(uint32_t* fb, int x, int y, int w, int h, uint32_t col, int fbW) noexcept {
    uint32_t* row = fb + y * fbW + x;
    for (int py = 0; py < h; ++py) {
        FillSpan32(row, w, col);
        row += fbW;
    }
}

inline void FillRectClip(uint32_t* fb, int x, int y, int w, int h, uint32_t col, int fbW = LOGIC_W, int fbH = LOGIC_H) noexcept {
    int x0 = MaxVal(0, x);
    int y0 = MaxVal(0, y);
    int x1 = MinVal(fbW, x + w);
    int y1 = MinVal(fbH, y + h);
    const int span = x1 - x0;
    if (span <= 0) return;
    uint32_t* row = fb + y0 * fbW + x0;
    for (int py = y0; py < y1; ++py) {
        FillSpan32(row, span, col);
        row += fbW;
    }
}

// Draws the dinosaur sprite with 4-segment LUT-driven wagging tail, role headgear,
// leg animation, horizontal/gravity flips, and optional AntiGrav direction chevron.
inline void DrawLittleDinosaur(
    uint32_t* fb,
    int screenX,
    int screenY,
    int8_t facing,
    int8_t gravDir,
    uint8_t styleId,
    uint16_t walkPhase,
    uint16_t tailPhase,
    float velX,
    float velY,
    bool onGround,
    bool inWater,
    uint8_t tailExcite,
    uint32_t frameTick,
    bool showGravArrow,
    bool onFlipPad,
    int fbW = LOGIC_W,
    int fbH = LOGIC_H
) noexcept {
    if (styleId >= 3) styleId = 0;
    const DinoPalette& p = kDinoPalettes[styleId];
    const bool flipX = (facing < 0);
    const bool flipY = (gravDir < 0);

    // Offset 14x15 sprite onto 12x14 collision box.
    const int baseX = screenX - 1;
    const int baseY = flipY ? screenY : (screenY - 1);

    // 4-segment wagging tail anchored at local hip (3, 10).
    const int hipLocalX = flipX ? 10 : 3;
    const int hipLocalY = flipY ? 4 : 10;
    const int dirBack   = flipX ? 1 : -1;
    const int dirUp     = flipY ? 1 : -1;

    int absVx = static_cast<int>(AbsF(velX));
    int amp = inWater ? 3 : ((absVx > 45) ? 3 : 2);
    if (tailExcite > 0) amp += 1;
    int velLag = Clamp(static_cast<int>((velY * static_cast<float>(gravDir)) / 140.0f), -2, 2);

    int w0 = ((FastSin64(tailPhase) * amp) >> 8);
    int w1 = ((FastSin64(tailPhase - 8u)  * amp) >> 7);
    int w2 = ((FastSin64(tailPhase - 16u) * (amp + 1)) >> 7) + (velLag >> 1);
    int w3 = ((FastSin64(tailPhase - 24u) * (amp + 2)) >> 7) + velLag;
    // Clamp adjacent vertical delta to <= 1 px so segments stay connected.
    w1 = Clamp(w1, w0 - 1, w0 + 1);
    w2 = Clamp(w2, w1 - 1, w1 + 1);
    w3 = Clamp(w3, w2 - 1, w2 + 1);

    int t0x = baseX + hipLocalX + dirBack * 1;
    int t0y = baseY + hipLocalY + dirUp * w0;
    int t1x = baseX + hipLocalX + dirBack * 3;
    int t1y = baseY + hipLocalY + dirUp * w1;
    int t2x = baseX + hipLocalX + dirBack * 5;
    int t2y = baseY + hipLocalY + dirUp * w2;
    int t3x = baseX + hipLocalX + dirBack * 7;
    int t3y = baseY + hipLocalY + dirUp * w3;

    // Outline pass first so segments fuse seamlessly.
    FillRectClip(fb, t0x - 1, t0y - 2, 4, 5, p.outline, fbW, fbH);
    FillRectClip(fb, t1x - 1, t1y - 2, 4, 5, p.outline, fbW, fbH);
    FillRectClip(fb, t2x - 1, t2y - 1, 4, 4, p.outline, fbW, fbH);
    FillRectClip(fb, t3x - 1, t3y - 1, 3, 3, p.outline, fbW, fbH);

    FillRectClip(fb, t0x, t0y - 1, 2, 3, p.body, fbW, fbH);
    FillRectClip(fb, t1x, t1y - 1, 2, 3, p.body, fbW, fbH);
    PutPxClip(fb, t1x, t1y - dirUp * 2, p.spike, fbW, fbH);
    FillRectClip(fb, t2x, t2y,     2, 2, p.body, fbW, fbH);
    PutPxClip(fb, t2x, t2y - dirUp, p.highlight, fbW, fbH);
    PutPxClip(fb, t3x, t3y, p.highlight, fbW, fbH);
    PutPxClip(fb, t3x + dirBack, t3y, p.body, fbW, fbH);

    if (styleId == 1) {
        int snX = baseX + (flipX ? 11 : 2);
        int snY = baseY + (flipY ? 9 : 2);
        FillRectClip(fb, snX, snY, 2, 4, p.accent, fbW, fbH);
        PutPxClip(fb, snX, flipY ? (snY + 4) : (snY - 1), RGB32(255, 255, 255), fbW, fbH);
    }

    const bool blink = ((frameTick & 127u) >= 122u);
    const int legFrame = (!onGround) ? 3 : ((absVx > 8) ? static_cast<int>((walkPhase >> 3) & 3u) : 0);

    for (int sy = 0; sy < 12; ++sy) {
        const char* row = kDinoBodyRows[sy];
        for (int sx = 0; sx < 14; ++sx) {
            char ch = row[sx];
            if (ch == '.') continue;

            uint32_t col = p.body;
            switch (ch) {
                case 'O': col = p.outline; break;
                case 'B': col = p.body; break;
                case 'H': col = p.highlight; break;
                case 'C': col = p.belly; break;
                case 'S': col = p.spike; break;
                case 'A':
                    if (styleId == 1 && sy == 1 && (sx < 5 || sx > 9)) col = p.body;
                    else col = p.accent;
                    break;
                case 'W': col = blink ? p.body : ((styleId == 1) ? RGB32(196, 250, 255) : p.eyeW); break;
                case 'E': col = blink ? p.outline : p.pupil; break;
            }
            if (styleId == 1 && sy == 3 && (sx == 6 || sx == 9)) col = p.accent;
            if (styleId == 1 && sy == 2 && (sx == 7 || sx == 8)) col = p.accent;
            if (styleId == 0 && sy == 2 && sx >= 9 && sx <= 11) col = p.accent;

            int dx = flipX ? (13 - sx) : sx;
            int dy = flipY ? (14 - sy) : sy;
            PutPxClip(fb, baseX + dx, baseY + dy, col, fbW, fbH);
        }
    }

    int l1x = 4, l1y = 12, l2x = 8, l2y = 12;
    if (inWater) {
        int kick = ((walkPhase >> 3) & 1) ? 1 : -1;
        l1x = 3; l1y = 12 + (kick > 0 ? 1 : 0);
        l2x = 7; l2y = 12 + (kick < 0 ? 1 : 0);
    } else if (legFrame == 3) {
        l1x = 3; l1y = 11;
        l2x = 8; l2y = 12;
    } else if (legFrame == 1) {
        l1x = 2; l1y = 12;
        l2x = 9; l2y = 12;
    } else if (legFrame == 2) {
        l1x = 5; l1y = 12;
        l2x = 7; l2y = 12;
    }

    auto drawFoot = [&](int fx, int fy) {
        for (int dy = 0; dy < 3; ++dy) {
            for (int dx = 0; dx < 3; ++dx) {
                uint32_t c = (dy == 2 || dx == 0) ? p.outline : p.body;
                if (dy == 2 && dx == 2) c = p.belly;
                int rx = flipX ? (13 - (fx + dx)) : (fx + dx);
                int ry = flipY ? (14 - (fy + dy)) : (fy + dy);
                PutPxClip(fb, baseX + rx, baseY + ry, c, fbW, fbH);
            }
        }
    };
    drawFoot(l1x, l1y);
    drawFoot(l2x, l2y);

    if (showGravArrow) {
        int ax = screenX + 6;
        int pulse = ((frameTick >> 3) & 1) ? 1 : 0;
        int ay = (gravDir > 0) ? (screenY + 16 + pulse) : (screenY - 5 - pulse);
        uint32_t arrowCol = onFlipPad ? RGB32(255, 255, 130) : RGB32(72, 248, 255);
        if (gravDir > 0) {
            for (int dx = -2; dx <= 2; ++dx) PutPxClip(fb, ax + dx, ay,     arrowCol, fbW, fbH);
            for (int dx = -1; dx <= 1; ++dx) PutPxClip(fb, ax + dx, ay + 1, arrowCol, fbW, fbH);
            PutPxClip(fb, ax, ay + 2, RGB32(255, 255, 255), fbW, fbH);
        } else {
            PutPxClip(fb, ax, ay, RGB32(255, 255, 255), fbW, fbH);
            for (int dx = -1; dx <= 1; ++dx) PutPxClip(fb, ax + dx, ay + 1, arrowCol, fbW, fbH);
            for (int dx = -2; dx <= 2; ++dx) PutPxClip(fb, ax + dx, ay + 2, arrowCol, fbW, fbH);
        }
    }
}

} // namespace dino
