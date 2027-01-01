#include "Names.h"
#include <QFile>
#include <algorithm>
#include <cmath>
#include <limits>
#include <numbers>

static constexpr double degrees = std::numbers::pi / 180;

Sight::Sight(QPointF center, double radius, double longitude, double latitude, double zoom)
    : center(center), radius(radius * zoom), lonCos(std::cos(longitude * degrees)), lonSin(std::sin(longitude * degrees)),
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
    for (const Place &p : all) cities.push_back({p, NaturalEvent::point(p.latitude, p.longitude)});
    return cities;
}

bool CityNames::isSettled() const
{
    return settling <= 0 && (!takesTurns || std::all_of(fades.begin(), fades.end(), [](const Fade &f) { return f.value == (f.isOn ? 1 : 0); }));
}

std::optional<size_t> CityNames::visited(const std::optional<Flight::View> &view) const
{
    if (!view || view->isLeaving) return std::nullopt;
    const auto it = std::find_if(cities.begin(), cities.end(), [&](const City &c) { return c.place.isSame(view->place); });
    return it == cities.end() ? std::nullopt : std::optional(size_t(it - cities.begin()));
}

/// The room a name takes. With a value under it, the name and the value are one box for every rule here.
/// Where that box could never show, even with its city in the middle, the name stays and the value goes. It must not take the name with it.
CityNames::Size CityNames::size(size_t i, const std::optional<Flight::View> &view) const
{
    const Place &place = cities[i].place;
    const double alone = place.isHome ? homeHeight : height;
    if (!place.isHome || !note) return {widths[i], alone, false};
    const double width = std::max({widths[i], note->widest, note->width}), tall = alone + note->height;
    // A visit brings its city to the middle, whatever the view was. On the way back the value stays until the name has faded.
    const bool isNear = view && (view->showsPlace() || (view->isLeaving && view->share > 0.5)) && place.isSame(view->place);
    // It is most nearly on the globe with its city straight ahead.
    const auto seen = Sight(center, radius, place.longitude, isNear ? place.latitude : tilt).see(cities[i].point);
    if (!seen) return {widths[i], alone, false};
    const double reach = dot(cities[i]) + 3, top = place.latitude < 0 ? seen->point.y() + reach : seen->point.y() - reach - tall;
    const bool fits = std::hypot(width / 2, std::max(std::abs(top - center.y()), std::abs(top + tall - center.y()))) <= radius - 20;
    return fits ? Size{width, tall, true} : Size{widths[i], alone, false};
}

std::optional<QRectF> CityNames::kept(const std::optional<Flight::View> &view) const
{
    const auto i = visited(view);
    if (!i || !view->showsPlace()) return std::nullopt;
    const Size s = size(*i, view);
    const double reach = dot(cities[*i]) + 3;
    return QRectF(center.x() - s.width / 2, cities[*i].place.latitude < 0 ? center.y() - 8 : center.y() - reach - s.height, s.width, reach + s.height + 8);
}

