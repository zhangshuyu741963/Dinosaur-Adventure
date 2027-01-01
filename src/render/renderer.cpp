#include "render/renderer.hpp"
#include "render/font5x7.hpp"
#include "math/math_util.hpp"
#include <cstdio>
#include <cstring>

namespace dino {

namespace {

inline int FloorDiv16(int v) noexcept {
    return (v >= 0) ? (v >> 4) : -(((-v) + 15) >> 4);
}

} // namespace

void Renderer::Init() noexcept {
    std::memset(fb_, 0, sizeof(fb_));
    std::memset(skyLut_, 0, sizeof(skyLut_));
    std::memset(waterLut_, 0, sizeof(waterLut_));
    std::memset(waterTopSheenLut_, 0, sizeof(waterTopSheenLut_));
    viewW_         = LOGIC_W;
    viewH_         = LOGIC_H;
    cachedSkyH_    = 0;
    cachedTileX_   = -999;
    cachedTileY_   = -999;
    cachedVersion_ = 0;
    cachedTheme_   = 0xFF;
}

void Renderer::SetViewport(int w, int h) noexcept {
    int cw = Clamp(w, LOGIC_W, MAX_VIEW_W);
    int ch = Clamp(h, LOGIC_H, MAX_VIEW_H);
    if (cw * ch > MAX_FB_PIXELS) {
        cw = Clamp(MAX_FB_PIXELS / ch, LOGIC_W, MAX_VIEW_W);
    }
    viewW_ = cw;
    viewH_ = ch;
}

void Renderer::Clear(uint32_t color) noexcept {
    FillSpan32(fb_, viewW_ * viewH_, color);
}

void Renderer::DrawRect(int x, int y, int w, int h, uint32_t color) noexcept {
    FillRectClip(fb_, x, y, w, h, color, viewW_, viewH_);
}

void Renderer::DrawRectOutline(int x, int y, int w, int h, uint32_t color) noexcept {
    if (w <= 0 || h <= 0) return;
    FillRectClip(fb_, x, y, w, 1, color, viewW_, viewH_);
    FillRectClip(fb_, x, y + h - 1, w, 1, color, viewW_, viewH_);
    FillRectClip(fb_, x, y, 1, h, color, viewW_, viewH_);
    FillRectClip(fb_, x + w - 1, y, 1, h, color, viewW_, viewH_);
}

void Renderer::DrawText(int x, int y, const char* text, uint32_t color, int scale, bool shadow) noexcept {
    if (!text) return;
    int cx = x;
    const int stepX = 6 * scale;
    while (*text) {
        char ch = *text++;
        if (ch == '\n') {
            cx = x;
            y += 8 * scale;
            continue;
        }
        const uint8_t* glyph = GetGlyph5x7(ch);
        for (int row = 0; row < 7; ++row) {
            uint8_t bits = glyph[row];
            for (int col = 0; col < 5; ++col) {
                if (bits & (1u << (4 - col))) {
                    int px = cx + col * scale;
                    int py = y + row * scale;
                    if (shadow) FillRectClip(fb_, px + 1, py + 1, scale, scale, RGB32(12, 14, 20), viewW_, viewH_);
                    FillRectClip(fb_, px, py, scale, scale, color, viewW_, viewH_);
                }
            }
        }
        cx += stepX;
    }
}

void Renderer::EnsureThemeAndSky(uint8_t theme) noexcept {
    if (theme >= 5) theme = 0;
    if (cachedTheme_ != theme) {
        atlas_.Bake(theme);
        cachedTheme_ = theme;
        cachedSkyH_  = 0;
    }
    if (cachedSkyH_ != viewH_) {
        const ThemePalette& pal = kThemes[theme];
        const int h = MaxVal(1, viewH_);
        for (int y = 0; y < viewH_; ++y) {
            skyLut_[y]           = LerpColor(pal.skyTop, pal.skyBot, (y * 256) / h);
            waterLut_[y]         = LerpColor(skyLut_[y], pal.waterDeep, 192);
            waterTopSheenLut_[y] = LerpColor(skyLut_[y], pal.waterSurface, 192);
        }
        cachedSkyH_ = viewH_;
    }
}

void Renderer::BlitTileOpaque32(int sx, int sy, TileId tid) noexcept {
    const uint32_t* src = atlas_.GetTilePixels(static_cast<uint8_t>(tid));
    if (!src) return;
    if (sx >= 0 && sy >= 0 && sx + TILE_SIZE <= viewW_ && sy + TILE_SIZE <= viewH_) {
        uint32_t* dst = fb_ + sy * viewW_ + sx;
#if DINO_HAS_SSE2
        for (int r = 0; r < TILE_SIZE; ++r) {
            const uint32_t* srow = src + r * TILE_SIZE;
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst),      _mm_load_si128(reinterpret_cast<const __m128i*>(srow)));
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + 4),  _mm_load_si128(reinterpret_cast<const __m128i*>(srow + 4)));
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + 8),  _mm_load_si128(reinterpret_cast<const __m128i*>(srow + 8)));
            _mm_storeu_si128(reinterpret_cast<__m128i*>(dst + 12), _mm_load_si128(reinterpret_cast<const __m128i*>(srow + 12)));
            dst += viewW_;
        }
#else
        for (int r = 0; r < TILE_SIZE; ++r) {
            std::memcpy(dst, src + r * TILE_SIZE, TILE_SIZE * sizeof(uint32_t));
            dst += viewW_;
        }
#endif
        return;
    }
    int r0 = MaxVal(0, -sy);
    int r1 = MinVal(TILE_SIZE, viewH_ - sy);
    int c0 = MaxVal(0, -sx);
    int c1 = MinVal(TILE_SIZE, viewW_ - sx);
    if (r0 >= r1 || c0 >= c1) return;
    const size_t copyBytes = static_cast<size_t>(c1 - c0) * sizeof(uint32_t);
    for (int r = r0; r < r1; ++r) {
        std::memcpy(fb_ + (sy + r) * viewW_ + (sx + c0), src + r * TILE_SIZE + c0, copyBytes);
    }
}

void Renderer::BlitTileMasked32(int sx, int sy, TileId tid) noexcept {
    const int firstR = atlas_.rowFirst[tid];
    if (firstR >= TILE_SIZE) return;
    const uint32_t* src = atlas_.GetTilePixels(static_cast<uint8_t>(tid));
    if (!src) return;
    const int lastR = atlas_.rowLast[tid];
    const uint16_t opMask = atlas_.opaqueRowMask[tid];
    if (sx >= 0 && sx + TILE_SIZE <= viewW_ && sy + firstR >= 0 && sy + lastR < viewH_) {
        uint32_t* drow = fb_ + (sy + firstR) * viewW_ + sx;
#if DINO_HAS_SSE2
        const __m128i zero = _mm_setzero_si128();
        for (int r = firstR; r <= lastR; ++r) {
            const uint32_t* srow = src + r * TILE_SIZE;
            if ((opMask & (1u << r)) != 0u) {
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow),      _mm_load_si128(reinterpret_cast<const __m128i*>(srow)));
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 4),  _mm_load_si128(reinterpret_cast<const __m128i*>(srow + 4)));
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 8),  _mm_load_si128(reinterpret_cast<const __m128i*>(srow + 8)));
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 12), _mm_load_si128(reinterpret_cast<const __m128i*>(srow + 12)));
            } else {
                for (int c = 0; c < TILE_SIZE; c += 4) {
                    __m128i s = _mm_load_si128(reinterpret_cast<const __m128i*>(srow + c));
                    __m128i d = _mm_loadu_si128(reinterpret_cast<const __m128i*>(drow + c));
                    __m128i isZero = _mm_cmpeq_epi32(s, zero);
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + c), _mm_or_si128(_mm_and_si128(isZero, d), s));
                }
            }
            drow += viewW_;
        }
#else
        for (int r = firstR; r <= lastR; ++r) {
            const uint32_t* srow = src + r * TILE_SIZE;
            if ((opMask & (1u << r)) != 0u) {
                std::memcpy(drow, srow, TILE_SIZE * sizeof(uint32_t));
            } else {
                for (int c = 0; c < TILE_SIZE; ++c) {
                    uint32_t px = srow[c];
                    if (px != 0u) drow[c] = px;
                }
            }
            drow += viewW_;
        }
#endif
        return;
    }
    const int r0 = MaxVal(firstR, -sy);
    const int r1 = MinVal(lastR + 1, viewH_ - sy);
    const int c0 = MaxVal(0, -sx);
    const int c1 = MinVal(TILE_SIZE, viewW_ - sx);
    if (r0 >= r1 || c0 >= c1) return;
    const size_t copyBytes = static_cast<size_t>(c1 - c0) * sizeof(uint32_t);
    for (int r = r0; r < r1; ++r) {
        uint32_t* drow = fb_ + (sy + r) * viewW_;
        const uint32_t* srow = src + r * TILE_SIZE;
        if ((opMask & (1u << r)) != 0u) {
            std::memcpy(drow + sx + c0, srow + c0, copyBytes);
        } else {
            for (int c = c0; c < c1; ++c) {
                uint32_t px = srow[c];
                if (px != 0u) drow[sx + c] = px;
            }
        }
    }
}

void Renderer::DrawPuzzleBoard(const TileMap& map, int sx, int sy, Language lang, UiOverlay* ui) noexcept {
    int anchorX = sx + 52;
    int anchorY = sy - 10;

    if (ui) {
        constexpr int16_t kHudTopSafeY = 20;
        if (map.puzzleMode == PUZ_SEQUENCE) {
            UiCmd* p = ui->BeginAutoPanel(anchorX, anchorY, 190, UiCol::BG1, UiCol::LINE_HI, true, true, UI_STYLE_ROUND, kHudTopSafeY);
            ui->AddPanelLine(p, Tr(lang, T_CLUE_SEQ_TITLE), UiCol::ACCENT, 0);
            char sbuf[96];
            std::snprintf(sbuf, sizeof(sbuf), Tr(lang, T_CLUE_SEQ_HINT),
                          map.seqExpected[0] + 1, map.seqExpected[1] + 1, map.seqExpected[2] + 1, map.seqProgress);
            ui->AddPanelLine(p, sbuf, map.puzzleSolved ? UiCol::OK : UiCol::INK, 1);
        } else if (map.puzzleMode == PUZ_3SAT) {
            UiCmd* p = ui->BeginAutoPanel(anchorX + 16, anchorY, 210, UiCol::BG1,
                                          map.puzzleSolved ? UiCol::OK : UiCol::LINE_HI, true, true, UI_STYLE_ROUND, kHudTopSafeY);
            char hdr[128];
            std::snprintf(hdr, sizeof(hdr), "%s  X1=%d X2=%d X3=%d %s",
                          Tr(lang, T_CLUE_3SAT_TITLE),
                          (map.satMask & 1) ? 1 : 0, (map.satMask & 2) ? 1 : 0, (map.satMask & 4) ? 1 : 0,
                          map.puzzleSolved ? Tr(lang, T_CLUE_OPEN) : Tr(lang, T_CLUE_LOCK));
            ui->AddPanelLine(p, hdr, map.puzzleSolved ? UiCol::OK : UiCol::ACCENT, 0);
            const char* clZh[4] = {"1: X1 或 X2", "2: 非X1 或 X3", "3: 非X2 或 非X3", "4: X1 且 X3"};
            const char* clEn[4] = {"1: X1 OR X2", "2: NOT X1 OR X3", "3: NOT X2 OR NOT X3", "4: X1 AND X3"};
            const char** cl = (lang == LANG_ZH) ? clZh : clEn;
            const char* okTag = (lang == LANG_ZH) ? "[亮]" : "[ON]";
            const char* noTag = (lang == LANG_ZH) ? "[灭]" : "[OFF]";
            for (int i = 0; i < 4; ++i) {
                bool ok = map.Eval3SatClause(i);
                char line[64];
                std::snprintf(line, sizeof(line), "%s   %s", ok ? okTag : noTag, cl[i]);
                ui->AddPanelLine(p, line,
                                 ok ? UiCol::INK : UiCol::MID, 0,
                                 ok ? UiCol::OK : UiCol::DANGER);
            }
        } else if (map.puzzleMode == PUZ_SUBSET_SUM) {
            UiCmd* p = ui->BeginAutoPanel(anchorX + 12, anchorY, 210, UiCol::BG1,
                                          map.puzzleSolved ? UiCol::OK : UiCol::LINE_HI, true, true, UI_STYLE_ROUND, kHudTopSafeY);
            ui->AddPanelLine(p, Tr(lang, T_CLUE_SUBSET_TITLE), UiCol::ACCENT, 0);
            char sb[96];
            std::snprintf(sb, sizeof(sb), Tr(lang, T_CLUE_SUBSET_HINT),
                          map.CurrentSubsetSum(), map.subsetTarget,
                          map.puzzleSolved ? Tr(lang, T_CLUE_OPEN) : Tr(lang, T_CLUE_LOCK));
            ui->AddPanelLine(p, sb, map.puzzleSolved ? UiCol::OK : UiCol::INK, 1);
        }
        return;
    }

    int bx = Clamp(sx - 8, 4, MaxVal(4, viewW_ - 180));
    int topOff = (map.puzzleMode == PUZ_3SAT) ? 14 : ((map.puzzleMode == PUZ_SUBSET_SUM) ? 6 : 0);
    int minBy = 20 + topOff;
    int by = Clamp(sy - 54, minBy, MaxVal(minBy, viewH_ - 58));
    if (map.puzzleMode == PUZ_SEQUENCE) {
        char sbuf[40];
        std::snprintf(sbuf, sizeof(sbuf), "%d -> %d -> %d (%d/3)",
                      map.seqExpected[0] + 1, map.seqExpected[1] + 1, map.seqExpected[2] + 1, map.seqProgress);
        int bw = MaxVal(128, static_cast<int>(std::strlen(sbuf)) * 6 + 14);
        DrawRect(bx, by, bw, 32, RGB32(22, 24, 38));
        DrawRectOutline(bx, by, bw, 32, RGB32(255, 214, 72));
        DrawText(bx + 5, by + 4, "WALL CLUE ORDER:", RGB32(255, 226, 98), 1, false);
        DrawText(bx + 5, by + 16, sbuf, map.puzzleSolved ? RGB32(96, 255, 148) : RGB32(148, 242, 255), 1, false);
    } else if (map.puzzleMode == PUZ_3SAT) {
        DrawRect(bx, by - 14, 172, 52, RGB32(18, 22, 36));
        DrawRectOutline(bx, by - 14, 172, 52, map.puzzleSolved ? RGB32(82, 255, 138) : RGB32(120, 224, 255));
        DrawText(bx + 5, by - 10, "3-SAT LOCK (ALL GREEN):", RGB32(255, 224, 88), 1, false);
        const char* cl[4] = {"C1:X1+X2", "C2:!X1+X3", "C3:!X2+!X3", "C4:X1&X3"};
        for (int i = 0; i < 4; ++i) {
            bool ok = map.Eval3SatClause(i);
            int cx = bx + 5 + (i & 1) * 82;
            int cy = by + 2 + (i >> 1) * 12;
            DrawRect(cx, cy + 1, 5, 5, ok ? RGB32(68, 252, 122) : RGB32(246, 64, 58));
            DrawText(cx + 8, cy, cl[i], ok ? RGB32(168, 255, 188) : RGB32(255, 180, 180), 1, false);
        }
        char st[40];
        std::snprintf(st, sizeof(st), "X1=%d X2=%d X3=%d",
                      (map.satMask & 1) ? 1 : 0, (map.satMask & 2) ? 1 : 0, (map.satMask & 4) ? 1 : 0);
        DrawText(bx + 5, by + 26, st, RGB32(214, 238, 255), 1, false);
    } else if (map.puzzleMode == PUZ_SUBSET_SUM) {
        char sb[40];
        std::snprintf(sb, sizeof(sb), "SUM: %02d / %02d %s", map.CurrentSubsetSum(), map.subsetTarget, map.puzzleSolved ? "[OPEN]" : "[LOCK]");
        int bw = MaxVal(174, static_cast<int>(std::strlen(sb)) * 6 + 14);
        DrawRect(bx, by - 6, bw, 36, RGB32(24, 18, 38));
        DrawRectOutline(bx, by - 6, bw, 36, map.puzzleSolved ? RGB32(82, 255, 138) : RGB32(255, 198, 72));
        DrawText(bx + 5, by - 2, "SUBSET-SUM {2,4,5,7,9}", RGB32(255, 224, 88), 1, false);
        DrawText(bx + 5, by + 12, sb, map.puzzleSolved ? RGB32(92, 255, 142) : RGB32(154, 242, 255), 1, false);
    }
}

