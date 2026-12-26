#pragma once

#include "core/types.hpp"
#include "math/aabb.hpp"
#include "math/math_util.hpp"
#include "entity/entity_pool.hpp"
#include <cstdint>

namespace dino {

// Uniform 32x32 px spatial hash grid (entities inserted at center; queries expand by 1 cell).
struct SpatialGrid {
    static constexpr int CELL_SHIFT = 5;
    static constexpr int CELL_SIZE  = 1 << CELL_SHIFT;
    static constexpr int MAX_GRID_W = (MAX_MAP_W * TILE_SIZE + CELL_SIZE - 1) >> CELL_SHIFT;
    static constexpr int MAX_GRID_H = (MAX_MAP_H * TILE_SIZE + CELL_SIZE - 1) >> CELL_SHIFT;
    static constexpr int MAX_CELLS  = MAX_GRID_W * MAX_GRID_H;

    uint16_t cellHead[MAX_CELLS];
    uint16_t entNext[MAX_ENTITIES];
    uint16_t dirtyCells[MAX_ENTITIES];
    uint16_t dirtyCount = 0;

    void Init() noexcept {
        for (int i = 0; i < MAX_CELLS; ++i) cellHead[i] = INVALID_ENTITY;
        for (int i = 0; i < MAX_ENTITIES; ++i) entNext[i] = INVALID_ENTITY;
        dirtyCount = 0;
    }

    // Resets only cells populated on the previous rebuild.
    void ClearFast() noexcept {
        for (uint16_t i = 0; i < dirtyCount; ++i) {
            cellHead[dirtyCells[i]] = INVALID_ENTITY;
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
            if (cellHead[cell] == INVALID_ENTITY && dirtyCount < MAX_ENTITIES) {
                dirtyCells[dirtyCount++] = cell;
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

        for (int cy = y0; cy <= y1; ++cy) {
            int row = cy * MAX_GRID_W;
            for (int cx = x0; cx <= x1; ++cx) {
                uint16_t id = cellHead[row + cx];
                while (id != INVALID_ENTITY) {
                    uint16_t nxt = entNext[id];
                    if (!fn(id)) return;
                    id = nxt;
                }
            }
        }
    }
};

} // namespace dino
