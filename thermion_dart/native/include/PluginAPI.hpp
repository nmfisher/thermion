#pragma once

#include <cstdint>

namespace filament { class Engine; }

namespace thermion::plugin {
    /// Run this engine's plugins in registration order on its owning thread.
    /// The timestamp is absolute. Each plugin receives its own elapsed time.
    void UpdatePlugins(filament::Engine* engine, uint64_t frameTimeInNanos);

    /// Call between frames before destroying the engine. Calls cleanup() on
    /// each remaining plugin and rejects registration during cleanup.
    void CleanupPlugins(filament::Engine* engine);

    /// Legacy manual updates do nothing when multiple engines have plugins.
    void UpdatePlugins(uint64_t frameTimeInNanos);

    /// For shutdown of all engines after all updates have stopped.
    void CleanupPlugins();
}
