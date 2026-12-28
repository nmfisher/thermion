#include "Plugin.hpp"
#include "PluginAPI.hpp"

#include <cstdio>
#include <cstdlib>
#include <functional>

using namespace thermion::plugin;

struct CountingPlugin final : thermion::plugin::Plugin {
    void update(uint64_t delta) override {
        ++updates;
        lastDelta = delta;
        if (onUpdate) onUpdate();
    }
    void cleanup() override {
        ++cleanups;
        if (onCleanup) onCleanup();
    }
    std::function<void()> onUpdate, onCleanup;
    uint64_t lastDelta = 0;
    int cleanups = 0;
    const char* getName() const override { return "counting"; }
    int updates = 0;
};

static void check(bool ok, const char* message) {
    if (!ok) {
        std::fprintf(stderr, "%s\n", message);
        std::exit(1);
    }
}

static void checkEngineOwnership(filament::Engine* a, filament::Engine* b) {
    CountingPlugin first, second;
    check(!RegisterPlugin(a, "test", nullptr), "A null plugin must be rejected");
    check(!RegisterPlugin(nullptr, "test", &first), "Explicit registration needs an engine");
    check(RegisterPlugin(a, "test", &first), "Engine A should accept a plugin");
    check(RegisterPlugin(b, "test", &second), "Engine B should allow the same name");
    check(!RegisterPlugin(b, "other", &first), "An instance cannot belong to two engines");
    UpdatePlugins(a, 200);
    check(first.lastDelta == 16'666'666 && second.updates == 0, "Only A should tick");
    UpdatePlugins(b, 100);
    UpdatePlugins(250);
    check(first.updates == 1 && second.updates == 1, "An ambiguous manual update must do nothing");
    UpdatePlugins(a, 300);
    check(first.lastDelta == 100, "B must not affect the clock for A");
    CleanupPlugins(a);
    CleanupPlugins(a);
    check(first.cleanups == 1 && second.cleanups == 0, "Cleanup must affect only A, once");
    UpdatePlugins(120);
    check(second.lastDelta == 20, "The surviving engine should keep its clock");
    CleanupPlugins(b);
}

static void checkReplacement(filament::Engine* engine) {
    CountingPlugin first, retired, replacement;
    first.onUpdate = [&] {
        if (first.updates == 1) {
            check(RegisterPlugin(engine, "later", &replacement), "Replacement should succeed");
        }
    };
    RegisterPlugin(engine, "first", &first);
    RegisterPlugin(engine, "later", &retired);
    UpdatePlugins(engine, 100);
    check(!retired.updates && !replacement.updates, "Skip retired and newly added plugins this frame");
    UpdatePlugins(engine, 140);
    check(first.lastDelta == 40 && replacement.lastDelta == 16'666'666, "Only the new clock should reset");
    CleanupPlugins(engine);
    check(!retired.cleanups && replacement.cleanups == 1, "Only the replacement remains registered");
}

static void checkTeardown(filament::Engine* engine) {
    CountingPlugin old, late;
    old.onCleanup = [&] {
        check(!RegisterPlugin(engine, "late", &late), "Registration during teardown must fail");
        check(!RegisterPlugin("late", &late), "Cleanup must not leave a pending static registration");
    };
    RegisterPlugin(engine, "old", &old);
    CleanupPlugins(engine);
    UpdatePlugins(engine, 100);
    check(late.updates == 0, "Reusing an engine address must not revive old registrations");
    check(RegisterPlugin(engine, "old", &late), "A new engine can reuse the address");
    UpdatePlugins(engine, 120);
    check(late.lastDelta == 16'666'666, "The new engine must start with a fresh clock");
    CleanupPlugins(engine);
}

static void checkLegacyReplacement(filament::Engine* a, filament::Engine* b) {
    CountingPlugin original, replacement;
    RegisterPlugin("legacy", &original);
    UpdatePlugins(a, 100);
    check(RegisterPlugin("legacy", &replacement), "Legacy replacement should succeed after binding");
    UpdatePlugins(b, 110);
    check(!replacement.updates, "The replacement must stay with the original engine");
    UpdatePlugins(a, 130);
    check(original.updates == 1 && replacement.updates == 1, "The old registration must be retired");
    CleanupPlugins(a);
}

int main() {
    int tokens[2];
    auto* a = reinterpret_cast<filament::Engine*>(&tokens[0]);
    auto* b = reinterpret_cast<filament::Engine*>(&tokens[1]);
    checkEngineOwnership(a, b);
    checkReplacement(a);
    checkTeardown(a);
    checkLegacyReplacement(a, b);

    CountingPlugin first;
    thermion::plugin::RegisterPlugin("counting", &first);
    thermion::plugin::CleanupPlugins();

    // CleanupPlugins() removes every plugin, so registering the same name
    // again must be a fresh registration rather than a replacement of a
    // plugin that no longer exists.
    CountingPlugin second;
    check(thermion::plugin::RegisterPlugin("counting", &second),
          "Registering a name again after cleanup must succeed");
    thermion::plugin::UpdatePlugins(1'000'000);
    check(first.updates == 0, "A cleaned-up plugin must not be updated");
    check(second.updates == 1, "A plugin registered after cleanup must be updated once");
    thermion::plugin::CleanupPlugins();
}
