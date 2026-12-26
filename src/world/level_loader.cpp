#include "world/level_loader.hpp"
#include "math/rng.hpp"
#include "core/log.hpp"
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace dino {

namespace {

inline void CopyStrSafe(char* dst, size_t dstCap, const char* src, size_t srcLen) noexcept {
    if (dstCap == 0) return;
    size_t n = (srcLen < dstCap - 1) ? srcLen : (dstCap - 1);
    std::memcpy(dst, src, n);
    dst[n] = '\0';
}

inline bool StartsWith(const char* s, const char* prefix) noexcept {
    while (*prefix) {
        if (*s++ != *prefix++) return false;
    }
    return true;
}

inline TileId CharToTile(char c) noexcept {
    switch (c) {
        case '.': return TILE_EMPTY;
        case '#': return TILE_SOLID;
        case 'G': return TILE_GRASS;
        case '-': return TILE_ONEWAY;
        case 'B': return TILE_BRICK;
        case '?': return TILE_QBLOCK;
        case '~': return TILE_WATER;
        case '>': return TILE_CURRENT_R;
        case '<': return TILE_CURRENT_L;
        case '^': return TILE_CURRENT_U;
        case '=': return TILE_WATER_GRATE;
        case 'F': return TILE_FLIP_FLOOR;
        case 'U': return TILE_FLIP_CEIL;
        case 'A': return TILE_SPIKE_UP;
        case 'V': return TILE_SPIKE_DOWN;
        case 'D': return TILE_GATE;
        case 'd': return TILE_GATE_B;
        case 'S': return TILE_SWITCH_FLOOR;
        case 'T': return TILE_SWITCH_CEIL;
        case 'K': return TILE_SWITCH_TOGGLE;
        case 'v': return TILE_VALVE;
        case '@': return TILE_DELAY_PAD;
        case 'a': return TILE_RUNE_SW_1;
        case 'b': return TILE_RUNE_SW_2;
        case 'c': return TILE_RUNE_SW_3;
        case 'i': return TILE_RUNE_SW_4;
        case 'j': return TILE_RUNE_SW_5;
        case 'W': return TILE_CLUE_WALL;
        case ':': return TILE_FLOOD_ZONE;
        case 'O': return TILE_BUBBLE;
        case 'C': return TILE_CHECKPOINT;
        case 'X': return TILE_GOAL;
        case '!': return TILE_SHOWCASE;
        case '|': return TILE_BOUNDARY;
        case 'Z': return TILE_GATE_PUZZLE;
        case 'Q': return TILE_SHOOT_TARGET;
        case 'n': return TILE_SIGN;
        case 'Y': return TILE_SECRET_GOAL;
        default:  return TILE_EMPTY;
    }
}

inline bool IsWaterChar(char c) noexcept {
    return c == '~' || c == '>' || c == '<' || c == '^' || c == 'O' || c == '=' || c == ':';
}

} // namespace

bool LoadLevelFromMemory(const char* data, TileMap& outMap, EntityPool& outPool, uint32_t seed) noexcept {
    if (!data) return false;

    SeededRng rng;
    rng.Seed(seed);

    const char* mapRows[MAX_MAP_H];
    int         mapRowLens[MAX_MAP_H];
    int         rowCount = 0;
    int         maxRowW  = 0;
    bool        inMap    = false;
    const char* p        = data;
    uint8_t     signBase = 0;

    // Parse into locals first so invalid input leaves caller's map/pool untouched.
    char       metaName[64]     = {};
    char       metaThemeTag[32] = {};
    uint8_t    metaThemeId      = 0;
    bool       metaIsBoss       = false;
    int8_t     metaInitGrav     = 1;
    bool       metaInitFlood    = false;
    PuzzleMode metaPuzzleMode   = PUZ_NONE;
    bool       hasMetaSeq       = false;
    uint8_t    metaSeq[3]       = {1, 2, 0};

    struct PendingEnt { EntityKind kind; int tx; int ty; };
    PendingEnt pendingEnts[128];
    int pendingEntCount = 0;

    struct BonusSlot { int tx; int ty; };
    BonusSlot bonusSlots[16];
    int bonusSlotCount = 0;

    while (*p) {
        const char* lineStart = p;
        while (*p && *p != '\n' && *p != '\r') ++p;
        size_t len = static_cast<size_t>(p - lineStart);
        while (*p == '\r' || *p == '\n') ++p;

        if (!inMap) {
            if (len == 0 || lineStart[0] == ';' || (lineStart[0] == '/' && len > 1 && lineStart[1] == '/')) {
                continue;
            }
            if (StartsWith(lineStart, "NAME:")) {
                const char* v = lineStart + 5; size_t vl = len - 5;
                while (vl > 0 && (*v == ' ' || *v == '\t')) { ++v; --vl; }
                CopyStrSafe(metaName, sizeof(metaName), v, vl);
            } else if (StartsWith(lineStart, "THEME:")) {
                int th = std::atoi(lineStart + 6);
                metaThemeId = static_cast<uint8_t>((th >= 0 && th < 5) ? th : 0);
            } else if (StartsWith(lineStart, "TAG:")) {
                const char* v = lineStart + 4; size_t vl = len - 4;
                while (vl > 0 && (*v == ' ' || *v == '\t')) { ++v; --vl; }
                CopyStrSafe(metaThemeTag, sizeof(metaThemeTag), v, vl);
            } else if (StartsWith(lineStart, "BOSS:")) {
                metaIsBoss = (std::atoi(lineStart + 5) != 0);
            } else if (StartsWith(lineStart, "INIT_GRAV:")) {
                int g = std::atoi(lineStart + 10);
                metaInitGrav = (g < 0) ? -1 : 1;
            } else if (StartsWith(lineStart, "INIT_FLOOD:")) {
                metaInitFlood = (std::atoi(lineStart + 11) != 0);
            } else if (StartsWith(lineStart, "SIGN_BASE:")) {
                int sb = std::atoi(lineStart + 10);
                signBase = static_cast<uint8_t>((sb >= 0 && sb <= 9) ? sb : 0);
            } else if (StartsWith(lineStart, "PUZZLE:")) {
                char pbuf[24] = {};
                CopyStrSafe(pbuf, sizeof(pbuf), lineStart + 7, len - 7);
                if (std::strstr(pbuf, "SEQ"))         metaPuzzleMode = PUZ_SEQUENCE;
                else if (std::strstr(pbuf, "3SAT"))   metaPuzzleMode = PUZ_3SAT;
                else if (std::strstr(pbuf, "SUBSET")) metaPuzzleMode = PUZ_SUBSET_SUM;
            } else if (StartsWith(lineStart, "SEQ:")) {
                int s0 = 1, s1 = 2, s2 = 0;
                char tmp[32] = {};
                CopyStrSafe(tmp, sizeof(tmp), lineStart + 4, len - 4);
                if (std::sscanf(tmp, "%d %d %d", &s0, &s1, &s2) == 3 &&
                    s0 >= 0 && s0 <= 2 && s1 >= 0 && s1 <= 2 && s2 >= 0 && s2 <= 2) {
                    metaSeq[0] = static_cast<uint8_t>(s0);
                    metaSeq[1] = static_cast<uint8_t>(s1);
                    metaSeq[2] = static_cast<uint8_t>(s2);
                    hasMetaSeq = true;
                }
            } else if (StartsWith(lineStart, "MAP_BEGIN")) {
                inMap = true;
            } else if (StartsWith(lineStart, "ENTITY:")) {
                char kindBuf[24] = {};
                int tx = 0, ty = 0;
                char tmp[96] = {};
                CopyStrSafe(tmp, sizeof(tmp), lineStart + 7, len - 7);
                if (std::sscanf(tmp, "%23s %d %d", kindBuf, &tx, &ty) == 3 && pendingEntCount < 128) {
                    EntityKind k = ENT_NONE;
                    if (std::strcmp(kindBuf, "walker") == 0)       k = ENT_WALKER;
                    else if (std::strcmp(kindBuf, "flyer") == 0)   k = ENT_FLYER;
                    else if (std::strcmp(kindBuf, "swimmer") == 0) k = ENT_SWIMMER;
                    else if (std::strcmp(kindBuf, "heart") == 0)   k = ENT_HEART_PICKUP;
                    else if (std::strcmp(kindBuf, "berry") == 0)   k = ENT_BERRY_PICKUP;
                    else if (std::strcmp(kindBuf, "raft") == 0)    k = ENT_FLOAT_RAFT;
                    else if (std::strcmp(kindBuf, "chaser") == 0)  k = ENT_CHASER;
                    else if (std::strcmp(kindBuf, "vehicle") == 0) k = ENT_VEHICLE;
                    if (k != ENT_NONE) pendingEnts[pendingEntCount++] = {k, tx, ty};
                }
            }
        } else {
            if (StartsWith(lineStart, "MAP_END")) {
                inMap = false;
                continue;
            }
            if (len == 0 || lineStart[0] == ';') continue;
            if (rowCount < MAX_MAP_H) {
                int w = static_cast<int>(len);
                if (w > MAX_MAP_W) w = MAX_MAP_W;
                mapRows[rowCount] = lineStart;
                mapRowLens[rowCount] = w;
                if (w > maxRowW) maxRowW = w;
                ++rowCount;
            }
        }
    }

    if (rowCount <= 0 || maxRowW <= 0) return false;

    outMap.Clear();
    outPool.Clear();
    CopyStrSafe(outMap.name, sizeof(outMap.name), metaName, std::strlen(metaName));
    CopyStrSafe(outMap.themeTag, sizeof(outMap.themeTag), metaThemeTag, std::strlen(metaThemeTag));
    outMap.themeId     = metaThemeId;
    outMap.isBossArena = metaIsBoss;
    outMap.initGravDir = metaInitGrav;
    outMap.initFlooded = metaInitFlood;
    outMap.floodActive = metaInitFlood;
    outMap.puzzleMode  = metaPuzzleMode;
    if (hasMetaSeq) {
        outMap.seqExpected[0] = metaSeq[0];
        outMap.seqExpected[1] = metaSeq[1];
        outMap.seqExpected[2] = metaSeq[2];
    }
    outMap.width  = maxRowW;
    outMap.height = rowCount;
    if (outMap.spawnTileX < 0) outMap.spawnTileX = 0;
    else if (outMap.spawnTileX >= maxRowW) outMap.spawnTileX = maxRowW - 1;
    if (outMap.spawnTileY < 0) outMap.spawnTileY = 0;
    else if (outMap.spawnTileY >= rowCount) outMap.spawnTileY = rowCount - 1;

    uint8_t nextGemIdx = 0;
    struct RawSign { int tx; int ty; };
    RawSign rawSigns[12];
    int rawSignCount = 0;
    for (int y = 0; y < rowCount; ++y) {
        const char* row = mapRows[y];
        int rw = mapRowLens[y];
        for (int x = 0; x < maxRowW; ++x) {
            char c = (x < rw) ? row[x] : '.';
            TileId tid = CharToTile(c);

            if (c == 'P') {
                outMap.spawnTileX = x;
                outMap.spawnTileY = y;
                tid = TILE_EMPTY;
            } else if (c == 'n') {
                if (rawSignCount < 12) rawSigns[rawSignCount++] = {x, y};
                tid = TILE_SIGN;
            } else if (c == '*' || c == '1' || c == '2' || c == '3') {
                uint8_t kind = (c == '1') ? 1 : ((c == '2') ? 2 : ((c == '3') ? 3 : 0));
                if (nextGemIdx < 64) outMap.SetGem(x, y, nextGemIdx++, kind);
                bool leftW  = (x > 0 && x - 1 < rw && IsWaterChar(row[x - 1]));
                bool rightW = (x + 1 < rw && IsWaterChar(row[x + 1]));
                tid = (leftW || rightW) ? TILE_WATER : TILE_EMPTY;
            } else if (c == 'e') {
                static constexpr float kPatrolSpeeds[3] = {-38.0f, -52.0f, +46.0f};
                float vx = kPatrolSpeeds[rng.NextInt(3)];
                outPool.Spawn(ENT_WALKER, static_cast<float>(x * TILE_SIZE + 1), static_cast<float>(y * TILE_SIZE + 2), 14.0f, 14.0f, vx, 0.0f);
                tid = TILE_EMPTY;
            } else if (c == 'f') {
                static constexpr float kFlyPhase[3] = {0.0f, 1.1f, 2.2f};
                uint16_t id = outPool.Spawn(ENT_FLYER, static_cast<float>(x * TILE_SIZE + 1), static_cast<float>(y * TILE_SIZE + 2), 14.0f, 12.0f, 0.0f, 0.0f);
                if (id != INVALID_ENTITY) outPool.timer[id] = kFlyPhase[rng.NextInt(3)];
                tid = TILE_EMPTY;
            } else if (c == 'w') {
                static constexpr float kSwimSpeeds[3] = {-36.0f, -52.0f, +44.0f};
                float vx = kSwimSpeeds[rng.NextInt(3)];
                outPool.Spawn(ENT_SWIMMER, static_cast<float>(x * TILE_SIZE + 1), static_cast<float>(y * TILE_SIZE + 2), 14.0f, 12.0f, vx, 0.0f);
                tid = TILE_WATER;
            } else if (c == 'h') {
                outPool.Spawn(ENT_HEART_PICKUP, static_cast<float>(x * TILE_SIZE + 3), static_cast<float>(y * TILE_SIZE + 3), 10.0f, 10.0f, 0.0f, 0.0f);
                tid = TILE_EMPTY;
            } else if (c == 'm') {
                if (bonusSlotCount < 16) bonusSlots[bonusSlotCount++] = {x, y};
                tid = TILE_EMPTY;
            } else if (c == 'R') {
                outPool.Spawn(ENT_FLOAT_RAFT, static_cast<float>(x * TILE_SIZE), static_cast<float>(y * TILE_SIZE), 32.0f, 10.0f, 0.0f, 0.0f);
                tid = TILE_FLOOD_ZONE;
            } else if (c == 'M') {
                outPool.Spawn(ENT_VEHICLE, static_cast<float>(x * TILE_SIZE), static_cast<float>(y * TILE_SIZE + 6), 32.0f, 10.0f, 0.0f, 0.0f);
                tid = TILE_EMPTY;
            } else if (c == 'H') {
                outPool.Spawn(ENT_CHASER, static_cast<float>(x * TILE_SIZE), static_cast<float>(y * TILE_SIZE - 4), 20.0f, 20.0f, 0.0f, 0.0f);
                tid = TILE_EMPTY;
            }

            outMap.baseTiles[y * maxRowW + x] = static_cast<uint8_t>(tid);
        }
    }

    // Sort signposts left-to-right so text indices match level progression.
    for (int a = 0; a < rawSignCount; ++a) {
        for (int b = a + 1; b < rawSignCount; ++b) {
            if (rawSigns[b].tx < rawSigns[a].tx) {
                RawSign tmp = rawSigns[a]; rawSigns[a] = rawSigns[b]; rawSigns[b] = tmp;
            }
        }
    }
    for (int i = 0; i < rawSignCount; ++i) {
        outMap.AddSign(rawSigns[i].tx, rawSigns[i].ty, static_cast<uint8_t>(signBase + i));
    }

    for (int i = 0; i < bonusSlotCount; ++i) {
        EntityKind pick = (rng.NextInt(2) == 0) ? ENT_BERRY_PICKUP : ENT_HEART_PICKUP;
        outPool.Spawn(pick,
                      static_cast<float>(bonusSlots[i].tx * TILE_SIZE + 3),
                      static_cast<float>(bonusSlots[i].ty * TILE_SIZE + 3),
                      10.0f, 10.0f, 0.0f, 0.0f);
    }

    outMap.totalGems = nextGemIdx;

    for (int i = 0; i < pendingEntCount; ++i) {
        const auto& pe = pendingEnts[i];
        float px = static_cast<float>(pe.tx * TILE_SIZE + 1);
        float py = static_cast<float>(pe.ty * TILE_SIZE + 2);
        switch (pe.kind) {
            case ENT_WALKER:       outPool.Spawn(ENT_WALKER, px, py, 14.0f, 14.0f, -45.0f, 0.0f); break;
            case ENT_FLYER:        outPool.Spawn(ENT_FLYER, px, py, 14.0f, 12.0f, 0.0f, 0.0f); break;
            case ENT_SWIMMER:      outPool.Spawn(ENT_SWIMMER, px, py, 14.0f, 12.0f, -42.0f, 0.0f); break;
            case ENT_HEART_PICKUP: outPool.Spawn(ENT_HEART_PICKUP, px + 2, py + 1, 10.0f, 10.0f, 0.0f, 0.0f); break;
            case ENT_BERRY_PICKUP: outPool.Spawn(ENT_BERRY_PICKUP, px + 2, py + 1, 10.0f, 10.0f, 0.0f, 0.0f); break;
            case ENT_FLOAT_RAFT:   outPool.Spawn(ENT_FLOAT_RAFT, static_cast<float>(pe.tx * TILE_SIZE), static_cast<float>(pe.ty * TILE_SIZE), 32.0f, 10.0f, 0.0f, 0.0f); break;
            case ENT_CHASER:       outPool.Spawn(ENT_CHASER, static_cast<float>(pe.tx * TILE_SIZE), static_cast<float>(pe.ty * TILE_SIZE - 4), 20.0f, 20.0f, 0.0f, 0.0f); break;
            case ENT_VEHICLE:      outPool.Spawn(ENT_VEHICLE, static_cast<float>(pe.tx * TILE_SIZE), static_cast<float>(pe.ty * TILE_SIZE + 6), 32.0f, 10.0f, 0.0f, 0.0f); break;
            default: break;
        }
    }

    ++outMap.visualVersion;
    return true;
}

bool LoadLevelFromFile(const char* filepath, TileMap& outMap, EntityPool& outPool, uint32_t seed) noexcept {
    if (!filepath) {
        LogErr("LoadLevelFromFile called with null path");
        return false;
    }
    static char fileBuf[32768];
    FILE* f = nullptr;
#ifdef _WIN32
    wchar_t wPath[520] = {};
    int wn = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, filepath, -1, wPath, 520);
    if (wn <= 0) wn = MultiByteToWideChar(CP_ACP, 0, filepath, -1, wPath, 520);
    if (wn > 0) f = _wfopen(wPath, L"rb");
#else
    f = std::fopen(filepath, "rb");
#endif
    if (!f) {
        LogErr("LoadLevelFromFile failed to open '%s'", filepath);
        return false;
    }
    size_t n = std::fread(fileBuf, 1, sizeof(fileBuf) - 1, f);
    std::fclose(f);
    fileBuf[n] = '\0';
    // Parse into static scratch buffers first so failure preserves caller's active map/entities.
    static TileMap    scratchMap;
    static EntityPool scratchPool;
    bool ok = LoadLevelFromMemory(fileBuf, scratchMap, scratchPool, seed);
    if (!ok) {
        LogErr("LoadLevelFromMemory failed to parse '%s' (%zu bytes)", filepath, n);
        return false;
    }
    outMap  = scratchMap;
    outPool = scratchPool;
    return true;
}

} // namespace dino
