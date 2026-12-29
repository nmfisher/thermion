#if __APPLE__
#include "TargetConditionals.h"
#endif

#ifdef _WIN32
#pragma comment(lib, "Ws2_32.lib")
#endif

#include <math/mat4.h>
#include <utils/EntityManager.h>
#include <utils/Panic.h>
#include <utils/Systrace.h>
#ifdef __EMSCRIPTEN__
#include <emscripten/html5.h>
#include <emscripten/threading.h>
#endif
#include <filament/Box.h>
#include <filament/Camera.h>
#include <filament/ColorGrading.h>
#include <filament/Engine.h>
#include <filament/Fence.h>
#include <filament/IndexBuffer.h>
#include <filament/IndirectLight.h>
#include <filament/LightManager.h>
#include <filament/Material.h>
#include <filament/MaterialInstance.h>
#include <filament/RenderableManager.h>
#include <filament/Scene.h>
#include <filament/Skybox.h>
#include <filament/TransformManager.h>
#include <filament/VertexBuffer.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <limits>
#include <map>
#include <utility>

#include <backend/CallbackHandler.h>
#include <backend/PixelBufferDescriptor.h>

#include "Log.hpp"
#include "rendering/FrameProfile.hpp"
#include "rendering/RenderManager.hpp"
#include "PluginAPI.hpp"

namespace thermion
{

  using namespace filament;
  using namespace filament::math;
  using namespace utils;

  using std::string;

  MaterialInstance *RenderManager::findMaterialOverrideLocked(const View *view) const
  {
    if (!view || mMaterialOverrides.empty()) {
      return nullptr;
    }
    for (const auto &entry : mMaterialOverrides) {
      if (entry.first == view) {
        return entry.second;
      }
    }
    return nullptr;
  }

  void RenderManager::setMaterialOverride(View *view, MaterialInstance *materialInstance)
  {
    if (!view) {
      return;
    }
    std::lock_guard lock(mMutex);
    auto it = std::find_if(mMaterialOverrides.begin(), mMaterialOverrides.end(),
                           [view](const std::pair<View *, MaterialInstance *> &entry)
                           { return entry.first == view; });
    if (materialInstance) {
      if (it != mMaterialOverrides.end()) {
        it->second = materialInstance;
      } else {
        mMaterialOverrides.emplace_back(view, materialInstance);
      }
    } else if (it != mMaterialOverrides.end()) {
      mMaterialOverrides.erase(it);
    }

    for (auto &va : mViewAttachments) {
      for (auto &slot : va.views) {
        if (slot.view == view) {
          slot.materialOverride = materialInstance;
        }
      }
    }
  }

  bool RenderManager::hasAutoGenerateMipmapsLocked(const View *view) const
  {
    if (!view || mAutoGenerateMipmapsViews.empty()) {
      return false;
    }
    return std::find(mAutoGenerateMipmapsViews.begin(), mAutoGenerateMipmapsViews.end(), view) !=
           mAutoGenerateMipmapsViews.end();
  }

  void RenderManager::setAutoGenerateMipmaps(View *view, bool enabled)
  {
    if (!view) {
      return;
    }
    std::lock_guard lock(mMutex);
    if (!enabled && mAutoGenerateMipmapsViews.empty()) {
      return;
    }
    auto it = std::find(mAutoGenerateMipmapsViews.begin(), mAutoGenerateMipmapsViews.end(), view);
    if (enabled) {
      if (it == mAutoGenerateMipmapsViews.end()) {
        mAutoGenerateMipmapsViews.push_back(view);
      }
    } else if (it != mAutoGenerateMipmapsViews.end()) {
      mAutoGenerateMipmapsViews.erase(it);
    }

    for (auto &va : mViewAttachments) {
      for (auto &slot : va.views) {
        if (slot.view == view) {
          slot.generateMipmaps = enabled;
        }
      }
    }
  }

