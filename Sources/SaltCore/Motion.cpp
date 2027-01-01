#include "Layers.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <sys/mman.h>
#include <vector>

// Estimates how salt moved between two neighboring fields, from the fields alone.
// Coarse-to-fine Lucas-Kanade on the square-root scale, so faint and bright salt count alike.
namespace {

// Work space goes back to the Mac when an estimate ends. The usual allocator keeps it: tens of MB while two layers play.
template <class T> struct Pages {
    using value_type = T;
    T *allocate(size_t n) {
        void *p = mmap(nullptr, n * sizeof(T), PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
        if (p == MAP_FAILED) throw std::bad_alloc();
        return static_cast<T *>(p);
    }
    void deallocate(T *p, size_t n) { munmap(p, n * sizeof(T)); }
    bool operator==(const Pages &) const { return true; }
};

struct Grid {
    int w, h;
    std::vector<float, Pages<float>> v;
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

// Work space kept from pass to pass. The sums run in the same order as one row at a time, so the result is the same to the last bit.
struct Blur {
    std::vector<float> line, sum;
    Grid across{0, 0};

    // Rows go through several at a time, because each value in a row waits for the one before it.
    template <int N>
    void alongRows(const Grid &in, Grid &out, int y, int radius, float scale) {
        const int w = in.w, tail = 2 * radius + 1;
        float *l = line.data();
        for (int k = 0; k < N; ++k) {
            const float *r = in.row(y + k);
            for (int x = 0; x < radius; ++x) l[x * N + k] = r[w - radius + x];
            for (int x = 0; x < w; ++x) l[(x + radius) * N + k] = r[x];
            for (int x = 0; x <= radius; ++x) l[(x + radius + w) * N + k] = r[x];
        }
        float s[N] = {};
        for (int x = 0; x < tail; ++x) for (int k = 0; k < N; ++k) s[k] += l[x * N + k];
        // The room before each value has been read by the time it is written.
        for (int x = 0; x < w; ++x) {
            float next[N];
            for (int k = 0; k < N; ++k) next[k] = s[k] + (l[(x + tail) * N + k] - l[x * N + k]);
            for (int k = 0; k < N; ++k) { l[x * N + k] = s[k] * scale; s[k] = next[k]; }
        }
        for (int k = 0; k < N; ++k) {
            float *o = out.row(y + k);
            for (int x = 0; x < w; ++x) o[x] = l[x * N + k];
        }
    }

    void box(Grid &g, int radius) {
        const float scale = 1.0f / (2 * radius + 1);
        if (across.w != g.w || across.h != g.h) across = Grid(g.w, g.h);
        line.resize(size_t(g.w + 2 * radius + 1) * 8);
        int y = 0;
        for (; y + 8 <= g.h; y += 8) alongRows<8>(g, across, y, radius, scale);
        for (; y < g.h; ++y) alongRows<1>(g, across, y, radius, scale);
        auto clampRow = [&](int y) { return across.row(std::clamp(y, 0, g.h - 1)); };
        sum.assign(size_t(g.w), 0.0f);
        for (int k = -radius; k <= radius; ++k)
            for (int x = 0; x < g.w; ++x) sum[x] += clampRow(k)[x];
        for (int y = 0; y < g.h; ++y) {
            const float *add = clampRow(y + radius + 1), *drop = clampRow(y - radius);
            float *o = g.row(y), *t = sum.data();
            for (int x = 0; x < g.w; ++x) {
                o[x] = t[x] * scale;
                t[x] += add[x] - drop[x];
            }
        }
    }

    void smooth(Grid &g, int radius) { box(g, radius); box(g, radius); }
};

Grid load(const uint16_t *half, float top) {
    Grid g(SALT_COLUMNS, SALT_ROWS);
    for (size_t i = 0; i < SALT_CELLS; ++i) {
        SaltHalf value;
        std::memcpy(&value, half + i, 2);
        g.v[i] = std::sqrt(std::min(float(value), top) * 2.0f / top);
    }
    return halve(g);
}

/// One row of a grid, each value read from where the movement times a share puts it.
void warp(const Grid &from, const float *u, const float *v, float share, int y, float *out) {
    for (int x = 0; x < from.w; ++x) out[x] = from.at(x + u[x] * share, y + v[x] * share);
}

}  // namespace

void salt_motion(SaltLayer layer, const uint16_t *fieldA, const uint16_t *fieldB, uint16_t *motionOut) {
    constexpr int levels = 4;
    const float top = layerInfo(layer).motionTop;
    Blur blur;
    std::vector<Grid> a{load(fieldA, top)}, b{load(fieldB, top)};
    for (int i = 1; i < levels; ++i) { a.push_back(halve(a.back())); b.push_back(halve(b.back())); }

    // Follow the texture, not salt that thickens or thins in place.
    for (auto *pyramid : {&a, &b})
        for (Grid &g : *pyramid) {
            Grid mean = g;
            blur.smooth(mean, 2);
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
        Grid wa(w, h), wb(w, h), xx(w, h), xy(w, h), yy(w, h), xt(w, h), yt(w, h);
        for (int pass = 0; pass < passes; ++pass) {
            for (int y = 0; y < h; ++y) {
                warp(A, u.row(y), v.row(y), -0.5f, y, wa.row(y));
                warp(B, u.row(y), v.row(y), 0.5f, y, wb.row(y));
            }
            for (int y = 0; y < h; ++y) {
                const int up = std::min(y + 1, h - 1), down = std::max(y - 1, 0);
                const float *a = wa.row(y), *b = wb.row(y), *aUp = wa.row(up), *aDown = wa.row(down), *bUp = wb.row(up), *bDown = wb.row(down);
                float *pxx = xx.row(y), *pxy = xy.row(y), *pyy = yy.row(y), *pxt = xt.row(y), *pyt = yt.row(y);
                auto cell = [&](int l, int x, int r) {
                    const float gx = 0.25f * (a[r] - a[l] + b[r] - b[l]);
                    const float gy = 0.25f * (aUp[x] - aDown[x] + bUp[x] - bDown[x]);
                    const float gt = b[x] - a[x];
                    pxx[x] = gx * gx; pxy[x] = gx * gy; pyy[x] = gy * gy;
                    pxt[x] = gx * gt; pyt[x] = gy * gt;
                };
                cell(w - 1, 0, 1);
#ifdef __clang__
#pragma clang loop vectorize(assume_safety)
#else
#pragma GCC ivdep
#endif
                for (int x = 1; x < w - 1; ++x) cell(x - 1, x, x + 1);
                cell(w - 2, w - 1, 0);
            }
            for (Grid *g : {&xx, &xy, &yy, &xt, &yt}) blur.smooth(*g, window);
            for (size_t i = 0; i < u.v.size(); ++i) {
                // The added constant holds motion near zero where there is no texture to follow.
                const float p = xx.v[i] + 5e-6f, q = yy.v[i] + 5e-6f, det = p * q - xy.v[i] * xy.v[i];
                u.v[i] -= std::clamp((q * xt.v[i] - xy.v[i] * yt.v[i]) / det, -2.0f, 2.0f);
                v.v[i] -= std::clamp((p * yt.v[i] - xy.v[i] * xt.v[i]) / det, -2.0f, 2.0f);
            }
            blur.smooth(u, 3);
            blur.smooth(v, 3);
        }
    }
    static_assert(SALT_MOTION_COLUMNS == SALT_COLUMNS / 2 && SALT_MOTION_ROWS == (SALT_ROWS + 1) / 2);
    for (int y = 0; y < u.h; ++y) {
        // Columns converge at the poles, where a longitude shift stops meaning anything.
        const float latitude = std::abs(y * 0.5f - 90.0f);
        const float keep = std::clamp((86.0f - latitude) / 8.0f, 0.0f, 1.0f);
        for (int x = 0; x < u.w; ++x) {
            const SaltHalf out[2] = {SaltHalf(2 * keep * u.row(y)[x]), SaltHalf(2 * keep * v.row(y)[x])};
            std::memcpy(motionOut + 2 * (size_t(y) * u.w + x), out, 4);
        }
    }
}
