#include "core/types.hpp"
#include "core/clock.hpp"
#include "core/input.hpp"
#include "core/config.hpp"
#include "core/i18n.hpp"
#include "core/alloc_tracker.hpp"
#include "math/rng.hpp"
#include "ability/ability.hpp"
#include "world/tilemap.hpp"
#include "world/level_loader.hpp"
#include "entity/entity_pool.hpp"
#include "entity/spatial_grid.hpp"
#include "physics/physics.hpp"
#include "boss/boss_ai.hpp"
#include "boss/replay.hpp"
#include "render/renderer.hpp"
#include "render/ui_overlay.hpp"
#include "platform/platform.hpp"
#include "game/camera.hpp"
#include "game/game.hpp"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#ifdef _WIN32
#include "platform/win32_platform.hpp"
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <unistd.h>
#endif

void* operator new(std::size_t sz) {
    void* p = std::malloc(sz ? sz : 1);
    if (!p) throw std::bad_alloc();
    dino::AllocStats::OnAllocPtr(p, sz);
    return p;
}
void operator delete(void* p) noexcept { if (p) { dino::AllocStats::OnFreePtr(p); std::free(p); } }
void operator delete(void* p, std::size_t sz) noexcept { if (p) { dino::AllocStats::OnFreePtr(p, sz); std::free(p); } }

using namespace dino;

static int g_passed = 0;
static int g_failed = 0;

#define CHECK(cond, msg) do { \
    if (cond) { ++g_passed; } \
    else { ++g_failed; std::printf("  [FAIL] %s (line %d)\n", msg, __LINE__); } \
} while (0)

static TileMap      g_map;
static EntityPool   g_pool;
static SpatialGrid  g_grid;
static ParticlePool g_parts;
static Renderer     g_renderer;
static UiOverlay    g_ui;

static void MakeTestArena(TileMap& m) {
    const char* txt =
        "NAME: TEST ARENA\n"
        "THEME: 0\n"
        "PUZZLE: 3SAT\n"
        "MAP_BEGIN\n"
        "########################################\n"
        "#......................................#\n"
        "#......................................#\n"
        "#.........U..............V.............#\n"
        "#......................................#\n"
        "#......................................#\n"
        "#......................................#\n"
        "#.................----.................#\n"
        "#......................................#\n"
        "#...........B?S..abc...................#\n"
        "#.......................AV.............#\n"
        "#..P......F..A..V@....v................#\n"
        "############~~~~O~~~~=~~~~::::##########\n"
        "############~~~~~~~~~~~~~~::R:##########\n"
        "########################################\n"
        "MAP_END\n";
    LoadLevelFromMemory(txt, m, g_pool, 1337u);
}

static void TestCorePhysicsAndWaterBreachSpikes() {
    std::printf("[Test] Core Physics + Bug #1 (Water-Breach Spike Lethality on A & V)...\n");
    MakeTestArena(g_map);

    auto simPeakAtHz = [&](double hz) -> float {
        FixedClock clk; clk.Reset(0.0);
        PlayerState p; p.ResetAt(48.0f, 11 * 16.0f + 2.0f, 1, kRoles[0]); p.onGround = true;
        float minY = p.pos.y; double t = 0.0; int tick = 0;
        for (int f = 0; f < static_cast<int>(hz); ++f) {
            t += 1.0 / hz;
            int steps = clk.Advance(t);
            for (int s = 0; s < steps; ++s) {
                InputState in;
                uint16_t held = (tick < 30) ? static_cast<uint16_t>(1u << ACT_JUMP) : 0u;
                in.prevHeld = (tick > 0 && tick <= 30) ? static_cast<uint16_t>(1u << ACT_JUMP) : 0u;
                in.UpdateFromHeld(held);
                p = StepPlayerPhysics(p, in, kRoles[0], g_map, FIXED_DT).state;
                if (p.pos.y < minY) minY = p.pos.y;
                ++tick;
            }
        }
        return (11 * 16.0f + 2.0f) - minY;
    };
    float p60 = simPeakAtHz(60.0), p144 = simPeakAtHz(144.0);
    CHECK(AbsF(p60 - p144) < 0.01f, "60Hz vs 144Hz identical jump apex");

    // Floating-spike contact-face regression: back & side faces are safe; pointed tip face is lethal.
    {
        PlayerState p;
        p.ResetAt(13 * 16.0f + 2.0f, 12 * 16.0f + 1.0f, 1, kRoles[1]);
        p.inWater = true; p.wasInWater = true; p.vel.y = -240.0f;
        InputState up; up.UpdateFromHeld(1u << ACT_JUMP);
        bool hitSpike = false;
        for (int i = 0; i < 12; ++i) {
            auto r = StepPlayerPhysics(p, up, kRoles[1], g_map, FIXED_DT);
            p = r.state;
            if (r.events.hitLethalSpike) { hitSpike = true; break; }
        }
        CHECK(!hitSpike && p.pos.y >= 12 * 16.0f - 0.5f,
              "Floating 'A' spike: jumping/breaching into flat BACK (bottom) is safe solid bonk, not lethal");

        PlayerState ps;
        ps.ResetAt(12 * 16.0f + 3.0f, 11 * 16.0f + 1.0f, 1, kRoles[0]);
        ps.vel.x = 160.0f; ps.vel.y = 0.0f;
        InputState right; right.UpdateFromHeld(1u << ACT_RIGHT);
        auto rs = StepPlayerPhysics(ps, right, kRoles[0], g_map, FIXED_DT);
        CHECK(!rs.events.hitLethalSpike && rs.state.pos.x + rs.state.w <= 13 * 16.0f + 0.01f,
              "Floating 'A' spike: contacting LEFT/RIGHT SIDE face is safe, not lethal");

        PlayerState pt;
        pt.ResetAt(13 * 16.0f + 2.0f, 10 * 16.0f + 1.0f, 1, kRoles[0]);
        pt.vel.y = 140.0f;
        InputState idle; idle.UpdateFromHeld(0);
        bool hitTopTips = false;
        for (int i = 0; i < 6; ++i) {
            auto rt = StepPlayerPhysics(pt, idle, kRoles[0], g_map, FIXED_DT);
            pt = rt.state;
            if (rt.events.hitLethalSpike) { hitTopTips = true; break; }
        }
        CHECK(hitTopTips, "Floating 'A' spike: entering from TOP tip direction (danger face) is lethal");

        PlayerState pvBack;
        pvBack.ResetAt(25 * 16.0f + 2.0f, 2 * 16.0f + 1.0f, -1, kRoles[2]);
        pvBack.vel.y = 180.0f;
        bool hitVBack = false;
        for (int i = 0; i < 6; ++i) {
            auto r = StepPlayerPhysics(pvBack, idle, kRoles[2], g_map, FIXED_DT);
            pvBack = r.state;
            if (r.events.hitLethalSpike) { hitVBack = true; break; }
        }
        CHECK(!hitVBack && pvBack.pos.y + pvBack.h <= 3 * 16.0f + 0.01f,
              "Floating 'V' spike (inverted gravDir=-1): hitting flat BACK (top) is safe, not lethal");

        PlayerState pvSide;
        pvSide.ResetAt(24 * 16.0f + 3.0f, 3 * 16.0f + 1.0f, -1, kRoles[2]);
        pvSide.vel.x = 160.0f; pvSide.vel.y = 0.0f;
        auto rvs = StepPlayerPhysics(pvSide, right, kRoles[2], g_map, FIXED_DT);
        CHECK(!rvs.events.hitLethalSpike && rvs.state.pos.x + rvs.state.w <= 25 * 16.0f + 0.01f,
              "Floating 'V' spike (inverted gravDir=-1): contacting SIDE face is safe, not lethal");

        PlayerState pvTip;
        pvTip.ResetAt(25 * 16.0f + 2.0f, 4 * 16.0f + 1.0f, -1, kRoles[2]);
        pvTip.vel.y = -140.0f;
        bool hitVTip = false;
        for (int i = 0; i < 6; ++i) {
            auto r = StepPlayerPhysics(pvTip, idle, kRoles[2], g_map, FIXED_DT);
            pvTip = r.state;
            if (r.events.hitLethalSpike) { hitVTip = true; break; }
        }
        CHECK(hitVTip, "Floating 'V' spike (inverted gravDir=-1): entering from BOTTOM tip face is lethal");

        PlayerState pvNormBack;
        pvNormBack.ResetAt(25 * 16.0f + 2.0f, 2 * 16.0f + 1.0f, 1, kRoles[0]);
        pvNormBack.vel.y = 140.0f;
        bool hitVNormBack = false;
        for (int i = 0; i < 6; ++i) {
            auto r = StepPlayerPhysics(pvNormBack, idle, kRoles[0], g_map, FIXED_DT);
            pvNormBack = r.state;
            if (r.events.hitLethalSpike) { hitVNormBack = true; break; }
        }
        CHECK(!hitVNormBack && pvNormBack.onGround && pvNormBack.pos.y + pvNormBack.h <= 3 * 16.0f + 0.01f,
              "Floating 'V' spike (normal gravDir=+1): landing on flat BACK (top) is safe solid floor");

        PlayerState pvNormSide;
        pvNormSide.ResetAt(24 * 16.0f + 3.0f, 3 * 16.0f + 1.0f, 1, kRoles[0]);
        pvNormSide.vel.x = 160.0f; pvNormSide.vel.y = 0.0f;
        auto rvns = StepPlayerPhysics(pvNormSide, right, kRoles[0], g_map, FIXED_DT);
        CHECK(!rvns.events.hitLethalSpike && rvns.state.pos.x + rvns.state.w <= 25 * 16.0f + 0.01f,
              "Floating 'V' spike (normal gravDir=+1): contacting SIDE face is safe, not lethal");

        PlayerState paInvTip;
        paInvTip.ResetAt(13 * 16.0f + 2.0f, 10 * 16.0f + 1.0f, -1, kRoles[2]);
        paInvTip.vel.y = 180.0f;
        bool hitAInvTip = false;
        for (int i = 0; i < 6; ++i) {
            auto r = StepPlayerPhysics(paInvTip, idle, kRoles[2], g_map, FIXED_DT);
            paInvTip = r.state;
            if (r.events.hitLethalSpike) { hitAInvTip = true; break; }
        }
        CHECK(hitAInvTip, "Floating 'A' spike (inverted gravDir=-1): entering TOP tip face is lethal");

        CHECK(!g_map.IsLethalSpike(13, 11, 13 * 16.0f + 2.0f, 12 * 16.0f + 2.0f, 13 * 16.0f + 2.0f, 12 * 16.0f, 12.0f, 14.0f),
              "TileMap::IsLethalSpike contact overload: bottom (back) of 'A' is safe");
        CHECK(!g_map.IsLethalSpike(13, 11, 12 * 16.0f + 2.0f, 11 * 16.0f + 1.0f, 12 * 16.0f + 6.0f, 11 * 16.0f + 1.0f, 12.0f, 14.0f),
              "TileMap::IsLethalSpike contact overload: side of 'A' is safe");
        CHECK(!g_map.IsLethalSpike(13, 11, 12 * 16.0f + 5.5f, 10 * 16.0f + 1.0f, 12 * 16.0f + 3.0f, 10 * 16.0f + 5.0f, 12.0f, 14.0f),
              "TileMap::IsLethalSpike contact overload: dodging sideways past corner of 'A' is safe");
        CHECK(g_map.IsLethalSpike(13, 11, 13 * 16.0f + 2.0f, 10 * 16.0f, 13 * 16.0f + 2.0f, 10 * 16.0f + 3.0f, 12.0f, 14.0f),
              "TileMap::IsLethalSpike contact overload: top (tip) of 'A' is lethal");
        CHECK(!g_map.IsLethalSpike(25, 3, 25 * 16.0f + 2.0f, 2 * 16.0f, 25 * 16.0f + 2.0f, 2 * 16.0f + 2.0f, 12.0f, 14.0f),
              "TileMap::IsLethalSpike contact overload: top (back) of 'V' is safe");
        CHECK(!g_map.IsLethalSpike(25, 3, 24 * 16.0f + 2.0f, 3 * 16.0f + 1.0f, 24 * 16.0f + 6.0f, 3 * 16.0f + 1.0f, 12.0f, 14.0f),
              "TileMap::IsLethalSpike contact overload: side of 'V' is safe");
        CHECK(g_map.IsLethalSpike(25, 3, 25 * 16.0f + 2.0f, 4 * 16.0f + 2.0f, 25 * 16.0f + 2.0f, 4 * 16.0f - 1.0f, 12.0f, 14.0f),
              "TileMap::IsLethalSpike contact overload: bottom (tip) of 'V' is lethal");
    }

    // Diver breaching upward from water into downward spike 'V' tips.
    {
        PlayerState p;
        p.ResetAt(16 * 16.0f + 2.0f, 12 * 16.0f + 1.0f, 1, kRoles[1]);
        p.inWater = true; p.wasInWater = true; p.vel.y = -240.0f;
        InputState up; up.UpdateFromHeld(1u << ACT_JUMP);
        bool hitSpike = false;
        for (int i = 0; i < 12; ++i) {
            auto r = StepPlayerPhysics(p, up, kRoles[1], g_map, FIXED_DT);
            p = r.state;
            if (r.events.hitLethalSpike) { hitSpike = true; break; }
        }
        CHECK(hitSpike, "Bug #1: Breaching upward from water into downward spike 'V' tips triggers lethal spike death");
    }

    // Stomp check
    AABB enemy = {100.0f, 100.0f, 14.0f, 14.0f};
    PlayerState p; p.ResetAt(100.0f, 87.0f, 1, kRoles[0]); p.prevPos = {100.0f, 84.0f}; p.vel.y = 160.0f;
    CHECK(IsStompContact(p, enemy, kRoles[0], g_map), "Descending top contact triggers stomp");
}

static bool LoadResolvedLevel(const char* relPath, TileMap& map, EntityPool& pool, uint32_t seed) noexcept {
    char resolved[320] = {};
    if (!PlatformFS::ResolveAssetPath(relPath, resolved, sizeof(resolved))) return false;
    return LoadLevelFromFile(resolved, map, pool, seed);
}

