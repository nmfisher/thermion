#include "Plugin.hpp"
#include "rendering/RenderManager.hpp"

#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <thread>

using namespace std::chrono_literals;

// Plugin updates run under the same render-manager mutex as Filament's upload
// release callbacks. Hold an update until the caller has issued a control,
// reproducing the worker -> main -> render mutex circular wait without a GPU.
class PendingCallback final : public thermion::plugin::Plugin {
public:
    const char* getName() const override { return "render-control-test"; }
    uint64_t lastDelta = 0;
    void update(uint64_t deltaTimeInNanos) override {
        lastDelta = deltaTimeInNanos;
        std::unique_lock lock(mutex);
        ++updates;
        entered = true;
        cv.notify_all();
        cv.wait(lock, [&] { return released; });
    }

    std::mutex mutex;
    std::condition_variable cv;
    bool entered = false;
    bool released = false;
    bool timedOut = false;
    int updates = 0;
};

int main() {
    PendingCallback callback;
    thermion::plugin::RegisterPlugin(callback.getName(), &callback);
    // With no attachments, native tick() needs neither an Engine nor Renderer.
    // Its plugin update and control methods use the same code as web.
    thermion::RenderManager manager(nullptr, nullptr);
    std::thread worker([&] { manager.tick(0); });
    {
        std::unique_lock lock(callback.mutex);
        if (!callback.cv.wait_for(lock, 3s, [&] { return callback.entered; })) {
            std::fputs("FAIL: worker did not enter plugin update\n", stderr);
            std::abort();
        }
    }
    // Release a broken implementation after a timeout so the test reports a
    // failure instead of hanging. A correct control returns before release.
    std::thread watchdog([&] {
        std::unique_lock lock(callback.mutex);
        if (!callback.cv.wait_for(lock, 3s, [&] { return callback.released; })) {
            callback.timedOut = true;
            callback.released = true;
            callback.cv.notify_all();
        }
    });
    manager.setPaused(true);
    {
        std::lock_guard lock(callback.mutex);
        callback.released = true;
        callback.cv.notify_all();
    }
    worker.join();
    watchdog.join();
    if (callback.timedOut) {
        std::fputs("FAIL: pause waited for the in-flight callback\n", stderr);
        return 1;
    }
    auto check = [](bool condition, const char* message) {
        if (!condition) {
            std::fprintf(stderr, "FAIL: %s\n", message);
            std::abort();
        }
    };
    auto nowNanos = []() -> uint64_t {
        return std::chrono::duration_cast<std::chrono::nanoseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
    };

    manager.tick(1);
    check(callback.updates == 1, "paused tick updated plugins");
    manager.render(5'000'000'000);
    check(callback.updates == 1, "manual render advanced a paused simulation");

    manager.setPaused(false);
    // A Dart hook held up this frame until the app resumed. If we use its
    // old timestamp, the next update will include the whole pause.
    manager.render(0);
    check(callback.updates == 1, "outstanding frame updated plugins after resume");
    const auto resumed = nowNanos();
    manager.tick(resumed);
    check(callback.updates == 2 && callback.lastDelta == 0, "resume included paused time");
    manager.setPaused(false);
    manager.tick(resumed + 250'000'000);
    check(callback.updates == 3 && callback.lastDelta == 250'000'000,
          "repeated resume lost active time");

    // The native scheduler stops sending frames while the app is hidden.
    manager.setPaused(true);
    manager.setPaused(false);
    const auto nextFrame = nowNanos() + 10'000'000'000;
    manager.render(nextFrame);
    check(callback.updates == 4 && callback.lastDelta == 0, "native resume included paused time");
    manager.render(nextFrame + 100'000'000);
    check(callback.updates == 5 && callback.lastDelta == 100'000'000,
          "native playback did not advance after resume");
    std::puts("PASS: nonblocking pause and simulation timing");
}
