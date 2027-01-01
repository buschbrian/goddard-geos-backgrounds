// The drawing cases of EventsTests.swift.
#include "Layout.h"
#include "NameArt.h"
#include "Names.h"
#include "PlacesItem.h"
#include <QGuiApplication>
#include <QTest>
#include <QTimeZone>
#include <algorithm>
#include <cmath>
#include <numbers>
#include <random>

using Kind = NaturalEvent::Kind;

namespace {
const QString at = "2026-12-20T12:00:00Z";
double seconds(const QString &text) { return double(QDateTime::fromString(text, Qt::ISODate).toSecsSinceEpoch()); }
FieldWindow window() { return {*ModelStep::at(QDateTime::fromString("2026-12-31T07:30:00Z", Qt::ISODate)), std::nullopt}; }
double phaseAt(const QString &text)
{
    return (seconds(text) - window().oldest().date().toSecsSinceEpoch()) / double(window().intervals() * ModelStep::seconds);
}
Moment moment(Species species, const QString &when, double longitude, double opacity = 1)
{
    Moment m;
    m.species = species;
    m.phase = phaseAt(when);
    m.window = window();
    m.longitude = longitude;
    m.saltOpacity = opacity;
    return m;
}
struct Report { QString date; double longitude, latitude; };
NaturalEvent reportOf(const QString &id, const QString &name, Kind kind, const std::vector<Report> &reports, double hectares = 6'000)
{
    std::vector<NaturalEvent::Fix> fixes;
    for (const Report &r : reports) fixes.push_back({seconds(r.date), NaturalEvent::point(r.latitude, r.longitude)});
    return {id, name, kind, hectares, NaturalEvent::spansOf(kind, fixes)};
}

/// A 1200 by 1200 screen, as the Swift tests have.
struct Screen {
    Layout layout{{1200, 1200}, {0, 0, 1200, 1200}};
    QPointF center = layout.center / layout.zoom;
    double radius = layout.radius / layout.zoom, latitude;
    NameArt art{14, QFont::DemiBold};
    EventNames names{{[this](const QString &name) { return art.width(name); }, art.height()}};
    Screen(std::vector<NaturalEvent> events, Tilt tilt = Tilt::Equator) : latitude(Look{.tilt = tilt}.latitude()) { names.setEvents(std::move(events)); }
    std::vector<Shown> update(const Moment &m, std::optional<double> time = {}, double secondsPerDay = 8)
    {
        names.update(m, latitude, center, radius, time, secondsPerDay);
        return names.shown();
    }
};
QStringList namesOf(const std::vector<Shown> &all)
{
    QStringList names;
    for (const Shown &s : all) names << s.name;
    return names;
}
std::vector<Shown> visible(std::vector<Shown> all)
{
    std::erase_if(all, [](const Shown &s) { return s.opacity <= 0; });
    return all;
}
}

class EventsTests : public QObject {
    Q_OBJECT
private slots:
    /// The shader's own ray from the camera, from the ring's pixel, lands on the reported place.
    void aRingIsExactlyOnItsPlace()
    {
        constexpr double d = Sight::distance, degrees = std::numbers::pi / 180;
        const std::vector<std::pair<Tilt, std::vector<std::pair<double, double>>>> cases{
            {Tilt::South, {{-10, -165}, {-45, -120}, {30, 170}}}, {Tilt::North, {{40, -165}, {-5, -110}, {60, 150}}}, {Tilt::Arctic, {{80, 20}}}};
        for (const auto &[tilt, places] : cases)
            for (const auto &[latitude, longitude] : places) {
                Screen screen({reportOf("a", "X", Kind::Storm, {{"2026-12-20T07:30:00Z", longitude, latitude}, {"2026-12-20T19:30:00Z", longitude, latitude}})}, tilt);
                const auto shown = screen.update(moment(Species::Salt, "2026-12-20T13:30:00Z", -150));
                QCOMPARE(shown.size(), size_t(1));
                const double px = (shown[0].anchor.x() - screen.center.x()) / screen.radius, py = -(shown[0].anchor.y() - screen.center.y()) / screen.radius;
                double rx = px * d / std::sqrt(d * d - 1), ry = py * d / std::sqrt(d * d - 1), rz = -d;
                const double length = std::sqrt(rx * rx + ry * ry + rz * rz);
                rx /= length, ry /= length, rz /= length;
                const double b = d * rz, t = -b - std::sqrt(std::max(b * b - d * d + 1, 0.0));
                const double nx = rx * t, ny = ry * t, nz = d + rz * t;
                const double cl = std::cos(screen.latitude * degrees), sl = std::sin(screen.latitude * degrees);
                const double gx = nx, gy = ny * cl + nz * sl, gz = nz * cl - ny * sl;
                const double lat = std::asin(std::clamp(gy, -1.0, 1.0)) / degrees, lon = std::atan2(gx, gz) / degrees - 150;
                QVERIFY(std::abs(lat - latitude) < 1e-6 && std::abs(std::remainder(lon - longitude, 360.0)) < 1e-6);
            }
    }

