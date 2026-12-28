#include "rendering/JobThread.hpp"
#include "rendering/RenderManager.hpp"

#include <filament/Texture.h>
#include <emscripten.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>

namespace thermion {
void AnimationManager::update(uint64_t) {}
namespace plugin { void UpdatePlugins(filament::Engine*, uint64_t) {}
}
}

static void check(bool value, const char* message) {
    if (!value) {
        std::fprintf(stderr, "FAIL: %s\n", message);
        std::abort();
    }
}

static void checkCanvas(const char* expected, const char* message) {
    const char* actual = thermion::JobThread::currentCanvasSelector();
    check(actual && std::strcmp(actual, expected) == 0, message);
}

// Deferred drains fire on timers after main() returns, so everything they
// observe must outlive main: the whole fixture is static.
namespace {
struct Fixture {
    filament::Engine* engine = nullptr;
    filament::Renderer* renderer = nullptr;
    filament::Texture* texture = nullptr;
    thermion::RenderManager* manager = nullptr;
    thermion::JobThread* thread = nullptr;
    uint8_t pixels[4] = {17, 43, 91, 255};
    int flushes = 0;   // after-batch drains observed
    int released = 0;  // texture upload release callbacks observed
    // What the render completion handler does; see queueRenderJob().
    std::function<void()> onRenderComplete;
    // Uploads still to queue from inside an upload's release callback.
    int chainRemaining = 0;
    // Baselines captured when the reentrant chain is submitted.
    int chainFlushesBefore = 0;
    int chainReleasedBefore = 0;
    int chainPolls = 0;
};
Fixture f;

void queueUpload();

void afterBatch() {
    ++f.flushes;
    f.manager->flushCommands();
}

void releaseUpload(void*, size_t, void* user) {
    // Releases inside a job keep that job's binding; releases from a deferred
    // drain run outside any job, so no binding is expected there.
    const char* selector = thermion::JobThread::currentCanvasSelector();
    check(selector == nullptr || std::strcmp(selector, "#canvas-that-does-not-exist") == 0,
          "upload release never runs under another job's binding");
    ++*static_cast<int*>(user);
    // A release handler submitting the next upload, through the job queue
    // as Texture_setImageJobThread does.
    if (f.chainRemaining > 0) {
        --f.chainRemaining;
        f.thread->addDetachedTask([] { queueUpload(); });
    }
}

// Queues a real 1x1 upload so a backend drain has something to release.
void queueUpload() {
    filament::Texture::PixelBufferDescriptor descriptor(f.pixels, sizeof(f.pixels),
        filament::Texture::Format::RGBA, filament::Texture::Type::UBYTE, releaseUpload, &f.released);
    f.texture->setImage(*f.engine, 0, std::move(descriptor));
    f.engine->flush();
}

// What RenderManager_renderJobThread queues on the main-thread web build,
// in production order: markBackendDrained(), tick(), then Dart's completion.
// tick() flushes, executes and pumps the backend; flushCommands() makes the
// same three calls when there is no swapchain to render, so it stands in
// for tick() here. The frame's own drain does NOT go through the after-batch
// callback, so it is not counted in f.flushes; only deferred drains are.
void queueRenderJob() {
    f.thread->addDetachedTask([] {
        f.thread->markBackendDrained();  // production: directly before tick()
        f.manager->flushCommands();      // tick(): the frame's one drain
        if (f.onRenderComplete) f.onRenderComplete();  // PROXY(onComplete)
    });
}

void phaseAfterNestedUpload(void*);
void phaseAfterRenderChain(void*);
void phaseAfterTickChain(void*);
void phaseTeardown(void*);

int run() {
    using namespace filament;
    Engine::Config config;
    config.jobSystemThreadCount = 1;
    f.engine = Engine::create(Engine::Backend::NOOP, nullptr, nullptr, &config);
    check(f.engine != nullptr, "NOOP engine creation");
    f.renderer = f.engine->createRenderer();
    f.texture = Texture::Builder().width(1).height(1).levels(1)
        .sampler(Texture::Sampler::SAMPLER_2D)
        .format(Texture::InternalFormat::RGBA8)
        .usage(Texture::Usage::SAMPLEABLE | Texture::Usage::UPLOADABLE)
        .build(*f.engine);
    f.manager = new thermion::RenderManager(f.engine, f.renderer);
    f.manager->setPaused(true);
    check(thermion::JobThread::currentCanvasSelector() == nullptr, "no job is bound initially");

    // There is no DOM/canvas in Node. This also proves that construction
    // neither transfers a canvas nor starts Thermion's render pthread.
    auto owner = thermion::JobThread::create("#canvas-that-does-not-exist");
    check(owner != nullptr, "main-thread construction succeeds without a DOM");
    f.thread = owner.release(); // kept alive across the timer phases
    auto& thread = *f.thread;
    thermion::JobThreadBase& queue = thread;
    check(thermion::JobThread::currentCanvasSelector() == nullptr, "construction does not bind a job");
    check(!queue.isStopping(), "base dispatch reads the platform stop state");
    check(thermion::JobThread::mLiveWorkerCount.load() == 0, "no render worker starts");
    // The production hook: one backend drain per after-batch callback.
    thread.setAfterBatchCallback(afterBatch);
    f.manager->startFrameLoop(); // No browser frame loop in main-thread mode.

    const auto caller = std::this_thread::get_id();
    std::packaged_task<int()> task([&] {
        check(std::this_thread::get_id() == caller, "task executes on the calling thread");
        checkCanvas("#canvas-that-does-not-exist", "job uses its own canvas selector");
        return 42;
    });
    auto result = queue.addTask(task);
    check(result.wait_for(std::chrono::seconds(0)) == std::future_status::ready,
          "packaged result is ready before dispatch returns");
    check(result.get() == 42, "packaged result is preserved");
    check(thermion::JobThread::currentCanvasSelector() == nullptr, "job binding is cleared");
    check(f.flushes == 0, "dispatch defers the drain instead of running it inline");

    auto other = thermion::JobThread::create("#other-canvas");
    queue.addDetachedTask([&] {
        other->addDetachedTask([] {
            checkCanvas("#other-canvas", "nested job uses the other queue's selector");
        });
        checkCanvas("#canvas-that-does-not-exist", "nested job restores the caller's selector");
        thermion::JobThread::destroy(std::move(other));
        checkCanvas("#canvas-that-does-not-exist", "destruction restores the caller's selector");
    });
    check(thermion::JobThread::currentCanvasSelector() == nullptr, "outer job restores no binding");
    int sequence = 0;
    queue.addDetachedTask([&] {
        check(sequence++ == 0, "outer command executes first");
        queue.addDetachedTask([&] { check(sequence++ == 1, "nested command executes in order"); });
    });
    check(sequence == 2, "detached commands finish synchronously");
    check(f.flushes == 0, "nested commands never drain in the middle of a batch");

    // Ten sibling commands in one JS turn share one deferred drain.
    for (int i = 0; i < 10; ++i) queue.addDetachedTask([] {});
    check(f.flushes == 0, "sibling commands do not drain before the turn ends");

    // ---- Coalescing: the explicit drain runs once for the whole turn.
    queue.addDetachedTask([&] {
        queueUpload();
        thread.flushNow();
    });
    check(f.released == 1, "flushNow drains the real upload before dispatch returns");
    check(f.flushes == 1, "flushNow is the batch's one drain");
    check(thread.hasPendingDrain() == true, "flushNow conservatively keeps the end-of-turn drain armed");

    // ---- Regression (P1a): Dart's flush() is Engine_executeJobThread on the
    // main-thread web build. PROXY dispatches Dart's completion synchronously,
    // so the backend must be drained BEFORE that callback: callers free
    // borrowed memory as soon as the Future resolves.
    {
        int completedBeforeRelease = 0;
        queue.addDetachedTask([&] {
            f.engine->execute();          // Engine_execute: submits, does not drain
            queueUpload();
            thread.flushNow();            // production: drain, then...
            if (f.released != 2) ++completedBeforeRelease;  // ...PROXY(onComplete)
        });
        check(completedBeforeRelease == 0,
              "flush() completion never precedes the upload release it promises");
        check(f.released == 2, "Engine_executeJobThread path releases synchronously");
        check(f.flushes == 2, "the flush() drain is not repeated");
    }

    // If a handler submits work that bypasses enqueue (direct Filament call)
    // AFTER a drain, only an explicit flushNow can cover it; it stays
    // conservative so the end-of-turn drain still runs.
    queue.addDetachedTask([&] {
        queueUpload();
        thread.flushNow();
    });
    check(f.released == 3, "flushNow releases synchronously");
    check(f.flushes == 3, "flushNow drained once");
    check(thread.hasPendingDrain() == true, "flushNow leaves the end-of-turn drain armed");

    emscripten_set_timeout(phaseAfterNestedUpload, 0, nullptr);
    return 0;
}

void phaseAfterNestedUpload(void*) {
    // The conservative drain armed by flushNow has fired: it covered nothing
    // new, so it released nothing and ran exactly once.
    check(f.flushes == 4, "the conservative end-of-turn drain after flushNow ran exactly once");
    check(f.released == 3, "the end-of-turn drain had nothing left to release");
    check(thermion::JobThread::currentCanvasSelector() == nullptr, "deferred drains run outside any job");
    check(f.thread->hasPendingDrain() == false, "the end-of-turn drain consumed itself");
    // If the timer below did NOT coalesce with the one armed by flushNow, the
    // drain it fires would land inside the P1 measurement and shift the
    // counts; the next phase asserts that did not happen.
    const int turnFlushes = f.flushes;

    // ---- Regression (P1): one backend execution per frame. enqueue() marks
    // the job before it runs, and tick() drains the backend without going
    // through enqueue. The render job must retire that mark right after
    // tick(); until it did, the end-of-turn drain executed the backend a
    // second time for the same frame. The frame's own drain releases the
    // upload synchronously; f.flushes stays flat because tick() bypasses the
    // after-batch hook, and hasPendingDrain() being false with no timer armed
    // is what proves no second drain was scheduled.
    {
        f.onRenderComplete = nullptr;  // a plain frame: Dart's handler submits nothing
        queueUpload();                 // work queued before the frame
        const int releasedBefore = f.released;
        const int flushesBefore = f.flushes;
        queueRenderJob();
        check(f.released == releasedBefore + 1, "P1: the frame's drain released the pending upload");
        check(f.flushes == flushesBefore, "P1: the frame runs no deferred drain of its own");
        check(f.thread->hasPendingDrain() == false, "P1: nothing is scheduled after the frame's drain");
    }
    check(f.flushes == turnFlushes,
          "P1: no earlier deferred drain landed during the frame measurement");

    // ---- Regression (P2): a render completion that submits an upload, whose
    // release callback submits the next, and so on. The completion's upload
    // is submitted after the frame's drain, so it needs its own drain; it
    // must neither be dropped (the mark was cleared after the callback) nor
    // left pending with hasPendingDrain() == false. Like
    // Texture_setImageJobThread, the completion submits through the job queue,
    // which is what re-arms the drain. Each release callback submits its
    // successor the same way.
    {
        f.chainRemaining = 2;  // two more uploads queued from release callbacks
        f.onRenderComplete = [] { f.thread->addDetachedTask([] { queueUpload(); }); };
        const int releasedBefore = f.released;
        const int flushesBefore = f.flushes;
        queueRenderJob();
        check(f.released == releasedBefore, "P2: the completion's upload waits for its own drain");
        check(f.flushes == flushesBefore, "P2: the frame itself runs no deferred drain");
        check(f.thread->hasPendingDrain() == true, "P2: the completion's upload keeps the drain armed");
        f.chainFlushesBefore = flushesBefore;
        f.chainReleasedBefore = releasedBefore;
        f.chainPolls = 0;
    }

    emscripten_set_timeout(phaseAfterRenderChain, 0, nullptr);
}

void phaseAfterRenderChain(void*) {
    // Wait (boundedly) for the chain to settle rather than assuming it fits
    // in one timer turn: a release callback queues its successor from inside
    // the drain, and how many links share a drain depends on whether the
    // engine delivers the new release in the same pump.
    constexpr int maxPolls = 50;
    if (f.chainRemaining > 0 || f.thread->hasPendingDrain()) {
        if (++f.chainPolls < maxPolls) {
            emscripten_set_timeout(phaseAfterRenderChain, 0, nullptr);
            return;
        }
        check(false, "P2: the reentrant upload chain never settled");
    }

    const int flushesBefore = f.chainFlushesBefore;
    const int releasedBefore = f.chainReleasedBefore;
    check(f.released == releasedBefore + 3, "P2: every upload in the reentrant chain is released");
    // At least one deferred drain had to run for the completion's upload, and
    // at most one per chain link: a successor queued from inside a drain may
    // share the next drain instead of adding one.
    check(f.flushes >= flushesBefore + 1 && f.flushes <= flushesBefore + 3,
          "P2: the chain is drained by its own deferred drains, never more than one per link");
    check(f.thread->hasPendingDrain() == false, "P2: nothing is left pending after the chain");
    f.onRenderComplete = nullptr;

    // ---- Regression (P2, tick-chain): tick() itself pumps release callbacks.
    // An upload queued before the frame whose release callback submits the
    // next upload must not lose that second upload's drain: markBackendDrained()
    // must retire the frame's mark BEFORE tick(), not after it.
    {
        f.chainRemaining = 3;   // more uploads queued from each release
        const int releasedBefore = f.released;
        const int flushesBefore = f.flushes;
        queueUpload();          // work queued before the frame
        queueRenderJob();       // a plain frame; tick's pump runs the release
        check(f.released > releasedBefore,
              "P2 tick-chain: the frame's drain released the queued upload");
        check(f.flushes == flushesBefore, "P2 tick-chain: the frame runs no deferred drain of its own");
        check(f.thread->hasPendingDrain() == true,
              "P2 tick-chain: the upload submitted from tick's release callback keeps the drain armed");
        f.chainFlushesBefore = flushesBefore;
        f.chainReleasedBefore = releasedBefore;
        f.chainPolls = 0;
    }

    emscripten_set_timeout(phaseAfterTickChain, 0, nullptr);
}

void phaseAfterTickChain(void*) {
    constexpr int maxPolls = 50;
    if (f.chainRemaining > 0 || f.thread->hasPendingDrain()) {
        if (++f.chainPolls < maxPolls) {
            emscripten_set_timeout(phaseAfterTickChain, 0, nullptr);
            return;
        }
        check(false, "P2 tick-chain: the chained upload never settled");
    }
    check(f.released == f.chainReleasedBefore + 4,
          "P2 tick-chain: every upload chained off tick's release callbacks is released");
    check(f.thread->hasPendingDrain() == false,
          "P2 tick-chain: nothing is left pending after the chain");

    // ---- Regression (P2, detach chain): clearing the hook drains once and
    // then removes it. A release callback that submits further uploads during
    // that drain needs them settled too, or they are left unreleased once the
    // hook is gone.
    thermion::JobThread& thread = *f.thread;
    thermion::JobThreadBase& queue = thread;
    f.chainRemaining = 3;   // four uploads total, each released from the last
    const int releasedBeforeDetach = f.released;
    queue.addDetachedTask([&] {
        queueUpload();
        thread.setAfterBatchCallback({});   // exactly what detachFromJobThread does
    });
    check(f.released == releasedBeforeDetach + 4,
          "clearing the hook settles the whole callback-generated chain");

    emscripten_set_timeout(phaseTeardown, 0, nullptr);
}

void phaseTeardown(void*) {
    // The hook is now cleared and nothing is pending: one more timer turn must
    // not drain anything, and neither must shutdown.
    const int flushesAtShutdown = f.flushes;
    thermion::JobThread::destroy(std::unique_ptr<thermion::JobThread>(f.thread));
    check(thermion::JobThread::currentCanvasSelector() == nullptr, "destruction clears its binding");
    check(f.flushes == flushesAtShutdown, "shutdown performs no drain when nothing is pending");
    delete f.manager;
    f.engine->destroy(f.texture);
    f.engine->destroy(f.renderer);
    filament::Engine::destroy(&f.engine);
    std::puts("PASS: main-thread dispatch, nested commands, coalesced drain, upload release and teardown");
    std::exit(0);
}
}

int main() {
    return run();
}
