#pragma once

#include <cstdint>

namespace dino {

enum SfxId : uint8_t {
    SFX_JUMP = 0,
    SFX_STOMP,
    SFX_STOMP_COMBO,
    SFX_GEM,
    SFX_BRICK_BREAK,
    SFX_SWITCH,
    SFX_FLIP,
    SFX_SPLASH,
    SFX_BUBBLE,
    SFX_CHECKPOINT,
    SFX_HURT,
    SFX_WIN,
    SFX_SELECT
};

// Procedural chiptune synthesizer (WinMM waveOut backend, zero per-frame heap alloc).
class AudioSystem {
public:
    bool Init() noexcept;
    void Shutdown() noexcept;

    void SetMuted(bool muted) noexcept;
    bool IsMuted() const noexcept { return muted_; }

    // Crossfades BGM track via fadeGain_ ramp (-1 = silence, 0..4 = levels, 5 = title).
    void SetTrack(int trackId) noexcept;
    void PlaySfx(SfxId id) noexcept;

    // Refills completed waveOut buffers once per frame.
    void Pump() noexcept;

private:
    static constexpr int SAMPLE_RATE = 22050;
    static constexpr int BUF_SAMPLES = 512;
    static constexpr int NUM_BUFS    = 4;
    static constexpr int MAX_VOICES  = 6;

    struct SfxVoice {
        bool     active   = false;
        uint32_t phase    = 0;
        uint32_t freqHz   = 440;
        int32_t  slideHz  = 0;
        int32_t  remain   = 0;
        int32_t  total    = 1;
        uint16_t lfsr     = 0xACE1u; // Per-voice LFSR state so simultaneous noise voices never interfere
        uint8_t  wave     = 0; // 0=square, 1=triangle, 2=noise
        uint8_t  vol      = 64;
    };

    void*    hWaveOut_ = nullptr; // Opaque HWAVEOUT handle
    alignas(8) uint8_t hdrStorage_[NUM_BUFS * 64]; // Inline WAVEHDR storage
    int16_t  pcmBufs_[NUM_BUFS][BUF_SAMPLES];
    bool     initialized_ = false;
    bool     muted_       = false;

    int      currentTrack_ = -1;
    int      targetTrack_  = -1;
    float    fadeGain_     = 0.0f; // BGM track crossfade ramp (independent of SFX)
    float    muteGain_     = 1.0f; // Master mute anti-pop ramp
    uint32_t bgmLeadPhase_ = 0;
    uint32_t bgmBassPhase_ = 0;
    int      bgmStepSample_= 0;
    int      bgmStepIdx_   = 0;
    uint32_t lfsr_         = 0xACE1u;

    SfxVoice voices_[MAX_VOICES];

    void RenderBuffer(int16_t* out, int count) noexcept;
};

} // namespace dino
