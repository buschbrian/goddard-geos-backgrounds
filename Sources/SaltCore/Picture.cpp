#include "Layers.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <unordered_map>
#include <vector>
#include <zlib.h>

namespace {

// NASA's color table for IMERG, https://gibs.earthdata.nasa.gov/colormaps/v1.3/GPM_Precipitation_Rate.xml, as read on January 1, 2027.
// Each color is a range of mm per hour. The ranges are the same for rain and for snow: 40 for each factor of ten, from 0.1 up.
constexpr int kRates = 110;
constexpr uint32_t kColors[2][kRates] = {
    // Rain
    {
     0x00764e, 0x00784b, 0x007b48, 0x007e45, 0x008142, 0x00833e, 0x00863a, 0x008936, 0x008c32, 0x008e2e,
     0x009129, 0x009424, 0x00971f, 0x00991a, 0x009c14, 0x009f0f, 0x00a209, 0x00a503, 0x03a700, 0x09aa00,
     0x10ad00, 0x17b000, 0x1eb200, 0x26b500, 0x2db800, 0x35bb00, 0x3dbd00, 0x45c000, 0x4ec300, 0x56c600,
     0x5fc800, 0x68cb00, 0x72ce00, 0x7bd100, 0x85d400, 0x8fd600, 0x99d900, 0xa3dc00, 0xaedf00, 0xb8e100,
     0xc3e400, 0xcfe700, 0xdaea00, 0xe6ec00, 0xefed00, 0xf2e600, 0xf5e000, 0xf7d900, 0xfad200, 0xfdca00,
     0xffc201, 0xffb904, 0xffb006, 0xffa809, 0xffa00c, 0xff980f, 0xff9011, 0xff8814, 0xff8117, 0xff7a1a,
     0xff731c, 0xff6c1f, 0xff6522, 0xff5f25, 0xff5927, 0xff532a, 0xff4d2d, 0xff4730, 0xff4233, 0xff342c,
     0xff2626, 0xff2020, 0xff1a1a, 0xff1313, 0xff0d0d, 0xff0707, 0xff0101, 0xfa0000, 0xf30000, 0xed0000,
     0xe70000, 0xe10000, 0xda0000, 0xd40000, 0xce0000, 0xc80000, 0xc20000, 0xbb0000, 0xb50000, 0xaf0000,
     0xa90000, 0xa20000, 0x9c0000, 0x960000, 0x900000, 0x8a0000, 0x830000, 0x7d0000, 0x770000, 0x710000,
     0x6a0000, 0x640000, 0x5e0000, 0x580000, 0x520000, 0x4b0000, 0x450000, 0x3f0000, 0x390000, 0x330000},
    // Snow
    {
     0xb1faee, 0xaefaef, 0xaaf9ef, 0xa7f8f0, 0xa4f8f1, 0xa1f7f2, 0x9ef6f3, 0x9bf5f4, 0x98f4f4, 0x95f1f3,
     0x92eef2, 0x8febf1, 0x8ce7f0, 0x89e4ef, 0x86e0ee, 0x84dded, 0x81d9ec, 0x7ed5ea, 0x7cd1e9, 0x79cde8,
     0x76c9e6, 0x74c5e5, 0x71c1e4, 0x6fbde2, 0x6db8e1, 0x6ab4df, 0x68b0dd, 0x66abdc, 0x63a7da, 0x61a2d8,
     0x5f9ed7, 0x5d99d5, 0x5b95d3, 0x5990d1, 0x578ccf, 0x5587cd, 0x5383cb, 0x517ec9, 0x4f7ac7, 0x4d75c5,
     0x4f73c4, 0x4d70c5, 0x4c6dc6, 0x4b6ac7, 0x4a66c9, 0x4963ca, 0x485fcb, 0x465ccc, 0x4558cd, 0x4454ce,
     0x4350d0, 0x424cd1, 0x4048d2, 0x3f44d3, 0x3e40d4, 0x3f3dd5, 0x413cd7, 0x433bd8, 0x4539d9, 0x4838da,
     0x4a37db, 0x4d36dc, 0x5035de, 0x5334df, 0x5632e0, 0x5931e1, 0x5c30e2, 0x5f2fe4, 0x632ee5, 0x662de6,
     0x6a2be7, 0x6a25e8, 0x6a1fe8, 0x6b19e9, 0x6d14e9, 0x6f12e5, 0x7010e1, 0x720fdd, 0x740dd9, 0x750cd5,
     0x770bd1, 0x780acc, 0x790ac7, 0x7a0ac1, 0x7a09bc, 0x7b09b7, 0x7b09b2, 0x7b09ac, 0x7a08a7, 0x7a08a2,
     0x79089d, 0x780898, 0x770792, 0x76078d, 0x740788, 0x720683, 0x70067d, 0x6e0678, 0x6c0673, 0x69056e,
     0x660569, 0x630563, 0x5e045d, 0x590456, 0x54044f, 0x4f0448, 0x490342, 0x44033c, 0x3f0336, 0x3a0330},
};

const std::unordered_map<uint32_t, float> &rates() {
    static const auto table = [] {
        std::unordered_map<uint32_t, float> all;
        for (const auto &colors : kColors) {
            // The geometric middle is at most 2.9% from any rate in its range. The last range has no end, so it counts as the least it can be.
            for (int i = 0; i < kRates; ++i) all[colors[i]] = float(0.1 * std::pow(10.0, (i < kRates - 1 ? i + 0.5 : i) / 40.0));
        }
        return all;
    }();
    return table;
}

}  // namespace

