#pragma once

#include "core/types.hpp"
#include "render/ui_overlay.hpp"
#include <cstdint>

namespace dino {

enum PresenterKind : uint8_t {
    PRESENTER_GDI_SW = 0, // CPU GDI DIBSection fallback
    PRESENTER_GL_HW  = 1  // OpenGL textured quad + WGL VSync
};

class IPresenter {
public:
    virtual ~IPresenter() noexcept = default;

    virtual PresenterKind Kind() const noexcept = 0;
    virtual const char*   BackendName() const noexcept = 0;
    virtual bool          HasHardwareVsync() const noexcept = 0;
    virtual void          Resize(int clientW, int clientH) noexcept = 0;
    virtual void          Present(const uint32_t* framebuffer, const UiOverlay* ui,
                                  int fbW = LOGIC_W, int fbH = LOGIC_H) noexcept = 0;
    virtual void          Shutdown() noexcept = 0;
};

} // namespace dino