void Renderer::DrawGem(int sx, int sy, uint8_t kind, uint32_t frameTick) noexcept {
    int bob = (FastSin64((frameTick >> 1) + static_cast<uint32_t>(sx)) * 2) >> 7;
    int cx = sx + 8;
    int cy = sy + 8 + bob;

    uint32_t mainC = RGB32(255, 214, 48);
    uint32_t hiC   = RGB32(255, 252, 200);
    if (kind == 1)      { mainC = RGB32(62, 234, 98);  hiC = RGB32(214, 255, 224); }
    else if (kind == 2) { mainC = RGB32(54, 218, 255); hiC = RGB32(220, 252, 255); }
    else if (kind == 3) { mainC = RGB32(198, 92, 255); hiC = RGB32(246, 214, 255); }

    for (int dy = -4; dy <= 4; ++dy) {
        int hw = 4 - ((dy < 0) ? -dy : dy);
        for (int dx = -hw; dx <= hw; ++dx) {
            bool edge = (dx == -hw || dx == hw);
            uint32_t c = edge ? RGB32(20, 18, 28) : ((dx < 0 && dy < 0) ? hiC : mainC);
            PutPxClip(fb_, cx + dx, cy + dy, c, viewW_, viewH_);
        }
    }
}

void Renderer::DrawEntity(const EntityPool& pool, uint16_t id, int sx, int sy, uint32_t frameTick) noexcept {
    uint8_t k = pool.kind[id];
    bool squashed = (pool.flags[id] & EFLAG_SQUASHED) != 0;
    bool faceL = (pool.flags[id] & EFLAG_FACING_L) != 0;
    const int vw = viewW_, vh = viewH_;

    if (k == ENT_WALKER) {
        if (sx >= 0 && sy >= 0 && sx + 14 <= vw && sy + 14 <= vh) {
            if (squashed) {
                FillRectNoClip(fb_, sx, sy + 9, 14, 5, HazardCol::OUTLINE, vw);
                FillRectNoClip(fb_, sx + 1, sy + 10, 12, 3, HazardCol::FILL, vw);
                return;
            }
            FillRectNoClip(fb_, sx + 1, sy + 2, 12, 10, HazardCol::OUTLINE, vw);
            FillRectNoClip(fb_, sx + 2, sy + 3, 10, 8, HazardCol::FILL, vw);
            FillRectNoClip(fb_, sx + 3, sy + 3, 4, 2, HazardCol::GLINT, vw);
            int ex = faceL ? (sx + 3) : (sx + 8);
            FillRectNoClip(fb_, ex, sy + 6, 3, 3, RGB32(255, 255, 255), vw);
            fb_[(sy + 7) * vw + (faceL ? ex : (ex + 2))] = RGB32(16, 12, 20);
            int step = ((frameTick >> 3) & 1) ? 1 : 0;
            FillRectNoClip(fb_, sx + 2 + step, sy + 12, 3, 2, HazardCol::OUTLINE, vw);
            FillRectNoClip(fb_, sx + 9 - step, sy + 12, 3, 2, HazardCol::OUTLINE, vw);
            return;
        }
        if (squashed) {
            FillRectClip(fb_, sx, sy + 9, 14, 5, HazardCol::OUTLINE, vw, vh);
            FillRectClip(fb_, sx + 1, sy + 10, 12, 3, HazardCol::FILL, vw, vh);
            return;
        }
        FillRectClip(fb_, sx + 1, sy + 2, 12, 10, HazardCol::OUTLINE, vw, vh);
        FillRectClip(fb_, sx + 2, sy + 3, 10, 8, HazardCol::FILL, vw, vh);
        FillRectClip(fb_, sx + 3, sy + 3, 4, 2, HazardCol::GLINT, vw, vh);
        int ex = faceL ? (sx + 3) : (sx + 8);
        FillRectClip(fb_, ex, sy + 6, 3, 3, RGB32(255, 255, 255), vw, vh);
        PutPxClip(fb_, faceL ? ex : (ex + 2), sy + 7, RGB32(16, 12, 20), vw, vh);
        int step = ((frameTick >> 3) & 1) ? 1 : 0;
        FillRectClip(fb_, sx + 2 + step, sy + 12, 3, 2, HazardCol::OUTLINE, vw, vh);
        FillRectClip(fb_, sx + 9 - step, sy + 12, 3, 2, HazardCol::OUTLINE, vw, vh);
    } else if (k == ENT_FLYER) {
        if (sx >= 2 && sy >= 2 && sx + 16 <= vw && sy + 11 <= vh) {
            if (squashed) { FillRectNoClip(fb_, sx + 1, sy + 6, 12, 4, HazardCol::FILL, vw); return; }
            int wingY = ((frameTick >> 2) & 1) ? (sy - 2) : (sy + 2);
            FillRectNoClip(fb_, sx - 2, wingY, 5, 4, RGB32(248, 248, 255), vw);
            FillRectNoClip(fb_, sx + 11, wingY, 5, 4, RGB32(248, 248, 255), vw);
            FillRectNoClip(fb_, sx + 1, sy + 1, 12, 10, HazardCol::OUTLINE, vw);
            FillRectNoClip(fb_, sx + 2, sy + 2, 10, 8, RGB32(255, 118, 38), vw);
            FillRectNoClip(fb_, sx + 4, sy + 3, 6, 2, HazardCol::GLINT, vw);
            FillRectNoClip(fb_, sx + 4, sy + 6, 2, 2, RGB32(255, 255, 255), vw);
            FillRectNoClip(fb_, sx + 8, sy + 6, 2, 2, RGB32(255, 255, 255), vw);
            return;
        }
        if (squashed) { FillRectClip(fb_, sx + 1, sy + 6, 12, 4, HazardCol::FILL, vw, vh); return; }
        int wingY = ((frameTick >> 2) & 1) ? (sy - 2) : (sy + 2);
        FillRectClip(fb_, sx - 2, wingY, 5, 4, RGB32(248, 248, 255), vw, vh);
        FillRectClip(fb_, sx + 11, wingY, 5, 4, RGB32(248, 248, 255), vw, vh);
        FillRectClip(fb_, sx + 1, sy + 1, 12, 10, HazardCol::OUTLINE, vw, vh);
        FillRectClip(fb_, sx + 2, sy + 2, 10, 8, RGB32(255, 118, 38), vw, vh);
        FillRectClip(fb_, sx + 4, sy + 3, 6, 2, HazardCol::GLINT, vw, vh);
        FillRectClip(fb_, sx + 4, sy + 6, 2, 2, RGB32(255, 255, 255), vw, vh);
        FillRectClip(fb_, sx + 8, sy + 6, 2, 2, RGB32(255, 255, 255), vw, vh);
    } else if (k == ENT_SWIMMER) {
        if (sx >= 2 && sy >= 0 && sx + 16 <= vw && sy + 12 <= vh) {
            if (squashed) { FillRectNoClip(fb_, sx + 1, sy + 6, 12, 4, HazardCol::FILL, vw); return; }
            int wag = ((frameTick >> 3) & 1) ? 1 : -1;
            int finX = faceL ? (sx + 13) : (sx - 2);
            FillRectNoClip(fb_, finX, sy + 4 + wag, 3, 4, HazardCol::STRIPE, vw);
            FillRectNoClip(fb_, sx + 1, sy + 1, 12, 10, HazardCol::OUTLINE, vw);
            FillRectNoClip(fb_, sx + 2, sy + 2, 10, 8, HazardCol::FILL, vw);
            FillRectNoClip(fb_, sx + 3, sy + 2, 5, 2, HazardCol::GLINT, vw);
            fb_[sy * vw + sx + 6] = HazardCol::GLINT;
            fb_[(sy + 11) * vw + sx + 6] = HazardCol::GLINT;
            int ex = faceL ? (sx + 3) : (sx + 9);
            FillRectNoClip(fb_, ex, sy + 4, 2, 2, RGB32(255, 255, 255), vw);
            fb_[(sy + 5) * vw + ex] = RGB32(16, 12, 18);
            return;
        }
        if (squashed) { FillRectClip(fb_, sx + 1, sy + 6, 12, 4, HazardCol::FILL, vw, vh); return; }
        int wag = ((frameTick >> 3) & 1) ? 1 : -1;
        int finX = faceL ? (sx + 13) : (sx - 2);
        FillRectClip(fb_, finX, sy + 4 + wag, 3, 4, HazardCol::STRIPE, vw, vh);
        FillRectClip(fb_, sx + 1, sy + 1, 12, 10, HazardCol::OUTLINE, vw, vh);
        FillRectClip(fb_, sx + 2, sy + 2, 10, 8, HazardCol::FILL, vw, vh);
        FillRectClip(fb_, sx + 3, sy + 2, 5, 2, HazardCol::GLINT, vw, vh);
        PutPxClip(fb_, sx + 6, sy, HazardCol::GLINT, vw, vh);
        PutPxClip(fb_, sx + 6, sy + 11, HazardCol::GLINT, vw, vh);
        int ex = faceL ? (sx + 3) : (sx + 9);
        FillRectClip(fb_, ex, sy + 4, 2, 2, RGB32(255, 255, 255), vw, vh);
        PutPxClip(fb_, ex, sy + 5, RGB32(16, 12, 18), vw, vh);
    } else if (k == ENT_HEART_PICKUP) {
        int bob = (FastSin64(frameTick >> 1) * 2) >> 7;
        DrawHeartIcon(sx + 1, sy + 1 + bob, true);
    } else if (k == ENT_BERRY_PICKUP) {
        int bob = (FastSin64(frameTick >> 1) * 2) >> 7;
        FillRectClip(fb_, sx + 1, sy + 2 + bob, 8, 7, RGB32(24, 18, 32), vw, vh);
        FillRectClip(fb_, sx + 2, sy + 3 + bob, 6, 5, RGB32(255, 68, 178), vw, vh);
        FillRectClip(fb_, sx + 3, sy + 1 + bob, 4, 2, RGB32(72, 224, 96), vw, vh);
        PutPxClip(fb_, sx + 3, sy + 4 + bob, RGB32(255, 232, 248), vw, vh);
    } else if (k == ENT_PLAYER_SHOT) {
        int pulse = ((frameTick >> 1) & 1);
        FillRectClip(fb_, sx - 1, sy - 1, 10, 10, RGB32(220, 62, 24), vw, vh);
        FillRectClip(fb_, sx, sy, 8, 8, RGB32(255, 168, 36), vw, vh);
        FillRectClip(fb_, sx + 2, sy + 2 - pulse, 4, 4, RGB32(255, 252, 210), vw, vh);
    } else if (k == ENT_BOSS_SHOT) {
        int bw = static_cast<int>(pool.w[id]);
        int bh = static_cast<int>(pool.h[id]);
        if (pool.flags[id] & EFLAG_BOSS_BARRIER) {
            bool telegraphing = (pool.timer[id] < 0.55f);
            if (telegraphing) {
                if ((frameTick >> 1) & 1) {
                    DrawRectOutline(sx, sy, bw, bh, RGB32(255, 236, 72));
                    FillRectClip(fb_, sx + bw / 2 - 1, sy, 2, bh, RGB32(255, 180, 56), vw, vh);
                }
            } else {
                FillRectClip(fb_, sx, sy, bw, bh, RGB32(82, 16, 48), vw, vh);
                FillRectClip(fb_, sx + 2, sy, bw - 4, bh, RGB32(255, 58, 148), vw, vh);
                int glow = ((frameTick >> 1) & 1) ? 4 : 3;
                FillRectClip(fb_, sx + glow, sy, MaxVal(2, bw - glow * 2), bh, RGB32(255, 240, 210), vw, vh);
            }
        } else {
            uint32_t core = HazardCol::FILL;
            if (pool.flags[id] & EFLAG_BOSS_DEPTH)     core = RGB32(62, 218, 255);
            else if (pool.flags[id] & EFLAG_BOSS_BEAM) core = RGB32(214, 72, 255);
            else if (pool.flags[id] & EFLAG_BOSS_WAVE) core = RGB32(255, 148, 38);
            FillRectClip(fb_, sx, sy, bw, bh, HazardCol::OUTLINE, vw, vh);
            FillRectClip(fb_, sx + 1, sy + 1, bw - 2, bh - 2, core, vw, vh);
            FillRectClip(fb_, sx + 3, sy + 2, MaxVal(2, bw - 6), MaxVal(2, bh - 6), HazardCol::GLINT, vw, vh);
        }
    } else if (k == ENT_FLOAT_RAFT) {
        int rw = static_cast<int>(pool.w[id]);
        int rh = static_cast<int>(pool.h[id]);
        FillRectClip(fb_, sx, sy, rw, rh, RGB32(52, 34, 18), vw, vh);
        FillRectClip(fb_, sx + 1, sy + 1, rw - 2, 4, RGB32(224, 168, 82), vw, vh);
        FillRectClip(fb_, sx + 2, sy + 5, rw - 4, rh - 6, RGB32(98, 224, 242), vw, vh);
        for (int px = sx + 6; px < sx + rw - 4; px += 8) {
            FillRectClip(fb_, px, sy + 1, 2, 4, RGB32(118, 74, 34), vw, vh);
        }
    } else if (k == ENT_VEHICLE) {
        int vww = static_cast<int>(pool.w[id]);
        int vhh = static_cast<int>(pool.h[id]);
        bool active = (pool.flags[id] & EFLAG_ACTIVE_MECH) != 0;
        FillRectClip(fb_, sx, sy, vww, vhh, RGB32(28, 32, 44), vw, vh);
        FillRectClip(fb_, sx + 1, sy + 1, vww - 2, 4, RGB32(255, 196, 52), vw, vh);
        FillRectClip(fb_, sx + 2, sy + 5, vww - 4, vhh - 6, RGB32(84, 134, 198), vw, vh);
        uint32_t jetCol = active ? (((frameTick >> 1) & 1) ? RGB32(92, 255, 255) : RGB32(255, 220, 72)) : RGB32(128, 138, 158);
        FillRectClip(fb_, sx + 3, sy + vhh - 2, 6, 3, jetCol, vw, vh);
        FillRectClip(fb_, sx + vww - 9, sy + vhh - 2, 6, 3, jetCol, vw, vh);
        if (active) FillRectClip(fb_, sx - 4, sy + 4, 4, 3, RGB32(255, 180, 48), vw, vh);
    } else if (k == ENT_CHASER) {
        int cw = static_cast<int>(pool.w[id]);
        int ch = static_cast<int>(pool.h[id]);
        bool active = (pool.flags[id] & EFLAG_ACTIVE_MECH) != 0;
        bool roaring = active && (pool.timer[id] < 0.45f);
        int jx = roaring ? (((frameTick >> 1) & 1u) ? 2 : -2) : 0;
        int rx = sx + jx;
        int spin = static_cast<int>((frameTick >> 1) & 3u);
        uint32_t bodyCol = roaring ? RGB32(255, 112, 48) : (active ? RGB32(236, 48, 42) : RGB32(126, 62, 68));
        uint32_t eyeCol  = roaring ? RGB32(255, 255, 224) : (active ? RGB32(255, 236, 62) : RGB32(180, 140, 92));
        FillRectClip(fb_, rx, sy, cw, ch, HazardCol::OUTLINE, vw, vh);
        FillRectClip(fb_, rx + 2, sy + 2, cw - 4, ch - 4, bodyCol, vw, vh);
        FillRectClip(fb_, rx + 5, sy + 5, cw - 10, ch - 10, RGB32(42, 22, 34), vw, vh);
        FillRectClip(fb_, rx + (faceL ? 5 : 8) + (spin & 1), sy + 7, 6, 5, eyeCol, vw, vh);
        FillRectClip(fb_, rx - 2, sy + 4 + spin * 2, 3, 3, HazardCol::GLINT, vw, vh);
        FillRectClip(fb_, rx + cw - 1, sy + 4 + ((3 - spin) * 2), 3, 3, HazardCol::GLINT, vw, vh);
        FillRectClip(fb_, rx + 4 + spin * 2, sy - 2, 3, 3, HazardCol::GLINT, vw, vh);
    }
}

