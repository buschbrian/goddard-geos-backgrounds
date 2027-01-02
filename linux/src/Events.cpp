#include "Events.h"
#include "NASAFeed.h"
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMap>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>
#include <algorithm>
#include <cmath>
#include <numbers>

using namespace Qt::StringLiterals;
using Kind = NaturalEvent::Kind;

static double dot(const NaturalEvent::Point &a, const NaturalEvent::Point &b) { return a.x * b.x + a.y * b.y + a.z * b.z; }

NaturalEvent::Point NaturalEvent::point(double latitude, double longitude) {
    const double a = latitude * std::numbers::pi / 180, o = longitude * std::numbers::pi / 180;
    return {std::cos(a) * std::sin(o), std::sin(a), std::cos(a) * std::cos(o)};
}

std::optional<NaturalEvent::Seen> NaturalEvent::place(double time) const {
    const auto span = std::ranges::find_if(spans, [&](const Span &s) { return s.start <= time && time <= s.end; });
    if (span == spans.end()) return {};
    const double strength = std::min(std::min(time - span->start, span->end - time) / fade, 1.0);
    const auto next = std::ranges::find_if(span->fixes, [&](const Fix &f) { return f.time > time; });
    const Fix &a = next == span->fixes.begin() ? *next : *std::prev(next);
    if (kind != Kind::Storm || next == span->fixes.end() || next == span->fixes.begin()) return Seen{a.place, strength};
    // On the great circle between the two reports.
    const double t = (time - a.time) / (next->time - a.time);
    const auto mix = [&](double from, double to) { return from * (1 - t) + to * t; };
    const Point p{mix(a.place.x, next->place.x), mix(a.place.y, next->place.y), mix(a.place.z, next->place.z)};
    const double length = std::sqrt(dot(p, p));
    return Seen{{p.x / length, p.y / length, p.z / length}, strength};
}

/// A storm moves along its reports where they are at most a day apart. A fire has a date and a place only,
/// so it is shown on that date.
std::vector<NaturalEvent::Span> NaturalEvent::spansOf(Kind kind, std::vector<Fix> fixes) {
    std::ranges::stable_sort(fixes, {}, &Fix::time);
    std::vector<std::vector<Fix>> groups;
    for (Fix fix : fixes) {
        if (kind != Kind::Storm) fix.time = std::floor(fix.time / day) * day;
        const Fix *last = groups.empty() ? nullptr : &groups.back().back();
        if (last && fix.time == last->time) groups.back().back() = fix;
        // More than 25° in a day is not a storm's movement but a mistake.
        else if (last && fix.time - last->time <= day && (kind != Kind::Storm || dot(fix.place, last->place) > 0.9)) groups.back().push_back(fix);
        else groups.push_back({fix});
    }
    if (kind == Kind::Storm) std::erase_if(groups, [](const auto &g) { return g.size() < 2; });
    std::vector<Span> all;
    for (const auto &g : groups) all.push_back({g.front().time, g.back().time + (kind == Kind::Storm ? 0 : day), g});
    return all;
}

bool species::showsEvents(Species species, Kind kind) {
    switch (species) {
    case Species::Salt: case Species::Vapor: case Species::Rain: return kind == Kind::Storm;
    case Species::Carbon: return kind == Kind::Fire;
    case Species::AllAerosols: return true;
    // Its volcanic part is an average of past years, so an eruption does not explain it.
    case Species::Dust: case Species::SulfateNitrate: return false;
    }
    Q_UNREACHABLE();
}

