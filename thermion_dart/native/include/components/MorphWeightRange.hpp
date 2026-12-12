#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace thermion {
struct MorphWeightRange {
    size_t source;
    size_t target;
    size_t count;
};

// Coalesce only consecutive destinations in input order. Sorting would
// change which value wins for a target written more than once.
inline std::vector<MorphWeightRange> morphWeightRanges(const uint32_t* indices, size_t count) {
    std::vector<MorphWeightRange> ranges;
    for (size_t i = 0; i < count; ++i) {
        if (!ranges.empty() && indices[i] == ranges.back().target + ranges.back().count) {
            ++ranges.back().count;
        } else {
            ranges.push_back({i, indices[i], 1});
        }
    }
    return ranges;
}
}