std::vector<Shown> CityNames::place(double longitude, const std::optional<Flight::View> &view, const std::vector<Shown> &events, std::optional<double> time)
{
    constexpr double fadeTime = 0.35;
    const Sight sight(center, radius, longitude, view ? view->latitude(tilt) : tilt, view ? view->zoom : 1);
    fades.resize(cities.size());
    const double passed = time && last ? *time - *last : std::numeric_limits<double>::infinity();
    const double step = passed < 0 || passed > 1 ? 1 : passed / fadeTime;
    last = time;
    settling = view ? 1 : std::max(settling - passed, 0.0);
    takesTurns = isCrowded || view;
    const auto first = visited(view);
    struct Held { QRectF box; double strength; };
    std::vector<Held> held;
    for (const Shown &e : events)
        held.push_back({e.box.united({e.anchor.x() - 8, e.anchor.y() - 8, 16, 16}), e.opacity});
    std::vector<Shown> shown;
    for (size_t n = 0; n < cities.size(); ++n) {
        const size_t i = !first ? n : n == 0 ? *first : n <= *first ? n - 1 : n;
        const Place &place = cities[i].place;
        Fade &fade = fades[i];
        const auto seen = sight.see(cities[i].point);
        if (!seen) {
            fade = {};
            continue;
        }
        const QPointF anchor = seen->point;
        const auto [width, tall, hasNote] = size(i, view);
        const double reach = dot(cities[i]) + 3;
        // The name slides from the right of its dot to the left as the globe turns, so it needs no jump to stay inside.
        const double along = (anchor.x() - center.x()) / radius;
        const QRectF box(anchor.x() - width * (along + 1) / 2, place.latitude < 0 ? anchor.y() + reach : anchor.y() - reach - tall, width, tall);
        const double x = std::max(std::abs(box.left() - center.x()), std::abs(box.right() - center.x()));
        const double y = std::max(std::abs(box.top() - center.y()), std::abs(box.bottom() - center.y()));
        const QRectF whole = box.united({anchor.x() - 4, anchor.y() - 4, 8, 8});
        double strength = std::min({(radius - 10 - std::hypot(x, y)) / 10, (seen->facing - 0.2) / 0.06, 1.0});
        if (takesTurns) {
            // A name needs more room to come than to stay, so it does not come and go at the edge of another.
            const double room = fade.isOn ? 6 : 12;
            const QRectF around = whole.adjusted(-room, -room, room, room);
            fade.isOn = strength > 0 && (!view || !view->isMoving || (i == first && view->showsPlace()))
                && std::none_of(held.begin(), held.end(), [&](const Held &o) { return o.strength > 0 && around.intersects(o.box); });
            fade.box = whole;
            // It waits for a name that is leaving the same spot.
            const bool waits = step < 1 && fade.value < 1 && std::any_of(fades.begin(), fades.end(), [&](const Fade &other) {
                return &other != &fade && other.value > 0 && other.box.intersects(whole);
            });
            fade.value = !fade.isOn ? std::max(fade.value - step, 0.0) : waits ? fade.value : std::min(fade.value + step, 1.0);
            if (fade.isOn) held.push_back({whole, 1});
            strength = std::min(strength, fade.value);
        } else {
            const double most = strength;
            for (const Held &other : held) {
                if (strength <= 0) break;
                const double gap = std::max({whole.left() - other.box.right(), other.box.left() - whole.right(),
                                             whole.top() - other.box.bottom(), other.box.top() - whole.bottom()});
                strength = std::min(strength, std::max((gap - 4) / 5, 1 - other.strength * 10));
            }
            // Never more than it has near the edge of the globe.
            if (settling > 0) strength = std::min({most, std::max(strength, fade.value - step), fade.value + step});
            fade = {std::max(strength, 0.0), strength > 0, whole};
        }
        if (strength <= 0) continue;
        if (!takesTurns) held.push_back({whole, strength});
        shown.push_back({place.name, anchor, box, strength, int(i), hasNote});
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

void EventNames::update(const Moment &moment, double latitude, QPointF center, double radius, std::optional<double> time, double secondsPerDay,
                        const std::optional<QRectF> &kept)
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
    const auto &view = moment.view;
    const Sight sight(center, radius, moment.longitude, view ? view->latitude(latitude) : latitude, view ? view->zoom : 1);
    // Those that left for a flight or for the city's name may come back after it.
    const bool isMoving = view && view->isMoving;
    const int next = isMoving ? 1 : kept ? 2 : 0;
    if (next != stage) gone.clear();
    stage = next;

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
        if (room < 10 || isMoving || (kept && gap(label.box, *kept) < 10)) label.leaving = true;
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
        if (isMoving || (held.size() == most && gone.empty())) break;
        if (!event->isReadable(secondsPerDay) || std::any_of(held.begin(), held.end(), [&](const Label &l) { return l.event.id == event->id; })) continue;
        const auto at = spot(*event, now, sight, center, radius, latitude);
        if (!at) {
            std::erase(gone, event->id);
            continue;
        }
        // Neighboring fires often share one name, which is worth saying once.
        if (held.size() >= most || (kept && gap(at->box, *kept) < 24) || std::find(gone.begin(), gone.end(), event->id) != gone.end()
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