  void RenderManager::generateMipmapsIfEligibleLocked(const View *view)
  {
    if (!mEngine || !view) {
      return;
    }
    auto *renderTarget = view->getRenderTarget();
    if (!renderTarget) {
      return;
    }
    auto *colorTexture = renderTarget->getTexture(RenderTarget::AttachmentPoint::COLOR0);
    if (!colorTexture) {
      return;
    }
    if (colorTexture->getLevels() <= 1) {
      return;
    }
    const auto target = colorTexture->getTarget();
    if (target == Texture::Sampler::SAMPLER_3D ||
        target == Texture::Sampler::SAMPLER_EXTERNAL) {
      return;
    }
    if (!Texture::isTextureFormatMipmappable(*mEngine, colorTexture->getFormat())) {
      return;
    }
    colorTexture->generateMipmaps(*mEngine);
  }

  void RenderManager::renderViewWithMaterialOverrideLocked(
      View *view,
      MaterialInstance *materialOverride,
      bool standalone)
  {
    Scene *scene = view ? view->getScene() : nullptr;
    if (!mEngine || !mRenderer || !view || !scene || !materialOverride) {
      if (mRenderer && view) {
        if (standalone) {
          mRenderer->renderStandaloneView(view);
        } else {
          mRenderer->render(view);
        }
      }
      return;
    }

    auto &rm = mEngine->getRenderableManager();
    mSavedMaterials.clear();

    scene->forEach([&](utils::Entity entity) {
      if (!rm.hasComponent(entity)) {
        return;
      }
      auto ri = rm.getInstance(entity);
      if (!ri) {
        return;
      }
      const size_t primitiveCount = rm.getPrimitiveCount(ri);
      for (size_t p = 0; p < primitiveCount; ++p) {
        auto *original = rm.getMaterialInstanceAt(ri, p);
        if (original && std::strcmp(original->getMaterial()->getName(), "Skybox") == 0) {
          continue;
        }
        mSavedMaterials.push_back({ri, p, original});
        rm.setMaterialInstanceAt(ri, p, materialOverride);
      }
    });

    if (standalone) {
      mRenderer->renderStandaloneView(view);
    } else {
      mRenderer->render(view);
    }

    for (const auto &s : mSavedMaterials) {
      if (s.original) {
        rm.setMaterialInstanceAt(s.instance, s.primitiveIndex, s.original);
      } else {
        rm.clearMaterialInstanceAt(s.instance, s.primitiveIndex);
      }
    }
    mSavedMaterials.clear();
  }

  void RenderManager::renderView(View *view, bool standalone)
  {
    if (!mRenderer || !view) {
      return;
    }
    std::lock_guard lock(mMutex);
#ifdef __EMSCRIPTEN__
    // Filament permits drawing even when beginFrame suggested skipping.
    if (!standalone) setManualFrameInProgress(mRenderer, true);
#endif
    if (auto *overrideMaterial = findMaterialOverrideLocked(view)) {
      renderViewWithMaterialOverrideLocked(view, overrideMaterial, standalone);
    } else if (standalone) {
      mRenderer->renderStandaloneView(view);
    } else {
      mRenderer->render(view);
    }
    if (hasAutoGenerateMipmapsLocked(view)) {
      generateMipmapsIfEligibleLocked(view);
    }
    if (standalone && mEngine) {
      // gc invalidates component instances. Restore all material overrides first.
      mEngine->gc();
    }
  }

  struct CaptureCompletionState
  {
    std::unique_ptr<RenderManager::CaptureResult> result;
    std::atomic<size_t> remaining{0};
    std::function<void(std::unique_ptr<RenderManager::CaptureResult>)> onComplete;
    std::shared_ptr<RenderManager::CapturePumpState> pumpState;
#ifdef __EMSCRIPTEN__
    std::atomic_flag completed = ATOMIC_FLAG_INIT;
#endif

    void complete(bool success)
    {
#ifdef __EMSCRIPTEN__
      // Filament may release the buffers after a fatal error was reported.
      if (completed.test_and_set()) return;
#endif
      if (auto callback = std::exchange(onComplete, nullptr)) callback(success ? std::move(result) : nullptr);
    }
  };

#ifdef __EMSCRIPTEN__
  void RenderManager::failPendingCaptures()
  {
    // A callback can tear down the manager. Keep the list local and leave
    // each buffer owned by its readback handler until Filament releases it.
    auto pending = std::move(mPendingCaptures);
    for (const auto &request : pending)
    {
      if (auto state = request.lock()) state->complete(false);
    }
  }
#endif

