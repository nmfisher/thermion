#pragma once

#ifdef THERMION_PROFILE_FRAMES
#include "Log.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <string>
#include <unordered_map>

namespace thermion::frame_profile {
using Clock = std::chrono::steady_clock;

struct Samples {
    std::array<int64_t, 120> values{};
    size_t count = 0;
    size_t rejected = 0;

    void record(const std::string& label, Clock::time_point start, bool failed) {
        values[count++] = std::chrono::duration_cast<std::chrono::microseconds>(
            Clock::now() - start).count();
        rejected += failed;
        if (count != values.size()) return;
        std::sort(values.begin(), values.end());
        // Nearest ranks for a window of 120 samples.
        Log("[frames] %s (us) p50=%lld p95=%lld p99=%lld rejected=%u/120",
            label.c_str(), static_cast<long long>(values[59]),
            static_cast<long long>(values[113]), static_cast<long long>(values[118]),
            static_cast<unsigned>(rejected));
        count = 0;
        rejected = 0;
    }
};

inline void record(const std::string& label, Clock::time_point start, bool rejected = false) {
    static thread_local std::unordered_map<std::string, Samples> windows;
    if (windows.size() >= 64 && !windows.count(label)) return;
    windows[label].record(label, start, rejected);
}
} // namespace thermion::frame_profile
#endif
