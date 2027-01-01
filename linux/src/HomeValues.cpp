#include "HomeValues.h"
#include "Layers.hpp"
#include "Track.h"
#include <QCoreApplication>
#include <QPointer>
#include <cstring>

using namespace Qt::StringLiterals;

std::optional<float> HomeCache::read(const QString &file, Species species, GridCell cell) {
    const Halves field = FieldStore::read(file, species);
    if (!field) return {};
    SaltHalf value;
    std::memcpy(&value, field.get() + cell.row * SALT_COLUMNS + cell.column, sizeof value);
    return float(value);
}

std::optional<float> HomeCache::value(const FieldID &id) const {
    if (!store.has(id)) return {};
    if (id.run) {
        const auto it = forecasts.constFind(id);
        return it == forecasts.cend() ? std::nullopt : std::optional(*it);
    }
    const auto it = analysis.constFind(id.step);
    return it == analysis.cend() ? std::nullopt : std::optional(*it);
}

/// Another cell starts again from nothing.
void HomeCache::turnTo(GridCell next) {
    if (cell == next) return;
    cell = next;
    asked.clear();
    last.reset();
    analysis.clear();
    forecasts.clear();
    ++changes;
}

void HomeCache::forget(const FieldID &id) {
    last.reset();
    if (id.run) forecasts.remove(id); else analysis.remove(id.step);
    asked.remove(id);
    ++changes;
}

void HomeCache::prepare(const FieldWindow &window, GridCell next) {
    turnTo(next);
    const auto now = std::pair(window, store.countIn(window));
    if (last == now) return;
    last = now;
    std::vector<std::pair<FieldID, QString>> files;
    for (const FieldID &id : store.stored(window)) if (!asked.contains(id)) files.emplace_back(id, store.file(id));
    if (files.empty()) return;
    for (const auto &[id, file] : files) asked.insert(id);
    pool.start([self = QPointer(this), files, next, species = store.species] {
        Read read;
        for (const auto &[id, file] : files) read.emplace_back(id, HomeCache::read(file, species, next));
        QMetaObject::invokeMethod(qApp, [self, read, next] { if (self) self->keep(read, next); }, Qt::QueuedConnection);
    });
}

void HomeCache::computeNow(const FieldWindow &window, GridCell next) {
    turnTo(next);
    Read all;
    for (const FieldID &id : store.stored(window)) {
        asked.insert(id);
        all.emplace_back(id, read(store.file(id), store.species, next));
    }
    keep(all, next);
}

void HomeCache::keep(const Read &read, GridCell from) {
    if (cell != from) return;
    for (const auto &[id, value] : read) {
        // A field lost while it was being read is no longer asked for.
        if (!asked.contains(id)) continue;
        // Gone or damaged, it is given up here and read when it has been downloaded again.
        if (!value) {
            asked.remove(id);
            last.reset();
            store.recheck(id);
            continue;
        }
        if (id.run) forecasts[id] = *value; else analysis[id.step] = *value;
    }
    ++changes;
    emit arrived();
}

std::optional<HomeNote> homeNote(Engine &engine, const Moment &moment, const Place &home) {
    if (moment.isWaiting || !moment.window) return {};
    const FieldID id = moment.window->shown(moment.phase);
    const GridCell cell = GridCell::of(home);
    const auto layers = moment.layers();

    QStringList now, widest;
    for (const Species s : layers) {
        HomeCache &cache = engine[s].home;
        cache.prepare(*moment.window, cell);
        const auto value = cache.value(id);
        const QString name = layers.size() > 1 ? species::name(s) + u' ' : QString();
        now << name + (value ? species::here(s, *value) + species::shareUnit(s) : u"—"_s);
        widest << name + species::peak(s, species::top(s)) + species::shareUnit(s);
    }
    return HomeNote{now.join(u" · "_s), widest.join(u" · "_s), moment.captions};
}