  namespace
  {
    class CaptureReadbackHandler final : public filament::backend::CallbackHandler
    {
    public:
      explicit CaptureReadbackHandler(std::shared_ptr<CaptureCompletionState> state)
          : mState(std::move(state))
      {
      }

      ~CaptureReadbackHandler() override = default;

      void post(void *user, Callback callback) override
      {
        callback(user);
      }

      static void onBufferReady(void *, size_t, void *user)
      {
        std::shared_ptr<CaptureCompletionState> state;
        {
          std::unique_ptr<CaptureReadbackHandler> self(
              static_cast<CaptureReadbackHandler *>(user));
          if (self)
          {
            state = std::move(self->mState);
          }
        }
        if (!state)
        {
          return;
        }
        if (state->pumpState)
        {
          state->pumpState->pendingReadbacks.fetch_sub(1, std::memory_order_acq_rel);
        }
        if (state->remaining.fetch_sub(1, std::memory_order_acq_rel) == 1)
        {
          state->complete(true);
        }
      }

    private:
      std::shared_ptr<CaptureCompletionState> mState;
    };
  } // namespace

  void RenderManager::removeSwapChain(SwapChain *swapChain)
  {
    std::lock_guard lock(mMutex);
    auto it = std::remove_if(mViewAttachments.begin(), mViewAttachments.end(),
                             [swapChain](const ViewAttachment &va)
                             { return va.swapChain == swapChain; });
    mViewAttachments.erase(it, mViewAttachments.end());
  }

  void RenderManager::setRenderable(SwapChain *swapChain, View **views, uint8_t numViews)
  {
    std::lock_guard lock(mMutex);

    // Find existing entry for this swapchain
    ViewAttachment *attachment = nullptr;
    for (auto &va : mViewAttachments)
    {
      if (va.swapChain == swapChain)
      {
        attachment = &va;
        break;
      }
    }

    // Create new entry if not found
    if (!attachment)
    {
      mViewAttachments.push_back(ViewAttachment{});
      attachment = &mViewAttachments.back();
      attachment->swapChain = swapChain;
    }

    // Update views
    attachment->views.clear();
    if (views && numViews > 0)
    {
      attachment->views.reserve(numViews);
      for (size_t i = 0; i < numViews; i++)
      {
        if (!views[i])
        {
          LOG_ERROR("View attachment at %zu is nullptr, this is not expected", i);
          continue;
        }
        attachment->views.push_back({
            views[i],
            findMaterialOverrideLocked(views[i]),
            hasAutoGenerateMipmapsLocked(views[i]),
        });
      }
    }
    TRACE("Set %u view attachments for swapchain", numViews);
  }

  void RenderManager::updateAnimationsAndPlugins(uint64_t frameTimeInNanos)
  {
#ifdef THERMION_PROFILE_FRAMES
    const auto start = frame_profile::Clock::now();
#endif
    for (auto animationManager : mAnimationManagers)
    {
      animationManager->update(frameTimeInNanos);
    }
#ifdef THERMION_PROFILE_FRAMES
    static thread_local frame_profile::FrameTimingWindow animation;
    animation.record("animation", frame_profile::Clock::now() - start);
#endif
    thermion::plugin::UpdatePlugins(mEngine, frameTimeInNanos);
  }