    void theFarSideIsNeverSeen()
    {
        const Sight sight({0, 0}, 100, 30, -14);
        const auto middle = sight.see(NaturalEvent::point(-14, 30));
        QVERIFY(middle && std::hypot(middle->point.x(), middle->point.y()) < 1e-9 && std::abs(middle->facing - 1) < 1e-9);
        QVERIFY(!sight.see(NaturalEvent::point(14, -150)));
        for (int latitude = -90; latitude <= 90; latitude += 3)
            for (int longitude = -180; longitude < 180; longitude += 3) {
                const auto p = NaturalEvent::point(latitude, longitude);
                if (const auto seen = sight.see(p)) {
                    QVERIFY(std::hypot(seen->point.x(), seen->point.y()) <= 100.0001 && seen->facing >= 0 && seen->facing <= 1.0001);
                    QVERIFY(!sight.see({-p.x, -p.y, -p.z}));
                }
            }
    }

    void aNameBelongsToItsLayerAndLeavesWithIt()
    {
        Screen screen({reportOf("s", "Storm", Kind::Storm, {{"2026-12-20T00:00:00Z", 0, 30}, {"2026-12-21T00:00:00Z", 0, 30}}),
                       reportOf("f", "Fire", Kind::Fire, {{"2026-12-20T00:00:00Z", 0, 0}})});
        const std::vector<std::pair<Species, QStringList>> expected{{Species::Salt, {"Storm"}}, {Species::Rain, {"Storm"}}, {Species::Carbon, {"Fire"}},
                                                                    {Species::SulfateNitrate, {}}, {Species::Dust, {}}, {Species::AllAerosols, {"Storm", "Fire"}}};
        for (const auto &[species, names] : expected) {
            const auto shown = screen.update(moment(species, at, 0));
            QCOMPARE(namesOf(shown), names);
            for (const Shown &s : shown) QCOMPARE(s.opacity, 1.0);
        }
        for (const Shown &s : screen.update(moment(Species::AllAerosols, at, 0, 0.25))) QCOMPARE(s.opacity, 0.25);
        QVERIFY(screen.update(moment(Species::AllAerosols, at, 180)).empty());
        // A day passes in 2 seconds at the fastest speed. A storm's track is still long enough to read.
        screen.update(moment(Species::AllAerosols, at, 0));
        QCOMPARE(namesOf(screen.update(moment(Species::AllAerosols, at, 0), {}, 2)), QStringList{"Storm"});
    }

