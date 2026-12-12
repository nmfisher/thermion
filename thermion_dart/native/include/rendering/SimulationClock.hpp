#pragma once

#include <atomic>
#include <cstdint>

namespace thermion {

// Frame admission and Filament use the original display timestamps. Only
// animation and plugin updates skip the interval spanning a suspension.
class SimulationClock {
public:
    enum class State { Running, Paused, Resuming };

    // The platform thread must never wait for a render or upload callback.
    void setPaused(bool paused) {
        if (paused) {
            state.store(State::Paused);
        } else {
            auto expected = State::Paused;
            state.compare_exchange_strong(expected, State::Resuming);
        }
    }

    // Called by the render thread. A single transition both resets admission
    // and rebases time, even if no ticks arrived while the app was hidden.
    State beginFrame() {
        auto current = state.load();
        if (current == State::Resuming)
            state.compare_exchange_strong(current, State::Running);
        return current;
    }

    // Sample only admitted frames. The first frame after resume has zero
    // delta. Slow frames during active playback keep their full elapsed time.
    uint64_t sample(uint64_t timestamp, State current) {
        if (!initialized) {
            time = timestamp;
            initialized = true;
        } else if (current != State::Resuming && timestamp >= last) {
            time += timestamp - last;
        }
        last = timestamp;
        return time;
    }

private:
    std::atomic<State> state{State::Running};
    bool initialized = false;
    uint64_t last = 0;
    uint64_t time = 0;
};

} // namespace thermion
