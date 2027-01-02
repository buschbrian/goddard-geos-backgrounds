// Tests the motion estimate. Hides each stored field in turn, rebuilds it from the fields on either side,
// and compares the error with a plain blend. Run with tools/holdout.sh.
#include "SaltCore.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <vector>

using Field = std::vector<uint16_t>;

static float half(uint16_t bits) { __fp16 h; __builtin_memcpy(&h, &bits, 2); return h; }

// Bilinear lookup. Longitude wraps and latitude stops at the poles.
static float sample(const Field &f, int w, int h, int channels, int c, float x, float y) {
    y = std::clamp(y, 0.0f, float(h - 1));
    const int y0 = std::min(int(y), h - 2), fx = int(std::floor(x)), x0 = ((fx % w) + w) % w, x1 = (x0 + 1) % w;
    const float tx = x - fx, ty = y - y0;
    auto at = [&](int i, int j) { return half(f[(size_t(j) * w + i) * channels + c]); };
    return (at(x0, y0) * (1 - tx) + at(x1, y0) * tx) * (1 - ty) + (at(x0, y0 + 1) * (1 - tx) + at(x1, y0 + 1) * tx) * ty;
}

// The shader's sampleField. Soft above 0 works on a logarithm, for rain.
static float soft = 0;
static float salt(const Field &f, float x, float y, float contrast = 0) {
    const int x1 = int(std::floor(x)), y1 = int(std::floor(y));
    auto weights = [contrast](float f, float w[4]) {
        const float g = 1 - f;
        const float sharp[4] = {f * (-0.5f + f * (1 - 0.5f * f)), 1 + f * f * (-2.5f + 1.5f * f), f * (0.5f + f * (2 - 1.5f * f)), f * f * (-0.5f + 0.5f * f)};
        const float soft[4] = {g * g * g / 6, (4 + f * f * (3 * f - 6)) / 6, (4 + g * g * (3 * g - 6)) / 6, f * f * f / 6};
        for (int i = 0; i < 4; ++i) w[i] = sharp[i] + contrast * (sharp[i] - soft[i]);
    };
    float wx[4], wy[4], sum = 0, low = INFINITY, high = 0;
    weights(x - x1, wx);
    weights(y - y1, wy);
    for (int j = 0; j < 4; ++j) {
        const uint16_t *row = &f[size_t(std::clamp(y1 - 1 + j, 0, SALT_ROWS - 1)) * SALT_COLUMNS];
        for (int i = 0; i < 4; ++i) {
            float v = half(row[(x1 - 1 + i + SALT_COLUMNS) % SALT_COLUMNS]);
            if (soft > 0) v = std::log(1 + v / soft);
            sum += wy[j] * wx[i] * v;
            if ((i == 1 || i == 2) && (j == 1 || j == 2)) { low = std::min(low, v); high = std::max(high, v); }
        }
    }
    if (soft > 0) return (std::exp(std::clamp(sum, low, high)) - 1) * soft;
    return std::max(sum, 0.0f);
}
static float move(const Field &m, int c, float x, float y) {
    return sample(m, SALT_MOTION_COLUMNS, SALT_MOTION_ROWS, 2, c, x * 0.5f, y * 0.5f);
}

/// The field's place in time, in steps of three hours, from its file name. -1 if the name is not a time.
static long stepOf(const char *path) {
    const char *name = std::strrchr(path, '/');
    std::tm time{};
    return strptime(name ? name + 1 : path, "%Y%m%d_%H%M", &time) ? long(timegm(&time) / 10800) : -1;
}

