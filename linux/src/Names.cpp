#include "Names.h"
#include <QFile>
#include <algorithm>
#include <cmath>
#include <limits>
#include <numbers>

static constexpr double degrees = std::numbers::pi / 180;

Sight::Sight(QPointF center, double radius, double longitude, double latitude)
    : center(center), radius(radius), lonCos(std::cos(longitude * degrees)), lonSin(std::sin(longitude * degrees)),
      latCos(std::cos(latitude * degrees)), latSin(std::sin(latitude * degrees))
{
}

std::optional<Sight::Seen> Sight::see(const NaturalEvent::Point &p) const
{
    const double x = p.x * lonCos - p.z * lonSin, east = p.z * lonCos + p.x * lonSin;
    const double y = p.y * latCos - east * latSin, z = east * latCos + p.y * latSin;
    const double edge = 1 / distance;
    if (z <= edge) return std::nullopt;
    const double k = radius * std::sqrt(distance * distance - 1) / (distance - z);
    return Seen{{center.x() + x * k, center.y() - y * k}, (z - edge) / (1 - edge)};
}

/// Mostly capitals, spread so that every side of the globe has some. Where two come close, the first one stays.
/// Places are from Natural Earth's populated places, 1:10 million.
static const std::vector<Place> &builtIn()
{
    static const auto places = [] {
        struct Row { const char *name; double latitude, longitude; };
        static constexpr Row rows[] = {
            {"Washington, D.C.", 38.90, -77.01}, {"London", 51.50, -0.12}, {"Tokyo", 35.69, 139.75}, {"Cairo", 30.05, 31.25},
            {"New Delhi", 28.60, 77.20}, {"Brasília", -15.78, -47.92}, {"Canberra", -35.28, 149.13}, {"Cape Town", -33.92, 18.43},
            {"Nairobi", -1.28, 36.81}, {"Mexico City", 19.44, -99.13}, {"Beijing", 39.90, 116.39}, {"Honolulu", 21.30, -157.86},
            {"Salt Lake City", 40.78, -111.93}, {"Buenos Aires", -34.61, -58.43}, {"Moscow", 55.75, 37.61}, {"Jakarta", -6.17, 106.83},
            {"Dakar", 14.72, -17.48}, {"Reykjavík", 64.14, -21.94}, {"Wellington", -41.29, 174.78}, {"Lima", -12.05, -77.05},
            {"Anchorage", 61.21, -149.89}, {"Manila", 14.61, 120.98}, {"Riyadh", 24.63, 46.72}, {"Perth", -31.95, 115.84},
            {"Astana", 51.18, 71.43}, {"Antananarivo", -18.91, 47.51}, {"Papeete", -17.53, -149.57}, {"Abuja", 9.05, 7.49},
            {"Bangkok", 13.75, 100.51}, {"Bogotá", 4.60, -74.09}, {"Suva", -18.13, 178.44}, {"Rome", 41.90, 12.48},
            {"Nuuk", 64.20, -51.73}, {"Port Moresby", -9.46, 147.19}, {"Yakutsk", 62.03, 129.74}, {"Lisbon", 38.72, -9.15},
            {"Punta Arenas", -53.16, -70.94}, {"McMurdo Station", -77.73, 166.87},
        };
        std::vector<Place> all;
        for (const Row &r : rows) all.push_back({QString::fromUtf8(r.name), r.latitude, r.longitude});
        return all;
    }();
    return places;
}

/// The cities of More and of Most, from the file made by tools/cities.py.
static const std::vector<std::vector<Place>> &others()
{
    static const auto groups = [] {
        std::vector<std::vector<Place>> all;
        QFile file(QStringLiteral(":/places/cities.txt"));
        if (!file.open(QFile::ReadOnly)) qWarning("The list of cities is missing");
        for (const QString &group : QString::fromUtf8(file.readAll()).split(QStringLiteral("\n\n"), Qt::SkipEmptyParts)) {
            auto &places = all.emplace_back();
            for (const QString &line : group.split(u'\n', Qt::SkipEmptyParts)) {
                const QStringList parts = line.split(u'\t');
                if (parts.size() != 3) continue;
                bool hasLatitude = false, hasLongitude = false;
                const double latitude = parts[1].toDouble(&hasLatitude), longitude = parts[2].toDouble(&hasLongitude);
                if (hasLatitude && hasLongitude) places.push_back({parts[0], latitude, longitude});
            }
        }
        return all;
    }();
    return groups;
}

