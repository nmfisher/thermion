#include "rendering/RenderManager.hpp"
#include <algorithm>
#include <unordered_set>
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

// Worker engines have their own thread. Multiple main-thread engines can
// have independent manual frames open on the same browser thread.
static thread_local std::unordered_set<Renderer*>* renderersWithManualFrames = nullptr;

struct ManualFrameRegistry {
    std::unordered_set<Renderer*> renderers;
    // A static RenderManager can be destroyed after this thread-local set.
    ~ManualFrameRegistry() { renderersWithManualFrames = nullptr; }
};

void RenderManager::setManualFrameInProgress(Renderer* renderer, bool inProgress) {
    if (inProgress) {
        static thread_local ManualFrameRegistry registry;
        renderersWithManualFrames = &registry.renderers;
        registry.renderers.insert(renderer);
    } else if (renderersWithManualFrames) {
        renderersWithManualFrames->erase(renderer);
    }
}

void RenderManager::scheduleCapturePump() {
    if (mCapturePumpTimer != -1 || !mCapturePumpState->alive.load(std::memory_order_acquire)) {
        return;
    }
    mCapturePumpTimer = emscripten_set_timeout(onCapturePump, mCapturePumpDelayMs, this);
    mCapturePumpDelayMs = std::min(mCapturePumpDelayMs * 2.0, kMaxCapturePumpDelayMs);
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

bool RenderManager::expectsRegularFrameLocked() const {
#ifdef THERMION_WEB_MAIN_THREAD
    // Drawing is explicit. There is no worker animation loop to rely on.
    return false;
#else
    if (!mFrameLoopRunning || mResumeTimeInNanos.load(std::memory_order_acquire) == kPaused ||
        std::chrono::high_resolution_clock::now() - mLastRender >= kRegularFrameTimeout) {
        return false;
    }
    return std::any_of(mViewAttachments.begin(), mViewAttachments.end(),
        [](const auto& attachment) { return attachment.swapChain && !attachment.views.empty(); });
#endif
}

// WebGL readPixels completes asynchronously. OpenGLDriver::tick() checks
// the GPU fences during normal frames. Engine::flush() alone never polls them.
// When regular frames stop, skipFrame() ticks and flushes the driver without
// drawing, updating animations or changing the application's pause state.
void RenderManager::runCapturePump() {
    auto pumpState = mCapturePumpState;
    if (!pumpState->alive.load(std::memory_order_acquire) ||
        pumpState->pendingReadbacks.load(std::memory_order_acquire) == 0) {
        return;
    }

    if (mEngine->hasUnrecoverableFailure()) {
        failPendingCaptures();
        return;
    }

    // Managed frames hold mMutex for the entire begin/end pair. A manual
    // frame can span several event-loop turns with the mutex released.
    std::unique_lock<std::mutex> lock(mMutex, std::try_to_lock);
    if (!lock.owns_lock() || (renderersWithManualFrames && renderersWithManualFrames->count(mRenderer))) {
        scheduleCapturePump();
        return;
    }

    // Frames and this timer run on the same engine thread. Release the
    // attachment lock before Filament can dispatch user callbacks.
    const bool waitForFrame = expectsRegularFrameLocked();
    lock.unlock();
    if (waitForFrame) {
        mEngine->flush();
    } else {
        mRenderer->skipFrame(0u, Renderer::SkipFrameHint::SPURIOUS);
    }
    // A completion may destroy the manager during any of these calls.
    if (!pumpState->alive.load(std::memory_order_acquire)) return;
    mEngine->execute();
    if (!pumpState->alive.load(std::memory_order_acquire)) return;
    mEngine->pumpMessageQueues();

    if (pumpState->alive.load(std::memory_order_acquire) &&
        pumpState->pendingReadbacks.load(std::memory_order_acquire) > 0) {
        scheduleCapturePump();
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
