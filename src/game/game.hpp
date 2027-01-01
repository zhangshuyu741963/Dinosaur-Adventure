#pragma once

#include "core/types.hpp"
#include "core/clock.hpp"
#include "core/input.hpp"
#include "core/config.hpp"
#include "core/i18n.hpp"
#include "math/rng.hpp"
#include "ability/ability.hpp"
#include "world/tilemap.hpp"
#include "entity/entity_pool.hpp"
#include "entity/spatial_grid.hpp"
#include "physics/physics.hpp"
#include "boss/boss_ai.hpp"
#include "boss/replay.hpp"
#include "render/renderer.hpp"
#include "render/ui_overlay.hpp"
#include "audio/audio.hpp"
#include "platform/platform.hpp"
#include "game/camera.hpp"

namespace dino {

enum GameScreen : uint8_t {
    SCR_TITLE = 0,
    SCR_ROLE_SELECT,
    SCR_ROLE_GUIDE,
    SCR_PLAYING,
    SCR_PAUSED,
    SCR_KEY_REMAP,
    SCR_LEVEL_CLEAR,
    SCR_ENDING_CG,
    SCR_ENDING_STATS,
    SCR_ENDING_CREDITS
};

class Game {
public:
    bool Init(IPlatform* customPlatform = nullptr) noexcept;
    void StartEndingPreview() noexcept;
    void Run() noexcept;
    void Shutdown() noexcept;

    bool LoadLevel(int levelIdx, int roleIdx, uint32_t seed = 1337u, bool interactiveDialogOnFail = true) noexcept;
    void StepGameplayTick(const InputState& in) noexcept;

    const PlayerState& GetPlayer() const noexcept { return player_; }
    const TileMap&     GetMap() const noexcept    { return map_; }
    const BossState&   GetBoss() const noexcept   { return boss_; }
    const Renderer&    GetRenderer() const noexcept { return renderer_; }
    const UiOverlay&   GetUiOverlay() const noexcept { return ui_; }
    GameScreen         GetScreen() const noexcept { return screen_; }
    const SaveData&    GetSave() const noexcept   { return save_; }
    int                GetGemsInRun() const noexcept { return gemsInRun_; }
    float              GetCheckpointX() const noexcept { return cpX_; }
    float              GetCheckpointY() const noexcept { return cpY_; }
    int8_t             GetCheckpointGravDir() const noexcept { return cpGravDir_; }
    float              GetPuzzleBannerT() const noexcept { return puzzleBannerT_; }
    const char*        GetPuzzleBannerText() const noexcept { return puzzleBannerText_; }
    static bool        IsReservedGlobalHotkey(uint16_t vk) noexcept;

    // Test hooks used by unit_tests
    PlayerState&       MutablePlayerForTest() noexcept { return player_; }
    TileMap&           MutableMapForTest() noexcept    { return map_; }
    BossState&         MutableBossForTest() noexcept   { return boss_; }
    EntityPool&        MutableEntitiesForTest() noexcept { return entities_; }
    SaveData&          MutableSaveForTest() noexcept   { return save_; }
    void               SetSaveWritesBlockedForTest(bool blocked) noexcept { saveLoadBlocked_ = blocked; }
    bool               IsSaveWritesBlockedForTest() const noexcept { return saveLoadBlocked_; }
    void               SetScreenForTest(GameScreen scr) noexcept { screen_ = scr; }
    void               SetPlatformForTest(IPlatform* p) noexcept { platform_ = p ? p : &GetDefaultPlatform(); }
    void               CycleDisplayModeForTest() noexcept { CycleDisplayMode(false); }
    bool               TryBindKeyForTest(int actionIdx, uint16_t vk) noexcept;
    void               RespawnForTest(bool keepWeapon = true) noexcept { RespawnAtCheckpoint(keepWeapon); }
    void               StepMenuCancelForTest() noexcept {
        input_ = InputState{};
        input_.cancelPressed = true;
        if (screen_ == SCR_LEVEL_CLEAR) UpdateLevelClear();
        else if (screen_ == SCR_PAUSED) UpdatePauseMenu();
        else if (screen_ == SCR_ENDING_CG) UpdateEndingCg();
        else if (screen_ == SCR_ENDING_STATS) UpdateEndingStats();
        else if (screen_ == SCR_ENDING_CREDITS) UpdateEndingCredits();
    }
    void               StepEndingTicksForTest(int ticks, bool holdDown = false, bool confirm = false, bool cancel = false) noexcept;
    bool               IsEndingCreditsDoneForTest() const noexcept { return ending_.creditsDone; }
    float              GetEndingCreditsScrollForTest() const noexcept { return ending_.creditsScroll; }
    void               EnsureLivePreviewForTest(uint8_t kind, int levelIdx, int roleIdx) noexcept { EnsureLivePreview(kind, levelIdx, roleIdx); }
    void               StepLivePreviewTickForTest() noexcept { StepLivePreviewTick(); }
    const PlayerState& GetPreviewDinoForTest(int r) const noexcept { return previewDinos_[Clamp(r, 0, NUM_ROLES - 1)]; }
    void RenderScreenForSnapshot(GameScreen scr, Language lang, int guidePage = 0, bool resetSave = true) noexcept;

private:
    IPlatform*    platform_ = &GetDefaultPlatform();
    Renderer      renderer_;
    UiOverlay     ui_;
    AudioSystem   audio_;
    FixedClock    clock_;
    SaveData      save_;

