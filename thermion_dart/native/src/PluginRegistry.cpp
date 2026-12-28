#include "PluginAPI.hpp"
#include "rendering/FrameProfile.hpp"
#include "Plugin.hpp"
#include <vector>
#include <memory>
#include <map>
#include <functional>
#include <string>
#include <optional>

#include "Log.hpp"

namespace thermion::plugin
{

    namespace
    {
        std::vector<Plugin *> registeredPlugins;
        std::vector<std::string> registeredPluginNames;
        // Timestamp of each plugin's previous update (parallel to
        // registeredPlugins), used to derive the per-plugin elapsed time.
        std::vector<std::optional<uint64_t>> registeredLastFrameTimes;
        // Elapsed time passed to a plugin's first update after registration.
        constexpr uint64_t kInitialDeltaInNanos = 16'666'666; // ~60 FPS
    }

    /**
     * Register a component manager instance directly.
     * This is called by plugins during static initialization to register themselves.
     */
    bool RegisterPlugin(const std::string &name, Plugin *instance)
    {
        if (!instance)
        {
            Log("[PLUGIN] Error: Cannot register null plugin '%s'", name.c_str());
            return false;
        }

        for(int i = 0; i < registeredPluginNames.size(); i++) {

            if(registeredPluginNames[i] == name) {
                registeredPluginNames.erase(registeredPluginNames.begin() + i);
                registeredPlugins.erase(registeredPlugins.begin() + i);
                registeredLastFrameTimes.erase(registeredLastFrameTimes.begin() + i);
                Log("[PLUGIN] Erased existing plugin under name %s (%lu plugins remaining)", name.c_str(), registeredPlugins.size());    
                break;
            }
        }    

        registeredPlugins.push_back(instance);
        registeredPluginNames.push_back(name);
        registeredLastFrameTimes.emplace_back();

        Log("[PLUGIN] Registered plugin: %s (%lu plugins total)", name.c_str(), registeredPlugins.size());

        return true;
    }

    /**
     * Update all registered plugin component managers.
     * This is called from thermion's main render loop.
     */
    void UpdatePlugins(uint64_t frameTimeInNanos)
    {
        for (size_t i = 0; i < registeredPlugins.size(); i++)
        {
            // Plugins receive the elapsed time since their previous update,
            // not the absolute frame timestamp.
            auto &last = registeredLastFrameTimes[i];
            uint64_t delta = kInitialDeltaInNanos;
            if (last)
            {
                delta = frameTimeInNanos >= *last ? frameTimeInNanos - *last : 0;
            }
            last = frameTimeInNanos;
#ifdef THERMION_PROFILE_FRAMES
            const auto start = frame_profile::Clock::now();
#endif
            registeredPlugins[i]->update(delta);
#ifdef THERMION_PROFILE_FRAMES
            frame_profile::recordPlugin(registeredPluginNames[i], frame_profile::Clock::now() - start);
#endif
        }
        TRACE("[PLUGIN] Updated %d plugins", registeredPlugins.size());
    }

    /**
     * Cleanup all plugin component managers.
     */
    void CleanupPlugins()
    {
        for (auto *manager : registeredPlugins)
        {
            manager->cleanup();
        }
        registeredPlugins.clear();
        registeredPluginNames.clear();
        registeredLastFrameTimes.clear();
        TRACE("All plugins removed");
    }

} // namespace thermion
