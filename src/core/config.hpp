#pragma once

#include "core/types.hpp"
#include "core/input.hpp"
#include <cstdint>
#include <cstring>

namespace dino {

enum SaveLoadStatus : uint8_t {
    SAVE_LOAD_OK = 0,
    SAVE_LOAD_NOT_FOUND,
    SAVE_LOAD_MIGRATED,      // Legacy v1/v2 upgraded to CURRENT_VERSION
    SAVE_LOAD_RESET_CORRUPT, // Corrupt or unsupported version; backed up to .bak
    SAVE_LOAD_IO_ERROR       // Existing file could not be opened/read (lock or permissions)
};

struct SaveHeader {
    uint32_t magic   = 0u;
    uint32_t version = 0u;
};

// Legacy v1 binary layout (5 levels, 8 actions) for v1 -> v3 migration.
struct SaveDataV1 {
    static constexpr int LEGACY_LEVELS  = 5;
    static constexpr int LEGACY_ACTIONS = 8;

    uint32_t magic;
    uint32_t version; // 1u

    uint8_t  unlockedLevel;
    uint8_t  lastRole;
    uint8_t  lastLevel;
    uint8_t  muted;

    uint8_t  cleared[LEGACY_LEVELS][NUM_ROLES];
    uint32_t bestTicks[LEGACY_LEVELS][NUM_ROLES];

    uint64_t collectedGems[LEGACY_LEVELS];
    uint8_t  totalGemsKnown[LEGACY_LEVELS];

    uint16_t primaryKeys[LEGACY_ACTIONS];
    uint16_t secondaryKeys[LEGACY_ACTIONS];
};

// Legacy v2 binary layout (6 levels, 10 actions) for v2 -> v3 migration.
struct SaveDataV2 {
    uint32_t magic;
    uint32_t version; // 2u

    uint8_t  unlockedLevel;
    uint8_t  lastRole;
    uint8_t  lastLevel;
    uint8_t  muted;

    uint8_t  cleared[MAX_LEVELS][NUM_ROLES];
    uint32_t bestTicks[MAX_LEVELS][NUM_ROLES];

    uint64_t collectedGems[MAX_LEVELS];
    uint8_t  totalGemsKnown[MAX_LEVELS];

    KeyBindings keys;
};

// Persistent POD save schema (v3).
struct SaveData {
    static constexpr uint32_t MAGIC           = 0x4F4E4944u; // "DINO"
    static constexpr uint32_t CURRENT_VERSION = 3u;

    uint32_t magic   = MAGIC;
    uint32_t version = CURRENT_VERSION;

    uint8_t  unlockedLevel = 0;
    uint8_t  lastRole      = 0;
    uint8_t  lastLevel     = 0;
    uint8_t  muted         = 0;
    uint8_t  lang          = LANG_ZH;
    uint8_t  displayMode   = DISP_1080P_WINDOW;
    uint8_t  secretCleared[MAX_LEVELS];

    uint8_t  cleared[MAX_LEVELS][NUM_ROLES];
    uint32_t bestTicks[MAX_LEVELS][NUM_ROLES];

    uint64_t collectedGems[MAX_LEVELS];
    uint8_t  totalGemsKnown[MAX_LEVELS];

    KeyBindings keys;

    void SetDefaults() noexcept {
        std::memset(this, 0, sizeof(SaveData));
        magic         = MAGIC;
        version       = CURRENT_VERSION;
        unlockedLevel = MAX_LEVELS - 1;
        lastRole      = 0;
        lastLevel     = 0;
        muted         = 0;
        lang          = LANG_ZH;
        displayMode   = DISP_1080P_WINDOW;
        keys.SetDefaults();
    }

