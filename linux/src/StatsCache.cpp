#include "StatsCache.h"
#include <QCoreApplication>
#include <QPointer>
#include <QThreadPool>

struct StatsCache::Private {
    FieldStore &store;
    QSet<FieldID> asked;
    std::optional<std::pair<FieldWindow, qsizetype>> last;
    /// Analysis only. Forecast fields are kept apart, so they cannot reach the 30-day numbers.
    QHash<ModelStep, SaltStats> values;
    QHash<FieldID, SaltStats> forecasts;
    int revision = 0;
    /// One at a time, so that movement never waits for these.
    QThreadPool pool;

    static std::optional<SaltStats> compute(const QString &file, float level) {
        const Halves field = FieldStore::read(file);
        if (!field) return {};
        SaltStats stats{};
        salt_stats_above(field.get(), level, &stats);
        return stats;
    }
    void keep(const std::optional<SaltStats> &stats, const FieldID &id) {
        // Not worked out, it is tried again with the next field that arrives.
        if (!stats) { asked.remove(id); return; }
        if (id.run) forecasts[id] = *stats; else values[id.step] = *stats;
        ++revision;
    }
    std::vector<FieldID> stored(const FieldWindow &window) const {
        std::vector<FieldID> all;
        for (ModelStep s = window.oldest(); s <= window.last(); s = s.advanced(1)) {
            if (store.has(window.id(s))) all.push_back(window.id(s));
        }
        return all;
    }
};

StatsCache::StatsCache(FieldStore &store, QObject *parent) : QObject(parent), d(new Private{store, {}, {}, {}, {}, 0, {}}) { d->pool.setMaxThreadCount(1); }
StatsCache::~StatsCache() { d->pool.clear(); }

std::optional<SaltStats> StatsCache::value(const FieldID &id) const {
    if (id.run) {
        const auto it = d->forecasts.constFind(id);
        return it == d->forecasts.cend() ? std::nullopt : std::optional(*it);
    }
    const auto it = d->values.constFind(id.step);
    return it == d->values.cend() ? std::nullopt : std::optional(*it);
}
const QHash<ModelStep, SaltStats> &StatsCache::values() const { return d->values; }
int StatsCache::revision() const { return d->revision; }

void StatsCache::prepare(const FieldWindow &window) {
    const FieldStore *run = window.run ? d->store.forecast(*window.run) : nullptr;
    const auto now = std::pair(window, d->store.available().size() + (run ? run->available().size() : 0));
    if (d->last == now) return;
    d->last = now;
    const float level = species::shareLevel(d->store.species);
    for (const FieldID &id : d->stored(window)) {
        if (d->asked.contains(id)) continue;
        d->asked.insert(id);
        d->pool.start([self = QPointer(this), id, file = d->store.file(id), level] {
            const auto stats = Private::compute(file, level);
            QMetaObject::invokeMethod(qApp, [self, id, stats] { if (self) self->d->keep(stats, id); }, Qt::QueuedConnection);
        });
    }
}

void StatsCache::computeNow(const FieldWindow &window) {
    for (const FieldID &id : d->stored(window)) {
        d->asked.insert(id);
        d->keep(Private::compute(d->store.file(id), species::shareLevel(d->store.species)), id);
    }
}