void Renderer::DrawBoss(const BossState& boss, int camX, int camY, float alpha, uint32_t frameTick) noexcept {
    if (!boss.active || boss.defeated) return;
    Vec2 ip = LerpVec2(boss.prevPos, boss.pos, alpha);
    int sx = FastFloor(ip.x) - camX;
    int sy = FastFloor(ip.y) - camY;
    int dirBack = (boss.facing < 0) ? 1 : -1;
    const int vw = viewW_, vh = viewH_;

    int w0 = (FastSin64(boss.tailPhase) * 2) >> 7;
    int w1 = Clamp((FastSin64(boss.tailPhase - 14u) * 4) >> 7, w0 - 2, w0 + 2);
    int tx0 = sx + ((boss.facing < 0) ? 31 : -5);
    int ty0 = sy + 20 + w0;
    int tx1 = tx0 + dirBack * 6;
    int ty1 = sy + 20 + w1;
    FillRectClip(fb_, tx0, ty0, 9, 8, RGB32(26, 16, 34), vw, vh);
    FillRectClip(fb_, tx0 + 1, ty0 + 1, 7, 6, (boss.arenaPhase >= 3) ? RGB32(218, 42, 62) : RGB32(168, 38, 56), vw, vh);
    FillRectClip(fb_, tx1, ty1, 8, 6, RGB32(26, 16, 34), vw, vh);
    FillRectClip(fb_, tx1 + 1, ty1 + 1, 6, 4, RGB32(246, 188, 52), vw, vh);

    bool hurtFlash = (boss.hurtTimer > 0.0f) && (((frameTick >> 1) & 1u) != 0u);
    uint32_t baseArmor = (boss.arenaPhase >= 3) ? RGB32(210, 32, 48) : ((boss.arenaPhase == 2) ? RGB32(178, 42, 78) : RGB32(164, 36, 54));
    uint32_t armor  = hurtFlash ? RGB32(255, 255, 255) : baseArmor;
    uint32_t trim   = hurtFlash ? RGB32(255, 232, 160) : RGB32(246, 182, 48);
    uint32_t dark   = RGB32(24, 16, 30);

    uint32_t crownCol = (boss.phase == BPHASE_RECOVER) ? RGB32(96, 255, 168) :
                        ((boss.phase == BPHASE_TELEGRAPH) ? RGB32(255, 250, 120) : trim);
    FillRectClip(fb_, sx + 7, sy - 3, 20, 5, dark, vw, vh);
    FillRectClip(fb_, sx + 8, sy - 2, 18, 3, crownCol, vw, vh);

    FillRectClip(fb_, sx, sy, 34, 30, dark, vw, vh);
    FillRectClip(fb_, sx + 2, sy + 2, 30, 26, armor, vw, vh);
    FillRectClip(fb_, sx + 6, sy + 14, 22, 12, RGB32(62, 52, 74), vw, vh);

    uint32_t visorCol = RGB32(255, 58, 58);
    if (boss.intent == INTENT_RETREAT)           visorCol = RGB32(68, 178, 255);
    else if (boss.intent == INTENT_PREPARE_JUMP) visorCol = RGB32(255, 236, 62);
    else if (boss.intent == INTENT_FLANK)        visorCol = RGB32(62, 252, 236);
    int vx = (boss.facing < 0) ? (sx + 4) : (sx + 18);
    FillRectClip(fb_, vx, sy + 6, 12, 5, dark, vw, vh);
    FillRectClip(fb_, vx + 1, sy + 7, 10, 3, visorCol, vw, vh);

    int stompOff = ((frameTick >> 3) & 1);
    FillRectClip(fb_, sx + 4, sy + 29 + stompOff, 9, 5, dark, vw, vh);
    FillRectClip(fb_, sx + 21, sy + 29 + (1 - stompOff), 9, 5, dark, vw, vh);
}

void Renderer::DrawBossDefeated(
    const BossState& boss, int camX, int camY, float alpha, uint32_t frameTick
) noexcept {
    if (!boss.active) return;
    Vec2 ip = LerpVec2(boss.prevPos, boss.pos, alpha);
    int jitterX = (((frameTick >> 1) & 1u) != 0u) ? 2 : -2;
    int sx = FastFloor(ip.x) - camX + jitterX;
    int sy = FastFloor(ip.y) - camY;
    int dirBack = (boss.facing < 0) ? 1 : -1;
    const int vw = viewW_, vh = viewH_;

    int w0 = (FastSin64(boss.tailPhase) * 2) >> 7;
    int w1 = Clamp((FastSin64(boss.tailPhase - 14u) * 3) >> 7, w0 - 2, w0 + 2);
    int tx0 = sx + ((boss.facing < 0) ? 31 : -5);
    int ty0 = sy + 20 + w0;
    int tx1 = tx0 + dirBack * 6;
    int ty1 = sy + 20 + w1;
    uint32_t dark = RGB32(24, 16, 30);
    FillRectClip(fb_, tx0, ty0, 9, 8, dark, vw, vh);
    FillRectClip(fb_, tx0 + 1, ty0 + 1, 7, 6, RGB32(168, 38, 56), vw, vh);
    FillRectClip(fb_, tx1, ty1, 8, 6, dark, vw, vh);
    FillRectClip(fb_, tx1 + 1, ty1 + 1, 6, 4, RGB32(246, 188, 52), vw, vh);

    bool hurtFlash = (((frameTick >> 1) & 1u) != 0u);
    uint32_t armor = hurtFlash ? RGB32(255, 248, 236) : RGB32(168, 38, 58);
    uint32_t crown = hurtFlash ? RGB32(255, 236, 170) : RGB32(94, 90, 102);

    FillRectClip(fb_, sx + 7, sy - 3, 20, 5, dark, vw, vh);
    FillRectClip(fb_, sx + 8, sy - 2, 18, 3, crown, vw, vh);

    FillRectClip(fb_, sx, sy, 34, 30, dark, vw, vh);
    FillRectClip(fb_, sx + 2, sy + 2, 30, 26, armor, vw, vh);
    FillRectClip(fb_, sx + 6, sy + 14, 22, 12, RGB32(62, 52, 74), vw, vh);

    int vx = (boss.facing < 0) ? (sx + 4) : (sx + 18);
    FillRectClip(fb_, vx, sy + 6, 12, 5, dark, vw, vh);
    FillRectClip(fb_, vx + 1, sy + 7, 10, 3, hurtFlash ? RGB32(255, 255, 255) : RGB32(140, 126, 148), vw, vh);

    FillRectClip(fb_, sx + 4, sy + 29, 9, 5, dark, vw, vh);
    FillRectClip(fb_, sx + 21, sy + 29, 9, 5, dark, vw, vh);
}

void Renderer::DrawEndingMeadowBackdrop(float dawnProgress, uint32_t frameTick, int groundY) noexcept {
    const int vw = viewW_;
    const int vh = viewH_;
    const float p = Clamp(dawnProgress, 0.0f, 1.0f);
    const int t256 = FastFloor(p * 256.0f);

    // Smooth dusk-fortress -> warm terracotta dawn -> clear morning meadow sky!
    uint32_t topCol, botCol;
    if (t256 < 128) {
        int k = t256 * 2;
        topCol = LerpColor(RGB32(48, 26, 46), RGB32(82, 74, 134), k);
        botCol = LerpColor(RGB32(106, 46, 56), RGB32(226, 134, 92), k);
    } else {
        int k = (t256 - 128) * 2;
        topCol = LerpColor(RGB32(82, 74, 134), kThemes[0].skyTop, k);
        botCol = LerpColor(RGB32(226, 134, 92), kThemes[0].skyBot, k);
    }

    for (int y = 0; y < vh; ++y) {
        uint32_t c = LerpColor(topCol, botCol, (y * 256) / MaxVal(1, vh));
        FillSpan32(fb_ + y * vw, vw, c);
    }

    // Subtle twilight stars that fade out as morning rises
    if (t256 < 200) {
        int starVis = 256 - (t256 * 256) / 200;
        for (int s = 0; s < 16; ++s) {
            int sx = ((s * 67 + 23) % MaxVal(1, vw));
            int sy = 14 + ((s * 37 + 11) % MaxVal(1, groundY - 56));
            uint32_t sc = LerpColor(topCol, RGB32(250, 246, 224), starVis);
            int sz = (((frameTick / 16u + static_cast<uint32_t>(s)) & 3u) == 0u) ? 2 : 1;
            FillRectClip(fb_, sx, sy, sz, sz, sc, vw, vh);
        }
    }

    // Soft pixel clouds drifting gently across the sky
    auto wrapX = [](int x, int span) noexcept -> int {
        int m = x % span;
        return (m < 0) ? (m + span) : m;
    };
    uint32_t cloudHi = LerpColor(RGB32(248, 218, 198), RGB32(246, 251, 255), t256);
    uint32_t cloudSh = LerpColor(RGB32(212, 146, 124), RGB32(190, 214, 232), t256);
    const int drift = static_cast<int>(frameTick / 8u);
    const int cSpan = 360;
    for (int rep = -1; rep <= (vw / cSpan) + 1; ++rep) {
        int ox = rep * cSpan - wrapX(drift, cSpan);
        auto cloud = [&](int cx, int cy, int w) noexcept {
            FillRectClip(fb_, cx + 4, cy, w - 8, 5, cloudHi, vw, vh);
            FillRectClip(fb_, cx, cy + 4, w, 6, cloudHi, vw, vh);
            FillRectClip(fb_, cx + 8, cy - 3, MaxVal(6, w - 16), 4, cloudHi, vw, vh);
            FillRectClip(fb_, cx + 2, cy + 9, w - 4, 2, cloudSh, vw, vh);
        };
        cloud(ox + 26,  30, 34);
        cloud(ox + 158, 18, 28);
        cloud(ox + 272, 42, 38);
    }

    // Mario rolling green hills grounded cleanly at groundY
    uint32_t hillFill = LerpColor(RGB32(72, 92, 84), kThemes[0].hillFar, t256);
    uint32_t hillSpot = LerpColor(hillFill, kThemes[0].grassEdge, 95);
    uint32_t shrubCol = LerpColor(hillFill, kThemes[0].grassEdge, 145);
    auto hill = [&](int cx, int baseY, int halfW, int h, uint32_t fill, uint32_t spot) noexcept {
        if (cx + halfW <= 0 || cx - halfW >= vw || h <= 0) return;
        const int topY = baseY - h;
        const int dy0 = MaxVal(0, -topY);
        const int dy1 = MinVal(h, vh - topY);
        for (int dy = dy0; dy < dy1; ++dy) {
            int t = ((dy + 1) * 64) / h;
            int rw = (halfW * (t * 2 - ((t * t) >> 6))) >> 6;
            if (rw < 3) rw = 3;
            FillRectClip(fb_, cx - rw, topY + dy, rw * 2, 1, fill, vw, vh);
        }
        if (h >= 24) {
            FillRectClip(fb_, cx - halfW / 4, topY + 8, 3, 5, spot, vw, vh);
            FillRectClip(fb_, cx + halfW / 5, topY + 16, 3, 4, spot, vw, vh);
        }
    };
    const int hSpan = 320;
    for (int rep = -1; rep <= (vw / hSpan) + 1; ++rep) {
        int ox = rep * hSpan - wrapX(static_cast<int>(frameTick / 20u), hSpan);
        hill(ox + 68,  groundY, 58, 52, hillFill, hillSpot);
        hill(ox + 216, groundY, 74, 66, hillFill, hillSpot);
    }
    const int sSpan = 240;
    for (int rep = -1; rep <= (vw / sSpan) + 1; ++rep) {
        int ox = rep * sSpan - wrapX(static_cast<int>(frameTick / 12u), sSpan);
        hill(ox + 44,  groundY + 1, 22, 13, shrubCol, shrubCol);
        hill(ox + 158, groundY + 1, 28, 17, shrubCol, shrubCol);
    }

    // Crisp classic meadow grass strip + dotted warm earth floor
    uint32_t grassHi = LerpColor(RGB32(62, 144, 72), kThemes[0].grassTop, t256);
    uint32_t grassLo = LerpColor(RGB32(44, 108, 56), kThemes[0].grassEdge, t256);
    uint32_t dirtCol = LerpColor(RGB32(106, 72, 46), kThemes[0].solidMain, t256);
    uint32_t speck   = LerpColor(RGB32(78, 52, 34), kThemes[0].solidDark, t256);
    FillRectClip(fb_, 0, groundY, vw, 4, grassHi, vw, vh);
    FillRectClip(fb_, 0, groundY + 4, vw, 2, grassLo, vw, vh);
    FillRectClip(fb_, 0, groundY + 6, vw, vh - (groundY + 6), dirtCol, vw, vh);
    for (int gy = groundY + 10; gy < vh; gy += 12) {
        for (int gx = ((gy & 16) ? 6 : 12); gx < vw; gx += 16) {
            FillRectClip(fb_, gx, gy, 2, 2, speck, vw, vh);
        }
    }
}

void Renderer::DrawParticlesOnly(const ParticlePool& particles, int camX, int camY) noexcept {
    const int vw = viewW_, vh = viewH_;
    for (int i = 0; i < particles.count; ++i) {
        FillRectClip(fb_, FastFloor(particles.x[i]) - camX, FastFloor(particles.y[i]) - camY,
                     particles.size[i], particles.size[i], particles.color[i], vw, vh);
    }
}

void Renderer::DrawDarkVeil(uint8_t alpha255) noexcept {
    if (alpha255 == 0u) return;
    const int total = viewW_ * viewH_;
    if (alpha255 >= 255u) {
        FillSpan32(fb_, total, UiCol::BG0);
        return;
    }
    BlendSpanConst256(fb_, total, UiCol::BG0, static_cast<uint32_t>(alpha255), false);
}

void Renderer::DrawDarkEdgeFade(int topSolidH, int topFadeH, int botFadeH, int botSolidH, int baseAlpha256) noexcept {
    const int vw = viewW_, vh = viewH_;
    for (int y = 0; y < vh; ++y) {
        int alpha = baseAlpha256;
        if (y < topSolidH) {
            alpha = 256;
        } else if (topFadeH > 0 && y < topSolidH + topFadeH) {
            int ta = 256 - ((y - topSolidH) * 256) / topFadeH;
            if (ta > alpha) alpha = ta;
        }
        int fromBot = vh - 1 - y;
        int botA = 0;
        if (fromBot < botSolidH) {
            botA = 256;
        } else if (botFadeH > 0 && fromBot < botSolidH + botFadeH) {
            botA = 256 - ((fromBot - botSolidH) * 256) / botFadeH;
        }
        if (botA > alpha) alpha = botA;
        if (alpha <= 0) continue;
        uint32_t* row = fb_ + y * vw;
        if (alpha >= 256) {
            FillSpan32(row, vw, UiCol::BG0);
        } else {
            BlendSpanConst256(row, vw, UiCol::BG0, static_cast<uint32_t>(alpha), false);
        }
    }
}

