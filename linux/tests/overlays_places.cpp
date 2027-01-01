// The cases of PlacesTests.swift, and what the item does with them.
#include "Layout.h"
#include "NameArt.h"
#include "Names.h"
#include "PlacesItem.h"
#include <QGuiApplication>
#include <QQuickWindow>
#include <QSet>
#include <QTest>
#include <algorithm>
#include <cmath>

namespace {
/// A screen as the desktop has it: the globe clear of a bar above and below, in text points.
struct Frame {
    Layout layout;
    QPointF center;
    double radius;
    explicit Frame(QSizeF size, const Arrangement &arrangement = {}) : layout(size, {0, 34, size.width(), size.height() - 104}, arrangement), center(layout.center / layout.zoom), radius(layout.radius / layout.zoom) {}
};
const QSizeF sizes[] = {{1280, 800}, {1800, 1169}, {3440, 1440}};

struct Cities {
    Frame globe;
    double latitude;
    NameArt art{13, QFont::DemiBold}, homeArt{15, QFont::Bold, true};
    mutable CityNames names;
    Cities(const Frame &globe, Tilt tilt, const std::vector<Place> &own = {}, CityDensity density = CityDensity::Standard)
        : globe(globe), latitude(Look{.tilt = tilt}.latitude())
    {
        names.cities = citiesWith(own, density);
        for (const City &city : names.cities) names.widths.push_back((city.place.isHome ? homeArt : art).width(city.place.name));
        names.height = art.height();
        names.homeHeight = homeArt.height();
        names.isCrowded = cityDensity::isCrowded(density);
        names.center = globe.center;
        names.radius = globe.radius;
        names.tilt = latitude;
    }
    std::vector<Shown> at(double longitude, const std::vector<Shown> &events = {}, std::optional<double> time = {}) const
    {
        return names.place(longitude, {}, events, time);
    }
};
const Place millcreek{"Millcreek", 40.69, -111.88, true}, ogden{"Ogden", 41.22, -111.97};
NoteSize noteOf(const QString &text, const QString &widest)
{
    const NameArt art(13, QFont::DemiBold, true, true);
    return {art.width(text), art.width(widest), art.height()};
}
const Shown *find(const std::vector<Shown> &all, const QString &name)
{
    const auto it = std::find_if(all.begin(), all.end(), [&](const Shown &s) { return s.name == name; });
    return it == all.end() ? nullptr : &*it;
}
double luminance(const QColor &c)
{
    auto light = [](double v) { return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4); };
    return 0.2126 * light(c.redF()) + 0.7152 * light(c.greenF()) + 0.0722 * light(c.blueF());
}
}

class PlacesTests : public QObject {
    Q_OBJECT
private slots:
    /// From every side and latitude there are a few names, none meet, and all stay on the globe.
    void cityNamesStayApartAndOnTheGlobe()
    {
        for (const QSizeF &size : sizes)
            for (Tilt tilt : {Tilt::Arctic, Tilt::North, Tilt::Equator, Tilt::South, Tilt::Antarctic})
            for (CityDensity density : cityDensity::all()) {
                const Cities cities(Frame(size), tilt, {}, density);
                for (int longitude = 0; longitude < 360; longitude += 3) {
                    const auto all = cities.at(longitude);
                    const QString where = QString("tilt %1 %2 longitude %3 width %4").arg(int(tilt)).arg(cityDensity::raw(density)).arg(longitude).arg(size.width());
                    QVERIFY2(std::count_if(all.begin(), all.end(), [](const Shown &s) { return s.opacity > 0.9; }) >= (density == CityDensity::Few || density == CityDensity::Own ? 0 : 2), qPrintable(where));
                    for (size_t i = 0; i < all.size(); ++i) {
                        // A crowded list leaves no name half faded, away from the edge.
                        const QRectF &box = all[i].box;
                        const QPointF middle = cities.globe.center;
                        const double x = std::max(std::abs(box.left() - middle.x()), std::abs(box.right() - middle.x()));
                        const double y = std::max(std::abs(box.top() - middle.y()), std::abs(box.bottom() - middle.y()));
                        if (cityDensity::isCrowded(density))
                            QVERIFY2(all[i].opacity == 1 || std::hypot(x, y) > cities.globe.radius - 20 || QLineF(all[i].anchor, middle).length() > cities.globe.radius * 0.9,
                                     qPrintable(all[i].name + " half faded at " + where));
                        const QRectF &a = all[i].box;
                        for (const QPointF &corner : {a.topLeft(), a.topRight(), a.bottomLeft(), a.bottomRight()})
                            QVERIFY2(QLineF(corner, cities.globe.center).length() < cities.globe.radius, qPrintable(all[i].name + " at " + where));
                        for (size_t j = i + 1; j < all.size(); ++j)
                            if (all[i].opacity > 0.3 && all[j].opacity > 0.3)
                                QVERIFY2(!a.intersects(all[j].box), qPrintable(all[i].name + " and " + all[j].name + " at " + where));
                    }
                }
            }
    }

