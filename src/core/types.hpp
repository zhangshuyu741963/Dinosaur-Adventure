#pragma once

#include <cstdint>
#include <cstddef>

namespace dino {

// Base 16:9 logical grid (480x270) dynamically expanded up to 720x270 or 480x360 by aspect ratio.
constexpr int LOGIC_W = 480;
constexpr int LOGIC_H = 270;
constexpr int MAX_VIEW_W = 720;
constexpr int MAX_VIEW_H = 360;
constexpr int MAX_FB_PIXELS = MAX_VIEW_W * LOGIC_H; // Fits 720x270 and 480x360
constexpr int TILE_SIZE = 16;
constexpr int VIEW_TILES_X = (LOGIC_W + TILE_SIZE - 1) / TILE_SIZE;
constexpr int VIEW_TILES_Y = (LOGIC_H + TILE_SIZE - 1) / TILE_SIZE;

constexpr double FIXED_DT_D = 1.0 / 60.0;
constexpr float  FIXED_DT   = 1.0f / 60.0f;
constexpr int    MAX_STEPS_PER_FRAME = 5;

constexpr int MAX_MAP_W = 256;
constexpr int MAX_MAP_H = 32;
constexpr int MAX_MAP_TILES = MAX_MAP_W * MAX_MAP_H;
constexpr int COLLECT_BITSET_BYTES = (MAX_MAP_TILES + 7) / 8;

constexpr uint16_t MAX_ENTITIES = 512;
constexpr uint16_t INVALID_ENTITY = 0xFFFFu;

constexpr int MAX_PARTICLES = 128;
constexpr int MAX_LEVELS = 6;
constexpr int NUM_ROLES = 3;

constexpr int MAX_REPLAY_TICKS = 7200; // 2 minutes @ 60Hz

enum Language : uint8_t {
    LANG_ZH = 0,
    LANG_EN = 1
};

enum DisplayMode : uint8_t {
    DISP_1080P_WINDOW     = 0,
    DISP_1080P_FULLSCREEN = 1, // Borderless fullscreen
    DISP_1080P_EXCLUSIVE  = 2, // Exclusive fullscreen (ChangeDisplaySettingsEx)
    DISP_720P_WINDOW      = 3,
    DISP_MODE_COUNT       = 4
};

} // namespace dino
