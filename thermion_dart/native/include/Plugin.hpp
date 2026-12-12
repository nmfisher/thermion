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
         * @param frameTimeInNanos Start time (in nanoseconds) of current frame
         */
        virtual void update(uint64_t frameTimeInNanos) = 0;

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

    // Each instance has one owner. Register on the owning engine thread
    // and keep the instance alive through cleanup or replacement. Moving
    // an instance requires both engines to have finished using it.
    bool RegisterPlugin(filament::Engine* engine, const std::string& name, Plugin* instance);

    // Static registrations bind to the first engine that ticks them.
    bool RegisterPlugin(const std::string& name, Plugin* instance);
}