    /// Names fade as the globe turns. At the Fast speed a frame turns it by a tenth of a degree.
    void cityNamesNeverBlink_data()
    {
        QTest::addColumn<int>("density");
        for (CityDensity density : {CityDensity::Standard, CityDensity::Many, CityDensity::Most}) QTest::newRow(qPrintable(cityDensity::raw(density))) << int(density);
    }
    void cityNamesNeverBlink()
    {
        QFETCH(int, density);
        const Cities cities(Frame(sizes[1]), Tilt::South, {}, CityDensity(density));
        const double most = cityDensity::isCrowded(CityDensity(density)) ? 0.15 : 0.35;
        QHash<QString, double> before;
        for (int i = 0; i <= 3600; ++i) {
            QHash<QString, double> now;
            for (const Shown &s : cities.at(i / 10.0, {}, i / 60.0)) now[s.name] = s.opacity;
            if (i > 0) {
                QSet<QString> names(before.keyBegin(), before.keyEnd());
                names.unite(QSet<QString>(now.keyBegin(), now.keyEnd()));
                for (const QString &name : names)
                    QVERIFY2(std::abs(before.value(name) - now.value(name)) < most, qPrintable(QString("%1 at %2").arg(name).arg(i / 10.0)));
            }
            before = now;
        }
        QVERIFY(before.size() > 3);
    }

    void moreCitiesAddToTheOnesBefore()
    {
        std::vector<QStringList> lists;
        std::vector<int> seen;
        for (CityDensity density : cityDensity::all()) {
            auto &names = lists.emplace_back();
            for (const City &city : citiesWith({}, density)) names << city.place.name;
            const Cities cities(Frame(sizes[1]), Tilt::South, {}, density);
            int count = 0;
            for (int longitude = 0; longitude < 360; longitude += 30) count += int(cities.at(longitude).size());
            seen.push_back(count);
        }
        for (size_t i = 0; const int size : {0, 16, 38, 199, 561}) QCOMPARE(lists[i++].size(), size);
        for (size_t i = 1; i < lists.size(); ++i) QCOMPARE(lists[i].mid(0, lists[i - 1].size()), lists[i - 1]);
        QCOMPARE(QSet<QString>(lists[4].begin(), lists[4].end()).size(), lists[4].size());
        QVERIFY2(std::is_sorted(seen.begin(), seen.end()) && std::adjacent_find(seen.begin(), seen.end()) == seen.end() && seen[0] == 0,
                 qPrintable(QString("%1 %2 %3 %4 %5").arg(seen[0]).arg(seen[1]).arg(seen[2]).arg(seen[3]).arg(seen[4])));
    }

    /// Every other name gives way to it, a person's own too, and its color reads on every page.
    void homeComesBeforeEveryOtherCity()
    {
        for (CityDensity density : cityDensity::all()) {
            const auto shown = Cities(Frame(sizes[1]), Tilt::North, {{"Murray", 40.67, -111.89}, {"Millcreek", 40.69, -111.88, true}}, density).at(-111);
            QStringList names;
            for (const Shown &s : shown)
                if (s.opacity > 0.9) names << s.name;
            const QString what = cityDensity::raw(density) + ": " + names.join(", ");
            QVERIFY2(names.value(0) == "Millcreek" && !names.contains("Murray") && !names.contains("Salt Lake City") && (names.size() == 1) == (density == CityDensity::Own),
                     qPrintable(what));
        }
        for (Theme theme : {Theme::Night, Theme::Dusk, Theme::Day}) {
            const double a = luminance(Look{.theme = theme}.home()), b = luminance(Look{.theme = theme}.pageColor());
            QVERIFY((std::max(a, b) + 0.05) / (std::min(a, b) + 0.05) >= 4.5);
        }
    }

