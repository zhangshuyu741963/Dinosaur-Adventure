#pragma once

#include <cstdint>

namespace dino {

enum TileId : uint8_t {
    TILE_EMPTY         = 0,  // '.'
    TILE_SOLID         = 1,  // '#'
    TILE_GRASS         = 2,  // 'G'
    TILE_ONEWAY        = 3,  // '-'
    TILE_BRICK         = 4,  // 'B'
    TILE_QBLOCK        = 5,  // '?'
    TILE_WATER         = 6,  // '~'
    TILE_CURRENT_R     = 7,  // '>'
    TILE_CURRENT_L     = 8,  // '<'
    TILE_CURRENT_U     = 9,  // '^'
    TILE_WATER_GRATE   = 10, // '=' Passable water only for kSwim; solid otherwise
    TILE_FLIP_FLOOR    = 11, // 'F'
    TILE_FLIP_CEIL     = 12, // 'U'
    TILE_SPIKE_UP      = 13, // 'A' Top tips lethal; flat bottom solid
    TILE_SPIKE_DOWN    = 14, // 'V' Bottom tips lethal; flat top solid
    TILE_GATE          = 15, // 'D' Channel A gate
    TILE_GATE_B        = 16, // 'd' Channel B gate (inverse of Channel A)
    TILE_SWITCH_FLOOR  = 17, // 'S'
    TILE_SWITCH_CEIL   = 18, // 'T'
    TILE_SWITCH_TOGGLE = 19, // 'K' Toggles Gate A / Gate B
    TILE_VALVE         = 20, // 'v' Toggles TILE_FLOOD_ZONE water
    TILE_DELAY_PAD     = 21, // '@' 3s delay trigger for TILE_GATE_PUZZLE
    TILE_RUNE_SW_1     = 22, // 'a' Sequence #1 / 3-SAT X1 / Subset-Sum w=2
    TILE_RUNE_SW_2     = 23, // 'b' Sequence #2 / 3-SAT X2 / Subset-Sum w=4
    TILE_RUNE_SW_3     = 24, // 'c' Sequence #3 / 3-SAT X3 / Subset-Sum w=5
    TILE_RUNE_SW_4     = 25, // 'i' Subset-Sum w=7
    TILE_RUNE_SW_5     = 26, // 'j' Subset-Sum w=9
    TILE_CLUE_WALL     = 27, // 'W'
    TILE_FLOOD_ZONE    = 28, // ':' Water when floodActive is true
    TILE_BUBBLE        = 29, // 'O'
    TILE_CHECKPOINT    = 30, // 'C'
    TILE_GOAL          = 31, // 'X'
    TILE_SHOWCASE      = 32, // '!'
    TILE_BOUNDARY      = 33, // '|'
    TILE_GATE_PUZZLE   = 34, // 'Z'
    TILE_SHOOT_TARGET  = 35, // 'Q' Reverses water currents
    TILE_SIGN          = 36, // 'n'
    TILE_SECRET_GOAL   = 37, // 'Y'
    TILE_COUNT         = 38
};

constexpr uint8_t DYN_INTACT         = 0;
constexpr uint8_t DYN_BOUNCE_MAX     = 10;
constexpr uint8_t DYN_BROKEN         = 13;
constexpr uint8_t DYN_SPENT          = 14;
constexpr uint8_t DYN_GATE_OPEN      = 15;
constexpr uint8_t DYN_SWITCH_ON      = 16;
constexpr uint8_t DYN_GATE_PERM_OPEN = 17;

constexpr inline bool IsGateOpen(uint8_t d) noexcept {
    return d == DYN_GATE_OPEN || d == DYN_GATE_PERM_OPEN;
}

enum TileProp : uint8_t {
    TPROP_NONE       = 0,
    TPROP_SOLID      = 1u << 0,
    TPROP_ONEWAY     = 1u << 1,
    TPROP_WATER      = 1u << 2,
    TPROP_FLIP_PAD   = 1u << 3,
    TPROP_SPIKE_UP   = 1u << 4,
    TPROP_SPIKE_DOWN = 1u << 5,
    TPROP_BONKABLE   = 1u << 6,
    TPROP_SHOOTABLE  = 1u << 7
};

constexpr uint8_t kTileProps[TILE_COUNT] = {
    TPROP_NONE,                                                   // EMPTY
    TPROP_SOLID,                                                  // SOLID
    TPROP_SOLID,                                                  // GRASS
    TPROP_ONEWAY,                                                 // ONEWAY
    TPROP_SOLID | TPROP_BONKABLE,                                 // BRICK
    TPROP_SOLID | TPROP_BONKABLE,                                 // QBLOCK
    TPROP_WATER,                                                  // WATER
    TPROP_WATER,                                                  // CURRENT_R
    TPROP_WATER,                                                  // CURRENT_L
    TPROP_WATER,                                                  // CURRENT_U
    TPROP_WATER,                                                  // WATER_GRATE
    TPROP_SOLID | TPROP_FLIP_PAD,                                 // FLIP_FLOOR
    TPROP_SOLID | TPROP_FLIP_PAD,                                 // FLIP_CEIL
    TPROP_SPIKE_UP,                                               // SPIKE_UP
    TPROP_SPIKE_DOWN,                                             // SPIKE_DOWN
    TPROP_SOLID,                                                  // GATE
    TPROP_SOLID,                                                  // GATE_B
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // SWITCH_FLOOR
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // SWITCH_CEIL
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // SWITCH_TOGGLE
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // VALVE
    TPROP_SOLID,                                                  // DELAY_PAD
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // RUNE_SW_1
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // RUNE_SW_2
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // RUNE_SW_3
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // RUNE_SW_4
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // RUNE_SW_5
    TPROP_NONE,                                                   // CLUE_WALL
    TPROP_NONE,                                                   // FLOOD_ZONE (dynamic water)
    TPROP_WATER,                                                  // BUBBLE
    TPROP_NONE,                                                   // CHECKPOINT
    TPROP_NONE,                                                   // GOAL
    TPROP_NONE,                                                   // SHOWCASE
    TPROP_SOLID,                                                  // BOUNDARY
    TPROP_SOLID,                                                  // GATE_PUZZLE
    TPROP_SOLID | TPROP_BONKABLE | TPROP_SHOOTABLE,               // SHOOT_TARGET
    TPROP_NONE,                                                   // SIGN
    TPROP_NONE                                                    // SECRET_GOAL
};

constexpr inline bool IsTileWaterBase(uint8_t t) noexcept {
    return (t < TILE_COUNT) && ((kTileProps[t] & TPROP_WATER) != 0);
}

constexpr inline bool IsTileFlipPad(uint8_t t) noexcept {
    return (t < TILE_COUNT) && ((kTileProps[t] & TPROP_FLIP_PAD) != 0);
}

constexpr inline bool IsTileRuneSwitch(uint8_t t) noexcept {
    return t >= TILE_RUNE_SW_1 && t <= TILE_RUNE_SW_5;
}

constexpr inline float TileCurrentVx(uint8_t t, bool reversed) noexcept {
    float sign = reversed ? -1.0f : 1.0f;
    if (t == TILE_CURRENT_R) return 70.0f * sign;
    if (t == TILE_CURRENT_L) return -58.0f * sign;
    return 0.0f;
}

constexpr inline float TileCurrentVy(uint8_t t) noexcept {
    if (t == TILE_CURRENT_U) return -135.0f;
    return 0.0f;
}

} // namespace dino
