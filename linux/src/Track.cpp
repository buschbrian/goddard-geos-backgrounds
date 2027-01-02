#include "Track.h"
#include "NASAFeed.h"
#include <QPointer>
#include <algorithm>

using namespace Qt::StringLiterals;

Track::Track(std::shared_ptr<FieldStore> s, bool forecast)
    : store(std::move(s)), statistics(*store), home(*store), motions(*store), includesForecast(forecast) {
    if (const auto best = store->bestWindow()) shown = complete(*best);
    store->onLoss = [statistics = QPointer(&statistics), home = QPointer(&home)](const FieldID &id) {
        if (statistics) statistics->forget(id);
        if (home) home->forget(id);
    };
}

int Track::missing() const {
    if (!shown) return FieldWindow::count;
    const qsizetype stored = store->available().size();
    if (!counted || counted->window != *shown || counted->stored != stored) counted = Count{*shown, stored, holes(*shown)};
    return counted->missing;
}
int Track::holes(const FieldWindow &window) const {
    return int(std::ranges::count_if(store->missing(window), [this](const ModelStep &s) { return !isGone({s, {}}); }));
}
bool Track::hasEnough(const FieldWindow &window) const {
    const qsizetype have = FieldWindow::count - qsizetype(store->missing(window).size());
    return have >= FieldWindow::count / 2 || have >= store->available().size() - have;
}

/// A new field can fail its check while NASA is still writing it, so three tries come soon. Then 1, 2, 4 hours and so on, to a day.
static constexpr int tries = 3;

/// NASA does not have it: from before its series starts, or refused three times.
bool Track::isGone(const FieldID &id) const {
    const auto refusal = refusals.constFind(id);
    return (seriesStart && id.step < *seriesStart) || (refusal != refusals.cend() && refusal->count >= tries);
}

void Track::load(const FieldWindow &next, const Catalog &catalog, const QDateTime &now) {
    target = next;
    seriesStart = catalog.first;
    checked = now;
    problem.reset();
    counted.reset();
    failed.clear();
    erase_if(refusals, [&](const auto &it) { return it.key().step < next.oldest(); });
    for (const FieldID &id : refusals.keys()) if (!id.run) failed.insert(id.step);
}

void Track::refuse(const FieldID &id, const QDateTime &now) {
    const int count = refusals.value(id).count + 1;
    refusals[id] = {count, now.addSecs(count < tries ? 0 : 3600 * std::min(1 << std::min(count - tries, 5), 24))};
    counted.reset();
}
void Track::arrived(const FieldID &id) {
    refusals.remove(id);
    if (!id.run) failed.remove(id.step);
}
/// A clock set back must not stretch the wait.
bool Track::mayAsk(const FieldID &id, const QDateTime &now) const {
    const auto refusal = refusals.constFind(id);
    return refusal == refusals.cend() || refusal->again <= now || refusal->again > now.addSecs(86'400);
}
std::vector<FieldID> Track::queue(const std::vector<FieldID> &ids, const QDateTime &now) const {
    std::vector<FieldID> asked;
    std::ranges::copy_if(ids, std::back_inserter(asked), [&](const FieldID &id) { return mayAsk(id, now); });
    std::ranges::stable_partition(asked, [&](const FieldID &id) { return !refusals.contains(id); });
    return asked;
}

std::optional<QString> Track::status() const {
    if (!isFilling()) return {};
    return problem ? problem : u"Loading %1, %2 of %3 fields"_s.arg(species::name(species()).toLower()).arg(here()).arg(FieldWindow::count);
}
int Track::here() const {
    const auto &days = target ? target : shown;
    return days ? FieldWindow::count - int(store->missing(*days).size()) : 0;
}
bool Track::isReady() const {
    const auto &days = waiting ? waiting : shown;
    return days && isNearlyWhole(*days);
}

FieldWindow Track::complete(const FieldWindow &window) const {
    return includesForecast ? store->withForecast(window) : FieldWindow{window.newest, {}};
}

bool Track::offer(const FieldWindow &days) {
    const FieldWindow next = complete(days);
    if (next == shown) { waiting.reset(); return false; }
    // Downloads go only to the newest days, so a first load must follow them there or it never ends.
    if (isFilling() && !(shown && next.newest == shown->newest) && (holes(next) > holesAllowed || hasEnough(next))) {
        shown = next;
        waiting.reset();
        return true;
    }
    waiting = isNearlyWhole(next) ? std::optional(next) : std::nullopt;
    return false;
}

void Track::dropForecast() {
    if (shown) shown->run.reset();
    if (waiting) waiting->run.reset();
}

void Track::takePending() {
    if (!includesForecast) dropForecast();
    leaveOther();
    if (!waiting) return;
    shown = std::exchange(waiting, std::nullopt);
    store->prune(shown->oldest());
    store->pruneForecasts(*shown);
}

std::vector<FieldWindow> Track::offered() const {
    std::vector<FieldWindow> all;
    for (const auto &w : {waiting, shown}) if (w) all.push_back({w->newest, {}});
    return all;
}

void Track::show(const FieldWindow &next) {
    shown = next;
    isBeside = true;
    if (waiting && waiting->newest <= next.newest) waiting.reset();
    // Older days stay until the new ones are here.
    if (!isNearlyWhole(next)) return;
    store->prune(next.oldest());
    store->pruneForecasts(next);
}

void Track::leaveOther() {
    if (!isBeside) return;
    isBeside = false;
    if (!isReady()) {
        if (const auto best = store->bestWindow(); best && isNearlyWhole(*best)) shown = best;
    }
    if (shown) shown = complete(*shown);
}

void Track::prepareMotion(double phase, const std::optional<FieldWindow> &shared, const std::optional<GridCell> &cell) {
    const auto &window = shared ? shared : waiting ? waiting : shown;
    if (!window) return;
    statistics.prepare(*window);
    if (cell) home.prepare(*window, *cell);
    const ModelStep a = window->bracket(phase).a;
    std::vector<FieldPair> pairs;
    for (int i = -1; i <= 2; ++i) {
        const ModelStep s = a.advanced(i);
        if (s >= window->oldest() && s < window->last()) pairs.push_back(window->pair(s));
    }
    motions.prepare(pairs);
}