    TileMap       map_;
    EntityPool    entities_;
    SpatialGrid   grid_;
    ParticlePool  particles_;
    PlayerState   player_;
    BossState     boss_;
    SeededRng     rng_;
    ReplayRecord  replay_;
    Camera        camera_;
    InputState    input_;
    RenderStats   stats_;

    GameScreen    screen_            = SCR_TITLE;
    GameScreen    remapReturnScreen_ = SCR_TITLE;
    GameScreen    guideReturnScreen_ = SCR_TITLE;
    int           guidePage_         = 0;
    int           selectedRole_      = 0;
    int           selectedLevel_     = 0;
    int           menuCursor_        = 0;
    bool          waitingForKey_     = false;
    bool          debugOverlay_      = false;
    bool          wantQuit_          = false;
    bool          clearedViaSecret_  = false;
    bool          chaseAnnounced_    = false;
    bool          vehicleAnnounced_  = false;
    bool          bossSignSeen_      = false;
    bool          bossSignDismissed_ = false;
    float         bossSignTimer_     = 0.0f;
    int           activeSignIdx_     = -1;

    uint32_t      runSeed_           = 1337u;
    float         cpX_               = 32.0f;
    float         cpY_               = 160.0f;
    int8_t        cpGravDir_         = 1;
    float         respawnTimer_      = 0.0f;
    float         roleSwapCooldown_  = 0.0f;
    float         levelTimeSec_      = 0.0f;
    uint32_t      levelTicks_        = 0;
    uint32_t      frameTick_         = 0;
    float         showcaseBannerT_   = 0.0f;
    float         checkpointBannerT_ = 0.0f;
    float         puzzleBannerT_     = 0.0f;
    char          puzzleBannerText_[160] = {};
    float         sysNoticeTimer_    = 0.0f;
    TextId        sysNoticeId_       = T_COUNT;
    uint32_t      sysNoticeParam_    = 0u;
    bool          sysNoticeIsWarn_   = false;
    bool          saveLoadBlocked_   = false; // Blocks saving blank defaults after startup SAVE_LOAD_IO_ERROR
    bool          showcaseTriggered_ = false;
    int           gemsInRun_         = 0;
    uint8_t       previewKind_       = 0;     // 0=playing, 1=title, 2=select, 3=guide
    int           previewLevel_      = -1;
    int           previewRole_       = -1;
    PlayerState   previewDinos_[NUM_ROLES];
    int8_t        previewDirs_[NUM_ROLES] = {1, 1, -1};
    InputState    previewInputs_[NUM_ROLES];
    PlayerState   guideDino_;
    int8_t        guideDir_          = 1;
    InputState    guideInput_;
    int8_t        bossPreviewDir_    = -1;
    float         bossGhostHp_       = 0.0f;
    float         bossGhostDelay_    = 0.0f;
    float         shakeTimer_        = 0.0f;
    float         shakeAmp_          = 0.0f;