static void TestSaveRoundtripAndI18nAndMechanisms() {
    std::printf("[Test] Bug #2 (Save v3 Roundtrip), Default Chinese i18n, Puzzles, Vehicles...\n");
    MakeTestArena(g_map);

    // Save v3 roundtrip on isolated temp file (do not touch build/dino_save.dat).
    {
        char rtPath[320] = {};
#ifdef _WIN32
        char rtTmp[MAX_PATH] = {};
        GetTempPathA(MAX_PATH, rtTmp);
        std::snprintf(rtPath, sizeof(rtPath), "%sdino_rt_test_%lu.dat",
                      rtTmp, static_cast<unsigned long>(GetCurrentProcessId()));
#else
        std::snprintf(rtPath, sizeof(rtPath), "/tmp/dino_rt_test_%lu.dat",
                      static_cast<unsigned long>(getpid()));
#endif
        std::remove(rtPath);
        SaveData w; w.SetDefaults();
        CHECK(w.lang == LANG_ZH, "Default language is Simplified Chinese (LANG_ZH)");
        CHECK(w.version == SaveData::CURRENT_VERSION, "SaveData defaults to CURRENT_VERSION");
        w.cleared[0][1] = 1;
        w.secretCleared[0] = 1;
        w.bestTicks[0][1] = 1234u;
        w.lang = LANG_EN;
        CHECK(PlatformFS::WriteSaveDataAt(rtPath, w), "WriteSaveDataAt writes v3 save file cleanly in temp dir");
        SaveData r;
        CHECK(PlatformFS::LoadSaveDataAt(rtPath, r), "Bug #2: LoadSaveDataAt accepts written save version without rejecting");
        CHECK(r.cleared[0][1] == 1 && r.secretCleared[0] == 1 && r.bestTicks[0][1] == 1234u && r.lang == LANG_EN,
              "SaveData roundtrip preserves progress, secret exit flag, best time, and language");
        std::remove(rtPath);
    }

#ifdef _WIN32
    // Legacy v1/v2 -> v3 save migration, .bak preservation, asset resolution, and atomic write.
    {
        char tmpDir[MAX_PATH] = {};
        GetTempPathA(MAX_PATH, tmpDir);
        char baseDir[MAX_PATH] = {};
        std::snprintf(baseDir, sizeof(baseDir), "%sdino_p123_test", tmpDir);
        CreateDirectoryA(baseDir, nullptr);

        // v1 -> v3 migration
        char v1Path[MAX_PATH] = {};
        std::snprintf(v1Path, sizeof(v1Path), "%s\\save_v1.dat", baseDir);
        SaveDataV1 oldV1 = {};
        oldV1.magic = SaveData::MAGIC;
        oldV1.version = 1u;
        oldV1.unlockedLevel = 4;
        oldV1.lastRole = 2;
        oldV1.lastLevel = 3;
        oldV1.muted = 1;
        oldV1.cleared[2][1] = 1;
        oldV1.bestTicks[2][1] = 987u;
        oldV1.collectedGems[2] = 0x15ull;
        oldV1.totalGemsKnown[2] = 11;
        oldV1.primaryKeys[ACT_LEFT] = 'J';
        oldV1.primaryKeys[ACT_RIGHT] = 'L';
        oldV1.primaryKeys[ACT_JUMP] = 'I';
        oldV1.primaryKeys[7] = 'B'; // v1 ACT_PAUSE slot
        FILE* f1 = std::fopen(v1Path, "wb");
        if (f1) { std::fwrite(&oldV1, 1, sizeof(oldV1), f1); std::fclose(f1); }

        SaveData mig1;
        SaveLoadStatus st1 = SAVE_LOAD_NOT_FOUND;
        uint32_t from1 = 0u;
        CHECK(PlatformFS::LoadSaveDataAt(v1Path, mig1, &st1, &from1), "P1: Legacy v1 save loads via automatic migration");
        CHECK(st1 == SAVE_LOAD_MIGRATED && from1 == 1u, "P1: Reports SAVE_LOAD_MIGRATED from v1");
        CHECK(mig1.version == SaveData::CURRENT_VERSION && mig1.lang == LANG_ZH &&
              mig1.cleared[2][1] == 1 && mig1.bestTicks[2][1] == 987u && mig1.collectedGems[2] == 0x15ull &&
              mig1.keys.primary[ACT_LEFT] == 'J' && mig1.keys.primary[ACT_PAUSE] == 'B' &&
              mig1.keys.primary[ACT_SHOOT] == 'F',
              "P1: v1 -> v3 migration preserves progress, gems, remapped keys, and default Chinese");

        SaveData re1;
        SaveLoadStatus st1Re = SAVE_LOAD_NOT_FOUND;
        CHECK(PlatformFS::LoadSaveDataAt(v1Path, re1, &st1Re, nullptr) && st1Re == SAVE_LOAD_OK,
              "P1: Migrated v1 save is atomically persisted as native v3 on disk");

        // v2 -> v3 migration
        char v2Path[MAX_PATH] = {};
        std::snprintf(v2Path, sizeof(v2Path), "%s\\save_v2.dat", baseDir);
        SaveDataV2 oldV2 = {};
        oldV2.magic = SaveData::MAGIC;
        oldV2.version = 2u;
        oldV2.unlockedLevel = 5;
        oldV2.lastRole = 1;
        oldV2.lastLevel = 5;
        oldV2.cleared[5][2] = 1;
        oldV2.bestTicks[5][2] = 654u;
        oldV2.collectedGems[4] = 0x2Bull;
        oldV2.keys.SetDefaults();
        oldV2.keys.primary[ACT_SHOOT] = 'G';
        FILE* f2 = std::fopen(v2Path, "wb");
        if (f2) { std::fwrite(&oldV2, 1, sizeof(oldV2), f2); std::fclose(f2); }

        SaveData mig2;
        SaveLoadStatus st2 = SAVE_LOAD_NOT_FOUND;
        uint32_t from2 = 0u;
        CHECK(PlatformFS::LoadSaveDataAt(v2Path, mig2, &st2, &from2), "P1: Legacy v2 save loads via automatic migration");
        CHECK(st2 == SAVE_LOAD_MIGRATED && from2 == 2u, "P1: Reports SAVE_LOAD_MIGRATED from v2");
        CHECK(mig2.cleared[5][2] == 1 && mig2.bestTicks[5][2] == 654u && mig2.collectedGems[4] == 0x2Bull &&
              mig2.keys.primary[ACT_SHOOT] == 'G' && mig2.lang == LANG_ZH,
              "P1: v2 -> v3 migration preserves Boss progress, gems, keys, and sets default Chinese");

        // Future/corrupt save backup (.bak) and reset
        char v99Path[MAX_PATH] = {}, v99Bak[MAX_PATH] = {};
        std::snprintf(v99Path, sizeof(v99Path), "%s\\save_v99.dat", baseDir);
        std::snprintf(v99Bak, sizeof(v99Bak), "%s.bak", v99Path);
        DeleteFileA(v99Bak);
        SaveData bad; bad.SetDefaults(); bad.version = 99u;
        FILE* f99 = std::fopen(v99Path, "wb");
        if (f99) { std::fwrite(&bad, 1, sizeof(bad), f99); std::fclose(f99); }

        SaveData r99;
        SaveLoadStatus st99 = SAVE_LOAD_OK;
        uint32_t from99 = 0u;
        CHECK(!PlatformFS::LoadSaveDataAt(v99Path, r99, &st99, &from99) && st99 == SAVE_LOAD_RESET_CORRUPT && from99 == 99u,
              "P1: Unsupported future save triggers SAVE_LOAD_RESET_CORRUPT notification");
        CHECK(GetFileAttributesA(v99Bak) != INVALID_FILE_ATTRIBUTES,
              "P1: Corrupt/future save is preserved as .bak instead of silently discarded");

        // Truncated save (< sizeof(SaveHeader)) backup
        char truncPath[MAX_PATH] = {}, truncBak[MAX_PATH] = {};
        std::snprintf(truncPath, sizeof(truncPath), "%s\\save_trunc.dat", baseDir);
        std::snprintf(truncBak, sizeof(truncBak), "%s.bak", truncPath);
        DeleteFileA(truncBak);
        FILE* fTrunc = std::fopen(truncPath, "wb");
        if (fTrunc) { std::fwrite("DIN", 1, 3, fTrunc); std::fclose(fTrunc); }
        SaveData rTrunc; SaveLoadStatus stTrunc = SAVE_LOAD_OK;
        CHECK(!PlatformFS::LoadSaveDataAt(truncPath, rTrunc, &stTrunc) && stTrunc == SAVE_LOAD_RESET_CORRUPT,
              "B-04: 3-byte truncated save reports SAVE_LOAD_RESET_CORRUPT");
        CHECK(GetFileAttributesA(truncBak) != INVALID_FILE_ATTRIBUTES,
              "B-04: 3-byte truncated save is preserved as .bak");

        // Asset resolution prefers exe directory over CWD
        char origCwd[MAX_PATH] = {};
        GetCurrentDirectoryA(MAX_PATH, origCwd);
        char decoyLvDir[MAX_PATH] = {}, decoyFile[MAX_PATH] = {};
        std::snprintf(decoyLvDir, sizeof(decoyLvDir), "%s\\levels", baseDir);
        CreateDirectoryA(decoyLvDir, nullptr);
        std::snprintf(decoyFile, sizeof(decoyFile), "%s\\level1.txt", decoyLvDir);
        FILE* fd = std::fopen(decoyFile, "wb");
        if (fd) { std::fputs("DECOY_CWD_LEVEL\n", fd); std::fclose(fd); }

        SetCurrentDirectoryA(baseDir);
        char resolvedP2[MAX_PATH] = {};
        bool okP2 = PlatformFS::ResolveAssetPath("levels/level1.txt", resolvedP2, sizeof(resolvedP2));
        SetCurrentDirectoryA(origCwd);
        CHECK(okP2 && _stricmp(resolvedP2, decoyFile) != 0,
              "P2: ResolveAssetPath prioritizes exe-relative levels over stale CWD decoy");

        // Atomic write cleanup and read-only target preservation
        char atomicPath[MAX_PATH] = {}, atomicTmpPat[MAX_PATH] = {};
        std::snprintf(atomicPath, sizeof(atomicPath), "%s\\atomic_save.dat", baseDir);
        std::snprintf(atomicTmpPat, sizeof(atomicTmpPat), "%s*.tmp", atomicPath);
        auto hasAnyAtomicTmp = [&]() -> bool {
            WIN32_FIND_DATAA fd = {};
            HANDLE hf = FindFirstFileA(atomicTmpPat, &fd);
            if (hf == INVALID_HANDLE_VALUE) return false;
            FindClose(hf);
            return true;
        };
        auto cleanAnyAtomicTmp = [&]() {
            WIN32_FIND_DATAA fd = {};
            HANDLE hf = FindFirstFileA(atomicTmpPat, &fd);
            if (hf != INVALID_HANDLE_VALUE) {
                do {
                    char p[MAX_PATH] = {};
                    std::snprintf(p, sizeof(p), "%s\\%s", baseDir, fd.cFileName);
                    DeleteFileA(p);
                } while (FindNextFileA(hf, &fd));
                FindClose(hf);
            }
        };
        SetFileAttributesA(atomicPath, FILE_ATTRIBUTE_NORMAL);
        DeleteFileA(atomicPath);
        cleanAnyAtomicTmp();

        SaveData a1; a1.SetDefaults(); a1.bestTicks[0][0] = 777u;
        CHECK(PlatformFS::WriteSaveDataAt(atomicPath, a1) && !hasAnyAtomicTmp(),
              "P3: Atomic write commits cleanly with zero leftover *.tmp file");

        SetFileAttributesA(atomicPath, FILE_ATTRIBUTE_READONLY);
        SaveData a2; a2.SetDefaults(); a2.bestTicks[0][0] = 9999u;
        bool roWrite = PlatformFS::WriteSaveDataAt(atomicPath, a2);
        SaveData aCheck;
        bool roRead = PlatformFS::LoadSaveDataAt(atomicPath, aCheck, nullptr, nullptr);
        SetFileAttributesA(atomicPath, FILE_ATTRIBUTE_NORMAL);
        CHECK(!roWrite && roRead && aCheck.bestTicks[0][0] == 777u && !hasAnyAtomicTmp(),
              "P3: Atomic write failure returns false (not silent) and preserves intact previous save");

        // Clean up temp test directory
        DeleteFileA(v1Path);
        DeleteFileA(v2Path);
        DeleteFileA(v99Path);
        DeleteFileA(v99Bak);
        DeleteFileA(truncPath);
        DeleteFileA(truncBak);
        DeleteFileA(decoyFile);
        DeleteFileA(atomicPath);
        cleanAnyAtomicTmp();
        RemoveDirectoryA(decoyLvDir);
        RemoveDirectoryA(baseDir);
    }
#endif

    // Bilingual i18n completeness + clean player-facing wording check
    {
        bool allValid = true;
        bool hasDevJargon = false;
        for (uint16_t id = 0; id < T_COUNT; ++id) {
            const char* zh = Tr(LANG_ZH, static_cast<TextId>(id));
            const char* en = Tr(LANG_EN, static_cast<TextId>(id));
            if (!zh || !zh[0] || !en || !en[0]) { allValid = false; break; }
            if (std::strstr(zh, "3-SAT") || std::strstr(zh, "马尔可夫") || std::strstr(zh, "子集和")) {
                hasDevJargon = true;
            }
        }
        CHECK(allValid, "Item 13: All bilingual ZH/EN i18n strings non-empty");
        CHECK(!hasDevJargon, "Player-facing ZH texts contain zero developer/CS jargon (3-SAT/Markov/Subset-Sum)");
    }

    // Inverted AntiGrav under TILE_ONEWAY planks + goal-door underside guard
    {
        // MakeTestArena has TILE_ONEWAY at row 7, cols 18..21 -> plankBottom = 117.0f
        PlayerState p;
        p.ResetAt(19 * 16.0f + 2.0f, 9 * 16.0f, -1, kRoles[2]);
        InputState idle; idle.UpdateFromHeld(0);
        for (int f = 0; f < 30; ++f) {
            p = StepPlayerPhysics(p, idle, kRoles[2], g_map, FIXED_DT).state;
        }
        const float expectedPlankBottom = 7.0f * 16.0f + 5.0f;
        CHECK(p.onGround && AbsF(p.pos.y - expectedPlankBottom) < 0.05f,
              "Inverted AntiGrav dino lands and stands solidly underneath TILE_ONEWAY plank");

        PlayerState fastP;
        fastP.ResetAt(19 * 16.0f + 2.0f, 7 * 16.0f + 8.0f, -1, kRoles[2]);
        fastP.vel.y = -420.0f;
        fastP = StepPlayerPhysics(fastP, idle, kRoles[2], g_map, FIXED_DT).state;
        CHECK(fastP.onGround && AbsF(fastP.pos.y - expectedPlankBottom) < 0.05f,
              "High-speed inverted AntiGrav dino does not tunnel through TILE_ONEWAY plank in 1 tick");

        PlayerState fastP2;
        fastP2.ResetAt(19 * 16.0f + 2.0f, 8 * 16.0f + 4.0f, -1, kRoles[2]);
        fastP2.vel.y = -420.0f;
        for (int f = 0; f < 4; ++f) {
            fastP2 = StepPlayerPhysics(fastP2, idle, kRoles[2], g_map, FIXED_DT).state;
        }
        CHECK(fastP2.onGround && AbsF(fastP2.pos.y - expectedPlankBottom) < 0.05f,
              "High-speed inverted AntiGrav dino approaching from further below stops cleanly under TILE_ONEWAY");

        // Jumping downward while inverted under TILE_ONEWAY passes cleanly downward
        InputState jumpIn; jumpIn.prevHeld = 0; jumpIn.UpdateFromHeld(1u << ACT_JUMP);
        PlayerState jumped = StepPlayerPhysics(p, jumpIn, kRoles[2], g_map, FIXED_DT).state;
        CHECK(!jumped.onGround && jumped.vel.y > 200.0f && jumped.pos.y > expectedPlankBottom,
              "Inverted AntiGrav dino jumps cleanly downward off TILE_ONEWAY underside");

        // Normal gravity (+1) jumping upward through TILE_ONEWAY still passes through freely
        PlayerState upP;
        upP.ResetAt(19 * 16.0f + 2.0f, 8 * 16.0f, 1, kRoles[0]);
        upP.vel.y = -320.0f;
        InputState holdJump; holdJump.prevHeld = (1u << ACT_JUMP); holdJump.UpdateFromHeld(1u << ACT_JUMP);
        for (int f = 0; f < 10; ++f) {
            upP = StepPlayerPhysics(upP, holdJump, kRoles[0], g_map, FIXED_DT).state;
        }
        CHECK(upP.pos.y < 7.0f * 16.0f - 8.0f,
              "Normal gravity dino still jumps freely upward through TILE_ONEWAY");

        static TileMap s_checkMap;
        static EntityPool s_checkPool;
        CHECK(LoadResolvedLevel("levels/level1.txt", s_checkMap, s_checkPool, 1337u), "Loaded Level 1 for goal underside guard test");
        int goalTx = -1, goalTy = -1;
        for (int ty = 0; ty < s_checkMap.height && goalTx < 0; ++ty) {
            for (int tx = 0; tx < s_checkMap.width; ++tx) {
                if (s_checkMap.GetBase(tx, ty) == TILE_SECRET_GOAL) { goalTx = tx; goalTy = ty; break; }
            }
        }
        CHECK(goalTx >= 0 && s_checkMap.IsOneWay(goalTx, goalTy + 1),
              "Level 1 secret goal 'Y' rests on a TILE_ONEWAY platform");
        if (goalTx >= 0) {
            PlayerState underP;
            underP.ResetAt(goalTx * 16.0f + 2.0f, (goalTy + 1) * 16.0f + 5.0f, -1, kRoles[2]);
            underP.onGround = true;
            CHECK(!CanTriggerGoalTile(underP, kRoles[2].abil, s_checkMap, goalTx, goalTy),
                  "Inverted AntiGrav standing underneath platform CANNOT trigger upper secret-goal door");

            // Even grazing right up to the platform seam from below is blocked
            PlayerState grazeP = underP;
            grazeP.prevPos.y = (goalTy + 1) * 16.0f + 5.0f;
            grazeP.pos.y = (goalTy + 1) * 16.0f - 1.0f;
            CHECK(!CanTriggerGoalTile(grazeP, kRoles[2].abil, s_checkMap, goalTx, goalTy),
                  "Inverted AntiGrav grazing platform seam from below CANNOT trigger upper secret-goal door");

            // Standing on the upper surface inside the doorway triggers normally
            PlayerState topP;
            topP.ResetAt(goalTx * 16.0f + 2.0f, (goalTy + 1) * 16.0f - 14.0f, 1, kRoles[2]);
            topP.onGround = true;
            CHECK(CanTriggerGoalTile(topP, kRoles[2].abil, s_checkMap, goalTx, goalTy),
                  "Dino standing on platform upper surface inside secret-goal doorway triggers normally");
        }

        // Signpost hysteresis check (Level 6 Boss Arena)
        CHECK(LoadResolvedLevel("levels/level6_boss.txt", s_checkMap, s_checkPool, 1337u), "Loaded Level 6 for signpost check");
        if (s_checkMap.signCount > 0) {
            float sx = s_checkMap.signs[0].tx * 16.0f + 8.0f;
            float sy = s_checkMap.signs[0].ty * 16.0f + 8.0f;
            int idx = s_checkMap.FindNearbySign(sx + 20.0f, sy, -1);
            CHECK(idx == 9, "Level 6 signpost detected on approach");
            CHECK(s_checkMap.FindNearbySign(sx + 28.0f, sy, idx) == 9, "Signpost hysteresis prevents boundary flicker");
            CHECK(s_checkMap.FindNearbySign(sx + 34.0f, sy, idx) == -1, "Walking away dismisses signpost cleanly");
        }
    }

    // Water-reset for non-divers
    {
        PlayerState p; p.ResetAt(14 * 16.0f, 13 * 16.0f, 1, kRoles[0]);
        InputState idle; idle.UpdateFromHeld(0);
        CHECK(StepPlayerPhysics(p, idle, kRoles[0], g_map, FIXED_DT).events.hitWaterReset,
              "Classic entering water triggers reset to checkpoint");
    }

    // Diver hydro-boost
    {
        auto measureSwimVx = [&](bool holdRun) -> float {
            PlayerState p; p.ResetAt(13 * 16.0f, 13 * 16.0f, 1, kRoles[1]);
            InputState in;
            for (int i = 0; i < 30; ++i) {
                uint16_t mask = (1u << ACT_RIGHT) | (holdRun ? (1u << ACT_RUN) : 0u);
                in.UpdateFromHeld(mask);
                p = StepPlayerPhysics(p, in, kRoles[1], g_map, FIXED_DT).state;
            }
            return p.vel.x;
        };
        float normalVx = measureSwimVx(false);
        float boostVx  = measureSwimVx(true);
        CHECK(boostVx > normalVx + 50.0f, "Diver hydro-boost significantly faster underwater");
    }

    // AntiGrav anytime flip
    {
        PlayerState p; p.ResetAt(6 * 16.0f, 6 * 16.0f, 1, kRoles[2]);
        p.onGround = false;
        InputState inFlip; inFlip.UpdateFromHeld(1u << ACT_FLIP);
        auto r = StepPlayerPhysics(p, inFlip, kRoles[2], g_map, FIXED_DT);
        CHECK(r.events.didFlip && r.state.gravDir == -1, "AntiGrav flips gravity mid-air anytime");
    }

    // Weapon 1.0s cooldown + warning
    {
        PlayerState p; p.ResetAt(48.0f, 11 * 16.0f + 2.0f, 1, kRoles[0]);
        p.hasWeapon = true;
        InputState fire; fire.UpdateFromHeld(1u << ACT_SHOOT);
        auto r1 = StepPlayerPhysics(p, fire, kRoles[0], g_map, FIXED_DT);
        CHECK(r1.events.didShoot && r1.state.weaponCooldown >= 0.98f, "Weapon fires with 1.0s cooldown");
        p = r1.state;
        InputState rel; rel.UpdateFromHeld(0);
        for (int i = 0; i < 6; ++i) p = StepPlayerPhysics(p, rel, kRoles[0], g_map, FIXED_DT).state;
        InputState fire2; fire2.prevHeld = 0; fire2.UpdateFromHeld(1u << ACT_SHOOT);
        auto r2 = StepPlayerPhysics(p, fire2, kRoles[0], g_map, FIXED_DT);
        CHECK(!r2.events.didShoot && r2.events.didShootCooldownWarn, "Spamming weapon triggers cooldown warning");
    }

    // Reversed spike floors
    CHECK(g_map.IsLethalSpike(24, 10, +1) && g_map.IsSolidFor(24, 10, kRoles[2].abil, +1), "Up-spike A has top hazard upright & solid back/sides");
    CHECK(!g_map.IsLethalSpike(24, 10, -1) && g_map.IsSolidFor(24, 10, kRoles[2].abil, -1), "Up-spike A safe floor inverted");
    CHECK(!g_map.IsLethalSpike(25, 10, +1) && g_map.IsSolidFor(25, 10, kRoles[0].abil, +1), "Down-spike V safe floor upright");
    CHECK(g_map.IsLethalSpike(25, 10, -1) && g_map.IsSolidFor(25, 10, kRoles[2].abil, -1), "Down-spike V has bottom hazard inverted & solid back/sides");

    // 3-SAT & Subset-Sum & Flood Raft & Delay Pad
    CHECK(!g_map.Is3SatSatisfied(), "3-SAT starts unsatisfied");
    g_map.TriggerTileAction(17, 9, kRoles[0].abil, 1, true);
    g_map.TriggerTileAction(19, 9, kRoles[0].abil, 1, true);
    CHECK(g_map.Is3SatSatisfied() && g_map.puzzleSolved, "3-SAT uniquely solved by X1=1,X2=0,X3=1");

    g_map.puzzleMode = PUZ_SUBSET_SUM;
    g_map.satMask = (1u << 1) | (1u << 4);
    CHECK(g_map.CurrentSubsetSum() == 13, "Subset-Sum {4,9} == 13");
    g_map.satMask = (1u << 0) | (1u << 1) | (1u << 3);
    CHECK(g_map.CurrentSubsetSum() == 13, "Subset-Sum {2,4,7} == 13");

    g_map.TriggerTileAction(22, 11, kRoles[0].abil, 1, true);
    CHECK(g_map.floodActive, "Valve floods chamber");

    // TILE_FLOOD_ZONE water semantics in Level 4 (INIT_FLOOD: 1)
    {
        CHECK(LoadResolvedLevel("levels/level4.txt", g_map, g_pool, 1337u), "P1-4: Loaded Level 4 (INIT_FLOOD: 1)");
        CHECK(g_map.initFlooded && g_map.floodActive, "P1-4: Level 4 starts with floodActive == true");
        CHECK(g_map.GetBase(18, 14) == TILE_FLOOD_ZONE, "P1-4: Verified (18,14) is TILE_FLOOD_ZONE");
        CHECK(g_map.IsWater(18, 14, kRoles[0].abil), "P1-4: Flooded TILE_FLOOD_ZONE is water for Classic");
        PlayerState cl; cl.ResetAt(18 * 16.0f + 2.0f, 14 * 16.0f + 1.0f, 1, kRoles[0]);
        InputState idle; idle.UpdateFromHeld(0);
        CHECK(StepPlayerPhysics(cl, idle, kRoles[0], g_map, FIXED_DT).events.hitWaterReset,
              "P1-4: Classic entering flooded TILE_FLOOD_ZONE triggers hitWaterReset");
        PlayerState dv; dv.ResetAt(18 * 16.0f + 2.0f, 14 * 16.0f + 1.0f, 1, kRoles[1]);
        auto dvRes = StepPlayerPhysics(dv, idle, kRoles[1], g_map, FIXED_DT);
        CHECK(dvRes.state.inWater && !dvRes.events.hitWaterReset,
              "P1-4: Diver swims safely in flooded TILE_FLOOD_ZONE");
        CHECK(g_map.GetBase(12, 10) == TILE_VALVE, "P1-4: Verified (12,10) is TILE_VALVE in Level 4");
        g_map.TriggerTileAction(12, 10, kRoles[0].abil, 1, false);
        CHECK(!g_map.floodActive && !g_map.IsWater(18, 14, kRoles[0].abil),
              "P1-4: Draining valve turns TILE_FLOOD_ZONE back into dry space");
        bool anyResidualWater = false;
        for (int ty = 13; ty <= 17; ++ty) {
            for (int tx = 15; tx <= 38; ++tx) {
                if (g_map.IsWater(tx, ty, kRoles[0].abil) || g_map.IsWater(tx, ty, kRoles[1].abil)) {
                    anyResidualWater = true;
                }
            }
        }
        CHECK(!anyResidualWater, "L4-Drain: First pool has ZERO residual water tiles after draining valve (no stray bubble)");
    }

    // Level 1-3 regressions (Crystal Q vs Gate D, L2 submerged plank water, L3 goal approach)
    {
        CHECK(LoadResolvedLevel("levels/level1.txt", g_map, g_pool, 1337u), "L1-Crystal: Loaded Level 1");
        CHECK(g_map.GetBase(21, 13) == TILE_SWITCH_FLOOR && g_map.GetBase(23, 13) == TILE_SHOOT_TARGET &&
              g_map.GetBase(24, 13) == TILE_GATE && g_map.GetBase(24, 15) == TILE_GATE,
              "L1-Crystal: Verified S(21,13), Q(23,13), Gate D(24,13..15)");
        CHECK(!g_map.currentsReversed && g_map.IsSolidFor(24, 13, kRoles[0].abil, 1), "L1-Crystal: Gate D starts locked");
        int qRes = g_map.TriggerTileAction(23, 13, kRoles[0].abil, 1, false);
        CHECK(qRes == 8 && g_map.currentsReversed &&
              g_map.IsSolidFor(24, 13, kRoles[0].abil, 1) && g_map.IsSolidFor(24, 14, kRoles[0].abil, 1) &&
              g_map.IsSolidFor(24, 15, kRoles[0].abil, 1),
              "L1-Crystal: Bonking crystal Q reverses currents without accidentally opening Gate D");
        g_map.TriggerTileAction(23, 13, kRoles[0].abil, 1, true);
        CHECK(!g_map.currentsReversed && g_map.IsSolidFor(24, 15, kRoles[0].abil, 1),
              "L1-Crystal: Shooting crystal Q also never opens Gate D");
        int sRes = g_map.TriggerTileAction(21, 13, kRoles[0].abil, 1, false);
        CHECK(sRes == 3 && !g_map.IsSolidFor(24, 13, kRoles[0].abil, 1) && !g_map.IsSolidFor(24, 15, kRoles[0].abil, 1),
              "L1-Crystal: Only Gate Switch S opens Gate D");

        CHECK(LoadResolvedLevel("levels/level2.txt", g_map, g_pool, 1337u), "L2-FloodPlank: Loaded Level 2");
        CHECK(g_map.GetBase(91, 8) == TILE_VALVE, "L2-FloodPlank: Verified flood valve at (91, 8)");
        g_map.TriggerTileAction(91, 8, kRoles[0].abil, 1, false);
        CHECK(g_map.floodActive, "L2-FloodPlank: Valve activates flood basin");
        bool all6Submerged = true;
        for (int tx = 106; tx <= 111; ++tx) {
            if (g_map.GetBase(tx, 11) != TILE_ONEWAY || !g_map.IsSubmergedOneway(tx, 11) ||
                !g_map.IsWater(tx, 11, kRoles[1].abil) || !g_map.IsWater(tx, 11, kRoles[0].abil)) {
                all6Submerged = false;
            }
        }
        CHECK(all6Submerged, "L2-FloodPlank: All 6 tiles (106..111, y=11) under wooden plank are continuously flooded");
        CHECK(!g_map.IsSubmergedOneway(18, 11) && !g_map.IsWater(18, 11, kRoles[0].abil),
              "L2-FloodPlank: Dry bridge above water (18, 11) stays dry");
        // Verify rendered water pixels underneath middle 4 plank tiles (107..110) match adjacent flooded water (105)
        g_renderer.Init(); g_ui.Clear(); g_grid.Init(); g_parts.Clear();
        g_grid.Rebuild(g_pool);
        PlayerState l2p; l2p.ResetAt(96 * 16.0f, 10 * 16.0f, 1, kRoles[0]);
        Camera l2cam; l2cam.SnapTo({108 * 16.0f, 11 * 16.0f}, g_map);
        HudInfo l2hud; l2hud.lang = LANG_ZH; RenderStats l2rs;
        g_renderer.DrawWorld(g_map, l2p, kRoles[0], g_pool, g_grid, g_parts, nullptr, l2cam.pos, 1.0f, 0, l2hud, l2rs, &g_ui);
        int camX = static_cast<int>(l2cam.pos.x);
        int camY = static_cast<int>(l2cam.pos.y);
        int sampleY = 11 * 16 + 10 - camY; // Below 4px plank inside row y=11
        int refX    = 105 * 16 + 8 - camX;
        uint32_t refWaterPx = g_renderer.Framebuffer()[sampleY * LOGIC_W + refX];
        bool renderWaterContinuous = true;
        for (int tx = 106; tx <= 111; ++tx) {
            int sx = tx * 16 + 8 - camX;
            if (g_renderer.Framebuffer()[sampleY * LOGIC_W + sx] != refWaterPx) {
                renderWaterContinuous = false;
            }
        }
        CHECK(renderWaterContinuous, "L2-FloodPlank: Rendered water below all 6 plank tiles (incl. middle 4) is unbroken");

        CHECK(LoadResolvedLevel("levels/level3.txt", g_map, g_pool, 1337u), "L3-GoalSafe: Loaded Level 3");
        bool spikeBeforeGoal = false;
        for (int ty = 13; ty <= 16; ++ty) {
            for (int tx = 141; tx <= 158; ++tx) {
                uint8_t b = g_map.GetBase(tx, ty);
                if (b == TILE_SPIKE_UP || b == TILE_SPIKE_DOWN) spikeBeforeGoal = true;
            }
        }
        CHECK(!spikeBeforeGoal && g_map.GetBase(155, 15) == TILE_GOAL,
              "L3-GoalSafe: Final platform before exit door X has zero spikes");
    }

    // Role-switch cooldown and gating
    {
        MakeTestArena(g_map);
        g_map.SetBaseTile(10, 11, TILE_WATER_GRATE);
        PlayerState p;
        p.ResetAt(4 * 16.0f, 11 * 16.0f + 2.0f, 1, kRoles[0]);
        p.onGround = true; p.inWater = false; p.gravDir = 1;
        CHECK(EvaluateRoleSwap(p, g_map, 0, 1, 0.0f) == SWAP_OK,
              "P2-1: Grounded dry upright swap with 0 cooldown succeeds");
        CHECK(EvaluateRoleSwap(p, g_map, 0, 1, 0.8f) == SWAP_DENY_COOLDOWN,
              "P2-1: Swap rejected during 1.5s cooldown");
        p.onGround = false;
        CHECK(EvaluateRoleSwap(p, g_map, 0, 2, 0.0f) == SWAP_DENY_MIDAIR,
              "P2-1: Mid-air swap rejected to prevent jump-swap role-gate bypass");
        p.onGround = true; p.gravDir = -1;
        CHECK(EvaluateRoleSwap(p, g_map, 2, 0, 0.0f) == SWAP_DENY_INVERTED_GRAV &&
              EvaluateRoleSwap(p, g_map, 2, 1, 0.0f) == SWAP_DENY_INVERTED_GRAV,
              "P2-1: Inverted gravity refuses swap to non-AntiGrav (never silently resets gravDir!)");
        p.gravDir = 1; p.inWater = true;
        CHECK(EvaluateRoleSwap(p, g_map, 1, 0, 0.0f) == SWAP_DENY_IN_WATER,
              "P2-1: Underwater swap out of Diver rejected");
        p.inWater = false; p.pos = {10 * 16.0f + 1.0f, 11 * 16.0f + 1.0f};
        CHECK(EvaluateRoleSwap(p, g_map, 1, 0, 0.0f) == SWAP_DENY_IN_WATER,
              "P2-1: Swap out of Diver rejected inside TILE_WATER_GRATE");
    }

    // Platform abstraction and Exclusive Fullscreen preset
    {
        IPlatform& plat = GetDefaultPlatform();
        CHECK(plat.GetPresenterName() != nullptr && plat.GetPresenterName()[0] != '\0',
              "P3-6: Cross-platform IPlatform singleton exposes pluggable presenter metadata");
        SaveData exSave; exSave.SetDefaults();
        exSave.displayMode = DISP_1080P_EXCLUSIVE;
        exSave.Sanitize();
        CHECK(exSave.displayMode == DISP_1080P_EXCLUSIVE,
              "P3-6: DISP_1080P_EXCLUSIVE display mode preserved through SaveData::Sanitize");
        char resPath[260] = {};
        CHECK(PlatformFS::ResolveAssetPath("levels/level1.txt", resPath, sizeof(resPath)),
              "P3-6: PlatformFS::ResolveAssetPath resolves assets via portable facade");
    }
}