void Renderer::DrawHeartIcon(int x, int y, bool filled) noexcept {
    static const char* hSpr[7] = {
        ".##.##.", "#######", "#######", "#######", ".#####.", "..###..", "...#..."
    };
    uint32_t col = filled ? UiCol::DANGER : RGB32(66, 62, 58);
    for (int ry = 0; ry < 7; ++ry) {
        for (int rx = 0; rx < 7; ++rx) {
            if (hSpr[ry][rx] == '#') {
                PutPxClip(fb_, x + rx + 1, y + ry + 1, RGB32(14, 13, 12), viewW_, viewH_);
                PutPxClip(fb_, x + rx, y + ry, (filled && ry == 1 && rx == 1) ? RGB32(255, 214, 212) : col, viewW_, viewH_);
            }
        }
    }
}

void Renderer::DrawParallaxBackdrop(
    uint8_t theme, int camX, int camY, int mapHeightTiles,
    bool floodActive, bool isBossArena, uint32_t frameTick
) noexcept {
    const int vw = viewW_;
    const int vh = viewH_;
    const ThemePalette& pal = kThemes[theme < 5 ? theme : 0];
    auto wrapX = [](int x, int span) noexcept -> int {
        int m = x % span;
        return (m < 0) ? (m + span) : m;
    };

    auto drawCloud = [&](int cx, int cy, int w) noexcept {
        uint32_t hi  = RGB32(246, 251, 255);
        uint32_t sh  = LerpColor(pal.skyBot, RGB32(190, 214, 232), 140);
        FillRectClip(fb_, cx + 4, cy, w - 8, 5, hi, vw, vh);
        FillRectClip(fb_, cx, cy + 4, w, 6, hi, vw, vh);
        FillRectClip(fb_, cx + 8, cy - 3, MaxVal(6, w - 16), 4, hi, vw, vh);
        FillRectClip(fb_, cx + 2, cy + 9, w - 4, 2, sh, vw, vh);
    };

    auto drawMarioHill = [&](int cx, int baseY, int halfW, int h, uint32_t fill, uint32_t spot) noexcept {
        if (cx + halfW <= 0 || cx - halfW >= vw || h <= 0) return;
        const int topY = baseY - h;
        const int dy0 = MaxVal(0, -topY);
        const int dy1 = MinVal(h, vh - topY);
        for (int dy = dy0; dy < dy1; ++dy) {
            int t = ((dy + 1) * 64) / h;
            int rw = (halfW * (t * 2 - ((t * t) >> 6))) >> 6;
            if (rw < 3) rw = 3;
            FillRectClip(fb_, cx - rw, topY + dy, rw * 2, 1, fill, vw, vh);
        }
        if (h >= 24) {
            FillRectClip(fb_, cx - halfW / 4, topY + 8, 3, 5, spot, vw, vh);
            FillRectClip(fb_, cx + halfW / 5, topY + 16, 3, 4, spot, vw, vh);
        }
    };

    if (theme == 0) {
        // Classic Mario Green Meadow: upper-sky clouds + rolling distant meadow grounded to a continuous horizon band.
        const int drift = static_cast<int>(frameTick / 10u);
        const int cloudShiftY = Clamp(camY / 6, 0, 14);
        const int cSpan = 360;
        for (int rep = -1; rep <= (vw / cSpan) + 1; ++rep) {
            int ox = rep * cSpan - wrapX((camX / 7) + drift, cSpan);
            drawCloud(ox + 28,  34 - cloudShiftY, 34);
            drawCloud(ox + 148, 22 - cloudShiftY, 26);
            drawCloud(ox + 258, 46 - cloudShiftY, 38);
        }
        const int worldGroundY = (mapHeightTiles <= 17) ? (14 * TILE_SIZE) : (16 * TILE_SIZE);
        const int horizonY = Clamp(worldGroundY - (camY * 3) / 4, 152, vh - 10);
        const uint32_t hillSpot = LerpColor(pal.hillFar, pal.grassEdge, 95);
        const uint32_t shrubCol = LerpColor(pal.hillFar, pal.grassEdge, 145);
        // Continuous distant meadow landmass below hills so hills never float over pits or vertical pans.
        FillRectClip(fb_, 0, horizonY, vw, vh - horizonY, pal.hillFar, vw, vh);
        const int hSpan = 320;
        for (int rep = -1; rep <= (vw / hSpan) + 1; ++rep) {
            int ox = rep * hSpan - wrapX(camX / 5, hSpan);
            drawMarioHill(ox + 68,  horizonY, 56, 54, pal.hillFar, hillSpot);
            drawMarioHill(ox + 214, horizonY, 74, 70, pal.hillFar, hillSpot);
        }
        const int sSpan = 240;
        for (int rep = -1; rep <= (vw / sSpan) + 1; ++rep) {
            int ox = rep * sSpan - wrapX((camX * 2) / 5, sSpan);
            drawMarioHill(ox + 44,  horizonY + 2, 22, 14, shrubCol, shrubCol);
            drawMarioHill(ox + 152, horizonY + 2, 28, 18, shrubCol, shrubCol);
        }
    } else if (theme == 1) {
        // Aqua Sanctuary: bright clouds + distant stone sanctuary arches firmly planted on a waterline causeway.
        const int drift = static_cast<int>(frameTick / 12u);
        const int cloudShiftY = Clamp(camY / 6, 0, 12);
        const int cSpan = 360;
        for (int rep = -1; rep <= (vw / cSpan) + 1; ++rep) {
            int ox = rep * cSpan - wrapX((camX / 7) + drift, cSpan);
            drawCloud(ox + 34,  26 - cloudShiftY, 36);
            drawCloud(ox + 190, 38 - cloudShiftY, 28);
            drawCloud(ox + 300, 20 - cloudShiftY, 32);
        }
        (void)floodActive;
        // Anchor distant arches permanently to the main canal/harbour waterline (row 12) so toggling the valve never lifts them into mid-air.
        const int waterWorldY = (mapHeightTiles <= 17) ? (8 * TILE_SIZE) : (12 * TILE_SIZE);
        const int waterSurfY  = Clamp(waterWorldY - camY, 92, vh - 20);
        const uint32_t archCol   = LerpColor(pal.skyBot, pal.hillFar, 130);
        const uint32_t plinthCol = LerpColor(pal.skyBot, pal.hillFar, 160);
        // Continuous distant stone causeway right at the waterline (strictly y < waterSurfY so water stays clean).
        FillRectClip(fb_, 0, waterSurfY - 4, vw, 4, plinthCol, vw, vh);
        const int aSpan = 280;
        for (int rep = -1; rep <= (vw / aSpan) + 1; ++rep) {
            int ox = rep * aSpan - wrapX(camX / 5, aSpan);
            const int h1 = 48;
            FillRectClip(fb_, ox + 40,  waterSurfY - h1,     12, h1, archCol, vw, vh);
            FillRectClip(fb_, ox + 92,  waterSurfY - h1,     12, h1, archCol, vw, vh);
            FillRectClip(fb_, ox + 36,  waterSurfY - h1 - 5, 72, 7,  archCol, vw, vh);
            const int h2 = 38;
            FillRectClip(fb_, ox + 178, waterSurfY - h2,     10, h2, archCol, vw, vh);
            FillRectClip(fb_, ox + 218, waterSurfY - h2,     10, h2, archCol, vw, vh);
            FillRectClip(fb_, ox + 174, waterSurfY - h2 - 5, 58, 6,  archCol, vw, vh);
        }
    } else if (theme == 2) {
        // Inverted Citadel: sparse twinkling stars + ceiling-rooted upper spires and floor-rooted lower spires.
        const int sSpan = 240;
        for (int rep = -1; rep <= (vw / sSpan) + 1; ++rep) {
            int ox = rep * sSpan - wrapX(camX / 8, sSpan);
            static const int sx[8] = {18, 52, 94, 126, 158, 184, 208, 228};
            static const int sy[8] = {36, 78, 48, 106, 62, 132, 42, 92};
            for (int i = 0; i < 8; ++i) {
                bool bright = (((frameTick >> 4) + static_cast<uint32_t>(i)) & 3u) == 0u;
                uint32_t sc = bright ? RGB32(218, 214, 255) : RGB32(126, 118, 176);
                FillRectClip(fb_, ox + sx[i], sy[i], bright ? 2 : 1, bright ? 2 : 1, sc, vw, vh);
            }
        }
        const uint32_t spire = LerpColor(pal.skyTop, pal.hillFar, 160);
        const int tSpan = 260;
        // Continuous distant horizon base at bottom and ceiling overhang at top so spires are firmly rooted.
        FillRectClip(fb_, 0, vh - 18, vw, 18, spire, vw, vh);
        for (int rep = -1; rep <= (vw / tSpan) + 1; ++rep) {
            int ox = rep * tSpan - wrapX(camX / 5, tSpan);
            // Lower spires rooted solidly to vh
            FillRectClip(fb_, ox + 46,  vh - 76, 22, 76, spire, vw, vh);
            FillRectClip(fb_, ox + 52,  vh - 90, 10, 14, spire, vw, vh);
            // Upper inverted spires rooted solidly to y = 0
            FillRectClip(fb_, ox + 168, 0,       18, 58, spire, vw, vh);
            FillRectClip(fb_, ox + 173, 58,      8,  12, spire, vw, vh);
        }
    } else if (theme == 3) {
        // Underground Logic Mines: full-height ceiling-to-floor cavern columns + timber crossbeam + chained lantern.
        const uint32_t colDark  = LerpColor(pal.skyTop, RGB32(16, 22, 30), 110);
        const uint32_t chainCol = RGB32(72, 76, 86);
        const uint32_t lampCol  = RGB32(226, 166, 86);
        const int beamY = Clamp(24 - camY / 6, 8, 40);
        const int mSpan = 220;
        for (int rep = -1; rep <= (vw / mSpan) + 1; ++rep) {
            int ox = rep * mSpan - wrapX(camX / 4, mSpan);
            // Columns span full height (0 -> vh) so they never float disconnected from ceiling or floor.
            FillRectClip(fb_, ox + 28,  0,     18,  vh, colDark, vw, vh);
            FillRectClip(fb_, ox + 124, 0,     24,  vh, colDark, vw, vh);
            FillRectClip(fb_, ox + 28,  beamY, 120, 6,  colDark, vw, vh);
            // Visible iron suspension rod connecting beam directly to lantern housing.
            FillRectClip(fb_, ox + 83,  beamY + 6,  1, 7, chainCol, vw, vh);
            FillRectClip(fb_, ox + 82,  beamY + 13, 3, 2, chainCol, vw, vh);
            FillRectClip(fb_, ox + 82,  beamY + 15, 3, 4, lampCol,  vw, vh);
        }
    } else {
        // Final Fortress (full-height grounded ramparts) & Boss Arena (anchored to waterline curtain wall).
        const uint32_t farT  = LerpColor(pal.skyTop, RGB32(24, 12, 26), 115);
        const uint32_t nearT = LerpColor(pal.skyTop, RGB32(18, 10, 20), 155);
        const uint32_t slit  = RGB32(198, 124, 72);
        const int baseY = isBossArena
            ? Clamp(12 * TILE_SIZE - camY, 120, vh - 30)
            : vh;
        const int wallTop = isBossArena
            ? (baseY - 12)
            : Clamp(228 - (camY * 2) / 3, 156, vh - 14);
        // Continuous distant fortress curtain wall so towers rise from a real foundation, never floating.
        FillRectClip(fb_, 0, wallTop, vw, baseY - wallTop, farT, vw, vh);
        const int fSpan = 260;
        for (int rep = -1; rep <= (vw / fSpan) + 1; ++rep) {
            int ox = rep * fSpan - wrapX(camX / 5, fSpan);
            const int t1Top = wallTop - 58;
            const int t2Top = wallTop - 42;
            FillRectClip(fb_, ox + 24,  t1Top,     34, baseY - t1Top, farT, vw, vh);
            FillRectClip(fb_, ox + 24,  t1Top - 8, 10, 8,             farT, vw, vh);
            FillRectClip(fb_, ox + 48,  t1Top - 8, 10, 8,             farT, vw, vh);
            FillRectClip(fb_, ox + 136, t2Top,     46, baseY - t2Top, farT, vw, vh);
            FillRectClip(fb_, ox + 140, t2Top - 8, 12, 8,             farT, vw, vh);
            FillRectClip(fb_, ox + 166, t2Top - 8, 12, 8,             farT, vw, vh);
        }
        const int nSpan = 200;
        for (int rep = -1; rep <= (vw / nSpan) + 1; ++rep) {
            int ox = rep * nSpan - wrapX((camX * 2) / 5, nSpan);
            const int n1Top = wallTop - 32;
            const int n2Top = wallTop - 26;
            FillRectClip(fb_, ox + 18,  n1Top,     54, baseY - n1Top, nearT, vw, vh);
            FillRectClip(fb_, ox + 43,  n1Top + 8, 4,  9,             slit,  vw, vh);
            FillRectClip(fb_, ox + 114, n2Top,     62, baseY - n2Top, nearT, vw, vh);
            FillRectClip(fb_, ox + 143, n2Top + 7, 4,  9,             slit,  vw, vh);
        }
    }
}

