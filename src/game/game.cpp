#include "game/game.hpp"
#include "core/alloc_tracker.hpp"
#include "core/log.hpp"
#include "world/level_loader.hpp"
#include "math/math_util.hpp"
#include <cstdio>
#include <cstring>
#include <new>

namespace dino {

namespace {

// Static BSS storage in the same TU as Game methods: zero heap allocation,
// avoids MSVC static-init .data truncation on large composites, and guarantees sizeof match.
alignas(Game) unsigned char g_gameStorage[sizeof(Game)];
static_assert(sizeof(g_gameStorage) == sizeof(Game), "g_gameStorage must match sizeof(Game) exactly");

constexpr const char* kLevelFiles[MAX_LEVELS] = {
    "levels/level1.txt",
    "levels/level2.txt",
    "levels/level3.txt",
    "levels/level4.txt",
    "levels/level5.txt",
    "levels/level6_boss.txt"
};

// Default gem totals per level before a stage has been visited (overridden by map_.totalGems on LoadLevel)
constexpr uint8_t kDefaultLevelGems[MAX_LEVELS] = { 14, 5, 6, 15, 12, 0 };

constexpr TextId kLevelNameIds[MAX_LEVELS] = {
    T_LVL_NAME_0, T_LVL_NAME_1, T_LVL_NAME_2, T_LVL_NAME_3, T_LVL_NAME_4, T_LVL_NAME_5
};

constexpr TextId kRoleNameIds[NUM_ROLES] = {
    T_ROLE_NAME_0, T_ROLE_NAME_1, T_ROLE_NAME_2
};

constexpr TextId kRoleTagIds[NUM_ROLES] = {
    T_ROLE_TAG_0, T_ROLE_TAG_1, T_ROLE_TAG_2
};

constexpr TextId kActionNameIds[ACT_COUNT] = {
    T_ACT_0, T_ACT_1, T_ACT_2, T_ACT_3, T_ACT_4,
    T_ACT_5, T_ACT_6, T_ACT_7, T_ACT_8, T_ACT_9
};

constexpr TextId kDisplayModeIds[DISP_MODE_COUNT] = {
    T_DISP_1080_WIN, T_DISP_1080_FULL, T_DISP_1080_EXCL, T_DISP_720_WIN
};

} // namespace

void Game::ShowSystemNotice(TextId id, float durSec, bool isWarn, uint32_t param) noexcept {
    sysNoticeId_     = id;
    sysNoticeTimer_  = durSec;
    sysNoticeIsWarn_ = isWarn;
    sysNoticeParam_  = param;
}

void Game::DrawSystemNoticeOverlay() noexcept {
    if (sysNoticeTimer_ <= 0.0f || sysNoticeId_ >= T_COUNT) return;
    const Language lang = CurrentLang();
    char msg[200] = {};
    if (sysNoticeId_ == T_BANNER_SAVE_MIGRATED) {
        std::snprintf(msg, sizeof(msg), Tr(lang, sysNoticeId_), sysNoticeParam_);
    } else {
        std::snprintf(msg, sizeof(msg), "%s", Tr(lang, sysNoticeId_));
    }

    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int oy = (vh - LOGIC_H) / 2;
    const int titleRailW = 196;
    const int anchorX = (screen_ == SCR_TITLE && vw > titleRailW + 180)
        ? (titleRailW + (vw - titleRailW) / 2)
        : (vw / 2);
    const int anchorY = (screen_ == SCR_TITLE) ? (oy + 12) : 24;
    const int maxW    = (screen_ == SCR_TITLE && vw > titleRailW + 180)
        ? MinVal(444, vw - titleRailW - 16)
        : 444;
    uint32_t fillCol   = sysNoticeIsWarn_ ? RGB32(72, 22, 16)  : RGB32(14, 46, 36);
    uint32_t borderCol = sysNoticeIsWarn_ ? RGB32(255, 118, 62): RGB32(92, 246, 178);
    uint32_t textCol   = sysNoticeIsWarn_ ? RGB32(255, 232, 192): RGB32(216, 255, 234);

    UiCmd* p = ui_.BeginAutoPanel(anchorX, anchorY, maxW, fillCol, borderCol, true, false);
    ui_.AddPanelLine(p, msg, textCol, 0);
}

void Game::SyncDynamicViewport() noexcept {
    int cw = 1920, ch = 1080;
    if (platform_) platform_->GetClientSize(cw, ch);
    if (cw < 1) cw = 1920;
    if (ch < 1) ch = 1080;

    int vw = LOGIC_W;
    int vh = LOGIC_H;
    if (cw * LOGIC_H >= ch * LOGIC_W) {
        vh = LOGIC_H;
        vw = (LOGIC_H * cw + ch / 2) / ch;
        vw = (vw + 1) & ~1;
        vw = Clamp(vw, LOGIC_W, MAX_VIEW_W);
    } else {
        vw = LOGIC_W;
        vh = (LOGIC_W * ch + cw / 2) / cw;
        vh = (vh + 1) & ~1;
        vh = Clamp(vh, LOGIC_H, MAX_VIEW_H);
    }
    if (vw * vh > MAX_FB_PIXELS) {
        vw = Clamp((MAX_FB_PIXELS / vh) & ~1, LOGIC_W, MAX_VIEW_W);
    }

    bool changed = (renderer_.ViewW() != vw || renderer_.ViewH() != vh);
    renderer_.SetViewport(vw, vh);
    camera_.SetViewport(vw, vh);
    const bool hasLiveLevel = (screen_ == SCR_PLAYING || screen_ == SCR_PAUSED ||
                               screen_ == SCR_ENDING_CG ||
                               (screen_ == SCR_ROLE_GUIDE && guideReturnScreen_ == SCR_PAUSED) ||
                               (screen_ == SCR_KEY_REMAP && remapReturnScreen_ == SCR_PAUSED));
    if (changed && hasLiveLevel && map_.width > 0 && map_.height > 0) {
        camera_.ClampToBounds(map_);
        camera_.prevPos = camera_.pos;
    }
}

void Game::PersistSaveSafe() noexcept {
    if (saveLoadBlocked_) {
        LogWarn("PersistSaveSafe skipped because startup save load hit IO_ERROR (protecting original save from blank overwrite)");
        return;
    }
    if (!PlatformFS::WriteSaveData(save_)) {
        ShowPuzzleBanner(Tr(CurrentLang(), T_BANNER_SAVE_ERR), 4.0f);
        ShowSystemNotice(T_BANNER_SAVE_ERR, 6.0f, true);
    }
}

void Game::ToggleLanguage() noexcept {
    save_.lang = (save_.lang == LANG_ZH) ? LANG_EN : LANG_ZH;
    platform_->SetWindowTitleUtf8(Tr(CurrentLang(), T_WINDOW_TITLE));
    PersistSaveSafe();
    audio_.PlaySfx(SFX_SELECT);
}

bool Game::IsReservedGlobalHotkey(uint16_t vk) noexcept {
    // Matches Win32Platform::WndProc global hotkeys & menu confirm/cancel keys:
    // Enter (0x0D), Backspace (0x08), ESC (0x1B), F1/F2/F11, M (mute), H (guide), 1/2/3 (role pick).
    return vk == 0x08u || vk == 0x0Du || vk == 0x1Bu ||
           vk == 0x70u || vk == 0x71u || vk == 0x7Au ||
           vk == 'M' || vk == 'H' || vk == '1' || vk == '2' || vk == '3';
}

bool Game::TryBindKeyForTest(int actionIdx, uint16_t vk) noexcept {
    if (actionIdx < 0 || actionIdx >= ACT_COUNT || vk == 0u || IsReservedGlobalHotkey(vk)) {
        return false;
    }
    // Prevent non-confirm gameplay actions from colliding with hardcoded Win32 menu confirm keys (Space / J).
    if (actionIdx != ACT_JUMP && actionIdx != ACT_SHOOT && (vk == 0x20u || vk == 'J')) {
        return false;
    }
    for (int i = 0; i < ACT_COUNT; ++i) {
        if (i != actionIdx && (save_.keys.primary[i] == vk || save_.keys.secondary[i] == vk)) return false;
    }
    save_.keys.primary[actionIdx] = vk;
    return true;
}

void Game::CycleDisplayMode(bool persist) noexcept {
    DisplayMode prev = static_cast<DisplayMode>(Clamp(static_cast<int>(save_.displayMode), 0, DISP_MODE_COUNT - 1));
    DisplayMode next = static_cast<DisplayMode>((prev + 1) % DISP_MODE_COUNT);
    platform_->ApplyDisplayMode(next);
    DisplayMode actual = platform_->GetDisplayMode();
    // If exclusive fullscreen degrades back to the previous mode, advance past it and persist actual mode.
    if (next == DISP_1080P_EXCLUSIVE && actual != DISP_1080P_EXCLUSIVE && actual == prev) {
        next = static_cast<DisplayMode>((next + 1) % DISP_MODE_COUNT);
        platform_->ApplyDisplayMode(next);
        actual = platform_->GetDisplayMode();
    }
    save_.displayMode = static_cast<uint8_t>(actual);
    if (persist) PersistSaveSafe();
    audio_.PlaySfx(SFX_SELECT);
}

void Game::ToggleFullscreen() noexcept {
    DisplayMode cur = platform_->GetDisplayMode();
    DisplayMode next = (cur == DISP_1080P_FULLSCREEN || cur == DISP_1080P_EXCLUSIVE)
        ? DISP_1080P_WINDOW
        : DISP_1080P_FULLSCREEN;
    platform_->ApplyDisplayMode(next);
    save_.displayMode = static_cast<uint8_t>(platform_->GetDisplayMode());
    PersistSaveSafe();
    audio_.PlaySfx(SFX_SELECT);
}

bool Game::Init(IPlatform* customPlatform) noexcept {
    platform_ = customPlatform ? customPlatform : &GetDefaultPlatform();
    PlatformFS::InitSessionLogger();
    SaveLoadStatus saveStatus = SAVE_LOAD_NOT_FOUND;
    uint32_t saveFromVer = 0u;
    saveLoadBlocked_ = false;
    PlatformFS::LoadSaveData(save_, &saveStatus, &saveFromVer);
    if (saveStatus == SAVE_LOAD_MIGRATED) {
        ShowSystemNotice(T_BANNER_SAVE_MIGRATED, 9.0f, false, saveFromVer);
    } else if (saveStatus == SAVE_LOAD_RESET_CORRUPT) {
        ShowSystemNotice(T_BANNER_SAVE_CORRUPT, 10.0f, true, saveFromVer);
    } else if (saveStatus == SAVE_LOAD_IO_ERROR) {
        saveLoadBlocked_ = true;
        ShowSystemNotice(T_BANNER_SAVE_IO_ERR, 10.0f, true);
    }

    selectedRole_  = Clamp(static_cast<int>(save_.lastRole), 0, NUM_ROLES - 1);
    selectedLevel_ = Clamp(static_cast<int>(save_.lastLevel), 0, MAX_LEVELS - 1);

    DisplayMode initDisp = static_cast<DisplayMode>(Clamp(static_cast<int>(save_.displayMode), 0, DISP_MODE_COUNT - 1));
    if (!platform_->Init(Tr(CurrentLang(), T_WINDOW_TITLE), initDisp)) {
        LogErr("Game::Init aborted because IPlatform::Init failed");
        PlatformFS::ShowErrorBox(Tr(CurrentLang(), T_ERR_INIT_TITLE), Tr(CurrentLang(), T_ERR_INIT_MSG));
        return false;
    }
    // Sync actual mode in case exclusive fullscreen degraded to borderless on startup.
    save_.displayMode = static_cast<uint8_t>(platform_->GetDisplayMode());

    renderer_.Init();
    SyncDynamicViewport();
    ui_.Clear();
    grid_.Init();
    particles_.Clear();

    if (!audio_.Init()) {
        LogWarn("AudioSystem::Init unavailable; running cleanly in silent mode");
    }
    audio_.SetMuted(save_.muted != 0);
    audio_.SetTrack(5);

    clock_.Reset(platform_->NowSeconds());
    screen_ = SCR_TITLE;
    menuCursor_ = 0;
    return true;
}

void Game::Shutdown() noexcept {
    save_.lastRole  = static_cast<uint8_t>(selectedRole_);
    save_.lastLevel = static_cast<uint8_t>(selectedLevel_);
    save_.muted     = audio_.IsMuted() ? 1 : 0;
    if (saveLoadBlocked_) {
        LogWarn("Game::Shutdown skipped WriteSaveData because startup hit SAVE_LOAD_IO_ERROR (preserving original disk save)");
    } else if (!PlatformFS::WriteSaveData(save_)) {
        LogErr("Game::Shutdown failed to write save data atomically (both exe dir and LocalAppData failed)");
        PlatformFS::ShowErrorBox(Tr(CurrentLang(), T_ERR_SAVE_TITLE), Tr(CurrentLang(), T_ERR_SAVE_MSG));
    }
    audio_.Shutdown();
    platform_->Shutdown();
    LogInfo("Game shut down cleanly.");
}

void Game::SnapshotInitialEnemies() noexcept {
    initEnemyCount_ = 0;
    for (uint16_t i = 0; i < entities_.activeCount && initEnemyCount_ < MAX_ENTITIES; ++i) {
        uint16_t id = entities_.denseList[i];
        initEnemies_[initEnemyCount_++] = {
            static_cast<EntityKind>(entities_.kind[id]),
            entities_.homeX[id], entities_.homeY[id],
            entities_.w[id], entities_.h[id],
            entities_.velX[id], entities_.timer[id]
        };
    }
}

void Game::RestoreInitialEnemies() noexcept {
    entities_.Clear();
    for (int i = 0; i < initEnemyCount_; ++i) {
        const auto& e = initEnemies_[i];
        uint16_t nid = entities_.Spawn(e.kind, e.x, e.y, e.w, e.h, e.vx, 0.0f);
        if (nid != INVALID_ENTITY) entities_.timer[nid] = e.timer;
    }
    grid_.Rebuild(entities_);
    chaseAnnounced_   = false;
    vehicleAnnounced_ = false;
}

void Game::ShowPuzzleBanner(const char* text, float dur) noexcept {
    std::snprintf(puzzleBannerText_, sizeof(puzzleBannerText_), "%s", text ? text : "");
    puzzleBannerT_ = dur;
}

bool Game::LoadLevel(int levelIdx, int roleIdx, uint32_t seed, bool interactiveDialogOnFail) noexcept {
    levelIdx = Clamp(levelIdx, 0, MAX_LEVELS - 1);
    roleIdx  = Clamp(roleIdx, 0, NUM_ROLES - 1);
    const Language lang = CurrentLang();

    char resolved[520] = {};
    if (!PlatformFS::ResolveAssetPath(kLevelFiles[levelIdx], resolved, sizeof(resolved))) {
        LogErr("LoadLevel: cannot find level file '%s'", kLevelFiles[levelIdx]);
        ShowPuzzleBanner(Tr(lang, T_BANNER_LEVEL_ERR), 3.5f);
        if (interactiveDialogOnFail) {
            PlatformFS::ShowErrorBox(Tr(lang, T_ERR_LEVEL_TITLE), Tr(lang, T_ERR_LEVEL_MSG));
        }
        if (map_.width <= 0 || map_.height <= 0) {
            screen_ = SCR_TITLE;
            menuCursor_ = 0;
        }
        return false;
    }
    runSeed_ = (seed != 0u) ? seed : 1337u;
    rng_.Seed(runSeed_);
    if (!LoadLevelFromFile(resolved, map_, entities_, runSeed_)) {
        LogErr("LoadLevel: failed to parse '%s'", resolved);
        ShowPuzzleBanner(Tr(lang, T_BANNER_LEVEL_ERR), 3.5f);
        if (interactiveDialogOnFail) {
            PlatformFS::ShowErrorBox(Tr(lang, T_ERR_LEVEL_TITLE), Tr(lang, T_ERR_LEVEL_MSG));
        }
        if (map_.width <= 0 || map_.height <= 0) {
            screen_ = SCR_TITLE;
            menuCursor_ = 0;
        }
        return false;
    }

    selectedLevel_ = levelIdx;
    selectedRole_  = roleIdx;
    save_.totalGemsKnown[levelIdx] = static_cast<uint8_t>(map_.totalGems);

    // Auto-switch to AntiGrav on pre-inverted gravity maps.
    int8_t startG = 1;
    bool autoSwitchedToAntiGrav = false;
    if (map_.initGravDir < 0) {
        if ((kRoles[selectedRole_].abil & kFlipGrav) != 0) {
            startG = -1;
        } else {
            selectedRole_ = 2;
            startG = -1;
            autoSwitchedToAntiGrav = true;
        }
    }

    SnapshotInitialEnemies();
    grid_.Init();
    grid_.Rebuild(entities_);
    particles_.Clear();

    cpX_ = static_cast<float>(map_.spawnTileX * TILE_SIZE + 2);
    cpY_ = static_cast<float>(map_.spawnTileY * TILE_SIZE + 2);
    cpGravDir_ = startG;

    player_.ResetAt(cpX_, cpY_, cpGravDir_, kRoles[selectedRole_], false);
    puzzleBannerT_ = 0.0f;

    if (map_.isBossArena) {
        boss_.Reset(20.0f * TILE_SIZE, 8.0f * TILE_SIZE, map_);
        ShowPuzzleBanner(Tr(lang, T_BANNER_BOSS_INTRO), 3.2f);
    } else {
        boss_.active = false;
        boss_.defeated = false;
        if (autoSwitchedToAntiGrav) {
            audio_.PlaySfx(SFX_FLIP);
            EmitBurst(cpX_ + 6, cpY_ + 7, kDinoPalettes[2].highlight, 14, 0);
            ShowPuzzleBanner(Tr(lang, T_BANNER_AUTO_ANTIGRAV), 3.8f);
        }
    }

    replay_.Reset(runSeed_, static_cast<uint8_t>(selectedRole_), static_cast<uint8_t>(selectedLevel_));
    SyncDynamicViewport();
    camera_.SnapTo({player_.pos.x + player_.w * 0.5f, player_.pos.y + player_.h * 0.5f}, map_, player_.gravDir);
    renderer_.InvalidateStaticCache();

    respawnTimer_      = 0.0f;
    roleSwapCooldown_  = 0.0f;
    levelTimeSec_      = 0.0f;
    levelTicks_        = 0;
    showcaseBannerT_   = 0.0f;
    checkpointBannerT_ = 0.0f;
    showcaseTriggered_ = false;
    clearedViaSecret_  = false;
    chaseAnnounced_    = false;
    vehicleAnnounced_  = false;
    bossSignSeen_      = false;
    bossSignDismissed_ = false;
    bossSignTimer_     = 0.0f;
    activeSignIdx_     = -1;
    UpdateSignProximity();
    gemsInRun_         = 0;
    previewKind_       = 0;
    previewLevel_      = -1;
    previewRole_       = -1;
    bossGhostHp_       = static_cast<float>(boss_.maxHp);
    bossGhostDelay_    = 0.0f;
    shakeTimer_        = 0.0f;
    shakeAmp_          = 0.0f;

    audio_.SetTrack(map_.themeId);
    LogInfo("Loaded level %d ('%s') as role %d (seed=%u, autoAntiGrav=%d)",
            levelIdx + 1, map_.name, selectedRole_, runSeed_, autoSwitchedToAntiGrav ? 1 : 0);
    return true;
}

void Game::SwitchRoleAnytime(int newRoleIdx) noexcept {
    newRoleIdx = Clamp(newRoleIdx, 0, NUM_ROLES - 1);
    const RoleSwapDenyReason deny = EvaluateRoleSwap(player_, map_, selectedRole_, newRoleIdx, roleSwapCooldown_);
    if (deny != SWAP_OK) {
        if (deny != SWAP_DENY_SAME_ROLE) {
            const Language lang = CurrentLang();
            audio_.PlaySfx(SFX_SELECT);
            if (deny == SWAP_DENY_COOLDOWN) {
                char msg[96];
                std::snprintf(msg, sizeof(msg), Tr(lang, T_BANNER_SWAP_COOLDOWN), roleSwapCooldown_);
                ShowPuzzleBanner(msg, 1.4f);
            } else if (deny == SWAP_DENY_MIDAIR) {
                ShowPuzzleBanner(Tr(lang, T_BANNER_SWAP_MIDAIR), 1.8f);
            } else if (deny == SWAP_DENY_IN_WATER) {
                ShowPuzzleBanner(Tr(lang, T_BANNER_SWAP_WATER), 2.0f);
            } else if (deny == SWAP_DENY_INVERTED_GRAV) {
                ShowPuzzleBanner(Tr(lang, T_BANNER_SWAP_INVERTED), 2.4f);
            }
        }
        return;
    }

    selectedRole_     = newRoleIdx;
    roleSwapCooldown_ = PhysConst::ROLE_SWAP_COOLDOWN;
    const RoleDef& r  = kRoles[selectedRole_];

    if (r.breathMax > 0.0f && player_.breath > r.breathMax) {
        player_.breath = r.breathMax;
    }
    player_.tailExcite = 18;
    audio_.PlaySfx(SFX_FLIP);
    EmitBurst(player_.pos.x + 6, player_.pos.y + 7, kDinoPalettes[r.styleId].highlight, 10, 0);
}

void Game::EmitBurst(float x, float y, uint32_t col, int count, uint8_t useGrav) noexcept {
    for (int i = 0; i < count; ++i) {
        uint32_t ph = static_cast<uint32_t>((i * 64) / MaxVal(1, count) + (frameTick_ & 15u));
        float vx = static_cast<float>(FastCos64(ph)) * (95.0f / 127.0f);
        float vy = static_cast<float>(FastSin64(ph)) * (95.0f / 127.0f) - (useGrav ? 45.0f : 25.0f);
        particles_.Emit(x, y, vx, vy, 0.32f + 0.03f * static_cast<float>(i & 3), col, (i & 1) ? 3 : 2, useGrav);
    }
}

void Game::EmitBrickDebris(float x, float y, uint32_t col) noexcept {
    // Classic 4-chunk symmetrical Mario brick break arcs.
    static constexpr float kVx[4] = {-78.0f, 78.0f, -46.0f, 46.0f};
    static constexpr float kVy[4] = {-175.0f, -175.0f, -125.0f, -125.0f};
    static constexpr float kOx[4] = {-4.0f, 4.0f, -3.0f, 3.0f};
    static constexpr float kOy[4] = {-4.0f, -4.0f, 2.0f, 2.0f};
    for (int i = 0; i < 4; ++i) {
        particles_.Emit(x + kOx[i], y + kOy[i], kVx[i], kVy[i], 0.52f, col, 3, 1);
    }
}

void Game::TriggerMicroShake(float durSec, float ampPx) noexcept {
    if (durSec > shakeTimer_) shakeTimer_ = durSec;
    if (ampPx  > shakeAmp_)   shakeAmp_   = ampPx;
}

void Game::EnsureLivePreview(uint8_t kind, int levelIdx, int roleIdx) noexcept {
    const int effLevel = (kind == 3) ? -1 : Clamp(levelIdx, 0, MAX_LEVELS - 1);
    const int effRole  = (kind == 3) ? Clamp(roleIdx, 0, NUM_ROLES - 1) : -1;
    if (previewKind_ == kind && previewLevel_ == effLevel && previewRole_ == effRole && map_.width > 0) {
        return;
    }
    particles_.Clear();
    if (kind == 1 || kind == 2) {
        int lv = effLevel;
        char resolved[520] = {};
        if (PlatformFS::ResolveAssetPath(kLevelFiles[lv], resolved, sizeof(resolved)) &&
            LoadLevelFromFile(resolved, map_, entities_, 1337u + static_cast<uint32_t>(lv * 97))) {
            grid_.Rebuild(entities_);
            if (map_.isBossArena) {
                boss_.Reset(20.0f * TILE_SIZE, 8.0f * TILE_SIZE, map_);
                // Ground Boss onto the actual bridge floor immediately so it never levitates in preview.
                boss_.pos.y = boss_.floorY - boss_.h;
                boss_.prevPos = boss_.pos;
                bossPreviewDir_ = -1;
            } else {
                boss_.active = false;
            }
            if (kind == 1) {
                // Spawn 3 real physics-driven dinosaurs on top of Level 1 Row 15 grass (never inside dirt).
                static constexpr float kStartX[NUM_ROLES] = { 218.0f, 256.0f, 304.0f };
                static constexpr int8_t kInitDir[NUM_ROLES] = { 1, 1, -1 };
                const float spawnY = static_cast<float>(map_.spawnTileY * TILE_SIZE) + 2.0f;
                for (int r = 0; r < NUM_ROLES; ++r) {
                    previewDinos_[r].ResetAt(kStartX[r], spawnY, 1, kRoles[r], false);
                    previewDinos_[r].facing = kInitDir[r];
                    previewDinos_[r].onGround = true;
                    previewDirs_[r] = kInitDir[r];
                    previewInputs_[r] = InputState{};
                }
            }
            renderer_.InvalidateStaticCache();
        }
    } else if (kind == 3) {
        int r = Clamp(roleIdx, 0, NUM_ROLES - 1);
        const char* demoTxt = nullptr;
        if (r == 0) {
            // Classic Meadow Sandbox: enclosed cols 1..12 (x=16..208) strictly inside left 214px diorama.
            demoTxt =
                "NAME:DEMO_CLASSIC\nTHEME:0\nMAP_BEGIN\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#........*.*.#######\n"
                "#.......----.#######\n"
                "#............#######\n"
                "#....B?B.....#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "GGGGGGGGGGGGGGGGGGGG\n"
                "####################\n"
                "####################\n"
                "MAP_END\n";
        } else if (r == 1) {
            // Diver Aqua Sandbox: enclosed cols 1..12 with water grate '=' and real bubbles 'O'.
            demoTxt =
                "NAME:DEMO_DIVER\nTHEME:1\nMAP_BEGIN\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#..----......#######\n"
                "#............#######\n"
                "#~~~~~~~~~~~~#######\n"
                "#~~~~~=~~*~*~#######\n"
                "#~~~~~=~~~~~~#######\n"
                "#~~O~~=~~~O~~#######\n"
                "#~~~~~=~~~~~~#######\n"
                "#~~~~~=~~~~~~#######\n"
                "####################\n"
                "####################\n"
                "####################\n"
                "MAP_END\n";
        } else {
            // AntiGrav Inverted Sandbox: enclosed cols 1..12 with solid ceiling, floor, and mid-air plank.
            demoTxt =
                "NAME:DEMO_ANTIGRAV\nTHEME:2\nMAP_BEGIN\n"
                "####################\n"
                "####################\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#....----....#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "#............#######\n"
                "GGGGGGGGGGGGGGGGGGGG\n"
                "####################\n"
                "####################\n"
                "MAP_END\n";
        }
        if (LoadLevelFromMemory(demoTxt, map_, entities_, 1337u)) {
            grid_.Rebuild(entities_);
            boss_.active = false;
            guideDir_ = 1;
            guideInput_ = InputState{};
            if (r == 0) {
                guideDino_.ResetAt(36.0f, 14.0f * TILE_SIZE - 14.0f, 1, kRoles[0], false);
                guideDino_.onGround = true;
            } else if (r == 1) {
                guideDino_.ResetAt(40.0f, 10.5f * TILE_SIZE, 1, kRoles[1], false);
                guideDino_.inWater = true;
                guideDino_.wasInWater = true;
            } else {
                guideDino_.ResetAt(40.0f, 14.0f * TILE_SIZE - 14.0f, 1, kRoles[2], false);
                guideDino_.onGround = true;
            }
            guideDino_.facing = 1;
            renderer_.InvalidateStaticCache();
        }
    }
    previewKind_  = kind;
    previewLevel_ = effLevel;
    previewRole_  = effRole;
}

void Game::StepLivePreviewTick() noexcept {
    if (map_.width <= 0 || map_.height <= 0) return;

    if (previewKind_ == 1) {
        // Real Level 1 entities patrol & animate while 3 real physics-driven dinosaurs leap over walkers.
        StepEntitiesPhysics(entities_, map_, FIXED_DT, nullptr, 0);
        grid_.Rebuild(entities_);
        map_.UpdateDynamicTiles(FIXED_DT);
        particles_.Update(FIXED_DT);

        for (int r = 0; r < NUM_ROLES; ++r) {
            PlayerState& d = previewDinos_[r];
            if (d.pos.x <= 204.0f) previewDirs_[r] = 1;
            else if (d.pos.x >= 346.0f) previewDirs_[r] = -1;

            bool needJump = false;
            // Detect approaching real ENT_WALKER and jump cleanly over it with real gravity.
            for (uint16_t i = 0; i < entities_.activeCount; ++i) {
                uint16_t id = entities_.denseList[i];
                if (entities_.kind[id] != ENT_WALKER || (entities_.flags[id] & EFLAG_SQUASHED)) continue;
                float dx = (entities_.posX[id] + entities_.w[id] * 0.5f) - (d.pos.x + d.w * 0.5f);
                float dy = AbsF(entities_.posY[id] - d.pos.y);
                if (dy < 22.0f && ((previewDirs_[r] > 0 && dx > -4.0f && dx < 36.0f) ||
                                   (previewDirs_[r] < 0 && dx < 4.0f  && dx > -36.0f))) {
                    needJump = true;
                    break;
                }
            }
            // Occasional playful hop in open meadow well away from overhanging bricks.
            if (!needJump && d.onGround && d.pos.x > 218.0f && d.pos.x < 332.0f &&
                ((frameTick_ + static_cast<uint32_t>(r * 53)) % 155u) == 0u) {
                needJump = true;
            }
            uint16_t mask = (previewDirs_[r] > 0) ? (1u << ACT_RIGHT) : (1u << ACT_LEFT);
            if (needJump && d.onGround) mask |= (1u << ACT_JUMP);
            else if (!d.onGround && d.vel.y < -40.0f) mask |= (1u << ACT_JUMP);
            previewInputs_[r].UpdateFromHeld(mask);
            PlayerStepResult pr = StepPlayerPhysics(d, previewInputs_[r], kRoles[r], map_, FIXED_DT);
            d = pr.state;
        }
    } else if (previewKind_ == 2) {
        // Real selected stage entities & tiles tick live; Level 6 Boss paces cleanly on its bridge floor.
        StepEntitiesPhysics(entities_, map_, FIXED_DT, nullptr, 0);
        grid_.Rebuild(entities_);
        map_.UpdateDynamicTiles(FIXED_DT);
        particles_.Update(FIXED_DT);

        if (map_.isBossArena && boss_.active) {
            boss_.prevPos = boss_.pos;
            boss_.tailPhase = static_cast<uint16_t>(boss_.tailPhase + 3u);
            boss_.pos.x += static_cast<float>(bossPreviewDir_) * 28.0f * FIXED_DT;
            boss_.pos.y = boss_.floorY - boss_.h;
            if (boss_.pos.x <= 252.0f) { boss_.pos.x = 252.0f; bossPreviewDir_ = 1; }
            else if (boss_.pos.x >= 364.0f) { boss_.pos.x = 364.0f; bossPreviewDir_ = -1; }
            boss_.facing = bossPreviewDir_;
        }
    } else if (previewKind_ == 3) {
        // Real StepPlayer physics inside enclosed hero biome sandbox (zero moonwalking, zero teleporting).
        const int r = Clamp(previewRole_, 0, NUM_ROLES - 1);
        PlayerState& d = guideDino_;
        uint16_t mask = 0u;

        if (r == 0) {
            if (d.pos.x <= 30.0f) guideDir_ = 1;
            else if (d.pos.x >= 174.0f) guideDir_ = -1;
            mask |= (guideDir_ > 0) ? (1u << ACT_RIGHT) : (1u << ACT_LEFT);
            bool wantJump = false;
            // Jump cleanly up onto the Row 8 wooden platform or hop under ? block.
            if (d.onGround && guideDir_ > 0 && d.pos.x >= 96.0f && d.pos.x <= 116.0f && d.pos.y > 160.0f) {
                wantJump = true;
            } else if (d.onGround && guideDir_ < 0 && d.pos.x >= 56.0f && d.pos.x <= 72.0f && d.pos.y > 160.0f) {
                wantJump = true;
            }
            if (wantJump || (!d.onGround && d.vel.y < -40.0f)) mask |= (1u << ACT_JUMP);
        } else if (r == 1) {
            if (d.pos.x <= 36.0f) guideDir_ = 1;
            else if (d.pos.x >= 166.0f) guideDir_ = -1;
            mask |= (guideDir_ > 0) ? (1u << ACT_RIGHT) : (1u << ACT_LEFT);
            mask |= (1u << ACT_RUN); // Demonstrate real underwater boost + bubble stream
            float targetY = 166.0f + static_cast<float>(FastSin64(frameTick_ >> 1)) * 0.12f;
            if (d.pos.y > targetY + 4.0f) mask |= (1u << ACT_JUMP);
            else if (d.pos.y < targetY - 4.0f) mask |= (1u << ACT_DOWN);
            if (d.breath < 30.0f) d.breath = 60.0f;
            if (d.waterBoosting && (frameTick_ & 3u) == 0u) {
                particles_.Emit(d.pos.x + (d.facing > 0 ? 0.0f : 12.0f), d.pos.y + 8.0f,
                                -static_cast<float>(d.facing) * 28.0f, -24.0f, 0.30f, RGB32(198, 252, 255), 2, 0);
            }
        } else {
            // AntiGrav: walk right on grass -> clear mid plank -> flip UP onto solid ceiling -> walk left -> flip DOWN!
            if (d.gravDir > 0) {
                guideDir_ = 1;
                mask |= (1u << ACT_RIGHT);
                if (d.onGround && d.pos.x >= 152.0f && d.flipCooldown <= 0.0f) {
                    mask |= (1u << ACT_FLIP);
                }
            } else {
                guideDir_ = -1;
                mask |= (1u << ACT_LEFT);
                if (d.onGround && d.pos.x <= 44.0f && d.flipCooldown <= 0.0f) {
                    mask |= (1u << ACT_FLIP);
                }
            }
        }

        guideInput_.UpdateFromHeld(mask);
        PlayerStepResult pr = StepPlayerPhysics(d, guideInput_, kRoles[r], map_, FIXED_DT);
        d = pr.state;
        const StepEvents& pev = pr.events;
        if (pev.didFlip) {
            EmitBurst(d.pos.x + 6.0f, d.pos.y + 7.0f, RGB32(72, 248, 255), 8, 0);
        }
        if (pev.didBonkTile && map_.GetBase(pev.bonkTileX, pev.bonkTileY) == TILE_QBLOCK) {
            EmitBurst(pev.bonkTileX * TILE_SIZE + 8.0f, pev.bonkTileY * TILE_SIZE + 4.0f, RGB32(255, 218, 76), 6, 1);
        }
        map_.UpdateDynamicTiles(FIXED_DT);
        particles_.Update(FIXED_DT);
    }
}

void Game::RenderLivePreviewWorld(int /*clipLeft*/, int /*clipRight*/, float camX, float camY,
                                  const PlayerState* previewPlayer, int roleIdx, bool showBoss) noexcept {
    PlayerState dummyP;
    if (previewPlayer) {
        dummyP = *previewPlayer;
    } else {
        dummyP.alive = false;
    }
    HudInfo phud;
    phud.levelIdx = Clamp(previewLevel_, 0, MAX_LEVELS - 1);
    phud.roleIdx  = Clamp(roleIdx, 0, NUM_ROLES - 1);
    phud.lang     = CurrentLang();
    phud.hideHud  = true;
    RenderStats pstats;
    const float mapW = static_cast<float>(map_.width * TILE_SIZE);
    const float mapH = static_cast<float>(map_.height * TILE_SIZE);
    const float viewWf = static_cast<float>(renderer_.ViewW());
    const float viewHf = static_cast<float>(renderer_.ViewH());
    const float minCx = (mapW < viewWf) ? (mapW - viewWf) : 0.0f;
    const float maxCx = (mapW > viewWf) ? (mapW - viewWf) : 0.0f;
    const float minCy = (mapH < viewHf) ? (mapH - viewHf) : 0.0f;
    const float maxCy = (mapH > viewHf) ? (mapH - viewHf) : 0.0f;
    Vec2 cp = {Clamp(camX, minCx, maxCx), Clamp(camY, minCy, maxCy)};
    renderer_.DrawWorld(map_, dummyP, kRoles[Clamp(roleIdx, 0, NUM_ROLES - 1)],
                        entities_, grid_, particles_,
                        (showBoss && map_.isBossArena && boss_.active) ? &boss_ : nullptr,
                        cp, 1.0f, frameTick_, phud, pstats, nullptr);
}

void Game::HandleTileActionResult(int res, float fx, float fy) noexcept {
    const Language lang = CurrentLang();
    if (res == 1) {
        const uint8_t th = (map_.themeId < 5) ? map_.themeId : 0;
        audio_.PlaySfx(SFX_BRICK_BREAK);
        EmitBrickDebris(fx, fy, kThemes[th].brickMain);
        TriggerMicroShake(0.09f, 1.2f);
    } else if (res == 2) {
        const bool hadWeapon = player_.hasWeapon;
        player_.hasWeapon = true;
        player_.weaponCooldown = 0.0f;
        EmitBurst(fx, fy - 10, RGB32(255, 198, 48), 12, 1);
        if (!hadWeapon) {
            audio_.PlaySfx(SFX_CHECKPOINT);
            ShowPuzzleBanner(Tr(lang, T_BANNER_GOT_WEAPON), 2.6f);
        } else {
            audio_.PlaySfx(SFX_SELECT);
        }
    } else if (res == 3) {
        audio_.PlaySfx(SFX_SWITCH);
        EmitBurst(fx, fy, RGB32(72, 248, 128), 12, 0);
    } else if (res == 4) {
        audio_.PlaySfx(SFX_SELECT);
    } else if (res == 5) {
        audio_.PlaySfx(SFX_SPLASH);
        EmitBurst(fx, fy, RGB32(72, 232, 255), 14, 0);
        ShowPuzzleBanner(Tr(lang, map_.floodActive ? T_BANNER_VALVE_OPEN : T_BANNER_VALVE_CLOSE), 2.4f);
    } else if (res == 6) {
        audio_.PlaySfx(SFX_WIN);
        EmitBurst(fx, fy, RGB32(255, 232, 78), 18, 0);
        ShowPuzzleBanner(Tr(lang, T_BANNER_PUZZLE_SOLVED), 2.8f);
    } else if (res == 7) {
        audio_.PlaySfx(SFX_HURT);
        EmitBurst(fx, fy, HazardCol::FILL, 10, 0);
        ShowPuzzleBanner(Tr(lang, T_BANNER_SEQ_WRONG), 2.2f);
    } else if (res == 8) {
        audio_.PlaySfx(SFX_SWITCH);
        EmitBurst(fx, fy, RGB32(255, 148, 62), 14, 0);
        ShowPuzzleBanner(Tr(lang, T_BANNER_CRYSTAL_HIT), 2.4f);
    } else if (res == 9) {
        audio_.PlaySfx(SFX_SWITCH);
        EmitBurst(fx, fy, RGB32(72, 238, 255), 12, 0);
        ShowPuzzleBanner(Tr(lang, map_.toggleChannelB ? T_BANNER_TOGGLE_A : T_BANNER_TOGGLE_B), 2.2f);
    }
}

void Game::DamagePlayer(int amount, float knockDirX) noexcept {
    if (!player_.alive || player_.invulnTimer > 0.0f) return;
    player_.hp -= amount;
    audio_.PlaySfx(SFX_HURT);
    EmitBurst(player_.pos.x + 6, player_.pos.y + 7, HazardCol::FILL, 10, 1);

    if (player_.hp <= 0) {
        KillPlayer();
    } else {
        player_.invulnTimer = PhysConst::INVULN_TIME;
        player_.vel.x = knockDirX * 140.0f;
        player_.vel.y = -static_cast<float>(player_.gravDir) * 210.0f;
        player_.onGround = false;
    }
}

void Game::KillPlayer() noexcept {
    if (!player_.alive) return;
    player_.alive = false;
    player_.hp = 0;
    respawnTimer_ = 0.55f;
    // Freeze interpolation bases so the 0.55s death pause never sawtooth-jitters camera or entities.
    camera_.prevPos = camera_.pos;
    player_.prevPos = player_.pos;
    for (uint16_t i = 0; i < entities_.activeCount; ++i) {
        uint16_t id = entities_.denseList[i];
        entities_.prevX[id] = entities_.posX[id];
        entities_.prevY[id] = entities_.posY[id];
    }
    audio_.PlaySfx(SFX_HURT);
    EmitBurst(player_.pos.x + 6, player_.pos.y + 7, kDinoPalettes[kRoles[selectedRole_].styleId].body, 16, 1);
}

void Game::RespawnAtCheckpoint(bool keepWeapon) noexcept {
    bool prevWpn = keepWeapon && player_.hasWeapon;
    int8_t g = cpGravDir_;
    if (g < 0 && !(kRoles[selectedRole_].abil & kFlipGrav)) g = 1;
    player_.ResetAt(cpX_, cpY_, g, kRoles[selectedRole_], prevWpn);
    player_.invulnTimer = 1.0f;
    roleSwapCooldown_   = 0.0f;
    if (map_.isBossArena) {
        // Reload base Level 6 tiles so Phase 1 starts cleanly; keep current map if reload fails.
        char resolved[520] = {};
        if (PlatformFS::ResolveAssetPath(kLevelFiles[selectedLevel_], resolved, sizeof(resolved)) &&
            LoadLevelFromFile(resolved, map_, entities_, runSeed_)) {
            SnapshotInitialEnemies();
            grid_.Rebuild(entities_);
            renderer_.InvalidateStaticCache();
            if (map_.totalGems > 0) gemsInRun_ = 0;
        } else {
            RestoreInitialEnemies();
            LogWarn("RespawnAtCheckpoint: failed to reload Boss arena '%s'; keeping intact map state", kLevelFiles[selectedLevel_]);
        }
        boss_.Reset(20.0f * TILE_SIZE, 8.0f * TILE_SIZE, map_);
        bossGhostHp_    = static_cast<float>(boss_.maxHp);
        bossGhostDelay_ = 0.0f;
    } else {
        // Re-arm delay pads ahead of the respawn checkpoint so caged chasers & timed gates reset cleanly on retry.
        if (map_.delayTriggered || map_.delayCompleted) {
            const int cpTx = static_cast<int>(cpX_) / TILE_SIZE;
            bool padAhead = false;
            for (int ty = 0; ty < map_.height && !padAhead; ++ty) {
                for (int tx = cpTx + 1; tx < map_.width; ++tx) {
                    if (map_.GetBase(tx, ty) == TILE_DELAY_PAD) { padAhead = true; break; }
                }
            }
            if (padAhead) {
                map_.delayTriggered = false;
                map_.delayCompleted = false;
                map_.delayTimer     = 0.0f;
                for (int ty = 0; ty < map_.height; ++ty) {
                    for (int tx = 0; tx < map_.width; ++tx) {
                        if (map_.GetBase(tx, ty) == TILE_DELAY_PAD) {
                            map_.dynState[map_.Index(tx, ty)] = DYN_INTACT;
                        }
                    }
                }
                ++map_.visualVersion;
            }
        }
        RestoreInitialEnemies();
    }
    shakeTimer_ = 0.0f;
    shakeAmp_   = 0.0f;
    UpdateSignProximity();
    SyncDynamicViewport();
    camera_.SnapTo({player_.pos.x + player_.w * 0.5f, player_.pos.y + player_.h * 0.5f}, map_, player_.gravDir);
    EmitBurst(cpX_ + 6, cpY_ + 7, RGB32(120, 255, 180), 10, 0);
}

void Game::StepGameplayTick(const InputState& in) noexcept {
    ++frameTick_;
    replay_.RecordTick(in.held, in.directRolePick);

    const Language lang = CurrentLang();
    if (showcaseBannerT_ > 0.0f)   showcaseBannerT_   = MaxVal(0.0f, showcaseBannerT_ - FIXED_DT);
    if (checkpointBannerT_ > 0.0f) checkpointBannerT_ = MaxVal(0.0f, checkpointBannerT_ - FIXED_DT);
    if (puzzleBannerT_ > 0.0f)     puzzleBannerT_     = MaxVal(0.0f, puzzleBannerT_ - FIXED_DT);
    if (roleSwapCooldown_ > 0.0f)  roleSwapCooldown_  = MaxVal(0.0f, roleSwapCooldown_ - FIXED_DT);

    // Boss Arena (Level 6) signpost reminds only once: auto-dismiss after 5.5s or once player walks away
    if (map_.isBossArena && bossSignSeen_ && !bossSignDismissed_ && activeSignIdx_ >= 0) {
        bossSignTimer_ += FIXED_DT;
        if (bossSignTimer_ >= 5.5f) {
            bossSignDismissed_ = true;
            activeSignIdx_ = -1;
        }
    }

    if (!player_.alive) {
        camera_.prevPos = camera_.pos;
        player_.prevPos = player_.pos;
        for (uint16_t i = 0; i < entities_.activeCount; ++i) {
            uint16_t id = entities_.denseList[i];
            entities_.prevX[id] = entities_.posX[id];
            entities_.prevY[id] = entities_.posY[id];
        }
        particles_.Update(FIXED_DT);
        respawnTimer_ -= FIXED_DT;
        if (respawnTimer_ <= 0.0f) RespawnAtCheckpoint(true);
        return;
    }

    if (in.directRolePick >= 0 && in.directRolePick < NUM_ROLES) {
        SwitchRoleAnytime(in.directRolePick);
    } else if (in.IsPressed(ACT_SWITCH_ROLE)) {
        SwitchRoleAnytime((selectedRole_ + 1) % NUM_ROLES);
    }

    levelTimeSec_ += FIXED_DT;
    ++levelTicks_;

    const RoleDef& role = kRoles[selectedRole_];

    if (map_.UpdateDynamicTiles(FIXED_DT)) {
        audio_.PlaySfx(SFX_WIN);
        ShowPuzzleBanner(Tr(lang, T_BANNER_DELAY_OPENED), 2.2f);
    }

    PlayerStepResult pr = StepPlayerPhysics(player_, in, role, map_, FIXED_DT);
    player_ = pr.state;
    const StepEvents& ev = pr.events;

    if (ev.hitWaterReset) {
        audio_.PlaySfx(SFX_SPLASH);
        EmitBurst(player_.pos.x + 6, player_.pos.y + 7, RGB32(110, 232, 255), 14, 1);
        RespawnAtCheckpoint(true);
        ShowPuzzleBanner(Tr(lang, T_BANNER_WATER_RESET), 2.4f);
        return;
    }

    if (player_.waterBoosting && ((frameTick_ & 3u) == 0u)) {
        particles_.Emit(player_.pos.x + ((player_.facing > 0) ? 0.0f : 12.0f),
                        player_.pos.y + 8.0f,
                        -static_cast<float>(player_.facing) * 28.0f, -24.0f,
                        0.30f, RGB32(198, 252, 255), 2, 0);
    }

    if (ev.didJump) audio_.PlaySfx(SFX_JUMP);
    if (ev.didFlip) {
        audio_.PlaySfx(SFX_FLIP);
        EmitBurst(player_.pos.x + 6, player_.pos.y + 7, RGB32(72, 248, 255), 10, 0);
    }
    if (ev.didEnterWater || ev.didExitWater) {
        audio_.PlaySfx(SFX_SPLASH);
        EmitBurst(player_.pos.x + 6, player_.pos.y + 7, RGB32(140, 240, 255), 8, 1);
    }
    if (ev.didRefillBubble) {
        audio_.PlaySfx(SFX_BUBBLE);
        EmitBurst(player_.pos.x + 6, player_.pos.y + 4, RGB32(200, 252, 255), 6, 0);
    }
    if (ev.didShoot) {
        float sx = player_.pos.x + ((player_.facing > 0) ? (player_.w + 1.0f) : -9.0f);
        float sy = player_.pos.y + 3.0f;
        entities_.Spawn(ENT_PLAYER_SHOT, sx, sy, 8.0f, 8.0f, static_cast<float>(player_.facing) * 255.0f, 0.0f);
        audio_.PlaySfx(SFX_JUMP);
        EmitBurst(sx + 4, sy + 4, RGB32(255, 192, 52), 5, 0);
    }
    if (ev.didShootCooldownWarn) {
        audio_.PlaySfx(SFX_SELECT);
    }
    if (ev.didStepDelayPad) {
        map_.TriggerDelayPad(ev.delayPadX, ev.delayPadY);
        audio_.PlaySfx(SFX_SWITCH);
        ShowPuzzleBanner(Tr(lang, T_BANNER_DELAY_STARTED), 2.0f);
    }
    if (ev.didSuffocateDmg) {
        DamagePlayer(1, 0.0f);
        if (!player_.alive) return;
    }
    if (ev.hitLethalSpike)  { KillPlayer(); return; }
    if (ev.fellOutOfWorld)  { KillPlayer(); return; }

    if (ev.didBonkTile) {
        int res = map_.TriggerTileAction(ev.bonkTileX, ev.bonkTileY, role.abil, player_.gravDir, false);
        HandleTileActionResult(res, static_cast<float>(ev.bonkTileX * TILE_SIZE + 8), static_cast<float>(ev.bonkTileY * TILE_SIZE + 8));
    }
    if (ev.didTouchCeilSw) {
        int res = map_.TriggerTileAction(ev.ceilSwX, ev.ceilSwY, role.abil, player_.gravDir, false);
        HandleTileActionResult(res, static_cast<float>(ev.ceilSwX * TILE_SIZE + 8), static_cast<float>(ev.ceilSwY * TILE_SIZE + 12));
    }

    {
        const float trigEps = 0.01f;
        int x0 = FastFloor((player_.pos.x + trigEps) / static_cast<float>(TILE_SIZE));
        int x1 = FastFloor((player_.pos.x + player_.w - trigEps) / static_cast<float>(TILE_SIZE));
        int y0 = FastFloor((player_.pos.y + trigEps) / static_cast<float>(TILE_SIZE));
        int y1 = FastFloor((player_.pos.y + player_.h - trigEps) / static_cast<float>(TILE_SIZE));
        for (int ty = y0; ty <= y1; ++ty) {
            for (int tx = x0; tx <= x1; ++tx) {
                if (!map_.InBounds(tx, ty)) continue;
                uint8_t gemIdx = map_.CollectGem(tx, ty);
                if (gemIdx != 0xFF) {
                    ++gemsInRun_;
                    if (gemIdx < 64) save_.collectedGems[selectedLevel_] |= (1ULL << gemIdx);
                    player_.tailExcite = 16;
                    audio_.PlaySfx(SFX_GEM);
                    const float gx = static_cast<float>(tx * TILE_SIZE + 8);
                    const float gy = static_cast<float>(ty * TILE_SIZE + 8);
                    particles_.Emit(gx, gy - 2, -26.0f, -54.0f, 0.28f, RGB32(255, 244, 152), 2, 0);
                    particles_.Emit(gx, gy - 2,  26.0f, -54.0f, 0.28f, RGB32(255, 224, 72),  2, 0);
                    particles_.Emit(gx, gy - 4,   0.0f, -68.0f, 0.32f, RGB32(255, 255, 232), 2, 0);
                }

                uint8_t t = map_.GetBase(tx, ty);
                if (t == TILE_CHECKPOINT && player_.alive) {
                    int idx = map_.Index(tx, ty);
                    if (map_.dynState[idx] != DYN_SPENT) {
                        map_.dynState[idx] = DYN_SPENT;
                        cpX_ = static_cast<float>(tx * TILE_SIZE + 2);
                        cpY_ = static_cast<float>(ty * TILE_SIZE + 2);
                        // Preserve inverted gravity when AntiGrav activates a checkpoint while inverted.
                        cpGravDir_ = (player_.gravDir < 0 && (role.abil & kFlipGrav)) ? -1 : 1;
                        checkpointBannerT_ = 2.2f;
                        player_.hp = player_.maxHp;
                        player_.tailExcite = 24;
                        audio_.PlaySfx(SFX_CHECKPOINT);
                        EmitBurst(cpX_ + 6, cpY_ + 6, RGB32(72, 248, 128), 12, 0);
                    }
                } else if (t == TILE_SHOWCASE && !showcaseTriggered_) {
                    showcaseTriggered_ = true;
                    showcaseBannerT_ = 2.6f;
                } else if (t == TILE_GOAL || t == TILE_SECRET_GOAL) {
                    if (player_.alive && CanTriggerGoalTile(player_, role.abil, map_, tx, ty)) {
                        clearedViaSecret_ = (t == TILE_SECRET_GOAL);
                        save_.cleared[selectedLevel_][selectedRole_] = 1;
                        if (clearedViaSecret_) save_.secretCleared[selectedLevel_] = 1;
                        uint32_t prevBest = save_.bestTicks[selectedLevel_][selectedRole_];
                        if (prevBest == 0 || levelTicks_ < prevBest) save_.bestTicks[selectedLevel_][selectedRole_] = levelTicks_;
                        PersistSaveSafe();
                        audio_.PlaySfx(SFX_WIN);
                        screen_ = SCR_LEVEL_CLEAR;
                        menuCursor_ = 0;
                        return;
                    }
                }
            }
        }
    }

    // Activate pursuit chasers: caged chasers wake the instant their front gate opens; uncaged chasers wake on corridor entry.
    if (entities_.kindCount[ENT_CHASER] > 0u) {
        for (uint16_t idx = 0; idx < entities_.activeCount; ++idx) {
        uint16_t id = entities_.denseList[idx];
        if (entities_.kind[id] == ENT_CHASER && !(entities_.flags[id] & EFLAG_ACTIVE_MECH) &&
            entities_.posX[id] <= entities_.homeX[id] + 4.0f) {
            int homeTx = FastFloor((entities_.homeX[id] + entities_.w[id] * 0.5f) / static_cast<float>(TILE_SIZE));
            int homeTy = FastFloor((entities_.homeY[id] + entities_.h[id] * 0.5f) / static_cast<float>(TILE_SIZE));
            bool hasFrontGate = false;
            bool frontGateClosed = false;
            for (int dx = 1; dx <= 6; ++dx) {
                for (int dy = -1; dy <= 0; ++dy) {
                    uint8_t gt = map_.GetBase(homeTx + dx, homeTy + dy);
                    if (gt == TILE_GATE_PUZZLE || gt == TILE_GATE || gt == TILE_GATE_B) {
                        hasFrontGate = true;
                        if (map_.IsSolidFor(homeTx + dx, homeTy + dy, 0u, 1)) frontGateClosed = true;
                    }
                }
            }
            bool shouldWake = false;
            if (hasFrontGate) {
                // Only wake caged chaser if its front gate is open AND player is still within the chase corridor before the slam-door.
                shouldWake = (!frontGateClosed) &&
                             (player_.pos.x < entities_.homeX[id] + 44.0f * static_cast<float>(TILE_SIZE));
            } else {
                shouldWake = (player_.pos.x > entities_.homeX[id] + 56.0f &&
                              player_.pos.x < entities_.homeX[id] + 30.0f * static_cast<float>(TILE_SIZE) &&
                              AbsF(player_.pos.y - entities_.homeY[id]) < 48.0f);
            }
            if (shouldWake) {
                entities_.flags[id] |= EFLAG_ACTIVE_MECH;
                entities_.timer[id] = 0.0f; // Starts 0.45s roar telegraph windup.
                if (!chaseAnnounced_) {
                    chaseAnnounced_ = true;
                    TriggerMicroShake(0.28f, 2.5f);
                    audio_.PlaySfx(SFX_BRICK_BREAK);
                    ShowPuzzleBanner(Tr(lang, T_BANNER_CHASE_START), 2.8f);
                }
            }
        }
    }
    }

    ProjectileHit pHits[8];
    int nHits = StepEntitiesPhysics(entities_, map_, FIXED_DT, pHits, 8, &player_);
    for (int h = 0; h < nHits; ++h) {
        int res = map_.TriggerTileAction(pHits[h].tx, pHits[h].ty, role.abil, player_.gravDir, true);
        HandleTileActionResult(res, static_cast<float>(pHits[h].tx * TILE_SIZE + 8), static_cast<float>(pHits[h].ty * TILE_SIZE + 8));
    }

    if (boss_.active) {
        BossEvents bev = StepBossAI(boss_, player_, in, role, map_, entities_, rng_, FIXED_DT);
        if (bev.didAttackFire) audio_.PlaySfx(SFX_BRICK_BREAK);
        HandleBossPhaseEvents(bev);
    }

    grid_.Rebuild(entities_);

    bool stompedThisTick = false;
    float preStompVy = player_.vel.y;
    AABB pBox = player_.Box();
    grid_.QueryAABB(pBox, [&](uint16_t id) -> bool {
        if (!entities_.active[id] || !player_.alive) return false;
        if (entities_.flags[id] & EFLAG_SQUASHED) return true;
        AABB eBox = entities_.GetBox(id);
        uint8_t k = entities_.kind[id];

        if (k == ENT_FLOAT_RAFT || k == ENT_VEHICLE) {
            bool landedOnSurf = false;
            if (player_.gravDir > 0 && player_.vel.y >= -10.0f &&
                pBox.Right() > eBox.Left() + 2.0f && pBox.Left() < eBox.Right() - 2.0f &&
                player_.prevPos.y + player_.h <= eBox.Top() + 6.0f &&
                pBox.Bottom() >= eBox.Top() - 2.0f) {
                player_.pos.y = eBox.Top() - player_.h;
                player_.vel.y = 0.0f;
                player_.onGround = true;
                player_.airFlipReady = true;
                landedOnSurf = true;
            } else if (player_.gravDir < 0 && player_.vel.y <= 10.0f &&
                       pBox.Right() > eBox.Left() + 2.0f && pBox.Left() < eBox.Right() - 2.0f &&
                       player_.prevPos.y >= eBox.Bottom() - 6.0f &&
                       pBox.Top() <= eBox.Bottom() + 2.0f) {
                player_.pos.y = eBox.Bottom();
                player_.vel.y = 0.0f;
                player_.onGround = true;
                player_.airFlipReady = true;
                landedOnSurf = true;
            }
            if (landedOnSurf) {
                if (k == ENT_VEHICLE) {
                    entities_.flags[id] |= EFLAG_ACTIVE_MECH;
                    if (!vehicleAnnounced_) {
                        vehicleAnnounced_ = true;
                        audio_.PlaySfx(SFX_SWITCH);
                        ShowPuzzleBanner(Tr(lang, T_BANNER_VEHICLE_RIDE), 2.6f);
                    }
                    // Carry rider with forward vehicle velocity while clamping to solid walls.
                    float carryDx = (entities_.velX[id] > 0.0f) ? (entities_.velX[id] * FIXED_DT) : 0.0f;
                    if (carryDx != 0.0f) {
                        float nextX = player_.pos.x + carryDx;
                        int y0 = FastFloor((player_.pos.y + 0.5f) / static_cast<float>(TILE_SIZE));
                        int y1 = FastFloor((player_.pos.y + player_.h - 0.5f) / static_cast<float>(TILE_SIZE));
                        bool blocked = false;
                        if (carryDx > 0.0f) {
                            int rx = FastFloor((nextX + player_.w - 0.01f) / static_cast<float>(TILE_SIZE));
                            for (int ty = y0; ty <= y1; ++ty) {
                                if (map_.IsSolidFor(rx, ty, role.abil, player_.gravDir)) {
                                    nextX = static_cast<float>(rx * TILE_SIZE) - player_.w;
                                    blocked = true;
                                    break;
                                }
                            }
                        } else {
                            int lx = FastFloor((nextX + 0.01f) / static_cast<float>(TILE_SIZE));
                            for (int ty = y0; ty <= y1; ++ty) {
                                if (map_.IsSolidFor(lx, ty, role.abil, player_.gravDir)) {
                                    nextX = static_cast<float>((lx + 1) * TILE_SIZE);
                                    blocked = true;
                                    break;
                                }
                            }
                        }
                        if (!blocked || AbsF(nextX - player_.pos.x) > 0.0f) {
                            player_.pos.x = nextX;
                        }
                    }
                }
                pBox = player_.Box();
            }
            return true;
        }

        if (!pBox.Overlaps(eBox)) return true;

        if (k == ENT_CHASER) {
            if (entities_.flags[id] & EFLAG_ACTIVE_MECH) {
                KillPlayer();
                return false;
            }
            return true;
        }
        if (k == ENT_HEART_PICKUP) {
            if (player_.hp < player_.maxHp) {
                ++player_.hp;
                audio_.PlaySfx(SFX_CHECKPOINT);
                EmitBurst(eBox.CenterX(), eBox.CenterY(), RGB32(255, 92, 118), 8, 0);
                entities_.Despawn(id);
            }
            return true;
        }
        if (k == ENT_BERRY_PICKUP) {
            player_.speedBoostTimer = 6.0f;
            player_.tailExcite = 24;
            audio_.PlaySfx(SFX_GEM);
            EmitBurst(eBox.CenterX(), eBox.CenterY(), RGB32(255, 92, 204), 10, 0);
            entities_.Despawn(id);
            return true;
        }
        if (k == ENT_BOSS_SHOT) {
            // Barrier pillars telegraph for 0.55s before dealing damage and persist as lane blockers.
            if (entities_.flags[id] & EFLAG_BOSS_BARRIER) {
                if (entities_.timer[id] >= 0.55f) {
                    float knockX = (pBox.CenterX() < eBox.CenterX()) ? -1.0f : 1.0f;
                    if (player_.invulnTimer <= 0.0f) NotifyBossMoveHit(boss_, 1.0f);
                    DamagePlayer(1, knockX);
                }
                return true;
            }
            float knockX = (pBox.CenterX() < eBox.CenterX()) ? -1.0f : 1.0f;
            if (player_.invulnTimer <= 0.0f) NotifyBossMoveHit(boss_, 1.0f);
            DamagePlayer(1, knockX);
            entities_.Despawn(id);
            return true;
        }
        if (entities_.IsEnemy(id)) {
            if (k == ENT_SWIMMER) {
                int stx = FastFloor(eBox.CenterX() / static_cast<float>(TILE_SIZE));
                int sty = FastFloor(eBox.CenterY() / static_cast<float>(TILE_SIZE));
                if (map_.IsDrainedFloodTile(stx, sty)) return true;
            }
            bool isStomp = false;
            if (stompedThisTick) {
                float savedVy = player_.vel.y;
                player_.vel.y = preStompVy;
                isStomp = IsStompContact(player_, eBox, role, map_);
                player_.vel.y = savedVy;
            } else {
                preStompVy = player_.vel.y;
                isStomp = IsStompContact(player_, eBox, role, map_);
            }
            if (isStomp) {
                stompedThisTick = true;
                float bounce = (player_.stompCombo == 0) ? PhysConst::STOMP_BOUNCE_1 : PhysConst::STOMP_BOUNCE_2;
                player_.vel.y = -static_cast<float>(player_.gravDir) * bounce;
                player_.jumpCutApplied = false;
                player_.tailExcite = 20;
                audio_.PlaySfx((player_.stompCombo == 0) ? SFX_STOMP : SFX_STOMP_COMBO);
                ++player_.stompCombo;
                entities_.flags[id] |= EFLAG_SQUASHED;
                entities_.timer[id] = 0.0f;
                entities_.velX[id] = 0.0f;
                EmitBurst(eBox.CenterX(), eBox.CenterY(), HazardCol::STRIPE, 8, 1);
            } else {
                float knockX = (pBox.CenterX() < eBox.CenterX()) ? -1.0f : 1.0f;
                DamagePlayer(1, knockX);
            }
        }
        return true;
    });

    if (entities_.kindCount[ENT_PLAYER_SHOT] > 0u) {
        for (uint16_t idx = 0; idx < entities_.activeCount; ) {
        uint16_t sid = entities_.denseList[idx];
        if (entities_.kind[sid] != ENT_PLAYER_SHOT) { ++idx; continue; }
        AABB sBox = entities_.GetBox(sid);
        bool consumed = false;

        if (boss_.active && player_.alive && sBox.Overlaps(boss_.Box())) {
            if (boss_.TakeDamage(2)) {
                bossGhostDelay_ = 0.0f;
                TriggerMicroShake(0.11f, 1.5f);
                audio_.PlaySfx(SFX_STOMP_COMBO);
                EmitBurst(sBox.CenterX(), sBox.CenterY(), RGB32(255, 224, 68), 12, 1);
                BossEvents phaseEv{};
                ApplyBossArenaPhase(boss_, map_, phaseEv);
                HandleBossPhaseEvents(phaseEv);
                entities_.Despawn(sid);
                consumed = true;
            }
        }
        if (!consumed) {
            grid_.QueryAABB(sBox, [&](uint16_t eid) -> bool {
                if (eid == sid || !entities_.active[eid] || !entities_.IsEnemy(eid)) return true;
                if (entities_.flags[eid] & EFLAG_SQUASHED) return true;
                if (entities_.kind[eid] == ENT_SWIMMER) {
                    int stx = FastFloor((entities_.posX[eid] + entities_.w[eid] * 0.5f) / static_cast<float>(TILE_SIZE));
                    int sty = FastFloor((entities_.posY[eid] + entities_.h[eid] * 0.5f) / static_cast<float>(TILE_SIZE));
                    if (map_.IsDrainedFloodTile(stx, sty)) return true;
                }
                if (sBox.Overlaps(entities_.GetBox(eid))) {
                    entities_.flags[eid] |= EFLAG_SQUASHED;
                    entities_.timer[eid] = 0.0f;
                    entities_.velX[eid] = 0.0f;
                    audio_.PlaySfx(SFX_STOMP);
                    EmitBurst(sBox.CenterX(), sBox.CenterY(), RGB32(255, 168, 48), 10, 1);
                    entities_.Despawn(sid);
                    consumed = true;
                    return false;
                }
                return true;
            });
        }
        if (!consumed) ++idx;
    }
    }

    if (boss_.active && player_.alive) {
        AABB bBox = boss_.Box();
        if (player_.Box().Overlaps(bBox)) {
            bool isBossStomp = false;
            if (stompedThisTick) {
                float savedVy = player_.vel.y;
                player_.vel.y = preStompVy;
                isBossStomp = IsStompContact(player_, bBox, role, map_);
                player_.vel.y = savedVy;
            } else {
                isBossStomp = IsStompContact(player_, bBox, role, map_);
            }
            if (isBossStomp && boss_.phase == BPHASE_RECOVER) {
                // Separate from Boss AABB, suppress jump-cut, and grant brief grace to prevent next-frame self-damage.
                // Apply phase shift BEFORE separation clamping so ceiling check sees any newly spawned Phase 3 spikes.
                const bool dealt = boss_.TakeDamage(2);
                bool shiftedP3 = false;
                if (dealt) {
                    bossGhostDelay_ = 0.0f;
                    TriggerMicroShake(0.14f, 2.0f);
                    BossEvents phaseEv{};
                    ApplyBossArenaPhase(boss_, map_, phaseEv);
                    shiftedP3 = phaseEv.didShiftPhase3;
                    HandleBossPhaseEvents(phaseEv);
                }
                bool capP3SpikeBounce = false;
                if (player_.gravDir > 0) {
                    float targetY = bBox.Top() - player_.h - 0.5f;
                    int txL = FastFloor((player_.pos.x + 1.0f) / static_cast<float>(TILE_SIZE));
                    int txR = FastFloor((player_.pos.x + player_.w - 1.0f) / static_cast<float>(TILE_SIZE));
                    int tyTop = FastFloor(targetY / static_cast<float>(TILE_SIZE));
                    bool blocked = false;
                    for (int tx = txL; tx <= txR; ++tx) {
                        if (map_.IsSolidFor(tx, tyTop, role.abil, player_.gravDir)) { blocked = true; break; }
                    }
                    if (blocked) {
                        float safeY = static_cast<float>((tyTop + 1) * TILE_SIZE) + 0.5f;
                        if (safeY > targetY) targetY = safeY;
                    }
                    player_.pos.y = targetY;
                    // Guard against overhead TILE_SPIKE_DOWN on ANY Phase 3 stomp (not only on the P2->P3 transition tick).
                    int tyCur = FastFloor(player_.pos.y / static_cast<float>(TILE_SIZE));
                    for (int tyChk = tyCur; tyChk >= tyCur - 3 && !capP3SpikeBounce; --tyChk) {
                        for (int tx = txL - 1; tx <= txR + 1; ++tx) {
                            if (map_.GetBase(tx, tyChk) == TILE_SPIKE_DOWN) {
                                capP3SpikeBounce = true;
                                break;
                            }
                        }
                    }
                } else {
                    float targetY = bBox.Bottom() + 0.5f;
                    int txL = FastFloor((player_.pos.x + 1.0f) / static_cast<float>(TILE_SIZE));
                    int txR = FastFloor((player_.pos.x + player_.w - 1.0f) / static_cast<float>(TILE_SIZE));
                    int tyBot = FastFloor((targetY + player_.h) / static_cast<float>(TILE_SIZE));
                    bool blocked = false;
                    for (int tx = txL; tx <= txR; ++tx) {
                        if (map_.IsSolidFor(tx, tyBot, role.abil, player_.gravDir)) { blocked = true; break; }
                    }
                    if (blocked) {
                        float safeY = static_cast<float>(tyBot * TILE_SIZE) - player_.h - 0.5f;
                        if (safeY < targetY) targetY = safeY;
                    }
                    player_.pos.y = targetY;
                }
                const float playerCenterX = player_.pos.x + player_.w * 0.5f;
                if (capP3SpikeBounce) {
                    // Prevent overhead Phase 3 ceiling spikes from insta-killing on forced stomp bounce.
                    player_.vel.y = -140.0f;
                    player_.vel.x = (playerCenterX < bBox.CenterX()) ? -145.0f : 145.0f;
                    if (player_.invulnTimer < 0.30f) player_.invulnTimer = 0.30f;
                } else {
                    player_.vel.y = -static_cast<float>(player_.gravDir) * 320.0f;
                    player_.vel.x = (playerCenterX < bBox.CenterX()) ? -120.0f : 120.0f;
                    if (player_.invulnTimer < 0.20f) player_.invulnTimer = 0.20f;
                }
                player_.jumpCutApplied = true;
                player_.tailExcite = 22;
                audio_.PlaySfx(dealt ? SFX_STOMP_COMBO : SFX_STOMP);
                if (dealt) {
                    const float burstY = (player_.gravDir > 0) ? bBox.Top() : bBox.Bottom();
                    EmitBurst(bBox.CenterX(), burstY, RGB32(96, 255, 168), 14, 1);
                }
            } else {
                // Non-green crown stomp or body contact deals contact damage to the player.
                float knockX = (player_.pos.x < boss_.pos.x) ? -1.0f : 1.0f;
                if (player_.invulnTimer <= 0.0f) {
                    NotifyBossMoveHit(boss_, 1.0f);
                    if (isBossStomp && puzzleBannerT_ <= 0.0f) {
                        ShowPuzzleBanner(Tr(lang, T_BANNER_BOSS_ARMOR), 1.8f);
                    }
                }
                DamagePlayer(1, knockX);
            }
        }
    }

    if (map_.isBossArena && boss_.defeated && player_.alive) {
        clearedViaSecret_ = false;
        save_.cleared[selectedLevel_][selectedRole_] = 1;
        uint32_t prevBest = save_.bestTicks[selectedLevel_][selectedRole_];
        if (prevBest == 0 || levelTicks_ < prevBest) save_.bestTicks[selectedLevel_][selectedRole_] = levelTicks_;
        PersistSaveSafe();
        audio_.PlaySfx(SFX_WIN);
        EnterEndingCg();
        return;
    }

    particles_.Update(FIXED_DT);
    if (shakeTimer_ > 0.0f) {
        shakeTimer_ = MaxVal(0.0f, shakeTimer_ - FIXED_DT);
        if (shakeTimer_ <= 0.0f) shakeAmp_ = 0.0f;
    }
    if (map_.isBossArena && boss_.active) {
        float curHp = static_cast<float>(boss_.hp);
        if (bossGhostHp_ <= 0.0f || curHp > bossGhostHp_) {
            bossGhostHp_ = curHp;
            bossGhostDelay_ = 0.0f;
        } else if (curHp < bossGhostHp_) {
            bossGhostDelay_ += FIXED_DT;
            if (bossGhostDelay_ > 0.38f) {
                bossGhostHp_ += (curHp - bossGhostHp_) * 0.11f;
                if (bossGhostHp_ - curHp < 0.08f) bossGhostHp_ = curHp;
            }
        }
    }
    UpdateSignProximity();
    camera_.Update({player_.pos.x + player_.w * 0.5f, player_.pos.y + player_.h * 0.5f},
                   player_.facing, showcaseBannerT_ > 0.0f, map_, FIXED_DT, player_.gravDir);
}

void Game::HandleBossPhaseEvents(const BossEvents& bev) noexcept {
    const Language lang = CurrentLang();
    if (bev.didShiftPhase2) {
        audio_.PlaySfx(SFX_SPLASH);
        EmitBurst(boss_.pos.x + 17, boss_.pos.y + 17, RGB32(72, 238, 255), 22, 1);
        ShowPuzzleBanner(Tr(lang, T_BANNER_BOSS_PHASE2), 3.2f);
    }
    if (bev.didShiftPhase3) {
        audio_.PlaySfx(SFX_FLIP);
        EmitBurst(boss_.pos.x + 17, boss_.pos.y + 17, RGB32(255, 82, 168), 26, 1);
        ShowPuzzleBanner(Tr(lang, T_BANNER_BOSS_PHASE3), 3.4f);
    }
}

void Game::UpdateSignProximity() noexcept {
    if (map_.isBossArena) {
        if (bossSignDismissed_) {
            activeSignIdx_ = -1;
        } else {
            int found = map_.FindNearbySign(player_.pos.x + player_.w * 0.5f,
                                            player_.pos.y + player_.h * 0.5f, activeSignIdx_);
            if (found >= 0) {
                bossSignSeen_ = true;
                activeSignIdx_ = found;
            } else {
                if (bossSignSeen_) bossSignDismissed_ = true;
                activeSignIdx_ = -1;
            }
        }
    } else {
        activeSignIdx_ = map_.FindNearbySign(player_.pos.x + player_.w * 0.5f,
                                             player_.pos.y + player_.h * 0.5f, activeSignIdx_);
    }
}

void Game::UpdateTitleMenu() noexcept {
    ++frameTick_;
    EnsureLivePreview(1, 0, selectedRole_);
    StepLivePreviewTick();
    constexpr int ITEMS = 6;
    if (input_.IsPressed(ACT_UP))   { menuCursor_ = (menuCursor_ + ITEMS - 1) % ITEMS; audio_.PlaySfx(SFX_SELECT); }
    if (input_.IsPressed(ACT_DOWN)) { menuCursor_ = (menuCursor_ + 1) % ITEMS; audio_.PlaySfx(SFX_SELECT); }
    if (input_.confirmPressed) {
        audio_.PlaySfx(SFX_SELECT);
        switch (menuCursor_) {
            case 0: screen_ = SCR_ROLE_SELECT; menuCursor_ = 0; break;
            case 1: guideReturnScreen_ = SCR_TITLE; guidePage_ = 0; screen_ = SCR_ROLE_GUIDE; break;
            case 2: remapReturnScreen_ = SCR_TITLE; screen_ = SCR_KEY_REMAP; menuCursor_ = 0; waitingForKey_ = false; break;
            case 3: ToggleLanguage(); break;
            case 4: CycleDisplayMode(); break;
            case 5: wantQuit_ = true; break;
        }
    }
}

void Game::UpdateRoleSelect() noexcept {
    ++frameTick_;
    if (input_.IsPressed(ACT_LEFT))  { selectedRole_  = (selectedRole_ + NUM_ROLES - 1) % NUM_ROLES; audio_.PlaySfx(SFX_SELECT); }
    if (input_.IsPressed(ACT_RIGHT)) { selectedRole_  = (selectedRole_ + 1) % NUM_ROLES; audio_.PlaySfx(SFX_SELECT); }
    if (input_.IsPressed(ACT_UP))    { selectedLevel_ = (selectedLevel_ + MAX_LEVELS - 1) % MAX_LEVELS; audio_.PlaySfx(SFX_SELECT); }
    if (input_.IsPressed(ACT_DOWN))  { selectedLevel_ = (selectedLevel_ + 1) % MAX_LEVELS; audio_.PlaySfx(SFX_SELECT); }

    if (platform_->ConsumeGuideShortcut()) {
        audio_.PlaySfx(SFX_SELECT);
        guideReturnScreen_ = SCR_ROLE_SELECT;
        guidePage_ = 0;
        screen_ = SCR_ROLE_GUIDE;
        return;
    }
    if (input_.cancelPressed) {
        audio_.PlaySfx(SFX_SELECT);
        screen_ = SCR_TITLE;
        menuCursor_ = 0;
    } else if (input_.confirmPressed) {
        audio_.PlaySfx(SFX_CHECKPOINT);
        uint32_t seed = 1337u + static_cast<uint32_t>(selectedLevel_ * 97 + selectedRole_ * 31);
        if (LoadLevel(selectedLevel_, selectedRole_, seed, true)) {
            screen_ = SCR_PLAYING;
        }
    } else {
        EnsureLivePreview(2, selectedLevel_, selectedRole_);
        StepLivePreviewTick();
    }
}

void Game::UpdateRoleGuide() noexcept {
    ++frameTick_;
    if (input_.IsPressed(ACT_LEFT)) {
        guidePage_ = (guidePage_ + 3) & 3;
        audio_.PlaySfx(SFX_SELECT);
    } else if (input_.IsPressed(ACT_RIGHT) || input_.IsPressed(ACT_SWITCH_ROLE)) {
        guidePage_ = (guidePage_ + 1) & 3;
        audio_.PlaySfx(SFX_SELECT);
    }
    if (input_.cancelPressed || input_.confirmPressed) {
        audio_.PlaySfx(SFX_SELECT);
        screen_ = guideReturnScreen_;
        return;
    }
    if (guideReturnScreen_ != SCR_PAUSED && guidePage_ < 3) {
        EnsureLivePreview(3, 0, guidePage_);
        StepLivePreviewTick();
    }
}

void Game::UpdatePauseMenu() noexcept {
    ++frameTick_;
    constexpr int ITEMS = 8;
    if (input_.cancelPressed || (input_.IsPressed(ACT_PAUSE) && !input_.confirmPressed)) {
        audio_.PlaySfx(SFX_SELECT);
        screen_ = SCR_PLAYING;
        return;
    }
    if (input_.IsPressed(ACT_UP))    { menuCursor_ = (menuCursor_ + ITEMS - 1) % ITEMS; audio_.PlaySfx(SFX_SELECT); }
    if (input_.IsPressed(ACT_DOWN))  { menuCursor_ = (menuCursor_ + 1) % ITEMS; audio_.PlaySfx(SFX_SELECT); }
    if (input_.confirmPressed) {
        audio_.PlaySfx(SFX_SELECT);
        switch (menuCursor_) {
            case 0: screen_ = SCR_PLAYING; break;
            case 1: if (LoadLevel(selectedLevel_, selectedRole_, runSeed_, true)) screen_ = SCR_PLAYING; break;
            case 2: guideReturnScreen_ = SCR_PAUSED; guidePage_ = 0; screen_ = SCR_ROLE_GUIDE; break;
            case 3: remapReturnScreen_ = SCR_PAUSED; screen_ = SCR_KEY_REMAP; menuCursor_ = 0; waitingForKey_ = false; break;
            case 4: ToggleLanguage(); break;
            case 5: CycleDisplayMode(); break;
            case 6: audio_.SetTrack(5); screen_ = SCR_ROLE_SELECT; break;
            case 7: audio_.SetTrack(5); screen_ = SCR_TITLE; menuCursor_ = 0; break;
        }
    }
}

void Game::UpdateKeyRemap() noexcept {
    ++frameTick_;
    constexpr int ITEMS = ACT_COUNT + 2;
    if (waitingForKey_) {
        if (input_.lastKeyDown == 0x1B) {
            waitingForKey_ = false;
            audio_.PlaySfx(SFX_SELECT);
        } else if (input_.lastKeyDown > 0) {
            uint16_t vk = static_cast<uint16_t>(input_.lastKeyDown);
            if (!TryBindKeyForTest(menuCursor_, vk)) {
                audio_.PlaySfx(SFX_HURT);
                return;
            }
            PersistSaveSafe();
            waitingForKey_ = false;
            audio_.PlaySfx(SFX_CHECKPOINT);
        }
        return;
    }
    if (input_.IsPressed(ACT_UP))   { menuCursor_ = (menuCursor_ + ITEMS - 1) % ITEMS; audio_.PlaySfx(SFX_SELECT); }
    if (input_.IsPressed(ACT_DOWN)) { menuCursor_ = (menuCursor_ + 1) % ITEMS; audio_.PlaySfx(SFX_SELECT); }
    if (input_.cancelPressed) { audio_.PlaySfx(SFX_SELECT); screen_ = remapReturnScreen_; menuCursor_ = 0; return; }
    if (input_.confirmPressed) {
        if (menuCursor_ < ACT_COUNT) { waitingForKey_ = true; audio_.PlaySfx(SFX_SELECT); }
        else if (menuCursor_ == ACT_COUNT) { save_.keys.SetDefaults(); PersistSaveSafe(); audio_.PlaySfx(SFX_CHECKPOINT); }
        else { audio_.PlaySfx(SFX_SELECT); screen_ = remapReturnScreen_; menuCursor_ = 0; }
    }
}

void Game::UpdateLevelClear() noexcept {
    ++frameTick_;
    if (input_.IsPressed(ACT_UP))   { menuCursor_ = (menuCursor_ + 2) % 3; audio_.PlaySfx(SFX_SELECT); }
    if (input_.IsPressed(ACT_DOWN)) { menuCursor_ = (menuCursor_ + 1) % 3; audio_.PlaySfx(SFX_SELECT); }
    if (input_.cancelPressed) {
        audio_.PlaySfx(SFX_SELECT);
        audio_.SetTrack(5);
        screen_ = SCR_ROLE_SELECT;
        return;
    }
    if (input_.confirmPressed) {
        audio_.PlaySfx(SFX_SELECT);
        if (menuCursor_ == 0) {
            int nextLv = (selectedLevel_ + 1) % MAX_LEVELS;
            if (LoadLevel(nextLv, selectedRole_, runSeed_ + 17u, true)) screen_ = SCR_PLAYING;
        } else if (menuCursor_ == 1) {
            if (LoadLevel(selectedLevel_, selectedRole_, runSeed_, true)) screen_ = SCR_PLAYING;
        } else {
            audio_.SetTrack(5);
            screen_ = SCR_ROLE_SELECT;
        }
    }
}

void Game::StartEndingPreview() noexcept {
    // Only mutate in-memory save_ & block writes after verifying Level 6 actually loads.
    SaveData savedBackup = save_;
    bool prevBlocked = saveLoadBlocked_;
    if (!LoadLevel(5, 0, 1337u, false)) {
        save_ = savedBackup;
        saveLoadBlocked_ = prevBlocked;
        return;
    }
    // Non-destructive live preview: protects real dino_save.dat from ever being overwritten.
    saveLoadBlocked_ = true;
    save_.unlockedLevel = 5;
    save_.cleared[0][0] = save_.cleared[0][1] = save_.cleared[0][2] = 1;
    save_.cleared[1][0] = save_.cleared[1][1] = 1;
    save_.cleared[2][2] = 1;
    save_.cleared[5][0] = 1;
    save_.bestTicks[5][0] = 48 * 60 + 27;
    save_.collectedGems[0] = (1ull << 14) - 1ull; save_.totalGemsKnown[0] = 14;
    save_.collectedGems[1] = (1ull << 5) - 1ull;  save_.totalGemsKnown[1] = 5;
    selectedLevel_ = 5;
    selectedRole_  = 0;
    levelTimeSec_  = 48.45f;
    boss_.pos.x = 20.5f * 16.0f;
    boss_.pos.y = boss_.floorY - boss_.h;
    boss_.prevPos = boss_.pos;
    boss_.facing = -1;
    player_.pos.x = 9.0f * 16.0f;
    player_.pos.y = boss_.floorY - player_.h;
    player_.prevPos = player_.pos;
    player_.facing = 1;
    audio_.PlaySfx(SFX_WIN);
    EnterEndingCg();
}

void Game::EnterEndingCg() noexcept {
    ending_ = EndingState{};
    boss_.active = true;
    boss_.defeated = true;
    boss_.hurtTimer = 1.15f;
    boss_.vel = {0.0f, 0.0f};
    boss_.prevPos = boss_.pos;
    // Clear invuln blink (e.g. from green-crown stomp kill) and lock interpolation bases for clean Act 1 freeze.
    player_.invulnTimer = 0.0f;
    player_.prevPos = player_.pos;
    camera_.prevPos = camera_.pos;
    shakeTimer_ = 0.45f;
    shakeAmp_ = 3.5f;
    // Clear hostile projectiles and freeze remaining entities cleanly without 60Hz interpolation jitter.
    for (int i = 0; i < entities_.activeCount; ++i) {
        uint16_t id = entities_.denseList[i];
        if (entities_.kind[id] == ENT_BOSS_SHOT || entities_.kind[id] == ENT_PLAYER_SHOT) {
            entities_.Despawn(id);
            --i;
        } else {
            entities_.prevX[id] = entities_.posX[id];
            entities_.prevY[id] = entities_.posY[id];
        }
    }
    EmitBurst(boss_.pos.x + 17.0f, boss_.pos.y + 14.0f, RGB32(255, 226, 92), 18, 1);
    ending_.burstMask = 1;
    screen_ = SCR_ENDING_CG;
    menuCursor_ = 0;
}

void Game::EnterEndingStats() noexcept {
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int cx = vw / 2;
    const int groundY = vh - 34;
    if (!ending_.act2Started) {
        ending_.act2Started = true;
        ending_.flipTriggered = true;
        audio_.SetTrack(5);
        particles_.Clear();
    }
    const float tx[NUM_ROLES] = { static_cast<float>(cx - 44), static_cast<float>(cx - 7), static_cast<float>(cx + 30) };
    for (int r = 0; r < NUM_ROLES; ++r) {
        ending_.dinoX[r] = tx[r];
        ending_.dinoY[r] = static_cast<float>(groundY - 15);
        ending_.dinoVx[r] = 0.0f;
        ending_.dinoVy[r] = 0.0f;
        ending_.dinoArrived[r] = true;
        ending_.dinoOnGround[r] = true;
        ending_.dinoGrav[r] = 1;
        ending_.dinoFace[r] = (r == 2) ? -1 : 1;
        ending_.dinoStunt[r] = 2;
    }
    ending_.settleGuard = 0.18f;
    screen_ = SCR_ENDING_STATS;
    menuCursor_ = 0;
}

void Game::EnterEndingCredits(bool jumpToEnd) noexcept {
    EnterEndingStats();
    ending_.creditsScroll = jumpToEnd ? ending_.creditsMaxScroll : 0.0f;
    ending_.prevCreditsScroll = ending_.creditsScroll;
    ending_.creditsDone = jumpToEnd;
    ending_.settleGuard = 0.25f;
    screen_ = SCR_ENDING_CREDITS;
    menuCursor_ = 0;
}

void Game::StepEndingCelebration(int groundY) noexcept {
    const int vw = renderer_.ViewW();
    const int cx = vw / 2;
    const float targetX[NUM_ROLES] = {
        static_cast<float>(cx - 44),
        static_cast<float>(cx - 7),
        static_cast<float>(cx + 30)
    };
    const float landY = static_cast<float>(groundY - 15);
    const float GRAV = 680.0f;

    // Real 2D velocity + gravity + ground-collision physics for all 3 dinosaurs!
    for (int r = 0; r < NUM_ROLES; ++r) {
        float dx = targetX[r] - ending_.dinoX[r];
        float adx = (dx < 0.0f) ? -dx : dx;
        if (!ending_.dinoArrived[r] && adx <= 1.2f && ending_.dinoOnGround[r] && ending_.dinoGrav[r] > 0) {
            ending_.dinoArrived[r] = true;
            ending_.dinoX[r] = targetX[r];
            ending_.dinoVx[r] = 0.0f;
            ending_.dinoVy[r] = 0.0f;
            ending_.dinoFace[r] = (r == 2) ? -1 : 1;
            ending_.dinoStunt[r] = 2;
        }

        if (!ending_.dinoArrived[r]) {
            float dir = (dx >= 0.0f) ? 1.0f : -1.0f;
            float maxSpd = (r == 1) ? 156.0f : ((r == 2) ? 148.0f : 138.0f);
            float desiredVx = (adx < 34.0f) ? (dir * MaxVal(26.0f, maxSpd * (adx / 34.0f))) : (dir * maxSpd);
            float accel = ending_.dinoOnGround[r] ? 540.0f : 260.0f;
            if (ending_.dinoVx[r] < desiredVx) ending_.dinoVx[r] = MinVal(desiredVx, ending_.dinoVx[r] + accel * FIXED_DT);
            else                               ending_.dinoVx[r] = MaxVal(desiredVx, ending_.dinoVx[r] - accel * FIXED_DT);
            ending_.dinoFace[r] = (dir >= 0.0f) ? 1 : -1;

            // Entrance hops (Classic & Diver leap cleanly; Anti-Grav pulls a brief mid-air flip and lands upright!)
            if (ending_.dinoStunt[r] == 0 && ending_.dinoOnGround[r] && adx < 145.0f && adx > 42.0f) {
                ending_.dinoStunt[r] = 1;
                ending_.dinoOnGround[r] = false;
                ending_.dinoVy[r] = (r == 0) ? -195.0f : ((r == 1) ? -215.0f : -210.0f);
                if (r == 2) ending_.dinoFlipT = 0.0f;
            }
            if (r == 2 && ending_.dinoStunt[2] == 1 && !ending_.dinoOnGround[2]) {
                ending_.dinoFlipT += FIXED_DT;
                if (!ending_.flipTriggered && ending_.dinoFlipT >= 0.14f) {
                    ending_.flipTriggered = true;
                    ending_.dinoGrav[2] = -1;
                    ending_.dinoVy[2] = -36.0f;
                    audio_.PlaySfx(SFX_FLIP);
                    EmitBurst(ending_.dinoX[2] + 7.0f, ending_.dinoY[2] + 7.0f, RGB32(188, 128, 255), 10, 0);
                } else if (ending_.dinoGrav[2] < 0 && ending_.dinoFlipT >= 0.30f) {
                    ending_.dinoGrav[2] = 1;
                    ending_.dinoStunt[2] = 2;
                }
            }
        } else {
            // Once settled (Act 2 end / Stats / Credits): stand serenely on the grass, tails swaying gently — no hops or spins!
            ending_.dinoX[r] = targetX[r];
            ending_.dinoY[r] = landY;
            ending_.dinoVx[r] = 0.0f;
            ending_.dinoVy[r] = 0.0f;
            ending_.dinoOnGround[r] = true;
            ending_.dinoGrav[r] = 1;
            ending_.dinoFace[r] = (r == 2) ? -1 : 1;
        }

        // Integrate physics position & gravity
        ending_.dinoX[r] += ending_.dinoVx[r] * FIXED_DT;
        if (!ending_.dinoOnGround[r]) {
            ending_.dinoVy[r] += static_cast<float>(ending_.dinoGrav[r]) * GRAV * FIXED_DT;
            ending_.dinoY[r]  += ending_.dinoVy[r] * FIXED_DT;
            if (ending_.dinoGrav[r] > 0 && ending_.dinoY[r] >= landY) {
                ending_.dinoY[r] = landY;
                ending_.dinoVy[r] = 0.0f;
                ending_.dinoOnGround[r] = true;
                if (ending_.dinoStunt[r] == 1) {
                    ending_.dinoStunt[r] = 2;
                    // Subtle grass dust puff upon landing
                    particles_.Emit(ending_.dinoX[r] + 4.0f, landY + 14.0f, -18.0f, -24.0f, 0.24f, RGB32(186, 214, 168), 2, 0);
                    particles_.Emit(ending_.dinoX[r] + 10.0f, landY + 14.0f, 18.0f, -24.0f, 0.24f, RGB32(186, 214, 168), 2, 0);
                }
            }
            if (ending_.dinoY[r] < 48.0f) {
                ending_.dinoY[r] = 48.0f;
                ending_.dinoGrav[r] = 1;
            }
        } else {
            ending_.dinoY[r] = landY;
            ending_.dinoVy[r] = 0.0f;
        }

        float spd = (ending_.dinoVx[r] < 0.0f) ? -ending_.dinoVx[r] : ending_.dinoVx[r];
        if (spd > 6.0f) {
            ending_.dinoWalkPhase[r] = static_cast<uint16_t>(ending_.dinoWalkPhase[r] + 6u);
        }
    }

    // Periodic celebratory pixel fireworks in the 3 dino colors + gold!
    const bool allowFw = (screen_ != SCR_ENDING_CG) || (ending_.cgTimer >= 3.80f);
    if (allowFw) {
        ending_.fwTimer -= FIXED_DT;
        if (ending_.fwTimer <= 0.0f) {
            ending_.fwTimer = (screen_ == SCR_ENDING_CG) ? 0.56f : 1.05f;
            static const uint32_t kFwCols[4] = {
                RGB32(82, 226, 128), RGB32(86, 206, 255), RGB32(192, 134, 255), RGB32(255, 224, 96)
            };
            static const int kFwFracX[5] = { 22, 78, 50, 32, 68 };
            static const int kFwY[5]     = { 54, 46, 38, 66, 60 };
            int idx = ending_.fwIndex % 5;
            uint32_t col = kFwCols[ending_.fwIndex & 3];
            ++ending_.fwIndex;
            float fx = static_cast<float>((vw * kFwFracX[idx]) / 100);
            float fy = static_cast<float>(kFwY[idx]);
            EmitBurst(fx, fy, col, 16, 1);
            if (screen_ == SCR_ENDING_CG) audio_.PlaySfx(SFX_GEM);
        }
    }
    particles_.Update(FIXED_DT);
}

void Game::UpdateEndingCg() noexcept {
    ++frameTick_;
    ending_.cgTimer += FIXED_DT;
    if (shakeTimer_ > 0.0f) {
        shakeTimer_ = MaxVal(0.0f, shakeTimer_ - FIXED_DT);
        if (shakeTimer_ <= 0.0f) shakeAmp_ = 0.0f;
    }

    // Allow instant skip after brief 0.30s guard so final attack press doesn't accidentally skip CG.
    if (ending_.cgTimer > 0.30f && (input_.confirmPressed || input_.cancelPressed || ending_.pointerClicked)) {
        audio_.PlaySfx(SFX_SELECT);
        EnterEndingStats();
        return;
    }

    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int groundY = vh - 34;

    if (ending_.cgTimer < 2.25f) {
        // Act 1: Clean Boss defeat flash & multi-burst dissolution in the Boss Arena.
        boss_.prevPos = boss_.pos;
        boss_.tailPhase = static_cast<uint16_t>(boss_.tailPhase + 6u);
        if (boss_.hurtTimer > 0.0f) boss_.hurtTimer = MaxVal(0.0f, boss_.hurtTimer - FIXED_DT);

        if (ending_.cgTimer >= 0.24f && (ending_.burstMask & 2) == 0) {
            ending_.burstMask |= 2;
            EmitBurst(boss_.pos.x + 8.0f, boss_.pos.y + 8.0f, RGB32(255, 166, 72), 14, 1);
            audio_.PlaySfx(SFX_BRICK_BREAK);
        }
        if (ending_.cgTimer >= 0.52f && (ending_.burstMask & 4) == 0) {
            ending_.burstMask |= 4;
            EmitBurst(boss_.pos.x + 26.0f, boss_.pos.y + 18.0f, RGB32(255, 118, 92), 14, 1);
            audio_.PlaySfx(SFX_BRICK_BREAK);
        }
        if (ending_.cgTimer >= 0.82f && (ending_.burstMask & 8) == 0) {
            ending_.burstMask |= 8;
            EmitBurst(boss_.pos.x + 17.0f, boss_.pos.y + 6.0f, RGB32(255, 232, 112), 16, 1);
        }
        if (ending_.cgTimer >= 1.12f && (ending_.burstMask & 16) == 0) {
            ending_.burstMask |= 16;
            boss_.active = false;
            shakeTimer_ = 0.30f;
            shakeAmp_ = 4.0f;
            EmitBurst(boss_.pos.x + 17.0f, boss_.pos.y + 15.0f, RGB32(255, 224, 96), 24, 1);
            EmitBurst(boss_.pos.x + 17.0f, boss_.pos.y + 15.0f, RGB32(217, 119, 87), 16, 1);
            audio_.PlaySfx(SFX_BRICK_BREAK);
        }

        // Cheerful little victory animation for the player dino
        player_.prevPos = player_.pos;
        player_.tailPhase = static_cast<uint16_t>(player_.tailPhase + 8u);
        particles_.Update(FIXED_DT);
    } else {
        // Act 2: Dawn meadow reunion & fireworks!
        if (!ending_.act2Started) {
            ending_.act2Started = true;
            audio_.SetTrack(5);
            particles_.Clear();
            ending_.fwTimer = 0.08f;
            const float landY = static_cast<float>(groundY - 15);
            const float startX[NUM_ROLES] = { -26.0f, -64.0f, static_cast<float>(vw + 24) };
            for (int r = 0; r < NUM_ROLES; ++r) {
                ending_.dinoX[r] = startX[r];
                ending_.dinoY[r] = landY;
                ending_.dinoVx[r] = (r == 2) ? -140.0f : 135.0f;
                ending_.dinoVy[r] = 0.0f;
                ending_.dinoArrived[r] = false;
                ending_.dinoOnGround[r] = true;
                ending_.dinoGrav[r] = 1;
                ending_.dinoFace[r] = (r == 2) ? -1 : 1;
                ending_.dinoStunt[r] = 0;
            }
            ending_.flipTriggered = false;
            ending_.dinoFlipT = 0.0f;
        }
        StepEndingCelebration(groundY);
        if (ending_.cgTimer >= 6.55f) {
            EnterEndingStats();
        }
    }
}

void Game::UpdateEndingStats() noexcept {
    ++frameTick_;
    StepEndingCelebration(renderer_.ViewH() - 34);
    if (ending_.settleGuard > 0.0f) {
        ending_.settleGuard = MaxVal(0.0f, ending_.settleGuard - FIXED_DT);
        return;
    }
    if (input_.confirmPressed || ending_.pointerClicked) {
        audio_.PlaySfx(SFX_SELECT);
        EnterEndingCredits(false);
        return;
    }
    if (input_.cancelPressed) {
        audio_.PlaySfx(SFX_SELECT);
        EnterEndingCredits(true);
        return;
    }
}

void Game::UpdateEndingCredits() noexcept {
    ++frameTick_;
    StepEndingCelebration(renderer_.ViewH() - 34);
    if (ending_.settleGuard > 0.0f) {
        ending_.settleGuard = MaxVal(0.0f, ending_.settleGuard - FIXED_DT);
    }

    ending_.prevCreditsScroll = ending_.creditsScroll;
    if (!ending_.creditsDone) {
        if (input_.cancelPressed) {
            audio_.PlaySfx(SFX_SELECT);
            ending_.creditsScroll = ending_.creditsMaxScroll;
            ending_.prevCreditsScroll = ending_.creditsScroll;
            ending_.creditsDone = true;
            ending_.settleGuard = 0.25f;
            menuCursor_ = 0;
            return;
        }
        bool accel = input_.IsHeld(ACT_DOWN) || input_.IsHeld(ACT_UP) ||
                     input_.IsHeld(ACT_LEFT) || input_.IsHeld(ACT_RIGHT) ||
                     input_.IsHeld(ACT_JUMP) || ending_.pointerHeld;
        float speed = accel ? 92.0f : 24.0f;
        ending_.creditsScroll += speed * FIXED_DT;
        if (ending_.creditsScroll >= ending_.creditsMaxScroll) {
            ending_.creditsScroll = ending_.creditsMaxScroll;
            ending_.prevCreditsScroll = ending_.creditsScroll;
            ending_.creditsDone = true;
            ending_.settleGuard = 0.25f;
            menuCursor_ = 0;
        }
        return;
    }

    // Curtain-call button navigation once credits finish scrolling!
    if (input_.IsPressed(ACT_UP))   { menuCursor_ = (menuCursor_ + 3) % 4; audio_.PlaySfx(SFX_SELECT); }
    if (input_.IsPressed(ACT_DOWN)) { menuCursor_ = (menuCursor_ + 1) % 4; audio_.PlaySfx(SFX_SELECT); }
    if (ending_.settleGuard > 0.0f) return;

    if (input_.cancelPressed) {
        audio_.PlaySfx(SFX_SELECT);
        audio_.SetTrack(5);
        screen_ = SCR_ROLE_SELECT;
        return;
    }
    if (input_.confirmPressed) {
        audio_.PlaySfx(SFX_SELECT);
        if (menuCursor_ == 0) {
            // Complete & Return to Title
            audio_.SetTrack(5);
            screen_ = SCR_TITLE;
            menuCursor_ = 0;
        } else if (menuCursor_ == 1) {
            // Back to Stage 1
            if (LoadLevel(0, selectedRole_, runSeed_ + 17u, true)) screen_ = SCR_PLAYING;
        } else if (menuCursor_ == 2) {
            // Rematch Boss (Stage 6)
            if (LoadLevel(5, selectedRole_, runSeed_, true)) screen_ = SCR_PLAYING;
        } else {
            // Level Select
            audio_.SetTrack(5);
            screen_ = SCR_ROLE_SELECT;
            menuCursor_ = 0;
        }
    }
}

void Game::StepEndingTicksForTest(int ticks, bool holdDown, bool confirm, bool cancel) noexcept {
    for (int i = 0; i < ticks; ++i) {
        uint16_t mask = holdDown ? static_cast<uint16_t>(1u << ACT_DOWN) : 0u;
        input_.UpdateFromHeld(mask);
        input_.confirmPressed = (i == 0 && confirm);
        input_.cancelPressed  = (i == 0 && cancel);
        ending_.pointerHeld    = false;
        ending_.pointerClicked = false;
        if (screen_ == SCR_ENDING_CG)           UpdateEndingCg();
        else if (screen_ == SCR_ENDING_STATS)   UpdateEndingStats();
        else if (screen_ == SCR_ENDING_CREDITS) UpdateEndingCredits();
    }
}

void Game::UpdateFixedTick() noexcept {
    uint16_t held = platform_->SampleActionHeld(save_.keys);
    input_.UpdateFromHeld(held);
    input_.directRolePick     = platform_->ConsumeDirectRolePick();
    input_.debugTogglePressed = platform_->ConsumeDebugToggle();
    input_.muteTogglePressed  = platform_->ConsumeMuteToggle();
    input_.confirmPressed     = platform_->ConsumeConfirm();
    input_.cancelPressed      = platform_->ConsumeCancel();
    input_.lastKeyDown        = platform_->ConsumeLastKeyDown();
    ending_.pointerHeld       = platform_->IsPointerHeld();
    ending_.pointerClicked    = platform_->ConsumePointerClick();

    const bool capturingRemapKey = (screen_ == SCR_KEY_REMAP && waitingForKey_);
    const bool langToggle = platform_->ConsumeLangToggle();
    const bool fullToggle = platform_->ConsumeFullscreenToggle();
    if (!capturingRemapKey) {
        if (input_.debugTogglePressed) debugOverlay_ = !debugOverlay_;
        if (input_.muteTogglePressed) {
            audio_.SetMuted(!audio_.IsMuted());
            save_.muted = audio_.IsMuted() ? 1 : 0;
        }
        if (langToggle)                ToggleLanguage();
        if (fullToggle)                ToggleFullscreen();
    }

    if (sysNoticeTimer_ > 0.0f) sysNoticeTimer_ = MaxVal(0.0f, sysNoticeTimer_ - FIXED_DT);

    if (screen_ != SCR_ROLE_SELECT) (void)platform_->ConsumeGuideShortcut();

    switch (screen_) {
        case SCR_TITLE:       UpdateTitleMenu(); break;
        case SCR_ROLE_SELECT: UpdateRoleSelect(); break;
        case SCR_ROLE_GUIDE:  UpdateRoleGuide(); break;
        case SCR_PLAYING:
            if (input_.IsPressed(ACT_PAUSE)) { audio_.PlaySfx(SFX_SELECT); screen_ = SCR_PAUSED; menuCursor_ = 0; }
            else StepGameplayTick(input_);
            break;
        case SCR_PAUSED:      UpdatePauseMenu(); break;
        case SCR_KEY_REMAP:      UpdateKeyRemap(); break;
        case SCR_LEVEL_CLEAR:    UpdateLevelClear(); break;
        case SCR_ENDING_CG:      UpdateEndingCg(); break;
        case SCR_ENDING_STATS:   UpdateEndingStats(); break;
        case SCR_ENDING_CREDITS: UpdateEndingCredits(); break;
    }
}

void Game::DrawTitleScreen() noexcept {
    const Language lang = CurrentLang();
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int ox = (vw - LOGIC_W) / 2;
    const int oy = (vh - LOGIC_H) / 2;

    // 1. Live Real Level 1 sunlit meadow + 3 real physics-driven dinosaurs (zero wall/enemy clipping or foot slide).
    EnsureLivePreview(1, 0, selectedRole_);
    const float titleCamX = 0.0f;
    const float titleCamY = Clamp(32.0f, 0.0f, MaxVal(0.0f, static_cast<float>(map_.height * TILE_SIZE - vh)));
    RenderLivePreviewWorld(0, vw, titleCamX, titleCamY, nullptr, 0, false);

    uint32_t* fb = renderer_.FramebufferMut();
    const int camXi = FastFloor(titleCamX);
    const int camYi = FastFloor(titleCamY);
    for (int r = 0; r < NUM_ROLES; ++r) {
        const PlayerState& d = previewDinos_[r];
        int dx = FastFloor(d.pos.x) - camXi;
        int dy = FastFloor(d.pos.y) - camYi;
        if (d.onGround && !d.inWater) {
            int shY = dy + static_cast<int>(d.h);
            if (shY >= 0 && shY < vh) {
                int x0 = MaxVal(0, dx + 2), x1 = MinVal(vw, dx + 10);
                uint32_t* drow = fb + shY * vw;
                for (int x = x0; x < x1; ++x) drow[x] = BlendHalf(drow[x], RGB32(16, 15, 14));
            }
        }
        DrawLittleDinosaur(fb, dx, dy, d.facing, d.gravDir, kRoles[r].styleId,
                           d.walkPhase, d.tailPhase, d.vel.x, d.vel.y,
                           d.onGround, d.inWater, d.tailExcite, frameTick_,
                           (kRoles[r].abil & kFlipGrav) != 0, d.onFlipPad, vw, vh);
    }

    // 2. Stepped Claude-Dark obsidian fade on left rail (anchored left so ultrawide keeps all 3 dinos unobstructed).
    const int railW = 196;
    auto blendCols = [&](int x0, int x1, int alpha256) noexcept {
        int rx0 = MaxVal(0, x0), rx1 = MinVal(vw, x1);
        int span = rx1 - rx0;
        if (span <= 0) return;
        for (int y = 0; y < vh; ++y) {
            BlendSpanConst256(fb + y * vw + rx0, span, UiCol::BG0, static_cast<uint32_t>(alpha256), true);
        }
    };
    blendCols(0, railW, 244);
    blendCols(railW, railW + 18, 200);
    blendCols(railW + 18, railW + 38, 138);
    blendCols(railW + 38, railW + 62, 68);
    renderer_.DrawRect(railW, 0, 1, vh, UiCol::LINE);

    // 3. Minimalist editorial left menu.
    renderer_.DrawRect(18, oy + 18, 4, 4, UiCol::ACCENT);
    ui_.PushText(26, oy + 16, "DINO ADVENTURE", UiCol::LOW, 0, false);

    ui_.PushText(18, oy + 32, Tr(lang, T_GAME_TITLE), UiCol::INK, 3, false, UI_ALIGN_LEFT, 178, UI_STYLE_SERIF);
    ui_.PushText(18, oy + 58, Tr(lang, T_GAME_SUBTITLE), UiCol::MID, 0, false, UI_ALIGN_LEFT, 174);

    char dispItem[96];
    std::snprintf(dispItem, sizeof(dispItem), "%s",
                  Tr(lang, kDisplayModeIds[Clamp(static_cast<int>(save_.displayMode), 0, DISP_MODE_COUNT - 1)]));
    const char* items[6] = {
        Tr(lang, T_MENU_PLAY),
        Tr(lang, T_MENU_GUIDE),
        Tr(lang, T_MENU_KEYS),
        (lang == LANG_ZH) ? "语言：简体中文 (F2)" : "Language: English (F2)",
        dispItem,
        Tr(lang, T_MENU_EXIT)
    };

    for (int i = 0; i < 6; ++i) {
        bool sel = (i == menuCursor_);
        int y = oy + 86 + i * 23;
        if (i == 0) {
            uint32_t bg = sel ? UiCol::ACCENT : UiCol::BG2;
            uint32_t tc = sel ? UiCol::ACCENT_TXT : UiCol::INK;
            uint32_t bd = sel ? 0u : UiCol::LINE_HI;
            ui_.PushBox(18, y - 2, 162, 18, bg, bd, false, UI_STYLE_ROUND);
            ui_.PushText(28, y + 1, items[0], tc, 1, false, UI_ALIGN_LEFT, 142);
        } else {
            if (sel) {
                ui_.PushBox(18, y - 2, 162, 18, UiCol::BG2, 0u, false, UI_STYLE_ROUND);
                ui_.PushBox(18, y + 1, 2, 12, UiCol::ACCENT, 0u, false, UI_STYLE_FLAT);
            }
            uint32_t tc = sel ? UiCol::INK : ((i == 5) ? UiCol::LOW : UiCol::MID);
            ui_.PushText(28, y + 1, items[i], tc, 0, false, UI_ALIGN_LEFT, 148);
        }
    }

    ui_.PushText(18, oy + 244,
                 (lang == LANG_ZH) ? "WASD 移动 · Space 跳 · E 反转 · F 火球" : "WASD Move · Space Jump · E Flip · F Fire",
                 UiCol::LOW, 0, false, UI_ALIGN_LEFT, 174);
    (void)ox;
}

void Game::DrawRoleSelectScreen() noexcept {
    const Language lang = CurrentLang();
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int ox = (vw - LOGIC_W) / 2;
    const int oy = (vh - LOGIC_H) / 2;

    // 1. Load & render the REAL currently selected stage on the right live viewport (live entities + grounded Boss).
    EnsureLivePreview(2, selectedLevel_, selectedRole_);
    static constexpr float kStageCamX[MAX_LEVELS] = { 128.0f, 272.0f, 368.0f, 336.0f, 112.0f, 0.0f };
    float pCamX = (selectedLevel_ == 5)
        ? MinVal(0.0f, static_cast<float>(map_.width * TILE_SIZE - vw))
        : kStageCamX[Clamp(selectedLevel_, 0, MAX_LEVELS - 1)];
    float pCamY = (selectedLevel_ == 5) ? 0.0f : 32.0f;
    RenderLivePreviewWorld(ox + 168, vw, pCamX, pCamY, nullptr, selectedRole_, true);

    // 2. Left Claude-Dark Minimal Sidebar (width 168px from ox).
    const int sideR = ox + 168;
    renderer_.DrawRect(0, 0, sideR, vh, UiCol::BG0);
    renderer_.DrawRect(sideR, 0, 1, vh, UiCol::LINE);

    ui_.PushText(ox + 14, oy + 12, (lang == LANG_ZH) ? "选择关卡" : "STAGES", UiCol::INK, 1, false);
    ui_.PushText(ox + 156, oy + 14, (lang == LANG_ZH) ? "H 指南" : "H Guide", UiCol::LOW, 0, false, UI_ALIGN_RIGHT);
    renderer_.DrawRect(ox + 12, oy + 30, 144, 1, UiCol::LINE);

    for (int lv = 0; lv < MAX_LEVELS; ++lv) {
        int ly = oy + 38 + lv * 29;
        bool sel = (lv == selectedLevel_);
        if (sel) {
            renderer_.DrawRect(ox + 10, ly - 2, 148, 24, UiCol::BG2);
            renderer_.DrawRect(ox + 10, ly + 2, 2, 16, (lv == 5) ? UiCol::DANGER : UiCol::ACCENT);
        }
        char numLbl[64];
        std::snprintf(numLbl, sizeof(numLbl), "%02d %s", lv + 1, Tr(lang, kLevelNameIds[lv]));
        uint32_t col = sel ? UiCol::INK : ((lv == 5) ? UiCol::DANGER : UiCol::MID);
        ui_.PushText(ox + 18, ly + 1, numLbl, col, 0, false, UI_ALIGN_LEFT, 102);

        const int totalG = (save_.totalGemsKnown[lv] > 0) ? static_cast<int>(save_.totalGemsKnown[lv]) : static_cast<int>(kDefaultLevelGems[lv]);
        if (totalG > 0) {
            const int gotG = save_.CountCollected(lv);
            const bool allG = save_.IsAllGemsCollected(lv, totalG);
            char gBuf[20];
            std::snprintf(gBuf, sizeof(gBuf), "%d/%d", gotG, totalG);
            uint32_t gCol = allG ? UiCol::OK : ((gotG > 0) ? UiCol::INK : UiCol::LOW);
            ui_.PushText(ox + 154, ly + 1, gBuf, gCol, 0, false, UI_ALIGN_RIGHT);
        } else {
            ui_.PushText(ox + 154, ly + 1, "BOSS", UiCol::DANGER, 0, false, UI_ALIGN_RIGHT);
        }

        // Subtle 3-dino clear indicator dots right below each stage title.
        for (int r = 0; r < 3; ++r) {
            uint32_t dc = save_.cleared[lv][r] ? UiCol::ROLE[r] : UiCol::LINE;
            renderer_.DrawRect(ox + 18 + r * 8, ly + 15, 5, 2, dc);
        }
        if (save_.secretCleared[lv]) {
            renderer_.DrawRect(ox + 46, ly + 14, 3, 3, UiCol::SECRET);
        }
    }

    renderer_.DrawRect(ox + 12, oy + 220, 144, 1, UiCol::LINE);
    ui_.PushText(ox + 14, oy + 228,
                 (lang == LANG_ZH) ? "上下选关 · 左右选恐龙" : "Up/Dn Stage · L/R Dino",
                 UiCol::LOW, 0, false, UI_ALIGN_LEFT, 144);
    ui_.PushText(ox + 14, oy + 242,
                 (lang == LANG_ZH) ? "回车出发 · Esc 返回" : "Enter Play · Esc Back",
                 UiCol::LOW, 0, false, UI_ALIGN_LEFT, 144);

    // 3. Right Live Viewport: Floating Minimal Dark Glass Stage Info Badge (Top) & Hero Bar (Bottom).
    const int rx = sideR + 12;
    const int rw = MaxVal(260, vw - rx - 12);
    ui_.PushBox(rx, oy + 10, 184, 36, UiCol::BG0, UiCol::LINE, false, UI_STYLE_GLASS);
    ui_.PushText(rx + 10, oy + 14, Tr(lang, kLevelNameIds[selectedLevel_]), UiCol::INK, 1, false, UI_ALIGN_LEFT, 166);
    char metaBuf[64];
    uint32_t bt = save_.bestTicks[selectedLevel_][selectedRole_];
    if (bt > 0) {
        std::snprintf(metaBuf, sizeof(metaBuf), (lang == LANG_ZH) ? "最快 %.1fs" : "Best %.1fs",
                      static_cast<float>(bt) / 60.0f);
    } else {
        std::snprintf(metaBuf, sizeof(metaBuf), (lang == LANG_ZH) ? "最快 —" : "Best —");
    }
    ui_.PushText(rx + 10, oy + 31, metaBuf, UiCol::MID, 0, false);

    // Bottom floating hero picker (drawn in fb_ BEFORE dinosaurs so UiOverlay never occludes sprites) + terracotta CTA.
    const int botY = oy + 220;
    renderer_.DrawRect(rx, botY, rw, 38, UiCol::BG0);
    renderer_.DrawRectOutline(rx, botY, rw, 38, UiCol::LINE);
    uint32_t* fb = renderer_.FramebufferMut();
    for (int r = 0; r < NUM_ROLES; ++r) {
        int px = rx + 8 + r * 66;
        bool sel = (r == selectedRole_);
        if (sel) {
            renderer_.DrawRect(px, botY + 5, 62, 28, UiCol::BG2);
            renderer_.DrawRect(px, botY + 5, 62, 2, UiCol::ROLE[r]);
        }
        DrawLittleDinosaur(fb, px + 4, botY + 12, 1, 1, kRoles[r].styleId,
                           static_cast<uint16_t>(sel ? frameTick_ * 6u : 0u),
                           static_cast<uint16_t>(frameTick_ * (sel ? 5u : 2u) + r * 14u),
                           sel ? 120.0f : 0.0f, 0.0f, true, false, sel ? 8 : 0, frameTick_, false, false, vw, vh);
        ui_.PushText(px + 22, botY + 14, Tr(lang, kRoleNameIds[r]),
                     sel ? UiCol::INK : UiCol::LOW, 0, false, UI_ALIGN_LEFT, 40);
    }
    const int ctaW = 74;
    const int ctaX = rx + rw - ctaW - 6;
    ui_.PushBox(ctaX, botY + 9, ctaW, 20, UiCol::ACCENT, 0u, false, UI_STYLE_ROUND);
    ui_.PushText(ctaX + ctaW / 2, botY + 13, (lang == LANG_ZH) ? "开始冒险" : "Play",
                 UiCol::ACCENT_TXT, 0, false, UI_ALIGN_CENTER);
}

void Game::DrawRoleGuideScreen() noexcept {
    const Language lang = CurrentLang();
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int ox = (vw - LOGIC_W) / 2;
    const int oy = (vh - LOGIC_H) / 2;

    if (guidePage_ < 3) {
        const int r = Clamp(guidePage_, 0, 2);
        // Preserve ongoing level when opened from Pause; otherwise run real StepPlayer physics in hero biome sandbox!
        if (guideReturnScreen_ != SCR_PAUSED) {
            EnsureLivePreview(3, 0, r);
            RenderLivePreviewWorld(ox, ox + 214, -static_cast<float>(ox), 0.0f, &guideDino_, r, false);
            if (ox > 0) {
                renderer_.DrawRect(0, 0, ox, vh, UiCol::BG0);
                renderer_.DrawRect(ox, 0, 1, vh, UiCol::LINE);
            }
        } else {
            renderer_.Clear(UiCol::BG0);
            uint32_t* fb = renderer_.FramebufferMut();
            renderer_.DrawRect(ox + 48, oy + 134, 118, 1, UiCol::LINE_HI);
            DrawLittleDinosaur(fb, ox + 101, oy + 120, 1, 1, kRoles[r].styleId,
                               static_cast<uint16_t>(frameTick_ * 6u),
                               static_cast<uint16_t>(frameTick_ * 5u),
                               90.0f, 0.0f, true, false, 8, frameTick_, r == 2, false, vw, vh);
        }

        // Right 56% Claude-Dark Editorial Spec Panel.
        const int px = ox + 214;
        renderer_.DrawRect(px, 0, vw - px, vh, UiCol::BG0);
        renderer_.DrawRect(px, 0, 1, vh, UiCol::LINE);

        const char* tabZh[4] = {"经典", "潜水", "反重", "玩法"};
        const char* tabEn[4] = {"Classic", "Diver", "AntiGrav", "Rules"};
        for (int t = 0; t < 4; ++t) {
            int tx = px + 18 + t * 56;
            bool on = (t == guidePage_);
            ui_.PushText(tx, oy + 18, (lang == LANG_ZH) ? tabZh[t] : tabEn[t],
                         on ? UiCol::INK : UiCol::LOW, 0, false);
            if (on) renderer_.DrawRect(tx, oy + 32, 34, 2, UiCol::ACCENT);
        }
        renderer_.DrawRect(px + 18, oy + 34, 232, 1, UiCol::LINE);

        renderer_.DrawRect(px + 18, oy + 50, 5, 5, UiCol::ROLE[r]);
        ui_.PushText(px + 28, oy + 48, Tr(lang, kRoleTagIds[r]), UiCol::ROLE[r], 0, false);
        ui_.PushText(px + 18, oy + 62, Tr(lang, kRoleNameIds[r]), UiCol::INK, 2, false, UI_ALIGN_LEFT, 230, UI_STYLE_SERIF);

        const TextId d1[3] = {T_GUIDE_R0_DESC1, T_GUIDE_R1_DESC1, T_GUIDE_R2_DESC1};
        const TextId d2[3] = {T_GUIDE_R0_DESC2, T_GUIDE_R1_DESC2, T_GUIDE_R2_DESC2};
        const TextId d3[3] = {T_GUIDE_R0_DESC3, T_GUIDE_R1_DESC3, T_GUIDE_R2_DESC3};
        ui_.PushText(px + 18, oy + 90,  Tr(lang, d1[r]), UiCol::MID, 0, false, UI_ALIGN_LEFT, 230);
        ui_.PushText(px + 18, oy + 108, Tr(lang, d2[r]), UiCol::MID, 0, false, UI_ALIGN_LEFT, 230);

        // 3 minimalist 2px metric bars (Jump / Speed / Swim).
        static constexpr int kStats[3][3] = { {5, 5, 0}, {3, 3, 5}, {3, 4, 0} };
        const char* sZh[3] = {"跳跃", "速度", "水性"};
        const char* sEn[3] = {"Jump", "Speed", "Swim"};
        for (int s = 0; s < 3; ++s) {
            int sy = oy + 138 + s * 18;
            ui_.PushText(px + 18, sy - 2, (lang == LANG_ZH) ? sZh[s] : sEn[s], UiCol::LOW, 0, false);
            for (int b = 0; b < 5; ++b) {
                uint32_t bc = (b < kStats[r][s]) ? UiCol::ROLE[r] : UiCol::BG2;
                renderer_.DrawRect(px + 64 + b * 36, sy + 2, 30, 3, bc);
            }
        }

        renderer_.DrawRect(px + 18, oy + 198, 232, 1, UiCol::LINE);
        ui_.PushText(px + 18, oy + 208, Tr(lang, d3[r]), UiCol::MID, 0, false, UI_ALIGN_LEFT, 230);
        ui_.PushText(px + 18, oy + 244, Tr(lang, T_GUIDE_FOOTER), UiCol::LOW, 0, false, UI_ALIGN_LEFT, 236);
    } else {
        renderer_.Clear(UiCol::BG0);
        const char* tabZh[4] = {"经典", "潜水", "反重", "玩法"};
        const char* tabEn[4] = {"Classic", "Diver", "AntiGrav", "Rules"};
        for (int t = 0; t < 4; ++t) {
            int tx = ox + 20 + t * 56;
            bool on = (t == guidePage_);
            ui_.PushText(tx, oy + 14, (lang == LANG_ZH) ? tabZh[t] : tabEn[t],
                         on ? UiCol::INK : UiCol::LOW, 0, false);
            if (on) renderer_.DrawRect(tx, oy + 28, 34, 2, UiCol::ACCENT);
        }
        ui_.PushText(ox + 460, oy + 14, Tr(lang, T_GUIDE_HEADER_P2), UiCol::MID, 0, false, UI_ALIGN_RIGHT);
        renderer_.DrawRect(ox + 20, oy + 32, 440, 1, UiCol::LINE);

        const TextId titles[4] = {T_GUIDE_MECH_TITLE1, T_GUIDE_MECH_TITLE2, T_GUIDE_MECH_TITLE3, T_GUIDE_MECH_TITLE4};
        const TextId bodies[4] = {T_GUIDE_MECH_BODY1,  T_GUIDE_MECH_BODY2,  T_GUIDE_MECH_BODY3,  T_GUIDE_MECH_BODY4};
        const uint32_t accents[4] = {UiCol::ROLE[0], UiCol::ROLE[1], UiCol::ACCENT, UiCol::DANGER};
        for (int i = 0; i < 4; ++i) {
            int y = oy + 42 + i * 50;
            ui_.PushBox(ox + 20, y, 440, 44, UiCol::BG1, UiCol::LINE, false, UI_STYLE_ROUND);
            ui_.PushBox(ox + 20, y + 6, 2, 32, accents[i], 0u, false, UI_STYLE_FLAT);
            ui_.PushText(ox + 30, y + 5,  Tr(lang, titles[i]), accents[i], 0, false, UI_ALIGN_LEFT, 420);
            ui_.PushText(ox + 30, y + 19, Tr(lang, bodies[i]), UiCol::MID, 0, false, UI_ALIGN_LEFT, 420);
        }
        ui_.PushText(ox + LOGIC_W / 2, oy + 250, Tr(lang, T_GUIDE_FOOTER), UiCol::LOW, 0, false, UI_ALIGN_CENTER);
    }
}

void Game::DrawPauseOverlay() noexcept {
    const Language lang = CurrentLang();
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int ox = (vw - LOGIC_W) / 2;
    const int oy = (vh - LOGIC_H) / 2;

    // Dim the paused live battlefield cleanly (HUD is already suppressed when isPaused == true).
    uint32_t* fb = renderer_.FramebufferMut();
    BlendSpanHalf(fb, vw * vh, UiCol::BG0);

    // Minimalist Claude-Dark Left Drawer (width 176px from ox; right 63% keeps paused battlefield visible).
    const int drwR = ox + 176;
    renderer_.DrawRect(0, 0, drwR, vh, UiCol::BG0);
    renderer_.DrawRect(drwR, 0, 1, vh, UiCol::LINE);

    ui_.PushText(ox + 18, oy + 18, Tr(lang, T_PAUSE_TITLE), UiCol::INK, 2, false, UI_ALIGN_LEFT, 148, UI_STYLE_SERIF);
    ui_.PushText(ox + 18, oy + 40, Tr(lang, kLevelNameIds[Clamp(selectedLevel_, 0, MAX_LEVELS - 1)]),
                 UiCol::LOW, 0, false, UI_ALIGN_LEFT, 148);
    renderer_.DrawRect(ox + 18, oy + 54, 140, 1, UiCol::LINE);

    const TextId items[8] = {
        T_PAUSE_RESUME, T_PAUSE_RESTART, T_PAUSE_GUIDE, T_PAUSE_KEYS,
        T_PAUSE_LANG, T_PAUSE_DISPLAY, T_PAUSE_LEVEL_SEL, T_PAUSE_TITLE_SCR
    };
    // 3 proximity groups: [0,1] play, [2,3,4,5] help/settings, [6,7] exit navigation.
    int curY = oy + 64;
    for (int i = 0; i < 8; ++i) {
        if (i == 2 || i == 6) curY += 8;
        bool sel = (i == menuCursor_);
        if (sel) {
            renderer_.DrawRect(ox + 14, curY - 2, 148, 18, UiCol::BG2);
            renderer_.DrawRect(ox + 14, curY + 1, 2, 12, UiCol::ACCENT);
        }
        uint32_t col = sel ? UiCol::INK : ((i == 7) ? UiCol::LOW : UiCol::MID);
        ui_.PushText(ox + (sel ? 24 : 22), curY + 1, Tr(lang, items[i]), col, 0, false, UI_ALIGN_LEFT, 134);
        curY += 20;
    }

    ui_.PushText(ox + 18, oy + 248, (lang == LANG_ZH) ? "Esc 恢复游玩" : "Esc to Resume", UiCol::LOW, 0, false);
}

void Game::DrawKeyRemapScreen() noexcept {
    const Language lang = CurrentLang();
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int ox = (vw - LOGIC_W) / 2;
    const int oy = (vh - LOGIC_H) / 2;
    renderer_.Clear(UiCol::BG0);

    ui_.PushText(ox + 40, oy + 12, Tr(lang, T_REMAP_TITLE), UiCol::INK, 1, false, UI_ALIGN_LEFT, 400, UI_STYLE_SERIF);
    renderer_.DrawRect(ox + 40, oy + 28, 400, 1, UiCol::LINE);

    for (int i = 0; i < ACT_COUNT; ++i) {
        int y = oy + 34 + i * 18;
        bool sel = (i == menuCursor_);
        if (sel) {
            renderer_.DrawRect(ox + 40, y - 2, 400, 16, UiCol::BG2);
            renderer_.DrawRect(ox + 40, y,     2,   12, UiCol::ACCENT);
        }
        uint32_t col = sel ? UiCol::INK : UiCol::MID;
        ui_.PushText(ox + 50, y, Tr(lang, kActionNameIds[i]), col, 0, false, UI_ALIGN_LEFT, 200);
        if (sel && waitingForKey_) {
            ui_.PushText(ox + 432, y, Tr(lang, T_REMAP_PRESS_KEY), UiCol::OK, 0, false, UI_ALIGN_RIGHT);
        } else {
            char kb[48];
            std::snprintf(kb, sizeof(kb), "%s / %s",
                          PlatformFS::VkToShortName(save_.keys.primary[i]),
                          PlatformFS::VkToShortName(save_.keys.secondary[i]));
            ui_.PushText(ox + 432, y, kb, sel ? UiCol::ACCENT : UiCol::LOW, 0, false, UI_ALIGN_RIGHT);
        }
    }
    renderer_.DrawRect(ox + 40, oy + 218, 400, 1, UiCol::LINE);
    int yReset = oy + 225;
    bool selR = (menuCursor_ == ACT_COUNT);
    bool selB = (menuCursor_ == ACT_COUNT + 1);
    if (selR) { renderer_.DrawRect(ox + 140, yReset - 2, 200, 16, UiCol::BG2); renderer_.DrawRect(ox + 140, yReset, 2, 12, UiCol::ACCENT); }
    if (selB) { renderer_.DrawRect(ox + 140, yReset + 18, 200, 16, UiCol::BG2); renderer_.DrawRect(ox + 140, yReset + 20, 2, 12, UiCol::ACCENT); }
    ui_.PushText(ox + LOGIC_W / 2, yReset,      Tr(lang, T_REMAP_RESET), selR ? UiCol::INK : UiCol::MID, 0, false, UI_ALIGN_CENTER);
    ui_.PushText(ox + LOGIC_W / 2, yReset + 20, Tr(lang, T_REMAP_BACK),  selB ? UiCol::INK : UiCol::MID, 0, false, UI_ALIGN_CENTER);
}

void Game::DrawLevelClearScreen() noexcept {
    // Standalone full-page dark obsidian ceremonial page (preserves exact original centered vertical rhythm).
    const Language lang = CurrentLang();
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int ox = (vw - LOGIC_W) / 2;
    const int oy = (vh - LOGIC_H) / 2;
    uint32_t* fb = renderer_.FramebufferMut();
    for (int y = 0; y < vh; ++y) {
        uint32_t c = LerpColor(RGB32(25, 24, 22), UiCol::BG0, (y * 256) / MaxVal(1, vh));
        uint32_t* row = fb + y * vw;
        for (int x = 0; x < vw; ++x) row[x] = c;
    }

    TextId hdrId = map_.isBossArena ? T_CLEAR_BOSS_TITLE : (clearedViaSecret_ ? T_CLEAR_SECRET_TITLE : T_CLEAR_TITLE);
    uint32_t hdrCol = clearedViaSecret_ ? UiCol::SECRET : (map_.isBossArena ? UiCol::ACCENT : UiCol::INK);
    ui_.PushText(ox + LOGIC_W / 2, oy + 14, Tr(lang, hdrId), hdrCol, 3, false, UI_ALIGN_CENTER, 0, UI_STYLE_SERIF);

    // Subtle role halo + hairline baseline + celebratory running dinosaur in exact center axis.
    const int rIdx = Clamp(selectedRole_, 0, 2);
    const uint32_t haloCol = LerpColor(UiCol::BG0, UiCol::ROLE[rIdx], 38);
    renderer_.DrawRect(ox + LOGIC_W / 2 - 26, oy + 52, 52, 22, haloCol);
    renderer_.DrawRect(ox + LOGIC_W / 2 - 64, oy + 72, 128, 1, UiCol::LINE);
    const int hop = (FastSin64(frameTick_ * 3u) > 64) ? 2 : 0;
    DrawLittleDinosaur(fb, ox + LOGIC_W / 2 - 6, oy + 56 - hop, 1, 1, kRoles[rIdx].styleId,
                       static_cast<uint16_t>(frameTick_ * 8u), static_cast<uint16_t>(frameTick_ * 9u),
                       150.0f, 0.0f, true, false, 16, frameTick_, rIdx == 2, false, vw, vh);

    char buf[128];
    std::snprintf(buf, sizeof(buf), "%s  ·  %s",
                  Tr(lang, kLevelNameIds[Clamp(selectedLevel_, 0, MAX_LEVELS - 1)]),
                  Tr(lang, kRoleNameIds[rIdx]));
    ui_.PushText(ox + LOGIC_W / 2, oy + 80, buf, UiCol::ROLE[rIdx], 0, false, UI_ALIGN_CENTER);

    if (map_.isBossArena) {
        if (lang == LANG_ZH) std::snprintf(buf, sizeof(buf), "通关用时：%.2f 秒", levelTimeSec_);
        else                 std::snprintf(buf, sizeof(buf), "CLEAR TIME: %.2fS", levelTimeSec_);
    } else {
        const int histG = save_.CountCollected(selectedLevel_);
        const int totG  = (map_.totalGems > 0) ? map_.totalGems : static_cast<int>(kDefaultLevelGems[selectedLevel_]);
        const bool allG = save_.IsAllGemsCollected(selectedLevel_, totG);
        if (lang == LANG_ZH) {
            std::snprintf(buf, sizeof(buf), "用时：%.2f秒   本局宝石：%d/%d   历史：%d/%d%s",
                          levelTimeSec_, gemsInRun_, totG, histG, totG, allG ? " [全收集]" : "");
        } else {
            std::snprintf(buf, sizeof(buf), "TIME: %.2fS   RUN: %d/%d   HIST: %d/%d%s",
                          levelTimeSec_, gemsInRun_, totG, histG, totG, allG ? " [ALL!]" : "");
        }
    }
    ui_.PushText(ox + LOGIC_W / 2, oy + 96, buf, UiCol::MID, 0, false, UI_ALIGN_CENTER);

    // Centered 3-Hero Best Record Table (original centered box proportions, dark obsidian hairline finish).
    ui_.PushBox(ox + 96, oy + 114, 288, 60, UiCol::BG1, UiCol::LINE, false, UI_STYLE_ROUND);
    for (int r = 0; r < 3; ++r) {
        int ry = oy + 122 + r * 17;
        ui_.PushBox(ox + 108, ry + 4, 4, 4, UiCol::ROLE[r], 0u, false, UI_STYLE_FLAT);
        ui_.PushText(ox + 118, ry, Tr(lang, kRoleNameIds[r]), (r == rIdx) ? UiCol::INK : UiCol::MID, 0, false);
        uint32_t bt = save_.bestTicks[selectedLevel_][r];
        if (lang == LANG_ZH) {
            if (bt > 0) std::snprintf(buf, sizeof(buf), "最佳 %.2f 秒", static_cast<float>(bt) / 60.0f);
            else        std::snprintf(buf, sizeof(buf), "最佳 —");
        } else {
            if (bt > 0) std::snprintf(buf, sizeof(buf), "BEST %.2f S", static_cast<float>(bt) / 60.0f);
            else        std::snprintf(buf, sizeof(buf), "BEST —");
        }
        ui_.PushText(ox + 372, ry, buf, (r == rIdx) ? UiCol::ACCENT : UiCol::LOW, 0, false, UI_ALIGN_RIGHT);
    }

    // Centered Original Vertical Action Stack.
    const TextId opts[3] = {T_CLEAR_NEXT, T_CLEAR_REPLAY, T_CLEAR_SELECT};
    for (int i = 0; i < 3; ++i) {
        bool sel = (i == menuCursor_);
        int y = oy + 188 + i * 22;
        if (i == 0 && sel) {
            ui_.PushBox(ox + 150, y - 2, 180, 18, UiCol::ACCENT, 0u, false, UI_STYLE_ROUND);
            ui_.PushText(ox + LOGIC_W / 2, y + 1, Tr(lang, opts[i]), UiCol::ACCENT_TXT, 0, false, UI_ALIGN_CENTER);
        } else {
            if (sel) {
                ui_.PushBox(ox + 150, y - 2, 180, 18, UiCol::BG2, UiCol::LINE_HI, false, UI_STYLE_ROUND);
                ui_.PushBox(ox + 150, y + 1, 2, 12, UiCol::ACCENT, 0u, false, UI_STYLE_FLAT);
            } else if (i == 0) {
                ui_.PushBox(ox + 150, y - 2, 180, 18, UiCol::BG1, UiCol::ACCENT, false, UI_STYLE_ROUND);
            }
            ui_.PushText(ox + LOGIC_W / 2, y + 1, Tr(lang, opts[i]), sel ? UiCol::INK : UiCol::MID, 0, false, UI_ALIGN_CENTER);
        }
    }
}

void Game::DrawEndingCelebrationLayer(float dawnProgress, int groundY) noexcept {
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    renderer_.DrawEndingMeadowBackdrop(dawnProgress, frameTick_, groundY);
    renderer_.DrawParticlesOnly(particles_, 0, 0);

    uint32_t* fb = renderer_.FramebufferMut();
    for (int r = 0; r < NUM_ROLES; ++r) {
        int dx = FastFloor(ending_.dinoX[r]);
        int dy = FastFloor(ending_.dinoY[r]);
        if (ending_.dinoGrav[r] > 0 && dy + 15 <= groundY + 1) {
            int shY = groundY;
            if (shY >= 0 && shY < vh) {
                int x0 = MaxVal(0, dx + 2), x1 = MinVal(vw, dx + 10);
                uint32_t* drow = fb + shY * vw;
                for (int x = x0; x < x1; ++x) drow[x] = BlendHalf(drow[x], RGB32(16, 15, 14));
            }
        }
        uint16_t tailPh = static_cast<uint16_t>(frameTick_ * 6u + static_cast<uint32_t>(r * 11));
        DrawLittleDinosaur(fb, dx, dy, ending_.dinoFace[r], ending_.dinoGrav[r], kRoles[r].styleId,
                           ending_.dinoWalkPhase[r], tailPh,
                           ending_.dinoVx[r], ending_.dinoVy[r],
                           ending_.dinoOnGround[r], false, 12, frameTick_,
                           (kRoles[r].abil & kFlipGrav) != 0, false, vw, vh);
    }
}

void Game::DrawEndingCgScreen(float alpha) noexcept {
    const Language lang = CurrentLang();
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int ox = (vw - LOGIC_W) / 2;
    const int oy = (vh - LOGIC_H) / 2;

    if (ending_.cgTimer < 2.25f) {
        // Act 1: Live Boss Arena + Boss defeat flash & particle burst dissolution.
        HudInfo hud;
        hud.levelIdx = 5;
        hud.roleIdx  = selectedRole_;
        hud.hideHud  = true;
        hud.lang     = lang;
        Vec2 camPos = camera_.Interpolated(alpha);
        if (shakeTimer_ > 0.0f && shakeAmp_ > 0.0f) {
            camPos.x += static_cast<float>(FastCos64(frameTick_ * 17u)) * (shakeAmp_ / 127.0f);
            camPos.y += static_cast<float>(FastSin64(frameTick_ * 23u)) * (shakeAmp_ / 127.0f);
        }
        renderer_.DrawWorld(map_, player_, kRoles[selectedRole_], entities_, grid_, particles_,
                            nullptr, camPos, alpha, frameTick_, hud, stats_, nullptr);
        if (boss_.active) {
            renderer_.DrawBossDefeated(boss_, FastFloor(camPos.x), FastFloor(camPos.y), alpha, frameTick_);
        }
        // Smooth Claude-Dark obsidian transition veil at end of Act 1
        if (ending_.cgTimer > 1.80f) {
            float f = Clamp((ending_.cgTimer - 1.80f) / 0.45f, 0.0f, 1.0f);
            renderer_.DrawDarkVeil(static_cast<uint8_t>(FastFloor(f * 255.0f)));
        }
    } else {
        // Act 2: Dawn meadow reunion + fireworks!
        float a2 = ending_.cgTimer - 2.25f;
        float dawnP = Clamp(a2 / 1.85f, 0.0f, 1.0f);
        DrawEndingCelebrationLayer(dawnP, vh - 34);
        // Smooth fade-in from obsidian veil + smooth fade-out into stats screen
        if (a2 < 0.42f) {
            float f = 1.0f - Clamp(a2 / 0.42f, 0.0f, 1.0f);
            renderer_.DrawDarkVeil(static_cast<uint8_t>(FastFloor(f * 255.0f)));
        } else if (ending_.cgTimer > 5.90f) {
            float f = Clamp((ending_.cgTimer - 5.90f) / 0.65f, 0.0f, 1.0f);
            renderer_.DrawDarkVeil(static_cast<uint8_t>(FastFloor(f * 215.0f)));
        }
    }

    // Subtle top/bottom dark framing strips matching menu aesthetic + skip pill
    renderer_.DrawDarkEdgeFade(0, 14, 18, 0);
    if (ending_.cgTimer > 0.35f) {
        ui_.PushBox(ox + LOGIC_W - 156, oy + LOGIC_H - 22, 146, 15, UiCol::BG0, UiCol::LINE, false, UI_STYLE_GLASS);
        ui_.PushText(ox + LOGIC_W - 83, oy + LOGIC_H - 19, Tr(lang, T_END_SKIP_HINT), UiCol::MID, 0, false, UI_ALIGN_CENTER);
    }
}

void Game::DrawEndingStatsScreen() noexcept {
    const Language lang = CurrentLang();
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int ox = (vw - LOGIC_W) / 2;
    const int oy = (vh - LOGIC_H) / 2;

    // Live 3-dino fireworks meadow gently glowing behind obsidian dark veil (bottom meadow peeks cleanly!)
    DrawEndingCelebrationLayer(1.0f, vh - 34);
    renderer_.DrawDarkEdgeFade(vh - 76, 36, 0, 0);
    renderer_.DrawDarkVeil(72);

    // Editorial header
    const int dotOff = (lang == LANG_ZH) ? 26 : 38;
    ui_.PushBox(ox + LOGIC_W / 2 - dotOff, oy + 14, 4, 4, UiCol::ACCENT, 0u, false, UI_STYLE_FLAT);
    ui_.PushText(ox + LOGIC_W / 2 + 4, oy + 11, Tr(lang, T_END_EYEBROW), UiCol::LOW, 0, false, UI_ALIGN_CENTER);
    ui_.PushText(ox + LOGIC_W / 2, oy + 24, Tr(lang, T_END_TITLE), UiCol::ACCENT, 3, false, UI_ALIGN_CENTER, 0, UI_STYLE_SERIF);

    // Aggregate lifetime stats directly from SaveData
    int totalCleared = 0;
    int roleCleared[NUM_ROLES] = {0, 0, 0};
    for (int lv = 0; lv < MAX_LEVELS; ++lv) {
        for (int r = 0; r < NUM_ROLES; ++r) {
            if (save_.cleared[lv][r]) { ++totalCleared; ++roleCleared[r]; }
        }
    }
    int totalGems = 0, maxGems = 0;
    for (int lv = 0; lv < 5; ++lv) {
        totalGems += save_.CountCollected(lv);
        int tg = (save_.totalGemsKnown[lv] > 0) ? static_cast<int>(save_.totalGemsKnown[lv]) : static_cast<int>(kDefaultLevelGems[lv]);
        maxGems += tg;
    }
    const int rIdx = Clamp(selectedRole_, 0, 2);
    uint32_t bossBest = save_.bestTicks[5][rIdx];

    // 2x2 Editorial Hairline Stat Cards
    const int cardW = 186, cardH = 44;
    const int cLeft = ox + 48, cRight = ox + 246;
    const int rTop  = oy + 60, rBot   = oy + 110;
    char buf[128];

    // Card 1: Boss Clear Time
    ui_.PushBox(cLeft, rTop, cardW, cardH, UiCol::BG1, UiCol::LINE, false, UI_STYLE_ROUND);
    ui_.PushText(cLeft + 10, rTop + 5, Tr(lang, T_END_BOSS_TIME), UiCol::LOW, 0, false);
    if (lang == LANG_ZH) std::snprintf(buf, sizeof(buf), "%.2f 秒", levelTimeSec_);
    else                 std::snprintf(buf, sizeof(buf), "%.2f S", levelTimeSec_);
    ui_.PushText(cLeft + 10, rTop + 17, buf, UiCol::INK, 2, false);
    if (bossBest > 0) {
        if (lang == LANG_ZH) std::snprintf(buf, sizeof(buf), "最佳 %.2f 秒", static_cast<float>(bossBest) / 60.0f);
        else                 std::snprintf(buf, sizeof(buf), "BEST %.2f S", static_cast<float>(bossBest) / 60.0f);
    } else {
        std::snprintf(buf, sizeof(buf), (lang == LANG_ZH) ? "最佳 —" : "BEST —");
    }
    ui_.PushText(cLeft + cardW - 10, rTop + 26, buf, UiCol::ACCENT, 0, false, UI_ALIGN_RIGHT);

    // Card 2: 6-Stage x 3-Role Completion
    ui_.PushBox(cRight, rTop, cardW, cardH, UiCol::BG1, UiCol::LINE, false, UI_STYLE_ROUND);
    ui_.PushText(cRight + 10, rTop + 5, Tr(lang, T_END_STAGE_PROG), UiCol::LOW, 0, false);
    std::snprintf(buf, sizeof(buf), "%d / %d", totalCleared, MAX_LEVELS * NUM_ROLES);
    ui_.PushText(cRight + 10, rTop + 17, buf, (totalCleared >= 18) ? UiCol::OK : UiCol::INK, 2, false);
    for (int r = 0; r < NUM_ROLES; ++r) {
        int bx = cRight + 86 + r * 30;
        int fillW = (roleCleared[r] * 24) / MAX_LEVELS;
        ui_.PushBox(bx, rTop + 28, 24, 4, UiCol::BG2, 0u, false, UI_STYLE_FLAT);
        if (fillW > 0) ui_.PushBox(bx, rTop + 28, fillW, 4, UiCol::ROLE[r], 0u, false, UI_STYLE_FLAT);
    }

    // Card 3: Total Gems (Stages 1-5)
    ui_.PushBox(cLeft, rBot, cardW, cardH, UiCol::BG1, UiCol::LINE, false, UI_STYLE_ROUND);
    ui_.PushText(cLeft + 10, rBot + 5, Tr(lang, T_END_GEM_TOTAL), UiCol::LOW, 0, false);
    const bool allG = (maxGems > 0 && totalGems >= maxGems);
    std::snprintf(buf, sizeof(buf), "%d / %d", totalGems, maxGems);
    ui_.PushText(cLeft + 10, rBot + 17, buf, allG ? UiCol::WARN : UiCol::INK, 2, false);
    if (allG) {
        ui_.PushText(cLeft + cardW - 10, rBot + 26, (lang == LANG_ZH) ? "[全收集]" : "[ALL!]", UiCol::OK, 0, false, UI_ALIGN_RIGHT);
    }

    // Card 4: Victory Dino & 3-Dino Boss Records
    ui_.PushBox(cRight, rBot, cardW, cardH, UiCol::BG1, UiCol::LINE, false, UI_STYLE_ROUND);
    ui_.PushText(cRight + 10, rBot + 5, Tr(lang, T_END_HERO_USED), UiCol::LOW, 0, false);
    ui_.PushBox(cRight + 10, rBot + 22, 5, 5, UiCol::ROLE[rIdx], 0u, false, UI_STYLE_FLAT);
    ui_.PushText(cRight + 20, rBot + 18, Tr(lang, kRoleNameIds[rIdx]), UiCol::ROLE[rIdx], 1, false);
    int bossRoles = (save_.cleared[5][0] ? 1 : 0) + (save_.cleared[5][1] ? 1 : 0) + (save_.cleared[5][2] ? 1 : 0);
    if (lang == LANG_ZH) std::snprintf(buf, sizeof(buf), "首领通关 %d/3 角色", bossRoles);
    else                 std::snprintf(buf, sizeof(buf), "BOSS %d/3 HEROES", bossRoles);
    ui_.PushText(cRight + cardW - 10, rBot + 28, buf, UiCol::MID, 0, false, UI_ALIGN_RIGHT);

    // Primary Terracotta CTA -> Credits
    const int btnY = oy + 168;
    ui_.PushBox(ox + 150, btnY, 180, 19, UiCol::ACCENT, 0u, false, UI_STYLE_ROUND);
    ui_.PushText(ox + LOGIC_W / 2, btnY + 3, Tr(lang, T_END_TO_CREDITS), UiCol::ACCENT_TXT, 0, false, UI_ALIGN_CENTER);
    ui_.PushText(ox + LOGIC_W / 2, oy + 195, Tr(lang, T_END_STATS_HINT), UiCol::LOW, 0, false, UI_ALIGN_CENTER);
}

void Game::DrawEndingCreditsScreen(float alpha) noexcept {
    const Language lang = CurrentLang();
    const int vw = renderer_.ViewW();
    const int vh = renderer_.ViewH();
    const int ox = (vw - LOGIC_W) / 2;
    const int oy = (vh - LOGIC_H) / 2;

    // Live 3-dino fireworks meadow + single-pass obsidian backdrop with top/bottom dark edge fade!
    DrawEndingCelebrationLayer(1.0f, vh - 34);
    renderer_.DrawDarkEdgeFade(20, 34, 24, 10, 196);

    // Smooth per-line true-alpha fade (clears 3 dinos at y>=218 cleanly without dark BG0 shadow halo!)
    auto fadeAlpha = [&](float fy, bool keepAtTop) noexcept -> uint8_t {
        const float topGone = static_cast<float>(oy + 16);
        const float topFull = static_cast<float>(oy + 54);
        const float botFull = static_cast<float>(oy + 168);
        const float botGone = static_cast<float>(oy + 202);
        if ((!keepAtTop && fy <= topGone) || fy >= botGone) return 0u;
        int a = 255;
        if (!keepAtTop && fy < topFull) a = FastFloor(((fy - topGone) * 255.0f) / (topFull - topGone));
        else if (fy > botFull)          a = FastFloor(((botGone - fy) * 255.0f) / (botGone - botFull));
        return static_cast<uint8_t>(Clamp(a, 0, 255));
    };

    struct CreditRow {
        int      offsetY;
        TextId   textId;
        uint32_t color;
        uint8_t  scale;
        uint8_t  style;
        bool     rawEyebrow;
    };
    static const CreditRow kRows[] = {
        {   0, T_GAME_TITLE,         UiCol::LOW,    0, UI_STYLE_FLAT,  true  },
        {  14, T_GAME_TITLE,         UiCol::INK,    3, UI_STYLE_SERIF, false },
        {  46, T_GAME_SUBTITLE,      UiCol::MID,    0, UI_STYLE_FLAT,  false },
        {  78, T_CRED_PRODUCER_ROLE, UiCol::ACCENT, 0, UI_STYLE_FLAT,  false },
        {  94, T_CRED_PRODUCER_NAME, UiCol::INK,    2, UI_STYLE_SERIF, false },
        { 128, T_CRED_DEV_ROLE,      UiCol::ACCENT, 0, UI_STYLE_FLAT,  false },
        { 144, T_CRED_DEV_NAME,      UiCol::INK,    2, UI_STYLE_SERIF, false },
        { 178, T_CRED_SPEC_ROLE,     UiCol::ACCENT, 0, UI_STYLE_FLAT,  false },
        { 194, T_CRED_SPEC_NAME,     UiCol::INK,    1, UI_STYLE_FLAT,  false },
        { 212, T_CRED_SPEC_NOTE,     UiCol::LOW,    0, UI_STYLE_FLAT,  false },
        { 244, T_CRED_PLAYER_ROLE,   UiCol::ACCENT, 0, UI_STYLE_FLAT,  false },
        { 262, T_CRED_PLAYER_L1,     UiCol::INK,    1, UI_STYLE_FLAT,  false },
        { 280, T_CRED_PLAYER_L2,     UiCol::INK,    1, UI_STYLE_FLAT,  false },
        { 314, T_CRED_FIN,           UiCol::ACCENT, 2, UI_STYLE_SERIF, false },
    };

    const float smoothScroll = ending_.prevCreditsScroll + (ending_.creditsScroll - ending_.prevCreditsScroll) * Clamp(alpha, 0.0f, 1.0f);
    const float baseYf = static_cast<float>(oy + 214) - smoothScroll;
    for (int i = 0; i < static_cast<int>(sizeof(kRows) / sizeof(kRows[0])); ++i) {
        float fy = baseYf + static_cast<float>(kRows[i].offsetY);
        uint8_t op = fadeAlpha(fy, kRows[i].textId == T_CRED_FIN);
        if (op == 0u) continue;
        int yi = FastFloor(fy);
        uint8_t subY8 = static_cast<uint8_t>(Clamp(FastFloor((fy - static_cast<float>(yi)) * 256.0f), 0, 255));
        const char* txt = kRows[i].rawEyebrow ? "DINO ADVENTURE" : Tr(lang, kRows[i].textId);
        ui_.PushText(ox + LOGIC_W / 2, yi, txt, kRows[i].color, kRows[i].scale, false, UI_ALIGN_CENTER, 0, kRows[i].style, subY8, op);
    }

    if (!ending_.creditsDone) {
        bool accel = input_.IsHeld(ACT_DOWN) || input_.IsHeld(ACT_UP) ||
                     input_.IsHeld(ACT_LEFT) || input_.IsHeld(ACT_RIGHT) ||
                     input_.IsHeld(ACT_JUMP) || ending_.pointerHeld;
        ui_.PushText(ox + LOGIC_W / 2, oy + LOGIC_H - 17,
                     Tr(lang, accel ? T_CRED_ACCEL_ON : T_CRED_ACCEL_HINT),
                     accel ? UiCol::ACCENT : UiCol::LOW, 0, false, UI_ALIGN_CENTER);
    } else {
        // Curtain-call button stack auto-stopped below FIN header!
        // Top emerald highlighted finish CTA + [Back to Stage 1] / [Rematch Boss] / [Level Select]
        renderer_.DrawRect(ox + LOGIC_W / 2 - 72, oy + 68, 144, 1, UiCol::LINE);
        const TextId opts[4] = { T_CRED_BTN_EXIT, T_CRED_BTN_STAGE1, T_CRED_BTN_BOSS, T_CRED_BTN_SELECT };
        for (int i = 0; i < 4; ++i) {
            bool sel = (i == menuCursor_);
            int y = oy + 80 + i * 24;
            if (i == 0) {
                ui_.PushBox(ox + 130, y - 2, 220, 19, sel ? UiCol::OK : UiCol::BG1, UiCol::OK, false, UI_STYLE_ROUND);
                if (!sel) ui_.PushBox(ox + 130, y + 1, 2, 13, UiCol::OK, 0u, false, UI_STYLE_FLAT);
                ui_.PushText(ox + LOGIC_W / 2, y + 2, Tr(lang, opts[i]),
                             sel ? UiCol::ACCENT_TXT : UiCol::OK, 0, false, UI_ALIGN_CENTER);
            } else {
                if (sel) {
                    ui_.PushBox(ox + 130, y - 2, 220, 19, UiCol::BG2, UiCol::LINE_HI, false, UI_STYLE_ROUND);
                    ui_.PushBox(ox + 130, y + 1, 2, 13, UiCol::ACCENT, 0u, false, UI_STYLE_FLAT);
                } else {
                    ui_.PushBox(ox + 130, y - 2, 220, 19, UiCol::BG1, UiCol::LINE, false, UI_STYLE_ROUND);
                }
                ui_.PushText(ox + LOGIC_W / 2, y + 2, Tr(lang, opts[i]),
                             sel ? UiCol::INK : UiCol::MID, 0, false, UI_ALIGN_CENTER);
            }
        }
    }
}

void Game::RenderFrame(float alpha) noexcept {
    ui_.Clear();
    if (screen_ == SCR_TITLE)                  DrawTitleScreen();
    else if (screen_ == SCR_ROLE_SELECT)       DrawRoleSelectScreen();
    else if (screen_ == SCR_ROLE_GUIDE)        DrawRoleGuideScreen();
    else if (screen_ == SCR_KEY_REMAP)         DrawKeyRemapScreen();
    else if (screen_ == SCR_LEVEL_CLEAR)       DrawLevelClearScreen();
    else if (screen_ == SCR_ENDING_CG)         DrawEndingCgScreen(alpha);
    else if (screen_ == SCR_ENDING_STATS)      DrawEndingStatsScreen();
    else if (screen_ == SCR_ENDING_CREDITS)    DrawEndingCreditsScreen(alpha);
    else {
        HudInfo hud;
        hud.levelIdx          = selectedLevel_;
        hud.roleIdx           = selectedRole_;
        hud.gemsCollected     = gemsInRun_;
        hud.gemsTotal         = map_.totalGems;
        hud.runSeed           = runSeed_;
        hud.levelTimeSec      = levelTimeSec_;
        hud.swapCooldown      = roleSwapCooldown_;
        hud.showcaseBannerT   = showcaseBannerT_;
        hud.checkpointBannerT = checkpointBannerT_;
        hud.puzzleBannerT     = puzzleBannerT_;
        std::memcpy(hud.puzzleBannerText, puzzleBannerText_, sizeof(puzzleBannerText_));
        hud.nearbySignIdx     = activeSignIdx_;
        hud.bossSignDismissed = bossSignDismissed_;
        hud.isPaused          = (screen_ == SCR_PAUSED);
        hud.bossGhostHp       = bossGhostHp_;
        hud.lang              = CurrentLang();
        hud.debugOverlay      = debugOverlay_;
        hud.muted             = audio_.IsMuted();
        hud.presenterName     = platform_ ? platform_->GetPresenterName() : "SW";
        hud.camDeadX          = camera_.deadX;
        hud.camDeadY          = camera_.deadY;
        hud.camDeadW          = camera_.deadW;
        hud.camDeadH          = camera_.deadH;

        Vec2 camPos = camera_.Interpolated(alpha);
        if (screen_ == SCR_PLAYING && shakeTimer_ > 0.0f && shakeAmp_ > 0.0f) {
            float sx = static_cast<float>(FastCos64(frameTick_ * 17u)) * (shakeAmp_ / 127.0f);
            float sy = static_cast<float>(FastSin64(frameTick_ * 23u)) * (shakeAmp_ / 127.0f);
            camPos.x += sx;
            camPos.y += sy;
        }

        renderer_.DrawWorld(map_, player_, kRoles[selectedRole_], entities_, grid_, particles_,
                            map_.isBossArena ? &boss_ : nullptr,
                            camPos, alpha, frameTick_, hud, stats_, &ui_);
        if (screen_ == SCR_PAUSED) DrawPauseOverlay();
    }
    DrawSystemNoticeOverlay();
}

void Game::RenderScreenForSnapshot(GameScreen scr, Language lang, int guidePage, bool resetSave) noexcept {
    renderer_.Init();
    renderer_.SetViewport(LOGIC_W, LOGIC_H);
    camera_.SetViewport(LOGIC_W, LOGIC_H);
    grid_.Init();
    particles_.Clear();
    previewKind_  = 0;
    previewLevel_ = -1;
    previewRole_  = -1;
    if (resetSave) save_.SetDefaults();
    save_.lang = static_cast<uint8_t>(lang);
    screen_ = scr;
    guidePage_ = guidePage;
    frameTick_ = 42;
    if (scr == SCR_ENDING_CG) {
        if (guidePage == 0) {
            // Act 1 Boss defeat particle-burst snapshot
            LoadLevel(5, 0, 1337u, false);
            EnterEndingCg();
            ending_.cgTimer = 0.85f;
            boss_.facing = -1;
            boss_.pos.x = 308.0f;
            boss_.pos.y = boss_.floorY - boss_.h;
            boss_.prevPos = boss_.pos;
            player_.pos.x = 128.0f;
            player_.pos.y = boss_.floorY - player_.h;
            player_.prevPos = player_.pos;
            player_.facing = 1;
            EmitBurst(boss_.pos.x + 17.0f, boss_.pos.y + 12.0f, RGB32(255, 224, 96), 20, 1);
            EmitBurst(boss_.pos.x + 17.0f, boss_.pos.y + 12.0f, RGB32(217, 119, 87), 14, 1);
            for (int t = 0; t < 4; ++t) particles_.Update(FIXED_DT);
        } else {
            // Act 2 Dawn meadow 3-dino reunion & fireworks snapshot
            EnterEndingStats();
            screen_ = SCR_ENDING_CG;
            ending_.cgTimer = 4.50f;
            ending_.act2Started = true;
            ending_.flipTriggered = true;
            EmitBurst(120.0f, 54.0f, RGB32(82, 226, 128), 16, 1);
            EmitBurst(360.0f, 48.0f, RGB32(192, 134, 255), 16, 1);
            EmitBurst(240.0f, 40.0f, RGB32(255, 224, 96), 16, 1);
            for (int t = 0; t < 6; ++t) particles_.Update(FIXED_DT);
        }
    } else if (scr == SCR_ENDING_STATS) {
        if (resetSave) {
            save_.unlockedLevel = 5;
            save_.cleared[0][0] = save_.cleared[0][1] = save_.cleared[0][2] = 1;
            save_.cleared[1][0] = save_.cleared[1][1] = 1;
            save_.cleared[2][2] = 1;
            save_.cleared[5][0] = 1;
            save_.bestTicks[5][0] = 48 * 60 + 27;
            save_.collectedGems[0] = (1ull << 14) - 1ull; save_.totalGemsKnown[0] = 14;
            save_.collectedGems[1] = (1ull << 5) - 1ull;  save_.totalGemsKnown[1] = 5;
        }
        selectedLevel_ = 5;
        selectedRole_ = 0;
        levelTimeSec_ = 48.45f;
        EnterEndingStats();
        EmitBurst(110.0f, 48.0f, RGB32(86, 206, 255), 14, 1);
        for (int t = 0; t < 5; ++t) particles_.Update(FIXED_DT);
    } else if (scr == SCR_ENDING_CREDITS) {
        selectedLevel_ = 5;
        selectedRole_ = 0;
        EnterEndingCredits(guidePage != 0);
        if (guidePage == 0) {
            ending_.creditsScroll = 216.0f;
            ending_.prevCreditsScroll = 216.0f;
            ending_.creditsDone = false;
        }
        EmitBurst(368.0f, 56.0f, RGB32(255, 224, 96), 14, 1);
        for (int t = 0; t < 5; ++t) particles_.Update(FIXED_DT);
    }
    RenderFrame(1.0f);
}

void Game::Run() noexcept {
    while (!wantQuit_ && platform_->PollEvents()) {
        double frameStart = platform_->NowSeconds();
        SyncDynamicViewport();
        int steps = clock_.Advance(frameStart);
        stats_.fps = clock_.smoothedFps;

        bool trackZeroAlloc = (screen_ == SCR_PLAYING);
        if (trackZeroAlloc) AllocStats::BeginFrame();

        const bool profTiming = debugOverlay_;
        double tUpd0 = profTiming ? platform_->NowSeconds() : 0.0;
        for (int s = 0; s < steps; ++s) {
            UpdateFixedTick();
            if (wantQuit_) break;
        }
        if (profTiming && steps > 0) {
            double tUpd1 = platform_->NowSeconds();
            stats_.updateUs = static_cast<float>((tUpd1 - tUpd0) * 1e6);
        }

        double tRnd0 = profTiming ? platform_->NowSeconds() : 0.0;
        RenderFrame(clock_.Alpha());
        if (profTiming) {
            double tRnd1 = platform_->NowSeconds();
            stats_.renderUs = static_cast<float>((tRnd1 - tRnd0) * 1e6);
        }

        if (trackZeroAlloc) {
            stats_.frameAllocs    = AllocStats::EndFrame();
            stats_.maxFrameAllocs = AllocStats::maxFrameAllocs;
        }

        platform_->Present(renderer_.Framebuffer(), &ui_, renderer_.ViewW(), renderer_.ViewH());
        audio_.Pump();
        platform_->PaceFrame60Hz(frameStart);
    }
}

Game* CreateStaticGameInstance() noexcept {
    std::memset(g_gameStorage, 0, sizeof(g_gameStorage));
    return new (g_gameStorage) Game();
}

void DestroyStaticGameInstance(Game* g) noexcept {
    if (g) g->~Game();
}

} // namespace dino
