#pragma once

#include <vector>

namespace broomservice {

struct TreemapRect {
    double x = 0, y = 0, w = 0, h = 0;
};

// Squarified treemap (Bruls et al.). values는 내림차순, 모두 0보다 커야 한다.
std::vector<TreemapRect> squarify(const std::vector<double>& values, TreemapRect bounds);

}  // namespace broomservice
