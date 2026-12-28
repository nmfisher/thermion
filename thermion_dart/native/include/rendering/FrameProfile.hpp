#pragma once

#ifdef THERMION_PROFILE_FRAMES
#include "Log.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <optional>
#include <string>
#include <unordered_map>

namespace thermion::frame_profile {
using Clock = std::chrono::steady_clock;

// Each stage owns a per-thread window. Capture the duration before looking up
// names or formatting output. Only beginFrame has an admission result.
class FrameTimingWindow {
    std::array<int64_t, 120> values{};
    size_t count = 0;
    unsigned rejected = 0;

public:
    void record(const char* stage, Clock::duration elapsed, std::optional<bool> admitted = {}) {
        values[count++] = std::chrono::duration_cast<std::chrono::microseconds>(elapsed).count();
        if (admitted == false) ++rejected;
        if (count != values.size()) return;

        std::sort(values.begin(), values.end());
        // Nearest ranks for 120 observations are 60, 114 and 119.
        const auto result = admitted.has_value()
            ? " rejected=" + std::to_string(rejected) + "/120" : "";
        Log("[frames] %s (us) p50=%lld p95=%lld p99=%lld%s", stage,
            static_cast<long long>(values[59]), static_cast<long long>(values[113]),
            static_cast<long long>(values[118]), result.c_str());
        count = 0;
        rejected = 0;
    }
};

// Bound dynamic plugin names independently of the fixed stages. Additional
// plugins share a window so their work is still visible.
inline void recordPlugin(const std::string& name, Clock::duration elapsed) {
    static thread_local std::unordered_map<std::string, FrameTimingWindow> plugins;
    static thread_local FrameTimingWindow other;
    if (plugins.size() >= 64 && !plugins.count(name)) {
        other.record("other-plugins", elapsed);
        return;
    }
    plugins[name].record(("plugin." + name).c_str(), elapsed);
}
} // namespace thermion::frame_profile
#endif