bool salt_png_is_whole(const uint8_t *bytes, size_t length) {
    const auto number = [&](size_t at) { return uint32_t(bytes[at]) << 24 | uint32_t(bytes[at + 1]) << 16 | uint32_t(bytes[at + 2]) << 8 | bytes[at + 3]; };
    if (length < 8 || std::memcmp(bytes, "\x89PNG\r\n\x1a\n", 8) != 0) return false;
    std::vector<uint8_t> packed;
    size_t columns = 0, rows = 0;
    bool isEnd = false, isPackedOver = false;
    // Each part is its length, its name, its bytes and their check sum, the name included.
    for (size_t at = 8; !isEnd;) {
        if (length - at < 12 || number(at) > length - at - 12) return false;
        const size_t size = number(at);
        const uint8_t *name = bytes + at + 4, *data = name + 4;
        const auto is = [&](const char *other) { return std::memcmp(name, other, 4) == 0; };
        if (crc32_z(0, name, size + 4) != number(at + 8 + size)) return false;
        if (is("IHDR") != (at == 8)) return false;
        if (is("IHDR")) {
            // 8 bits each of red, green, blue and alpha, and not interlaced, as all of NASA's are.
            if (size != 13 || std::memcmp(data + 8, "\x08\x06\0\0\0", 5) != 0) return false;
            columns = number(at + 8);
            rows = number(at + 12);
        } else if (is("IDAT")) {
            if (isPackedOver) return false;
            packed.insert(packed.end(), data, data + size);
        } else if (is("IEND")) {
            isEnd = true;
        } else {
            // A capital means that a reader must know this part. The picture's own data has no other part in between.
            if (!(name[0] & 0x20)) return false;
            isPackedOver = !packed.empty();
        }
        at += 12 + size;
        if (isEnd && at != length) return false;
    }
    // A row is the number of its filter, 0 to 4, and its pixels. The format packs at most 1032 to 1, so a larger claim is false.
    if (columns > 0x7FFFFFFF || rows > 0x7FFFFFFF) return false;
    const size_t line = 1 + columns * 4, all = line * rows;
    if (all / 1032 > packed.size()) return false;
    std::vector<uint8_t> open(all);
    uLongf made = all;
    uLong used = packed.size();
    // It must come to its own end, with its own check sum, and be neither shorter nor longer than the header says.
    if (uncompress2(open.data(), &made, packed.data(), &used) != Z_OK || made != all || used != packed.size()) return false;
    for (size_t at = 0; at < all; at += line)
        if (open[at] > 4) return false;
    return true;
}

float salt_picture_rate(uint8_t red, uint8_t green, uint8_t blue) {
    const auto found = rates().find(uint32_t(red) << 16 | uint32_t(green) << 8 | blue);
    return found == rates().end() ? -1 : found->second;
}

SaltPictureResult salt_picture_add(const uint8_t *rgba, size_t columns, size_t rows, size_t bytesPerRow, float *sum) {
    // Pixels to a cell, each way. The cells' middles are on the edges of the map, so the first column's cell is half at each end of a row.
    const double across = double(columns) / double(SALT_COLUMNS), down = double(rows) / (SALT_ROWS - 1);
    std::vector<double> line(SALT_COLUMNS);
    std::vector<float> values(columns);
    size_t colored = 0;
    uint32_t last = 0;
    float lastRate = salt_picture_rate(0, 0, 0);
    // Adds the part of a row of pixels that each cell covers, as a share of the cell.
    auto spread = [&] {
        for (size_t x = 0; x < columns; ++x) {
            if (!(values[x] > 0)) continue;
            const double start = double(x) / across + 0.5, end = double(x + 1) / across + 0.5;
            for (size_t cell = size_t(start); double(cell) < end; ++cell)
                line[cell % SALT_COLUMNS] += values[x] * (std::min(end, double(cell + 1)) - std::max(start, double(cell)));
        }
    };
    for (size_t y = 0; y < rows; ++y) {
        bool isEmpty = true;
        for (size_t x = 0; x < columns; ++x) {
            const uint8_t *p = rgba + y * bytesPerRow + x * 4;
            values[x] = 0;
            if (p[3] == 0) continue;
            const uint32_t color = uint32_t(p[0]) << 16 | uint32_t(p[1]) << 8 | p[2];
            if (color != last) (last = color, lastRate = salt_picture_rate(p[0], p[1], p[2]));
            // Not one of NASA's colors, or blended with another.
            if (p[3] != 255 || lastRate < 0) return SALT_PICTURE_OTHER_COLOR;
            values[x] = lastRate;
            isEmpty = false;
            ++colored;
        }
        if (isEmpty) continue;
        std::fill(line.begin(), line.end(), 0.0);
        spread();
        // The picture's first row is the north, and the field's is the south.
        const double low = double(rows - y - 1) / down + 0.5, high = double(rows - y) / down + 0.5;
        for (size_t row = size_t(low); row < SALT_ROWS && double(row) < high; ++row) {
            // The two rows at the poles are half as tall.
            const double whole = row == 0 || row == SALT_ROWS - 1 ? 0.5 : 1, share = (std::min(high, double(row + 1)) - std::max(low, double(row))) / whole;
            for (size_t i = 0; i < SALT_COLUMNS; ++i) sum[row * SALT_COLUMNS + i] += float(line[i] * share);
        }
    }
    return colored ? SALT_PICTURE_OK : SALT_PICTURE_EMPTY;
}

void salt_picture_mean(const float *sum, int count, uint16_t *halfOut) {
    for (size_t i = 0; i < SALT_CELLS; ++i) {
        const SaltHalf half = static_cast<SaltHalf>(sum[i] / float(count));
        std::memcpy(halfOut + i, &half, 2);
    }
}
