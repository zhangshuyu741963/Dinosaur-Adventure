#pragma once

#include "core/types.hpp"
#include "math/aabb.hpp"
#include "math/math_util.hpp"
#include "entity/entity_pool.hpp"
#include <cstdint>
#include <cstring>
#if defined(_MSC_VER)
#include <intrin.h>
#endif

namespace dino {

// Uniform 32x32 px spatial hash grid (entities inserted at center; queries expand by 1 cell).
// Per-row 128-bit occupancy mask skips empty cells in O(popcnt) while preserving exact (cy, cx) order.
struct SpatialGrid {
    static constexpr int CELL_SHIFT = 5;
    static constexpr int CELL_SIZE  = 1 << CELL_SHIFT;
    static constexpr int MAX_GRID_W = (MAX_MAP_W * TILE_SIZE + CELL_SIZE - 1) >> CELL_SHIFT;
    static constexpr int MAX_GRID_H = (MAX_MAP_H * TILE_SIZE + CELL_SIZE - 1) >> CELL_SHIFT;
    static constexpr int MAX_CELLS  = MAX_GRID_W * MAX_GRID_H;
    static constexpr int ROW_WORDS  = (MAX_GRID_W + 63) >> 6;

    uint16_t cellHead[MAX_CELLS];
    uint16_t entNext[MAX_ENTITIES];
    uint16_t dirtyCells[MAX_ENTITIES];
    uint64_t rowMask[MAX_GRID_H][ROW_WORDS];
    uint16_t dirtyCount = 0;

    static inline int Ctz64(uint64_t v) noexcept {
#if defined(_MSC_VER) && (defined(_M_X64) || defined(_M_ARM64))
        unsigned long idx = 0;
        _BitScanForward64(&idx, v);
        return static_cast<int>(idx);
#elif defined(__GNUC__) || defined(__clang__)
        return __builtin_ctzll(v);
#else
        int n = 0;
        while ((v & 1ull) == 0ull) { v >>= 1; ++n; }
        return n;
#endif
    }

    void Init() noexcept {
        for (int i = 0; i < MAX_CELLS; ++i) cellHead[i] = INVALID_ENTITY;
        for (int i = 0; i < MAX_ENTITIES; ++i) entNext[i] = INVALID_ENTITY;
        std::memset(rowMask, 0, sizeof(rowMask));
        dirtyCount = 0;
    }

    // Resets only cells populated on the previous rebuild.
    void ClearFast() noexcept {
        for (uint16_t i = 0; i < dirtyCount; ++i) {
            uint16_t cell = dirtyCells[i];
            cellHead[cell] = INVALID_ENTITY;
            int cy = cell / MAX_GRID_W;
            int cx = cell - cy * MAX_GRID_W;
            rowMask[cy][cx >> 6] &= ~(1ull << (cx & 63));
        }
        dirtyCount = 0;
    }

    void Rebuild(const EntityPool& pool) noexcept {
        ClearFast();
        for (uint16_t i = 0; i < pool.activeCount; ++i) {
            uint16_t id = pool.denseList[i];
            int cx = FastFloor(pool.posX[id] + pool.w[id] * 0.5f) >> CELL_SHIFT;
            int cy = FastFloor(pool.posY[id] + pool.h[id] * 0.5f) >> CELL_SHIFT;
            cx = Clamp(cx, 0, MAX_GRID_W - 1);
            cy = Clamp(cy, 0, MAX_GRID_H - 1);
            uint16_t cell = static_cast<uint16_t>(cy * MAX_GRID_W + cx);
            if (cellHead[cell] == INVALID_ENTITY) {
                if (dirtyCount < MAX_ENTITIES) dirtyCells[dirtyCount++] = cell;
                rowMask[cy][cx >> 6] |= (1ull << (cx & 63));
            }
            entNext[id] = cellHead[cell];
            cellHead[cell] = id;
        }
    }

    // Invokes fn(entityId) for candidates within 1 cell of box; stops early if fn returns false.
    template <typename Fn>
    inline void QueryAABB(const AABB& box, Fn&& fn) const noexcept {
        int x0 = Clamp((FastFloor(box.Left()) >> CELL_SHIFT) - 1, 0, MAX_GRID_W - 1);
        int x1 = Clamp((FastFloor(box.Right()) >> CELL_SHIFT) + 1, 0, MAX_GRID_W - 1);
        int y0 = Clamp((FastFloor(box.Top()) >> CELL_SHIFT) - 1, 0, MAX_GRID_H - 1);
        int y1 = Clamp((FastFloor(box.Bottom()) >> CELL_SHIFT) + 1, 0, MAX_GRID_H - 1);

        const int w0 = x0 >> 6;
        const int w1 = x1 >> 6;
        const uint64_t maskLow  = ~0ull << (x0 & 63);
        const uint64_t maskHigh = ~0ull >> (63 - (x1 & 63));

        for (int cy = y0; cy <= y1; ++cy) {
            const int row = cy * MAX_GRID_W;
            const uint64_t* rmask = rowMask[cy];
            for (int w = w0; w <= w1; ++w) {
                uint64_t bits = rmask[w];
                if (w == w0) bits &= maskLow;
                if (w == w1) bits &= maskHigh;
                const int baseCx = w << 6;
                while (bits != 0ull) {
                    int bit = Ctz64(bits);
                    bits &= (bits - 1ull);
                    uint16_t id = cellHead[row + baseCx + bit];
                    while (id != INVALID_ENTITY) {
                        uint16_t nxt = entNext[id];
                        if (!fn(id)) return;
                        id = nxt;
                    }
                }
            }
        }
    }
};

} // namespace dino
