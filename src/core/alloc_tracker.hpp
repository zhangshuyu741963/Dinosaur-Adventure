#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>

namespace dino {

// Per-frame heap allocation tracker for zero-alloc main-loop checks.
struct AllocStats {
    static inline std::atomic<uint64_t> totalAllocs{0};
    static inline std::atomic<uint64_t> totalFrees{0};
    static inline std::atomic<uint64_t> totalAllocatedBytes{0};
    static inline std::atomic<uint64_t> liveBytes{0};
    static inline std::atomic<uint64_t> frameAllocs{0};
    static inline std::atomic<bool>     inFrameScope{false};
    static inline uint64_t              lastFrameAllocs = 0;
    static inline uint64_t              maxFrameAllocs  = 0;

    static void BeginFrame() noexcept {
        frameAllocs.store(0, std::memory_order_relaxed);
        inFrameScope.store(true, std::memory_order_release);
    }

    static uint64_t EndFrame() noexcept {
        inFrameScope.store(false, std::memory_order_release);
        uint64_t n = frameAllocs.load(std::memory_order_acquire);
        lastFrameAllocs = n;
        if (n > maxFrameAllocs) maxFrameAllocs = n;
        return n;
    }

    static void ResetMax() noexcept {
        lastFrameAllocs = 0;
        maxFrameAllocs = 0;
    }

    static void OnAlloc(size_t sz) noexcept {
        totalAllocs.fetch_add(1, std::memory_order_relaxed);
        totalAllocatedBytes.fetch_add(static_cast<uint64_t>(sz), std::memory_order_relaxed);
        liveBytes.fetch_add(static_cast<uint64_t>(sz), std::memory_order_relaxed);
        if (inFrameScope.load(std::memory_order_relaxed)) {
            frameAllocs.fetch_add(1, std::memory_order_relaxed);
        }
    }

    static void OnFree(size_t sz = 0) noexcept {
        totalFrees.fetch_add(1, std::memory_order_relaxed);
        if (sz > 0) {
            uint64_t cur = liveBytes.load(std::memory_order_relaxed);
            while (cur > 0) {
                uint64_t next = (cur > static_cast<uint64_t>(sz)) ? (cur - static_cast<uint64_t>(sz)) : 0u;
                if (liveBytes.compare_exchange_weak(cur, next, std::memory_order_relaxed)) break;
            }
        }
    }

    // Fixed-size pointer->size table so unsized operator delete(void*) also decrements liveBytes.
    static constexpr size_t    kPtrMapCap = 1024u; // Power of 2
    static constexpr uintptr_t kTombstone = 1u;
    struct PtrEntry {
        uintptr_t ptr  = 0;
        size_t    size = 0;
    };
    static inline std::atomic_flag ptrMapLock_ = ATOMIC_FLAG_INIT;
    static inline PtrEntry         ptrMap_[kPtrMapCap] = {};

    static void OnAllocPtr(void* p, size_t sz) noexcept {
        OnAlloc(sz);
        if (!p || sz == 0) return;
        const uintptr_t key = reinterpret_cast<uintptr_t>(p);
        while (ptrMapLock_.test_and_set(std::memory_order_acquire)) {}
        size_t idx = ((key >> 4) ^ (key >> 12)) & (kPtrMapCap - 1u);
        size_t firstAvail = kPtrMapCap;
        for (size_t step = 0; step < kPtrMapCap; ++step) {
            size_t slot = (idx + step) & (kPtrMapCap - 1u);
            PtrEntry& e = ptrMap_[slot];
            if (e.ptr == key) {
                e.size = sz;
                firstAvail = kPtrMapCap;
                break;
            }
            if (e.ptr == kTombstone) {
                if (firstAvail == kPtrMapCap) firstAvail = slot;
            } else if (e.ptr == 0) {
                if (firstAvail == kPtrMapCap) firstAvail = slot;
                break;
            }
        }
        if (firstAvail < kPtrMapCap) {
            ptrMap_[firstAvail].ptr  = key;
            ptrMap_[firstAvail].size = sz;
        }
        ptrMapLock_.clear(std::memory_order_release);
    }

    static void OnFreePtr(void* p, size_t knownSz = 0) noexcept {
        size_t sz = knownSz;
        if (p) {
            const uintptr_t key = reinterpret_cast<uintptr_t>(p);
            while (ptrMapLock_.test_and_set(std::memory_order_acquire)) {}
            size_t idx = ((key >> 4) ^ (key >> 12)) & (kPtrMapCap - 1u);
            for (size_t step = 0; step < kPtrMapCap; ++step) {
                PtrEntry& e = ptrMap_[(idx + step) & (kPtrMapCap - 1u)];
                if (e.ptr == 0) break;
                if (e.ptr == key) {
                    if (sz == 0) sz = e.size;
                    e.ptr  = kTombstone;
                    e.size = 0;
                    break;
                }
            }
            ptrMapLock_.clear(std::memory_order_release);
        }
        OnFree(sz);
    }
};

} // namespace dino