void Renderer::DrawVignette() noexcept {
    // Smooth 10px linear edge vignette using SSE2 4-pixel horizontal & vertical border blends (100% bit-exact).
    const int vw = viewW_, vh = viewH_;
    constexpr int kBorder = 10;
    static constexpr uint32_t kInvA[kBorder]  = { 236, 238, 240, 242, 244, 246, 248, 250, 252, 254 };
    static constexpr uint32_t kBgRB[kBorder]  = {
        ((20u * 20u) << 16) | (19u * 20u), ((20u * 18u) << 16) | (19u * 18u),
        ((20u * 16u) << 16) | (19u * 16u), ((20u * 14u) << 16) | (19u * 14u),
        ((20u * 12u) << 16) | (19u * 12u), ((20u * 10u) << 16) | (19u * 10u),
        ((20u *  8u) << 16) | (19u *  8u), ((20u *  6u) << 16) | (19u *  6u),
        ((20u *  4u) << 16) | (19u *  4u), ((20u *  2u) << 16) | (19u *  2u)
    };
    static constexpr uint32_t kBgG8[kBorder]  = {
        (20u * 20u) << 8, (20u * 18u) << 8, (20u * 16u) << 8, (20u * 14u) << 8, (20u * 12u) << 8,
        (20u * 10u) << 8, (20u *  8u) << 8, (20u *  6u) << 8, (20u *  4u) << 8, (20u *  2u) << 8
    };
    auto blendVig = [](uint32_t c, uint32_t inv, uint32_t bgRB, uint32_t bgG8) noexcept -> uint32_t {
        const uint32_t rb = (c & 0x00FF00FFu) * inv + bgRB;
        const uint32_t g  = (c & 0x0000FF00u) * inv + bgG8;
        return 0xFF000000u | ((rb >> 8) & 0x00FF00FFu) | ((g >> 8) & 0x0000FF00u);
    };
#if DINO_HAS_SSE2
    const __m128i zero  = _mm_setzero_si128();
    const __m128i vAlph = _mm_set1_epi32(static_cast<int>(0xFF000000u));
    auto makeInvPair = [](int a0, int a1) noexcept -> __m128i {
        short i0 = static_cast<short>(256 - a0), i1 = static_cast<short>(256 - a1);
        return _mm_set_epi16(i1, i1, i1, i1, i0, i0, i0, i0);
    };
    auto makeBgPair = [](int a0, int a1) noexcept -> __m128i {
        return _mm_set_epi16(0, static_cast<short>(20 * a1), static_cast<short>(20 * a1), static_cast<short>(19 * a1),
                             0, static_cast<short>(20 * a0), static_cast<short>(20 * a0), static_cast<short>(19 * a0));
    };
    // Left border x=0..3 (a=20,18,16,14), x=4..7 (a=12,10,8,6)
    const __m128i lInv0L = makeInvPair(20, 18), lInv0H = makeInvPair(16, 14);
    const __m128i lBg0L  = makeBgPair(20, 18),  lBg0H  = makeBgPair(16, 14);
    const __m128i lInv1L = makeInvPair(12, 10), lInv1H = makeInvPair(8, 6);
    const __m128i lBg1L  = makeBgPair(12, 10),  lBg1H  = makeBgPair(8, 6);
    // Right border vw-8..vw-5 (a=6,8,10,12), vw-4..vw-1 (a=14,16,18,20)
    const __m128i rInv0L = makeInvPair(6, 8),   rInv0H = makeInvPair(10, 12);
    const __m128i rBg0L  = makeBgPair(6, 8),    rBg0H  = makeBgPair(10, 12);
    const __m128i rInv1L = makeInvPair(14, 16), rInv1H = makeInvPair(18, 20);
    const __m128i rBg1L  = makeBgPair(14, 16),  rBg1H  = makeBgPair(18, 20);
    auto blend4Var = [&](uint32_t* p, __m128i invL, __m128i bgL, __m128i invH, __m128i bgH) noexcept {
        __m128i px = _mm_loadu_si128(reinterpret_cast<const __m128i*>(p));
        __m128i lo = _mm_srli_epi16(_mm_add_epi16(_mm_mullo_epi16(_mm_unpacklo_epi8(px, zero), invL), bgL), 8);
        __m128i hi = _mm_srli_epi16(_mm_add_epi16(_mm_mullo_epi16(_mm_unpackhi_epi8(px, zero), invH), bgH), 8);
        _mm_storeu_si128(reinterpret_cast<__m128i*>(p), _mm_or_si128(_mm_packus_epi16(lo, hi), vAlph));
    };
#endif
    const int rLim = MinVal(kBorder, vw);
    for (int y = 0; y < vh; ++y) {
        const int dy = MinVal(y, vh - 1 - y);
        uint32_t* row = fb_ + y * vw;
        if (dy < kBorder) {
            const int midX0 = MinVal(dy, vw);
            const int midX1 = MaxVal(midX0, vw - dy);
            for (int x = 0; x < midX0; ++x) {
                const int d = MinVal(x, vw - 1 - x);
                row[x] = blendVig(row[x], kInvA[d], kBgRB[d], kBgG8[d]);
            }
            if (midX1 > midX0) {
                BlendSpanConst256(row + midX0, midX1 - midX0, UiCol::BG0, 256u - kInvA[dy], false);
            }
            for (int x = midX1; x < vw; ++x) {
                const int d = vw - 1 - x;
                row[x] = blendVig(row[x], kInvA[d], kBgRB[d], kBgG8[d]);
            }
        } else {
#if DINO_HAS_SSE2
            if (vw >= 20) {
                blend4Var(row,          lInv0L, lBg0L, lInv0H, lBg0H);
                blend4Var(row + 4,      lInv1L, lBg1L, lInv1H, lBg1H);
                row[8]      = blendVig(row[8],      kInvA[8], kBgRB[8], kBgG8[8]);
                row[9]      = blendVig(row[9],      kInvA[9], kBgRB[9], kBgG8[9]);
                row[vw - 10]= blendVig(row[vw - 10],kInvA[9], kBgRB[9], kBgG8[9]);
                row[vw - 9] = blendVig(row[vw - 9], kInvA[8], kBgRB[8], kBgG8[8]);
                blend4Var(row + vw - 8, rInv0L, rBg0L, rInv0H, rBg0H);
                blend4Var(row + vw - 4, rInv1L, rBg1L, rInv1H, rBg1H);
                continue;
            }
#endif
            for (int x = 0; x < rLim; ++x) {
                const uint32_t inv = kInvA[x], bgRB = kBgRB[x], bgG8 = kBgG8[x];
                row[x] = blendVig(row[x], inv, bgRB, bgG8);
                row[vw - 1 - x] = blendVig(row[vw - 1 - x], inv, bgRB, bgG8);
            }
        }
    }
}

void Renderer::DrawWorld(
    const TileMap& map,
    const PlayerState& player,
    const RoleDef& role,
    const EntityPool& pool,
    const SpatialGrid& grid,
    const ParticlePool& particles,
    const BossState* boss,
    Vec2 camPos,
    float alpha,
    uint32_t frameTick,
    const HudInfo& hud,
    RenderStats& stats,
    UiOverlay* ui
) noexcept {
    const int vw = viewW_;
    const int vh = viewH_;
    const int camX = FastFloor(camPos.x);
    const int camY = FastFloor(camPos.y);
    const int txStart = FloorDiv16(camX);
    const int tyStart = FloorDiv16(camY);
    const int txEnd   = FloorDiv16(camX + vw - 1);
    const int tyEnd   = FloorDiv16(camY + vh - 1);

    const uint8_t theme = (map.themeId < 5) ? map.themeId : 0;
    if (txStart != cachedTileX_ || tyStart != cachedTileY_ ||
        map.visualVersion != cachedVersion_ || theme != cachedTheme_) {
        cachedTileX_   = txStart;
        cachedTileY_   = tyStart;
        cachedVersion_ = map.visualVersion;
        ++stats.staticRebuilds;
    }
    EnsureThemeAndSky(theme);

    const ThemePalette& pal = kThemes[theme];
    const uint32_t wSurf = pal.waterSurface;
    const uint32_t wSurfCrest = LerpColor(wSurf, RGB32(236, 252, 255), 145);
    const int wCrestShift = static_cast<int>((frameTick >> 2) & 15u);

    for (int y = 0; y < vh; ++y) {
        FillSpan32(fb_ + y * vw, vw, skyLut_[y]);
    }

    DrawParallaxBackdrop(theme, camX, camY, map.height, map.floodActive, map.isBossArena, frameTick);

    auto isTileFloodedWater = [&](int tx, int ty) -> bool {
        uint8_t b = map.GetBase(tx, ty);
        if (b == TILE_FLOOD_ZONE) return map.floodActive;
        if (b == TILE_BUBBLE && map.IsDryBasinBubble(tx, ty)) return false;
        return IsTileWaterBase(b);
    };

    auto isOpenGateInWater = [&](int tx, int ty) noexcept -> bool {
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(map.width) ||
            static_cast<unsigned>(ty) >= static_cast<unsigned>(map.height)) return false;
        const int idx = ty * map.width + tx;
        if (map.baseTiles[idx] != TILE_GATE || !IsGateOpen(map.dynState[idx])) return false;
        return isTileFloodedWater(tx - 1, ty) || isTileFloodedWater(tx + 1, ty) || isTileFloodedWater(tx, ty - 1);
    };

    auto isOpenGateInDrainedBasin = [&](int tx, int ty) noexcept -> bool {
        if (map.floodActive) return false;
        if (static_cast<unsigned>(tx) >= static_cast<unsigned>(map.width) ||
            static_cast<unsigned>(ty) >= static_cast<unsigned>(map.height)) return false;
        const int idx = ty * map.width + tx;
        if (map.baseTiles[idx] != TILE_GATE || !IsGateOpen(map.dynState[idx])) return false;
        return map.GetBase(tx - 1, ty) == TILE_FLOOD_ZONE ||
               map.GetBase(tx + 1, ty) == TILE_FLOOD_ZONE ||
               map.GetBase(tx, ty - 1) == TILE_FLOOD_ZONE;
    };

    // Precompute frame-constant 16-pixel water crest and drained-basin grid rows for unclipped SSE2 tiles.
    alignas(16) uint32_t crestRow[TILE_SIZE];
    for (int c = 0; c < TILE_SIZE; ++c) {
        crestRow[c] = (((c + wCrestShift) & 7) < 4) ? wSurfCrest : wSurf;
    }
    const uint32_t kDrainGrid = RGB32(52, 58, 72);
    const uint32_t kDrainFill = RGB32(36, 42, 56);
    alignas(16) uint32_t drainFillRow[TILE_SIZE];
    for (int c = 0; c < TILE_SIZE; ++c) {
        drainFillRow[c] = ((c & 7) == 0) ? kDrainGrid : kDrainFill;
    }
#if DINO_HAS_SSE2
    const __m128i vCrest0 = _mm_load_si128(reinterpret_cast<const __m128i*>(crestRow));
    const __m128i vCrest1 = _mm_load_si128(reinterpret_cast<const __m128i*>(crestRow + 4));
    const __m128i vCrest2 = _mm_load_si128(reinterpret_cast<const __m128i*>(crestRow + 8));
    const __m128i vCrest3 = _mm_load_si128(reinterpret_cast<const __m128i*>(crestRow + 12));
    const __m128i vWSurf  = _mm_set1_epi32(static_cast<int>(wSurf));
    const __m128i vDrGrid = _mm_set1_epi32(static_cast<int>(kDrainGrid));
    const __m128i vDrF0   = _mm_load_si128(reinterpret_cast<const __m128i*>(drainFillRow));
    const __m128i vDrF1   = _mm_load_si128(reinterpret_cast<const __m128i*>(drainFillRow + 4));
    const __m128i vDrF2   = _mm_load_si128(reinterpret_cast<const __m128i*>(drainFillRow + 8));
    const __m128i vDrF3   = _mm_load_si128(reinterpret_cast<const __m128i*>(drainFillRow + 12));
#endif

    auto drawDrainedBackWall = [&](int sx, int sy) noexcept {
#if DINO_HAS_SSE2
        if (sx >= 0 && sy >= 0 && sx + TILE_SIZE <= vw && sy + TILE_SIZE <= vh) {
            uint32_t* drow = fb_ + sy * vw + sx;
            for (int r = 0; r < TILE_SIZE; ++r) {
                if ((r & 7) == 0) {
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow),      vDrGrid);
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 4),  vDrGrid);
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 8),  vDrGrid);
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 12), vDrGrid);
                } else {
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow),      vDrF0);
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 4),  vDrF1);
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 8),  vDrF2);
                    _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 12), vDrF3);
                }
                drow += vw;
            }
            return;
        }
#endif
        int r0 = MaxVal(0, -sy), r1 = MinVal(TILE_SIZE, vh - sy);
        int c0 = MaxVal(0, -sx), c1 = MinVal(TILE_SIZE, vw - sx);
        if (r0 >= r1 || c0 >= c1) return;
        for (int r = r0; r < r1; ++r) {
            uint32_t* drow = fb_ + (sy + r) * vw + sx;
            if ((r & 7) == 0) FillSpan32(drow + c0, c1 - c0, kDrainGrid);
            else std::memcpy(drow + c0, drainFillRow + c0, static_cast<size_t>(c1 - c0) * sizeof(uint32_t));
        }
    };

    auto drawDeepWaterTile = [&](int sx, int sy) noexcept {
#if DINO_HAS_SSE2
        if (sx >= 0 && sy >= 0 && sx + TILE_SIZE <= vw && sy + TILE_SIZE <= vh) {
            uint32_t* drow = fb_ + sy * vw + sx;
            for (int r = 0; r < TILE_SIZE; ++r) {
                const __m128i vc = _mm_set1_epi32(static_cast<int>(waterLut_[sy + r]));
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow),      vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 4),  vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 8),  vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 12), vc);
                drow += vw;
            }
            return;
        }
#endif
        const int r0 = MaxVal(0, -sy);
        const int r1 = MinVal(TILE_SIZE, vh - sy);
        const int c0 = MaxVal(0, -sx);
        const int c1 = MinVal(TILE_SIZE, vw - sx);
        if (r0 >= r1 || c0 >= c1) return;
        const int span = c1 - c0;
        for (int r = r0; r < r1; ++r) {
            FillSpan32(fb_ + (sy + r) * vw + sx + c0, span, waterLut_[sy + r]);
        }
    };

    auto drawWaterTile = [&](int sx, int sy, bool isTopWater) noexcept {
        if (!isTopWater) { drawDeepWaterTile(sx, sy); return; }
#if DINO_HAS_SSE2
        if (sx >= 0 && sy >= 0 && sx + TILE_SIZE <= vw && sy + TILE_SIZE <= vh) {
            uint32_t* drow = fb_ + sy * vw + sx;
            _mm_storeu_si128(reinterpret_cast<__m128i*>(drow),      vCrest0);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 4),  vCrest1);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 8),  vCrest2);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 12), vCrest3);
            drow += vw;
            _mm_storeu_si128(reinterpret_cast<__m128i*>(drow),      vWSurf);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 4),  vWSurf);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 8),  vWSurf);
            _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 12), vWSurf);
            drow += vw;
            {
                const __m128i vc = _mm_set1_epi32(static_cast<int>(waterTopSheenLut_[sy + 2]));
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow),      vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 4),  vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 8),  vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 12), vc);
                drow += vw;
            }
            for (int r = 3; r < TILE_SIZE; ++r) {
                const __m128i vc = _mm_set1_epi32(static_cast<int>(waterLut_[sy + r]));
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow),      vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 4),  vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 8),  vc);
                _mm_storeu_si128(reinterpret_cast<__m128i*>(drow + 12), vc);
                drow += vw;
            }
            return;
        }
