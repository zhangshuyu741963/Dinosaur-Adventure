#include "audio/audio.hpp"
#include "core/log.hpp"
#include "math/math_util.hpp"
#include <cstring>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mmsystem.h>
#endif

namespace dino {

namespace {

// Precomputed 16.16 phase increments at 22050 Hz (C3=48 .. C6=84), eliminating 44.1k integer divisions/sec in RenderBuffer.
constexpr uint32_t kAudioSampleRate = 22050u;
constexpr uint32_t NoteStep(uint16_t hz) noexcept {
    return (static_cast<uint32_t>(hz) << 16) / kAudioSampleRate;
}
constexpr uint32_t kNoteStep[37] = {
    NoteStep(131), NoteStep(139), NoteStep(147), NoteStep(156), NoteStep(165), NoteStep(175),
    NoteStep(185), NoteStep(196), NoteStep(208), NoteStep(220), NoteStep(233), NoteStep(247),
    NoteStep(262), NoteStep(277), NoteStep(294), NoteStep(311), NoteStep(330), NoteStep(349),
    NoteStep(370), NoteStep(392), NoteStep(415), NoteStep(440), NoteStep(466), NoteStep(494),
    NoteStep(523), NoteStep(554), NoteStep(587), NoteStep(622), NoteStep(659), NoteStep(698),
    NoteStep(740), NoteStep(784), NoteStep(831), NoteStep(880), NoteStep(932), NoteStep(988),
    NoteStep(1047)
};

// 6 catchy 16-step chiptune melodies (0 = rest, 1..37 = index+1 into kNoteHz)
constexpr uint8_t kLeadTracks[6][16] = {
    // 0: Green Meadow (bright Mario-style bounce)
    {25,29,32,29, 34,0,32,0, 29,27,25,27, 29,0,25,0},
    // 1: Shallow Waterway (gentle aquatic waltz)
    {25,28,32,35, 32,28,25,0, 23,28,30,35, 30,28,23,0},
    // 2: Inverted Corridor (mysterious crystalline arpeggio)
    {22,25,29,34, 32,29,25,22, 20,24,29,32, 34,0,29,0},
    // 3: Tidal Mine (rhythmic cavern groove)
    {18,0,21,25, 24,0,21,18, 16,0,20,23, 21,0,18,0},
    // 4: Final Tower (heroic dino summit anthem)
    {25,25,32,34, 35,34,32,29, 32,34,37,35, 34,32,29,0},
    // 5: Title Screen (cheerful upbeat dino theme)
    {25,29,32,37, 34,32,29,0, 27,30,34,32, 29,27,25,0}
};

constexpr uint8_t kBassTracks[6][16] = {
    {13,0,8,0,  10,0,8,0,  6,0,8,0,  13,0,8,0},
    {13,0,0,8,  10,0,0,6,  11,0,0,6, 8,0,0,13},
    {10,0,10,0, 8,0,8,0,   6,0,6,0,  10,0,8,0},
    {6,0,6,8,   9,0,8,6,   4,0,4,8,  6,0,4,0},
    {13,13,8,8, 10,10,6,6, 8,8,10,10,13,0,8,0},
    {13,0,8,0,  10,0,6,0,  8,0,10,0, 13,0,8,0}
};

} // namespace

bool AudioSystem::Init() noexcept {
    std::memset(hdrStorage_, 0, sizeof(hdrStorage_));
    std::memset(pcmBufs_, 0, sizeof(pcmBufs_));
    for (int i = 0; i < MAX_VOICES; ++i) voices_[i].active = false;
    initialized_ = false;

#ifdef _WIN32
    static_assert(sizeof(WAVEHDR) <= 64, "WAVEHDR storage too small");
    WAVEFORMATEX wfx = {};
    wfx.wFormatTag      = WAVE_FORMAT_PCM;
    wfx.nChannels       = 1;
    wfx.nSamplesPerSec  = SAMPLE_RATE;
    wfx.wBitsPerSample  = 16;
    wfx.nBlockAlign     = 2;
    wfx.nAvgBytesPerSec = SAMPLE_RATE * 2;

    HWAVEOUT hwo = nullptr;
    MMRESULT openRes = waveOutOpen(&hwo, WAVE_MAPPER, &wfx, 0, 0, CALLBACK_NULL);
    if (openRes != MMSYSERR_NOERROR) {
        LogWarn("AudioSystem::Init waveOutOpen failed (mmr=%u); degrading to silent mode",
                static_cast<unsigned>(openRes));
        return false;
    }
    WAVEHDR* hdrs = reinterpret_cast<WAVEHDR*>(hdrStorage_);
    int prepared = 0;
    bool ok = true;
    for (int i = 0; i < NUM_BUFS; ++i) {
        hdrs[i].lpData = reinterpret_cast<LPSTR>(pcmBufs_[i]);
        hdrs[i].dwBufferLength = BUF_SAMPLES * sizeof(int16_t);
        MMRESULT prepRes = waveOutPrepareHeader(hwo, &hdrs[i], sizeof(WAVEHDR));
        if (prepRes != MMSYSERR_NOERROR) {
            LogWarn("AudioSystem::Init waveOutPrepareHeader[%d] failed (mmr=%u); degrading to silent mode",
                    i, static_cast<unsigned>(prepRes));
            ok = false;
            break;
        }
        ++prepared;
        MMRESULT wrRes = waveOutWrite(hwo, &hdrs[i], sizeof(WAVEHDR));
        if (wrRes != MMSYSERR_NOERROR) {
            LogWarn("AudioSystem::Init waveOutWrite[%d] failed (mmr=%u); degrading to silent mode",
                    i, static_cast<unsigned>(wrRes));
            ok = false;
            break;
        }
    }
    if (!ok) {
        waveOutReset(hwo);
        for (int i = 0; i < prepared; ++i) {
            waveOutUnprepareHeader(hwo, &hdrs[i], sizeof(WAVEHDR));
        }
        waveOutClose(hwo);
        hWaveOut_ = nullptr;
        initialized_ = false;
        return false;
    }
    hWaveOut_ = static_cast<void*>(hwo);
    initialized_ = true;
#endif
    return initialized_;
}

void AudioSystem::Shutdown() noexcept {
#ifdef _WIN32
    if (initialized_ && hWaveOut_) {
        HWAVEOUT hwo = static_cast<HWAVEOUT>(hWaveOut_);
        waveOutReset(hwo);
        WAVEHDR* hdrs = reinterpret_cast<WAVEHDR*>(hdrStorage_);
        for (int i = 0; i < NUM_BUFS; ++i) {
            waveOutUnprepareHeader(hwo, &hdrs[i], sizeof(WAVEHDR));
        }
        waveOutClose(hwo);
    }
#endif
    hWaveOut_ = nullptr;
    initialized_ = false;
}

void AudioSystem::SetMuted(bool muted) noexcept {
    muted_ = muted;
    // Before any track or SFX has started playing (e.g., muted launch), snap gain immediately to avoid a startup chirp.
    if (currentTrack_ < 0 && fadeGain_ <= 0.0f) {
        bool anyVoice = false;
        for (int i = 0; i < MAX_VOICES; ++i) {
            if (voices_[i].active) { anyVoice = true; break; }
        }
        if (!anyVoice) muteGain_ = muted ? 0.0f : 1.0f;
    }
}

void AudioSystem::SetTrack(int trackId) noexcept {
    if (trackId < -1 || trackId > 5) trackId = -1;
    targetTrack_ = trackId;
    // Defer track switch to RenderBuffer so fadeGain_ ramps cleanly to zero before swapping.
}

void AudioSystem::PlaySfx(SfxId id) noexcept {
    if (muted_) return;
    int slot = 0;
    int minRem = 0x7FFFFFFF;
    for (int i = 0; i < MAX_VOICES; ++i) {
        if (!voices_[i].active) { slot = i; break; }
        if (voices_[i].remain < minRem) { minRem = voices_[i].remain; slot = i; }
    }
    SfxVoice& v = voices_[slot];
    v.active = true;
    v.phase  = 0;
    v.lfsr   = static_cast<uint16_t>(0xACE1u ^ static_cast<uint16_t>(slot * 0x1357u));
    if (v.lfsr == 0u) v.lfsr = 0xACE1u;

    switch (id) {
        case SFX_JUMP:        v.freqHz = 280; v.slideHz = +420; v.total = 2600; v.wave = 0; v.vol = 68; break;
        case SFX_STOMP:       v.freqHz = 360; v.slideHz = -220; v.total = 2200; v.wave = 2; v.vol = 80; break;
        case SFX_STOMP_COMBO: v.freqHz = 520; v.slideHz = +380; v.total = 2800; v.wave = 0; v.vol = 82; break;
        case SFX_GEM:         v.freqHz = 780; v.slideHz = +440; v.total = 2400; v.wave = 0; v.vol = 66; break;
        case SFX_BRICK_BREAK: v.freqHz = 220; v.slideHz = -160; v.total = 2600; v.wave = 2; v.vol = 82; break;
        case SFX_SWITCH:      v.freqHz = 440; v.slideHz = +520; v.total = 3600; v.wave = 0; v.vol = 78; break;
        case SFX_FLIP:        v.freqHz = 320; v.slideHz = +640; v.total = 3200; v.wave = 1; v.vol = 84; break;
        case SFX_SPLASH:      v.freqHz = 300; v.slideHz = -180; v.total = 2400; v.wave = 2; v.vol = 58; break;
        case SFX_BUBBLE:      v.freqHz = 480; v.slideHz = +520; v.total = 2200; v.wave = 1; v.vol = 70; break;
        case SFX_CHECKPOINT:  v.freqHz = 523; v.slideHz = +480; v.total = 4800; v.wave = 0; v.vol = 78; break;
        case SFX_HURT:        v.freqHz = 240; v.slideHz = -190; v.total = 4400; v.wave = 2; v.vol = 88; break;
        case SFX_WIN:         v.freqHz = 523; v.slideHz = +523; v.total = 7200; v.wave = 0; v.vol = 82; break;
        case SFX_SELECT:      v.freqHz = 620; v.slideHz = +180; v.total = 1300; v.wave = 0; v.vol = 56; break;
    }
    v.remain = v.total;
}

void AudioSystem::RenderBuffer(int16_t* out, int count) noexcept {
    static_assert(kAudioSampleRate == static_cast<uint32_t>(SAMPLE_RATE), "kAudioSampleRate must match SAMPLE_RATE");
    constexpr int SAMPLES_PER_STEP = SAMPLE_RATE / 6;
    // Exact 1/22050 fixed-point multiplier for curHz * 65536 / 22050 (valid for curHz in [40..8000]).
    constexpr uint64_t kInvSampleRateQ32 = (1ULL << 32) / static_cast<uint64_t>(SAMPLE_RATE);

    int activeIdx[MAX_VOICES];
    int activeCnt = 0;
    for (int v = 0; v < MAX_VOICES; ++v) {
        if (voices_[v].active) activeIdx[activeCnt++] = v;
    }

    const bool steadyFull = (!muted_) && (muteGain_ >= 1.0f) && (fadeGain_ >= 1.0f) &&
                            (currentTrack_ == targetTrack_) && (currentTrack_ >= 0 && currentTrack_ < 6);
    const bool steadySilent = muted_ && (muteGain_ <= 0.0f) && (activeCnt == 0) &&
                              (currentTrack_ == targetTrack_ || targetTrack_ < 0);
    if (steadySilent) {
        if (currentTrack_ != targetTrack_ && fadeGain_ <= 0.0f) {
            currentTrack_ = targetTrack_;
            bgmStepIdx_ = 0; bgmStepSample_ = 0; bgmLeadPhase_ = 0; bgmBassPhase_ = 0;
        }
        std::memset(out, 0, static_cast<size_t>(count) * sizeof(int16_t));
        return;
    }

    // Steady full-volume BGM-only fast path (~90% of buffers): splits at most once around SAMPLES_PER_STEP,
    // hoisting note lookups & step increments out of the inner sample loop (100% bit-exact PCM).
    if (steadyFull && activeCnt == 0) {
        int s = 0;
        uint32_t leadPh = bgmLeadPhase_;
        uint32_t bassPh = bgmBassPhase_;
        const uint8_t* const leadTrk = kLeadTracks[currentTrack_];
        const uint8_t* const bassTrk = kBassTracks[currentTrack_];
        while (s < count) {
            if (++bgmStepSample_ >= SAMPLES_PER_STEP) {
                bgmStepSample_ = 0;
                bgmStepIdx_ = (bgmStepIdx_ + 1) & 15;
            }
            // Number of additional samples before next wrap (current sample already incremented bgmStepSample_).
            const int remBeforeWrap = SAMPLES_PER_STEP - bgmStepSample_;
            const int chunk = MinVal(count - s, remBeforeWrap);
            const uint8_t ln = leadTrk[bgmStepIdx_];
            const uint8_t bn = bassTrk[bgmStepIdx_];
            const uint32_t leadStep = (ln > 0 && ln <= 37) ? kNoteStep[ln - 1] : 0u;
            const uint32_t bassStep = (bn > 0 && bn <= 37) ? kNoteStep[bn - 1] : 0u;
            int stepSample = bgmStepSample_;
            if (leadStep != 0u && bassStep != 0u) {
                for (int k = 0; k < chunk; ++k, ++stepSample) {
                    const int env = 256 - ((stepSample * 180) / SAMPLES_PER_STEP);
                    leadPh += leadStep;
                    bassPh += bassStep;
                    const int32_t sq = ((leadPh & 0xFFFFu) < 0x4000u) ? 1400 : -1400;
                    const int32_t p  = static_cast<int32_t>((bassPh >> 8) & 0xFFu);
                    const int32_t tri = (p < 128) ? (p * 24 - 1536) : ((255 - p) * 24 - 1536);
                    out[s + k] = static_cast<int16_t>(((sq * env) >> 8) + ((tri * env) >> 8));
                }
            } else if (leadStep != 0u) {
                for (int k = 0; k < chunk; ++k, ++stepSample) {
                    const int env = 256 - ((stepSample * 180) / SAMPLES_PER_STEP);
                    leadPh += leadStep;
                    const int32_t sq = ((leadPh & 0xFFFFu) < 0x4000u) ? 1400 : -1400;
                    out[s + k] = static_cast<int16_t>((sq * env) >> 8);
                }
            } else if (bassStep != 0u) {
                for (int k = 0; k < chunk; ++k, ++stepSample) {
                    const int env = 256 - ((stepSample * 180) / SAMPLES_PER_STEP);
                    bassPh += bassStep;
                    const int32_t p  = static_cast<int32_t>((bassPh >> 8) & 0xFFu);
                    const int32_t tri = (p < 128) ? (p * 24 - 1536) : ((255 - p) * 24 - 1536);
                    out[s + k] = static_cast<int16_t>((tri * env) >> 8);
                }
            } else {
                std::memset(out + s, 0, static_cast<size_t>(chunk) * sizeof(int16_t));
                stepSample += chunk;
            }
            bgmStepSample_ = stepSample - 1;
            s += chunk;
        }
        bgmLeadPhase_ = leadPh;
        bgmBassPhase_ = bassPh;
        return;
    }

    // Precompute reciprocals for currently active voices (0 runtime idivs in inner loop).
    uint64_t vInvTotalQ32[MAX_VOICES];
    for (int ai = 0; ai < activeCnt; ++ai) {
        const int tot = voices_[activeIdx[ai]].total;
        vInvTotalQ32[ai] = (tot > 0) ? (((1ULL << 32) + static_cast<uint64_t>(tot) - 1ULL) / static_cast<uint64_t>(tot)) : 0ULL;
    }

    for (int s = 0; s < count; ++s) {
        int32_t bgmQ8 = 256;
        int32_t muteQ8 = 256;
        if (!steadyFull) {
            // Master mute ramp (shared by BGM and SFX)
            if (muted_) {
                if (muteGain_ > 0.0f) {
                    muteGain_ -= 0.0025f;
                    if (muteGain_ < 0.0f) muteGain_ = 0.0f;
                }
            } else {
                if (muteGain_ < 1.0f) {
                    muteGain_ += 0.0025f;
                    if (muteGain_ > 1.0f) muteGain_ = 1.0f;
                }
            }

            // BGM-only track crossfade ramp (never ducks SFX)
            const bool needBgmDown = (currentTrack_ != targetTrack_) || (targetTrack_ < 0);
            if (needBgmDown) {
                fadeGain_ -= 0.0025f;
                if (fadeGain_ <= 0.0f) {
                    fadeGain_ = 0.0f;
                    if (currentTrack_ != targetTrack_) {
                        currentTrack_ = targetTrack_;
                        bgmStepIdx_ = 0;
                        bgmStepSample_ = 0;
                        bgmLeadPhase_ = 0;
                        bgmBassPhase_ = 0;
                    }
                }
            } else if (fadeGain_ < 1.0f) {
                fadeGain_ += 0.0025f;
                if (fadeGain_ > 1.0f) fadeGain_ = 1.0f;
            }
            const float bgmGain = fadeGain_ * muteGain_;
            bgmQ8  = (bgmGain  > 0.001f) ? static_cast<int32_t>(bgmGain  * 256.0f) : 0;
            muteQ8 = (muteGain_ > 0.001f) ? static_cast<int32_t>(muteGain_ * 256.0f) : 0;
        }

        int32_t mix = 0;

        if (currentTrack_ >= 0 && currentTrack_ < 6 && bgmQ8 > 0) {
            if (++bgmStepSample_ >= SAMPLES_PER_STEP) {
                bgmStepSample_ = 0;
                bgmStepIdx_ = (bgmStepIdx_ + 1) & 15;
            }
            const uint8_t ln = kLeadTracks[currentTrack_][bgmStepIdx_];
            const uint8_t bn = kBassTracks[currentTrack_][bgmStepIdx_];

            const int env = 256 - ((bgmStepSample_ * 180) / SAMPLES_PER_STEP);
            if (ln > 0 && ln <= 37) {
                bgmLeadPhase_ += kNoteStep[ln - 1];
                const int32_t sq = ((bgmLeadPhase_ & 0xFFFFu) < 0x4000u) ? 1400 : -1400; // 25% pulse duty
                mix += (sq * env) >> 8;
            }
            if (bn > 0 && bn <= 37) {
                bgmBassPhase_ += kNoteStep[bn - 1];
                const int32_t p = static_cast<int32_t>((bgmBassPhase_ >> 8) & 0xFFu);
                const int32_t tri = (p < 128) ? (p * 24 - 1536) : ((255 - p) * 24 - 1536);
                mix += (tri * env) >> 8;
            }
            if (bgmQ8 < 256) mix = (mix * bgmQ8) >> 8;
        }

        // Advance active SFX voices only (skip completely when silent/idle).
        for (int ai = 0; ai < activeCnt; ++ai) {
            SfxVoice& sv = voices_[activeIdx[ai]];
            if (!sv.active) continue;
            if (muteQ8 > 0) {
                const int32_t elapsed = sv.total - sv.remain;
                const uint64_t invTot = vInvTotalQ32[ai];
                const int32_t slideDelta = (sv.slideHz >= 0)
                    ? static_cast<int32_t>((static_cast<uint64_t>(sv.slideHz) * static_cast<uint64_t>(elapsed) * invTot) >> 32)
                    : -static_cast<int32_t>((static_cast<uint64_t>(-sv.slideHz) * static_cast<uint64_t>(elapsed) * invTot) >> 32);
                int32_t curHz = static_cast<int32_t>(sv.freqHz) + slideDelta;
                if (curHz < 40) curHz = 40;
                const uint32_t step = static_cast<uint32_t>((static_cast<uint64_t>(curHz) * (kInvSampleRateQ32 << 16)) >> 32);
                const uint32_t prevPhase = sv.phase;
                sv.phase += step;

                int32_t sample = 0;
                if (sv.wave == 0) {
                    sample = ((sv.phase & 0xFFFFu) < 0x8000u) ? 4096 : -4096;
                } else if (sv.wave == 1) {
                    const int32_t p = static_cast<int32_t>((sv.phase >> 8) & 0xFFu);
                    sample = (p < 128) ? (p * 64 - 4096) : ((255 - p) * 64 - 4096);
                } else {
                    uint32_t ticks = ((sv.phase >> 12) - (prevPhase >> 12)) & 0xFFFFFu;
                    while (ticks-- > 0u) {
                        uint32_t bit = ((sv.lfsr >> 0) ^ (sv.lfsr >> 2) ^ (sv.lfsr >> 3) ^ (sv.lfsr >> 5)) & 1u;
                        sv.lfsr = static_cast<uint16_t>((sv.lfsr >> 1) | (bit << 15));
                    }
                    sample = (sv.lfsr & 1u) ? 3600 : -3600;
                }
                int32_t env = static_cast<int32_t>((static_cast<uint64_t>(sv.remain) * 256ULL * invTot) >> 32);
                if (elapsed < 32) env = (env * elapsed) >> 5;
                const int32_t sfxOut = (((sample * env) >> 8) * sv.vol * 656) >> 16; // vol/100 (656/65536 = 0.01001)
                mix += (muteQ8 < 256) ? ((sfxOut * muteQ8) >> 8) : sfxOut;
            }

            if (--sv.remain <= 0) sv.active = false;
        }

        out[s] = static_cast<int16_t>(Clamp(mix, -28000, 28000));
    }
}

void AudioSystem::Pump() noexcept {
#ifdef _WIN32
    if (!initialized_ || !hWaveOut_) return;
    HWAVEOUT hwo = static_cast<HWAVEOUT>(hWaveOut_);
    WAVEHDR* hdrs = reinterpret_cast<WAVEHDR*>(hdrStorage_);
    for (int i = 0; i < NUM_BUFS; ++i) {
        if (hdrs[i].dwFlags & WHDR_DONE) {
            RenderBuffer(pcmBufs_[i], BUF_SAMPLES);
            MMRESULT wrRes = waveOutWrite(hwo, &hdrs[i], sizeof(WAVEHDR));
            if (wrRes != MMSYSERR_NOERROR) {
                LogWarn("AudioSystem::Pump waveOutWrite[%d] failed (mmr=%u); shutting down audio cleanly",
                        i, static_cast<unsigned>(wrRes));
                Shutdown();
                return;
            }
        }
    }
#endif
}

} // namespace dino
