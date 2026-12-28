#pragma once

#include <cstdint>
#include <memory>
#include <functional>
#include <string>

namespace filament { class Engine; }

namespace thermion::plugin {
    /**
     * Abstract base interface for plugins.
     * Plugins should inherit from this interface to integrate with
     * the main animation update loop.
     */
    class Plugin {
    public:
        virtual ~Plugin() = default;

        /**
         * Called once per frame from the main animation update loop.
         * @param deltaTimeInNanos Time elapsed (in nanoseconds) since this
         * plugin's previous update. The first update after registration
         * receives a nominal ~16.7ms step.
         */
        virtual void update(uint64_t deltaTimeInNanos) = 0;

        /**
         * Returns a unique name for this component manager.
         * Used for debugging and logging purposes.
         */
        virtual const char* getName() const = 0;

        /**
         * Optional cleanup method called when the manager is being destroyed.
         * Override if you need custom cleanup logic.
         */
        virtual void cleanup() {}
    };

    /// Register on the owning engine's thread. Each instance belongs to one
    /// engine. A name is unique within that engine. Reusing it retires the
    /// previous registration immediately, without calling cleanup().
    /// Registrations made during update() start on the next frame.
    ///
    /// The caller owns the instance and must keep it alive through any active
    /// callback and until replacement, unregistration or engine cleanup.
    /// Returns false for a null engine or instance, a different owner, or an
    /// engine being cleaned up.
    bool RegisterPlugin(filament::Engine* engine, const std::string& name, Plugin* instance);

    /// Detach between frames without calling cleanup(). Returns false while
    /// this engine is dispatching callbacks or if the instance is absent.
    bool UnregisterPlugin(filament::Engine* engine, Plugin* instance);

    /// Legacy single-engine registration. Static plugins bind to the first
    /// engine that updates them. Later registrations use that same engine
    /// until teardown. An explicit registration wins an initial name clash.
    bool RegisterPlugin(const std::string& name, Plugin* instance);
}
