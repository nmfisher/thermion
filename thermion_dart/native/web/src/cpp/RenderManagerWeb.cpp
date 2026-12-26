#include "rendering/RenderManager.hpp"
#include <algorithm>
#include <emscripten/emscripten.h>
#include <emscripten/html5.h>
#include <emscripten/eventloop.h>

namespace thermion {

void RenderManager::startFrameLoop() {
#ifndef THERMION_WEB_MAIN_THREAD
    if (mFrameLoopRunning) return;
    mFrameLoopRunning = true;
    mNextFrameTimeMs = 0;
    // Emscripten's previous main loop used a timer on workers without rAF.
    // Keep that fallback when scheduling frames directly.
    mFrameLoopUsesTimeout = EM_ASM_INT(return typeof requestAnimationFrame !== 'function');
    requestNextFrame();
#endif
}

void RenderManager::stopFrameLoop() {
#ifndef THERMION_WEB_MAIN_THREAD
    mFrameLoopRunning = false;
    if (mAnimationFrameRequest != -1) {
        if (mFrameLoopUsesTimeout) emscripten_clear_timeout(mAnimationFrameRequest);
        else emscripten_cancel_animation_frame(mAnimationFrameRequest);
        mAnimationFrameRequest = -1;
    }
#endif
}

void RenderManager::scheduleCapturePump(double delayMs) {
    if (mCapturePumpTimer != -1 || !mCapturePumpState->alive.load(std::memory_order_acquire)) {
        return;
    }
    mCapturePumpTimer = emscripten_set_timeout(onCapturePump, delayMs, this);
}

void RenderManager::stopCapturePump() {
    if (mCapturePumpTimer != -1) {
        emscripten_clear_timeout(mCapturePumpTimer);
        mCapturePumpTimer = -1;
    }
}

void RenderManager::onCapturePump(void *manager) {
    auto *self = static_cast<RenderManager *>(manager);
    self->mCapturePumpTimer = -1;
    self->runCapturePump();
}

void RenderManager::runCapturePump() {
    auto pumpState = mCapturePumpState;
    if (!pumpState->alive.load(std::memory_order_acquire)) {
        return;
    }
    if (pumpState->pendingReadbacks.load(std::memory_order_acquire) == 0 ||
        !mEngine || !mRenderer || mEngine->hasUnrecoverableFailure()) {
        mCapturePumpDelayMs = kInitialCapturePumpDelayMs;
        return;
    }

    bool tickedDriver = false;
    {
        std::unique_lock<std::mutex> lock(mMutex, std::try_to_lock);
        if (lock.owns_lock() && !mInFrame) {
            const double nowMs = emscripten_get_now();
            const bool regularLoopActive =
#ifdef THERMION_WEB_MAIN_THREAD
                false;
#else
                mFrameLoopRunning &&
                !mRenderPaused.load(std::memory_order_acquire) &&
                hasRenderableViewsLocked();
#endif
            const bool driverTickedRecently =
                mDriverTickEpoch != mLastPumpDriverTickEpoch ||
                (nowMs - mLastDriverTickMs) < kStaleDriverTickMs;

            if (!regularLoopActive || !driverTickedRecently) {
                // Filament's WebGL2 readPixels polls PBO fences in
                // OpenGLDriver::tick(), which Engine::flush() does not invoke.
                // skipFrame() dispatches driver.tick() outside beginFrame/
                // endFrame without rendering a frame or resuming idle drawing.
                mRenderer->skipFrame(0u);
                ++mDriverTickEpoch;
                mLastDriverTickMs = nowMs;
                tickedDriver = true;
            }
            mLastPumpDriverTickEpoch = mDriverTickEpoch;
        }
    }

    if (!tickedDriver) {
        mEngine->flush();
    }
    mEngine->execute();
    mEngine->pumpMessageQueues();

    if (!pumpState->alive.load(std::memory_order_acquire)) {
        return;
    }
    if (pumpState->pendingReadbacks.load(std::memory_order_acquire) > 0 &&
        !mEngine->hasUnrecoverableFailure()) {
        const double delay = mCapturePumpDelayMs;
        mCapturePumpDelayMs = std::min(mCapturePumpDelayMs * 2.0, kMaxCapturePumpDelayMs);
        scheduleCapturePump(delay);
    } else {
        mCapturePumpDelayMs = kInitialCapturePumpDelayMs;
    }
}

#ifndef THERMION_WEB_MAIN_THREAD
void RenderManager::requestNextFrame() {
    if (mFrameLoopUsesTimeout) {
        // Keep Emscripten's 60 Hz timer cadence, including time spent rendering.
        const double now = emscripten_get_now();
        constexpr double interval = 1000.0 / 60.0;
        if (mNextFrameTimeMs == 0) mNextFrameTimeMs = now + interval;
        while (now + 2 >= mNextFrameTimeMs) mNextFrameTimeMs += interval;
        mAnimationFrameRequest = emscripten_set_timeout(
            onFrameTimeout, std::max(mNextFrameTimeMs - now, 0.0), this);
    } else {
        mAnimationFrameRequest = emscripten_request_animation_frame(onAnimationFrame, this);
    }
}

void RenderManager::onFrameTimeout(void* manager) {
    onAnimationFrame(emscripten_performance_now(), manager);
}

bool RenderManager::onAnimationFrame(double timestampMs, void* manager) {
    auto* self = static_cast<RenderManager*>(manager);
    self->mAnimationFrameRequest = -1;
    // rAF uses this worker's performance timeline. Emscripten's steady clock
    // can have a different origin when pthreads synchronize their clocks.
    static thread_local const double clockOffsetMs = emscripten_get_now() - emscripten_performance_now();
    self->tick(static_cast<uint64_t>(std::max(0.0, timestampMs + clockOffsetMs) * 1e6));
    if (self->mFrameLoopRunning) {
        self->requestNextFrame();
    }
    return false;
}
#endif

} // namespace thermion
