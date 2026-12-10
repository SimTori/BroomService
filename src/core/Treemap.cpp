#include "Treemap.hpp"

#include <algorithm>
#include <limits>
#include <numeric>

namespace broomservice {
namespace {

double worstRatio(double rowSum, double minArea, double maxArea, double side) {
    if (rowSum <= 0 || minArea <= 0) return std::numeric_limits<double>::infinity();
    double s2 = side * side, r2 = rowSum * rowSum;
    return std::max(s2 * maxArea / r2, r2 / (s2 * minArea));
}

}  // namespace

std::vector<TreemapRect> squarify(const std::vector<double>& values, TreemapRect r) {
    std::vector<TreemapRect> out(values.size());
    double total = std::accumulate(values.begin(), values.end(), 0.0);
    if (total <= 0 || r.w <= 0 || r.h <= 0) return out;

    const double scale = (r.w * r.h) / total;
    std::vector<double> areas(values.size());
    for (size_t i = 0; i < values.size(); ++i) areas[i] = std::max(0.0, values[i]) * scale;

    size_t i = 0;
    while (i < areas.size()) {
        const double side = std::min(r.w, r.h);
        size_t j = i;
        double rowSum = 0, minA = std::numeric_limits<double>::infinity(), maxA = 0;
        double worst = std::numeric_limits<double>::infinity();
        while (j < areas.size()) {
            double a = areas[j];
            double nextSum = rowSum + a;
            double nextWorst = worstRatio(nextSum, std::min(minA, a), std::max(maxA, a), side);
            if (j > i && nextWorst > worst) break;
            rowSum = nextSum;
            minA = std::min(minA, a);
            maxA = std::max(maxA, a);
            worst = nextWorst;
            ++j;
        }

        const bool last = (j == areas.size());
        if (r.w >= r.h) {  // 왼쪽에 세로 열로 배치
            double colW = last ? r.w : (r.h > 0 ? rowSum / r.h : 0);
            double y = r.y;
            for (size_t k = i; k < j; ++k) {
                double h = rowSum > 0 ? r.h * areas[k] / rowSum : 0;
                out[k] = {r.x, y, colW, h};
                y += h;
            }
            r.x += colW;
            r.w -= colW;
        } else {  // 위쪽에 가로 행으로 배치
            double rowH = last ? r.h : (r.w > 0 ? rowSum / r.w : 0);
            double x = r.x;
            for (size_t k = i; k < j; ++k) {
                double w = rowSum > 0 ? r.w * areas[k] / rowSum : 0;
                out[k] = {x, r.y, w, rowH};
                x += w;
            }
            r.y += rowH;
            r.h -= rowH;
        }
        i = j;
    }
    return out;
}

}  // namespace broomservice
