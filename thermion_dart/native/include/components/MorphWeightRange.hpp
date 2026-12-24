#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <numeric>
#include <vector>

namespace thermion {
struct MorphWeightRange {
    size_t source;
    size_t target;
    size_t count;
};

struct PackedMorphWeights {
    std::vector<float> frameData;
    size_t weightsPerFrame = 0;
    std::vector<MorphWeightRange> ranges;
};

inline PackedMorphWeights packMorphWeights(const float* data, const uint32_t* indices,
        size_t targetCount, size_t frameCount) {
    PackedMorphWeights packed;
    if (targetCount == 0) return packed;

    // Sort columns once for all frames. For equal targets put the last submitted
    // column first so unique() retains the value that won during scalar playback.
    std::vector<size_t> sources(targetCount);
    std::iota(sources.begin(), sources.end(), size_t{0});
    std::sort(sources.begin(), sources.end(), [indices](size_t a, size_t b) {
        return indices[a] == indices[b] ? a > b : indices[a] < indices[b];
    });
    sources.erase(std::unique(sources.begin(), sources.end(), [indices](size_t a, size_t b) {
        return indices[a] == indices[b];
    }), sources.end());

    packed.weightsPerFrame = sources.size();
    for (size_t i = 0; i < sources.size(); ++i) {
        const auto target = indices[sources[i]];
        auto& ranges = packed.ranges;
        if (!ranges.empty() && target == ranges.back().target + ranges.back().count) {
            ++ranges.back().count;
        } else {
            ranges.push_back({i, target, 1});
        }
    }

    if (sources.size() == targetCount && std::is_sorted(sources.begin(), sources.end())) {
        packed.frameData.assign(data, data + frameCount * targetCount);
    } else {
        packed.frameData.reserve(frameCount * sources.size());
        for (size_t frame = 0; frame < frameCount; ++frame) {
            for (const auto source : sources) {
                packed.frameData.push_back(data[frame * targetCount + source]);
            }
        }
    }
    return packed;
}
}
