#include "Plugin.hpp"
#include "PluginAPI.hpp"
#include <cstdlib>

using namespace thermion::plugin;

struct Counter final : Plugin {
    const char* getName() const override { return "test"; }
    void update(uint64_t time) override {
        ++ticks;
        last = time;
        if (added) RegisterPlugin(owner, "new", added);
    }
    void cleanup() override { ++cleanups; }
    int ticks = 0, cleanups = 0;
    uint64_t last = 0;
    filament::Engine* owner = nullptr;
    Plugin* added = nullptr;
};

void check(bool ok) { if (!ok) std::abort(); }

int main() {
    int tokens[2];
    auto* a = reinterpret_cast<filament::Engine*>(&tokens[0]);
    auto* b = reinterpret_cast<filament::Engine*>(&tokens[1]);
    Counter first, second, legacy, replacement, late;
    check(!RegisterPlugin(a, "test", nullptr));
    RegisterPlugin("static", &legacy);
    RegisterPlugin(a, "test", &first);
    RegisterPlugin(b, "test", &second);
    first.owner = a;
    first.added = &late;
    UpdatePlugins(a, 5);
    check(first.last == 5 && !second.ticks && legacy.ticks == 1 && !late.ticks);
    UpdatePlugins(b, 6);
    check(first.ticks == 1 && second.last == 6 && legacy.ticks == 1);
    UpdatePlugins(7);
    check(first.ticks == 1 && second.ticks == 1);
    RegisterPlugin(a, "test", &replacement);
    UpdatePlugins(a, 8);
    check(first.ticks == 1 && replacement.last == 8 && late.ticks == 1);
    RegisterPlugin(b, "moved", &replacement);
    CleanupPlugins(a);
    CleanupPlugins(a);
    check(legacy.cleanups == 1 && late.cleanups == 1 && !replacement.cleanups && !second.cleanups);
    UpdatePlugins(9);
    check(replacement.ticks == 2 && second.last == 9);
    CleanupPlugins(b);
    check(replacement.cleanups == 1 && second.cleanups == 1);
    RegisterPlugin(a, "test", &first);
    UpdatePlugins(a, 10);
    check(first.ticks == 2 && second.ticks == 2);
    CleanupPlugins();
}
