#include "PluginAPI.hpp"
#include "c_api/transform_pipeline/TMovementIntentExecutor.h"
#include "c_api/transform_pipeline/TTransformPipeline.h"
#include "transform_pipeline/MovementIntentExecutor.hpp"

#include <cstdio>
#include <cstdlib>

namespace input = thermion::plugin::input;

struct Recorder final : input::MovementIntentExecutor {
    void process(const input::MovementIntent&, uint64_t nanos) override {
        last = nanos;
        total += nanos;
        ++calls;
    }

    uint64_t last = 0;
    uint64_t total = 0;
    int calls = 0;
};

static void check(bool ok, const char* message) {
    if (!ok) {
        std::fprintf(stderr, "%s\n", message);
        std::exit(1);
    }
}

int main() {
    Recorder recorder;
    // The input pipeline checks for a non-null engine but never dereferences it.
    int engineToken = 0;
    TransformPipeline_setEngine(&engineToken);
    Pipeline_registerMovementIntentExecutor(reinterpret_cast<TMovementIntentExecutor*>(&recorder));

    TransformPipeline_update(0.125f);
    check(recorder.last == 125'000'000, "First manual step must use the supplied seconds");
    TransformPipeline_update(0.0f);
    check(recorder.last == 0, "A zero step must not advance movement");
    recorder.total = 0;
    for (int i = 0; i < 60; ++i) TransformPipeline_update(1.0f / 60);
    check(recorder.calls == 62 && recorder.total >= 999'999'900 && recorder.total <= 1'000'000'100,
          "Sixty fractional steps must advance movement by one second");

    thermion::plugin::UpdatePlugins(2'000'000'000);
    check(recorder.last == 16'666'666, "First automatic frame must use the initial step");
    thermion::plugin::UpdatePlugins(2'010'000'000);
    check(recorder.last == 10'000'000, "Automatic frames must use timestamp differences");
    TransformPipeline_update(0.25f);
    check(recorder.last == 250'000'000, "Manual step must use the supplied seconds");
    thermion::plugin::UpdatePlugins(9'000'000'000);
    check(recorder.last == 6'990'000'000, "Automatic frames must be independent of manual steps");
    thermion::plugin::UpdatePlugins(8'000'000'000);
    check(recorder.last == 0, "A timestamp going backwards must not underflow");
    TransformPipeline_cleanup();

    TransformPipeline_setEngine(&engineToken);
    Pipeline_registerMovementIntentExecutor(reinterpret_cast<TMovementIntentExecutor*>(&recorder));
    recorder.last = 0;
    const int callsBeforeUpdate = recorder.calls;
    thermion::plugin::UpdatePlugins(1'000'000);
    check(recorder.calls == callsBeforeUpdate + 1, "A new engine must receive an automatic update");
    check(recorder.last == 16'666'666, "A new engine must not inherit an old frame timestamp");

    int otherToken = 0;
    auto* first = reinterpret_cast<filament::Engine*>(&engineToken);
    auto* other = reinterpret_cast<filament::Engine*>(&otherToken);
    TransformPipeline_setEngine(&otherToken);
    Recorder next;
    Pipeline_registerMovementIntentExecutor(reinterpret_cast<TMovementIntentExecutor*>(&next));
    thermion::plugin::UpdatePlugins(first, 2'000'000);
    check(next.calls == 0, "The previous engine must not drive the input pipeline");
    thermion::plugin::CleanupPlugins(first);
    thermion::plugin::UpdatePlugins(other, 3'000'000);
    check(next.calls == 1 && next.last == 16'666'666, "The new owner must start with a fresh clock");
    check(recorder.calls == callsBeforeUpdate + 1, "The old executor must be detached");
    thermion::plugin::CleanupPlugins(other);
    TransformPipeline_update(0.125f);
    check(next.calls == 1, "Engine cleanup must detach input executors");
}