    struct EndingState {
        float    cgTimer           = 0.0f;
        float    fwTimer           = 0.0f;
        float    creditsScroll     = 0.0f;
        float    prevCreditsScroll = 0.0f;
        float    creditsMaxScroll  = 486.0f;
        float    settleGuard       = 0.0f;
        bool     act2Started       = false;
        bool     flipTriggered     = false;
        bool     creditsDone       = false;
        bool     pointerHeld       = false;
        bool     pointerClicked    = false;
        uint8_t  burstMask         = 0;
        uint8_t  fwIndex           = 0;
        float    dinoX[NUM_ROLES]        = {};
        float    dinoY[NUM_ROLES]        = {};
        float    dinoVx[NUM_ROLES]       = {};
        float    dinoVy[NUM_ROLES]       = {};
        float    dinoFlipT               = 0.0f;
        uint16_t dinoWalkPhase[NUM_ROLES]= {};
        uint8_t  dinoStunt[NUM_ROLES]    = {};
        bool     dinoArrived[NUM_ROLES]  = {false, false, false};
        bool     dinoOnGround[NUM_ROLES] = {true, true, true};
        int8_t   dinoGrav[NUM_ROLES]     = {1, 1, 1};
        int8_t   dinoFace[NUM_ROLES]     = {1, 1, -1};
    };
    EndingState   ending_;

    struct InitialEnemy {
        EntityKind kind;
        float x, y, w, h, vx, timer;
    };
    InitialEnemy  initEnemies_[MAX_ENTITIES];
    int           initEnemyCount_ = 0;

    Language CurrentLang() const noexcept { return (save_.lang == LANG_EN) ? LANG_EN : LANG_ZH; }
    void ToggleLanguage() noexcept;
    void CycleDisplayMode(bool persist = true) noexcept;
    void ToggleFullscreen() noexcept;
    void PersistSaveSafe() noexcept;
    void SyncDynamicViewport() noexcept;

    void SnapshotInitialEnemies() noexcept;
    void RestoreInitialEnemies() noexcept;
    void UpdateSignProximity() noexcept;
    void SwitchRoleAnytime(int newRoleIdx) noexcept;
    float GetRoleSwapCooldown() const noexcept { return roleSwapCooldown_; }
    void ShowPuzzleBanner(const char* text, float dur = 2.4f) noexcept;
    void ShowSystemNotice(TextId id, float durSec = 8.0f, bool isWarn = false, uint32_t param = 0u) noexcept;
    void DrawSystemNoticeOverlay() noexcept;
    void HandleTileActionResult(int res, float fx, float fy) noexcept;
    void HandleBossPhaseEvents(const BossEvents& bev) noexcept;
    void DamagePlayer(int amount, float knockDirX) noexcept;
    void KillPlayer() noexcept;
    void RespawnAtCheckpoint(bool keepWeapon = true) noexcept;
    void EmitBurst(float x, float y, uint32_t col, int count, uint8_t useGrav = 1) noexcept;
    void EmitBrickDebris(float x, float y, uint32_t col) noexcept;
    void TriggerMicroShake(float durSec, float ampPx) noexcept;
    void EnsureLivePreview(uint8_t kind, int levelIdx, int roleIdx) noexcept;
    void StepLivePreviewTick() noexcept;
    void RenderLivePreviewWorld(int clipLeft, int clipRight, float camX, float camY,
                                const PlayerState* previewPlayer, int roleIdx, bool showBoss) noexcept;

    void UpdateFixedTick() noexcept;
    void UpdateTitleMenu() noexcept;
    void UpdateRoleSelect() noexcept;
    void UpdateRoleGuide() noexcept;
    void UpdatePauseMenu() noexcept;
    void UpdateKeyRemap() noexcept;
    void UpdateLevelClear() noexcept;
    void EnterEndingCg() noexcept;
    void EnterEndingStats() noexcept;
    void EnterEndingCredits(bool jumpToEnd = false) noexcept;
    void StepEndingCelebration(int groundY) noexcept;
    void UpdateEndingCg() noexcept;
    void UpdateEndingStats() noexcept;
    void UpdateEndingCredits() noexcept;

    void RenderFrame(float alpha) noexcept;
    void DrawTitleScreen() noexcept;
    void DrawRoleSelectScreen() noexcept;
    void DrawRoleGuideScreen() noexcept;
    void DrawPauseOverlay() noexcept;
    void DrawKeyRemapScreen() noexcept;
    void DrawLevelClearScreen() noexcept;
    void DrawEndingCelebrationLayer(float dawnProgress, int groundY) noexcept;
    void DrawEndingCgScreen(float alpha) noexcept;
    void DrawEndingStatsScreen() noexcept;
    void DrawEndingCreditsScreen(float alpha) noexcept;
};

// Static BSS Game storage lives in game.cpp so storage size always matches sizeof(Game).
Game* CreateStaticGameInstance() noexcept;
void  DestroyStaticGameInstance(Game* g) noexcept;

} // namespace dino
