// Real fields, in the folder GEOS_REFERENCE. TEST_NASA=1 asks NASA's server for a catalog and one field.
#include "Events.h"
#include "data_help.h"
#include <QElapsedTimer>
#include <cmath>
#include <set>

static std::vector<std::shared_ptr<FieldStore>> stores(const QString &folder) {
    std::vector<std::shared_ptr<FieldStore>> all;
    for (const Species s : species::all()) all.push_back(std::make_shared<FieldStore>(s, folder + u'/' + species::folderName(s), true));
    return all;
}

class DataReference : public QObject {
    Q_OBJECT
    const QString folder = qEnvironmentVariable("GEOS_REFERENCE");
private slots:
    void realFieldsPlay() {
        if (folder.isEmpty()) QSKIP("GEOS_REFERENCE is not set");
        for (const Show show : {Show::Salt, Show::Dust, Show::Carbon, Show::SulfateNitrate, Show::AllAerosols, Show::Vapor, Show::Rain}) {
            Engine engine(stores(folder), show);
            const Species s = show::species(show)[0];
            QVERIFY(engine[s].isReady() && !engine.status());
            for (const double phase : {0.3, 0.4, 0.5, 0.6}) {
                engine.seek(phase);
                const Moment m = engine.advance(0);
                QVERIFY(m.label && m.pair && m.path && m.path->before && m.path->across && m.path->after && m.saltOpacity == 1);
                engine.statistics(s).computeNow(*m.window);
                const SaltStats stats = *engine.statistics(s).value(m.window->shown(phase));
                QVERIFY(stats.mean > 0 && stats.mean < stats.max && stats.shareAbove >= 0 && stats.shareAbove <= 1);
                float fastest = 0;
                for (int i = 0; i < SALT_MOTION_VALUES; ++i) fastest = std::max(fastest, std::abs(value(m.path->across.get(), i)));
                QVERIFY2(fastest > 1 && fastest < 60, qPrintable(QString::number(fastest)));
                double sum = 0;
                for (const SaltStats &one : engine.statistics(s).values()) sum += one.mean;
                qInfo().noquote() << species::name(s) << phase << *m.label << "mean" << species::mean(s, stats.mean) << "30-day" << species::mean(s, float(sum / double(engine.statistics(s).values().size())))
                                  << "max" << species::peak(s, stats.max) << stats.maxLatitude << stats.maxLongitude << "above" << stats.shareAbove << "fastest" << fastest;
            }
        }
        Engine ahead(stores(folder), Show::Salt, true);
        ahead.seek(0.95);
        const Moment m = ahead.advance(0);
        QVERIFY(m.run && m.run->name() == u"20261231_00" && m.label);
        qInfo().noquote() << "Forecast 0.95" << *m.label << "run" << m.run->label();
    }

    void realEventsAreRead() {
        if (folder.isEmpty()) QSKIP("GEOS_REFERENCE is not set");
        QFile file(folder + u"/events.json"_s);
        QVERIFY(file.open(QIODevice::ReadOnly));
        const auto events = eventfeed::decode(file.readAll());
        const auto storms = std::ranges::count(events, NaturalEvent::Kind::Storm, &NaturalEvent::kind);
        QVERIFY(storms > 0 && storms < qsizetype(events.size()));
        qInfo() << storms << "storms of" << events.size() << "events";
    }

    void theRealServer() {
        if (qEnvironmentVariable("TEST_NASA") != "1") QSKIP("Set TEST_NASA=1 to ask NASA's server");
        const NASAFeed feed;
        QElapsedTimer clock;
        clock.start();
        const Catalog catalog = finish(feed.catalog(Species::Salt));
        const QByteArray field = finish(feed.field(catalog.newest(), Species::Salt, catalog));
        std::set<float> values;
        for (int i = 0; i < SALT_CELLS; i += 7) values.insert(value(field, i));
        QVERIFY2(values.size() > 1000, "a real field varies");
        SaltStats stats;
        salt_stats_above(reinterpret_cast<const uint16_t *>(field.constData()), 0.1f, &stats);
        qInfo().noquote() << catalog.count << "fields to" << catalog.newest().label() << "mean" << stats.mean << "in" << clock.elapsed() << "ms";
    }
};
QTEST_GUILESS_MAIN(DataReference)
#include "data_reference.moc"