static void TestBoss8MovesWaterHitsAndPhases() {
    std::printf("[Test] Bug #5 (Boss Attacks Underwater), Move 7/8, 3-Phase Terrain Shifts...\n");
    CHECK(LoadResolvedLevel("levels/level6_boss.txt", g_map, g_pool, 1337u), "Loaded 30x17 Boss arena");
    BossState boss;
    boss.Reset(20.0f * 16.0f, 8.0f * 16.0f, g_map);
    CHECK(boss.waterLineY > boss.floorY, "Bug #5: Boss detects BOTH floorY AND deeper waterLineY accurately");

    // Depth charge underwater travel
    PlayerState diver;
    diver.ResetAt(14.0f * 16.0f, 13.0f * 16.0f, 1, kRoles[1]);
    diver.inWater = true;
    boss.phase = BPHASE_EXECUTE;
    boss.currentMove = BM_DEPTH_CHARGE;
    boss.moveFired = false;
    boss.phaseTimer = 0.35f;
    boss.predictedTarget = {diver.pos.x + 6.0f, diver.pos.y + 7.0f};
    InputState idle; idle.UpdateFromHeld(0);
    SeededRng rng; rng.Seed(42u);
    StepBossAI(boss, diver, idle, kRoles[1], g_map, g_pool, rng, FIXED_DT);

    bool depthInWater = false;
    for (int f = 0; f < 30; ++f) {
        StepEntitiesPhysics(g_pool, g_map, FIXED_DT);
        for (uint16_t i = 0; i < g_pool.activeCount; ++i) {
            uint16_t id = g_pool.denseList[i];
            if (g_pool.kind[id] == ENT_BOSS_SHOT && (g_pool.flags[id] & EFLAG_BOSS_DEPTH) &&
                g_pool.posY[id] >= boss.waterLineY + 8.0f) {
                depthInWater = true;
            }
        }
    }
    CHECK(depthInWater, "Bug #5: Boss depth charges genuinely travel inside underwater pool without dying on bridge");

    // Verify Move 7 (Summon underwater puffer when player is diving) & Move 8 (Barrier lockdown)
    boss.phase = BPHASE_EXECUTE; boss.currentMove = BM_SUMMON_MINIONS; boss.moveFired = false;
    StepBossAI(boss, diver, idle, kRoles[1], g_map, g_pool, rng, FIXED_DT);
    bool hasSwimmer = false;
    for (uint16_t i = 0; i < g_pool.activeCount; ++i) {
        if (g_pool.kind[g_pool.denseList[i]] == ENT_SWIMMER) hasSwimmer = true;
    }
    CHECK(hasSwimmer, "Item 8: Boss Move 7 summons underwater swimmer when Diver is underwater");

    boss.phase = BPHASE_EXECUTE; boss.currentMove = BM_ARENA_LOCKDOWN; boss.moveFired = false;
    StepBossAI(boss, diver, idle, kRoles[1], g_map, g_pool, rng, FIXED_DT);
    bool hasBarrier = false;
    for (uint16_t i = 0; i < g_pool.activeCount; ++i) {
        uint16_t id = g_pool.denseList[i];
        if (g_pool.kind[id] == ENT_BOSS_SHOT && (g_pool.flags[id] & EFLAG_BOSS_BARRIER)) hasBarrier = true;
    }
    CHECK(hasBarrier, "Item 8: Boss Move 8 deploys lane-blocking energy barrier");

    // Phase 2 & Phase 3 terrain shifts
    uint32_t vBefore = g_map.visualVersion;
    boss.hp = (boss.maxHp * 2) / 3;
    BossEvents ev2 = StepBossAI(boss, diver, idle, kRoles[1], g_map, g_pool, rng, FIXED_DT);
    CHECK(ev2.didShiftPhase2 && boss.arenaPhase == 2 && g_map.visualVersion > vBefore,
          "Item 6: Boss arena shifts terrain cleanly at Phase 2 (<=66% HP)");

    uint32_t v2 = g_map.visualVersion;
    boss.hp = boss.maxHp / 3;
    BossEvents ev3 = StepBossAI(boss, diver, idle, kRoles[1], g_map, g_pool, rng, FIXED_DT);
    CHECK(ev3.didShiftPhase3 && boss.arenaPhase == 3 && g_map.visualVersion > v2,
          "Item 6: Boss arena shifts terrain cleanly at Phase 3 (<=33% HP)");

    // Markov learning check
    for (int i = 0; i < 12; ++i) { UpdateBossMarkov(boss, PA_RIGHT); UpdateBossMarkov(boss, PA_JUMP); }
    UpdateBossMarkov(boss, PA_RIGHT);
    CHECK(boss.predNextAct == PA_JUMP && boss.predNextProb > 0.35f, "Markov Chain learns RIGHT -> JUMP transition");

    // Hybrid Conv + 16-dim Micro-GRU + Positioning/Dodge + 12-Beat Rollout AI verification
    {
        CHECK(sizeof(BossNetQuantized) < 4096 && sizeof(BossState) < 640,
              "Hybrid BossNet (<4 KB .rodata) and BossState (<640 B) stay compact");
        LoadResolvedLevel("levels/level6_boss.txt", g_map, g_pool, 1337u);
        BossState hb;
        hb.Reset(19.0f * 16.0f, 8.0f * 16.0f, g_map, BOSS_AI_HYBRID_NN);
        hb.pos.y = hb.floorY - hb.h;
        PlayerState dryP;
        dryP.ResetAt(12.0f * 16.0f, hb.floorY - 14.0f, 1, kRoles[0]);
        dryP.onGround = true;
        // 1) Local 9x7x4 Depthwise-Separable Conv detects arena structure & incoming fireball threat
        g_pool.Clear();
        g_pool.Spawn(ENT_PLAYER_SHOT, hb.pos.x - 42.0f, hb.pos.y + 18.0f, 8.0f, 8.0f, +255.0f, 0.0f);
        float cFeat[8] = {}; Vec2 thDelta{}; bool thLow = false, hasTh = false;
        ComputeBossLocalConv(hb, dryP, g_map, g_pool, kDefaultBossNet, cFeat, thDelta, thLow, hasTh);
        bool convNonZero = false;
        for (int i = 0; i < 8; ++i) if (AbsF(cFeat[i]) > 1e-4f) convNonZero = true;
        CHECK(convNonZero && hasTh && thLow, "Hybrid 9x7 Conv extracts spatial features and detects incoming low fireball");

        // 2) 12-beat rollout penalizes empty-water depth mines against a dry bridge target vs shockwave/anti-air
        g_pool.Clear();
        float rDepthDry = EvaluateBossCandidateRollout12(hb, dryP, kRoles[0], g_map, g_pool, kDefaultBossNet,
                                                         BM_DEPTH_CHARGE, {dryP.pos.x + 6.0f, dryP.pos.y + 7.0f});
        float rArcDry   = EvaluateBossCandidateRollout12(hb, dryP, kRoles[0], g_map, g_pool, kDefaultBossNet,
                                                         BM_ANTI_AIR_ARC, {dryP.pos.x + 6.0f, dryP.pos.y + 7.0f});
        float rDepthWtr = EvaluateBossCandidateRollout12(hb, diver, kRoles[1], g_map, g_pool, kDefaultBossNet,
                                                         BM_DEPTH_CHARGE, {diver.pos.x + 6.0f, diver.pos.y + 7.0f});
        CHECK(rArcDry > rDepthDry && rDepthWtr > rDepthDry,
              "Hybrid 12-beat rollout favors aimed attacks on dry bridge and depth charges underwater");

        // 3) Step Hybrid Boss through full IDLE -> 12-beat decision -> TELEGRAPH with ZERO heap allocations
        AllocStats::ResetMax();
        AllocStats::BeginFrame();
        hb.phaseTimer = 0.05f;
        for (int f = 0; f < 16; ++f) {
            StepBossAI(hb, dryP, idle, kRoles[0], g_map, g_pool, rng, FIXED_DT);
        }
        uint64_t hybAllocs = AllocStats::EndFrame();
        bool gruActive = false;
        for (int i = 0; i < BossNetQuantized::GRU_H; ++i) if (AbsF(hb.gruH[i]) > 1e-4f) gruActive = true;
        CHECK(hybAllocs == 0 && gruActive && hb.totalMovesUsed >= 1,
              "Hybrid Conv+GRU+12-Beat Boss updates GRU memory & selects moves with 0 heap allocs");

        // Move feedback window enforcement
        CHECK(hb.lastScoredMove < BM_COUNT, "R2-39: Hybrid Boss sets valid lastScoredMove after move selection");
        if (hb.lastScoredMove < BM_COUNT) {
            hb.moveEvalTimer = 1.0f;
            float beforeEma = hb.moveHitEma[hb.lastScoredMove];
            NotifyBossMoveHit(hb, 1.0f);
            float afterEma = hb.moveHitEma[hb.lastScoredMove];
            CHECK(afterEma > beforeEma, "NotifyBossMoveHit boosts online moveHitEma inside active moveEvalTimer window");
            hb.moveEvalTimer = 0.0f;
            NotifyBossMoveHit(hb, 1.0f);
            CHECK(hb.moveHitEma[hb.lastScoredMove] == afterEma,
                  "R2-02: NotifyBossMoveHit ignores stale hits once moveEvalTimer expires");
        }

        // 42-HP Boss, Phase 2/3 3-bolt fan, and Phase 3 combo chaining
        CHECK(hb.maxHp == 42, "Upgraded Boss starts with maxHp == 42");
        g_pool.Clear();
        hb.hp = 20; hb.arenaPhase = 2;
        hb.phase = BPHASE_EXECUTE; hb.currentMove = BM_ANTI_AIR_ARC; hb.moveFired = false; hb.phaseTimer = 0.30f;
        hb.predictedTarget = {dryP.pos.x + 6.0f, dryP.pos.y + 7.0f};
        StepBossAI(hb, dryP, idle, kRoles[0], g_map, g_pool, rng, FIXED_DT);
        int fanBolts = 0;
        for (uint16_t i = 0; i < g_pool.activeCount; ++i) {
            if (g_pool.kind[g_pool.denseList[i]] == ENT_BOSS_SHOT) ++fanBolts;
        }
        CHECK(fanBolts == 3, "Phase 2/3 BM_ANTI_AIR_ARC fires 3-bolt fan spread (main + +-16 deg)");

        hb.hp = 10; hb.arenaPhase = 3; hb.comboStep = 0;
        hb.queuedComboMove = BM_SHOCKWAVE;
        hb.phase = BPHASE_EXECUTE; hb.currentMove = BM_ARENA_LOCKDOWN; hb.moveFired = true; hb.phaseTimer = 0.005f;
        StepBossAI(hb, dryP, idle, kRoles[0], g_map, g_pool, rng, FIXED_DT);
        CHECK(hb.comboStep == 1 && hb.phase == BPHASE_TELEGRAPH && hb.phaseTimer <= 0.23f && hb.currentMove == BM_SHOCKWAVE,
              "Phase 3 chains guaranteed 2nd combo move via 0.22s short telegraph without Recover");

        Vec2 cAim2{}; int8_t cLG2 = 1;
        float comboVal = EvaluateBossComboRollout12(hb, dryP, kRoles[2], g_map, g_pool, kDefaultBossNet,
                                                    BM_ARENA_LOCKDOWN, {dryP.pos.x + 6.0f, hb.ceilingY + 14.0f}, -1,
                                                    BM_ANTI_AIR_ARC, cAim2, cLG2);
        CHECK(comboVal > -100.0f && cAim2.x > 0.0f, "Phase 3 joint 12-beat combo rollout evaluates Move1+Move2 pairs");
    }
}

