#include "Layers.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <sys/mman.h>
#include <tuple>
#include <vector>

// No step of the loop after this needs another's result.
#ifdef __clang__
#define INDEPENDENT _Pragma("clang loop vectorize(assume_safety)")
#else
#define INDEPENDENT _Pragma("GCC ivdep")
#endif

// Estimates how salt moved between two neighboring fields, from the fields alone.
// Coarse-to-fine Lucas-Kanade on the square-root scale, so faint and bright salt count alike.
namespace {

// Work space goes back to the system when an estimate ends. The usual allocator keeps it: tens of MB while two layers play.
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

// Two running means over 2 * radius + 1 cells, one after the other, across and then down. Rows come from `give` and go to `take` in order,
// and only the few that are still needed are kept, so the work stays in the fastest memory. A row may be taken to where it was given from.
template <int N> class Smoother {
    std::vector<float, Pages<float>> rings[2], sums[2];
    std::vector<float> line, pairs;

    /// The sum of each 2R + 1 neighbors, for `count` values. The last step divides for all four.
    template <int R> static void add(const float *in, float *pair, float *out, int count) {
        for (int x = 0; x < count + 2 * R - 1; ++x) pair[x] = in[x] + in[x + 1];
        for (int x = 0; x < count; ++x) {
            float sum = pair[x] + pair[x + 2];
            if constexpr (R > 2) sum += pair[x + 4];
            if constexpr (R > 3) sum += pair[x + 6];
            out[x] = sum + in[x + 2 * R];
        }
    }

    template <int R> void across(float *row, int w) {
        float *l = line.data();
        std::copy_n(row + w - 2 * R, 2 * R, l);
        std::copy_n(row, w, l + 2 * R);
        std::copy_n(row, 2 * R, l + 2 * R + w);
        // The second reads ahead of where it writes.
        add<R>(l, pairs.data(), l, w + 2 * R);
        add<R>(l, pairs.data(), row, w);
    }

public:
    template <int R, class Give, class Take> void run(int w, int h, Give give, Take take) {
        constexpr int kept = 2 * R + 2;
        constexpr float scale = 1.0f / ((2 * R + 1) * (2 * R + 1) * (2 * R + 1) * (2 * R + 1));
        for (auto &ring : rings) ring.resize(size_t(w) * N * kept);
        for (auto &sum : sums) sum.assign(size_t(w) * N, 0.0f);
        line.resize(size_t(w + 4 * R));
        pairs.resize(size_t(w + 4 * R));
        const auto row = [&](int stage, int y) { return &rings[stage][size_t(std::clamp(y, 0, h - 1) % kept) * w * N]; };
        // The mean down the columns at row y. Latitude stops at the poles.
        const auto down = [&](int stage, int y, float *out, float scale) {
            float *sum = sums[stage].data();
            if (y == 0) {
                for (int k = -R; k <= R; ++k) {
                    const float *add = row(stage, k);
                    for (int x = 0; x < w * N; ++x) sum[x] += add[x];
                }
                for (int x = 0; x < w * N; ++x) out[x] = sum[x] * scale;
            } else {
                const float *add = row(stage, y + R), *drop = row(stage, y - R - 1);
                for (int x = 0; x < w * N; ++x) {
                    sum[x] += add[x] - drop[x];
                    out[x] = sum[x] * scale;
                }
            }
        };
        int given = 0, half = 0;
        std::vector<float> done(size_t(w) * N);
        for (int y = 0; y < h; ++y) {
            for (; half <= std::min(y + R, h - 1); ++half) {
                for (; given <= std::min(half + R, h - 1); ++given) {
                    float *to = row(0, given);
                    give(given, to);
                    for (int n = 0; n < N; ++n) across<R>(to + n * w, w);
                }
                down(0, half, row(1, half), 1);
            }
            down(1, y, done.data(), scale);
            take(y, done.data());
        }
    }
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

/// One row of a grid, each value read from where the movement times a share puts it. The grid has its first column again after its last.
void warp(const Grid &from, const float *u, const float *v, float share, int y, float *out) {
    const int w = from.w - 1, h = from.h;
    constexpr int many = 64;
    for (int start = 0; start < w; start += many) {
        const int count = std::min(many, w - start);
        float tx[many], ty[many], top[2 * many], bottom[2 * many];
        int cell[many];
        for (int i = 0; i < count; ++i) {
            const int x = start + i;
            const float down = std::min(std::max(y + v[x] * share, 0.0f), float(h - 1));
            float along = x + u[x] * share;
            along += along < 0 ? float(w) : 0.0f;
            along -= along >= float(w) ? float(w) : 0.0f;
            const int y0 = std::min(int(down), h - 2), x0 = int(along);
            tx[i] = along - x0;
            ty[i] = down - y0;
            cell[i] = y0 * (w + 1) + x0;
        }
        for (int i = 0; i < count; ++i) {
            const float *a = from.v.data() + cell[i], *b = a + from.w;
            std::memcpy(top + 2 * i, a, 8);
            std::memcpy(bottom + 2 * i, b, 8);
        }
        for (int i = 0; i < count; ++i) {
            const float p = top[2 * i] + (top[2 * i + 1] - top[2 * i]) * tx[i], q = bottom[2 * i] + (bottom[2 * i + 1] - bottom[2 * i]) * tx[i];
            out[start + i] = p + (q - p) * ty[i];
        }
    }
}

}  // namespace

void salt_motion(SaltLayer layer, const uint16_t *fieldA, const uint16_t *fieldB, uint16_t *motionOut) {
    constexpr int levels = 4;
    const float top = layerInfo(layer).motionTop;
    std::vector<Grid> a{load(fieldA, top)}, b{load(fieldB, top)};
    for (int i = 1; i < levels; ++i) { a.push_back(halve(a.back())); b.push_back(halve(b.back())); }

    // Follow the texture, not salt that thickens or thins in place.
    for (int i = 0; i < levels; ++i) {
        const Grid A = std::move(a[i]), B = std::move(b[i]);
        const int w = A.w;
        Grid ta(w + 1, A.h), tb(w + 1, A.h);
        Smoother<2>().run<2>(w, A.h, [&](int y, float *to) {
            std::copy_n(A.row(y), w, to);
            std::copy_n(B.row(y), w, to + w);
        }, [&](int y, const float *mean) {
            for (auto [from, out, m] : {std::tuple(A.row(y), ta.row(y), mean), std::tuple(B.row(y), tb.row(y), mean + w)}) {
                for (int x = 0; x < w; ++x) out[x] = from[x] - m[x];
                out[w] = out[0];
            }
        });
        a[i] = std::move(ta);
        b[i] = std::move(tb);
    }

    Grid u(a.back().w - 1, a.back().h), v = u;
    for (int level = levels - 1; level >= 0; --level) {
        const Grid &A = a[level], &B = b[level];
        const int w = A.w - 1, h = A.h, passes = level ? 8 : 4;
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
        // Three rows of each field, moved halfway toward the other.
        std::vector<float> moved(size_t(w) * 6);
        const auto at = [&](int field, int y) { return &moved[size_t(y % 3 * 2 + field) * w]; };
        Smoother<5> products;
        Smoother<2> movement;
        for (int pass = 0; pass < passes; ++pass) {
            const auto move = [&](int y) {
                warp(A, u.row(y), v.row(y), -0.5f, y, at(0, y));
                warp(B, u.row(y), v.row(y), 0.5f, y, at(1, y));
            };
            const auto give = [&](int y, float *to) {
                if (y == 0) move(0);
                if (y + 1 < h) move(y + 1);
                const int up = std::min(y + 1, h - 1), down = std::max(y - 1, 0);
                const float *a = at(0, y), *b = at(1, y), *aUp = at(0, up), *aDown = at(0, down), *bUp = at(1, up), *bDown = at(1, down);
                float *xx = to, *xy = to + w, *yy = to + 2 * w, *xt = to + 3 * w, *yt = to + 4 * w;
                auto cell = [&](int l, int x, int r) {
                    const float gx = 0.25f * (a[r] - a[l] + b[r] - b[l]);
                    const float gy = 0.25f * (aUp[x] - aDown[x] + bUp[x] - bDown[x]);
                    const float gt = b[x] - a[x];
                    xx[x] = gx * gx; xy[x] = gx * gy; yy[x] = gy * gy;
                    xt[x] = gx * gt; yt[x] = gy * gt;
                };
                cell(w - 1, 0, 1);
                INDEPENDENT
                for (int x = 1; x < w - 1; ++x) cell(x - 1, x, x + 1);
                cell(w - 2, w - 1, 0);
            };
            // Rows still to be read are further on than the one changed here.
            const auto take = [&](int y, const float *sums) {
                const float *xx = sums, *xy = sums + w, *yy = sums + 2 * w, *xt = sums + 3 * w, *yt = sums + 4 * w;
                float *pu = u.row(y), *pv = v.row(y);
                INDEPENDENT
                for (int x = 0; x < w; ++x) {
                    // The added constant holds motion near zero where there is no texture to follow.
                    const float p = xx[x] + 5e-6f, q = yy[x] + 5e-6f, det = p * q - xy[x] * xy[x];
                    pu[x] -= std::clamp((q * xt[x] - xy[x] * yt[x]) / det, -2.0f, 2.0f);
                    pv[x] -= std::clamp((p * yt[x] - xy[x] * xt[x]) / det, -2.0f, 2.0f);
                }
            };
            if (level) products.run<4>(w, h, give, take);
            else products.run<3>(w, h, give, take);
            movement.run<3>(w, h, [&](int y, float *to) {
                std::copy_n(u.row(y), w, to);
                std::copy_n(v.row(y), w, to + w);
            }, [&](int y, const float *mean) {
                std::copy_n(mean, w, u.row(y));
                std::copy_n(mean + w, w, v.row(y));
            });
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
