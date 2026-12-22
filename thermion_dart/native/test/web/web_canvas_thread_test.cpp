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

// The deferred drain fires on a timer after main() returns, so everything it
// observes must outlive main: keep the whole fixture alive as statics.
namespace {
struct Fixture {
    filament::Engine* engine = nullptr;
    filament::Renderer* renderer = nullptr;
    filament::Texture* texture = nullptr;
    thermion::RenderManager* manager = nullptr;
    thermion::JobThread* thread = nullptr;
    int flushes = 0;   // after-batch drains observed
    int released = 0;  // texture upload release callbacks observed
};
Fixture f;

void finish(void*);

void releaseUpload(void*, size_t, void* user) {
    checkCanvas("#canvas-that-does-not-exist", "upload release keeps the job binding");
    ++*static_cast<int*>(user);
}
}

int main() {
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
    {
        // There is no DOM/canvas in Node. This also proves that construction
        // neither transfers a canvas nor starts Thermion's render pthread.
        auto owner = thermion::JobThread::create("#canvas-that-does-not-exist");
        check(owner != nullptr, "main-thread construction succeeds without a DOM");
        f.thread = owner.get();
        auto& thread = *owner;
        check(thermion::JobThread::currentCanvasSelector() == nullptr, "construction does not bind a job");
        thermion::JobThreadBase& queue = thread;
        check(!queue.isStopping(), "base dispatch reads the platform stop state");
        check(thermion::JobThread::mLiveWorkerCount.load() == 0, "no render worker starts");
        // The production hook: one backend drain per after-batch callback.
        thread.setAfterBatchCallback([] {
            ++f.flushes;
            f.manager->flushCommands();
        });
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
                checkCanvas("#other-canvas",
                      "nested job uses the other queue's selector");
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

        // A job that drains the backend itself (a rendered frame) retires the
        // deferred drain so the frame executes exactly once.
        queue.addDetachedTask([&] { thread.markBackendDrained(); });
        check(f.flushes == 0, "a self-draining job schedules nothing");

        // The explicit path: flushNow() drains synchronously and retires the
        // deferred drain. Upload completion is what its callers wait on.
        static uint8_t pixels[4] = {17, 43, 91, 255};
        queue.addDetachedTask([&] {
            Texture::PixelBufferDescriptor descriptor(pixels, sizeof(pixels),
                Texture::Format::RGBA, Texture::Type::UBYTE, releaseUpload, &f.released);
            f.texture->setImage(*f.engine, 0, std::move(descriptor));
            thread.flushNow();
        });
        check(f.released == 1, "flushNow drains the real upload before dispatch returns");
        check(f.flushes == 1, "flushNow is the batch's one drain");

        // Another command defers again; that drain arrives on the next event
        // loop iteration, with no job bound and nothing left to release.
        queue.addDetachedTask([] {});
        check(f.flushes == 1, "a command after flushNow defers again");
        emscripten_set_timeout(finish, 0, nullptr);
        // Keep the thread alive until the deferred drain has been observed.
        owner.release();
    }
    return 0;
}

namespace {
void finish(void*) {
    check(f.flushes == 2, "the deferred drain ran exactly once for the turn");
    check(f.released == 1, "the deferred drain had no upload left to release");
    check(thermion::JobThread::currentCanvasSelector() == nullptr,
          "the deferred drain runs outside any job");
    check(thermion::JobThread::mLiveWorkerCount.load() == 0, "no render pthread to join");

    thermion::JobThread::destroy(std::unique_ptr<thermion::JobThread>(f.thread));
    check(thermion::JobThread::currentCanvasSelector() == nullptr, "destruction clears its binding");
    check(f.flushes == 3, "shutdown performs a final drain");
    delete f.manager;
    f.engine->destroy(f.texture);
    f.engine->destroy(f.renderer);
    filament::Engine::destroy(&f.engine);
    std::puts("PASS: main-thread dispatch, nested commands, coalesced drain, upload release and teardown");
    std::exit(0);
}
}
