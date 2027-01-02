#include "SaltCore.h"

#include <vector>
#include <zlib.h>

// A packed field: "GF16", version and codec as 2 bytes each, the raw length and the CRC-32 of the raw bytes as 4 each,
// all little-endian, then a zlib stream. Codec 1 stores how far each value is from the one its west, north and
// northwest neighbors lead to, as whole numbers on the bits, and puts all the low bytes before all the high ones.

namespace {

constexpr uint32_t magic = 0x36314647, version = 1, codec = 1;
constexpr size_t cells = SALT_CELLS, raw = cells * 2;

void put32(uint8_t *p, uint32_t v) { for (int i = 0; i < 4; ++i) p[i] = uint8_t(v >> (8 * i)); }
uint32_t get32(const uint8_t *p) { return uint32_t(p[0]) | uint32_t(p[1]) << 8 | uint32_t(p[2]) << 16 | uint32_t(p[3]) << 24; }

// A small step either way becomes a small number.
uint16_t fold(uint16_t d) { return uint16_t(uint16_t(d << 1) ^ uint16_t(-(d >> 15))); }
uint16_t unfold(uint16_t z) { return uint16_t((z >> 1) ^ uint16_t(-(z & 1))); }

}  // namespace

uint32_t salt_checksum(const void *bytes, size_t length) {
    return uint32_t(crc32_z(0, static_cast<const Bytef *>(bytes), length));
}

size_t salt_pack(const uint16_t *field, uint8_t *out, size_t capacity) {
    if (capacity <= SALT_PACKED_HEADER) return 0;
    std::vector<uint8_t> planes(raw);
    for (size_t row = 0; row < SALT_ROWS; ++row) {
        const uint16_t *now = field + row * SALT_COLUMNS, *north = row ? now - SALT_COLUMNS : nullptr;
        uint8_t *low = planes.data() + row * SALT_COLUMNS, *high = low + cells;
        uint16_t west = 0;
        for (size_t i = 0; i < SALT_COLUMNS; ++i) {
            const uint16_t step = row ? uint16_t(now[i] - north[i]) : now[i], z = fold(uint16_t(step - west));
            west = step;
            low[i] = uint8_t(z);
            high[i] = uint8_t(z >> 8);
        }
    }
    z_stream stream{};
    // Runs only: on real fields smaller than the usual search at level 6, in a fifth of the time.
    if (deflateInit2(&stream, 6, Z_DEFLATED, 15, 9, Z_RLE) != Z_OK) return 0;
    stream.next_in = planes.data();
    stream.avail_in = uInt(raw);
    stream.next_out = out + SALT_PACKED_HEADER;
    stream.avail_out = uInt(capacity - SALT_PACKED_HEADER);
    const int result = deflate(&stream, Z_FINISH);
    const size_t length = SALT_PACKED_HEADER + stream.total_out;
    deflateEnd(&stream);
    if (result != Z_STREAM_END) return 0;
    put32(out, magic);
    put32(out + 4, version | codec << 16);
    put32(out + 8, uint32_t(raw));
    put32(out + 12, salt_checksum(field, raw));
    return length;
}

bool salt_unpack(const uint8_t *bytes, size_t length, uint16_t *out) {
    if (length <= SALT_PACKED_HEADER || length > 2 * raw) return false;
    if (get32(bytes) != magic || get32(bytes + 4) != (version | codec << 16) || get32(bytes + 8) != raw) return false;
    std::vector<uint8_t> planes(raw);
    z_stream stream{};
    if (inflateInit(&stream) != Z_OK) return false;
    stream.next_in = const_cast<Bytef *>(bytes + SALT_PACKED_HEADER);
    stream.avail_in = uInt(length - SALT_PACKED_HEADER);
    stream.next_out = planes.data();
    stream.avail_out = uInt(raw);
    const int result = inflate(&stream, Z_FINISH);
    const bool isWhole = result == Z_STREAM_END && stream.avail_in == 0 && stream.avail_out == 0;
    inflateEnd(&stream);
    if (!isWhole) return false;
    for (size_t row = 0; row < SALT_ROWS; ++row) {
        const uint8_t *low = planes.data() + row * SALT_COLUMNS, *high = low + cells;
        uint16_t *now = out + row * SALT_COLUMNS;
        const uint16_t *north = row ? now - SALT_COLUMNS : nullptr;
        for (size_t i = 0; i < SALT_COLUMNS; ++i) now[i] = unfold(uint16_t(low[i] | high[i] << 8));
        uint16_t step = 0;
        for (size_t i = 0; i < SALT_COLUMNS; ++i) now[i] = step = uint16_t(step + now[i]);
        if (row) for (size_t i = 0; i < SALT_COLUMNS; ++i) now[i] = uint16_t(now[i] + north[i]);
    }
    return salt_checksum(out, raw) == get32(bytes + 12);
}