#endif
        const int r0 = MaxVal(0, -sy);
        const int r1 = MinVal(TILE_SIZE, vh - sy);
        const int c0 = MaxVal(0, -sx);
        const int c1 = MinVal(TILE_SIZE, vw - sx);
        if (r0 >= r1 || c0 >= c1) return;
        const int span = c1 - c0;
        for (int r = r0; r < r1; ++r) {
            uint32_t* drow = fb_ + (sy + r) * vw + sx;
            if (r == 0) {
                std::memcpy(drow + c0, crestRow + c0, static_cast<size_t>(span) * sizeof(uint32_t));
            } else if (r == 1) {
                FillSpan32(drow + c0, span, wSurf);
            } else {
                const uint32_t solidW = (r == 2) ? waterTopSheenLut_[sy + r] : waterLut_[sy + r];
                FillSpan32(drow + c0, span, solidW);
            }
        }
    };

    static constexpr uint8_t kIsSolidLike[TILE_COUNT] = {
        0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0
    };

    const int mapW = map.width;
    const int mapH = map.height;
    const uint8_t* const basePtr = map.baseTiles;
    const uint8_t* const dynPtr  = map.dynState;

    for (int ty = tyStart; ty <= tyEnd; ++ty) {
        const int sy = ty * TILE_SIZE - camY;
        const bool tyIn = (static_cast<unsigned>(ty) < static_cast<unsigned>(mapH));
        const bool tyInterior = (ty > 0 && ty + 1 < mapH);
        const bool syUnclipped = (sy >= 0 && sy + TILE_SIZE <= vh);
        const int rowOff = ty * mapW;
        int  owRunEnd = -1;
        bool owFlankWater = false;
        bool owFlankDry = false;
        for (int tx = txStart; tx <= txEnd; ++tx) {
            const int sx = tx * TILE_SIZE - camX;
            if (!tyIn || static_cast<unsigned>(tx) >= static_cast<unsigned>(mapW)) {
                // Keep open sky above outdoor levels (L1-L2, theme < 2) on portrait viewports; indoor levels (L3-L6) cap with theme stone.
                if (ty < 0 && !map.isBossArena && theme < 2) continue;
                // Fill out-of-bounds margins (e.g. Boss Arena on ultrawide) with theme stone tiles.
                BlitTileOpaque32(sx, sy, TILE_SOLID);
                continue;
            }
            const int tileIdx = rowOff + tx;
            const uint8_t t = basePtr[tileIdx];

            if (t == TILE_EMPTY) continue;
            if (t == TILE_SOLID || t == TILE_GRASS) {
                BlitTileOpaque32(sx, sy, static_cast<TileId>(t));
                const bool sUp = (ty > 0)       ? (kIsSolidLike[basePtr[tileIdx - mapW]] != 0u) : true;
                const bool sDn = (ty + 1 < mapH)? (kIsSolidLike[basePtr[tileIdx + mapW]] != 0u) : true;
                const bool sLt = (tx > 0)       ? (kIsSolidLike[basePtr[tileIdx - 1]]    != 0u) : true;
                const bool sRt = (tx + 1 < mapW)? (kIsSolidLike[basePtr[tileIdx + 1]]    != 0u) : true;
                (void)tyInterior;
                if (syUnclipped && sx >= 0 && sx + TILE_SIZE <= vw) {
                    uint32_t* tBase = fb_ + sy * vw + sx;
                    if (t == TILE_SOLID && !sUp) FillSpan32(tBase, TILE_SIZE, pal.solidLight);
                    if (!sLt) {
                        uint32_t* p = tBase;
                        for (int r = 0; r < TILE_SIZE; ++r) { *p = pal.solidLight; p += vw; }
                    }
                    if (!sRt) {
                        uint32_t* p = tBase + 15;
                        for (int r = 0; r < TILE_SIZE; ++r) { *p = pal.solidDark; p += vw; }
                    }
                    if (!sDn) FillSpan32(tBase + 15 * vw, TILE_SIZE, pal.solidDark);
                } else {
                    if (t == TILE_SOLID && !sUp) FillRectClip(fb_, sx, sy, 16, 1, pal.solidLight, vw, vh);
                    if (!sLt) FillRectClip(fb_, sx, sy, 1, 16, pal.solidLight, vw, vh);
                    if (!sRt) FillRectClip(fb_, sx + 15, sy, 1, 16, pal.solidDark, vw, vh);
                    if (!sDn) FillRectClip(fb_, sx, sy + 15, 16, 1, pal.solidDark, vw, vh);
                }
                continue;
            }
            switch (t) {
                case TILE_CHECKPOINT:
                case TILE_GOAL:
                case TILE_SECRET_GOAL:
                case TILE_SHOWCASE:
                case TILE_CLUE_WALL:
                    break;
                case TILE_SIGN:
                    BlitTileMasked32(sx, sy, TILE_SIGN);
                    break;
                case TILE_FLOOD_ZONE:
                    if (!map.floodActive) {
                        drawDrainedBackWall(sx, sy);
                    } else {
                        const bool isTop = !isTileFloodedWater(tx, ty - 1) &&
                                           !map.IsSubmergedOneway(tx, ty - 1) &&
                                           !isOpenGateInWater(tx, ty - 1);
                        drawWaterTile(sx, sy, isTop);
                    }
                    break;
                case TILE_BUBBLE:
                    if (map.IsDryBasinBubble(tx, ty)) {
                        BlitTileOpaque32(sx, sy, TILE_GRASS);
                        FillRectClip(fb_, sx + 2, sy + 1, 12, 3, RGB32(46, 54, 68), vw, vh);
                        FillRectClip(fb_, sx + 4, sy + 2, 2, 1, RGB32(112, 152, 178), vw, vh);
                        FillRectClip(fb_, sx + 10, sy + 2, 2, 1, RGB32(112, 152, 178), vw, vh);
                    } else {
                        const bool isTop = !isTileFloodedWater(tx, ty - 1) &&
                                           !map.IsSubmergedOneway(tx, ty - 1) &&
                                           !isOpenGateInWater(tx, ty - 1);
                        drawWaterTile(sx, sy, isTop);
                    }
                    break;
                case TILE_WATER:
                case TILE_CURRENT_R:
                case TILE_CURRENT_L:
                case TILE_CURRENT_U:
                case TILE_WATER_GRATE: {
                    const bool isTop = !isTileFloodedWater(tx, ty - 1) &&
                                       !map.IsSubmergedOneway(tx, ty - 1) &&
                                       !isOpenGateInWater(tx, ty - 1);
                    drawWaterTile(sx, sy, isTop);
                    if (t == TILE_WATER_GRATE) BlitTileMasked32(sx, sy, TILE_WATER_GRATE);
                    break;
                }
                case TILE_BRICK: {
                    const uint8_t d = dynPtr[tileIdx];
                    if (d != DYN_BROKEN && !(d > DYN_INTACT && d <= DYN_BOUNCE_MAX)) {
                        BlitTileOpaque32(sx, sy, TILE_BRICK);
                    }
                    break;
                }
                case TILE_QBLOCK: {
                    const uint8_t d = dynPtr[tileIdx];
                    if (d > DYN_INTACT && d <= DYN_BOUNCE_MAX) break;
                    if (d == DYN_SPENT) {
                        FillRectClip(fb_, sx, sy, 16, 16, RGB32(58, 44, 34), vw, vh);
                        FillRectClip(fb_, sx + 1, sy + 1, 14, 14, RGB32(118, 96, 76), vw, vh);
                        FillRectClip(fb_, sx + 1, sy + 1, 14, 1, RGB32(148, 124, 100), vw, vh);
                        PutPxClip(fb_, sx + 2, sy + 2, RGB32(58, 44, 34), vw, vh);
                        PutPxClip(fb_, sx + 13, sy + 2, RGB32(58, 44, 34), vw, vh);
                        PutPxClip(fb_, sx + 2, sy + 13, RGB32(58, 44, 34), vw, vh);
                        PutPxClip(fb_, sx + 13, sy + 13, RGB32(58, 44, 34), vw, vh);
                    } else {
                        BlitTileOpaque32(sx, sy, TILE_QBLOCK);
                        uint32_t pulse = (frameTick >> 4) & 3u;
                        if (pulse == 1u) {
                            FillRectClip(fb_, sx + 2, sy + 1, 12, 1, RGB32(255, 250, 198), vw, vh);
                        } else if (pulse == 3u) {
                            FillRectClip(fb_, sx + 1, sy + 1, 14, 1, RGB32(226, 166, 36), vw, vh);
                        }
                    }
                    break;
                }
                case TILE_GATE: {
                    const uint8_t d = dynPtr[tileIdx];
                    if (IsGateOpen(d)) {
                        if (isOpenGateInWater(tx, ty)) {
                            bool isTopW = !isTileFloodedWater(tx, ty - 1) && !isOpenGateInWater(tx, ty - 1);
                            drawWaterTile(sx, sy, isTopW);
                        } else if (isOpenGateInDrainedBasin(tx, ty)) {
                            drawDrainedBackWall(sx, sy);
                        }
                        const uint32_t col = RGB32(255, 196, 68);
                        FillRectClip(fb_, sx, sy, 16, 1, col, vw, vh);
                        FillRectClip(fb_, sx, sy + 15, 16, 1, col, vw, vh);
                        FillRectClip(fb_, sx, sy, 1, 16, col, vw, vh);
                        FillRectClip(fb_, sx + 15, sy, 1, 16, col, vw, vh);
                    } else {
                        BlitTileOpaque32(sx, sy, TILE_GATE);
                    }
                    break;
                }
                case TILE_GATE_B:
                    if (!map.toggleChannelB) {
                        const uint32_t col = RGB32(72, 238, 255);
                        FillRectClip(fb_, sx, sy, 16, 1, col, vw, vh);
                        FillRectClip(fb_, sx, sy + 15, 16, 1, col, vw, vh);
                        FillRectClip(fb_, sx, sy, 1, 16, col, vw, vh);
                        FillRectClip(fb_, sx + 15, sy, 1, 16, col, vw, vh);
                    } else {
                        BlitTileOpaque32(sx, sy, TILE_GATE_B);
                    }
                    break;
                case TILE_GATE_PUZZLE: {
                    const uint8_t d = dynPtr[tileIdx];
                    if (map.puzzleSolved || map.delayCompleted || IsGateOpen(d)) {
                        const uint32_t col = RGB32(255, 220, 82);
                        FillRectClip(fb_, sx, sy, 16, 1, col, vw, vh);
                        FillRectClip(fb_, sx, sy + 15, 16, 1, col, vw, vh);
                        FillRectClip(fb_, sx, sy, 1, 16, col, vw, vh);
                        FillRectClip(fb_, sx + 15, sy, 1, 16, col, vw, vh);
                    } else {
                        BlitTileOpaque32(sx, sy, TILE_GATE_PUZZLE);
                    }
                    break;
                }
                case TILE_SWITCH_FLOOR:
                case TILE_SWITCH_CEIL:
                case TILE_SWITCH_TOGGLE:
                case TILE_VALVE:
                case TILE_SHOOT_TARGET:
                case TILE_RUNE_SW_1:
                case TILE_RUNE_SW_2:
                case TILE_RUNE_SW_3:
                case TILE_RUNE_SW_4:
                case TILE_RUNE_SW_5: {
                    const uint8_t d = dynPtr[tileIdx];
                    BlitTileOpaque32(sx, sy, static_cast<TileId>(t));
                    bool ledOn = (t == TILE_SWITCH_TOGGLE) ? map.toggleChannelB
                               : (t == TILE_VALVE)         ? map.floodActive
                               : (t == TILE_SHOOT_TARGET)  ? map.currentsReversed
                               : (d == DYN_SPENT || d == DYN_SWITCH_ON);
                    if (ledOn) {
                        FillRectClip(fb_, sx + 4, sy + 4, 8, 8, RGB32(78, 252, 134), vw, vh);
                    }
                    break;
                }
                case TILE_ONEWAY: {
                    if (tx > owRunEnd) {
                        int lx = tx - 1;
                        while (lx >= 0 && basePtr[rowOff + lx] == TILE_ONEWAY) --lx;
                        int rx = tx + 1;
                        while (rx < mapW && basePtr[rowOff + rx] == TILE_ONEWAY) ++rx;
                        owRunEnd     = rx - 1;
                        owFlankWater = map.IsDirectWater(lx, ty) && map.IsDirectWater(rx, ty);
                        owFlankDry   = (!map.floodActive) &&
                                       map.GetBase(lx, ty) == TILE_FLOOD_ZONE &&
                                       map.GetBase(rx, ty) == TILE_FLOOD_ZONE;
                    }
                    const bool subOw = owFlankWater || map.IsDirectWater(tx, ty - 1);
                    if (subOw) {
                        const bool isTopW = !isTileFloodedWater(tx, ty - 1) && !map.IsSubmergedOneway(tx, ty - 1);
                        drawWaterTile(sx, sy, isTopW);
                    } else if (!map.floodActive && (owFlankDry || map.GetBase(tx, ty - 1) == TILE_FLOOD_ZONE)) {
                        drawDrainedBackWall(sx, sy);
                    }
                    BlitTileMasked32(sx, sy, TILE_ONEWAY);
                    break;
                }
                case TILE_SPIKE_UP:
                case TILE_SPIKE_DOWN:
                    BlitTileMasked32(sx, sy, static_cast<TileId>(t));
                    break;
                default:
                    BlitTileOpaque32(sx, sy, static_cast<TileId>(t));
                    break;
            }
        }
    }

    // Keep TILE_CLUE_WALL active up to 16 tiles off the left viewport edge so puzzle boards remain visible near rightmost switches.
    const int clueMinX = MaxVal(0, txStart - 16);
    if (!hud.hideHud && !hud.isPaused && map.puzzleMode != PUZ_NONE) {
        for (int ty = tyStart; ty <= tyEnd; ++ty) {
            const int sy = ty * TILE_SIZE - camY;
            for (int tx = clueMinX; tx < txStart; ++tx) {
                if (map.InBounds(tx, ty) && map.GetBase(tx, ty) == TILE_CLUE_WALL) {
                    DrawPuzzleBoard(map, tx * TILE_SIZE - camX, sy, hud.lang, ui);
                }
            }
        }
    }
    // Fast Pass-2 lookup: skip ~95% of plain static tiles (empty/solid/grass/water/etc.) without branch chains.
    static constexpr uint8_t kPass2Mask[256] = {
        0, 0, 0, 0, 1, 1, 0, 1, 1, 1, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 0, 1, 1, 1,
        0, 0, 0, 0, 1, 1
    };
    const int p2Tx0 = MaxVal(0, txStart);
    const int p2Tx1 = MinVal(map.width - 1, txEnd);
    const int p2Ty0 = MaxVal(0, tyStart);
    const int p2Ty1 = MinVal(map.height - 1, tyEnd);
    const bool anyGems = (map.totalGems > 0);
    for (int ty = p2Ty0; ty <= p2Ty1; ++ty) {
        const int sy = ty * TILE_SIZE - camY;
        const int rowOff = ty * map.width;
        for (int tx = p2Tx0; tx <= p2Tx1; ++tx) {
            const int idx = rowOff + tx;
            const bool hasGem = anyGems && ((map.gemPresentBits[idx >> 3] & (1u << (idx & 7))) != 0u);
            const uint8_t t = basePtr[idx];
            if (!hasGem && kPass2Mask[t] == 0u) continue;

            const int sx = tx * TILE_SIZE - camX;
            if (hasGem) {
                DrawGem(sx, sy, map.GetGemKind(idx), frameTick);
                if (kPass2Mask[t] == 0u) continue;
            }
            const uint8_t d = dynPtr[idx];

            if ((t == TILE_BRICK || t == TILE_QBLOCK) && d > DYN_INTACT && d <= DYN_BOUNCE_MAX) {
                int lift = (d > 5) ? (DYN_BOUNCE_MAX - d) : d;
                BlitTileOpaque32(sx, sy - lift, static_cast<TileId>(t));
            } else if (t == TILE_CURRENT_R || t == TILE_CURRENT_L) {
                int dir = ((t == TILE_CURRENT_R) ^ map.currentsReversed) ? 1 : -1;
                int shift = static_cast<int>((frameTick >> 1) & 15u);
                uint32_t curCol = map.currentsReversed ? RGB32(255, 236, 128) : RGB32(180, 246, 255);
                int p1 = (dir > 0) ? shift : ((15 - shift) & 15);
                int p2 = (p1 + 8) & 15;
                int s1 = MinVal(3, 16 - p1);
                FillRectClip(fb_, sx + p1, sy + 5, s1, 2, curCol, vw, vh);
                if (s1 < 3) FillRectClip(fb_, sx, sy + 5, 3 - s1, 2, curCol, vw, vh);
                int s2 = MinVal(3, 16 - p2);
                FillRectClip(fb_, sx + p2, sy + 11, s2, 2, curCol, vw, vh);
                if (s2 < 3) FillRectClip(fb_, sx, sy + 11, 3 - s2, 2, curCol, vw, vh);
            } else if (t == TILE_CURRENT_U) {
                int shift = static_cast<int>((frameTick >> 1) & 15u);
                int p1 = (15 - shift) & 15;
                int p2 = (p1 + 8) & 15;
                int s1 = MinVal(4, 16 - p1);
                FillRectClip(fb_, sx + 4, sy + p1, 2, s1, RGB32(198, 252, 255), vw, vh);
                if (s1 < 4) FillRectClip(fb_, sx + 4, sy, 2, 4 - s1, RGB32(198, 252, 255), vw, vh);
                int s2 = MinVal(4, 16 - p2);
                FillRectClip(fb_, sx + 10, sy + p2, 2, s2, RGB32(198, 252, 255), vw, vh);
                if (s2 < 4) FillRectClip(fb_, sx + 10, sy, 2, 4 - s2, RGB32(198, 252, 255), vw, vh);
            } else if (t == TILE_BUBBLE && !map.IsDryBasinBubble(tx, ty)) {
                int b1y = sy + 14 - static_cast<int>((frameTick >> 1) % 14u);
                int b2y = sy + 14 - static_cast<int>(((frameTick >> 1) + 7u) % 14u);
                FillRectClip(fb_, sx + 4, b1y, 4, 4, RGB32(168, 248, 255), vw, vh);
                PutPxClip(fb_, sx + 5, b1y + 1, RGB32(255, 255, 255), vw, vh);
                FillRectClip(fb_, sx + 10, b2y, 3, 3, RGB32(168, 248, 255), vw, vh);
            } else if (t == TILE_CLUE_WALL) {
                if (!hud.hideHud && !hud.isPaused) DrawPuzzleBoard(map, sx, sy, hud.lang, ui);
            } else if (IsTileRuneSwitch(t)) {
                if (!hud.hideHud && !hud.isPaused) {
                    int swIdx = static_cast<int>(t - TILE_RUNE_SW_1);
                    char lbl[8] = {};
                    if (map.puzzleMode == PUZ_SEQUENCE)        std::snprintf(lbl, sizeof(lbl), "%d", swIdx + 1);
                    else if (map.puzzleMode == PUZ_3SAT)       std::snprintf(lbl, sizeof(lbl), "X%d", swIdx + 1);
                    else if (map.puzzleMode == PUZ_SUBSET_SUM) std::snprintf(lbl, sizeof(lbl), "+%d", TileMap::kSubsetWeights[swIdx]);
                    uint32_t col = (d == DYN_SWITCH_ON) ? UiCol::OK : UiCol::INK;
                    if (ui) ui->PushText(sx + 8, sy - 9, lbl, col, 0, true, UI_ALIGN_CENTER);
                    else    DrawText(sx + 2, sy - 9, lbl, col, 1, true);
                }
            } else if (t == TILE_DELAY_PAD && map.delayTriggered && !map.delayCompleted) {
                if (!hud.hideHud && !hud.isPaused) {
                    char cd[16];
                    std::snprintf(cd, sizeof(cd), "%.1fS", map.delayTimer);
                    if (ui) ui->PushText(sx + 8, sy - 10, cd, UiCol::ACCENT, 0, true, UI_ALIGN_CENTER);
                    else    DrawText(sx - 2, sy - 10, cd, UiCol::ACCENT, 1, true);
                }
            } else if (t == TILE_CHECKPOINT) {
                bool active = (d == DYN_SPENT);
                FillRectClip(fb_, sx + 7, sy + 1, 2, 15, RGB32(226, 226, 236), vw, vh);
                int wave = ((frameTick >> 3) & 1);
                FillRectClip(fb_, sx + 9, sy + 2 + wave, 6, 5, active ? RGB32(62, 244, 118) : RGB32(246, 178, 52), vw, vh);
                PutPxClip(fb_, sx + 7, sy, RGB32(255, 240, 120), vw, vh);
            } else if (t == TILE_GOAL) {
                int pulse = (FastSin64(frameTick >> 1) * 2) >> 7;
                FillRectClip(fb_, sx + 1, sy - 14, 14, 30, RGB32(42, 28, 68), vw, vh);
                FillRectClip(fb_, sx + 3, sy - 12, 10, 26, RGB32(255, 206, 56), vw, vh);
                FillRectClip(fb_, sx + 5, sy - 10 + (pulse >> 1), 6, 22, RGB32(118, 248, 255), vw, vh);
                FillRectClip(fb_, sx + 7, sy - 6, 2, 14, RGB32(255, 255, 255), vw, vh);
            } else if (t == TILE_SECRET_GOAL) {
                int pulse = (FastSin64(frameTick >> 1) * 2) >> 7;
                FillRectClip(fb_, sx + 1, sy - 14, 14, 30, RGB32(48, 16, 72), vw, vh);
                FillRectClip(fb_, sx + 3, sy - 12, 10, 26, RGB32(214, 88, 255), vw, vh);
                FillRectClip(fb_, sx + 5, sy - 10 + (pulse >> 1), 6, 22, RGB32(255, 224, 96), vw, vh);
                FillRectClip(fb_, sx + 7, sy - 6, 2, 14, RGB32(255, 255, 255), vw, vh);
            } else if (t == TILE_SIGN) {
                if (!(map.isBossArena && hud.bossSignDismissed)) {
                    int bob = ((frameTick >> 4) & 1);
                    FillRectClip(fb_, sx + 6, sy - 4 - bob, 4, 3, RGB32(255, 232, 92), vw, vh);
                }
            }
        }
    }

    AABB camBox = {camPos.x - 32.0f, camPos.y - 32.0f, static_cast<float>(vw + 64), static_cast<float>(vh + 64)};
    int visEnts = 0;
    grid.QueryAABB(camBox, [&](uint16_t id) -> bool {
        if (!pool.active[id]) return true;
        if (pool.kind[id] == ENT_SWIMMER) {
            int stx = FloorDiv16(FastFloor(pool.posX[id] + pool.w[id] * 0.5f));
            int sty = FloorDiv16(FastFloor(pool.posY[id] + pool.h[id] * 0.5f));
            if (map.IsDrainedFloodTile(stx, sty)) return true;
        }
        int sx = FastFloor(Lerp(pool.prevX[id], pool.posX[id], alpha)) - camX;
        int sy = FastFloor(Lerp(pool.prevY[id], pool.posY[id], alpha)) - camY;
        DrawEntity(pool, id, sx, sy, frameTick);
        ++visEnts;
        return true;
    });
    stats.visibleEnts = visEnts;

    if (boss && boss->active) {
        if (!boss->defeated && (boss->pos.y + boss->h >= boss->floorY - 2.0f)) {
            Vec2 bip = LerpVec2(boss->prevPos, boss->pos, alpha);
            int bsx = FastFloor(bip.x) - camX;
            int bsy = FastFloor(bip.y) - camY + static_cast<int>(boss->h);
            int footTy = FloorDiv16(FastFloor(bip.y + boss->h + 1.0f));
            if (bsy >= 0 && bsy < vh) {
                int x0 = MaxVal(0, bsx + 4), x1 = MinVal(vw, bsx + static_cast<int>(boss->w) - 4);
                uint32_t* drow = fb_ + bsy * vw;
                int lastWtx = -999999;
                bool lastSolid = false;
                for (int x = x0; x < x1; ++x) {
                    int wtx = FloorDiv16(x + camX);
                    if (wtx != lastWtx) {
                        lastWtx = wtx;
                        lastSolid = map.IsSolidFor(wtx, footTy, 0u, 1) || map.IsOneWay(wtx, footTy);
                    }
                    if (lastSolid) drow[x] = BlendHalf(drow[x], RGB32(14, 12, 16));
                }
            }
        }
        DrawBoss(*boss, camX, camY, alpha, frameTick);
    }

    for (int i = 0; i < particles.count; ++i) {
        FillRectClip(fb_, FastFloor(particles.x[i]) - camX, FastFloor(particles.y[i]) - camY,
                     particles.size[i], particles.size[i], particles.color[i], vw, vh);
    }

    if (player.alive) {
        bool flashHide = (player.invulnTimer > 0.0f) && (((frameTick >> 2) & 1u) != 0u);
        if (!flashHide) {
            Vec2 interp = LerpVec2(player.prevPos, player.pos, alpha);
            int px = FastFloor(interp.x) - camX;
            int py = FastFloor(interp.y) - camY;
            if (player.onGround && !player.inWater) {
                int shY = (player.gravDir > 0) ? (py + static_cast<int>(player.h)) : (py - 1);
                int footTy = (player.gravDir > 0)
                    ? FloorDiv16(FastFloor(interp.y + player.h + 1.0f))
                    : FloorDiv16(FastFloor(interp.y - 1.0f));
                if (shY >= 0 && shY < vh) {
                    int x0 = MaxVal(0, px + 2), x1 = MinVal(vw, px + 10);
                    uint32_t* drow = fb_ + shY * vw;
                    int lastWtx = -999999;
                    bool lastSolid = false;
                    for (int x = x0; x < x1; ++x) {
                        int wtx = FloorDiv16(x + camX);
                        if (wtx != lastWtx) {
                            lastWtx = wtx;
                            lastSolid = map.IsSolidFor(wtx, footTy, role.abil, player.gravDir) || map.IsOneWay(wtx, footTy);
                        }
                        if (lastSolid) drow[x] = BlendHalf(drow[x], RGB32(16, 15, 14));
                    }
                }
            }
            DrawLittleDinosaur(
                fb_, px, py,
                player.facing, player.gravDir, role.styleId,
                player.walkPhase, player.tailPhase,
                player.vel.x, player.vel.y,
                player.onGround, player.inWater,
                player.tailExcite, frameTick,
                (role.abil & kFlipGrav) != 0,
                player.onFlipPad,
                vw, vh
            );
            if (player.hasWeapon && player.weaponCooldown <= 0.0f) {
                int fx = px + ((player.facing > 0) ? 13 : -2);
                int fy = py + ((player.gravDir > 0) ? 5 : 8);
                FillRectClip(fb_, fx, fy, 3, 3, RGB32(255, 198, 48), vw, vh);
                PutPxClip(fb_, fx + 1, fy + 1, RGB32(255, 255, 230), vw, vh);
            }
        }
    }

    DrawVignette();

    // 4-directional off-screen active Chaser edge crimson danger glow (matches actual chaser direction).
    if (!hud.hideHud && !hud.isPaused && player.alive && pool.kindCount[ENT_CHASER] > 0u) {
        bool offL = false, offR = false, offT = false, offB = false;
        float distL = 1e9f, distR = 1e9f, distT = 1e9f, distB = 1e9f;
        const float camLeft   = static_cast<float>(camX);
        const float camRight  = camLeft + static_cast<float>(vw);
        const float camTop    = static_cast<float>(camY);
        const float camBottom = camTop  + static_cast<float>(vh);
        for (uint16_t i = 0; i < pool.activeCount; ++i) {
            uint16_t id = pool.denseList[i];
            if (pool.kind[id] != ENT_CHASER || (pool.flags[id] & EFLAG_ACTIVE_MECH) == 0) continue;
            const float chLeft   = Lerp(pool.prevX[id], pool.posX[id], alpha);
            const float chRight  = chLeft + pool.w[id];
            const float chTop    = Lerp(pool.prevY[id], pool.posY[id], alpha);
            const float chBottom = chTop + pool.h[id];
            const bool isL = (chRight  <= camLeft   + 2.0f);
            const bool isR = (chLeft   >= camRight  - 2.0f);
            const bool isT = (chBottom <= camTop    + 2.0f);
            const bool isB = (chTop    >= camBottom - 2.0f);
            if (isL || isR || isT || isB) {
                const float dx = MaxVal(0.0f, MaxVal(camLeft - chRight, chLeft - camRight));
                const float dy = MaxVal(0.0f, MaxVal(camTop - chBottom, chTop - camBottom));
                const float d  = dx + dy;
                if (isL && (!offL || d < distL)) { offL = true; distL = d; }
                if (isR && (!offR || d < distR)) { offR = true; distR = d; }
                if (isT && (!offT || d < distT)) { offT = true; distT = d; }
                if (isB && (!offB || d < distB)) { offB = true; distB = d; }
            }
        }
        if (offL || offR || offT || offB) {
            const float pulse = 0.72f + 0.28f * (static_cast<float>(FastSin64(frameTick * 3u)) / 127.0f);
            auto calcPeakA = [&](float d) noexcept -> int {
                const float prox = Clamp(1.0f - d / 384.0f, 0.38f, 1.0f);
                return Clamp(static_cast<int>(prox * pulse * 172.0f), 42, 178);
            };
            constexpr int kGlowX = 28;
            constexpr int kGlowY = 22;
            uint32_t invA[kGlowX], redRB[kGlowX], redG8[kGlowX];
            auto buildLut = [&](int span, int peakA) noexcept {
                for (int k = 0; k < span; ++k) {
                    const int rem = span - k;
                    const uint32_t a = static_cast<uint32_t>((rem * rem * peakA) / (span * span));
                    invA[k]  = 256u - a;
                    redRB[k] = ((236u * a) << 16) | (36u * a);
                    redG8[k] = (28u * a) << 8;
                }
            };
            auto blendPx = [](uint32_t c, uint32_t inv, uint32_t rbAdd, uint32_t g8Add) noexcept -> uint32_t {
                const uint32_t rb = (c & 0x00FF00FFu) * inv + rbAdd;
                const uint32_t g  = (c & 0x0000FF00u) * inv + g8Add;
                return 0xFF000000u | ((rb >> 8) & 0x00FF00FFu) | ((g >> 8) & 0x0000FF00u);
            };
            if (offL) {
                const int lim = MinVal(kGlowX, vw);
                buildLut(kGlowX, calcPeakA(distL));
                for (int y = 0; y < vh; ++y) {
                    uint32_t* row = fb_ + y * vw;
                    for (int k = 0; k < lim; ++k) row[k] = blendPx(row[k], invA[k], redRB[k], redG8[k]);
                }
            }
            if (offR) {
                const int lim = MinVal(kGlowX, vw);
                buildLut(kGlowX, calcPeakA(distR));
                for (int y = 0; y < vh; ++y) {
                    uint32_t* row = fb_ + y * vw;
                    for (int k = 0; k < lim; ++k) {
                        const int x = vw - 1 - k;
                        row[x] = blendPx(row[x], invA[k], redRB[k], redG8[k]);
                    }
                }
            }
            if (offT) {
                const int lim = MinVal(kGlowY, vh);
                const int peakA = calcPeakA(distT);
                for (int k = 0; k < lim; ++k) {
                    const int rem = kGlowY - k;
                    const uint32_t a = static_cast<uint32_t>((rem * rem * peakA) / (kGlowY * kGlowY));
                    BlendSpanConst256(fb_ + k * vw, vw, RGB32(236, 28, 36), a, false);
                }
            }
            if (offB) {
                const int lim = MinVal(kGlowY, vh);
                const int peakA = calcPeakA(distB);
                for (int k = 0; k < lim; ++k) {
                    const int rem = kGlowY - k;
                    const uint32_t a = static_cast<uint32_t>((rem * rem * peakA) / (kGlowY * kGlowY));
                    BlendSpanConst256(fb_ + (vh - 1 - k) * vw, vw, RGB32(236, 28, 36), a, false);
                }
            }
        }
    }

    if (hud.hideHud || hud.isPaused) {
        return;
    }

    // Whisper-quiet floating 3-capsule dark obsidian HUD (no full-width dark top banner).
    auto drawFbGlassPill = [&](int x, int y, int w, int h) noexcept {
        int x0 = MaxVal(0, x), y0 = MaxVal(0, y);
        int x1 = MinVal(vw, x + w), y1 = MinVal(vh, y + h);
        for (int py = y0; py < y1; ++py) {
            uint32_t* row = fb_ + py * vw;
            for (int px = x0; px < x1; ++px) {
                if ((py == y0 || py == y1 - 1) && (px == x0 || px == x1 - 1)) continue;
                uint32_t bg = BlendHalf(row[px], UiCol::BG0);
                row[px] = BlendHalf(bg, UiCol::BG0);
            }
        }
        FillRectClip(fb_, x + 1, y, w - 2, 1, UiCol::LINE, vw, vh);
        FillRectClip(fb_, x + 1, y + h - 1, w - 2, 1, UiCol::LINE, vw, vh);
        FillRectClip(fb_, x, y + 1, 1, h - 2, UiCol::LINE, vw, vh);
        FillRectClip(fb_, x + w - 1, y + 1, 1, h - 2, UiCol::LINE, vw, vh);
    };

    char buf[96];
    const TextId roleNameIds[3] = {T_ROLE_NAME_0, T_ROLE_NAME_1, T_ROLE_NAME_2};
    const TextId lvlNameIds[MAX_LEVELS] = {T_LVL_NAME_0, T_LVL_NAME_1, T_LVL_NAME_2, T_LVL_NAME_3, T_LVL_NAME_4, T_LVL_NAME_5};

    // Left capsule: Hearts + active role + weapon/gem
    drawFbGlassPill(6, 4, 178, 14);
    for (int h = 0; h < player.maxHp; ++h) DrawHeartIcon(11 + h * 9, 8, h < player.hp);
    FillRectClip(fb_, 40, 7, 1, 8, UiCol::LINE_HI, vw, vh);
    FillRectClip(fb_, 45, 9, 3, 3, UiCol::ROLE[Clamp(hud.roleIdx, 0, 2)], vw, vh);

    if (hud.swapCooldown > 0.0f) {
        std::snprintf(buf, sizeof(buf), "%s(%.1fs)",
                      Tr(hud.lang, roleNameIds[Clamp(hud.roleIdx, 0, 2)]), hud.swapCooldown);
    } else {
        std::snprintf(buf, sizeof(buf), "%s",
                      Tr(hud.lang, roleNameIds[Clamp(hud.roleIdx, 0, 2)]));
    }
    if (ui) {
        ui->PushText(51, 6, buf, UiCol::INK, 0, false);
    } else {
        char swBuf[48];
        if (hud.swapCooldown > 0.0f) {
            std::snprintf(swBuf, sizeof(swBuf), "%s(%.1fs)", role.displayName, hud.swapCooldown);
        } else {
            std::snprintf(swBuf, sizeof(swBuf), "%s", role.displayName);
        }
        DrawText(51, 7, swBuf, UiCol::INK, 1, false);
    }

    FillRectClip(fb_, 106, 7, 1, 8, UiCol::LINE_HI, vw, vh);
    if (player.hasWeapon) {
        if (player.weaponCooldown <= 0.0f) {
            if (ui) ui->PushText(112, 6, Tr(hud.lang, T_HUD_FIRE_OK), UiCol::ACCENT, 0, false);
            else    DrawText(112, 7, "[F]FIRE", UiCol::ACCENT, 1, false);
        } else {
            std::snprintf(buf, sizeof(buf), Tr(hud.lang, T_HUD_CD_FMT), player.weaponCooldown);
            if (ui) ui->PushText(112, 6, buf, UiCol::DANGER, 0, false);
            else    DrawText(112, 7, buf, UiCol::DANGER, 1, false);
        }
    } else {
        std::snprintf(buf, sizeof(buf), Tr(hud.lang, T_HUD_GEM_FMT), hud.gemsCollected, hud.gemsTotal);
        if (ui) ui->PushText(112, 6, buf, UiCol::WARN, 0, false);
        else    DrawText(112, 7, buf, UiCol::WARN, 1, false);
    }

    // Center capsule: Quiet timer
    int mins = static_cast<int>(hud.levelTimeSec) / 60;
    int secs = static_cast<int>(hud.levelTimeSec) % 60;
    int tenths = static_cast<int>(hud.levelTimeSec * 10.0f) % 10;
    std::snprintf(buf, sizeof(buf), "%02d:%02d.%d", mins, secs, tenths);
    const int timerCx = vw / 2;
    drawFbGlassPill(timerCx - 28, 4, 56, 14);
    if (ui) ui->PushText(timerCx, 6, buf, UiCol::MID, 0, false, UI_ALIGN_CENTER);
    else    DrawText(timerCx - 22, 7, buf, UiCol::MID, 1, false);

    // Right capsule: Boss ghost-trail bar / O2 bar / Stage name
    if (boss && boss->active) {
        const int pillW = 176;
        const int pillX = vw - pillW - 6;
        drawFbGlassPill(pillX, 4, pillW, 14);
        const uint32_t lampCol = (boss->phase == BPHASE_RECOVER) ? UiCol::OK : UiCol::WARN;
        FillRectClip(fb_, pillX + 6, 9, 4, 4, lampCol, vw, vh);
        char bossLbl[32];
        std::snprintf(bossLbl, sizeof(bossLbl), "%s P%u", Tr(hud.lang, T_HUD_BOSS), boss->arenaPhase);
        if (ui) ui->PushText(pillX + 14, 6, bossLbl, UiCol::MID, 0, false);
        else    DrawText(pillX + 14, 7, "BOSS", UiCol::MID, 1, false);

        int bx = vw - 118, by = 9, bw = 106, bh = 5;
        DrawRect(bx, by, bw, bh, UiCol::BG1);
        float ghostVal = (hud.bossGhostHp > static_cast<float>(boss->hp)) ? hud.bossGhostHp : static_cast<float>(boss->hp);
        int gw = static_cast<int>((ghostVal * static_cast<float>(bw)) / static_cast<float>(MaxVal(1, boss->maxHp)));
        int fw = (boss->hp * bw) / MaxVal(1, boss->maxHp);
        if (gw > fw) DrawRect(bx, by, Clamp(gw, 0, bw), bh, UiCol::GHOST_HP);
        uint32_t barCol = (boss->arenaPhase >= 3) ? RGB32(236, 86, 138) : UiCol::DANGER;
        DrawRect(bx, by, Clamp(fw, 0, bw), bh, barCol);
        if (fw > 0) DrawRect(bx, by, Clamp(fw, 0, bw), 1, LerpColor(barCol, UiCol::INK, 72));
        // Subtle 1/3 (P3) and 2/3 (P2) phase threshold notches matching 30 -> 20 -> 10 HP
        DrawRect(bx + bw / 3,       by, 1, bh, UiCol::BG0);
        DrawRect(bx + (bw * 2) / 3, by, 1, bh, UiCol::BG0);
    } else if ((role.abil & kSwim) && (player.inWater || player.breath < role.breathMax - 0.5f)) {
        const int pillW = 152;
        const int pillX = vw - pillW - 6;
        drawFbGlassPill(pillX, 4, pillW, 14);
        const char* o2Txt = player.waterBoosting ? Tr(hud.lang, T_HUD_BOOST) : Tr(hud.lang, T_HUD_O2);
        uint32_t o2Col = player.waterBoosting ? UiCol::WARN : UiCol::ROLE[1];
        if (ui) ui->PushText(pillX + 7, 6, o2Txt, o2Col, 0, false);
        else    DrawText(pillX + 7, 7, "O2", o2Col, 1, false);
        int barX = vw - 112, barY = 9, barW = 100, barH = 5;
        DrawRect(barX, barY, barW, barH, UiCol::BG1);
        float ratio = Clamp(player.breath / MaxVal(1.0f, role.breathMax), 0.0f, 1.0f);
        DrawRect(barX, barY, static_cast<int>(ratio * barW), barH,
                 (player.breath < 12.0f) ? UiCol::DANGER : UiCol::ROLE[1]);
    } else {
        const char* lvTitle = Tr(hud.lang, lvlNameIds[Clamp(hud.levelIdx, 0, MAX_LEVELS - 1)]);
        const int pillW = 128;
        const int pillX = vw - pillW - 6;
        drawFbGlassPill(pillX, 4, pillW, 14);
        if (ui) ui->PushText(vw - 12, 6, lvTitle, UiCol::MID, 0, false, UI_ALIGN_RIGHT);
        else    DrawText(pillX + 6, 7, map.name, UiCol::MID, 1, false);
    }

    auto emitBanner = [&](const char* txt, uint32_t fill, uint32_t border, uint32_t tcol) {
        if (ui) {
            ui->PushBanner(vw / 2, 23, MinVal(vw - 28, 420), txt, fill, border, tcol, 0);
        } else {
            int bw = Clamp(static_cast<int>(std::strlen(txt)) * 6 + 16, 120, vw - 12);
            int bx = (vw - bw) / 2;
            DrawRect(bx, 22, bw, 14, fill);
            DrawRectOutline(bx, 22, bw, 14, border);
            DrawText(bx + 8, 26, txt, tcol, 1, false);
        }
    };

    if (player.cooldownWarnTimer > 0.0f) {
        std::snprintf(buf, sizeof(buf), Tr(hud.lang, T_BANNER_COOLDOWN_FMT), player.weaponCooldown);
        emitBanner(buf, UiCol::BG1, UiCol::DANGER, UiCol::INK);
    } else if (map.delayTriggered && !map.delayCompleted) {
        std::snprintf(buf, sizeof(buf), Tr(hud.lang, T_BANNER_DELAY_FMT), map.delayTimer);
        emitBanner(buf, UiCol::BG1, UiCol::WARN, UiCol::INK);
    } else if (hud.puzzleBannerT > 0.0f && hud.puzzleBannerText[0]) {
        emitBanner(hud.puzzleBannerText, UiCol::BG1, UiCol::ACCENT, UiCol::INK);
    } else if (hud.checkpointBannerT > 0.0f) {
        emitBanner(Tr(hud.lang, T_BANNER_CHECKPOINT), UiCol::BG1, UiCol::OK, UiCol::OK);
    } else if (hud.showcaseBannerT > 0.0f) {
        emitBanner(Tr(hud.lang, T_BANNER_SHOWCASE), UiCol::BG1, UiCol::LINE_HI, UiCol::INK);
    }

    if (hud.nearbySignIdx >= 0 && hud.nearbySignIdx < 10 && ui) {
        UiCmd* sp = ui->BeginAutoPanel(vw / 2, vh - 8, MinVal(vw - 28, 430),
                                       UiCol::BG1, UiCol::LINE_HI, true, true, UI_STYLE_ROUND);
        ui->AddPanelLine(sp, Tr(hud.lang, T_SIGN_TITLE), UiCol::ACCENT, 0);
        ui->AddPanelLine(sp, Tr(hud.lang, static_cast<TextId>(T_SIGN_0 + hud.nearbySignIdx)),
                         UiCol::INK, 0);
    }

    if (hud.debugOverlay) {
        DrawDebugOverlay(map, player, role, pool, grid, boss, camPos, hud, stats, ui);
    }
}

