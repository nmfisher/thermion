#include "components/MorphWeightRange.hpp"
#include <array>
#include <numeric>

using thermion::packMorphWeights;

int main() {
    const auto empty = packMorphWeights(nullptr, nullptr, 0, 0);
    if (!empty.ranges.empty() || !empty.frameData.empty() || empty.weightsPerFrame != 0) return 1;

    std::array<uint32_t, 52> face;
    std::iota(face.begin(), face.end(), 4);
    std::array<float, 52> values;
    std::iota(values.begin(), values.end(), 1.0f);
    const auto ordered = packMorphWeights(values.data(), face.data(), face.size(), 1);
    if (ordered.ranges.size() != 1 || ordered.ranges[0].target != 4 ||
            ordered.ranges[0].count != 52 || ordered.weightsPerFrame != 52 ||
            ordered.frameData != std::vector<float>(values.begin(), values.end())) return 2;

    std::reverse(face.begin(), face.end());
    const auto reversed = packMorphWeights(values.data(), face.data(), face.size(), 1);
    if (reversed.ranges.size() != 1 || reversed.ranges[0].target != 4 ||
            reversed.ranges[0].count != 52 ||
            reversed.frameData != std::vector<float>(values.rbegin(), values.rend())) return 3;

    // Target 3 occurs three times. Compare both packed frames with sequential
    // writes, including the untouched weights in the gaps between ranges.
    const uint32_t indices[] = {3, 4, 7, 3, 1, 2, 3};
    const float frames[] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14};
    const auto packed = packMorphWeights(frames, indices, 7, 2);
    if (packed.weightsPerFrame != 5 || packed.frameData.size() != 10 ||
            packed.ranges.size() != 2 || packed.ranges[0].target != 1 ||
            packed.ranges[0].count != 4 || packed.ranges[1].target != 7 ||
            packed.ranges[1].count != 1) return 4;

    for (size_t frame = 0; frame < 2; ++frame) {
        std::array<float, 8> expected;
        expected.fill(-1.0f);
        auto actual = expected;
        for (size_t i = 0; i < 7; ++i) {
            expected[indices[i]] = frames[frame * 7 + i];
        }
        for (const auto& range : packed.ranges) {
            for (size_t i = 0; i < range.count; ++i) {
                actual.at(range.target + i) = packed.frameData.at(
                        frame * packed.weightsPerFrame + range.source + i);
            }
        }
        if (actual != expected) return 5;
    }
    return 0;
}