std::vector<City> citiesWith(const std::vector<Place> &own, CityDensity density)
{
    std::vector<Place> listed = builtIn();
    if (density == CityDensity::Own) listed.clear();
    if (density == CityDensity::Few) listed.resize(16);
    const size_t groups = density == CityDensity::Many ? 1 : density == CityDensity::Most ? others().size() : 0;
    for (size_t i = 0; i < std::min(groups, others().size()); ++i) listed.insert(listed.end(), others()[i].begin(), others()[i].end());
    std::vector<Place> all = own;
    std::ranges::stable_partition(all, &Place::isHome);
    for (const Place &place : listed)
        if (std::none_of(own.begin(), own.end(), [&](const Place &p) { return p.name == place.name; })) all.push_back(place);
    std::vector<City> cities;
    for (const Place &p : all) cities.push_back({p.name, NaturalEvent::point(p.latitude, p.longitude), p.latitude < 0, p.isHome});
    return cities;
}

bool CityFades::isSettled() const
{
    return std::all_of(marks.begin(), marks.end(), [](const Fade &f) { return f.value == (f.isOn ? 1 : 0); });
}

std::vector<Shown> placeCities(const std::vector<City> &places, const Sight &sight, QPointF center, double radius, const std::vector<double> &widths, double height,
                               const std::vector<Shown> &events, CityFades *fades, std::optional<double> time, double homeHeight)
{
    constexpr double fadeTime = 0.35;
    double step = 1;
    if (fades) {
        fades->marks.resize(places.size());
        const double passed = time && fades->last ? *time - *fades->last : std::numeric_limits<double>::infinity();
        if (passed >= 0 && passed <= 1) step = passed / fadeTime;
        fades->last = time;
    }
    struct Held { QRectF box; double strength; };
    std::vector<Held> held;
    for (const Shown &e : events)
        held.push_back({e.box.united({e.anchor.x() - 8, e.anchor.y() - 8, 16, 16}), e.opacity});
    std::vector<Shown> shown;
    for (size_t i = 0; i < places.size(); ++i) {
        const auto seen = sight.see(places[i].point);
        if (!seen) {
            if (fades) fades->marks[i] = {};
            continue;
        }
        const QPointF anchor = seen->point;
        const double width = widths[i];
        const double reach = (places[i].isHome ? homeDot : cityDot) + 3, tall = places[i].isHome ? homeHeight : height;
        // The name slides from the right of its dot to the left as the globe turns, so it needs no jump to stay inside.
        const double along = (anchor.x() - center.x()) / radius;
        const QRectF box(anchor.x() - width * (along + 1) / 2, places[i].isSouth ? anchor.y() + reach : anchor.y() - reach - tall, width, tall);
        const double x = std::max(std::abs(box.left() - center.x()), std::abs(box.right() - center.x()));
        const double y = std::max(std::abs(box.top() - center.y()), std::abs(box.bottom() - center.y()));
        const QRectF whole = box.united({anchor.x() - 4, anchor.y() - 4, 8, 8});
        double strength = std::min({(radius - 10 - std::hypot(x, y)) / 10, (seen->facing - 0.2) / 0.06, 1.0});
        if (fades) {
            auto &fade = fades->marks[i];
            // A name needs more room to come than to stay, so it does not come and go at the edge of another.
            const double room = fade.isOn ? 6 : 12;
            const QRectF around = whole.adjusted(-room, -room, room, room);
            fade.isOn = strength > 0 && std::none_of(held.begin(), held.end(), [&](const Held &o) { return o.strength > 0 && around.intersects(o.box); });
            fade.box = whole;
            // It waits for a name that is leaving the same spot.
            const bool waits = step < 1 && fade.value < 1 && std::any_of(fades->marks.begin(), fades->marks.end(), [&](const CityFades::Fade &other) {
                return &other != &fade && other.value > 0 && other.box.intersects(whole);
            });
            fade.value = !fade.isOn ? std::max(fade.value - step, 0.0) : waits ? fade.value : std::min(fade.value + step, 1.0);
            if (fade.isOn) held.push_back({whole, 1});
            strength = std::min(strength, fade.value);
        } else {
            for (const Held &other : held) {
                if (strength <= 0) break;
                const double gap = std::max({whole.left() - other.box.right(), other.box.left() - whole.right(),
                                             whole.top() - other.box.bottom(), other.box.top() - whole.bottom()});
                strength = std::min(strength, std::max((gap - 4) / 5, 1 - other.strength * 10));
            }
        }
        if (strength <= 0) continue;
        if (!fades) held.push_back({whole, strength});
        shown.push_back({places[i].name, anchor, box, strength, int(i)});
    }
    return shown;
}

static constexpr double ring = 6;

/// Between two names with their rings. Below 0 they overlap.
static double gap(const QRectF &a, const QRectF &b)
{
    constexpr double reach = 2 * ring + 3;
    return std::max({a.left() - b.right(), b.left() - a.right(), a.top() - b.bottom() - reach, b.top() - a.bottom() - reach});
}

void EventNames::setEvents(std::vector<NaturalEvent> list)
{
    if (list == events) return;
    events = std::move(list);
    wanted.clear();
    isStale = true;
}

std::vector<Shown> EventNames::shown() const
{
    std::vector<Shown> all;
    for (const Label &label : held) all.push_back({label.event.name, label.anchor, label.box, label.opacity * opacity});
    return all;
}

