#pragma once

#include "rendering/JobThreadBase.hpp"
#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <emscripten/threading.h>

namespace thermion {

struct WebGLContextAttributesConfig {
    bool alpha = true;
    bool depth = true;
    bool stencil = true;
    bool antialias = false;
    bool preserveDrawingBuffer = false;
    // Matches Emscripten's EM_WEBGL_POWER_PREFERENCE_*:
    // 0 = default, 1 = low-power, 2 = high-performance.
    int powerPreference = 2;
};

// An event-driven worker: commands run in yielding FIFO batches independently
// of animation-frame drawing. Drawing can happen between batches, so a group
// of commands is not an atomic transaction. Use create()/destroy() for ownership.
// THERMION_WEB_MAIN_THREAD executes commands inline without starting a worker.
class WebJobThread final : public JobThreadBase {
public:
    explicit WebJobThread(const char* canvasSelector);
    ~WebJobThread() override;

    // Returns null if the pthread cannot start. Owns a copy of the selector.
    static std::unique_ptr<WebJobThread> create(const char* canvasSelector = "#thermion_canvas");
    // Consumes ownership and returns without blocking the browser. The worker
    // drains accepted work, then deletes itself. Never use it afterward.
    static void destroy(std::unique_ptr<WebJobThread> thread);

    bool isStopping() const override { return _stopping.load(std::memory_order_acquire); }

    // Borrowed selector for the job running on this thread; null outside a job.
    static const char* currentCanvasSelector();

    // Borrowed selector this thread was created with ("#thermion_canvas"
    // when none was given). Valid for the thread's lifetime, readable from
    // any thread.
    const char* canvasSelector() const { return _canvasSelector.c_str(); }

    // Per-thread WebGL2 context attributes used when Engine_create creates a
    // WebGL2 context on this job thread.
    void setGLContextAttributes(const WebGLContextAttributesConfig& attributes);
    WebGLContextAttributesConfig glContextAttributes() const;
    static WebGLContextAttributesConfig currentGLContextAttributes();

    // Posted callbacks outlive their worker and are serviced by browser events.
    void dispatchCallback(std::function<void()> callback) const;
    static void dispatchCallbackTo(pthread_t caller, std::function<void()> callback);
    pthread_t callerThread() const { return _caller; }
    static void executeCallbacks();
    // Called on the owning thread. Clear it before destroying its captures.
    // On the main thread clearing the hook settles all pending work first,
    // including work submitted by the release callbacks that drain runs:
    // once the hook is gone nothing remains to drain it (detach/destroy both
    // clear the hook).
    void setAfterBatchCallback(std::function<void()> callback) {
#ifdef THERMION_WEB_MAIN_THREAD
        if (!callback) drainPendingUntilIdle();
#endif
        _afterBatch = std::move(callback);
    }
#ifdef THERMION_WEB_MAIN_THREAD
    // Drains the backend now without claiming the enclosing job is finished:
    // runs the installed after-batch callback if work is pending since the
    // last drain, and retires the deferred one. Callers that wait on GPU-side
    // effects (buffer release, upload completion, readback) call this before
    // reporting completion. Conservative: work submitted later in the same
    // job still gets its end-of-turn drain.
    void flushNow();
    // True when a backend drain is still owed for work submitted since the
    // last one (deferred, or not yet scheduled).
    bool hasPendingDrain() const { return _needsDrain; }
    // The calling job is about to drain the backend itself (tick): retires
    // the pending drain without executing again. Call it immediately BEFORE
    // that drain, so work the drain itself submits from release callbacks,
    // and work the job's completion callbacks submit, re-arm the drain
    // through enqueue on their own. Calling it after the drain would drop
    // work submitted while it ran.
    void markBackendDrained();
#endif
    static std::atomic<int32_t> mLiveWorkerCount;

private:
    class CurrentThreadScope;
    static thread_local WebJobThread* _current;

    void startWorker();
    void requestShutdown();
    bool isWorkerThread() const;
    void runAfterBatchCallback();
    void enqueue(std::function<void()> task) override;
    void scheduleWakeLocked();
    void pumpTasks();
    static void* startHelper(void* arg);
    static void pumpCallback(void* arg);
    static void finishShutdown(void* arg);
#ifdef THERMION_WEB_MAIN_THREAD
    void scheduleFlush();
    void cancelPendingFlush();
    void drainPendingNow();
    void drainPendingUntilIdle();
    static void deferredFlush(void* self);
#endif

    std::atomic<bool> _stopping{false};
    // Dart frees its UTF8 buffer immediately after worker creation.
    std::string _canvasSelector;
    mutable std::mutex _glContextAttributesMutex;
    WebGLContextAttributesConfig _glContextAttributes;
    bool _creationFailed = false;
    // Worker that runs queued commands. Wakeups are posted to this thread.
    // In THERMION_WEB_MAIN_THREAD mode, this is the same thread as _caller.
    pthread_t _thread{};
    // Thread that created this object, normally the browser main thread running
    // Dart. Command completion callbacks run on this thread.
    pthread_t _caller{};
    bool _wakePending = false; // protected by _taskMutex
    bool _workerFinished = false;
    std::function<void()> _afterBatch;
#ifdef THERMION_WEB_MAIN_THREAD
    // Jobs nested inside another job share its drain; the outermost one
    // schedules it. Main thread only, so plain ints suffice.
    unsigned _jobDepth = 0;
    int _flushTimer = -1; // emscripten_set_timeout id, -1 when none pending
    // True iff work was submitted since the last drain. Set by every enqueue,
    // nested or not; cleared by a drain (drainPendingNow) or by the job that
    // performed it (markBackendDrained), so a nested upload queued after a
    // self-draining frame still gets its own end-of-turn drain.
    bool _needsDrain = false;
#endif
};

} // namespace thermion
