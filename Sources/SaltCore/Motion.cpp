#include "Layers.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

// Estimates how salt moved between two neighboring fields, from the fields alone.
// Coarse-to-fine Lucas-Kanade on the square-root scale, so faint and bright salt count alike.
namespace {

struct Grid {
    int w, h;
    std::vector<float> v;
    Grid(int w, int h) : w(w), h(h), v(size_t(w) * h) {}
    float *row(int y) { return &v[size_t(y) * w]; }
    const float *row(int y) const { return &v[size_t(y) * w]; }
    // Longitude wraps, latitude stops at the poles.
    float at(float x, float y) const {
        y = std::clamp(y, 0.0f, float(h - 1));
        const int y0 = std::min(int(y), h - 2);
        const float fx = std::floor(x), tx = x - fx, ty = y - y0;
        int x0 = int(fx) % w;
        if (x0 < 0) x0 += w;
        const int x1 = x0 + 1 == w ? 0 : x0 + 1;
        const float *a = row(y0), *b = row(y0 + 1);
        return (a[x0] * (1 - tx) + a[x1] * tx) * (1 - ty) + (b[x0] * (1 - tx) + b[x1] * tx) * ty;
    }
};

Grid halve(const Grid &g) {
    Grid out(g.w / 2, (g.h + 1) / 2);
    for (int y = 0; y < out.h; ++y) {
        const float *a = g.row(std::max(2 * y - 1, 0)), *b = g.row(2 * y), *c = g.row(std::min(2 * y + 1, g.h - 1));
        float *o = out.row(y);
        for (int x = 0; x < out.w; ++x) {
            const int m = 2 * x, l = m == 0 ? g.w - 1 : m - 1, r = m + 1;
            o[x] = (a[l] + 2 * a[m] + a[r] + 2 * (b[l] + 2 * b[m] + b[r]) + c[l] + 2 * c[m] + c[r]) / 16;
        }
    }
    return out;
}

void boxBlur(Grid &g, int radius) {
    const float scale = 1.0f / (2 * radius + 1);
    std::vector<float> line(size_t(g.w + 2 * radius + 1));
    for (int y = 0; y < g.h; ++y) {
        float *r = g.row(y);
        for (int x = 0; x < int(line.size()); ++x) line[x] = r[((x - radius) % g.w + g.w) % g.w];
        float sum = 0;
        for (int k = 0; k <= 2 * radius; ++k) sum += line[k];
        for (int x = 0; x < g.w; ++x) {
            r[x] = sum * scale;
            sum += line[x + 2 * radius + 1] - line[x];
        }
    }
    const Grid in = g;
    std::vector<float> sum(g.w, 0.0f);
    auto clampRow = [&](int y) { return in.row(std::clamp(y, 0, g.h - 1)); };
    for (int k = -radius; k <= radius; ++k)
        for (int x = 0; x < g.w; ++x) sum[x] += clampRow(k)[x];
    for (int y = 0; y < g.h; ++y) {
        const float *add = clampRow(y + radius + 1), *drop = clampRow(y - radius);
        float *o = g.row(y);
        for (int x = 0; x < g.w; ++x) {
            o[x] = sum[x] * scale;
            sum[x] += add[x] - drop[x];
        }
    }
}

void smooth(Grid &g, int radius) { boxBlur(g, radius); boxBlur(g, radius); }

Grid load(const uint16_t *half, float top) {
    Grid g(SALT_COLUMNS, SALT_ROWS);
    for (size_t i = 0; i < SALT_CELLS; ++i) {
        __fp16 value;
        std::memcpy(&value, half + i, 2);
        g.v[i] = std::sqrt(std::min(float(value), top) * 2.0f / top);
    }
    return halve(g);
}

}  // namespace

