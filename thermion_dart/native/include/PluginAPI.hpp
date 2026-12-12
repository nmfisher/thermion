#pragma once

#include <cstdint>

namespace filament { class Engine; }
namespace thermion::plugin {

    void UpdatePlugins(filament::Engine* engine, uint64_t frameTimeInNanos);
    void CleanupPlugins(filament::Engine* engine);

    // Compatibility for hosts driving a single engine manually.
    void UpdatePlugins(uint64_t frameTimeInNanos);

    /**
     * Cleanup all plugin component managers.
     */
    void CleanupPlugins();
}

