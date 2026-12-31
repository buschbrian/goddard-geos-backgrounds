#include "SaltCore.h"

#include <algorithm>
#include <bit>
#include <cmath>
#include <cstring>
#include <string_view>

namespace {

uint32_t be32(const uint8_t *p) {
    return uint32_t(p[0]) << 24 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 8 | p[3];
}

double beDouble(const uint8_t *p) {
    return std::bit_cast<double>(uint64_t(be32(p)) << 32 | be32(p + 4));
}

struct Stop { float at; float rgba[4]; };

constexpr Stop kStops[] = {
    {0.00f, {0.020f, 0.090f, 0.260f, 0.00f}},
    {0.20f, {0.030f, 0.180f, 0.460f, 0.16f}},
    {0.40f, {0.035f, 0.390f, 0.580f, 0.46f}},
    {0.60f, {0.070f, 0.640f, 0.690f, 0.74f}},
    {0.80f, {0.330f, 0.860f, 0.850f, 0.88f}},
    {1.00f, {0.850f, 0.990f, 0.920f, 0.96f}},
};

}  // namespace

SaltDecodeResult salt_decode(const uint8_t *bytes, size_t length, uint16_t *halfOut, double *timeValue) {
    constexpr std::string_view marker = "\nData:\n";
    const std::string_view text(reinterpret_cast<const char *>(bytes), std::min<size_t>(length, 4096));
    const size_t found = text.find(marker);
    if (found == std::string_view::npos) return SALT_DECODE_MALFORMED;
    if (text.substr(0, found).find("ssexttau[time = 1][lat = 721][lon = 1152]") == std::string_view::npos)
        return SALT_DECODE_WRONG_GRID;

    // DAP2 writes each array as its length twice, then big-endian values.
    const size_t start = found + marker.size();
    const size_t timeStart = start + 8 + size_t(SALT_CELLS) * 4;
    if (length < timeStart + 16) return SALT_DECODE_MALFORMED;
    const uint8_t *p = bytes + start;
    if (be32(p) != SALT_CELLS || be32(p + 4) != SALT_CELLS) return SALT_DECODE_WRONG_GRID;
    if (be32(bytes + timeStart) != 1) return SALT_DECODE_MALFORMED;

    p += 8;
    for (size_t i = 0; i < SALT_CELLS; ++i, p += 4) {
        const float value = std::bit_cast<float>(be32(p));
        // The model's missing value is 1e15. A field with any hole is rejected, not patched.
        if (!std::isfinite(value) || value < 0.0f || value > 50.0f) return SALT_DECODE_BAD_VALUE;
        const __fp16 half = static_cast<__fp16>(value);
        std::memcpy(halfOut + i, &half, 2);
    }
    *timeValue = beDouble(bytes + timeStart + 8);
    return SALT_DECODE_OK;
}

float salt_scale_position(float opticalDepth) {
    return std::sqrt(std::clamp(opticalDepth / 0.25f, 0.0f, 1.0f));
}

void salt_color(float opticalDepth, float rgbaOut[4]) {
    const float t = salt_scale_position(opticalDepth);
    size_t i = 1;
    while (i + 1 < std::size(kStops) && t > kStops[i].at) ++i;
    const Stop &a = kStops[i - 1], &b = kStops[i];
    const float f = (t - a.at) / (b.at - a.at);
    for (int c = 0; c < 4; ++c) rgbaOut[c] = std::lerp(a.rgba[c], b.rgba[c], f);
}