    /// A crowded loop, drawn as the desktop draws it.
    void namesNeverTouchLeaveTheGlobeOrFlicker()
    {
        std::mt19937 random(1);
        std::uniform_real_distribution<double> longitude(-180, 180), latitude(-40, 60);
        std::vector<NaturalEvent> events;
        for (int i = 0; i < 6; ++i) {
            std::vector<Report> track;
            for (int day = 0; day < 17; ++day) track.push_back({QString("2026-12-%1T00:00:00Z").arg(15 + day), double(i * 60 - 180 + day), double(day - 20)});
            events.push_back(reportOf(QString("s%1").arg(i), QString("Tropical Cyclone %1").arg(i), Kind::Storm, track));
        }
        // Storms first, then fires by size, as the feed orders them.
        for (int i = 239; i >= 0; --i) {
            const double x = longitude(random), y = latitude(random);
            events.push_back(reportOf(QString("f%1").arg(i), QString("Wildfire in Place %1").arg(i), Kind::Fire, {{QString("2026-12-%1T19:00:00Z").arg(15 + i % 16), x, y}}, 5'000 + i));
        }
        Screen screen(events, Tilt::South);
        QHash<QString, Shown> before;
        QHash<QString, double> since;
        int came = 0, brief = 0;
        size_t most = 0;
        for (int frame = 0; frame < 14'400; ++frame) {
            const double time = frame / 60.0, phase = time / 240;
            Moment m = moment(Species::AllAerosols, at, -150 - 360 * phase);
            m.phase = phase;
            const auto shown = visible(screen.update(m, time));
            most = std::max(most, shown.size());
            for (size_t i = 0; i < shown.size(); ++i) {
                const Shown &a = shown[i];
                for (const QPointF &corner : {a.box.topLeft(), a.box.topRight(), a.box.bottomLeft(), a.box.bottomRight()})
                    QVERIFY(QLineF(corner, screen.center).length() < screen.radius);
                for (size_t j = 0; j < i; ++j) QVERIFY(!a.box.intersects(shown[j].box));
                if (before.contains(a.name)) {
                    const Shown &last = before[a.name];
                    QVERIFY(std::abs(a.opacity - last.opacity) < 0.08 && QLineF(a.box.topLeft(), last.box.topLeft()).length() < 1.5);
                } else {
                    ++came;
                    since[a.name] = time;
                    QVERIFY2(a.opacity < 0.08, "fades in");
                }
            }
            for (auto it = before.begin(); it != before.end(); ++it)
                if (std::none_of(shown.begin(), shown.end(), [&](const Shown &s) { return s.name == it.key(); })) {
                    QVERIFY2(it->opacity < 0.08, "fades out");
                    if (time - since[it.key()] < 1) ++brief;
                }
            before.clear();
            for (const Shown &s : shown) before[s.name] = s;
        }
        QCOMPARE(most, size_t(EventNames::most));
        QVERIFY(came > 40);
        QVERIFY2(brief < came * 0.1, qPrintable(QString("%1 of %2 stayed for less than a second").arg(brief).arg(came)));
    }

    /// The credit stands where the sources do and keeps to that edge of the screen. Without them it stays, over the short credit.
    void theCreditStaysWhenTheSourcesGo()
    {
        PlacesItem item;

        item.setEvents(std::vector<NaturalEvent>{reportOf("s", "Storm", Kind::Storm, {{"2026-12-20T00:00:00Z", 0, 30}, {"2026-12-21T00:00:00Z", 0, 30}})});
        ScreenState state;
        state.isStill = true;
        state.moment = moment(Species::Salt, at, 0);
        state.size = {1800, 1169};
        state.free = {0, 34, 1800, 1065};
        auto show = [&] {
            const Layout layout(state.size, state.free, state.arrangement);
            state.center = layout.center;
            state.radius = layout.radius;
            item.setState(state);
            return item.credit();
        };
        size_t usual = 0;
        for (bool swapped : {false, true}) {
            state.arrangement.swapped = swapped ? std::set<Row>{Row::Bottom} : std::set<Row>{};
            const Layout layout(state.size, state.free, state.arrangement);
            QCOMPARE(layout.isOnLeft(*layout.sources), !swapped);
            const auto lines = show();
            QVERIFY(!lines.empty());
            usual = lines.size();
            for (const auto &line : lines) {
                QCOMPARE(line.isRight, swapped);
                QCOMPARE(line.at.x(), swapped ? layout.sources->right() : layout.sources->left());
            }
        }
        const auto isOverTheShortCredit = [&](const char *what) {
            const Layout layout(state.size, state.free, state.arrangement);
            const auto lines = show();
            QVERIFY2(lines.size() == 1, what);
            QVERIFY2(lines[0].text.startsWith("Events: ") && std::abs(lines[0].at.y() - (layout.creditLine() - 16)) < 0.6, what);
        };
        state.arrangement.swapped = {};
        state.arrangement.hidden = {Panel::Sources};
        isOverTheShortCredit("without Sources");
        QVERIFY(!item.events().empty());
        state.arrangement.hidden = {};
        state.showsPanels = false;
        isOverTheShortCredit("without panels");
        // An empty globe still has its panels, and the credit where they put it.
        state.moment.isWaiting = true;
        QCOMPARE(show().size(), usual);
    }

    /// A storm reported over the city makes room for its name, and comes back after the visit.
    void eventsMakeRoomForTheCityVisited()
    {
        const Place home{"Millcreek", 40.69, -111.88, true};
        Screen screen({reportOf("1", "A storm", Kind::Storm, {{"2026-12-20T00:00:00Z", -111.5, 41}, {"2026-12-21T00:00:00Z", -111.5, 41}})}, Tilt::South);
        CityNames cities;
        cities.cities = citiesWith({home});
        for (const City &city : cities.cities) cities.widths.push_back(screen.art.width(city.place.name));
        cities.height = cities.homeHeight = screen.art.height();
        cities.center = screen.center;
        cities.radius = screen.radius;
        cities.tilt = screen.latitude;
        Moment m = moment(Species::Salt, at, home.longitude);
        double time = 0;
        const Flight::View still{home}, moving{.place = home, .isMoving = true};
        for (const auto &[view, hasStorm] : std::vector<std::pair<std::optional<Flight::View>, bool>>{{std::nullopt, true}, {still, false}, {std::nullopt, true}, {moving, false}}) {
            m.view = view;
            std::vector<Shown> names;
            for (int i = 0; i < 240; ++i, time += 1 / 60.0) {
                screen.names.update(m, screen.latitude, screen.center, screen.radius, time, 8, cities.kept(view));
                names = cities.place(m.longitude, view, screen.names.shown(), time);
            }
            const auto shown = screen.names.shown();
            QCOMPARE(std::any_of(shown.begin(), shown.end(), [](const Shown &s) { return s.opacity > 0.9; }), hasStorm);
            if (view) QVERIFY(names.at(0).name == "Millcreek" && names[0].opacity == 1);
        }
    }

    /// Two places draw together as they near the edge of the globe.
    void aNameLeavesBeforeItTouchesAnother()
    {
        std::vector<NaturalEvent> events;
        for (int i = 0; i < 2; ++i) {
            const QString name = i ? "B" : "A";
            std::vector<Report> track;
            for (int day = 15; day <= 30; ++day) track.push_back({QString("2026-12-%1T00:00:00Z").arg(day), i * 12.0, 0});
            events.push_back(reportOf(name, "Cyclone " + name, Kind::Storm, track));
        }
        Screen screen(events);
        std::vector<size_t> counts;
        double last = 1;
        for (int frame = 0; frame < 1'200; ++frame) {
            const auto all = screen.update(moment(Species::Rain, at, 6 - frame / 1'200.0 * 75), frame / 60.0);
            const auto shown = visible(all);
            if (shown.size() == 2) QVERIFY(!shown[0].box.intersects(shown[1].box));
            if (frame > 60)
                for (const Shown &s : all)
                    if (s.name == "Cyclone B") {
                        QVERIFY2(last - s.opacity < 0.08, "fades, never cut off");
                        last = s.opacity;
                    }
            if (counts.empty() || counts.back() != shown.size()) counts.push_back(shown.size());
        }
        QVERIFY2(counts.size() >= 3 && counts.size() <= 4 && counts[0] == 0 && counts[1] == 2 && counts[2] == 1, "one leaves once and does not come back");
    }
};

QTEST_MAIN(EventsTests)
#include "overlays_events.moc"
