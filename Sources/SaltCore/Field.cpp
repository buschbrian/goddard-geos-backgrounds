#include "Layers.hpp"

#include <algorithm>
#include <bit>
#include <cmath>
#include <cstring>
#include <string>
#include <string_view>
#include <vector>

namespace {

uint32_t be32(const uint8_t *p) {
    return uint32_t(p[0]) << 24 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 8 | p[3];
}

double beDouble(const uint8_t *p) {
    return std::bit_cast<double>(uint64_t(be32(p)) << 32 | be32(p + 4));
}

/// One of the two coordinate lists after an array, with its length twice. Every value must be where the globe puts it.
bool isAxis(const uint8_t *p, uint32_t count, double first, double step) {
    if (be32(p) != count || be32(p + 4) != count) return false;
    p += 8;
    for (uint32_t i = 0; i < count; ++i, p += 8) {
        if (!(std::abs(beDouble(p) - (first + step * i)) < 1e-6)) return false;
    }
    return true;
}

}  // namespace

bool salt_field_is_valid(SaltLayer layer, const uint16_t *field) {
    const Layer &info = layerInfo(layer);
    const SaltHalf most = static_cast<SaltHalf>(info.limit * float(1 + std::ranges::count(std::string_view(info.variables), ',')));
    uint16_t top;
    std::memcpy(&top, &most, 2);
    // Without a sign, the bits of half floats are in the order of their values, with infinity and every missing value above them.
    bool valid = true;
    for (size_t i = 0; i < SALT_CELLS; ++i) valid &= field[i] <= top;
    return valid;
}

SaltDecodeResult salt_decode(SaltLayer layer, const uint8_t *bytes, size_t length, uint16_t *halfOut, double *timeValue) {
    constexpr std::string_view marker = "\nData:\n";
    const std::string_view text(reinterpret_cast<const char *>(bytes), std::min<size_t>(length, 4096));
    const size_t found = text.find(marker);
    if (found == std::string_view::npos) return SALT_DECODE_MALFORMED;
    const std::string_view header = text.substr(0, found);

    // A layer may be the sum of several variables. The reply must declare each one, on the right grid.
    size_t count = 0;
    for (std::string_view names = layerInfo(layer).variables; !names.empty(); ++count) {
        const size_t comma = std::min(names.find(','), names.size());
        const std::string declared = " " + std::string(names.substr(0, comma)) + "[time = 1][lat = 721][lon = 1152]";
        if (header.find(declared) == std::string_view::npos) return SALT_DECODE_WRONG_GRID;
        names.remove_prefix(std::min(comma + 1, names.size()));
    }
    // And no other, which would shift where each array starts.
    size_t arrays = 0;
    for (size_t i = header.find("[time = 1][lat"); i != std::string_view::npos; i = header.find("[time = 1][lat", i + 1)) ++arrays;
    if (arrays != count) return SALT_DECODE_WRONG_GRID;

    // DAP2 writes each array as its length twice, then big-endian values. The array's time, latitude
    // and longitude follow it, in the same form.
    constexpr size_t timeBytes = 16, mapBytes = 16 + size_t(SALT_ROWS + SALT_COLUMNS) * 8;
    size_t at = found + marker.size();
    std::vector<float> sum(SALT_CELLS, 0.0f);
    double time = 0;
    for (size_t k = 0; k < count; ++k) {
        const size_t timeStart = at + 8 + size_t(SALT_CELLS) * 4;
        if (length < timeStart + timeBytes + mapBytes) return SALT_DECODE_MALFORMED;
        const uint8_t *p = bytes + at;
        if (be32(p) != SALT_CELLS || be32(p + 4) != SALT_CELLS) return SALT_DECODE_WRONG_GRID;
        if (be32(bytes + timeStart) != 1 || be32(bytes + timeStart + 4) != 1) return SALT_DECODE_MALFORMED;

        p += 8;
        for (size_t i = 0; i < SALT_CELLS; ++i, p += 4) {
            const float value = std::bit_cast<float>(be32(p)) * layerInfo(layer).factor;
            // The model's missing value is 1e15. A field with any hole is rejected, not patched.
            if (!std::isfinite(value) || value < 0.0f || value > layerInfo(layer).limit) return SALT_DECODE_BAD_VALUE;
            sum[i] += value;
        }
        const double own = beDouble(bytes + timeStart + 8);
        if (!std::isfinite(own) || (k && own != time)) return SALT_DECODE_MALFORMED;   // parts of one field share its time
        time = own;

        at = timeStart + timeBytes;
        if (!isAxis(bytes + at, SALT_ROWS, -90, 0.25) || !isAxis(bytes + at + 8 + size_t(SALT_ROWS) * 8, SALT_COLUMNS, -180, 0.3125))
            return SALT_DECODE_WRONG_GRID;
        at += mapBytes;
    }
    for (size_t i = 0; i < SALT_CELLS; ++i) {
        const SaltHalf half = static_cast<SaltHalf>(sum[i]);
        std::memcpy(halfOut + i, &half, 2);
    }
    *timeValue = time;
    return SALT_DECODE_OK;
}

float salt_scale_position(SaltLayer layer, float value) {
    const Layer &info = layerInfo(layer);
    if (info.logarithmic)
        return std::clamp(std::log(std::max(value, info.scaleBottom) / info.scaleBottom) / std::log(info.scaleTop / info.scaleBottom), 0.0f, 1.0f);
    const float t = std::clamp((value - info.scaleBottom) / (info.scaleTop - info.scaleBottom), 0.0f, 1.0f);
    return info.linear ? t : std::sqrt(t);
}

float salt_scale_value(SaltLayer layer, float position) {
    const Layer &info = layerInfo(layer);
    if (info.logarithmic) return info.scaleBottom * std::pow(info.scaleTop / info.scaleBottom, position);
    const float t = info.linear ? position : position * position;
    return info.scaleBottom + (info.scaleTop - info.scaleBottom) * t;
}

void salt_color(SaltStyle style, SaltLayer layer, float value, float rgbaOut[4]) {
    constexpr int last = 5;
    float stops[6][4];
    rampStops(style, layer, stops);
    const Layer &info = layerInfo(layer);
    const float along = salt_scale_position(layer, value);
    // A scale that starts partway along its colors fades in over its first twentieth.
    const bool isCut = info.rampBottom < info.scaleBottom;
    const float skipped = isCut ? std::log(info.scaleBottom / info.rampBottom) / std::log(info.scaleTop / info.rampBottom) : 0;
    const float t = (isCut ? skipped + (1 - skipped) * along : along) * last;
    const int i = std::min(int(t), last - 1);
    const float f = t - float(i);
    // A curve through the evenly spaced stops. Straight segments show as contour lines in smooth fields.
    const float *a = stops[i], *b = stops[i + 1], *before = stops[std::max(i - 1, 0)], *after = stops[std::min(i + 2, last)];
    for (int c = 0; c < 4; ++c) {
        const float p = before[c], q = a[c], r = b[c], s = after[c];
        const float value = q + 0.5f * f * (r - p + f * (2 * p - 5 * q + 4 * r - s + f * (3 * (q - r) + s - p)));
        rgbaOut[c] = std::clamp(value, 0.0f, 1.0f);
    }
    if (isCut) rgbaOut[3] *= std::min(along * 20, 1.0f);
}