    /// A home is shown in full at some time in each turn, on every screen and wherever it is, whatever the view was before, also with a long name, large words and a small globe.
    void theViewShowsHome()
    {
        QCOMPARE(look::showing(Tilt::South, 40.69), Tilt::North);
        QCOMPARE(look::showing(Tilt::North, 40.69), Tilt::North);
        QCOMPARE(look::showing(Tilt::South, -33.9), Tilt::South);
        auto all = std::vector<QSizeF>(std::begin(sizes), std::end(sizes));
        all.insert(all.end(), {{1080, 1920}, {1920, 1080}});
        for (const QSizeF &size : all)
            for (int latitude = -90; latitude <= 90; latitude += 5)
                for (Tilt before : {Tilt::Arctic, Tilt::North, Tilt::Equator, Tilt::South, Tilt::Antarctic})
                    for (const Arrangement &arrangement : {Arrangement{}, Arrangement{{}, {}, TextSize::Large}, Arrangement{{}, {}, TextSize::Standard, GlobeSize::Small}}) {
                        const Tilt view = look::showing(before, latitude);
                        const auto shown = Cities(Frame(size, arrangement), view, {{"San Fernando del Valle", double(latitude), 20, true}}, CityDensity::Own).at(20);
                        QVERIFY2(!shown.empty() && shown[0].opacity == 1, qPrintable(QString("%1 %2 %3 %4 %5").arg(size.width()).arg(latitude).arg(int(view))
                                 .arg(int(arrangement.text)).arg(int(arrangement.globe))));
                    }
    }

    /// While they fade too, at 60 and at 120 frames a second and the Normal speed: 360 degrees in 240 seconds.
    void namesThatTakeTurnsNeverCross()
    {
        for (const auto &[density, rate] : {std::pair{CityDensity::Many, 60.0}, {CityDensity::Most, 60.0}, {CityDensity::Most, 120.0}}) {
            const Cities cities(Frame(sizes[1]), Tilt::South, {}, density);
            for (int i = 0; i < int(240 * rate); ++i) {
                auto all = cities.at(i / rate * 1.5, {}, i / rate);
                std::erase_if(all, [](const Shown &s) { return s.opacity <= 0.15; });
                for (size_t a = 0; a < all.size(); ++a)
                    for (size_t b = a + 1; b < all.size(); ++b)
                        QVERIFY2(!all[a].box.intersects(all[b].box), qPrintable(all[a].name + " and " + all[b].name + " " + cityDensity::raw(density)));
            }
        }
    }

    /// A dot is where the shader draws that place, and a reported event has the room it needs.
    void aCityIsWhereItIsAndGivesWayToEvents()
    {
        const Cities cities(Frame(sizes[1]), Tilt::Equator);
        const auto all = cities.at(36.81);
        const Shown *nairobi = find(all, "Nairobi");
        QVERIFY(nairobi);
        QVERIFY(std::abs(nairobi->anchor.x() - cities.globe.center.x()) < 0.1 && nairobi->opacity == 1);
        QVERIFY(!find(cities.at(36.81, {*nairobi}), "Nairobi"));
        QSet<QString> names;
        for (const City &city : citiesWith()) names.insert(city.place.name);
        QCOMPARE(names.size(), qsizetype(citiesWith().size()));
    }

    /// Millcreek is beside Salt Lake City, which gives way to it.
    void yourOwnCityComesFirst()
    {
        for (const std::vector<Place> &own : {std::vector<Place>{}, std::vector<Place>{{"Millcreek", 40.69, -111.88}}}) {
            const auto shown = Cities(Frame(sizes[1]), Tilt::North, own).at(-111);
            auto isNamed = [&](const QString &name) {
                const Shown *city = find(shown, name);
                return city && city->opacity > 0.9;
            };
            QCOMPARE(isNamed("Millcreek"), !own.empty());
            QCOMPARE(isNamed("Salt Lake City"), own.empty());
        }
        QCOMPARE(citiesWith({{"London", 51, 0}}).size(), citiesWith().size());
    }

