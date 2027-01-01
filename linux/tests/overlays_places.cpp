// The cases of PlacesTests.swift, and what the item does with them.
#include "Layout.h"
#include "NameArt.h"
#include "Names.h"
#include <QGuiApplication>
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
    explicit Frame(QSizeF size) : layout(size, {0, 34, size.width(), size.height() - 104}), center(layout.center / layout.zoom), radius(layout.radius / layout.zoom) {}
};
const QSizeF sizes[] = {{1280, 800}, {1800, 1169}, {3440, 1440}};

struct Cities {
    Frame globe;
    double latitude;
    NameArt art{13, QFont::Medium};
    std::vector<City> list;
    std::vector<double> widths;
    CityDensity density;
    mutable CityFades fades;
    Cities(const Frame &globe, Tilt tilt, const std::vector<Place> &own = {}, CityDensity density = CityDensity::Standard)
        : globe(globe), latitude(Look{.tilt = tilt}.latitude()), list(citiesWith(own, density)), density(density)
    {
        for (const City &city : list) widths.push_back(art.width(city.name));
    }
    std::vector<Shown> at(double longitude, const std::vector<Shown> &events = {}, std::optional<double> time = {}) const
    {
        return placeCities(list, Sight(globe.center, globe.radius, longitude, latitude), globe.center, globe.radius, widths, art.height(), events,
                           cityDensity::isCrowded(density) ? &fades : nullptr, time);
    }
};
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
                    QVERIFY2(std::count_if(all.begin(), all.end(), [](const Shown &s) { return s.opacity > 0.9; }) >= (density == CityDensity::Few ? 0 : 2), qPrintable(where));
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
            for (const City &city : citiesWith({}, density)) names << city.name;
            const Cities cities(Frame(sizes[1]), Tilt::South, {}, density);
            int count = 0;
            for (int longitude = 0; longitude < 360; longitude += 30) count += int(cities.at(longitude).size());
            seen.push_back(count);
        }
        QCOMPARE(lists[0].size(), 16);
        QCOMPARE(lists[1].size(), 38);
        QCOMPARE(lists[2].size(), 199);
        QCOMPARE(lists[3].size(), 561);
        for (size_t i = 1; i < lists.size(); ++i) QCOMPARE(lists[i].mid(0, lists[i - 1].size()), lists[i - 1]);
        QCOMPARE(QSet<QString>(lists[3].begin(), lists[3].end()).size(), lists[3].size());
        QVERIFY2(std::is_sorted(seen.begin(), seen.end()) && std::adjacent_find(seen.begin(), seen.end()) == seen.end(),
                 qPrintable(QString("%1 %2 %3 %4").arg(seen[0]).arg(seen[1]).arg(seen[2]).arg(seen[3])));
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
        for (const City &city : citiesWith()) names.insert(city.name);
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
