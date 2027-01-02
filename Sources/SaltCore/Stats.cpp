#include "Layers.hpp"

#include <cmath>
#include <cstring>
#include <numbers>

void salt_stats_above(const uint16_t *field, float level, SaltStats *out) { salt_stats_within(field, level, 90, out); }

void salt_stats_within(const uint16_t *field, float level, float latitude, SaltStats *out) {
    double sum = 0, above = 0, weights = 0;
    float max = -1;
    size_t at = 0;
    for (size_t row = 0; row < SALT_ROWS; ++row) {
        if (std::abs(-90.0f + 0.25f * float(row)) > latitude) continue;
        // Each cell counts by the cosine of its latitude, close to its share of the globe.
        const double weight = std::cos((-90.0 + 0.25 * double(row)) * std::numbers::pi / 180);
        double rowSum = 0;
        size_t rowAbove = 0;
        for (size_t i = row * SALT_COLUMNS; i < (row + 1) * SALT_COLUMNS; ++i) {
            SaltHalf half;
            std::memcpy(&half, field + i, 2);
            const float value = half;
            rowSum += value;
            rowAbove += value > level;
            if (value > max) { max = value; at = i; }
        }
        sum += weight * rowSum;
        above += weight * double(rowAbove);
        weights += weight * double(SALT_COLUMNS);
    }
    out->mean = float(sum / weights);
    out->shareAbove = float(above / weights);
    out->max = max;
    out->maxLatitude = -90.0f + 0.25f * float(at / SALT_COLUMNS);
    out->maxLongitude = -180.0f + 0.3125f * float(at % SALT_COLUMNS);
}
