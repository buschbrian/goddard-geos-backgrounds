#include "Layers.hpp"

#include <algorithm>
#include <cmath>

std::vector<uint8_t> landMap(const uint8_t *rgba, uint32_t width, uint32_t height) {
    const int w = int(width / 2), h = int(height / 2);
    std::vector<uint8_t> map(size_t(w) * size_t(h));
    for (int y = 0; y < h; ++y)
        for (int x = 0; x < w; ++x) {
            const uint8_t *p = rgba + (size_t(y) * 2 * width + size_t(x) * 2) * 4 + 1;
            map[size_t(y * w + x)] = (p[0] + p[4] + p[width * 4] + p[width * 4 + 4]) >= 4 * 8 ? 255 : 0;
        }
    std::vector<bool> seen(map.size());
    std::vector<int> patch;
    for (int start = 0; start < w * h; ++start) {
        if (seen[size_t(start)]) continue;
        const uint8_t kind = map[size_t(start)];
        double area = 0;
        patch.assign(1, start);
        seen[size_t(start)] = true;
        for (size_t i = 0; i < patch.size(); ++i) {
            const int x = patch[i] % w, y = patch[i] / w;
            area += std::cos((0.5 - (y + 0.5) / h) * M_PI);
            const int around[] = {y * w + (x + 1) % w, y * w + (x + w - 1) % w, y > 0 ? patch[i] - w : patch[i], y < h - 1 ? patch[i] + w : patch[i]};
            for (int next : around)
                if (!seen[size_t(next)] && map[size_t(next)] == kind) { seen[size_t(next)] = true; patch.push_back(next); }
        }
        if (area * (40'030.0 / w) * (20'015.0 / h) < 4'000) for (int i : patch) map[size_t(i)] = 255 - kind;
    }
    for (int pass = 0; pass < 2; ++pass) {
        const auto from = map;
        for (int y = 0; y < h; ++y)
            for (int x = 0; x < w; ++x) {
                int sum = 0;
                for (int dy = -1; dy <= 1; ++dy)
                    for (int dx = -1; dx <= 1; ++dx) sum += from[size_t(std::clamp(y + dy, 0, h - 1) * w + (x + dx + w) % w)];
                map[size_t(y * w + x)] = uint8_t(sum / 9);
            }
    }
    return map;
}