    void aCityOfYourOwnIsKeptAndRead()
    {
        const std::vector<Place> own{{"Millcreek", 40.69, -111.88}};
        QCOMPARE(places::read(places::saved(own)), own);
        const std::vector<std::tuple<const char *, double, double>> good{
            {"40.69, -111.88", 40.69, -111.88}, {" -33.9 18.4 ", -33.9, 18.4}, {"40.69°, −111.88°", 40.69, -111.88}, {"40.69° N, 111.88° W", 40.69, -111.88},
            {"40.69 N, 111.88 W", 40.69, -111.88}, {"+40.69, -111.88", 40.69, -111.88}, {"(40.69, -111.88)", 40.69, -111.88}, {"40.69; -111.88", 40.69, -111.88},
            {"40.69, –111.88", 40.69, -111.88}, {"40°41′24″ N 111°52′48″ W", 40.69, -111.88}, {"N 40.69 W 111.88", 40.69, -111.88}, {"111.88 W, 40.69 N", 40.69, -111.88},
            {"33.9 south 18.4 east", -33.9, 18.4}, {"40°41.4'N, 111°52.8'W", 40.69, -111.88}};
        for (const auto &[text, latitude, longitude] : good) {
            const auto at = places::coordinates(QString::fromUtf8(text));
            QVERIFY2(at && std::abs(at->first - latitude) < 1e-9 && std::abs(at->second - longitude) < 1e-9, text);
        }
        for (const char *text : {"Millcreek, Utah", "91, 0", "0, 181", "40.69", "", "40.69 N, 111.88", "40.69 N, 111.88 S", "-40.69 S, 111.88 W", "40°75′ N, 111° W"})
            QVERIFY2(!places::coordinates(QString::fromUtf8(text)), text);
        const QVariantList damaged{QVariantMap{{"name", ""}, {"latitude", 1.0}, {"longitude", 1.0}}, QVariantMap{{"name", "Nowhere"}, {"latitude", 95.0}, {"longitude", 1.0}},
                                   QVariantMap{{"name", "Nowhere"}, {"latitude", 5.0}}};
        QVERIFY(places::read(damaged).empty());
    }

    /// The name and its value are one box, which grows away from the dot, and that box is what other names give way to.
    void theValueStandsUnderTheNameAndTakesItsRoom()
    {
        for (const double latitude : {40.69, -33.9}) {
            const Cities cities(Frame(sizes[1]), look::showing(Tilt::South, latitude), {{"Millcreek", latitude, -111.88, true}}, CityDensity::Own);
            const Shown alone = cities.at(-111).at(0);
            cities.names.note = noteOf("0.041", "0.250");
            const Shown both = cities.at(-111).at(0);
            QVERIFY(both.hasNote && !alone.hasNote && both.opacity == 1 && both.box.height() > alone.box.height() + 10);
            QVERIFY(std::abs(latitude > 0 ? both.box.bottom() - alone.box.bottom() : both.box.top() - alone.box.top()) < 1e-9);
            cities.names.note.reset();
            QVERIFY(cities.at(-111).at(0) == alone);
        }
        // A city clear of the name alone gives way to the value.
        for (const bool hasNote : {false, true}) {
            const Cities cities(Frame(sizes[1]), Tilt::Equator, {{"Home", 5, 0, true}, {"Near", 10.1, 0}}, CityDensity::Own);
            if (hasNote) cities.names.note = noteOf("Sea salt 0.041 · Dust 0.012", "Sea salt 0.250 · Dust 1.000");
            const auto shown = cities.at(0);
            const Shown *near = find(shown, "Near");
            QCOMPARE(near && near->opacity > 0.9, !hasNote);
        }
    }