  bool RenderManager::renderSwapChainAt(size_t index, uint64_t frameTimeInNanos)
  {
    if (index >= mViewAttachments.size()) return false;
    auto &attachment = mViewAttachments[index];
    if (!attachment.swapChain)
    {
      Log("No swapchain, ignoring");
      return false;
    }

    // Skip the entire begin/render/end cycle if no views are
    // attached. setRendering(false) and detach(view) both remove the
    // view from this entry's view list but leave the swap chain
    // entry behind for later reattachment, so we can land in this
    // function with the swap chain still in `mViewAttachments` but
    // nothing to render. Calling beginFrame / endFrame on a swap
    // chain that has no work is wasteful in single-viewer apps and
    // dangerous in multi-viewer ones: Filament's Renderer is
    // documented as one-Renderer-per-one-window, but Thermion shares
    // a single Renderer across every swap chain in the engine, so
    // its `mSwapChain` member gets set/cleared rapidly across the
    // iteration. An empty-views begin/end fires the same internal
    // state machine as a real frame, opening a window for the
    // SwapChain validity assertion at endFrame:490 to trip during
    // dispose / mount transitions.
    if (attachment.views.empty())
    {
      return false;
    }

#ifdef THERMION_PROFILE_FRAMES
    const auto admissionStart = frame_profile::Clock::now();
#endif
    auto beforeBegin = std::chrono::high_resolution_clock::now();
    bool beginFrame = mRenderer->beginFrame(attachment.swapChain, frameTimeInNanos);
#ifdef __EMSCRIPTEN__
    // Filament 1.77.2 flushes its queued backend poll after rejecting admission.
    // Its single-threaded flush executes that work, so one retry can use fresh
    // fence state. Each attempt advances Filament's internal frame bookkeeping.
    if (!beginFrame) {
      beginFrame = mRenderer->beginFrame(attachment.swapChain, frameTimeInNanos);
    }
#endif
#ifdef THERMION_PROFILE_FRAMES
    static thread_local frame_profile::FrameTimingWindow admission;
    admission.record("beginFrame", frame_profile::Clock::now() - admissionStart, beginFrame);
#endif
    auto afterBegin = std::chrono::high_resolution_clock::now();
    float beginMs = std::chrono::duration_cast<std::chrono::nanoseconds>(afterBegin - beforeBegin).count() / 1e6f;

    if (!beginFrame)
    {
      float sinceLastMs = std::chrono::duration_cast<std::chrono::nanoseconds>(
                              std::chrono::high_resolution_clock::now() - mLastRender).count() / 1e6f;
      TRACE("Skipping frame for swapchain %zu (%.3f ms since last endFrame())", index, sinceLastMs);
      (void)beginMs;
      return false;
    }

    float sinceLastMs = std::chrono::duration_cast<std::chrono::nanoseconds>(
                            std::chrono::high_resolution_clock::now() - mLastRender).count() / 1e6f;
    TRACE("Beginning frame for swapchain %zu (%.3f ms since last endFrame())", index, sinceLastMs);

#ifdef THERMION_PROFILE_FRAMES
    const auto drawStart = frame_profile::Clock::now();
#endif
    int numRendered = 0;
    for (const auto &slot : attachment.views)
    {
      if (!slot.view) continue;
      numRendered++;
      if (slot.materialOverride) {
        renderViewWithMaterialOverrideLocked(slot.view, slot.materialOverride, false);
      } else {
        mRenderer->render(slot.view);
      }
      if (slot.generateMipmaps) {
        generateMipmapsIfEligibleLocked(slot.view);
      }
    }

    auto beforeEnd = std::chrono::high_resolution_clock::now();
    mRenderer->endFrame();
    mLastRender = std::chrono::high_resolution_clock::now();
#ifdef THERMION_PROFILE_FRAMES
    static thread_local frame_profile::FrameTimingWindow draw;
    draw.record("draw+endFrame", frame_profile::Clock::now() - drawStart);
#endif
    float endFrameMs = std::chrono::duration_cast<std::chrono::nanoseconds>(mLastRender - beforeEnd).count() / 1e6f;

    TRACE("%d views rendered for swapchain %zu", numRendered, index);

    if (endFrameMs > 5.0f) {
      TRACE( "[RENDER] endFrame() took %.1fms (GPU stall?)\n", endFrameMs);
    }

    return numRendered > 0;
  }

