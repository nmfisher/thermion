#pragma once

#include <cstdint>
#include <optional>

namespace thermion {

// Excludes pauses from the timestamps used to update animations and plugins.
// After a 10-second pause, the first frame shows the same animation pose.
// If the next frame arrives 16 ms later, the animation advances by 16 ms.
// Frame pacing and Filament still use the original frame timestamps.
class SimulationClock {
public:
    // Returns the simulation timestamp in nanoseconds. Call this on the render
    // thread only for frames that will update animations and plugins.
    uint64_t sample(uint64_t frameTime, uint64_t resumeTime) {
        if (!lastFrameTime) {
            simulationTime = frameTime;
        } else if (resumeTime == lastResumeTime) {
            if (frameTime <= *lastFrameTime) return simulationTime;
            simulationTime += frameTime - *lastFrameTime;
        }
        // If resumeTime changed, we skipped the gap since the previous frame.
        // Measure the next interval from this frame, even after a long pause.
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