static void TestZeroAllocPerfAndStaticRam() {
    std::printf("[Test] FR-24 & Low-Spec Perf: 480x270 (1080p 4x), 0 Allocs/Frame, <1 MB Static RAM...\n");
    MakeTestArena(g_map);
    g_renderer.Init(); g_ui.Clear(); g_grid.Init(); g_parts.Clear(); g_pool.Clear();

    for (int i = 0; i < MAX_ENTITIES; ++i) {
        g_pool.Spawn((i & 1) ? ENT_FLYER : ENT_WALKER,
                     static_cast<float>((2 + (i % 34)) * 16),
                     static_cast<float>((2 + ((i / 34) % 7)) * 16), 14.0f, 12.0f, 40.0f);
    }

    PlayerState player; player.ResetAt(48.0f, 10 * 16.0f, 1, kRoles[0]);
    Camera cam; cam.SnapTo({player.pos.x, player.pos.y}, g_map);
    HudInfo hud; hud.lang = LANG_ZH; RenderStats rstats; InputState in;

    g_grid.Rebuild(g_pool);
    g_renderer.DrawWorld(g_map, player, kRoles[0], g_pool, g_grid, g_parts, nullptr, cam.pos, 0.5f, 0, hud, rstats, &g_ui);

    AllocStats::ResetMax();
    auto t0 = std::chrono::high_resolution_clock::now();
    for (int f = 0; f < 300; ++f) {
        AllocStats::BeginFrame();
        g_ui.Clear();
        in.UpdateFromHeld(0);
        player = StepPlayerPhysics(player, in, kRoles[0], g_map, FIXED_DT).state;
        StepEntitiesPhysics(g_pool, g_map, FIXED_DT);
        g_grid.Rebuild(g_pool);
        g_parts.Update(FIXED_DT);
        cam.Update({player.pos.x + 6, player.pos.y + 7}, player.facing, false, g_map, FIXED_DT);
        g_renderer.DrawWorld(g_map, player, kRoles[0], g_pool, g_grid, g_parts, nullptr, cam.pos, 0.5f, static_cast<uint32_t>(f + 1), hud, rstats, &g_ui);
        if (AllocStats::EndFrame() > 0) break;
    }
    auto t1 = std::chrono::high_resolution_clock::now();
    double avgMs = std::chrono::duration<double, std::milli>(t1 - t0).count() / 300.0;
    size_t staticBytes = sizeof(TileMap) + sizeof(EntityPool) + sizeof(SpatialGrid) +
                         sizeof(ParticlePool) + sizeof(Renderer) + sizeof(UiOverlay) +
                         sizeof(PlayerState) + sizeof(BossState) + sizeof(ReplayRecord);

    std::printf("  512-Entity + 480x270 (1080p 4x) Render avg frame: %.3f ms (%.0f FPS headroom)\n", avgMs, 1000.0 / MaxVal(0.001, avgMs));
    std::printf("  Total Static RAM (incl. RGB565 cache + UiOverlay + Boss AI + Replay): %.1f KB (< 1 MB!)\n", staticBytes / 1024.0);
    std::printf("  Max Heap Allocs Per Frame (FR-24): %llu\n", static_cast<unsigned long long>(AllocStats::maxFrameAllocs));

    CHECK(AllocStats::maxFrameAllocs == 0, "FR-24: Strictly ZERO heap allocs per frame");
    CHECK(avgMs < 8.0, "Low-spec frame time budget well under 16.67 ms");
    CHECK(staticBytes < 1024 * 1024, "Entire engine + dynamic renderer + UiOverlay + Boss AI under 1 MB static RAM");

    // Dynamic Aspect-Ratio Render Distance Verification (21:9 ultrawide 640x270 + 16:10 480x300 + Boss Arena centering)
    {
        LoadResolvedLevel("levels/level1.txt", g_map, g_pool, 1337u);
        g_grid.Rebuild(g_pool);
        g_renderer.SetViewport(640, 270);
        Camera wideCam; wideCam.SetViewport(640, 270);
        wideCam.SnapTo({80.0f, 200.0f}, g_map);
        CHECK(g_renderer.ViewW() == 640 && g_renderer.ViewH() == 270, "Dynamic viewport expands to 640x270 for 21:9 ultrawide");
        CHECK(wideCam.pos.x == 0.0f && wideCam.deadX == (640.0f - wideCam.deadW) * 0.5f,
              "21:9 camera clamps left edge cleanly and keeps deadzone centered");
        wideCam.SnapTo({2500.0f, 200.0f}, g_map);
        CHECK(AbsF(wideCam.pos.x - (g_map.width * 16.0f - 640.0f)) < 0.01f,
              "21:9 camera clamps right edge cleanly without void");

        AllocStats::ResetMax();
        AllocStats::BeginFrame();
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, player, kRoles[0], g_pool, g_grid, g_parts, nullptr, wideCam.pos, 1.0f, 10, hud, rstats, &g_ui);
        uint64_t wideAllocs = AllocStats::EndFrame();
        CHECK(wideAllocs == 0, "21:9 ultrawide 640x270 rendering performs 0 heap allocations");

        // Boss Arena (480px wide) centered on 640x270 ultrawide with stone fortress walls outside [0..480)
        LoadResolvedLevel("levels/level6_boss.txt", g_map, g_pool, 1337u);
        g_grid.Rebuild(g_pool);
        wideCam.SnapTo({240.0f, 135.0f}, g_map);
        CHECK(AbsF(wideCam.pos.x - (-80.0f)) < 0.01f, "Narrow 30-tile Boss Arena centers cleanly on 640x270 ultrawide");
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, player, kRoles[0], g_pool, g_grid, g_parts, nullptr, wideCam.pos, 1.0f, 11, hud, rstats, &g_ui);
        CHECK(g_renderer.Framebuffer()[100 * 640 + 8] != 0u && g_renderer.Framebuffer()[100 * 640 + 632] != 0u,
              "Boss Arena outer stone fortress walls fill both ultrawide sides cleanly");

        // 16:10 taller display (480x300)
        g_renderer.SetViewport(480, 300);
        Camera tallCam; tallCam.SetViewport(480, 300);
        CHECK(g_renderer.ViewW() == 480 && g_renderer.ViewH() == 300 && tallCam.deadY == (300.0f - tallCam.deadH) * 0.5f,
              "Dynamic viewport expands vertically to 480x300 for 16:10 displays");
        g_renderer.SetViewport(LOGIC_W, LOGIC_H);
    }
}

