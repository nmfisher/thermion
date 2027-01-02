#include "rendering/EngineApiLock.hpp"
#ifdef __EMSCRIPTEN__
#include "rendering/RenderManager.hpp"
#endif
#ifdef _WIN32
#include "ThermionWin32.h"
#endif

#include "Log.hpp"

#include <algorithm>
#include <thread>
#include <functional>

#include <filament/Engine.h>
#include <filament/Fence.h>
#include <filament/Renderer.h>
#include <filament/SwapChain.h>
#include <filament/Texture.h>
#include <filament/Viewport.h>
#include <filament/View.h>
#include <math/mat4.h>

#include "c_api/TTexture.h"

#ifdef __cplusplus
namespace thermion
{
    extern "C"
    {

#endif

#include "c_api/TRenderer.h"

static_assert(sizeof(TFrameInfo) == sizeof(::filament::Renderer::FrameInfo),
              "TFrameInfo size drift: no longer matches filament::Renderer::FrameInfo.");

EMSCRIPTEN_KEEPALIVE void Renderer_setClearOptions(TRenderer *tRenderer, double clearR, double clearG, double clearB, double clearA, uint8_t clearStencil, bool clear, bool discard) {
    THERMION_ENGINE_API_GUARD;
    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    filament::Renderer::ClearOptions clearOpts;
    clearOpts.clearColor = filament::math::float4 { static_cast<float>(clearR), static_cast<float>(clearG), static_cast<float>(clearB),static_cast<float>(clearA)};
    clearOpts.clear = clear;
    clearOpts.discard = discard;
    clearOpts.clearStencil = clearStencil;
    renderer->setClearOptions(clearOpts);
}

EMSCRIPTEN_KEEPALIVE bool Renderer_beginFrame(TRenderer *tRenderer, TSwapChain *tSwapChain, uint64_t frameTimeInNanos) {
    THERMION_ENGINE_API_GUARD;
    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    auto *swapChain = reinterpret_cast<filament::SwapChain *>(tSwapChain);
    const bool accepted = renderer->beginFrame(swapChain, frameTimeInNanos);
#ifdef __EMSCRIPTEN__
    RenderManager::setManualFrameInProgress(renderer, accepted);
#endif
    return accepted;
}

EMSCRIPTEN_KEEPALIVE void Renderer_endFrame(TRenderer *tRenderer) {
    THERMION_ENGINE_API_GUARD;
    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    renderer->endFrame();
#ifdef __EMSCRIPTEN__
    RenderManager::setManualFrameInProgress(renderer, false);
#endif
}

EMSCRIPTEN_KEEPALIVE void Renderer_render(TRenderer *tRenderer, TView *tView) {
    THERMION_ENGINE_API_GUARD;
    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    auto *view = reinterpret_cast<filament::View *>(tView);
#ifdef __EMSCRIPTEN__
    // Rendering after a rejected beginFrame opens the frame after all.
    RenderManager::setManualFrameInProgress(renderer, true);
#endif
    renderer->render(view);
}

EMSCRIPTEN_KEEPALIVE void Renderer_renderStandaloneView(TRenderer *tRenderer, TView *tView) {
    THERMION_ENGINE_API_GUARD;
    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    auto *view = reinterpret_cast<filament::View *>(tView);
    renderer->renderStandaloneView(view);
    // Standalone draws have no endFrame to advance the entity epoch.
    renderer->getEngine()->gc();
}

EMSCRIPTEN_KEEPALIVE void Renderer_setFrameRateOptions(
    TRenderer *tRenderer,
    float headRoomRatio,
    float scaleRate,
    uint8_t history,
    uint8_t interval
) {
    THERMION_ENGINE_API_GUARD;
    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    filament::Renderer::FrameRateOptions fro;
    fro.headRoomRatio = headRoomRatio;
    fro.scaleRate = scaleRate;
    fro.history = history;
    fro.interval = interval;
    renderer->setFrameRateOptions(fro);
}

EMSCRIPTEN_KEEPALIVE void Renderer_setDisplayInfo(TRenderer *tRenderer, float refreshRate) {
    THERMION_ENGINE_API_GUARD;
    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    filament::Renderer::DisplayInfo info;
    info.refreshRate = refreshRate;
    renderer->setDisplayInfo(info);
}

EMSCRIPTEN_KEEPALIVE size_t Renderer_getMaxFrameHistorySize(TRenderer *tRenderer) {
    THERMION_ENGINE_API_GUARD;
    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    return renderer->getMaxFrameHistorySize();
}

EMSCRIPTEN_KEEPALIVE size_t Renderer_getFrameInfoHistory(TRenderer *tRenderer, TFrameInfo *out, size_t capacity) {
    THERMION_ENGINE_API_GUARD;
    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    const size_t requested = std::min<size_t>(capacity, renderer->getMaxFrameHistorySize());
    if (out == nullptr || requested == 0) {
        return 0;
    }
    const auto history = renderer->getFrameInfoHistory(requested);
    const size_t count = std::min<size_t>(requested, history.size());
    for (size_t i = 0; i < count; i++) {
        const auto &info = history[i];
        out[i] = TFrameInfo {
            info.frameId,
            info.gpuFrameDuration,
            info.denoisedGpuFrameDuration,
            info.beginFrame,
            info.endFrame,
            info.backendBeginFrame,
            info.backendEndFrame,
            info.gpuFrameComplete,
            info.vsync,
            info.displayPresent,
            info.presentDeadline,
            info.displayPresentInterval,
            info.compositionToPresentLatency,
            info.expectedPresentLatency,
            info.frameScheduleTime,
        };
    }
    return count;
}

// When THERMION_SUPPORTS_WEBGPU is defined, we need to synchronise the
// async Dawn readback.  The WebGPU backend queues a GPU→CPU staging copy
// that only completes once Dawn has processed events.  The Dawn event
// processing is done in Engine_flushAndWait() (TEngine.cpp) which runs
// after endFrame during the Dart capture() flow.  The callback handler
// here is the same for all backends — on synchronous backends the
// callback fires inside readPixels(); on WebGPU it fires later during
// flushAndWait when Dawn events are processed.
class CaptureCallbackHandler : public filament::backend::CallbackHandler
{
  void post(void *user, Callback callback)
  {
    callback(user);
    delete this;
  }
};


EMSCRIPTEN_KEEPALIVE void Renderer_readPixels(
    TRenderer *tRenderer,
    uint32_t width, uint32_t height, uint32_t xOffset, uint32_t yOffset,
    TRenderTarget *tRenderTarget,
    TPixelDataFormat tPixelBufferFormat,
    TPixelDataType tPixelDataType,
    uint8_t *out,
    size_t outLength) {
    THERMION_ENGINE_API_GUARD;

    auto *renderer = reinterpret_cast<filament::Renderer *>(tRenderer);
    auto *renderTarget = reinterpret_cast<filament::RenderTarget *>(tRenderTarget);

    filament::backend::PixelDataFormat pixelBufferFormat = static_cast<filament::backend::PixelDataFormat>(tPixelBufferFormat);
    filament::backend::PixelDataType pixelDataType = static_cast<filament::backend::PixelDataType>(tPixelDataType);

    auto *dispatcher = new CaptureCallbackHandler();
    auto callback = [](void *buf, size_t size, void *data)
    {
    };

    auto pbd = filament::Texture::PixelBufferDescriptor(
        out, outLength,
        pixelBufferFormat,
        pixelDataType,
        dispatcher,
        callback,
        out
    );

    if(renderTarget) {
        renderer->readPixels(renderTarget, xOffset, yOffset, width, height, std::move(pbd));
    } else {
        renderer->readPixels(xOffset, yOffset, width, height, std::move(pbd));
    }
}


#ifdef __cplusplus
    }
}
#endif
