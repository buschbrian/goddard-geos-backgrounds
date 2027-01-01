#include "MotionCache.h"
#include <QCoreApplication>
#include <QPointer>
#include <QSemaphore>
#include <QThreadPool>
#include <algorithm>
#include <atomic>

Halves MotionCache::operator[](const FieldPair &pair) const {
    const auto known = std::ranges::find(ready, pair, &std::pair<FieldPair, Halves>::first);
    return known == ready.end() ? nullptr : known->second;
}

void MotionCache::prepare(const std::vector<FieldPair> &pairs) {
    for (const FieldPair &pair : pairs) {
        if ((*this)[pair] || working.contains(pair)) continue;
        const Halves a = store.field(pair.a), b = store.field(pair.b);
        if (!a || !b) continue;
        working.insert(pair);
        QThreadPool::globalInstance()->start([self = QPointer(this), pair, a, b, layer = species::core(store.species)] {
            const Halves motion = compute(layer, a, b);
            // No longer wanted if the layer left the screen meanwhile.
            QMetaObject::invokeMethod(qApp, [self, pair, motion] { if (self && self->working.remove(pair)) self->keep(pair, motion); }, Qt::QueuedConnection);
        });
    }
}

bool MotionCache::isPreparing(const std::vector<FieldPair> &pairs) const {
    return std::ranges::any_of(pairs, [this](const FieldPair &pair) { return working.contains(pair); });
}

Halves MotionCache::now(const FieldPair &pair) {
    if (const Halves known = (*this)[pair]) return known;
    const Halves a = store.field(pair.a), b = store.field(pair.b);
    if (!a || !b) return nullptr;
    const Halves motion = compute(species::core(store.species), a, b);
    keep(pair, motion);
    return motion;
}

void MotionCache::fill(const std::vector<std::pair<MotionCache *, FieldPair>> &needs) {
    struct Work { MotionCache *cache; FieldPair pair; Halves a, b, motion; };
    std::vector<Work> work;
    for (const auto &[cache, pair] : needs) {
        if ((*cache)[pair]) continue;
        const Halves a = cache->store.field(pair.a), b = cache->store.field(pair.b);
        if (a && b) work.push_back({cache, pair, a, b, {}});
    }
    std::atomic<size_t> next = 0;
    const auto take = [&] {
        for (size_t i; (i = next++) < work.size();) work[i].motion = compute(species::core(work[i].cache->store.species), work[i].a, work[i].b);
    };
    // This thread works too, so nothing here waits for a busy pool.
    QSemaphore done;
    int helpers = 0;
    while (helpers + 1 < int(work.size()) && QThreadPool::globalInstance()->tryStart([&] { take(); done.release(); })) ++helpers;
    take();
    done.acquire(helpers);
    for (const Work &w : work) w.cache->keep(w.pair, w.motion);
}

void MotionCache::clear() {
    ready.clear();
    working.clear();
}

void MotionCache::keep(const FieldPair &pair, const Halves &motion) {
    if ((*this)[pair]) return;
    ready.emplace_back(pair, motion);
    if (ready.size() > 8) ready.pop_front();
}

Halves MotionCache::compute(SaltLayer layer, const Halves &a, const Halves &b) {
    const auto out = std::make_shared<std::vector<uint16_t>>(SALT_MOTION_VALUES);
    salt_motion(layer, a.get(), b.get(), out->data());
    return Halves(out, out->data());
}