void salt_motion(SaltLayer layer, const uint16_t *fieldA, const uint16_t *fieldB, uint16_t *motionOut) {
    constexpr int levels = 4;
    const float top = layerInfo(layer).motionTop;
    std::vector<Grid> a{load(fieldA, top)}, b{load(fieldB, top)};
    for (int i = 1; i < levels; ++i) { a.push_back(halve(a.back())); b.push_back(halve(b.back())); }

    // Follow the texture, not salt that thickens or thins in place.
    for (auto *pyramid : {&a, &b})
        for (Grid &g : *pyramid) {
            Grid mean = g;
            smooth(mean, 4);
            for (size_t i = 0; i < g.v.size(); ++i) g.v[i] -= mean.v[i];
        }

    Grid u(a.back().w, a.back().h), v = u;
    for (int level = levels - 1; level >= 0; --level) {
        const Grid &A = a[level], &B = b[level];
        const int w = A.w, h = A.h;
        const int passes = level ? 8 : 4, window = level ? 4 : 3;
        if (u.w != w) {
            Grid nu(w, h), nv(w, h);
            for (int y = 0; y < h; ++y)
                for (int x = 0; x < w; ++x) {
                    nu.row(y)[x] = 2 * u.at(x * 0.5f, y * 0.5f);
                    nv.row(y)[x] = 2 * v.at(x * 0.5f, y * 0.5f);
                }
            u = std::move(nu);
            v = std::move(nv);
        }
        for (int pass = 0; pass < passes; ++pass) {
            Grid wa(w, h), wb(w, h), xx(w, h), xy(w, h), yy(w, h), xt(w, h), yt(w, h);
            for (int y = 0; y < h; ++y)
                for (int x = 0; x < w; ++x) {
                    const float du = u.row(y)[x] * 0.5f, dv = v.row(y)[x] * 0.5f;
                    wa.row(y)[x] = A.at(x - du, y - dv);
                    wb.row(y)[x] = B.at(x + du, y + dv);
                }
            for (int y = 0; y < h; ++y) {
                const int up = std::min(y + 1, h - 1), down = std::max(y - 1, 0);
                for (int x = 0; x < w; ++x) {
                    const int r = x + 1 == w ? 0 : x + 1, l = x == 0 ? w - 1 : x - 1;
                    const float gx = 0.25f * (wa.row(y)[r] - wa.row(y)[l] + wb.row(y)[r] - wb.row(y)[l]);
                    const float gy = 0.25f * (wa.row(up)[x] - wa.row(down)[x] + wb.row(up)[x] - wb.row(down)[x]);
                    const float gt = wb.row(y)[x] - wa.row(y)[x];
                    xx.row(y)[x] = gx * gx; xy.row(y)[x] = gx * gy; yy.row(y)[x] = gy * gy;
                    xt.row(y)[x] = gx * gt; yt.row(y)[x] = gy * gt;
                }
            }
            for (Grid *g : {&xx, &xy, &yy, &xt, &yt}) smooth(*g, window);
            for (size_t i = 0; i < u.v.size(); ++i) {
                // The added constant holds motion near zero where there is no texture to follow.
                const float p = xx.v[i] + 2e-5f, q = yy.v[i] + 2e-5f, det = p * q - xy.v[i] * xy.v[i];
                u.v[i] -= std::clamp((q * xt.v[i] - xy.v[i] * yt.v[i]) / det, -2.0f, 2.0f);
                v.v[i] -= std::clamp((p * yt.v[i] - xy.v[i] * xt.v[i]) / det, -2.0f, 2.0f);
            }
            smooth(u, 3);
            smooth(v, 3);
        }
    }
    static_assert(SALT_MOTION_COLUMNS == SALT_COLUMNS / 2 && SALT_MOTION_ROWS == (SALT_ROWS + 1) / 2);
    for (int y = 0; y < u.h; ++y) {
        // Columns converge at the poles, where a longitude shift stops meaning anything.
        const float latitude = std::abs(y * 0.5f - 90.0f);
        const float keep = std::clamp((86.0f - latitude) / 8.0f, 0.0f, 1.0f);
        for (int x = 0; x < u.w; ++x) {
            const __fp16 out[2] = {__fp16(2 * keep * u.row(y)[x]), __fp16(2 * keep * v.row(y)[x])};
            std::memcpy(motionOut + 2 * (size_t(y) * u.w + x), out, 4);
        }
    }
}