    /// With two layers, large words, small globes and upright screens the value never costs the name its place. Usual names always have room for both.
    void theValueNeverHidesTheName()
    {
        const QString longName = "Wolverhampton Heights and Mount Magnolia";
        QCOMPARE(longName.size(), 40);
        auto all = std::vector<QSizeF>(std::begin(sizes), std::end(sizes));
        all.insert(all.end(), {{1080, 1920}, {1440, 2560}});
        const NoteSize note = noteOf("Sea salt 8.888 · Dust 8.888", "Sea salt 0.250 · Dust 1.000");
        for (const QSizeF &size : all)
            for (const QString &name : {QString("Millcreek"), longName})
                for (int latitude = -90; latitude <= 90; latitude += 5)
                    for (const Arrangement &arrangement : {Arrangement{}, Arrangement{.globe = GlobeSize::Small}, Arrangement{.text = TextSize::Large},
                                                           Arrangement{.text = TextSize::Large, .globe = GlobeSize::Small}}) {
                        const Cities cities(Frame(size, arrangement), look::showing(Tilt::South, latitude), {{name, double(latitude), 20, true}}, CityDensity::Own);
                        const auto alone = cities.at(20);
                        cities.names.note = note;
                        const auto both = cities.at(20);
                        const QString where = QString("%1 %2 %3 %4 %5").arg(name).arg(size.width()).arg(latitude).arg(int(arrangement.text)).arg(int(arrangement.globe));
                        QVERIFY2(alone.empty() || (!both.empty() && both[0].opacity >= alone[0].opacity), qPrintable(where));
                        if (name != longName || arrangement == Arrangement{}) QVERIFY2(!both.empty() && both[0].hasNote, qPrintable(where));
                    }
    }

    /// Seen from the south the value has no room under a northern home. On a visit the city is in the middle, so it has.
    void aVisitShowsTheValueFromAnyView()
    {
        for (Tilt tilt : {Tilt::Arctic, Tilt::North, Tilt::Equator, Tilt::South, Tilt::Antarctic}) {
            const Cities cities(Frame(sizes[1]), tilt, {millcreek});
            cities.names.note = noteOf("0.001", "0.250");
            std::vector<Shown> shown;
            for (const double time : {-2.0, -1.5, -1.0}) shown = cities.names.place(millcreek.longitude, Flight::View{millcreek}, {}, time);
            QVERIFY(shown.at(0).name == "Millcreek" && shown[0].hasNote && shown[0].opacity == 1);
            QVERIFY(cities.names.kept(Flight::View{millcreek})->adjusted(-0.01, -0.01, 0.01, 0.01).contains(shown[0].box));
            // On the way back the name fades where it stands, with its value.
            const Flight::View leaving{.place = millcreek, .share = 0.95, .isLeaving = true, .isMoving = true};
            for (const double time : {-0.98, -0.96}) shown = cities.names.place(millcreek.longitude, leaving, {}, time);
            const Shown *home = find(shown, "Millcreek");
            QVERIFY(home && home->hasNote && home->opacity > 0 && home->opacity < 1);
            QVERIFY(!cities.names.kept(leaving));
        }
    }

    /// The names keep off one another and fade on the whole flight, and the city visited has its name for the whole stay, whatever is beside it.
    void namesHoldOnAFlight_data()
    {
        QTest::addColumn<int>("density");
        QTest::addColumn<bool>("isHome");
        QTest::newRow("home") << int(CityDensity::Standard) << true;
        QTest::newRow("home, more") << int(CityDensity::Many) << true;
        QTest::newRow("home, most") << int(CityDensity::Most) << true;
        QTest::newRow("another") << int(CityDensity::Standard) << false;
        QTest::newRow("another, most") << int(CityDensity::Most) << false;
    }
    void namesHoldOnAFlight()
    {
        QFETCH(int, density);
        QFETCH(bool, isHome);
        const Place place = isHome ? millcreek : ogden;
        const Cities cities(Frame(sizes[1]), Tilt::South, {ogden, millcreek}, CityDensity(density));
        constexpr double rate = 120;
        std::optional<Flight> flight;
        double time = 0;
        QHash<QString, double> before;
        size_t most = 0;
        const auto look = [&](double seconds, const std::function<void(const std::vector<Shown> &)> &check = {}) {
            for (int i = 0; i < int(seconds * rate); ++i, time += 1 / rate) {
                double longitude = -250 - 1.5 * time;
                if (flight) longitude = flight->advance(1 / rate, longitude);
                if (flight && flight->isOver()) flight.reset();
                const auto all = cities.names.place(longitude, flight ? std::optional(flight->view()) : std::nullopt, {}, time);
                QHash<QString, double> now;
                for (const Shown &s : all) now[s.name] = s.opacity;
                QSet<QString> names(before.keyBegin(), before.keyEnd());
                names.unite(QSet<QString>(now.keyBegin(), now.keyEnd()));
                if (time > 0)
                    for (const QString &name : names)
                        QVERIFY2(std::abs(before.value(name) - now.value(name)) < 0.35, qPrintable(QString("%1 at %2").arg(name).arg(time)));
                before = now;
                for (size_t a = 0; a < all.size(); ++a)
                    for (size_t b = a + 1; b < all.size(); ++b)
                        if (all[a].opacity > 0.3 && all[b].opacity > 0.3)
                            QVERIFY2(!all[a].box.intersects(all[b].box), qPrintable(QString("%1 and %2 at %3").arg(all[a].name, all[b].name).arg(time)));
                if (check) check(all);
            }
        };
        look(1);
        flight.emplace(place);
        look(4.5);
        look(19, [&](const std::vector<Shown> &all) {
            const Shown *own = find(all, place.name);
            QVERIFY2(own && own->opacity == 1 && QLineF(own->anchor, cities.globe.center).length() < 0.01, qPrintable(QString::number(time)));
            most = std::max(most, size_t(std::count_if(all.begin(), all.end(), [](const Shown &s) { return s.opacity == 1; })));
        });
        look(8);
        QVERIFY(!flight && (CityDensity(density) != CityDensity::Most || most > 5));
    }

