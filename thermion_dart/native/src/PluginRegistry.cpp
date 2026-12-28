#include "Plugin.hpp"
#include "PluginAPI.hpp"
#include "rendering/FrameProfile.hpp"

#include <algorithm>
#include <deque>
#include <map>
#include <mutex>
#include <optional>

namespace thermion::plugin {
namespace {
using filament::Engine;

struct Registration {
    std::string name;
    Plugin* plugin;
    std::optional<uint64_t> lastFrame;

    uint64_t elapsedSinceLastFrame(uint64_t now) {
        constexpr uint64_t initialStep = 16'666'666;
        const auto previous = lastFrame;
        lastFrame = now;
        if (!previous) return initialStep;
        return now >= *previous ? now - *previous : 0;
    }
};

struct EnginePlugins {
    // Appending from a callback must leave the current registration's name
    // valid for profiling. A deque keeps references stable on push_back.
    std::deque<Registration> entries;
    bool updating = false;
    bool cleaningUp = false;

    void removeRetired() {
        entries.erase(std::remove_if(entries.begin(), entries.end(),
            [](const auto& entry) { return !entry.plugin; }), entries.end());
    }
};

// The registry mutex protects membership across engines. Each engine runs
// its own updates and teardown serially. Never hold the mutex in a callback.
struct Registry {
    std::mutex mutex;
    std::map<Engine*, EnginePlugins> engines;
    // Static registrations wait under nullptr until the first engine ticks.
    Engine* legacyOwner = nullptr;
    bool cleaningAll = false;
};

Registry& getRegistry() {
    static Registry instance;
    return instance;
}

bool registerInstance(Registry& registry, Engine* engine, const std::string& name, Plugin* plugin) {
    if (!plugin || registry.cleaningAll) return false;
    for (const auto& [owner, group] : registry.engines) {
        if (!engine && group.cleaningUp) return false;
        if (owner == engine) continue;
        for (const auto& entry : group.entries) {
            if (entry.plugin == plugin) return false;
        }
    }

    auto& group = registry.engines[engine];
    if (group.cleaningUp) return false;
    for (auto& entry : group.entries) {
        if (entry.name == name || entry.plugin == plugin) entry.plugin = nullptr;
    }
    if (!group.updating) group.removeRetired();
    group.entries.push_back({name, plugin, {}});
    return true;
}

void bindLegacyPlugins(Registry& registry, Engine* engine) {
    auto pending = registry.engines.find(nullptr);
    if (pending == registry.engines.end() || pending->second.updating || pending->second.cleaningUp) return;

    auto& target = registry.engines[engine];
    if (target.cleaningUp || target.updating) return;
    for (auto& entry : pending->second.entries) {
        // Explicit registrations take precedence over static defaults.
        auto sameName = [&](const auto& current) { return current.name == entry.name; };
        if (std::none_of(target.entries.begin(), target.entries.end(), sameName)) {
            target.entries.push_back(std::move(entry));
        }
    }
    registry.engines.erase(pending);
    registry.legacyOwner = engine;
}

void updateEngine(Registry& registry, std::unique_lock<std::mutex>& lock, Engine* engine, uint64_t now) {
    if (registry.cleaningAll) return;
    if (engine && !registry.legacyOwner) bindLegacyPlugins(registry, engine);

    auto it = registry.engines.find(engine);
    if (it == registry.engines.end()) return;
    auto& group = it->second;
    if (group.updating || group.cleaningUp) return;
    group.updating = true;
    // Visit only the original entries. A callback can retire a later entry
    // before its turn, and anything it adds starts on the next frame.
    const auto count = group.entries.size();
    for (size_t i = 0; i < count; ++i) {
        auto& entry = group.entries[i];
        auto* plugin = entry.plugin;
        if (!plugin) continue;
        const auto delta = entry.elapsedSinceLastFrame(now);
        lock.unlock();
#ifdef THERMION_PROFILE_FRAMES
        const auto start = frame_profile::Clock::now();
#endif
        plugin->update(delta);
#ifdef THERMION_PROFILE_FRAMES
        frame_profile::recordPlugin(entry.name, frame_profile::Clock::now() - start);
#endif
        lock.lock();
    }
    group.updating = false;
    if (group.entries.size() != count) group.removeRetired();
}

void cleanupEngine(Registry& registry, std::unique_lock<std::mutex>& lock, Engine* engine) {
    auto it = registry.engines.find(engine);
    if (it == registry.engines.end()) return;
    auto& group = it->second;
    if (group.cleaningUp || group.updating) return;
    // Keep the group visible until callbacks finish so they cannot register
    // another plugin against an engine that is about to be destroyed.
    group.cleaningUp = true;
    lock.unlock();
    for (const auto& entry : group.entries) entry.plugin->cleanup();
    lock.lock();
    if (registry.legacyOwner == engine) registry.legacyOwner = nullptr;
    registry.engines.erase(it);
}
} // namespace

bool RegisterPlugin(Engine* engine, const std::string& name, Plugin* plugin) {
    if (!engine) return false;
    auto& registry = getRegistry();
    std::lock_guard lock(registry.mutex);
    return registerInstance(registry, engine, name, plugin);
}

bool UnregisterPlugin(Engine* engine, Plugin* plugin) {
    if (!engine || !plugin) return false;
    auto& registry = getRegistry();
    std::lock_guard lock(registry.mutex);
    auto it = registry.engines.find(engine);
    if (it == registry.engines.end()) return false;
    auto& group = it->second;
    if (registry.cleaningAll || group.updating || group.cleaningUp) return false;
    auto& entries = group.entries;
    auto entry = std::find_if(entries.begin(), entries.end(),
        [&](const auto& e) { return e.plugin == plugin; });
    if (entry == entries.end()) return false;
    entries.erase(entry);
    if (entries.empty() && registry.legacyOwner != engine) registry.engines.erase(it);
    return true;
}

bool RegisterPlugin(const std::string& name, Plugin* plugin) {
    auto& registry = getRegistry();
    std::lock_guard lock(registry.mutex);
    return registerInstance(registry, registry.legacyOwner, name, plugin);
}

void UpdatePlugins(Engine* engine, uint64_t now) {
    auto& registry = getRegistry();
    std::unique_lock lock(registry.mutex);
    updateEngine(registry, lock, engine, now);
}

void UpdatePlugins(uint64_t now) {
    auto& registry = getRegistry();
    std::unique_lock lock(registry.mutex);
    Engine* owner = nullptr;
    for (const auto& [engine, group] : registry.engines) {
        if (!engine || group.entries.empty()) continue;
        if (owner) return;
        owner = engine;
    }
    updateEngine(registry, lock, owner, now);
}

void CleanupPlugins(Engine* engine) {
    auto& registry = getRegistry();
    std::unique_lock lock(registry.mutex);
    cleanupEngine(registry, lock, engine);
}

void CleanupPlugins() {
    auto& registry = getRegistry();
    std::unique_lock lock(registry.mutex);
    if (registry.cleaningAll) return;
    for (const auto& [engine, group] : registry.engines) {
        if (group.updating || group.cleaningUp) return;
    }
    registry.cleaningAll = true;
    while (!registry.engines.empty()) cleanupEngine(registry, lock, registry.engines.begin()->first);
    registry.cleaningAll = false;
}
} // namespace thermion::plugin