int main(int count, char **paths) {
    if (count < 3) { fprintf(stderr, "Usage: holdout VARIABLE FIELDS\n"); return 1; }
    int layerNumber = 0;
    while (layerNumber < SALT_LAYER_COUNT && std::strcmp(paths[1], salt_layer_variable(SaltLayer(layerNumber)))) ++layerNumber;
    if (layerNumber == SALT_LAYER_COUNT) { fprintf(stderr, "No layer uses %s\n", paths[1]); return 1; }
    const SaltLayer layer = SaltLayer(layerNumber);
    if (layer == SALT_LAYER_RAIN) soft = salt_layer_bottom(layer);
    std::vector<Field> fields;
    std::vector<long> steps;
    for (int i = 2; i < count; ++i) {
        Field f(SALT_CELLS);
        const size_t size = SALT_CELLS * 2, length = std::strlen(paths[i]);
        std::vector<uint8_t> bytes(size + 1);
        FILE *file = fopen(paths[i], "rb");
        if (!file) { fprintf(stderr, "Cannot read %s\n", paths[i]); return 1; }
        bytes.resize(fread(bytes.data(), 1, bytes.size(), file));
        fclose(file);
        const bool isPacked = length > 0 && paths[i][length - 1] == 'z';
        if (!isPacked && bytes.size() == size) std::memcpy(f.data(), bytes.data(), size);
        else if (!isPacked || !salt_unpack(bytes.data(), bytes.size(), f.data())) { fprintf(stderr, "Cannot read %s\n", paths[i]); return 1; }
        if (!salt_field_is_valid(layer, f.data())) { fprintf(stderr, "%s is damaged\n", paths[i]); return 1; }
        // Both files of one field are there if the app was stopped while it packed the plain one.
        if (!steps.empty() && steps.back() >= 0 && stepOf(paths[i]) == steps.back()) continue;
        steps.push_back(stepOf(paths[i]));
        if (steps.back() < 0 || (steps.size() > 1 && steps.back() <= steps[steps.size() - 2])) { fprintf(stderr, "%s is out of order\n", paths[i]); return 1; }
        fields.push_back(std::move(f));
    }
    if (fields.size() < 3) { fprintf(stderr, "Needs at least three consecutive fields. Run the app first.\n"); return 1; }

    const size_t cases = fields.size() - 2;
    std::vector<Field> motion(cases, Field(SALT_MOTION_VALUES));
    // Three fields in a row, three hours apart. Anything else is no test.
    auto isWhole = [&](size_t k) { return steps[k + 2] - steps[k] == 2; };
    size_t tested = 0;
    for (size_t k = 0; k < cases; ++k) if (isWhole(k)) ++tested, salt_motion(layer, fields[k].data(), fields[k + 2].data(), motion[k].data());

    if (!tested) { fprintf(stderr, "Needs at least three fields in a row\n"); return 1; }

    double blendTotal = 0, motionTotal = 0;
    size_t better = 0;
    for (size_t k = 0; k < cases; ++k) {
        if (!isWhole(k)) continue;
        const Field &a = fields[k], &truth = fields[k + 1], &b = fields[k + 2], &m = motion[k];
        const Field &before = k >= 2 && steps[k] - steps[k - 2] == 2 ? motion[k - 2] : m, &after = k + 2 < cases && steps[k + 4] - steps[k + 2] == 2 ? motion[k + 2] : m;
        double blendError = 0, motionError = 0, weight = 0;
        for (int y = 80; y <= 640; y += 2) {   // 70S to 70N
            const double area = std::cos((y * 0.25 - 90) * M_PI / 180);
            for (int x = 0; x < SALT_COLUMNS; x += 2) {
                // The shader's curved path and contrast, halfway along.
                float path[2], whole[2];
                for (int c = 0; c < 2; ++c) {
                    whole[c] = move(m, c, x, y);
                    path[c] = 0.5f * whole[c] + 0.0625f * (move(before, c, x, y) - move(after, c, x, y));
                }
                auto scale = [layer](float v) { return salt_scale_position(layer, v); };
                const float real = scale(salt(truth, x, y));
                const float blend = scale(0.5f * (salt(a, x, y) + salt(b, x, y)));
                const float moved = scale(0.5f * (salt(a, x - path[0], y - path[1], 0.2f) +
                                                  salt(b, x + whole[0] - path[0], y + whole[1] - path[1], 0.2f)));
                blendError += area * (blend - real) * (blend - real);
                motionError += area * (moved - real) * (moved - real);
                weight += area;
            }
        }
        blendError = std::sqrt(blendError / weight);
        motionError = std::sqrt(motionError / weight);
        blendTotal += blendError / tested;
        motionTotal += motionError / tested;
        better += motionError < blendError;
    }
    printf("%zu hidden fields, 70S to 70N, root-mean-square error on the 0 to 1 color scale\n", tested);
    printf("%.8s to %.8s, %zu left out beside gaps\n", std::strrchr(paths[2], '/') ? std::strrchr(paths[2], '/') + 1 : paths[2],
           std::strrchr(paths[count - 1], '/') ? std::strrchr(paths[count - 1], '/') + 1 : paths[count - 1], cases - tested);
    printf("Plain blend  %.4f\nWith motion  %.4f  (%.0f%% lower, better in %zu of %zu)\n", blendTotal, motionTotal,
           100 * (1 - motionTotal / blendTotal), better, tested);
}