void Renderer::DrawDebugOverlay(
    const TileMap& map,
    const PlayerState& player,
    const RoleDef& role,
    const EntityPool& pool,
    const SpatialGrid& grid,
    const BossState* boss,
    Vec2 camPos,
    const HudInfo& hud,
    const RenderStats& stats,
    UiOverlay* ui
) noexcept {
    int camX = FastFloor(camPos.x);
    int camY = FastFloor(camPos.y);

    DrawRectOutline(FastFloor(hud.camDeadX), FastFloor(hud.camDeadY),
                    FastFloor(hud.camDeadW), FastFloor(hud.camDeadH), RGB32(220, 220, 220));

    int px = FastFloor(player.pos.x) - camX;
    int py = FastFloor(player.pos.y) - camY;
    DrawRectOutline(px, py, static_cast<int>(player.w), static_cast<int>(player.h), RGB32(64, 255, 96));

    AABB camBox = {camPos.x, camPos.y, static_cast<float>(viewW_), static_cast<float>(viewH_)};
    grid.QueryAABB(camBox, [&](uint16_t id) -> bool {
        if (!pool.active[id]) return true;
        DrawRectOutline(FastFloor(pool.posX[id]) - camX, FastFloor(pool.posY[id]) - camY,
                        static_cast<int>(pool.w[id]), static_cast<int>(pool.h[id]), RGB32(255, 64, 64));
        return true;
    });

    if (boss && boss->active) {
        int tx = FastFloor(boss->predictedTarget.x) - camX;
        int ty = FastFloor(boss->predictedTarget.y) - camY;
        DrawRectOutline(tx - 5, ty - 5, 11, 11, RGB32(72, 252, 255));
        DrawRect(tx - 7, ty, 15, 1, RGB32(72, 252, 255));
        DrawRect(tx, ty - 7, 1, 15, RGB32(72, 252, 255));
    }

    char l0[96], l1[96], l2[96], l3[96], l4[96];
    std::snprintf(l0, sizeof(l0), "FPS:%4.1f UPD:%4.0fus RND:%4.0fus [%s] %dx%d",
                  stats.fps, stats.updateUs, stats.renderUs,
                  hud.presenterName ? hud.presenterName : "SW", viewW_, viewH_);
    std::snprintf(l1, sizeof(l1), "ALLOC/FRM:%llu MAX:%llu SEED:%u",
                  static_cast<unsigned long long>(stats.frameAllocs),
                  static_cast<unsigned long long>(stats.maxFrameAllocs), hud.runSeed);
    std::snprintf(l2, sizeof(l2), "POS:%d,%d VEL:%d,%d G:%+d GND:%d WTR:%d",
                  static_cast<int>(player.pos.x), static_cast<int>(player.pos.y),
                  static_cast<int>(player.vel.x), static_cast<int>(player.vel.y),
                  static_cast<int>(player.gravDir), player.onGround ? 1 : 0, player.inWater ? 1 : 0);
    if (boss && boss->active) {
        if (boss->aiMode == BOSS_AI_HYBRID_NN) {
            std::snprintf(l3, sizeof(l3), "BOSS P%u [HYB12] ROLL:%+.2f INT:%s",
                          boss->arenaPhase, boss->lastRolloutScore, IntentName(boss->intent));
        } else {
            std::snprintf(l3, sizeof(l3), "BOSS P%u MKV:%s(%.0f%%) INT:%s",
                          boss->arenaPhase, Action8Name(static_cast<PlayerAction8>(boss->predNextAct)),
                          boss->predNextProb * 100.0f, IntentName(boss->intent));
        }
        std::snprintf(l4, sizeof(l4), "MOVE:%s ENTROPY:%.2f BITS",
                      BossMoveName(boss->currentMove), boss->ComputeMoveEntropy());
    } else {
        std::snprintf(l3, sizeof(l3), "BST:%d WPN:%d ABIL:0x%02X",
                      player.waterBoosting ? 1 : 0, player.hasWeapon ? 1 : 0, role.abil);
        std::snprintf(l4, sizeof(l4), "FLOOD:%d REV:%d PUZ:%d (F1:OFF)",
                      map.floodActive ? 1 : 0, map.currentsReversed ? 1 : 0, map.puzzleSolved ? 1 : 0);
    }

    if (ui) {
        UiCmd* p = ui->BeginAutoPanel(6, 22, 276, RGB32(10, 12, 22), RGB32(72, 232, 142), false, false);
        ui->AddPanelLine(p, l0, RGB32(130, 255, 160), 0);
        ui->AddPanelLine(p, l1, (stats.frameAllocs == 0) ? RGB32(130, 255, 240) : RGB32(255, 90, 90), 0);
        ui->AddPanelLine(p, l2, RGB32(255, 242, 160), 0);
        ui->AddPanelLine(p, l3, RGB32(118, 248, 255), 0);
        ui->AddPanelLine(p, l4, RGB32(255, 196, 128), 0);
    } else {
        DrawRect(4, 20, 236, 62, RGB32(10, 12, 22));
        DrawRectOutline(4, 20, 236, 62, RGB32(72, 232, 142));
        DrawText(8, 24, l0, RGB32(130, 255, 160), 1, false);
        DrawText(8, 34, l1, (stats.frameAllocs == 0) ? RGB32(130, 255, 240) : RGB32(255, 90, 90), 1, false);
        DrawText(8, 44, l2, RGB32(255, 242, 160), 1, false);
        DrawText(8, 54, l3, RGB32(118, 248, 255), 1, false);
        DrawText(8, 64, l4, RGB32(255, 196, 128), 1, false);
    }
}

} // namespace dino
