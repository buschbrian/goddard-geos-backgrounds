#include "Events.h"
#include "NASAFeed.h"
#include "data_help.h"
#include <cmath>
#include <numbers>

struct Report { QString date; double longitude, latitude; };
/// One entry as EONET sends it.
static QString entry(const QString &id, const QString &title, const QString &category, const std::vector<Report> &reports, double hectares = 6'000, const QString &source = u"https://example.org/"_s, const QString &from = u"x"_s) {
    QStringList geometry;
    for (const Report &r : reports) {
        geometry += uR"({"magnitudeValue": %1, "magnitudeUnit": "hectare", "date": "%2", "type": "Point", "coordinates": [%3, %4]})"_s.arg(hectares).arg(r.date).arg(r.longitude).arg(r.latitude);
    }
    return uR"({"id": "%1", "title": "%2", "categories": [{"id": "%3", "title": "x"}], "sources": [{"id": "%6", "url": "%4"}], "geometry": [%5]})"_s.arg(id, title, category, source, geometry.join(u','), from);
}
static QByteArray list(const QStringList &entries) { return (u"{\"events\": ["_s + entries.join(u',') + u"]}"_s).toUtf8(); }
static std::vector<NaturalEvent> read(const QStringList &entries) { return eventfeed::decode(list(entries), at(u"2026-12-31T20:00:00Z"_s)); }
static QStringList ids(const std::vector<NaturalEvent> &events) {
    QStringList all;
    for (const NaturalEvent &e : events) all += e.id;
    return all;
}
static double seconds(const QString &text) { return double(at(text).toSecsSinceEpoch()); }

class DataEvents : public QObject {
    Q_OBJECT
private slots:
    void anEventIsShownOnlyWhenItWasReported() {
        const auto events = read({
            entry(u"storm"_s, u"Tropical Cyclone A"_s, u"severeStorms"_s, {{u"2026-12-20T00:00:00Z"_s, 10, 0}, {u"2026-12-20T12:00:00Z"_s, 14, 0}, {u"2026-12-22T00:00:00Z"_s, 20, 0}, {u"2026-12-22T06:00:00Z"_s, 22, 0}}),
            entry(u"fire"_s, u"Wildfire in B"_s, u"wildfires"_s, {{u"2026-12-20T19:00:00Z"_s, 30, 5}}),
            entry(u"once"_s, u"Tropical Cyclone C"_s, u"severeStorms"_s, {{u"2026-12-20T00:00:00Z"_s, 10, 0}}),
            entry(u"leap"_s, u"Tropical Cyclone D"_s, u"severeStorms"_s, {{u"2026-12-20T00:00:00Z"_s, 10, 0}, {u"2026-12-20T06:00:00Z"_s, 90, 0}}),
        });
        // One report has no track, and no storm crosses 80° in 6 hours.
        QCOMPARE(ids(events), (QStringList{u"storm"_s, u"fire"_s}));
        const auto longitude = [](const NaturalEvent &e, const QString &time) -> std::optional<double> {
            const auto seen = e.place(seconds(time));
            return seen ? std::optional(std::atan2(seen->point.x, seen->point.z) * 180 / std::numbers::pi) : std::nullopt;
        };
        QVERIFY(std::abs(*longitude(events[0], u"2026-12-20T06:00:00Z"_s) - 12) < 0.01);
        QVERIFY(!longitude(events[0], u"2026-12-19T23:59:00Z"_s));
        QVERIFY2(!longitude(events[0], u"2026-12-20T12:01:00Z"_s), "36 hours without a report");
        QVERIFY(std::abs(*longitude(events[0], u"2026-12-22T05:59:59Z"_s) - 22) < 0.01);
        QVERIFY(!longitude(events[0], u"2026-12-22T06:01:00Z"_s));
        QVERIFY(!longitude(events[1], u"2026-12-19T23:59:00Z"_s) && !longitude(events[1], u"2026-12-21T00:01:00Z"_s));
        QCOMPARE(events[1].place(seconds(u"2026-12-20T12:00:00Z"_s))->strength, 1.0);
        QVERIFY(events[1].place(seconds(u"2026-12-20T00:30:00Z"_s))->strength < 0.2);
    }