    /// Both lines are drawn within their box, the name over the value.
    void theItemDrawsTheValue()
    {
        Engine engine({std::make_shared<FieldStore>(Species::Salt, QDir::tempPath() + "/geos-none", true)});
        QQuickWindow window;
        window.setColor(Qt::black);
        window.resize(1800, 1169);
        PlacesItem item(window.contentItem());
        item.setSize({1800, 1169});
        ScreenState state;
        state.engine = &engine;
        state.size = {1800, 1169};
        state.free = {0, 34, 1800, 1065};
        state.look.tilt = Tilt::North;
        state.isStill = true;
        state.ownCities = {millcreek};
        state.cities = CityDensity::Own;
        const Layout layout(state.size, state.free);
        state.center = layout.center;
        state.radius = layout.radius;
        state.moment.longitude = -111;
        state.moment.saltOpacity = 1;
        state.moment.window = FieldWindow{*ModelStep::at(QDateTime::fromString("2026-12-31T13:30:00Z", Qt::ISODate)), std::nullopt};
        const auto rows = [&](bool showsValue) {
            state.showsHomeValue = showsValue;
            item.setState(state);
            const QImage image = window.grabWindow();
            QRect ink;
            for (int y = 0; y < image.height(); ++y)
                for (int x = 0; x < image.width(); ++x)
                    if (qGray(image.pixel(x, y)) > 60) ink |= QRect(x, y, 1, 1);
            return ink;
        };
        const QRect alone = rows(false);
        QVERIFY(!alone.isEmpty() && !item.cities().at(0).hasNote);
        const QRect both = rows(true);
        const Shown shown = item.cities().at(0);
        const QRectF box(shown.box.topLeft() * layout.zoom, shown.box.size() * layout.zoom);
        QVERIFY(shown.hasNote && both.top() < alone.top() - 8 && both.bottom() == alone.bottom());
        const QString where = QString("%1 to %2 by %3 to %4").arg(both.left()).arg(both.right()).arg(both.top()).arg(both.bottom());
        QVERIFY2(box.adjusted(-3, -3, 3, 14 * layout.zoom).contains(both), qPrintable(where));
        // A visit that fades takes the names with it.
        state.moment.view = Flight::View{.place = millcreek, .zoom = 1, .opacity = 0};
        QVERIFY(rows(true).isEmpty());
    }

    /// Text and rim must be far apart in lightness in every theme, since either may match the field behind them.
    void namesAreReadableInEveryTheme()
    {
        for (Theme theme : {Theme::Night, Theme::Dusk, Theme::Day}) {
            const double a = luminance(Look{.theme = theme}.ink(1)), b = luminance(Look{.theme = theme}.pageColor());
            QVERIFY((std::max(a, b) + 0.05) / (std::min(a, b) + 0.05) > 7);
        }
        QVERIFY(14 * 0.85 > 11);
    }
};

QTEST_MAIN(PlacesTests)
#include "overlays_places.moc"
