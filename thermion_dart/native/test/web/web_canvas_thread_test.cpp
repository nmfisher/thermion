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
namespace plugin { void UpdatePlugins(uint64_t) {}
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
};
Fixture f;

void afterBatch() {
    ++f.flushes;
    f.manager->flushCommands();
}

void releaseUpload(void*, size_t, void* user) {
    checkCanvas("#canvas-that-does-not-exist", "upload release keeps the job binding");
    ++*static_cast<int*>(user);
}

// Queues a real 1x1 upload so a backend drain has something to release.
void queueUpload() {
    filament::Texture::PixelBufferDescriptor descriptor(f.pixels, sizeof(f.pixels),
        filament::Texture::Format::RGBA, filament::Texture::Type::UBYTE, releaseUpload, &f.released);
    f.texture->setImage(*f.engine, 0, std::move(descriptor));
    f.engine->flush();
}

void phaseAfterNestedUpload(void*);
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

    // ---- Regression (P1b): a self-draining job (tick) followed by a nested
    // upload must still be drained. In production the upload is a Dart call
    // from the render completion handler, i.e. it goes through enqueue (as
    // Texture_setImageJobThread does) and runs BEFORE markBackendDrained().
    // The frame's deferred drain is retired, but the new work re-arms one.
    queue.addDetachedTask([&] {
        f.manager->flushCommands();      // what tick() does: drains the backend
        // completion handler submits new work, through the job queue:
        queue.addDetachedTask([&] { queueUpload(); });
        thread.markBackendDrained();     // production: the job's last statement
    });
    check(f.flushes == 3, "P1b: the frame's drain ran once (tick) and was not repeated");
    check(f.released == 3, "P1b: the nested upload was released by the frame's drain");
    check(thread.hasPendingDrain() == false, "P1b: nothing is left to drain after markBackendDrained");

    // If a handler submits work that bypasses enqueue (direct Filament call)
    // AFTER the job's drain, only an explicit flushNow can cover it; it stays
    // conservative so the end-of-turn drain still runs.
    queue.addDetachedTask([&] {
        queueUpload();
        thread.flushNow();
    });
    check(f.released == 4, "flushNow releases synchronously");
    check(f.flushes == 4, "flushNow drained once");
    check(thread.hasPendingDrain() == true, "flushNow leaves the end-of-turn drain armed");

    emscripten_set_timeout(phaseAfterNestedUpload, 0, nullptr);
    return 0;
}

void phaseAfterNestedUpload(void*) {
    // The conservative drain armed by flushNow is either already fired (the
    // browser runs same-delay timers FIFO) or still pending; settle it so
    // the counts below do not depend on timer interleaving.
    if (f.thread->hasPendingDrain()) f.thread->markBackendDrained();
    check(f.flushes == 5, "the conservative end-of-turn drain after flushNow ran exactly once");
    check(f.released == 4, "the end-of-turn drain had nothing left to release");
    check(thermion::JobThread::currentCanvasSelector() == nullptr, "deferred drains run outside any job");
    check(f.thread->hasPendingDrain() == false, "the end-of-turn drain consumed itself");

    // ---- Regression (P2): detach/destroy clear the hook from inside a job.
    // Clearing it must drain pending work first, or an upload queued earlier
    // in the same turn never gets its release callback.
    thermion::JobThread& thread = *f.thread;
    thermion::JobThreadBase& queue = thread;
    queue.addDetachedTask([&] {
        queueUpload();
        thread.setAfterBatchCallback({});   // exactly what detachFromJobThread does
    });
    check(f.released == 5, "P2: clearing the hook drains pending work first");
    check(f.flushes == 6, "P2: that drain ran through the still-installed hook");

    emscripten_set_timeout(phaseTeardown, 0, nullptr);
}

void phaseTeardown(void*) {
    // The hook is now cleared and nothing is pending: one more timer turn must
    // not drain anything, and neither must shutdown.
    check(f.flushes == 6, "no stray deferred drain after the hook was cleared");
    check(thermion::JobThread::mLiveWorkerCount.load() == 0, "no render pthread to join");
    thermion::JobThread::destroy(std::unique_ptr<thermion::JobThread>(f.thread));
    check(thermion::JobThread::currentCanvasSelector() == nullptr, "destruction clears its binding");
    check(f.flushes == 6, "shutdown performs no drain when nothing is pending");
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