  bool RenderManager::render(uint64_t frameTimeInNanos,
                             const std::function<void(const View *)> &onViewSubmitted)
  {
    auto startTime = std::chrono::high_resolution_clock::now();

    std::lock_guard lock(mMutex);

    // Flutter can still draw into a replacement texture while paused.
    // Only advance animations and plugins for frames requested since resume.
    // An older frame might have been waiting for a Dart hook to finish.
    const auto resumeTime = mResumeTimeInNanos.load();
    if (resumeTime != kPaused && frameTimeInNanos >= resumeTime) {
      updateAnimationsAndPlugins(mSimulationClock.sample(frameTimeInNanos, resumeTime));
    }

    auto durationNs = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::high_resolution_clock::now() - mLastRender).count() / 1e6f;
    TRACE("Updated animations in %.3f ms", durationNs);

    bool rendered = false;
    int skippedCount = 0;
    for (size_t i = 0; i < mViewAttachments.size(); i++)
    {
      if (renderSwapChainAt(i, frameTimeInNanos)) {
        rendered = true;
        if (onViewSubmitted) {
          for (const auto &slot : mViewAttachments[i].views) {
            if (slot.view) onViewSubmitted(slot.view);
          }
        }
      } else if (mViewAttachments[i].swapChain) {
        skippedCount++;
      }
    }

    #ifdef __EMSCRIPTEN__
        mEngine->execute();
    #endif

    auto endTime = std::chrono::high_resolution_clock::now();
    durationNs = std::chrono::duration_cast<std::chrono::nanoseconds>(endTime - startTime).count();
    float durationMs = durationNs / 1e6f;

    TRACE("Total render() time for %zu swapchains: %.3f ms", mViewAttachments.size(), durationMs);

    static int renderCount = 0;
    static int totalSkips = 0;
    static float maxRenderMs = 0;
    static float sumRenderMs = 0;
    renderCount++;
    totalSkips += skippedCount;
    if (durationMs > maxRenderMs) maxRenderMs = durationMs;
    sumRenderMs += durationMs;

