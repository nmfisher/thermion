#pragma once

#include <cstdint>
#include <optional>

namespace thermion {

// Render-thread clock for animation and plugin updates. Frame admission and
// Filament continue to use the original steady-clock timestamps.
class SimulationClock {
public:
    // Sample only admitted frames at or after the most recent resume.
    // The first such frame establishes a new baseline without advancing time.
    uint64_t sample(uint64_t frameTime, uint64_t resumeTime) {
        if (!lastFrameTime) {
            simulationTime = frameTime;
        } else if (resumeTime == lastResumeTime) {
            if (frameTime <= *lastFrameTime) return simulationTime;
            simulationTime += frameTime - *lastFrameTime;
        }
        lastFrameTime = frameTime;
        lastResumeTime = resumeTime;
        return simulationTime;
    }

private:
    std::optional<uint64_t> lastFrameTime;
    uint64_t lastResumeTime = 0;
    uint64_t simulationTime = 0;
};

} // namespace thermion
