#include "Plugin.hpp"
#include "PluginAPI.hpp"

#include <cstdio>
#include <cstdlib>

struct CountingPlugin final : thermion::plugin::Plugin {
    void update(uint64_t) override { ++updates; }
    const char* getName() const override { return "counting"; }
    int updates = 0;
};

static void check(bool ok, const char* message) {
    if (!ok) {
        std::fprintf(stderr, "%s\n", message);
        std::exit(1);
    }
}

int main() {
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