bool EventNames::isSettled() const
{
    return std::all_of(held.begin(), held.end(), [](const Label &label) { return label.alpha == (label.leaving ? 0 : 1); });
}

void EventNames::update(const Moment &moment, double latitude, QPointF center, double radius, std::optional<double> time, double secondsPerDay)
{
    std::optional<double> elapsed;
    if (time) elapsed = std::clamp(*time - last.value_or(*time), 0.0, 0.25);
    last = time;
    if (moment.layers() != layers || isStale) {
        if (moment.layers() != layers) held.clear();
        layers = moment.layers();
        isStale = false;
        wanted.clear();
        for (const NaturalEvent &event : events)
            if (std::any_of(layers.begin(), layers.end(), [&](Species s) { return species::showsEvents(s, event.kind); })) wanted.push_back(&event);
        gone.clear();
        std::erase_if(held, [&](Label &label) {
            for (const NaturalEvent *same : wanted)
                if (same->id == label.event.id && same->name == label.event.name) {
                    label.event = *same;
                    return false;
                }
            return true;
        });
    }
    // A label never shows without the field it explains.
    opacity = moment.isWaiting || !moment.window ? 0 : std::min(moment.saltOpacity, moment.captions);
    if (opacity <= 0) return;

    const auto pair = moment.window->bracket(moment.phase);
    const double now = pair.a.date().toMSecsSinceEpoch() / 1e3 + pair.mix * ModelStep::seconds;
    const Sight sight(center, radius, moment.longitude, latitude);

    std::erase_if(held, [&](Label &label) {
        if (!label.event.isReadable(secondsPerDay)) return true;
        const auto at = spot(label.event, now, sight, center, radius, latitude);
        if (!at) return true;
        label.anchor = at->anchor;
        label.box = at->box;
        label.opacity = at->strength;
        return false;
    });
    // Turning brings labels together. The newer one leaves before they touch.
    for (size_t i = 0; i < held.size(); ++i) {
        Label &label = held[i];
        double room = std::numeric_limits<double>::infinity();
        for (size_t j = 0; j < i; ++j) room = std::min(room, gap(label.box, held[j].box));
        if (room < 10) label.leaving = true;
        label.opacity *= std::clamp(room / 5, 0.0, 1.0);
        if (elapsed) label.alpha = std::clamp(label.alpha + *elapsed / (label.leaving ? -0.3 : 0.6), 0.0, 1.0);
        else label.alpha = label.leaving ? 0 : 1;
    }
    std::erase_if(held, [&](const Label &label) {
        if (!label.leaving || label.alpha != 0) return false;
        gone.push_back(label.event.id);
        return true;
    });
    for (const NaturalEvent *event : wanted) {
        if (held.size() == most && gone.empty()) break;
        if (!event->isReadable(secondsPerDay) || std::any_of(held.begin(), held.end(), [&](const Label &l) { return l.event.id == event->id; })) continue;
        const auto at = spot(*event, now, sight, center, radius, latitude);
        if (!at) {
            std::erase(gone, event->id);
            continue;
        }
        // Neighboring fires often share one name, which is worth saying once.
        if (held.size() >= most || std::find(gone.begin(), gone.end(), event->id) != gone.end()
            || std::any_of(held.begin(), held.end(), [&](const Label &l) { return l.event.name == event->name || gap(l.box, at->box) < 24; }))
            continue;
        held.push_back({*event, elapsed ? 0.0 : 1.0, at->strength, false, at->anchor, at->box});
    }
    for (Label &label : held) label.opacity *= label.alpha;
}

/// Nothing when the event is not reported at that time, is on the far side, or its label would leave the globe.
std::optional<EventNames::Spot> EventNames::spot(const NaturalEvent &event, double now, const Sight &sight, QPointF center, double radius, double latitude) const
{
    const auto reported = event.place(now);
    if (!reported || reported->strength <= 0) return std::nullopt;
    const auto seen = sight.see(reported->point);
    if (!seen) return std::nullopt;
    const QPointF anchor = seen->point;
    const double width = size.width(event.name), height = size.height, reach = ring + 3;
    // The name slides from the right of its place to the left as the globe turns, so it needs no jump to stay inside.
    const double along = (anchor.x() - center.x()) / radius;
    const bool isBelow = event.spans.front().fixes.front().place.y > std::sin(latitude * degrees);
    const QRectF box(anchor.x() - width * (along + 1) / 2, isBelow ? anchor.y() + reach : anchor.y() - reach - height, width, height);
    const double x = std::max(std::abs(box.left() - center.x()), std::abs(box.right() - center.x()));
    const double y = std::max(std::abs(box.top() - center.y()), std::abs(box.bottom() - center.y()));
    const double strength = std::min({reported->strength, (radius - 6 - std::hypot(x, y)) / 16, (seen->facing - 0.1) / 0.1});
    if (strength <= 0) return std::nullopt;
    return Spot{anchor, box, strength};
}