namespace eventfeed {
/// The loop is 30 days, and its newest field may be a day or two old.
static const auto address = u"https://eonet.gsfc.nasa.gov/api/v3/events?status=all&days=33&category=severeStorms,wildfires"_s;
/// Hectares. GDACS lists fires from 5,000. Smaller ones, often planned burns, are too small to explain a field of 17-mile cells.
static constexpr double smallestFire = 5'000;

/// The source's own name, without the case number that GDACS adds to it.
static QString cleanName(QString name, const QStringList &sources) {
    for (const auto &[code, sign] : {std::pair(u"&#039;"_s, u"'"_s), {u"&#39;"_s, u"'"_s}, {u"&quot;"_s, u"\""_s}, {u"&amp;"_s, u"&"_s}}) name.replace(code, sign);
    for (QChar &c : name) if (c.category() == QChar::Other_Control) c = u' ';
    name = name.trimmed();
    const QString number = name.section(u' ', -1);
    if (!number.isEmpty() && std::ranges::all_of(number, [](QChar c) { return c.isNumber(); })
        && std::ranges::any_of(sources, [&](const QString &s) { return s.endsWith(u"eventid="_s + number); })) {
        name = name.chopped(number.size()).trimmed();
    }
    if (name.size() <= longestName) return name;
    // Ends after a whole place where it can.
    const QString start = name.first(longestName - 1);
    return start.first(start.contains(u',') ? start.lastIndexOf(u',') : start.size()).trimmed() + u'…';
}

static std::optional<NaturalEvent> read(const QJsonObject &item, const QDateTime &now) {
    const QJsonValue id = item[u"id"], title = item[u"title"], categories = item[u"categories"], geometry = item[u"geometry"];
    if (!id.isString() || !title.isString() || !categories.isArray() || !geometry.isArray()) return {};
    std::optional<Kind> kind;
    for (const QJsonValue &tag : categories.toArray()) {
        const QString name = tag[u"id"].toString();
        if (!kind && name == u"severeStorms") kind = Kind::Storm;
        if (!kind && name == u"wildfires") kind = Kind::Fire;
    }
    if (!kind) return {};
    static const QRegularExpression abbreviation(QRegularExpression::anchoredPattern(u"[A-Za-z0-9_]{1,12}"_s));
    QStringList links, sources;
    for (const QJsonValue &source : item[u"sources"].toArray()) {
        links += source[u"url"].toString();
        if (const QString who = source[u"id"].toString(); abbreviation.match(who).hasMatch()) sources += who;
    }
    const QString name = cleanName(title.toString(), links);
    if (name.isEmpty()) return {};

    double hectares = 0;
    std::vector<NaturalEvent::Fix> fixes;
    const QJsonArray reports = geometry.toArray();
    for (qsizetype i = 0; i < std::min<qsizetype>(reports.size(), 1'000); ++i) {
        const QJsonValue g = reports[i], at = g[u"coordinates"];
        const QDateTime date = QDateTime::fromString(g[u"date"].toString(), Qt::ISODate);
        if (g[u"type"].toString() != u"Point" || !at[0].isDouble() || !at[1].isDouble()) continue;
        // A time without a zone is not known well enough.
        if (!date.isValid() || date.timeSpec() == Qt::LocalTime || date > now) continue;
        const double longitude = at[0].toDouble(), latitude = at[1].toDouble();
        if (std::abs(longitude) > 180 || std::abs(latitude) > 90) continue;
        const QString unit = g[u"magnitudeUnit"].toString();
        hectares = std::max(hectares, g[u"magnitudeValue"].toDouble() * (unit == u"hectare" ? 1 : unit == u"acres" ? 0.404686 : 0));
        fixes.push_back({double(date.toMSecsSinceEpoch()) / 1000, NaturalEvent::point(latitude, longitude)});
    }
    auto spans = NaturalEvent::spansOf(*kind, std::move(fixes));
    if (spans.empty() || (*kind == Kind::Fire && hectares < smallestFire)) return {};
    return NaturalEvent{id.toString(), name, *kind, hectares, std::move(spans), std::move(sources)};
}

std::vector<NaturalEvent> decode(const QByteArray &data, const QDateTime &now) {
    const QJsonValue list = data.size() <= largest ? QJsonDocument::fromJson(data)[u"events"] : QJsonValue();
    if (!list.isArray()) throw FeedError(FeedError::BadReply, u"The list of events could not be read"_s);
    QSet<QString> seen;
    std::vector<NaturalEvent> events;
    const QJsonArray entries = list.toArray();
    for (qsizetype i = 0; i < std::min<qsizetype>(entries.size(), 5'000); ++i) {
        // One bad entry must not lose the rest.
        auto event = read(entries[i].toObject(), now);
        if (!event || seen.contains(event->id)) continue;
        seen.insert(event->id);
        events.push_back(std::move(*event));
    }
    if (events.empty()) throw FeedError(FeedError::BadReply, u"The list of events was empty"_s);
    std::ranges::sort(events, {}, [](const NaturalEvent &e) { return std::tuple(e.kind, -e.hectares, e.id); });
    return events;
}

QString credit(const std::vector<const NaturalEvent *> &events, const std::function<bool(const QString &)> &fits) {
    QMap<QString, int> counts;
    for (const NaturalEvent *event : events)
        for (const QString &source : event->sources) ++counts[source];
    QStringList names = counts.keys();
    std::ranges::stable_sort(names, std::greater{}, [&](const QString &name) { return counts.value(name); });
    for (qsizetype shown = std::min<qsizetype>(names.size(), 3); shown > 0; --shown) {
        const qsizetype more = names.size() - shown;
        const QString who = u"Events: "_s + names.first(shown).join(u", "_s) + (more > 0 ? u" and %1 more"_s.arg(more) : QString());
        for (const QString &words : {who + u" via NASA EONET, approximate"_s, who + u", NASA EONET, approximate"_s, who + u" via NASA EONET"_s})
            if (fits(words)) return words;
    }
    return u"Events: NASA EONET reports, approximate"_s;
}

Task<QByteArray> fetch() { return NASAFeed::fetch(address, 60, largest); }
}

struct EventStore::Private {
    EventStore *q;
    QString file;
    Fetch fetch;
    std::vector<NaturalEvent> events;
    std::shared_ptr<Errand> task;

    void keep(std::vector<NaturalEvent> list) {
        if (list == events) return;
        events = std::move(list);
        emit q->changed();
    }
    Task<bool> loop() {
        co_await q->load();
        for (;;) {
            co_await q->refresh();
            co_await sleepFor(3'600);
        }
    }
};

EventStore::EventStore(QString file, Fetch fetch, QObject *parent)
    : QObject(parent), d(new Private{this, std::move(file), std::move(fetch), {}, {}}) {}
EventStore::~EventStore() { if (d->task) d->task->end(); }

QString EventStore::defaultFile() {
    return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + u"/geos-visualization-background/events.json"_s;
}
const std::vector<NaturalEvent> &EventStore::events() const { return d->events; }

void EventStore::run(bool on) {
    if (d->task) d->task->end();
    d->task = on ? Errand::start([this] { return d->loop(); }) : nullptr;
}

Task<void> EventStore::load() {
    if (!d->events.empty()) co_return;
    try {
        d->keep(co_await inBackground([file = d->file] {
            QFile kept(file);
            return eventfeed::decode(kept.open(QIODevice::ReadOnly) ? kept.read(eventfeed::largest + 1) : QByteArray());
        }));
    } catch (const FeedError &) {}
}

/// Four times a day. A failure keeps the last list and is tried again in an hour.
Task<void> EventStore::refresh(QDateTime now) {
    const qint64 age = QFileInfo(d->file).lastModified().secsTo(now);
    if (!d->events.empty() && QFileInfo::exists(d->file) && age >= 0 && age < 6 * 3'600) co_return;
    try {
        const QByteArray data = co_await d->fetch();
        d->keep(co_await inBackground([file = d->file, data] {
            auto events = eventfeed::decode(data);
            QDir().mkpath(QFileInfo(file).path());
            QSaveFile kept(file);
            if (kept.open(QIODevice::WriteOnly) && kept.write(data) == data.size()) kept.commit();
            return events;
        }));
    } catch (const std::exception &) {}
}

bool EventStore::has(const std::vector<Species> &layers, const std::optional<FieldWindow> &window, double secondsPerDay) const {
    if (d->events.empty()) return true;
    if (!window) return false;
    const double start = double(window->oldest().date().toSecsSinceEpoch()), end = double(window->last().date().toSecsSinceEpoch());
    return std::ranges::any_of(d->events, [&](const NaturalEvent &e) {
        return std::ranges::any_of(layers, [&](Species s) { return species::showsEvents(s, e.kind); }) && e.isReadable(secondsPerDay)
            && std::ranges::any_of(e.spans, [&](const NaturalEvent::Span &s) { return s.end > start && s.start < end; });
    });
}