    if (renderCount <= 3 || renderCount % 120 == 0) {
      float avgMs = sumRenderMs / (renderCount <= 3 ? renderCount : 120);
      TRACE( "[RENDER] #%d %.1fms (avg=%.1fms max=%.1fms) skips=%d rendered=%d\n",
              renderCount, durationMs, avgMs, maxRenderMs, totalSkips, rendered);
      if (renderCount > 3) {
        maxRenderMs = 0;
        sumRenderMs = 0;
        totalSkips = 0;
      }
    }
    if (rendered) {
      mSubmittedFrameCount.fetch_add(1, std::memory_order_relaxed);
    }
    return rendered;
  }

  void RenderManager::setPaused(bool paused)
  {
    // The render thread can hold mMutex while waiting for an upload callback
    // on the main thread. Taking that lock here would deadlock both threads.
    if (paused) {
      mResumeTimeInNanos.store(kPaused);
    } else {
      // Ignore duplicate resume calls. Each new resume timestamp makes the
      // clock skip the interval between two frames.
      uint64_t expected = kPaused;
      const auto now = std::chrono::steady_clock::now().time_since_epoch();
      mResumeTimeInNanos.compare_exchange_strong(expected,
          std::chrono::duration_cast<std::chrono::nanoseconds>(now).count());
    }
  }

  void RenderManager::setTargetFps(int fps)
  {
    mTargetFps.store(fps > 0 ? fps : 0, std::memory_order_relaxed);
  }

  void RenderManager::flushCommands()
  {
#ifdef __EMSCRIPTEN__
    mEngine->flush();
    mEngine->execute();
    mEngine->pumpMessageQueues();
#endif
  }

  bool RenderManager::tick(uint64_t frameTimeInNanos)
  {
    std::lock_guard<std::mutex> lock(mMutex);

    // The web worker draws on its own browser callbacks. Waiting for Dart
    // to request each frame can miss a frame when the worker runs first.
    // Even while paused, we must process queued uploads at the end of tick().
    const auto resumeTime = mResumeTimeInNanos.load();
    const bool pauseChanged = resumeTime != mLastTickResumeTime;
    if (pauseChanged) {
      // The app may have paused and resumed between ticks. Let the first
      // frame after resume draw immediately, even at a low target frame rate.
      mLastTickResumeTime = resumeTime;
      mFrameRateGate.reset();
    }

    bool anyRendered = false;
    if (resumeTime == kPaused) {
      // Ask Filament to free unused memory once when drawing stops.
      if (pauseChanged && mRenderer) {
        mRenderer->skipFrame(frameTimeInNanos, Renderer::SkipFrameHint::RECLAIM_MEMORY);
      }
    } else if (frameTimeInNanos < resumeTime ||
               !mFrameRateGate.admit(frameTimeInNanos, mTargetFps.load(std::memory_order_relaxed))) {
      // Tell Filament once per skipped frame, even with multiple swapchains.
      if (mRenderer) mRenderer->skipFrame(frameTimeInNanos, Renderer::SkipFrameHint::SPURIOUS);
    } else {
      updateAnimationsAndPlugins(mSimulationClock.sample(frameTimeInNanos, resumeTime));

      for (size_t i = 0; i < mViewAttachments.size(); i++)
      {
        if (!mViewAttachments[i].swapChain) continue;
        if (renderSwapChainAt(i, frameTimeInNanos)) {
          anyRendered = true;
        }
      }
    }

#ifdef __EMSCRIPTEN__
    // Without a rendered frame there is no endFrame() to submit uploads.
    // Submit them before draining the backend, then deliver their release
    // callbacks even when no visible frame was rendered.
    if (!anyRendered) {
      mEngine->flush();
    }
    mEngine->execute();
    // TODO should this be called for non-web platforms too? Otherwise we need to wait for a frame to render
    // to handle user callbacks, which is risky when an application is paused as messages can pile up.
    mEngine->pumpMessageQueues();
#endif

    if (anyRendered) {
      mSubmittedFrameCount.fetch_add(1, std::memory_order_relaxed);
    }
    return anyRendered;
  }

  void RenderManager::addAnimationManager(AnimationManager *animationManager)
  {
    std::lock_guard<std::mutex> lock(mMutex);
    mAnimationManagers.push_back(animationManager);
  }

  void RenderManager::removeAnimationManager(AnimationManager *animationManager)
  {
    std::lock_guard<std::mutex> lock(mMutex);
    auto it = std::find(mAnimationManagers.begin(), mAnimationManagers.end(), animationManager);
    if (it != mAnimationManagers.end())
    {
      mAnimationManagers.erase(it);
    }
  }

  bool RenderManager::capture(
      SwapChain *swapChain,
      uint64_t frameTimeInNanos,
      bool render,
      const std::vector<CaptureViewRequest> &views,
      std::function<void(std::unique_ptr<CaptureResult>)> onComplete)
  {
    if (!mEngine || !mRenderer || !swapChain || views.empty())
    {
      return false;
    }

#ifdef __EMSCRIPTEN__
    if (mEngine->hasUnrecoverableFailure()) return false;
#endif
    std::vector<size_t> byteSizes;
    byteSizes.reserve(views.size());
    for (const auto &req : views)
    {
      if (!req.view || req.width == 0 || req.height == 0)
      {
        return false;
      }
      const size_t bpp = Texture::PixelBufferDescriptor::computePixelSize(req.format, req.type);
      if (bpp == 0)
      {
        return false;
      }
      const size_t w = static_cast<size_t>(req.width);
      const size_t h = static_cast<size_t>(req.height);
      if (w > std::numeric_limits<size_t>::max() / h)
      {
        return false;
      }
      const size_t pixelCount = w * h;
      if (pixelCount > std::numeric_limits<size_t>::max() / bpp)
      {
        return false;
      }
      const size_t totalBytes = pixelCount * bpp;
      if (totalBytes > std::numeric_limits<uint32_t>::max())
      {
        return false;
      }
      byteSizes.push_back(totalBytes);
    }

    auto state = std::make_shared<CaptureCompletionState>();
    state->result = std::make_unique<CaptureResult>();
    state->result->buffers.resize(views.size());
    for (size_t i = 0; i < views.size(); ++i)
    {
      state->result->buffers[i].resize(byteSizes[i]);
    }
    // Keep one extra count until after unlock() and initial pump so synchronous
    // readPixels completion cannot invoke onComplete while mMutex is held.
    state->remaining.store(views.size() + 1, std::memory_order_release);
    state->onComplete = std::move(onComplete);
    state->pumpState = mCapturePumpState;

    std::unique_lock<std::mutex> lock(mMutex);

    bool beginFrame = mRenderer->beginFrame(swapChain, frameTimeInNanos);
#ifdef __EMSCRIPTEN__
    if (!beginFrame)
    {
      beginFrame = mRenderer->beginFrame(swapChain, frameTimeInNanos);
    }
#endif
    if (!beginFrame)
    {
      return false;
    }

    mCapturePumpState->pendingReadbacks.fetch_add(
        static_cast<uint32_t>(views.size()), std::memory_order_acq_rel);

    for (size_t i = 0; i < views.size(); ++i)
    {
      const auto &req = views[i];
      if (render)
      {
        if (auto *overrideMaterial = findMaterialOverrideLocked(req.view))
        {
          renderViewWithMaterialOverrideLocked(req.view, overrideMaterial, false);
        }
        else
        {
          mRenderer->render(req.view);
        }
        if (hasAutoGenerateMipmapsLocked(req.view))
        {
          generateMipmapsIfEligibleLocked(req.view);
        }
      }

      auto *handler = new CaptureReadbackHandler(state);
      auto pbd = Texture::PixelBufferDescriptor(
          state->result->buffers[i].data(),
          state->result->buffers[i].size(),
          req.format,
          req.type,
          1,
          0,
          0,
          0,
          handler,
          &CaptureReadbackHandler::onBufferReady,
          handler);

      if (req.renderTarget)
      {
        mRenderer->readPixels(req.renderTarget, 0, 0, req.width, req.height, std::move(pbd));
      }
      else
      {
        mRenderer->readPixels(0, 0, req.width, req.height, std::move(pbd));
      }
    }

    mRenderer->endFrame();
    mLastRender = std::chrono::high_resolution_clock::now();
    lock.unlock();

#ifdef __EMSCRIPTEN__
    mEngine->flush();
    mEngine->execute();
    mEngine->pumpMessageQueues();
#else
#if defined(THERMION_SUPPORTS_WEBGPU)
    // The WebGPU backend completes readPixels through Dawn buffer-map
    // callbacks, which only fire when Dawn processes its events. On native
    // (non-Emscripten) builds nothing pumps Dawn between frames — the
    // engine thread blocks in waitForCommands() after executing the frame —
    // so the readback below would stay pending forever and the capture
    // would never complete (observed as a hang on llvmpipe/lavapipe).
    //
    // Engine::flushAndWait() is the sanctioned pump: it dispatches
    // WebGPUDriver::finish(), which loops wgpuInstanceProcessEvents() until
    // every pending readback map has completed, then drains the scheduled
    // readback callbacks via Driver::purge(). By the time it returns, each
    // CaptureReadbackHandler::onBufferReady has run.
    if (state->remaining.load(std::memory_order_acquire) > 1)
    {
      mEngine->flushAndWait();
    }
#endif
#endif

    if (state->remaining.fetch_sub(1, std::memory_order_acq_rel) == 1)
    {
      state->complete(true);
    }
#ifdef __EMSCRIPTEN__
    else
    {
      // Only asynchronous requests need failure notification from the pump.
      mPendingCaptures.erase(std::remove_if(mPendingCaptures.begin(), mPendingCaptures.end(),
          [](const auto &request) { return request.expired(); }), mPendingCaptures.end());
      mPendingCaptures.emplace_back(state);
      mCapturePumpDelayMs = kInitialCapturePumpDelayMs;
      scheduleCapturePump();
    }
#endif

    return true;
  }

  RenderManager::~RenderManager() {
    mCapturePumpState->alive.store(false, std::memory_order_release);
#ifdef __EMSCRIPTEN__
    stopFrameLoop();
    stopCapturePump();
    setManualFrameInProgress(mRenderer, false);
#endif
  }

} // namespace thermion
