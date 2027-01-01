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
    int waiting = 0;
    /// One at a time, so that movement never waits for these.
    QThreadPool pool;

    void keep(const std::optional<SaltStats> &stats, const FieldID &id) {
        // A field lost while it was being read is no longer asked for.
        if (!asked.contains(id)) return;
        // Gone or damaged, it is given up here and worked out when it has been downloaded again.
        if (!stats) {
            asked.remove(id);
            last.reset();
            store.recheck(id);
            return;
        }
        if (id.run) forecasts[id] = *stats; else values[id.step] = *stats;
        ++revision;
    }
};

StatsCache::StatsCache(FieldStore &store, QObject *parent) : QObject(parent), d(new Private{store, {}, {}, {}, {}, 0, 0, {}}) { d->pool.setMaxThreadCount(1); }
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

std::optional<SaltStats> StatsCache::compute(const QString &file, Species species) {
    const Halves field = FieldStore::read(file, species);
    if (!field) return {};
    SaltStats stats{};
    salt_stats_above(field.get(), species::shareLevel(species), &stats);
    return stats;
}

void StatsCache::forget(const FieldID &id) {
    d->last.reset();
    if (id.run) d->forecasts.remove(id); else d->values.remove(id.step);
    d->asked.remove(id);
    ++d->revision;
}

void StatsCache::prepare(const FieldWindow &window) {
    const auto now = std::pair(window, d->store.countIn(window));
    if (d->last == now) return;
    d->last = now;
    for (const FieldID &id : d->store.stored(window)) {
        if (d->asked.contains(id)) continue;
        d->asked.insert(id);
        ++d->waiting;
        d->pool.start([self = QPointer(this), id, file = d->store.file(id), species = d->store.species] {
            const auto stats = compute(file, species);
            QMetaObject::invokeMethod(qApp, [self, id, stats] {
                if (!self) return;
                self->d->keep(stats, id);
                if (--self->d->waiting == 0) emit self->finished();
            }, Qt::QueuedConnection);
        });
    }
}

void StatsCache::computeNow(const FieldWindow &window) {
    for (const FieldID &id : d->store.stored(window)) {
        d->asked.insert(id);
        d->keep(compute(d->store.file(id), d->store.species), id);
    }
}