static bool Dump1080pVisualSnapshots(const char* dir) {
    if (!dir || !dir[0]) return false;
    char p[520];
    bool allOk = true;
    g_renderer.Init(); g_ui.Clear(); g_grid.Init(); g_parts.Clear();
    HudInfo hud; hud.lang = LANG_ZH; RenderStats rs; rs.fps = 60.0f;

    // 1. Level 1 Chinese Tutorial Signpost + Auto-Fit Banner at true 1920x1080!
    if (LoadResolvedLevel("levels/level1.txt", g_map, g_pool, 1337u)) {
        g_grid.Rebuild(g_pool);
        PlayerState pl; pl.ResetAt(5 * 16.0f + 2.0f, 15 * 16.0f + 2.0f, 1, kRoles[0]);
        pl.tailPhase = 12;
        Camera cam; cam.SnapTo({pl.pos.x + 80.0f, pl.pos.y - 30.0f}, g_map);
        hud.levelIdx = 0; hud.roleIdx = 0; hud.gemsTotal = g_map.totalGems; hud.levelTimeSec = 4.2f;
        hud.nearbySignIdx = g_map.FindNearbySign(pl.pos.x + 6, pl.pos.y + 7);
        hud.puzzleBannerT = 2.0f;
        std::snprintf(hud.puzzleBannerText, sizeof(hud.puzzleBannerText), "%s", Tr(LANG_ZH, T_BANNER_AUTO_ANTIGRAV));
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, pl, kRoles[0], g_pool, g_grid, g_parts, nullptr, cam.pos, 1.0f, 24, hud, rs, &g_ui);
        std::snprintf(p, sizeof(p), "%s/snap1080_zh_signpost.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g_renderer.Framebuffer(), &g_ui)) allOk = false;
    } else { allOk = false; }

    // 2. Level 4 Chinese 3-SAT Auto-Fit Clue Board + Weapon Cooldown Banner at 1920x1080!
    if (LoadResolvedLevel("levels/level4.txt", g_map, g_pool, 1337u)) {
        g_map.TriggerTileAction(84, 13, kRoles[0].abil, 1, true);
        g_grid.Rebuild(g_pool);
        PlayerState pl; pl.ResetAt(84 * 16.0f, 15 * 16.0f + 2.0f, 1, kRoles[0]);
        pl.hasWeapon = true; pl.weaponCooldown = 0.6f; pl.cooldownWarnTimer = 0.8f; pl.tailPhase = 18;
        Camera cam; cam.SnapTo({88 * 16.0f, 12 * 16.0f}, g_map);
        hud.levelIdx = 3; hud.roleIdx = 0; hud.gemsTotal = g_map.totalGems; hud.levelTimeSec = 31.2f;
        hud.nearbySignIdx = -1; hud.puzzleBannerT = 0.0f;
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, pl, kRoles[0], g_pool, g_grid, g_parts, nullptr, cam.pos, 1.0f, 36, hud, rs, &g_ui);
        std::snprintf(p, sizeof(p), "%s/snap1080_zh_3sat.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g_renderer.Framebuffer(), &g_ui)) allOk = false;
    } else { allOk = false; }

    // 3. Level 6 3-Phase Shifting Boss Arena (Phase 2 terrain + underwater depth mines + barrier!) at 1920x1080!
    if (LoadResolvedLevel("levels/level6_boss.txt", g_map, g_pool, 1337u)) {
        BossState boss; boss.Reset(20.0f * 16.0f, 8.0f * 16.0f, g_map);
        boss.hp = (boss.maxHp * 2) / 3;
        BossEvents bev; ApplyBossArenaPhase(boss, g_map, bev);
        boss.intent = INTENT_FLANK; boss.predNextAct = PA_DIVE; boss.predNextProb = 0.68f;
        boss.currentMove = BM_DEPTH_CHARGE; boss.predictedTarget = {148.0f, 212.0f};
        PlayerState pl; pl.ResetAt(8.5f * 16.0f, 13.0f * 16.0f, 1, kRoles[1]);
        pl.inWater = true; pl.hasWeapon = true; pl.waterBoosting = true; pl.tailPhase = 20;
        g_pool.Spawn(ENT_BOSS_SHOT, 140.0f, 204.0f, 11.0f, 11.0f, -15.0f, 30.0f, EFLAG_BOSS_DEPTH);
        g_pool.Spawn(ENT_BOSS_SHOT, 212.0f, 112.0f, 14.0f, 64.0f, 0.0f, 0.0f, EFLAG_BOSS_BARRIER);
        g_pool.timer[g_pool.denseList[g_pool.activeCount - 1]] = 1.0f;
        g_grid.Rebuild(g_pool);
        Camera cam; cam.SnapTo({240.0f, 135.0f}, g_map);
        hud.levelIdx = 5; hud.roleIdx = 1; hud.levelTimeSec = 18.4f; hud.debugOverlay = true;
        hud.nearbySignIdx = -1; hud.puzzleBannerT = 2.5f;
        std::snprintf(hud.puzzleBannerText, sizeof(hud.puzzleBannerText), "%s", Tr(LANG_ZH, T_BANNER_BOSS_PHASE2));
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, pl, kRoles[1], g_pool, g_grid, g_parts, &boss, cam.pos, 1.0f, 45, hud, rs, &g_ui);
        std::snprintf(p, sizeof(p), "%s/snap1080_zh_boss_p2.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g_renderer.Framebuffer(), &g_ui)) allOk = false;
    } else { allOk = false; }

    // 4. Level 4 Beat 1 & Beat 2 Water Pool Alignment Verification at 1920x1080!
    if (LoadResolvedLevel("levels/level4.txt", g_map, g_pool, 1337u)) {
        g_grid.Rebuild(g_pool);
        PlayerState pl; pl.ResetAt(12 * 16.0f, 12 * 16.0f + 2.0f, 1, kRoles[0]);
        Camera cam; cam.SnapTo({25 * 16.0f, 12 * 16.0f}, g_map);
        hud.levelIdx = 3; hud.roleIdx = 0; hud.gemsTotal = g_map.totalGems; hud.levelTimeSec = 5.0f;
        hud.debugOverlay = false; hud.nearbySignIdx = -1; hud.puzzleBannerT = 0.0f;
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, pl, kRoles[0], g_pool, g_grid, g_parts, nullptr, cam.pos, 1.0f, 24, hud, rs, &g_ui);
        std::snprintf(p, sizeof(p), "%s/snap1080_l4_pool.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g_renderer.Framebuffer(), &g_ui)) allOk = false;
    } else { allOk = false; }

    // 5. Level 5 Beat 1 & Beat 2 Water Pool Alignment Verification at 1920x1080!
    if (LoadResolvedLevel("levels/level5.txt", g_map, g_pool, 1337u)) {
        g_grid.Rebuild(g_pool);
        PlayerState pl; pl.ResetAt(12 * 16.0f, 12 * 16.0f + 2.0f, 1, kRoles[0]);
        Camera cam; cam.SnapTo({26 * 16.0f, 12 * 16.0f}, g_map);
        hud.levelIdx = 4; hud.roleIdx = 0; hud.gemsTotal = g_map.totalGems; hud.levelTimeSec = 5.0f;
        hud.debugOverlay = false; hud.nearbySignIdx = -1; hud.puzzleBannerT = 0.0f;
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, pl, kRoles[0], g_pool, g_grid, g_parts, nullptr, cam.pos, 1.0f, 24, hud, rs, &g_ui);
        std::snprintf(p, sizeof(p), "%s/snap1080_l5_pool.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g_renderer.Framebuffer(), &g_ui)) allOk = false;
    } else { allOk = false; }

    // 6. Level 2 Flooded Basin Wooden Platform (continuous water under all 6 tiles!)
    if (LoadResolvedLevel("levels/level2.txt", g_map, g_pool, 1337u)) {
        g_map.TriggerTileAction(91, 8, kRoles[0].abil, 1, false); // Flood basin
        for (int f = 0; f < 180; ++f) StepEntitiesPhysics(g_pool, g_map, FIXED_DT); // Let rafts rise
        g_grid.Rebuild(g_pool);
        PlayerState pl; pl.ResetAt(108 * 16.0f, 10 * 16.0f + 2.0f, 1, kRoles[0]);
        Camera cam; cam.SnapTo({105 * 16.0f, 12 * 16.0f}, g_map);
        hud.levelIdx = 1; hud.roleIdx = 0; hud.gemsTotal = g_map.totalGems; hud.levelTimeSec = 14.0f;
        hud.debugOverlay = false; hud.nearbySignIdx = -1; hud.puzzleBannerT = 0.0f;
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, pl, kRoles[0], g_pool, g_grid, g_parts, nullptr, cam.pos, 1.0f, 24, hud, rs, &g_ui);
        std::snprintf(p, sizeof(p), "%s/snap1080_l2_flood_plank.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g_renderer.Framebuffer(), &g_ui)) allOk = false;
    } else { allOk = false; }

    // 7. Level 3 Clean Goal Approach (zero spikes before exit X!)
    if (LoadResolvedLevel("levels/level3.txt", g_map, g_pool, 1337u)) {
        g_grid.Rebuild(g_pool);
        PlayerState pl; pl.ResetAt(146 * 16.0f, 15 * 16.0f + 2.0f, 1, kRoles[2]);
        Camera cam; cam.SnapTo({146 * 16.0f, 12 * 16.0f}, g_map);
        hud.levelIdx = 2; hud.roleIdx = 2; hud.gemsTotal = g_map.totalGems; hud.levelTimeSec = 20.0f;
        hud.debugOverlay = false; hud.nearbySignIdx = -1; hud.puzzleBannerT = 0.0f;
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, pl, kRoles[2], g_pool, g_grid, g_parts, nullptr, cam.pos, 1.0f, 24, hud, rs, &g_ui);
        std::snprintf(p, sizeof(p), "%s/snap1080_l3_goal.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g_renderer.Framebuffer(), &g_ui)) allOk = false;
    } else { allOk = false; }

    // 8. Level 4 First Pool Drained (ZERO residual water tiles!)
    if (LoadResolvedLevel("levels/level4.txt", g_map, g_pool, 1337u)) {
        g_map.TriggerTileAction(12, 10, kRoles[0].abil, 1, false); // Drain first pool
        g_grid.Rebuild(g_pool);
        PlayerState pl; pl.ResetAt(12 * 16.0f, 12 * 16.0f + 2.0f, 1, kRoles[0]);
        Camera cam; cam.SnapTo({25 * 16.0f, 12 * 16.0f}, g_map);
        hud.levelIdx = 3; hud.roleIdx = 0; hud.gemsTotal = g_map.totalGems; hud.levelTimeSec = 6.0f;
        hud.debugOverlay = false; hud.nearbySignIdx = -1; hud.puzzleBannerT = 0.0f;
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, pl, kRoles[0], g_pool, g_grid, g_parts, nullptr, cam.pos, 1.0f, 24, hud, rs, &g_ui);
        std::snprintf(p, sizeof(p), "%s/snap1080_l4_drained.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g_renderer.Framebuffer(), &g_ui)) allOk = false;
    } else { allOk = false; }

    // 9. Level 2 Drained Basin Before Flood (all 6 tiles of top-right plank share recessed cistern grid!)
    if (LoadResolvedLevel("levels/level2.txt", g_map, g_pool, 1337u)) {
        g_grid.Rebuild(g_pool);
        PlayerState pl; pl.ResetAt(100 * 16.0f, 14 * 16.0f + 2.0f, 1, kRoles[0]);
        Camera cam; cam.SnapTo({103 * 16.0f, 12 * 16.0f}, g_map);
        hud.levelIdx = 1; hud.roleIdx = 0; hud.gemsTotal = g_map.totalGems; hud.levelTimeSec = 8.0f;
        hud.debugOverlay = false; hud.nearbySignIdx = -1; hud.puzzleBannerT = 0.0f;
        g_ui.Clear();
        g_renderer.DrawWorld(g_map, pl, kRoles[0], g_pool, g_grid, g_parts, nullptr, cam.pos, 1.0f, 24, hud, rs, &g_ui);
        std::snprintf(p, sizeof(p), "%s/snap1080_l2_drained_basin.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g_renderer.Framebuffer(), &g_ui)) allOk = false;
    } else { allOk = false; }

    // 10. Guide Screen Diver Underwater Sandbox (zero floating air pocket between gems!)
    {
        Game* g = CreateStaticGameInstance();
        g->RenderScreenForSnapshot(SCR_ROLE_GUIDE, LANG_ZH, 1, true);
        std::snprintf(p, sizeof(p), "%s/snap1080_guide_diver.bmp", dir);
        if (!PlatformFS::RenderSnapshot1080pBmp(p, g->GetRenderer().Framebuffer(), &g->GetUiOverlay())) allOk = false;
        DestroyStaticGameInstance(g);
    }

    return allOk;
}

static void TestReviewFixInvariants() {
    std::printf("[Test] Review Fixes: Suffocation-Death Guards, Historical Gem Display, Save IO Error, Alt+F4...\n");

    // Suffocation-death early return & post-mortem invariants
    {
        Game* g = CreateStaticGameInstance();
        g->MutableSaveForTest().SetDefaults();

        // Suffocation overlapping TILE_CHECKPOINT must not heal or activate checkpoint.
        CHECK(g->LoadLevel(0, 1, 1337u, false), "Game::LoadLevel(0, Diver) succeeded for suffocation-checkpoint test");
        g->SetScreenForTest(SCR_PLAYING);
        {
            TileMap& m = g->MutableMapForTest();
            PlayerState& p = g->MutablePlayerForTest();
            const int tx = 10, ty = 12;
            m.SetBaseTile(tx, ty, TILE_WATER);
            m.SetBaseTile(tx + 1, ty, TILE_CHECKPOINT);
            m.dynState[m.Index(tx + 1, ty)] = 0;
            m.SetBaseTile(tx, ty + 1, TILE_SOLID);
            m.SetBaseTile(tx + 1, ty + 1, TILE_SOLID);
            float origCpX = g->GetCheckpointX();
            float origCpY = g->GetCheckpointY();
            // Center of player inside TILE_WATER (tx=10), right edge overlapping TILE_CHECKPOINT (tx=11)
            p.ResetAt(tx * 16.0f + 6.0f, ty * 16.0f + 1.0f, 1, kRoles[1]);
            p.hp = 1;
            p.inWater = true;
            p.breath = 0.0f;
            p.suffocateTimer = PhysConst::SUFFOCATE_PERIOD;
            p.invulnTimer = 0.0f;
            InputState idle; idle.UpdateFromHeld(0);
            g->StepGameplayTick(idle);
            CHECK(!g->GetPlayer().alive && g->GetPlayer().hp == 0,
                  "Suffocation death keeps player dead with hp==0 (checkpoint must NOT resurrect/heal)");
            CHECK(m.dynState[m.Index(tx + 1, ty)] != DYN_SPENT &&
                  AbsF(g->GetCheckpointX() - origCpX) < 0.01f && AbsF(g->GetCheckpointY() - origCpY) < 0.01f,
                  "Suffocation death must NOT activate or update overlapping TILE_CHECKPOINT");
        }

        // Suffocation adjacent to TILE_GOAL must not clear level or write save.
        CHECK(g->LoadLevel(0, 1, 1337u, false), "Game::LoadLevel(0, Diver) succeeded for suffocation-goal test");
        g->SetScreenForTest(SCR_PLAYING);
        g->MutableSaveForTest().SetDefaults();
        {
            TileMap& m = g->MutableMapForTest();
            PlayerState& p = g->MutablePlayerForTest();
            const int tx = 12, ty = 12;
            m.SetBaseTile(tx, ty, TILE_WATER);
            m.SetBaseTile(tx + 1, ty, TILE_GOAL);
            m.SetBaseTile(tx, ty + 1, TILE_SOLID);
            m.SetBaseTile(tx + 1, ty + 1, TILE_SOLID);
            // Center in water (tx=12), right edge overlapping goal (tx=13).
            p.ResetAt(tx * 16.0f + 6.0f, ty * 16.0f + 1.0f, 1, kRoles[1]);
            p.hp = 1; p.inWater = true; p.breath = 0.0f; p.suffocateTimer = PhysConst::SUFFOCATE_PERIOD; p.invulnTimer = 0.0f;
            InputState idle; idle.UpdateFromHeld(0);
            g->StepGameplayTick(idle);
            CHECK(!g->GetPlayer().alive && g->GetScreen() == SCR_PLAYING &&
                  g->GetSave().cleared[0][1] == 0 && g->GetSave().bestTicks[0][1] == 0,
                  "Suffocation death adjacent to TILE_GOAL must NOT clear level or write save");
        }

        // Suffocation in Boss Arena must not allow post-mortem fireball Boss clear.
        CHECK(g->LoadLevel(5, 1, 1337u, false), "Game::LoadLevel(5, Diver) succeeded for suffocation-boss test");
        g->SetScreenForTest(SCR_PLAYING);
        g->MutableSaveForTest().SetDefaults();
        {
            TileMap& m = g->MutableMapForTest();
            PlayerState& p = g->MutablePlayerForTest();
            BossState& b = g->MutableBossForTest();
            EntityPool& ents = g->MutableEntitiesForTest();
            const int wx = 10, wy = 14; // Underwater pool in Boss Arena
            m.SetBaseTile(wx, wy, TILE_WATER);
            p.ResetAt(wx * 16.0f + 2.0f, wy * 16.0f + 1.0f, 1, kRoles[1]);
            p.hp = 1; p.inWater = true; p.breath = 0.0f; p.suffocateTimer = PhysConst::SUFFOCATE_PERIOD; p.invulnTimer = 0.0f;
            b.hp = 1; b.invulnTimer = 0.0f; b.active = true; b.defeated = false;
            ents.Clear();
            ents.Spawn(ENT_PLAYER_SHOT, b.pos.x + 4.0f, b.pos.y + 4.0f, 8.0f, 8.0f, 0.0f, 0.0f);
            InputState idle; idle.UpdateFromHeld(0);
            g->StepGameplayTick(idle);
            CHECK(!g->GetPlayer().alive && !g->GetBoss().defeated &&
                  g->GetScreen() == SCR_PLAYING &&
                  g->GetSave().cleared[5][1] == 0 && g->GetSave().bestTicks[5][1] == 0,
                  "Suffocation death in Boss Arena stops post-mortem fireball kill & Boss clear save write");
        }

        // Same-frame mutual kill must not award Boss clear.
        CHECK(g->LoadLevel(5, 0, 1337u, false), "Game::LoadLevel(5, Classic) succeeded for mutual-kill boss test");
        g->SetScreenForTest(SCR_PLAYING);
        g->MutableSaveForTest().SetDefaults();
        {
            PlayerState& p = g->MutablePlayerForTest();
            BossState& b = g->MutableBossForTest();
            EntityPool& ents = g->MutableEntitiesForTest();
            p.ResetAt(6.0f * 16.0f, b.floorY - p.h, 1, kRoles[0]);
            p.hp = 1; p.invulnTimer = 0.0f;
            b.hp = 1; b.invulnTimer = 0.0f; b.active = true; b.defeated = false;
            ents.Clear();
            // Boss shot overlapping player (kills player in Step 7) + Player shot overlapping 1-HP Boss (Step 8)
            ents.Spawn(ENT_BOSS_SHOT, p.pos.x + 1.0f, p.pos.y + 1.0f, 10.0f, 10.0f, 0.0f, 0.0f, 0u);
            ents.Spawn(ENT_PLAYER_SHOT, b.pos.x + 4.0f, b.pos.y + 4.0f, 8.0f, 8.0f, 0.0f, 0.0f, 0u);
            InputState idle; idle.UpdateFromHeld(0);
            g->StepGameplayTick(idle);
            CHECK(!g->GetPlayer().alive && !g->GetBoss().defeated &&
                  g->GetScreen() == SCR_PLAYING &&
                  g->GetSave().cleared[5][0] == 0 && g->GetSave().bestTicks[5][0] == 0,
                  "Mutual-kill tick (Boss shot kills player + fireball overlaps Boss) must NOT grant victory/best time");
        }

        // 2. Historical gem collection read-back & UI display (Role Select + Level Clear)
        {
            SaveData& sv = g->MutableSaveForTest();
            sv.SetDefaults();
            sv.collectedGems[0] = (1ULL << 11) - 1ULL; // All 11 gems in Level 1
            sv.totalGemsKnown[0] = 11;
            sv.collectedGems[1] = 0x0FULL;             // 4/8 gems in Level 2
            sv.totalGemsKnown[1] = 8;
            CHECK(sv.CountCollected(0) == 11 && sv.IsAllGemsCollected(0),
                  "SaveData::CountCollected & IsAllGemsCollected detect 11/11 full gem collection");
            CHECK(sv.CountCollected(1) == 4 && !sv.IsAllGemsCollected(1),
                  "SaveData::CountCollected & IsAllGemsCollected detect 4/8 partial gem collection");

            // LoadLevel resets gemsInRun_ to 0 without erasing historical collectedGems bitmap
            CHECK(g->LoadLevel(0, 0, 1337u, false), "Game::LoadLevel(0) preserves historical gem save");
            CHECK(g->GetGemsInRun() == 0 && g->GetSave().CountCollected(0) == 11,
                  "LoadLevel resets per-run gem count while keeping historical collectedGems intact");

            // Verify Role Select & Level Clear UI actually read & render historical gem counts + full-collection badge
            g->RenderScreenForSnapshot(SCR_ROLE_SELECT, LANG_ZH, 0, false);
            bool foundFullSel = false, foundPartSel = false;
            const UiOverlay& uiSel = g->GetUiOverlay();
            CHECK(uiSel.count < UiOverlay::MAX_CMDS,
                  "Role/Level Select screen stays strictly within UiOverlay::MAX_CMDS budget");
            for (int i = 0; i < uiSel.count; ++i) {
                if (uiSel.cmds[i].type != UI_CMD_TEXT) continue;
                if (std::strstr(uiSel.cmds[i].text, "11/11") != nullptr) foundFullSel = true;
                if (std::strstr(uiSel.cmds[i].text, "4/8")   != nullptr) foundPartSel = true;
            }
            CHECK(foundFullSel && foundPartSel,
                  "Role/Level Select screen reads & renders saved historical gem counts (11/11 & 4/8)");

            g->RenderScreenForSnapshot(SCR_LEVEL_CLEAR, LANG_ZH, 0, false);
            bool foundClearHist = false;
            const UiOverlay& uiClr = g->GetUiOverlay();
            for (int i = 0; i < uiClr.count; ++i) {
                if (uiClr.cmds[i].type != UI_CMD_TEXT) continue;
                if (std::strstr(uiClr.cmds[i].text, "11/11") != nullptr &&
                    std::strstr(uiClr.cmds[i].text, "全收集") != nullptr) {
                    foundClearHist = true;
                }
            }
            CHECK(foundClearHist,
                  "Level Clear screen reads & renders historical gem count and full-collection badge");
        }

        // '?' block gem-count & weapon-banner suppression invariants
        {
            CHECK(g->LoadLevel(5, 0, 1337u, false), "Game::LoadLevel(5, Classic) succeeded for B-10/B-20 '?' block test");
            g->SetScreenForTest(SCR_PLAYING);
            TileMap& m = g->MutableMapForTest();
            PlayerState& p = g->MutablePlayerForTest();
            BossState& b = g->MutableBossForTest();
            b.active = false;
            m.SetBaseTile(6, 10, TILE_QBLOCK); m.dynState[m.Index(6, 10)] = DYN_INTACT;
            m.SetBaseTile(8, 10, TILE_QBLOCK); m.dynState[m.Index(8, 10)] = DYN_INTACT;
            m.SetBaseTile(6, 12, TILE_SOLID); m.SetBaseTile(8, 12, TILE_SOLID);

            p.ResetAt(6 * 16.0f + 2.0f, 11 * 16.0f + 0.5f, 1, kRoles[0], false);
            p.vel.y = -200.0f;
            InputState idle; idle.UpdateFromHeld(0);
            g->StepGameplayTick(idle);
            CHECK(g->GetPlayer().hasWeapon && g->GetGemsInRun() == 0,
                  "B-10: Hitting '?' weapon block grants weapon without incrementing gemsInRun");
            CHECK(g->GetPuzzleBannerT() > 0.0f &&
                  std::strstr(g->GetPuzzleBannerText(), Tr(LANG_ZH, T_BANNER_GOT_WEAPON)) != nullptr,
                  "B-20: First '?' block hit (without weapon) displays weapon-acquired prompt");

            for (int f = 0; f < 200; ++f) g->StepGameplayTick(idle);
            CHECK(g->GetPuzzleBannerT() <= 0.001f, "Weapon banner clears cleanly after timeout");
            p.ResetAt(8 * 16.0f + 2.0f, 11 * 16.0f + 0.5f, 1, kRoles[0], true);
            p.vel.y = -200.0f;
            g->StepGameplayTick(idle);
            CHECK(g->GetPlayer().hasWeapon && g->GetGemsInRun() == 0 && g->GetPuzzleBannerT() <= 0.001f,
                  "B-20: Hitting another '?' block while holding weapon does NOT re-trigger weapon prompt");

            p.hp = 1; p.invulnTimer = 0.0f;
            m.SetBaseTile(4, 11, TILE_SPIKE_UP);
            p.ResetAt(4 * 16.0f + 2.0f, 10 * 16.0f + 1.0f, 1, kRoles[0], true);
            p.vel.y = 140.0f;
            for (int f = 0; f < 80; ++f) {
                g->StepGameplayTick(idle);
                if (g->GetPlayer().alive && f > 10) break;
            }
            CHECK(g->GetPlayer().alive && g->GetPlayer().hasWeapon,
                  "B-20: Respawn after death preserves weapon");
            for (int f = 0; f < 220; ++f) {
                g->MutableBossForTest().active = false;
                g->StepGameplayTick(idle);
            }
            m.SetBaseTile(6, 10, TILE_QBLOCK); m.dynState[m.Index(6, 10)] = DYN_INTACT;
            p.ResetAt(6 * 16.0f + 2.0f, 11 * 16.0f + 0.5f, 1, kRoles[0], g->GetPlayer().hasWeapon);
            p.vel.y = -200.0f;
            g->StepGameplayTick(idle);
            bool triggeredBlock = (m.dynState[m.Index(6, 10)] != DYN_INTACT);
            for (int f = 0; f < 14; ++f) g->StepGameplayTick(idle);
            CHECK(triggeredBlock && m.dynState[m.Index(6, 10)] == DYN_SPENT &&
                  g->GetPlayer().hasWeapon && g->GetPuzzleBannerT() <= 0.001f,
                  "B-20 + R2-40: Respawn '?' block is actually consumed (DYN_SPENT) without re-triggering prompt");
        }

        // Full-HP heart preservation and damaged-player heal
        {
            CHECK(g->LoadLevel(0, 0, 1337u, false), "Game::LoadLevel(0) succeeded for B-18 heart pickup test");
            g->SetScreenForTest(SCR_PLAYING);
            PlayerState& p = g->MutablePlayerForTest();
            EntityPool& ents = g->MutableEntitiesForTest();
            ents.Clear();
            p.ResetAt(6 * 16.0f, 15 * 16.0f + 2.0f, 1, kRoles[0]);
            p.hp = p.maxHp;
            ents.Spawn(ENT_HEART_PICKUP, p.pos.x, p.pos.y, 12.0f, 12.0f, 0.0f, 0.0f);
            InputState idle; idle.UpdateFromHeld(0);
            g->StepGameplayTick(idle);
            CHECK(ents.activeCount == 1 && g->GetPlayer().hp == g->GetPlayer().maxHp,
                  "B-18: Full-HP player does NOT waste/consume ENT_HEART_PICKUP");
            p.hp = p.maxHp - 1;
            g->StepGameplayTick(idle);
            CHECK(ents.activeCount == 0 && g->GetPlayer().hp == g->GetPlayer().maxHp,
                  "B-18: Damaged player consumes ENT_HEART_PICKUP and heals +1 HP");
        }

        // Vehicle wall-clamped carry and dismount return
        {
            CHECK(g->LoadLevel(0, 0, 1337u, false), "Game::LoadLevel(0) succeeded for B-13 vehicle test");
            g->SetScreenForTest(SCR_PLAYING);
            TileMap& m = g->MutableMapForTest();
            PlayerState& p = g->MutablePlayerForTest();
            EntityPool& ents = g->MutableEntitiesForTest();
            ents.Clear();
            // Clear corridor at row 10..12, solid wall at col 13
            for (int y = 9; y <= 12; ++y)
                for (int x = 5; x <= 14; ++x)
                    m.SetBaseTile(x, y, (x == 13) ? TILE_SOLID : TILE_EMPTY);
            const float homeX = 8 * 16.0f;
            int vid = ents.Spawn(ENT_VEHICLE, homeX, 11 * 16.0f, 32.0f, 14.0f, 0.0f, 0.0f);
            p.ResetAt(homeX + 8.0f, 11 * 16.0f - p.h, 1, kRoles[0]);
            p.prevPos = p.pos;
            InputState idle; idle.UpdateFromHeld(0);
            for (int f = 0; f < 60; ++f) g->StepGameplayTick(idle);
            CHECK(ents.posX[vid] > homeX + 8.0f && g->GetPlayer().pos.x + g->GetPlayer().w <= 13 * 16.0f + 0.01f,
                  "B-13: Vehicle carries rider right and clamps player flush against solid wall");
            float peakX = ents.posX[vid];
            // Dismount player off the vehicle -> vehicle must smoothly return left toward homeX!
            p.ResetAt(5 * 16.0f, 9 * 16.0f, 1, kRoles[0]);
            p.prevPos = p.pos;
            for (int f = 0; f < 120; ++f) g->StepGameplayTick(idle);
            CHECK(ents.posX[vid] < peakX - 4.0f && AbsF(ents.posX[vid] - homeX) < 1.0f,
                  "B-13: Dismounted vehicle smoothly returns to homeX instead of stranding player");
        }

        // Engine & metadata edge-case regressions
        {
            char vkBuf[32] = {};
            std::snprintf(vkBuf, sizeof(vkBuf), "%s / %s", PlatformFS::VkToShortName('E'), PlatformFS::VkToShortName('L'));
            CHECK(std::strcmp(vkBuf, "E / L") == 0,
                  "B-09: VkToShortName preserves distinct letter strings across multiple calls in one snprintf");

            const char* oobTxt =
                "NAME: OOB META\n"
                "THEME: 99\n"
                "SIGN_BASE: -4\n"
                "SEQ: 9 -2 1\n"
                "MAP_BEGIN\n"
                "######\n"
                "#Pn.X#\n"
                "######\n"
                "MAP_END\n";
            TileMap oobMap; EntityPool oobPool;
            CHECK(LoadLevelFromMemory(oobTxt, oobMap, oobPool, 1u) &&
                  oobMap.themeId <= 4 && oobMap.signCount == 1 && oobMap.signs[0].textIdx <= 9 &&
                  oobMap.seqExpected[0] == 1 && oobMap.seqExpected[1] == 2 && oobMap.seqExpected[2] == 0,
                  "B-12 + R2-38: LevelLoader clamps THEME/SIGN_BASE and rejects out-of-range space-separated SEQ");

            EntityPool localPool;
            int sid = localPool.Spawn(ENT_WALKER, 32.0f, 32.0f, 14.0f, 12.0f, 40.0f);
            CHECK(sid >= 0 && localPool.activeCount == 1,
                  "B-17: Default-constructed EntityPool spawns cleanly without prior Clear()");

            const uint64_t liveBefore = AllocStats::liveBytes.load(std::memory_order_relaxed);
            const uint64_t totBefore  = AllocStats::totalAllocatedBytes.load(std::memory_order_relaxed);
            void* rawBlk = ::operator new(256u);
            const uint64_t liveMid = AllocStats::liveBytes.load(std::memory_order_relaxed);
            ::operator delete(rawBlk);
            const uint64_t liveAfter = AllocStats::liveBytes.load(std::memory_order_relaxed);
            const uint64_t totAfter  = AllocStats::totalAllocatedBytes.load(std::memory_order_relaxed);
            CHECK(liveMid == liveBefore + 256u && liveAfter == liveBefore && totAfter == totBefore + 256u,
                  "B-19 + R2-29: AllocStats tracks liveBytes accurately across unsized operator delete(void*)");

            {
                TileMap keepMap; EntityPool keepPool;
                MakeTestArena(keepMap);
                keepPool.Clear();
                keepPool.Spawn(ENT_WALKER, 64.0f, 64.0f, 14.0f, 12.0f, 40.0f);
                const int prevW = keepMap.width;
                const uint16_t prevCnt = keepPool.activeCount;
                bool badLoad = LoadLevelFromFile("levels/nonexistent_r2_07_map.txt", keepMap, keepPool, 1u);
                CHECK(!badLoad && keepMap.width == prevW && keepPool.activeCount == prevCnt,
                      "R2-07: Failed LoadLevelFromFile preserves existing TileMap and EntityPool intact");
            }

            // DisplayMode fallback sync when exclusive fullscreen degrades
            {
                struct FallbackDisplayPlatform : IPlatform {
                    DisplayMode mode = DISP_1080P_WINDOW;
                    bool Init(const char*, DisplayMode m) noexcept override { ApplyDisplayMode(m); return true; }
                    void Shutdown() noexcept override {}
                    void SetWindowTitleUtf8(const char*) noexcept override {}
                    void ApplyDisplayMode(DisplayMode m) noexcept override {
                        mode = (m == DISP_1080P_EXCLUSIVE) ? DISP_1080P_FULLSCREEN : m;
                    }
                    DisplayMode GetDisplayMode() const noexcept override { return mode; }
                    PresenterKind GetPresenterKind() const noexcept override { return PRESENTER_GDI_SW; }
                    const char* GetPresenterName() const noexcept override { return "MOCK"; }
                    bool HasHardwareVsync() const noexcept override { return false; }
                    bool PollEvents() noexcept override { return true; }
                    uint16_t SampleActionHeld(const KeyBindings&) const noexcept override { return 0; }
                    bool ConsumeDebugToggle() noexcept override { return false; }
                    bool ConsumeMuteToggle() noexcept override { return false; }
                    bool ConsumeLangToggle() noexcept override { return false; }
                    bool ConsumeFullscreenToggle() noexcept override { return false; }
                    bool ConsumeGuideShortcut() noexcept override { return false; }
                    bool ConsumeConfirm() noexcept override { return false; }
                    bool ConsumeCancel() noexcept override { return false; }
                    int8_t ConsumeDirectRolePick() noexcept override { return -1; }
                    int ConsumeLastKeyDown() noexcept override { return 0; }
                    void Present(const uint32_t*, const UiOverlay*, int, int) noexcept override {}
                    double NowSeconds() const noexcept override { return 0.0; }
                    void PaceFrame60Hz(double) const noexcept override {}
                    void SleepMs(uint32_t) const noexcept override {}
                };
                FallbackDisplayPlatform mockPlat;
                mockPlat.mode = DISP_1080P_FULLSCREEN;
                g->SetPlatformForTest(&mockPlat);
                g->MutableSaveForTest().displayMode = static_cast<uint8_t>(DISP_1080P_FULLSCREEN);
                g->CycleDisplayModeForTest();
                CHECK(g->GetSave().displayMode == static_cast<uint8_t>(DISP_720P_WINDOW) &&
                      mockPlat.GetDisplayMode() == DISP_720P_WINDOW,
                      "R2-11: CycleDisplayMode syncs degraded exclusive mode and advances cleanly to 720p window");
                g->SetPlatformForTest(nullptr);
            }

            // Key remap reserved hotkey rejection
            {
                g->MutableSaveForTest().keys.SetDefaults();
                const uint16_t origJump = g->GetSave().keys.primary[ACT_JUMP];
                bool rejM  = !g->TryBindKeyForTest(ACT_JUMP, 'M');
                bool rej1  = !g->TryBindKeyForTest(ACT_JUMP, '1');
                bool rejF1 = !g->TryBindKeyForTest(ACT_JUMP, 0x70u);
                bool kept  = (g->GetSave().keys.primary[ACT_JUMP] == origJump);
                bool accZ  = g->TryBindKeyForTest(ACT_JUMP, 'Z') && (g->GetSave().keys.primary[ACT_JUMP] == 'Z');
                g->MutableSaveForTest().keys.SetDefaults();
                CHECK(rejM && rej1 && rejF1 && kept && accZ,
                      "R2-24: Key remap blocks reserved global hotkeys while permitting regular keys");
            }

            // Inverted checkpoint gravity preservation
            {
                CHECK(g->LoadLevel(2, 2, 1337u, false), "Game::LoadLevel(2, AntiGrav) succeeded for R2-32 test");
                g->SetScreenForTest(SCR_PLAYING);
                TileMap& m = g->MutableMapForTest();
                PlayerState& p = g->MutablePlayerForTest();
                const int cx = 10, cy = 3;
                m.SetBaseTile(cx, cy - 1, TILE_SOLID);
                m.SetBaseTile(cx, cy, TILE_CHECKPOINT);
                m.dynState[m.Index(cx, cy)] = DYN_INTACT;
                p.ResetAt(cx * 16.0f + 2.0f, cy * 16.0f + 1.0f, -1, kRoles[2]);
                InputState idle; idle.UpdateFromHeld(0);
                g->StepGameplayTick(idle);
                CHECK(g->GetCheckpointGravDir() == -1,
                      "R2-32: Inverted AntiGrav activating checkpoint stores cpGravDir == -1");
                g->RespawnForTest(true);
                CHECK(g->GetPlayer().gravDir == -1,
                      "R2-32: Respawn after inverted checkpoint preserves gravDir == -1");
            }

            // Invalid BMP output path handling
            {
                g_renderer.Init();
                g_ui.Clear();
                bool bmpFail = PlatformFS::RenderSnapshot1080pBmp("Z:/nonexistent_dir_r2_28/out.bmp",
                                                                  g_renderer.Framebuffer(), &g_ui);
                CHECK(!bmpFail, "R2-28: RenderSnapshot1080pBmp returns false on invalid output path");
            }

            // 3-SAT puzzleSolved latches open so re-toggling switches never locks gate again
            MakeTestArena(g_map);
            // MakeTestArena has PUZZLE: 3SAT and switches a(17,9), b(18,9), c(19,9); 0b101 (a=1,c=1) satisfies 3-SAT
            g_map.TriggerTileAction(17, 9, kRoles[0].abil, 1, false);
            g_map.TriggerTileAction(19, 9, kRoles[0].abil, 1, false);
            bool solvedOnce = g_map.puzzleSolved;
            g_map.TriggerTileAction(17, 9, kRoles[0].abil, 1, false); // toggle back off
            CHECK(solvedOnce && g_map.puzzleSolved,
                  "3-SAT puzzleSolved latches permanently open after first solve");

            // Atomic LoadLevelFromMemory failure preservation
            {
                const int prevW = g_map.width, prevH = g_map.height;
                g_pool.Clear();
                g_pool.Spawn(ENT_WALKER, 32.0f, 32.0f, 14.0f, 14.0f, -40.0f, 0.0f);
                const uint16_t prevCnt = g_pool.activeCount;
                bool badOk = LoadLevelFromMemory("NAME:BrokenOnlyHeader\nTHEME:2\nMAP_BEGIN\nMAP_END\n", g_map, g_pool, 77u);
                CHECK(!badOk && g_map.width == prevW && g_map.height == prevH && g_pool.activeCount == prevCnt,
                      "L3-Sync: LoadLevelFromMemory failure does not wipe existing TileMap or EntityPool");
            }

            // Checkpoint respawn preserves FLYER phase timers
            {
                CHECK(g->LoadLevel(2, 2, 1337u, false), "Loaded Level 3 (contains flyers) for L3-04 phase test");
                float origTimers[16] = {};
                int flyerCount = 0;
                bool anyNonZero = false;
                const EntityPool& ep = g->MutableEntitiesForTest();
                for (uint16_t i = 0; i < ep.activeCount && flyerCount < 16; ++i) {
                    uint16_t eid = ep.denseList[i];
                    if (ep.kind[eid] == ENT_FLYER) {
                        origTimers[flyerCount++] = ep.timer[eid];
                        if (ep.timer[eid] > 0.01f) anyNonZero = true;
                    }
                }
                g->RespawnForTest(true);
                int postCount = 0;
                bool allMatched = true;
                for (uint16_t i = 0; i < ep.activeCount; ++i) {
                    uint16_t eid = ep.denseList[i];
                    if (ep.kind[eid] == ENT_FLYER) {
                        if (postCount < flyerCount && AbsF(ep.timer[eid] - origTimers[postCount]) > 0.001f) {
                            allMatched = false;
                        }
                        ++postCount;
                    }
                }
                CHECK(flyerCount > 0 && anyNonZero && postCount == flyerCount && allMatched,
                      "L3-04: RespawnAtCheckpoint preserves FLYER initial stagger phases");
            }

            // Menu cancel transitions
            {
                g->SetScreenForTest(SCR_LEVEL_CLEAR);
                g->StepMenuCancelForTest();
                CHECK(g->GetScreen() == SCR_ROLE_SELECT,
                      "L3-01: SCR_LEVEL_CLEAR handles cancel key and returns to SCR_ROLE_SELECT");
                g->SetScreenForTest(SCR_PAUSED);
                g->StepMenuCancelForTest();
                CHECK(g->GetScreen() == SCR_PLAYING,
                      "L3-01: SCR_PAUSED handles cancel key and resumes SCR_PLAYING");
            }

            // Boss stomp crown gate: only BPHASE_RECOVER (green crown) deals Boss damage; non-green hurts player.
            {
                CHECK(g->LoadLevel(5, 0, 1337u, false), "Loaded Level 6 for Boss stomp crown-gate & bounce-safety test");
                g->SetScreenForTest(SCR_PLAYING);
                PlayerState& p = g->MutablePlayerForTest();
                BossState& b = g->MutableBossForTest();
                g->MutableEntitiesForTest().Clear();
                InputState idle; idle.UpdateFromHeld(0);

                // (a) Non-green crown (BPHASE_IDLE): stomp deals 0 Boss damage and damages the player (-1 HP)
                b.active = true; b.defeated = false; b.hp = 42; b.invulnTimer = 0.0f; b.vel = {0.0f, 0.0f};
                b.phase = BPHASE_IDLE; b.phaseTimer = 1.0f;
                p.ResetAt(b.pos.x + 8.0f, b.pos.y - p.h - 2.0f, 1, kRoles[0]);
                p.hp = 3; p.invulnTimer = 0.0f; p.vel = {0.0f, 400.0f}; p.onGround = false;
                g->StepGameplayTick(idle);
                const int hpAfterArmored   = g->GetPlayer().hp;
                const int bossHpArmored    = g->GetBoss().hp;
                for (int k = 0; k < 3; ++k) g->StepGameplayTick(idle);
                CHECK(bossHpArmored == 42 && hpAfterArmored == 2 && g->GetPlayer().hp == 2,
                      "Boss stomp with non-green crown (IDLE) deals 0 Boss damage and damages player (-1 HP)");

                // (b) Green crown (BPHASE_RECOVER): fast stomp without holding Jump deals 2 damage & 0 self-damage
                g->MutableEntitiesForTest().Clear();
                b.active = true; b.defeated = false; b.hp = 42; b.invulnTimer = 0.0f; b.vel = {0.0f, 0.0f};
                b.phase = BPHASE_RECOVER; b.phaseTimer = 1.0f;
                p.ResetAt(b.pos.x + 8.0f, b.pos.y - p.h - 2.0f, 1, kRoles[0]);
                p.hp = 3; p.invulnTimer = 0.0f; p.vel = {0.0f, 400.0f}; p.onGround = false;
                g->StepGameplayTick(idle);
                const int hpAfterStomp = g->GetPlayer().hp;
                const int bossHpAfter  = g->GetBoss().hp;
                for (int k = 0; k < 3; ++k) g->StepGameplayTick(idle);
                CHECK(bossHpAfter == 40 && hpAfterStomp == 3 && g->GetPlayer().hp == 3,
                      "R4-01: High-speed Boss stomp on green crown (RECOVER) deals Boss dmg with zero next-frame self-damage");
            }

            // Multi-enemy same-frame stomp
            {
                CHECK(g->LoadLevel(0, 0, 1337u, false), "Loaded Level 1 for multi-enemy same-frame stomp test");
                g->SetScreenForTest(SCR_PLAYING);
                PlayerState& p = g->MutablePlayerForTest();
                EntityPool& ep = g->MutableEntitiesForTest();
                ep.Clear();
                uint16_t e1 = ep.Spawn(ENT_WALKER, 160.0f, 200.0f, 14.0f, 14.0f, 0.0f, 0.0f);
                uint16_t e2 = ep.Spawn(ENT_WALKER, 162.0f, 200.0f, 14.0f, 14.0f, 0.0f, 0.0f);
                p.ResetAt(161.0f, 200.0f - p.h - 2.0f, 1, kRoles[0]);
                p.hp = 3; p.invulnTimer = 0.0f; p.vel = {0.0f, 260.0f}; p.onGround = false;
                InputState idle; idle.UpdateFromHeld(0);
                g->StepGameplayTick(idle);
                CHECK(g->GetPlayer().hp == 3 &&
                      (ep.flags[e1] & EFLAG_SQUASHED) != 0 && (ep.flags[e2] & EFLAG_SQUASHED) != 0,
                      "R4-02: Same-frame stomp on 2 overlapping enemies squashes both without self-damage");
            }

            // Level 2 flood rafts rise through submerged one-way planks
            {
                CHECK(LoadResolvedLevel("levels/level2.txt", g_map, g_pool, 1337u), "Loaded Level 2 for float-raft test");
                g_map.floodActive = true;
                for (int t = 0; t < 240; ++t) StepEntitiesPhysics(g_pool, g_map, FIXED_DT, nullptr, 0);
                int raftsAtSurface = 0, totalRafts = 0;
                for (uint16_t i = 0; i < g_pool.activeCount; ++i) {
                    uint16_t id = g_pool.denseList[i];
                    if (g_pool.kind[id] == ENT_FLOAT_RAFT) {
                        ++totalRafts;
                        if (AbsF(g_pool.posY[id] - 11.0f * 16.0f) < 1.0f) ++raftsAtSurface;
                    }
                }
                CHECK(totalRafts == 2 && raftsAtSurface == 2,
                      "R4-03: Both Level 2 float rafts rise cleanly past submerged one-way planks to surface y=11");
            }

            // Diver water-exit hop preserves velocity without holding Jump
            {
                MakeTestArena(g_map);
                // Put water at row 10 (y=160..176), empty air above row 9
                for (int x = 5; x <= 9; ++x) g_map.SetBaseTile(x, 10, TILE_WATER);
                PlayerState p;
                p.ResetAt(7.0f * 16.0f, 160.0f - 8.0f, 1, kRoles[1]); // center cy=159 (row 9 air), was inWater
                p.inWater = true;
                p.vel = {0.0f, -60.0f};
                InputState idle; idle.UpdateFromHeld(0); // Jump NOT held
                PlayerStepResult sr = StepPlayerPhysics(p, idle, kRoles[1], g_map, FIXED_DT);
                CHECK(sr.events.didExitWater && sr.state.vel.y < -200.0f,
                      "R4-04: Diver water-exit hop without Jump held keeps full upward velocity (not 40% jump-cut)");
            }
        }

        DestroyStaticGameInstance(g);
    }

#ifdef _WIN32
    // Win32 save lock I/O error reports SAVE_LOAD_IO_ERROR without overwriting or backing up.
    {
        char tmpDir[MAX_PATH] = {}, lockPath[MAX_PATH] = {}, lockBak[MAX_PATH] = {};
        GetTempPathA(MAX_PATH, tmpDir);
        std::snprintf(lockPath, sizeof(lockPath), "%sdino_locked_save_%lu.dat",
                      tmpDir, static_cast<unsigned long>(GetCurrentProcessId()));
        std::snprintf(lockBak, sizeof(lockBak), "%s.bak", lockPath);
        SaveData orig; orig.SetDefaults();
        orig.cleared[2][1] = 1;
        orig.collectedGems[0] = 0x7FFULL;
        orig.totalGemsKnown[0] = 11;
        CHECK(PlatformFS::WriteSaveDataAt(lockPath, orig), "Write valid save before exclusive lock test");

        // Hold exclusive non-shared handle so CreateFileA(GENERIC_READ) fails with ERROR_SHARING_VIOLATION
        HANDLE hLock = CreateFileA(lockPath, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        CHECK(hLock != INVALID_HANDLE_VALUE, "Acquired exclusive lock on test save file");
        if (hLock != INVALID_HANDLE_VALUE) {
            SaveData loaded; SaveLoadStatus st = SAVE_LOAD_OK; uint32_t fromVer = 99u;
            bool ok = PlatformFS::LoadSaveDataAt(lockPath, loaded, &st, &fromVer);
            CHECK(!ok && st == SAVE_LOAD_IO_ERROR,
                  "Locked save file reports SAVE_LOAD_IO_ERROR instead of SAVE_LOAD_RESET_CORRUPT");
            CloseHandle(hLock);
        }
        // After unlock, exact original file must still load cleanly with SAVE_LOAD_OK (untouched, not backed up/corrupted!)
        SaveData afterUnlock; SaveLoadStatus stOk = SAVE_LOAD_NOT_FOUND;
        CHECK(PlatformFS::LoadSaveDataAt(lockPath, afterUnlock, &stOk) &&
              stOk == SAVE_LOAD_OK && afterUnlock.CountCollected(0) == 11,
              "Unlocked save still loads cleanly with SAVE_LOAD_OK and intact gem bitmap");
        std::remove(lockPath);
        std::remove(lockBak);
    }

    // Drained-basin contiguous oneway plank span + Guide Diver underwater tank integrity
    {
        CHECK(LoadResolvedLevel("levels/level2.txt", g_map, g_pool, 1337u),
              "Load level2.txt for drained-basin plank span check");
        int drainedSpanCount = 0;
        for (int tx = 90; tx <= 118; ++tx) {
            if (g_map.GetBase(tx, 11) == TILE_ONEWAY) {
                if (g_map.IsDrainedBasinOneway(tx, 11)) ++drainedSpanCount;
            }
        }
        CHECK(drainedSpanCount == 6,
              "Level 2 drained basin top-right 6-tile plank all report IsDrainedBasinOneway == true");

        CHECK(LoadResolvedLevel("levels/level4.txt", g_map, g_pool, 1337u),
              "Load level4.txt for overhead bridge exclusion check");
        g_map.TriggerTileAction(12, 10, kRoles[0].abil, 1, false);
        int badOverhead = 0;
        for (int tx = 14; tx <= 42; ++tx) {
            if (g_map.GetBase(tx, 11) == TILE_ONEWAY && g_map.IsDrainedBasinOneway(tx, 11)) {
                ++badOverhead;
            }
        }
        CHECK(badOverhead == 0,
              "Level 4 overhead bridges above drained pool do NOT report IsDrainedBasinOneway");

        Game* g = CreateStaticGameInstance();
        g->RenderScreenForSnapshot(SCR_ROLE_GUIDE, LANG_ZH, 1, true);
        const TileMap& dm = g->GetMap();
        int dryWaterGaps = 0;
        for (int ty = 9; ty <= 14; ++ty) {
            for (int tx = 1; tx < dm.width - 1; ++tx) {
                if (dm.GetBase(tx, ty) == TILE_EMPTY) ++dryWaterGaps;
            }
        }
        CHECK(dryWaterGaps == 0,
              "Guide Diver underwater tank has zero TILE_EMPTY air pockets");

        // H-01: Role Select UiOverlay must NOT draw an opaque box covering the 3 dinosaurs at y=220..258
        g->RenderScreenForSnapshot(SCR_ROLE_SELECT, LANG_ZH, 0, true);
        bool occludesDinos = false;
        const UiOverlay& selUi = g->GetUiOverlay();
        for (int ci = 0; ci < selUi.count; ++ci) {
            const UiCmd& cmd = selUi.cmds[ci];
            if (cmd.type == UI_CMD_BOX && cmd.y <= 222 && (cmd.y + cmd.h) >= 256 && cmd.x <= 200 && (cmd.x + cmd.w) >= 360) {
                occludesDinos = true;
            }
        }
        CHECK(!occludesDinos, "H-01: Role Select bottom hero picker box does not overwrite framebuffer dinosaurs");
        DestroyStaticGameInstance(g);
    }

    // H-02: Underwater continuous swim-up head-bonk on K(56,15) toggles exactly ONCE per contact (no 60Hz oscillation)
    {
        CHECK(LoadResolvedLevel("levels/level2.txt", g_map, g_pool, 1337u),
              "Load level2.txt for underwater head-bonk latch test");
        PlayerState p;
        // Place Diver right below submerged K(56, 15) (tile y=240..256 -> player y=257)
        p.ResetAt(56.0f * 16.0f + 2.0f, 16.0f * 16.0f + 1.0f, 1, kRoles[1]);
        p.inWater = true;
        p.wasInWater = true;
        InputState holdUp;
        int bonkCount = 0;
        for (int t = 0; t < 12; ++t) {
            holdUp.UpdateFromHeld(1u << ACT_JUMP);
            PlayerStepResult sr = StepPlayerPhysics(p, holdUp, kRoles[1], g_map, FIXED_DT);
            p = sr.state;
            if (sr.events.didBonkTile) ++bonkCount;
        }
        CHECK(bonkCount == 1,
              "H-02: Holding swim-up against submerged toggle switch triggers didBonkTile exactly once (zero 60Hz chatter)");
        // Swim slightly down to release contact, keep X aligned under K(56,15) despite right current, then swim back up
        InputState holdDown;
        for (int t = 0; t < 8; ++t) {
            holdDown.UpdateFromHeld(1u << ACT_DOWN);
            p = StepPlayerPhysics(p, holdDown, kRoles[1], g_map, FIXED_DT).state;
            p.pos.x = 56.0f * 16.0f + 2.0f;
            p.vel.x = 0.0f;
        }
        int reBonkCount = 0;
        for (int t = 0; t < 16; ++t) {
            holdUp.UpdateFromHeld(1u << ACT_JUMP);
            PlayerStepResult sr = StepPlayerPhysics(p, holdUp, kRoles[1], g_map, FIXED_DT);
            p = sr.state;
            p.pos.x = 56.0f * 16.0f + 2.0f;
            if (sr.events.didBonkTile) ++reBonkCount;
        }
        CHECK(reBonkCount == 1,
              "H-02: Releasing contact and swimming back up re-triggers bonk cleanly once");
    }

    // M-02 & L-01: Boss preserves Phase 3 combo aim on exact BPHASE_EXECUTE firing tick & TakeDamage returns bool
    {
        CHECK(LoadResolvedLevel("levels/level6_boss.txt", g_map, g_pool, 1337u),
              "Load level6_boss.txt for Boss execute-tick aim & invuln TakeDamage test");
        BossState b;
        b.Reset(20.0f * 16.0f, 8.0f * 16.0f, g_map, BOSS_AI_HYBRID_NN);
        CHECK(b.TakeDamage(2) && !b.TakeDamage(2),
              "L-01: BossState::TakeDamage returns true on real hit and false during invulnTimer > 0");
        b.invulnTimer = 0.0f;
        b.hp = 10; b.arenaPhase = 3;
        b.phase = BPHASE_EXECUTE; b.moveFired = false; b.comboStep = 1;
        b.currentMove = BM_ANTI_AIR_ARC; b.phaseTimer = 0.30f;
        const Vec2 savedAim = { 92.0f, 64.0f };
        b.predictedTarget = savedAim;
        PlayerState pl; pl.ResetAt(360.0f, 160.0f, 1, kRoles[0]);
        InputState idle; idle.UpdateFromHeld(0);
        SeededRng rng; rng.Seed(1337u);
        g_pool.Clear();
        StepBossAI(b, pl, idle, kRoles[0], g_map, g_pool, rng, FIXED_DT);
        CHECK(AbsF(b.predictedTarget.x - savedAim.x) < 0.01f && AbsF(b.predictedTarget.y - savedAim.y) < 0.01f,
              "M-02: Boss keeps Phase 3 queuedComboAim intact on exact BPHASE_EXECUTE firing tick");
    }

    // Win32 WM_SYSKEYDOWN Alt+Enter vs Alt+F4 forwarding, IME VK_PROCESSKEY, and SIZE_MINIMIZED guard
    {
        Win32Platform plat;
        int origW = 0, origH = 0;
        plat.GetClientSize(origW, origH);
        plat.DispatchMessageForTest(nullptr, WM_SIZE, SIZE_MINIMIZED, 0);
        int afterMinW = 0, afterMinH = 0;
        plat.GetClientSize(afterMinW, afterMinH);
        CHECK(afterMinW == origW && afterMinH == origH && afterMinW > 1 && afterMinH > 1,
              "L-04: Win32 WM_SIZE(SIZE_MINIMIZED) preserves client dimensions instead of clamping to 1x1");
        const intptr_t altBit = (1LL << 29);
        plat.DispatchMessageForTest(nullptr, WM_SYSKEYDOWN, VK_RETURN, altBit);
        CHECK(plat.ConsumeFullscreenToggle(),
              "Win32 WM_SYSKEYDOWN Alt+Enter still triggers fullscreen toggle");
        plat.DispatchMessageForTest(nullptr, WM_SYSKEYDOWN, VK_F4, altBit);
        CHECK(!plat.ConsumeFullscreenToggle() && !plat.ConsumeConfirm() && plat.ConsumeLastKeyDown() == 0,
              "Win32 WM_SYSKEYDOWN Alt+F4 is forwarded to DefWindowProcW instead of being swallowed");
        plat.DispatchMessageForTest(nullptr, WM_KEYDOWN, 0xE5u, 0);
        CHECK(plat.ConsumeLastKeyDown() == 0,
              "R4-05: Win32 WM_KEYDOWN ignores VK_PROCESSKEY (0xE5) from CJK IME");
    }
    // Win32 Unicode/UTF-8 save path roundtrip
    {
        wchar_t wTmp[520] = {};
        GetTempPathW(520, wTmp);
        char tmpUtf8[520] = {};
        int n = WideCharToMultiByte(CP_UTF8, 0, wTmp, -1, tmpUtf8, static_cast<int>(sizeof(tmpUtf8)), nullptr, nullptr);
        if (n > 1) {
            char uniSave[520] = {};
            // UTF-8 bytes for "测试" = \xE6\xB5\x8B\xE8\xAF\x95
            std::snprintf(uniSave, sizeof(uniSave), "%sdino_\xE6\xB5\x8B\xE8\xAF\x95_save_%lu.dat",
                          tmpUtf8, static_cast<unsigned long>(GetCurrentProcessId()));
            SaveData sOut; sOut.SetDefaults();
            sOut.cleared[1][2] = 1;
            sOut.collectedGems[1] = 0xFFULL;
            SaveData sIn; SaveLoadStatus st = SAVE_LOAD_NOT_FOUND;
            bool wOk = PlatformFS::WriteSaveDataAt(uniSave, sOut);
            bool rOk = PlatformFS::LoadSaveDataAt(uniSave, sIn, &st);
            CHECK(wOk && rOk && st == SAVE_LOAD_OK && sIn.cleared[1][2] == 1 && sIn.CountCollected(1) == 8,
                  "R2-05: Win32 Unicode/UTF-8 save path roundtrip succeeds regardless of ANSI codepage");
            wchar_t wUni[520] = {};
            if (MultiByteToWideChar(CP_UTF8, 0, uniSave, -1, wUni, 520) > 0) DeleteFileW(wUni);
        }
    }
#endif
}

static void TestEndingCgStatsAndCredits() {
    std::printf("[Test] Ending CG (Boss Defeat Burst + Reunion), Summary Stats & Credits Scroll...\n");
    Game* g = CreateStaticGameInstance();
    g->SetPlatformForTest(nullptr);
    g->MutableSaveForTest().SetDefaults();

    // 1. Defeating Level 6 Boss while alive persists victory, clears stomp invuln blink, and enters SCR_ENDING_CG.
    CHECK(g->LoadLevel(5, 0, 1337u, false), "Ending: Loaded Level 6 Boss Arena");
    g->SetScreenForTest(SCR_PLAYING);
    {
        PlayerState& p = g->MutablePlayerForTest();
        BossState& b = g->MutableBossForTest();
        EntityPool& ents = g->MutableEntitiesForTest();
        p.ResetAt(6.0f * 16.0f, b.floorY - p.h, 1, kRoles[0]);
        p.alive = true; p.hp = 3; p.invulnTimer = 0.25f;
        b.hp = 1; b.invulnTimer = 0.0f; b.active = true; b.defeated = false;
        ents.Clear();
        ents.Spawn(ENT_PLAYER_SHOT, b.pos.x + 6.0f, b.pos.y + 6.0f, 8.0f, 8.0f, 0.0f, 0.0f, 0u);
        InputState idle; idle.UpdateFromHeld(0);
        g->StepGameplayTick(idle);
        CHECK(g->GetScreen() == SCR_ENDING_CG && g->GetBoss().defeated && g->GetSave().cleared[5][0] == 1 &&
              g->GetPlayer().invulnTimer == 0.0f,
              "Ending: Defeating Level 6 Boss saves clear, clears player blink invuln, and enters SCR_ENDING_CG");
    }

    // 2. Act 1 Boss defeat burst: Boss stays in place flashing and dissolves into particles at t >= 1.12s.
    {
        float xBefore = g->GetBoss().pos.x;
        g->StepEndingTicksForTest(80, false, false, false); // 1.33s into Act 1 (past 1.12s dissolve)
        CHECK(g->GetScreen() == SCR_ENDING_CG && !g->GetBoss().active && g->GetBoss().pos.x == xBefore,
              "Ending: Boss dissolves cleanly in place during Act 1 defeat burst without retreating");
        // Advance past Act 2 (total > 6.55s) -> auto-transitions to SCR_ENDING_STATS
        g->StepEndingTicksForTest(340, false, false, false);
        CHECK(g->GetScreen() == SCR_ENDING_STATS,
              "Ending: CG Act 2 reunion & fireworks auto-transitions cleanly to SCR_ENDING_STATS");
    }

    // 3. Stats -> Credits scroll, hold-to-accelerate, and auto-stop at curtain-call buttons.
    {
        g->StepEndingTicksForTest(20, false, false, false); // Clear settle guard
        g->StepEndingTicksForTest(1, false, true, false);   // Confirm -> enter SCR_ENDING_CREDITS
        CHECK(g->GetScreen() == SCR_ENDING_CREDITS && !g->IsEndingCreditsDoneForTest(),
              "Ending: Confirming on SCR_ENDING_STATS starts SCR_ENDING_CREDITS scroll");

        float s0 = g->GetEndingCreditsScrollForTest();
        g->StepEndingTicksForTest(30, false, false, false); // 0.5s normal scroll
        float dNormal = g->GetEndingCreditsScrollForTest() - s0;
        float s1 = g->GetEndingCreditsScrollForTest();
        g->StepEndingTicksForTest(30, true, false, false);  // 0.5s held-direction accelerated scroll
        float dAccel = g->GetEndingCreditsScrollForTest() - s1;
        CHECK(dAccel > dNormal * 3.0f,
              "Ending: Holding direction key accelerates credits scroll (>3x speed)");

        // Continue accelerated scroll until auto-stop
        g->StepEndingTicksForTest(400, true, false, false);
        CHECK(g->IsEndingCreditsDoneForTest() && g->GetScreen() == SCR_ENDING_CREDITS,
              "Ending: Credits scroll auto-stops cleanly at curtain-call buttons");
    }

    // 4. Snapshot rendering & exact credits text presence (zero UiOverlay overflow).
    {
        g->RenderScreenForSnapshot(SCR_ENDING_CG, LANG_ZH, 0, true);
        CHECK(g->GetUiOverlay().count > 0 && g->GetUiOverlay().count <= UiOverlay::MAX_CMDS,
              "Ending: SCR_ENDING_CG Act 1 snapshot renders within UiOverlay budget");

        g->RenderScreenForSnapshot(SCR_ENDING_STATS, LANG_ZH, 0, true);
        CHECK(g->GetUiOverlay().count > 0 && g->GetUiOverlay().count <= UiOverlay::MAX_CMDS,
              "Ending: SCR_ENDING_STATS snapshot renders within UiOverlay budget");

        g->RenderScreenForSnapshot(SCR_ENDING_CREDITS, LANG_ZH, 0, true);
        const UiOverlay& uiMid = g->GetUiOverlay();
        bool sawProducer = false, sawDev = false, sawSpec = false;
        for (int i = 0; i < uiMid.count; ++i) {
            if (uiMid.cmds[i].type != UI_CMD_TEXT) continue;
            if (std::strstr(uiMid.cmds[i].text, "赵相机b")) sawProducer = true;
            if (std::strstr(uiMid.cmds[i].text, "模拟咔嚓")) sawDev = true;
            if (std::strstr(uiMid.cmds[i].text, "8itlab/genshin-miliastra-mcp")) sawSpec = true;
        }
        CHECK(sawProducer && sawDev && sawSpec,
              "Ending: SCR_ENDING_CREDITS renders producer, frontend/maintenance, and special-thanks credits");

        g->RenderScreenForSnapshot(SCR_ENDING_CREDITS, LANG_ZH, 1, true);
        const UiOverlay& uiEnd = g->GetUiOverlay();
        bool sawExit = false, sawStage1 = false, sawBoss = false, sawSelect = false;
        for (int i = 0; i < uiEnd.count; ++i) {
            if (uiEnd.cmds[i].type != UI_CMD_TEXT) continue;
            if (std::strstr(uiEnd.cmds[i].text, "完成结算")) sawExit = true;
            if (std::strstr(uiEnd.cmds[i].text, "重返第 1 关")) sawStage1 = true;
            if (std::strstr(uiEnd.cmds[i].text, "再战首领")) sawBoss = true;
            if (std::strstr(uiEnd.cmds[i].text, "返回选关")) sawSelect = true;
        }
        CHECK(sawExit && sawStage1 && sawBoss && sawSelect,
              "Ending: Curtain-call stop panel renders all 4 final action buttons");
    }

#ifdef _WIN32
    {
        Win32Platform plat;
        plat.DispatchMessageForTest(nullptr, WM_LBUTTONDOWN, 0, 0);
        CHECK(plat.IsPointerHeld() && plat.ConsumePointerClick(),
              "Ending: Win32 WM_LBUTTONDOWN sets pointerHeld & queues pointerClick");
        plat.DispatchMessageForTest(nullptr, WM_CAPTURECHANGED, 0, 0);
        CHECK(!plat.IsPointerHeld(),
              "Ending: Win32 WM_CAPTURECHANGED clears pointerHeld so drag-out release never sticks acceleration");
        plat.DispatchMessageForTest(nullptr, WM_LBUTTONDOWN, 0, 0);
        plat.DispatchMessageForTest(nullptr, WM_KILLFOCUS, 0, 0);
        CHECK(!plat.IsPointerHeld(),
              "Ending: Win32 WM_KILLFOCUS clears pointerHeld so focus loss never sticks acceleration");
    }
#endif

    DestroyStaticGameInstance(g);
}

int main(int argc, char** argv) {
    std::printf("========================================================================\n");
    std::printf("  DINO ADVENTURE - FULL VERIFICATION SUITE (1080p + ZH/EN + All Fixes)\n");
    std::printf("========================================================================\n");

    TestCorePhysicsAndWaterBreachSpikes();
    TestSaveRoundtripAndI18nAndMechanisms();
    TestBoss8MovesWaterHitsAndPhases();
    TestZeroAllocPerfAndStaticRam();
    TestReviewFixInvariants();
    TestEndingCgStatsAndCredits();

    if (argc >= 3 && std::strcmp(argv[1], "--dump") == 0) {
        if (Dump1080pVisualSnapshots(argv[2])) {
            std::printf("  Dumped true 1920x1080 Chinese visual snapshots to %s\n", argv[2]);
        } else {
            ++g_failed;
            std::printf("  [FAIL] Failed to dump one or more 1080p visual snapshots to %s\n", argv[2]);
        }
    }

    std::printf("========================================================================\n");
    std::printf("  RESULT: %d passed, %d failed\n", g_passed, g_failed);
    std::printf("========================================================================\n");
    return (g_failed == 0) ? 0 : 1;
}