    void Sanitize() noexcept {
        magic   = MAGIC;
        version = CURRENT_VERSION;
        if (unlockedLevel >= MAX_LEVELS) unlockedLevel = MAX_LEVELS - 1;
        if (lastRole >= NUM_ROLES)       lastRole      = 0;
        if (lastLevel >= MAX_LEVELS)     lastLevel     = 0;
        muted = muted ? 1u : 0u;
        if (lang > LANG_EN)              lang          = LANG_ZH;
        if (displayMode >= DISP_MODE_COUNT) displayMode = DISP_1080P_WINDOW;
        for (int lv = 0; lv < MAX_LEVELS; ++lv) {
            secretCleared[lv] = secretCleared[lv] ? 1u : 0u;
            for (int r = 0; r < NUM_ROLES; ++r) {
                cleared[lv][r] = cleared[lv][r] ? 1u : 0u;
            }
        }
        // Guard against zeroed key bindings from partial/uninitialized legacy saves
        if (keys.primary[ACT_LEFT] == 0 || keys.primary[ACT_RIGHT] == 0 || keys.primary[ACT_JUMP] == 0) {
            keys.SetDefaults();
        }
    }

    int CountCollected(int levelIdx) const noexcept {
        if (levelIdx < 0 || levelIdx >= MAX_LEVELS) return 0;
        uint64_t m = collectedGems[levelIdx];
        int c = 0;
        while (m) { m &= (m - 1); ++c; }
        return c;
    }

    bool IsAllGemsCollected(int levelIdx, int fallbackTotal = 0) const noexcept {
        if (levelIdx < 0 || levelIdx >= MAX_LEVELS) return false;
        int total = (totalGemsKnown[levelIdx] > 0) ? static_cast<int>(totalGemsKnown[levelIdx]) : fallbackTotal;
        return total > 0 && CountCollected(levelIdx) >= total;
    }
};

inline void MigrateSaveV1ToV3(const SaveDataV1& old, SaveData& out) noexcept {
    out.SetDefaults();
    out.unlockedLevel = (old.unlockedLevel < MAX_LEVELS) ? old.unlockedLevel : (MAX_LEVELS - 1);
    out.lastRole      = old.lastRole;
    out.lastLevel     = old.lastLevel;
    out.muted         = old.muted;
    for (int lv = 0; lv < SaveDataV1::LEGACY_LEVELS; ++lv) {
        for (int r = 0; r < NUM_ROLES; ++r) {
            out.cleared[lv][r]   = old.cleared[lv][r];
            out.bestTicks[lv][r] = old.bestTicks[lv][r];
        }
        out.collectedGems[lv]  = old.collectedGems[lv];
        out.totalGemsKnown[lv] = old.totalGemsKnown[lv];
    }
    // v1 stored ACT_PAUSE at index 7 (no ACT_SHOOT or ACT_SWITCH_ROLE)
    for (int a = 0; a < 7; ++a) {
        if (old.primaryKeys[a])   out.keys.primary[a]   = old.primaryKeys[a];
        if (old.secondaryKeys[a]) out.keys.secondary[a] = old.secondaryKeys[a];
    }
    if (old.primaryKeys[7])   out.keys.primary[ACT_PAUSE]   = old.primaryKeys[7];
    if (old.secondaryKeys[7]) out.keys.secondary[ACT_PAUSE] = old.secondaryKeys[7];
    out.Sanitize();
}

inline void MigrateSaveV2ToV3(const SaveDataV2& old, SaveData& out) noexcept {
    out.SetDefaults();
    out.unlockedLevel = old.unlockedLevel;
    out.lastRole      = old.lastRole;
    out.lastLevel     = old.lastLevel;
    out.muted         = old.muted;
    std::memcpy(out.cleared,        old.cleared,        sizeof(out.cleared));
    std::memcpy(out.bestTicks,      old.bestTicks,      sizeof(out.bestTicks));
    std::memcpy(out.collectedGems,  old.collectedGems,  sizeof(out.collectedGems));
    std::memcpy(out.totalGemsKnown, old.totalGemsKnown, sizeof(out.totalGemsKnown));
    out.keys = old.keys;
    out.Sanitize();
}

static_assert(sizeof(SaveDataV1) < sizeof(SaveDataV2), "SaveDataV1 and SaveDataV2 sizes must remain distinct");
static_assert(sizeof(SaveDataV2) < sizeof(SaveData),   "SaveDataV2 and SaveData v3 sizes must remain distinct");

} // namespace dino
