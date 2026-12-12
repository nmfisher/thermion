#include "PluginAPI.hpp"
#include "rendering/FrameProfile.hpp"
#include "Plugin.hpp"

#include <algorithm>
#include <iterator>
#include <map>
#include <memory>
#include <mutex>
#include <vector>

namespace thermion::plugin {
namespace {
    struct Entry {
        std::string name;
        Plugin* instance;
    };
    using Entries = std::vector<Entry>;
    using Snapshot = std::shared_ptr<const Entries>;
    using Groups = std::map<filament::Engine*, Snapshot>;
    struct Registry {
        std::mutex mutex;
        Groups groups;
    };

    // Static library plugins can register before other translation units
    // have run their initializers.
    Registry& registry() {
        static Registry instance;
        return instance;
    }

    // Copy only when membership changes. Never call a plugin under the
    // registry mutex. The engine's thread serializes its update and teardown.
    Snapshot snapshot(filament::Engine* engine, bool singleEngine) {
        auto& r = registry();
        std::lock_guard lock(r.mutex);
        auto& groups = r.groups;
        if (singleEngine) {
            for (auto& group : groups) {
                if (!group.first) continue;
                if (engine) return {};
                engine = group.first;
            }
        }
        auto pending = groups.find(nullptr);
        if (engine && pending != groups.end()) {
            auto& target = groups[engine];
            auto list = std::make_shared<Entries>();
            for (auto& entry : *pending->second) {
                // Explicit registrations take precedence over defaults.
                if (!target || std::none_of(target->begin(), target->end(),
                    [&](auto& e) { return e.name == entry.name; })) {
                    list->push_back(entry);
                }
            }
            if (target) list->insert(list->end(), target->begin(), target->end());
            target = list;
            groups.erase(pending);
        }
        auto it = groups.find(engine);
        return it == groups.end() ? nullptr : it->second;
    }

    void update(const Snapshot& entries, uint64_t frameTimeInNanos) {
        if (!entries) return;
        for (const auto& entry : *entries) {
            auto* manager = entry.instance;
#ifdef THERMION_PROFILE_FRAMES
            const auto start = frame_profile::Clock::now();
#endif
            manager->update(frameTimeInNanos);
#ifdef THERMION_PROFILE_FRAMES
            frame_profile::record(std::string("plugin.") + manager->getName(), start);
#endif
        }
    }
}

bool RegisterPlugin(filament::Engine* engine, const std::string& name, Plugin* instance) {
    if (!instance) return false;
    auto& r = registry();
    std::lock_guard lock(r.mutex);
    for (auto it = r.groups.begin(); it != r.groups.end();) {
        auto matches = [&](const Entry& e) {
            return e.instance == instance || (it->first == engine && e.name == name);
        };
        const auto& entries = *it->second;
        if (std::none_of(entries.begin(), entries.end(), matches)) {
            ++it;
            continue;
        }
        auto next = std::make_shared<Entries>();
        std::remove_copy_if(entries.begin(), entries.end(), std::back_inserter(*next), matches);
        if (next->empty()) {
            it = r.groups.erase(it);
        } else {
            it->second = next;
            ++it;
        }
    }
    auto& target = r.groups[engine];
    auto next = target ? std::make_shared<Entries>(*target) : std::make_shared<Entries>();
    next->push_back({name, instance});
    target = next;
    return true;
}

bool RegisterPlugin(const std::string& name, Plugin* instance) {
    return RegisterPlugin(nullptr, name, instance);
}

void UpdatePlugins(filament::Engine* engine, uint64_t time) {
    update(snapshot(engine, false), time);
}

void UpdatePlugins(uint64_t time) {
    update(snapshot(nullptr, true), time);
}

void CleanupPlugins(filament::Engine* engine) {
    auto& r = registry();
    Groups::node_type removed;
    {
        std::lock_guard lock(r.mutex);
        removed = r.groups.extract(engine);
    }
    if (removed) {
        for (auto& entry : *removed.mapped()) entry.instance->cleanup();
    }
}

void CleanupPlugins() {
    auto& r = registry();
    Groups removed;
    {
        std::lock_guard lock(r.mutex);
        removed.swap(r.groups);
    }
    for (auto& group : removed) {
        for (auto& entry : *group.second) entry.instance->cleanup();
    }
}
} // namespace thermion::plugin