    void badRepliesAreRefusedAndBadEntriesDropped() {
        for (const char *bad : {"", "<html>busy</html>", "{}", "{\"events\": []}", "{\"events\": 5}", "{\"events\": [5, null, {}]}"}) QVERIFY(throws<FeedError>([&] { eventfeed::decode(bad); }));
        QVERIFY(throws<FeedError>([] { eventfeed::decode(QByteArray(eventfeed::largest + 1, '\0')); }));
        const QString day = u"2026-12-20T19:00:00Z"_s, fire = u"wildfires"_s;
        QString area = entry(u"area"_s, u"Wildfire in E"_s, fire, {{day, 0, 0}});
        area.replace(u"\"type\": \"Point\", \"coordinates\": [0, 0]"_s, u"\"type\": \"Polygon\", \"coordinates\": [[[0, 0], [1, 1], [1, 0], [0, 0]]]"_s);
        QVERIFY(area.contains(u"Polygon"));
        const auto events = read({
            entry(u"good"_s, u"Wildfire in Côte d&#039;Ivoire 1034586"_s, fire, {{day, -3.7, 8.9}}, 6'000, u"https://www.gdacs.org/report.aspx?eventtype=WF&eventid=1034586"_s),
            u"null"_s, u"{\"id\": 5}"_s,
            entry(u"place"_s, u"Wildfire in A"_s, fire, {{day, 200, 0}}),
            entry(u"date"_s, u"Wildfire in B"_s, fire, {{u"yesterday"_s, 0, 0}}),
            entry(u"later"_s, u"Wildfire in C"_s, fire, {{u"2027-02-01T00:00:00Z"_s, 0, 0}}),
            entry(u"small"_s, u"Wildfire in D"_s, fire, {{day, 0, 0}}, 4'000),
            entry(u"other"_s, u"Iceberg A81"_s, u"seaLakeIce"_s, {{day, 0, 0}}),
            entry(u"blank"_s, u" "_s, fire, {{day, 0, 0}}),
            entry(u"good"_s, u"Wildfire twice"_s, fire, {{day, 0, 0}}),
            entry(u"long"_s, u"Long name "_s.repeated(30), fire, {{day, 0, 0}}, 90'000),
            entry(u"number"_s, u"Tropical Cyclone 08"_s, u"severeStorms"_s, {{u"2026-12-20T00:00:00Z"_s, 10, 0}, {u"2026-12-20T06:00:00Z"_s, 11, 0}}),
            area,
        });
        QCOMPARE(ids(events), (QStringList{u"number"_s, u"long"_s, u"good"_s}));
        QCOMPARE(events[0].name, u"Tropical Cyclone 08"_s);   // only the source's own case number goes
        QVERIFY(events[1].name.size() <= eventfeed::longestName && events[1].name.endsWith(u'…'));
        QCOMPARE(events[2].name, u"Wildfire in Côte d'Ivoire"_s);
        QCOMPARE(read({entry(u"two"_s, u"Wildfire in Central African Republic, Democratic Republic of the Congo"_s, fire, {{day, 0, 0}})})[0].name, u"Wildfire in Central African Republic…"_s);
    }

    void theCreditNamesWhoReported() {
        const auto credit = [](const QStringList &sources, int room = 100) {
            QStringList entries;
            for (qsizetype i = 0; i < sources.size(); ++i)
                entries += entry(QString::number(i), u"Fire"_s, u"wildfires"_s, {{u"2026-12-20T00:00:00Z"_s, 0, 0}}, 6'000, u"https://example.org/"_s, sources[i]);
            const auto events = read(entries);
            std::vector<const NaturalEvent *> all;
            for (const NaturalEvent &e : events) all.push_back(&e);
            return eventfeed::credit(all, [room](const QString &words) { return words.size() <= room; });
        };
        QCOMPARE(credit({u"IRWIN"_s, u"GDACS"_s, u"GDACS"_s}), u"Events: GDACS, IRWIN via NASA EONET, approximate"_s);
        QCOMPARE(credit({u"IRWIN"_s, u"GDACS"_s, u"GDACS"_s}, 46), u"Events: GDACS, IRWIN, NASA EONET, approximate"_s);
        QCOMPARE(credit({u"IRWIN"_s, u"GDACS"_s, u"JTWC"_s}, 46), u"Events: GDACS, IRWIN, JTWC via NASA EONET"_s);
        QCOMPARE(credit({u"A"_s, u"B"_s, u"C"_s, u"D"_s, u"E"_s}), u"Events: A, B, C and 2 more via NASA EONET, approximate"_s);
        QCOMPARE(credit({u"not an abbreviation"_s}), u"Events: NASA EONET reports, approximate"_s);
    }

    void theLastListIsKeptWhenNASADoesNotAnswer() {
        const QTemporaryDir folder;
        const QString file = folder.filePath(u"events.json"_s);
        const QByteArray good = list({entry(u"a"_s, u"Storm A"_s, u"severeStorms"_s, {{u"2026-12-20T00:00:00Z"_s, 0, 0}, {u"2026-12-21T00:00:00Z"_s, 0, 0}}),
                                      entry(u"b"_s, u"Fire B"_s, u"wildfires"_s, {{u"2026-12-20T00:00:00Z"_s, 0, 0}})});
        int asked = 0, changes = 0;
        EventStore store(file, [&]() -> Task<QByteArray> {
            if (++asked == 2) throw NetworkError(NetworkError::Offline, u"offline"_s);
            co_return asked == 1 ? good : QByteArray("<html>");
        });
        connect(&store, &EventStore::changed, [&] { ++changes; });
        const QStringList both{u"a"_s, u"b"_s};
        finish(store.refresh(QDateTime::currentDateTimeUtc()));
        // The fixed dates are in the past of any clock this runs under, or the list would be empty.
        QCOMPARE(ids(store.events()), both);
        finish(store.refresh());
        QCOMPARE(asked, 1);   // asks again only after six hours
        for (const int hours : {7, 14}) finish(store.refresh(QDateTime::currentDateTimeUtc().addSecs(hours * 3'600)));
        QVERIFY(asked == 3 && changes == 1 && ids(store.events()) == both);
        QFile kept(file);
        QVERIFY(kept.open(QIODevice::ReadOnly) && kept.readAll() == good);

        EventStore offline(file, []() -> Task<QByteArray> { throw NetworkError(NetworkError::Offline, u"offline"_s); co_return {}; });
        offline.run(true);
        QTRY_COMPARE(ids(offline.events()), both);
        offline.run(false);
        // The menu says when a layer has none in the days shown.
        const FieldWindow window{*ModelStep::at(at(u"2026-12-31T07:30:00Z"_s)), {}};
        QVERIFY(offline.has({Species::Carbon}, window));
        QVERIFY2(!offline.has({Species::Carbon}, window, 2), "too fast to read");
        QVERIFY2(EventStore(file).has({Species::Rain}, window), "not known before there is a list");
        QVERIFY(offline.has({Species::Rain}, window) && !offline.has({Species::SulfateNitrate}, window));
        QVERIFY(!offline.has({Species::Rain}, FieldWindow{window.newest.advanced(200), {}}));
    }
};
QTEST_GUILESS_MAIN(DataEvents)
#include "data_events.moc"
