#include "components/MorphWeightRange.hpp"
#include <array>
#include <numeric>

int main() {
    std::array<uint32_t, 52> face;
    std::iota(face.begin(), face.end(), 4);
    const auto ranges = thermion::morphWeightRanges(face.data(), face.size());
    if (ranges.size() != 1 || ranges[0].target != 4 || ranges[0].count != 52) return 1;
    if (!thermion::morphWeightRanges(nullptr, 0).empty()) return 2;

    const uint32_t sparse[] = {3, 4, 7, 1, 2, 3};
    const auto runs = thermion::morphWeightRanges(sparse, 6);
    if (runs.size() != 3) return 3;
    std::array<size_t, 8> result{};
    for (const auto& run : runs) {
        for (size_t i = 0; i < run.count; ++i) {
            result.at(run.target + i) = 1 + run.source + i;
        }
    }
    return result == std::array<size_t, 8>{0, 4, 5, 6, 2, 0, 0, 3} ? 0 : 4;
}
