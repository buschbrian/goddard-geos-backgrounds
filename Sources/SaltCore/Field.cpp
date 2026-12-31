#include "Layers.hpp"

#include <algorithm>
#include <bit>
#include <cmath>
#include <cstring>
#include <string>
#include <string_view>

namespace {

uint32_t be32(const uint8_t *p) {
    return uint32_t(p[0]) << 24 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 8 | p[3];
}

double beDouble(const uint8_t *p) {
    return std::bit_cast<double>(uint64_t(be32(p)) << 32 | be32(p + 4));
}

}  // namespace

SaltDecodeResult salt_decode(SaltLayer layer, const uint8_t *bytes, size_t length, uint16_t *halfOut, double *timeValue) {
    constexpr std::string_view marker = "\nData:\n";
    const std::string_view text(reinterpret_cast<const char *>(bytes), std::min<size_t>(length, 4096));
    const size_t found = text.find(marker);
    if (found == std::string_view::npos) return SALT_DECODE_MALFORMED;
    if (text.substr(0, found).find(std::string(" ") + layerInfo(layer).variable + "[time = 1][lat = 721][lon = 1152]") == std::string_view::npos)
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
        if (!std::isfinite(value) || value < 0.0f || value > layerInfo(layer).limit) return SALT_DECODE_BAD_VALUE;
        const __fp16 half = static_cast<__fp16>(value);
        std::memcpy(halfOut + i, &half, 2);
    }
    *timeValue = beDouble(bytes + timeStart + 8);
    return SALT_DECODE_OK;
}

float salt_scale_position(SaltLayer layer, float value) {
    const Layer &info = layerInfo(layer);
    const float t = std::clamp((value - info.scaleBottom) / (info.scaleTop - info.scaleBottom), 0.0f, 1.0f);
    return info.linear ? t : std::sqrt(t);
}

float salt_scale_value(SaltLayer layer, float position) {
    const Layer &info = layerInfo(layer);
    const float t = info.linear ? position : position * position;
    return info.scaleBottom + (info.scaleTop - info.scaleBottom) * t;
}

void salt_color(SaltLayer layer, float value, float rgbaOut[4]) {
    constexpr int last = 5;
    const auto &stops = layerInfo(layer).stops;
    const float t = salt_scale_position(layer, value) * last;
    const int i = std::min(int(t), last - 1);
    const float f = t - float(i);
    // A curve through the evenly spaced stops. Straight segments show as contour lines in smooth fields.
    const float *a = stops[i], *b = stops[i + 1], *before = stops[std::max(i - 1, 0)], *after = stops[std::min(i + 2, last)];
    for (int c = 0; c < 4; ++c) {
        const float p = before[c], q = a[c], r = b[c], s = after[c];
        const float value = q + 0.5f * f * (r - p + f * (2 * p - 5 * q + 4 * r - s + f * (3 * (q - r) + s - p)));
        rgbaOut[c] = std::clamp(value, 0.0f, 1.0f);
    }
}
