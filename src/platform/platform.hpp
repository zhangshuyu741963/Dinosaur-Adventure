#pragma once

#include "core/types.hpp"
#include "core/input.hpp"
#include "core/config.hpp"
#include "render/ui_overlay.hpp"
#include "platform/presenter.hpp"
#include <cstddef>
#include <cstdint>

namespace dino {

// Platform abstraction for windowing, input, timing, and frame presentation.
class IPlatform {
public:
    virtual ~IPlatform() noexcept = default;

    virtual bool        Init(const char* utf8Title, DisplayMode initialMode = DISP_1080P_WINDOW) noexcept = 0;
    virtual void        Shutdown() noexcept = 0;
    virtual void        SetWindowTitleUtf8(const char* utf8Title) noexcept = 0;
    virtual void        ApplyDisplayMode(DisplayMode mode) noexcept = 0;
    virtual DisplayMode GetDisplayMode() const noexcept = 0;
    virtual void        GetClientSize(int& outW, int& outH) const noexcept { outW = 1920; outH = 1080; }

    virtual PresenterKind GetPresenterKind() const noexcept = 0;
    virtual const char*   GetPresenterName() const noexcept = 0;
    virtual bool          HasHardwareVsync() const noexcept = 0;

    virtual bool     PollEvents() noexcept = 0;
    virtual uint16_t SampleActionHeld(const KeyBindings& keys) const noexcept = 0;
    virtual bool     ConsumeDebugToggle() noexcept = 0;
    virtual bool     ConsumeMuteToggle() noexcept = 0;
    virtual bool     ConsumeLangToggle() noexcept = 0;
    virtual bool     ConsumeFullscreenToggle() noexcept = 0;
    virtual bool     ConsumeGuideShortcut() noexcept = 0;
    virtual bool     ConsumeConfirm() noexcept = 0;
    virtual bool     ConsumeCancel() noexcept = 0;
    virtual bool     IsPointerHeld() const noexcept { return false; }
    virtual bool     ConsumePointerClick() noexcept { return false; }
    virtual int8_t   ConsumeDirectRolePick() noexcept = 0;
    virtual int      ConsumeLastKeyDown() noexcept = 0;

    virtual void   Present(const uint32_t* framebuffer, const UiOverlay* ui = nullptr,
                           int fbW = LOGIC_W, int fbH = LOGIC_H) noexcept = 0;
    virtual double NowSeconds() const noexcept = 0;
    virtual void   PaceFrame60Hz(double frameStartSec) const noexcept = 0;
    virtual void   SleepMs(uint32_t ms) const noexcept = 0;
};

IPlatform& GetDefaultPlatform() noexcept;

namespace PlatformFS {
    bool ResolveAssetPath(const char* relPath, char* outPath, size_t outCap) noexcept;
    void InitSessionLogger() noexcept;
    bool LoadSaveData(SaveData& outSave, SaveLoadStatus* outStatus = nullptr, uint32_t* outFromVersion = nullptr) noexcept;
    bool WriteSaveData(const SaveData& save) noexcept;
    bool LoadSaveDataAt(const char* savePath, SaveData& outSave, SaveLoadStatus* outStatus = nullptr, uint32_t* outFromVersion = nullptr) noexcept;
    bool WriteSaveDataAt(const char* savePath, const SaveData& save) noexcept;
    const char* VkToShortName(uint16_t vk) noexcept;
    void ShowErrorBox(const char* utf8Title, const char* utf8Message) noexcept;
    bool RenderSnapshot1080pBmp(const char* outBmpPath, const uint32_t* framebuffer, const UiOverlay* ui) noexcept;
} // namespace PlatformFS

} // namespace dino
