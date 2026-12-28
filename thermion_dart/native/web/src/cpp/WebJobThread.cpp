#include "rendering/WebJobThread.hpp"
#include "Log.hpp"
#include <cassert>
#include <cstdlib>
#include <emscripten/emscripten.h>
#include <emscripten/proxying.h>
#include <emscripten/eventloop.h>
#include <mimalloc.h>

namespace thermion {

std::atomic<int32_t> WebJobThread::mLiveWorkerCount{0};
thread_local WebJobThread* WebJobThread::_current = nullptr;

class WebJobThread::CurrentThreadScope {
public:
    explicit CurrentThreadScope(WebJobThread& thread)
        : _previous(std::exchange(_current, &thread)) {}
    ~CurrentThreadScope() { _current = _previous; }

private:
    WebJobThread* _previous;
};

const char* WebJobThread::currentCanvasSelector() {
    return _current ? _current->_canvasSelector.c_str() : nullptr;
}

void WebJobThread::setGLContextAttributes(const WebGLContextAttributesConfig& attributes) {
    std::lock_guard<std::mutex> lock(_glContextAttributesMutex);
    _glContextAttributes = attributes;
}

WebGLContextAttributesConfig WebJobThread::glContextAttributes() const {
    std::lock_guard<std::mutex> lock(_glContextAttributesMutex);
    return _glContextAttributes;
}

WebGLContextAttributesConfig WebJobThread::currentGLContextAttributes() {
    return _current ? _current->glContextAttributes() : WebGLContextAttributesConfig{};
}

// The queues live until the WASM module is unloaded. A completion posted to the
// browser must survive destruction of its originating JobThread. Wakeups
// share the same lifetime so executing proxy closures never own a dying queue.
static emscripten::ProxyingQueue& callbacks() {
    static auto* queue = new emscripten::ProxyingQueue();
    return *queue;
}
static emscripten::ProxyingQueue& wakeups() {
    static auto* queue = new emscripten::ProxyingQueue();
    return *queue;
}


std::unique_ptr<WebJobThread> WebJobThread::create(const char* canvasSelector) {
    auto thread = std::make_unique<WebJobThread>(canvasSelector);
    if (thread->_creationFailed) return nullptr;
    return thread;
}

void WebJobThread::destroy(std::unique_ptr<WebJobThread> thread) {
#ifdef THERMION_WEB_MAIN_THREAD
    thread.reset();
#else
    // Release the caller's owner before the worker can finish and delete itself.
    if (thread) thread.release()->requestShutdown();
#endif
}

WebJobThread::WebJobThread(const char* canvasSelector)
    : _canvasSelector(canvasSelector ? canvasSelector : "#thermion_canvas") {
    _caller = pthread_self();
#ifdef THERMION_WEB_MAIN_THREAD
    _thread = _caller;
#else
    startWorker();
#endif
}

WebJobThread::~WebJobThread() {
#ifdef THERMION_WEB_MAIN_THREAD
    requestShutdown();
#else
    assert(_creationFailed || _workerFinished);
#endif
}

bool WebJobThread::isWorkerThread() const {
    return pthread_equal(pthread_self(), _thread);
}

void WebJobThread::requestShutdown() {
#ifdef THERMION_WEB_MAIN_THREAD
    // Last drain: buffer-release and upload callbacks must fire while the
    // engine and manager the callback captures are still alive. Settle
    // everything they submit too, since clearing the hook afterwards leaves
    // no drain behind.
    drainPendingUntilIdle();
    _afterBatch = {};
#endif
    // Unlocking is the final access to this object: the worker may delete it
    // as soon as it acquires the mutex and finishes draining.
    std::lock_guard<std::mutex> lock(_taskMutex);
    _stopping.store(true, std::memory_order_release);
#ifndef THERMION_WEB_MAIN_THREAD
    if (!_creationFailed) scheduleWakeLocked();
#endif
}

void WebJobThread::enqueue(std::function<void()> work) {
#ifdef THERMION_WEB_MAIN_THREAD
    CurrentThreadScope current(*this);
    ++_jobDepth;
    // Marked before the job runs: the job may flush Filament's command
    // buffer directly (setImage, transform writes), which does not pass
    // through enqueue, so the only safe time to clear this is when a drain
    // has actually covered the job's submissions.
    _needsDrain = true;
    work();
    --_jobDepth;
    // A nested command is part of its parent's batch; the outermost job
    // schedules the single drain for everything submitted in this turn.
    // A job that drained the backend itself (markBackendDrained, right
    // after tick) has cleared the mark; it schedules nothing unless its
    // callbacks submitted new work.
    if (_jobDepth == 0 && _needsDrain) scheduleFlush();
#else
    std::unique_lock<std::mutex> lock(_taskMutex);
    // Accepted tasks can enqueue their own completion work while draining.
    if (isStopping() && !isWorkerThread()) {
        lock.unlock();
        Log("Cannot submit work after JobThread shutdown");
        std::abort();
    }
    _tasks.push_back(std::move(work));
    scheduleWakeLocked();
#endif
}

#if defined(__EMSCRIPTEN__) && !defined(THERMION_WEB_MAIN_THREAD)
void WebJobThread::startWorker() {
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    emscripten_pthread_attr_settransferredcanvases(&attr, _canvasSelector.c_str());
    // Include workers that have been requested but not entered startHelper yet.
    mLiveWorkerCount.fetch_add(1, std::memory_order_relaxed);
    const int result = pthread_create(&_thread, &attr, startHelper, this);
    pthread_attr_destroy(&attr);
    if (result != 0) {
        _creationFailed = true;
        mLiveWorkerCount.fetch_sub(1, std::memory_order_relaxed);
        Log("WebJobThread pthread_create failed: %d", result);
    }
}

void* WebJobThread::startHelper(void*) {
    // Keep the pthread event loop alive for command wakeups. Drawing has its
    // own browser callbacks, owned by RenderManager.
    emscripten_exit_with_live_runtime();
}

void WebJobThread::scheduleWakeLocked() {
    if (_wakePending) return;
    _wakePending = true;
    // Coalesce notifications. Shutdown deletes this object only after the
    // pump and its continuations have finished on this worker.
    if (!wakeups().proxyAsync(_thread, [this] { pumpTasks(); })) {
        _wakePending = false;
        Log("Failed to wake render worker");
        std::abort();
    }
}

void WebJobThread::pumpCallback(void* arg) {
    auto* self = static_cast<WebJobThread*>(arg);
    self->pumpTasks();
}

void WebJobThread::pumpTasks() {
    CurrentThreadScope current(*this);
    // Yield between jobs once the batch has used its share of the worker loop.
    // A running job cannot be interrupted.
    constexpr double batchBudgetMs = 2.0;
    std::unique_lock<std::mutex> lock(_taskMutex);
    const double deadlineMs = emscripten_get_now() + batchBudgetMs;
    while (!_tasks.empty()) {
        auto task = std::move(_tasks.front());
        _tasks.pop_front();
        lock.unlock();
        task();
        task = {};
        lock.lock();
        if (!_tasks.empty() && emscripten_get_now() >= deadlineMs) break;
    }
    // Run the installed backend flush even when no drawing callback arrives.
    lock.unlock();
    runAfterBatchCallback();
    lock.lock();
    if (!_tasks.empty()) {
        // A timer continuation yields the worker event loop; re-proxying onto
        // the currently executing queue could otherwise drain without yielding.
        emscripten_set_timeout(pumpCallback, 0, this);
    } else if (isStopping()) {
        // Exit outside the proxy callback so its closure is freed first.
        emscripten_set_timeout(finishShutdown, 0, this);
    } else {
        _wakePending = false;
    }
}

void WebJobThread::finishShutdown(void* arg) {
    auto* self = static_cast<WebJobThread*>(arg);
    self->_workerFinished = true;
    delete self; // ownership transferred by destroy(), after registry release
    mi_thread_done();
    mLiveWorkerCount.fetch_sub(1, std::memory_order_relaxed);
    pthread_exit(nullptr);
}

#endif

void WebJobThread::runAfterBatchCallback() {
    // A callback may clear the installed hook through a nested command.
    auto callback = _afterBatch;
    if (callback) callback();
}

#ifdef THERMION_WEB_MAIN_THREAD
void WebJobThread::scheduleFlush() {
    if (_flushTimer != -1) return;
    // Zero-delay: every command submitted in this JS turn shares one drain,
    // and a turn that submits nothing pays no flush. The browser always runs
    // a timeout once set, so a release callback waiting on this drain always
    // arrives; only a synchronous drain retires it early.
    _flushTimer = emscripten_set_timeout(deferredFlush, 0, this);
}

void WebJobThread::deferredFlush(void* self) {
    auto* thread = static_cast<WebJobThread*>(self);
    thread->_flushTimer = -1;
    thread->drainPendingNow();
}

void WebJobThread::drainPendingNow() {
    // Cleared before the callback: the drain covers everything submitted up
    // to this point, and a job submitted from inside the callback (nested
    // flush, or an enqueue from a completion handler) must re-arm it.
    if (!_needsDrain) return;
    _needsDrain = false;
    runAfterBatchCallback();
    // The callback may have submitted nested work (depth > 0, so its own
    // enqueue will not reach the schedule branch). Arm the next drain here.
    if (_needsDrain && _jobDepth == 0) scheduleFlush();
}

void WebJobThread::drainPendingUntilIdle() {
    // Used before the hook is cleared (detach, destroy, shutdown): the
    // after-batch callback's drain may submit more work through its release
    // callbacks, and nothing is left to run it once the hook is gone. Keep
    // draining until nothing is pending. Bounded so a callback that submits
    // forever cannot hang detach or destroy.
    constexpr int maxDrains = 64;
    for (int i = 0; i < maxDrains && _needsDrain; ++i) {
        drainPendingNow();
    }
    // The hook is about to go away; any timer armed above must not outlive it.
    cancelPendingFlush();
}

void WebJobThread::flushNow() {
    // Conservative: drains what has been submitted so far but does NOT
    // claim the enclosing job is finished. Filament work submitted after
    // this call inside the same job (setImage from a completion handler)
    // bypasses enqueue and would otherwise be lost, so the outermost
    // enqueue still schedules an end-of-turn drain. It is empty when
    // nothing further was submitted.
    cancelPendingFlush();
    const bool pending = _needsDrain;
    _needsDrain = true;
    drainPendingNow();
    _needsDrain = pending || _needsDrain;
    // Outside any job there is no enqueue epilogue to arm the follow-up.
    if (_needsDrain && _jobDepth == 0) scheduleFlush();
}

void WebJobThread::markBackendDrained() {
    // The calling job is about to drain the backend itself (tick), which
    // bypasses enqueue: the mark set for this job's work is stale, and
    // draining again would execute the backend a second time for the same
    // frame. Retire the mark and its deferred drain instead. Call this right
    // BEFORE that drain: anything submitted while the drain runs (an upload
    // from a release callback it pumps) or afterwards (from a completion
    // handler) re-arms the mark through enqueue and is drained at the end of
    // the turn as usual.
    cancelPendingFlush();
    _needsDrain = false;
}

void WebJobThread::cancelPendingFlush() {
    if (_flushTimer != -1) {
        emscripten_clear_timeout(_flushTimer);
        _flushTimer = -1;
    }
}
#endif

void WebJobThread::dispatchCallback(std::function<void()> callback) const {
    dispatchCallbackTo(_caller, std::move(callback));
}

void WebJobThread::dispatchCallbackTo(pthread_t caller, std::function<void()> callback) {
#ifdef THERMION_WEB_MAIN_THREAD
    (void)caller;
    callback();
#else
    if (!callbacks().proxyAsync(caller, std::move(callback))) {
        Log("Failed to post render completion");
        std::abort();
    }
#endif
}

void WebJobThread::executeCallbacks() { callbacks().execute(); }


} // namespace thermion
