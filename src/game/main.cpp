#include "core/alloc_tracker.hpp"
#include "game/game.hpp"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>

// Global operator new/delete hooks for AllocStats tracking.
void* operator new(std::size_t sz) {
    void* p = std::malloc(sz ? sz : 1);
    if (!p) throw std::bad_alloc();
    dino::AllocStats::OnAllocPtr(p, sz);
    return p;
}

void operator delete(void* p) noexcept {
    if (p) {
        dino::AllocStats::OnFreePtr(p, 0);
        std::free(p);
    }
}

void operator delete(void* p, std::size_t sz) noexcept {
    if (p) {
        dino::AllocStats::OnFreePtr(p, sz);
        std::free(p);
    }
}

int main(int argc, char** argv) {
    dino::Game* game = dino::CreateStaticGameInstance();

    // Offline 1920x1080 UI verification dump: dino_mario.exe --dump-screens <dir>
    if (argc >= 3 && std::strcmp(argv[1], "--dump-screens") == 0) {
        char path[320];
        bool allOk = true;
        auto dumpOne = [&](const char* fname, dino::GameScreen scr, dino::Language lang, int gPage = 0) {
            game->RenderScreenForSnapshot(scr, lang, gPage);
            std::snprintf(path, sizeof(path), "%s/%s", argv[2], fname);
            if (!dino::PlatformFS::RenderSnapshot1080pBmp(path, game->GetRenderer().Framebuffer(), &game->GetUiOverlay())) {
                allOk = false;
            }
        };
        dumpOne("ui1080_title_zh.bmp",  dino::SCR_TITLE,       dino::LANG_ZH);
        dumpOne("ui1080_title_en.bmp",  dino::SCR_TITLE,       dino::LANG_EN);
        dumpOne("ui1080_guide1_zh.bmp", dino::SCR_ROLE_GUIDE,  dino::LANG_ZH, 0);
        dumpOne("ui1080_guide2_zh.bmp", dino::SCR_ROLE_GUIDE,  dino::LANG_ZH, 1);
        dumpOne("ui1080_guide3_zh.bmp", dino::SCR_ROLE_GUIDE,  dino::LANG_ZH, 2);
        dumpOne("ui1080_guide4_zh.bmp", dino::SCR_ROLE_GUIDE,  dino::LANG_ZH, 3);
        dumpOne("ui1080_select_zh.bmp",      dino::SCR_ROLE_SELECT,    dino::LANG_ZH);
        dumpOne("ui1080_clear_zh.bmp",       dino::SCR_LEVEL_CLEAR,    dino::LANG_ZH);
        dumpOne("ui1080_ending_cg1_zh.bmp",  dino::SCR_ENDING_CG,      dino::LANG_ZH, 0);
        dumpOne("ui1080_ending_cg2_zh.bmp",  dino::SCR_ENDING_CG,      dino::LANG_ZH, 1);
        dumpOne("ui1080_ending_stats_zh.bmp",dino::SCR_ENDING_STATS,   dino::LANG_ZH, 0);
        dumpOne("ui1080_ending_cred1_zh.bmp",dino::SCR_ENDING_CREDITS, dino::LANG_ZH, 0);
        dumpOne("ui1080_ending_cred2_zh.bmp",dino::SCR_ENDING_CREDITS, dino::LANG_ZH, 1);

        dino::DestroyStaticGameInstance(game);
        return allOk ? 0 : 1;
    }

    if (!game->Init()) {
        dino::DestroyStaticGameInstance(game);
        return 1;
    }
    if (argc >= 2 && std::strcmp(argv[1], "--preview-ending") == 0) {
        game->StartEndingPreview();
    }
    game->Run();
    game->Shutdown();
    dino::DestroyStaticGameInstance(game);
    return 0;
}
