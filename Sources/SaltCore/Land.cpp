#include "Layers.hpp"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>

namespace {

// How much of each texel is land, 0 to 255, from the rings of tools/land.py. Row 0 is 90N, column 0 is 180W.
// Each edge adds the area it leaves to its right, signed by its direction, so a running sum along a row is the exact cover.
void landMap(const std::vector<int16_t> &points, int w, int h, uint8_t *map) {
    const size_t stride = size_t(w) + 2;
    std::vector<float> area(stride * size_t(h));
    const float across = float(w) / (360 * 180), down = float(h) / (180 * 180);
    for (size_t i = 0; i + 2 < points.size(); i += 2) {
        if (points[i] == INT16_MIN || points[i + 2] == INT16_MIN) continue;
        const float x0 = float(points[i] + 180 * 180) * across, y0 = float(90 * 180 - points[i + 1]) * down;
        const float x1 = float(points[i + 2] + 180 * 180) * across, y1 = float(90 * 180 - points[i + 3]) * down;
        if (y0 == y1) continue;
        const float slope = (x1 - x0) / (y1 - y0), top = std::min(y0, y1), bottom = std::max(y0, y1);
        for (int y = int(top); y < h && float(y) < bottom; ++y) {
            // The part of the edge in this row, and then each part of that in one column.
            const float from = std::max(top, float(y)), to = std::min(bottom, float(y + 1));
            const float a = x0 + (from - y0) * slope, b = x0 + (to - y0) * slope;
            const float left = std::min(a, b), right = std::max(a, b), height = y1 > y0 ? to - from : from - to;
            float *row = &area[size_t(y) * stride];
            float start = left;
            do {
                const int x = std::clamp(int(start), 0, w);
                const float end = std::min(right, float(x + 1));
                const float part = right > left ? height * (end - start) / (right - left) : height;
                const float middle = (start + end) * 0.5f - float(x);
                row[x] += part * (1 - middle);
                row[x + 1] += part * middle;
                start = end;
            } while (start < right);
        }
    }
    for (int y = 0; y < h; ++y) {
        float sum = 0;
        for (int x = 0; x < w; ++x) {
            sum += area[size_t(y) * stride + size_t(x)];
            map[size_t(y) * size_t(w) + size_t(x)] = uint8_t(std::clamp(sum, 0.0f, 1.0f) * 255 + 0.5f);
        }
    }
}

}  // namespace

std::vector<int16_t> mapPoints(const uint8_t *bytes, size_t length) {
    constexpr int16_t gap = INT16_MIN;
    if (!bytes || length < 16 || length % 4) return {};
    std::vector<int16_t> points(length / 2);
    std::memcpy(points.data(), bytes, length);
    if (points[0] != gap || points[points.size() - 2] != gap) return {};
    for (size_t i = 0; i < points.size(); i += 2) {
        const int longitude = points[i], latitude = points[i + 1];
        if (longitude == gap ? latitude != gap : std::abs(longitude) > 180 * 180 || std::abs(latitude) > 90 * 180) return {};
    }
    return points;
}

bool salt_land_map(const uint8_t *bytes, size_t length, uint32_t width, uint32_t height, uint8_t *out) {
    const auto points = mapPoints(bytes, length);
    if (points.empty() || !width || !height || width > 16384 || height > 16384) return false;
    // A ring that does not end where it starts would spill along its rows.
    size_t first = 2;
    for (size_t i = 2; i < points.size(); i += 2) {
        if (points[i] != INT16_MIN) continue;
        if (i - first < 8 || points[first] != points[i - 2] || points[first + 1] != points[i - 1]) return false;
        first = i + 2;
    }
    landMap(points, int(width), int(height), out);
    return true;
}
