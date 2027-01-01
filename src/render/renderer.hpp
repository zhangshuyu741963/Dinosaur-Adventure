#pragma once

#include "core/types.hpp"
#include "core/i18n.hpp"
#include "ability/ability.hpp"
#include "world/tilemap.hpp"
#include "entity/entity_pool.hpp"
#include "entity/spatial_grid.hpp"
#include "physics/physics.hpp"
#include "boss/boss_ai.hpp"
#include "render/sprites.hpp"
#include "render/ui_overlay.hpp"
#include <cstdint>

namespace dino {

struct RenderStats {
    float    fps            = 60.0f;
    float    updateUs       = 0.0f;
    float    renderUs       = 0.0f;
    uint64_t frameAllocs    = 0;
    uint64_t maxFrameAllocs = 0;
    int      visibleEnts    = 0;
    int      staticRebuilds = 0;
};

struct HudInfo {
    int      levelIdx          = 0;
    int      roleIdx           = 0;
    int      gemsCollected     = 0;
    int      gemsTotal         = 0;
    uint32_t runSeed           = 1337u;
    float    levelTimeSec      = 0.0f;
    float    swapCooldown      = 0.0f;
    float    showcaseBannerT   = 0.0f;
    float    checkpointBannerT = 0.0f;
    float    puzzleBannerT     = 0.0f;
    char     puzzleBannerText[160] = {};
    int      nearbySignIdx     = -1;
    bool     bossSignDismissed = false;
    bool     isPaused          = false;
    bool     hideHud           = false;
    float    bossGhostHp       = 0.0f;
    Language lang              = LANG_ZH;
    bool     debugOverlay      = false;
    bool     muted             = false;
    const char* presenterName  = "GDI-SW";
    float    camDeadX          = 0.0f;
    float    camDeadY          = 0.0f;
    float    camDeadW          = 0.0f;
    float    camDeadH          = 0.0f;
};

// Software pixel renderer with dynamic aspect-ratio viewport and optional UiOverlay queue.
class Renderer {
public:
    void Init() noexcept;
    void SetViewport(int w, int h) noexcept;

    int ViewW() const noexcept { return viewW_; }
    int ViewH() const noexcept { return viewH_; }

    const uint32_t* Framebuffer() const noexcept { return fb_; }
    uint32_t*       FramebufferMut() noexcept    { return fb_; }

    void Clear(uint32_t color) noexcept;
    void DrawRect(int x, int y, int w, int h, uint32_t color) noexcept;
    void DrawRectOutline(int x, int y, int w, int h, uint32_t color) noexcept;
    void DrawText(int x, int y, const char* text, uint32_t color, int scale = 1, bool shadow = true) noexcept;

    void DrawWorld(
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
        UiOverlay* ui = nullptr
    ) noexcept;

    void InvalidateStaticCache() noexcept { cachedVersion_ = 0; cachedTheme_ = 0xFF; }

    // Ending sequence pixel helpers (reuses framebuffer & palette with zero heap allocations).
    void DrawBossDefeated(const BossState& boss, int camX, int camY, float alpha, uint32_t frameTick) noexcept;
    void DrawEndingMeadowBackdrop(float dawnProgress, uint32_t frameTick, int groundY) noexcept;
    void DrawParticlesOnly(const ParticlePool& particles, int camX, int camY) noexcept;
    void DrawDarkVeil(uint8_t alpha255) noexcept;
    void DrawDarkEdgeFade(int topSolidH, int topFadeH, int botFadeH, int botSolidH, int baseAlpha256 = 0) noexcept;

private:
    uint32_t  fb_[MAX_FB_PIXELS];
    uint32_t  skyLut_[MAX_VIEW_H];
    uint32_t  waterLut_[MAX_VIEW_H];
    uint32_t  waterTopSheenLut_[MAX_VIEW_H];
    TileAtlas atlas_;

    int       viewW_         = LOGIC_W;
    int       viewH_         = LOGIC_H;
    int       cachedSkyH_    = 0;
    int       cachedTileX_   = -999;
    int       cachedTileY_   = -999;
    uint32_t  cachedVersion_ = 0;
    uint8_t   cachedTheme_   = 0xFF;

    void EnsureThemeAndSky(uint8_t theme) noexcept;
    void DrawParallaxBackdrop(uint8_t theme, int camX, int camY, int mapHeightTiles,
                              bool floodActive, bool isBossArena, uint32_t frameTick) noexcept;
    void DrawVignette() noexcept;
    void BlitTileOpaque32(int sx, int sy, TileId tid) noexcept;
    void BlitTileMasked32(int sx, int sy, TileId tid) noexcept;
    void DrawEntity(const EntityPool& pool, uint16_t id, int sx, int sy, uint32_t frameTick) noexcept;
    void DrawBoss(const BossState& boss, int camX, int camY, float alpha, uint32_t frameTick) noexcept;
    void DrawPuzzleBoard(const TileMap& map, int sx, int sy, Language lang, UiOverlay* ui) noexcept;
    void DrawGem(int sx, int sy, uint8_t kind, uint32_t frameTick) noexcept;
    void DrawHeartIcon(int x, int y, bool filled) noexcept;
    void DrawDebugOverlay(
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
    ) noexcept;
};

} // namespace dino
