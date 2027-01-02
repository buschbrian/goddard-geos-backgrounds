// Decoding, files, statistics and movement.
#include "data_help.h"
#include <QDirIterator>
#include <QThreadPool>
#include <cmath>
#include <limits>

static const ForecastRun run = ForecastRun::dayOf(step);
static QStringList parts(Species s) { return species::variable(s).split(u','); }
static float usual(Species s, int i) { return float(i % 1000) / 1000 / (s == Species::Rain ? 3600 : 1); }
static QByteArray sent(Species s) { return reply(parts(s), own(s).serverDays(), [s](int, int i) { return usual(s, i); }); }
/// One cell of one part changed.
static QByteArray sent(Species s, int cell, float value, int part = 0) {
    return reply(parts(s), own(s).serverDays(), [=](int p, int i) { return p == part && i == cell ? value : usual(s, i); });
}
static bool refused(Species s, const QByteArray &data) { return throws<FeedError>([&] { NASAFeed::decode(data, s, own(s)); }); }

class DataFields : public QObject {
    Q_OBJECT
private slots:
    void decodesValuesInPlace() {
        const QByteArray field = NASAFeed::decode(sent(Species::Salt), Species::Salt, step);
        QCOMPARE(field.size(), FieldStore::fileSize);
        QVERIFY(value(field, 0) == 0 && std::abs(value(field, 721) - 0.721f) < 0.0005f);
    }

    void rejectsBadFields() {
        QVERIFY(refused(Species::Salt, sent(Species::Salt, 5, 1e15f)));
        QVERIFY(refused(Species::Salt, sent(Species::Salt, 5, std::numeric_limits<float>::quiet_NaN())));
        QVERIFY(refused(Species::Salt, sent(Species::Salt).first(5000)));
        QVERIFY(refused(Species::Salt, "<html>busy</html>"));
        QVERIFY(throws<FeedError>([] { NASAFeed::decode(sent(Species::Salt), Species::Salt, step.advanced(1)); }));
        QVERIFY(refused(Species::Dust, sent(Species::Salt)));
        for (const Species s : species::all()) NASAFeed::decode(sent(s), s, own(s));
        // A field from the 3-hour average's time is refused.
        QVERIFY(refused(Species::Vapor, reply(parts(Species::Vapor), step.serverDays(), [](int, int) { return 1.0f; })));
    }

    void addsTheVariablesOfALayer() {
        QCOMPARE(species::variable(Species::Carbon), u"ocexttau,bcexttau,brexttau"_s);
        // The server answers in its own order, not the order asked.
        for (const QStringList &names : {QStringList{u"ocexttau"_s, u"bcexttau"_s, u"brexttau"_s}, {u"bcexttau"_s, u"brexttau"_s, u"ocexttau"_s}}) {
            const QByteArray field = NASAFeed::decode(reply(names, step.serverDays(), [](int, int i) { return usual(Species::Carbon, i); }), Species::Carbon, step);
            QVERIFY(value(field, 0) == 0 && std::abs(value(field, 721) - 2.163f) < 0.001f);
        }
    }

    void refusesAWholeFieldIfAnyPartIsBad() {
        const auto even = [](int, int) { return 0.1f; };
        for (const int part : {0, 1, 2}) {
            QVERIFY(refused(Species::Carbon, sent(Species::Carbon, SALT_CELLS - 1, 1e15f, part)));
            QVERIFY(refused(Species::Carbon, sent(Species::Carbon, 5, -0.1f, part)));
            QVERIFY(refused(Species::Carbon, reply(parts(Species::Carbon), step.serverDays(), even, part, 0.125)));
        }
        QVERIFY(refused(Species::Carbon, reply({u"ocexttau"_s, u"bcexttau"_s}, step.serverDays(), even)));
        QVERIFY(refused(Species::Carbon, reply({u"ocexttau"_s, u"bcexttau"_s, u"duexttau"_s}, step.serverDays(), even)));
        const QByteArray whole = sent(Species::Carbon);
        QVERIFY(refused(Species::Carbon, whole.first(whole.size() * 3 / 4)));
    }

    /// A turned, shifted or cut grid would put every value somewhere else on the globe.
    void refusesAnyOtherGridOrTime() {
        const auto fails = [](const QStringList &names, Species s, int bad, bool isLongitude, const std::function<void(std::vector<double> &)> &bend) {
            return refused(s, reply(names, step.serverDays(), [](int, int) { return 0.1f; }, -1, 0,
                                    [&](int part, bool across, std::vector<double> &places) { if (part == bad && across == isLongitude) bend(places); }));
        };
        for (const bool isLongitude : {false, true}) {
            QVERIFY(fails(parts(Species::Salt), Species::Salt, 0, isLongitude, [](auto &p) { std::ranges::reverse(p); }));
            QVERIFY(fails(parts(Species::Salt), Species::Salt, 0, isLongitude, [](auto &p) { for (double &v : p) v += 0.125; }));
            QVERIFY(fails(parts(Species::Salt), Species::Salt, 0, isLongitude, [](auto &p) { p[300] = std::nan(""); }));
            for (const int part : {0, 1, 2}) QVERIFY(fails(parts(Species::Carbon), Species::Carbon, part, isLongitude, [](auto &p) { std::ranges::reverse(p); }));
        }
        QVERIFY(refused(Species::Salt, sent(Species::Salt).chopped(1)));
    }

    /// Right size, wrong contents, or gone since the program started. Never drawn, counted or kept as present.
    void aDamagedFieldIsGivenUp() {
        const QTemporaryDir folder;
        const auto store = std::make_shared<FieldStore>(Species::Salt, folder.path());
        for (const int k : range(-30, 0)) store->save(flat(0.1f), step.advanced(k));
        const auto write = [&](const ModelStep &s, const QByteArray &data) {
            QFile file(store->file({s, {}}));
            QVERIFY(file.open(QIODevice::WriteOnly) && file.write(data) == data.size());
        };
        int k = 0;
        for (const quint16 bits : {0x7E00, 0x7C00, 0x8400, 0xFC00, 0x7BFF, 0x5640}) {
            const ModelStep bad = step.advanced(-k++);
            QByteArray data = flat(0.1f);
            memcpy(data.data() + 4000, &bits, 2);
            write(bad, data);
            QVERIFY(store->available().contains(bad) && !StatsCache::compute(store->file({bad, {}}), Species::Salt));
            QVERIFY(!store->field({bad, {}}) && !store->available().contains(bad));
        }
        const ModelStep gone = step.advanced(-9), late = step.advanced(-20);
        QFile::remove(store->file({gone, {}}));
        QVERIFY(!store->field({gone, {}}) && !store->available().contains(gone));
        QVERIFY(store->field({late, {}}));
        // Damaged while it is still open here.
        QFile::remove(store->file({late, {}}));
        write(late, QByteArray(FieldStore::fileSize, char(0xFF)));
        QVERIFY(store->field({late, {}}));
        store->recheck({late, {}});
        QVERIFY(!store->field({late, {}}) && !store->available().contains(late));
        // Downloaded again, it is used again.
        store->save(flat(0.3f), step);
        QVERIFY(std::abs(value(store->field({step, {}}).get(), 0) - 0.3f) < 1e-3f);
        store->save(flat(0.2f), step);
        QVERIFY2(std::abs(value(store->field({step, {}}).get(), 0) - 0.2f) < 1e-3f, "not the one from before");
        // The numbers give it up too, and say so when they are done.
        write(step.advanced(-12), QByteArray(FieldStore::fileSize, char(0xFF)));
        StatsCache stats(*store);
        int finished = 0;
        QObject::connect(&stats, &StatsCache::finished, [&] { ++finished; });
        stats.prepare({step, {}});
        QTRY_COMPARE(finished, 1);
        QVERIFY(stats.values().size() == store->available().size() && !store->available().contains(step.advanced(-12)));
    }

    /// The Mac app may have packed it. Damaged, it is given up like any other, and a new one takes its place.
    void aPackedFieldReadsTheSame() {
        const QTemporaryDir folder;
        std::vector<uint16_t> cells(SALT_CELLS), again(SALT_CELLS);
        for (size_t i = 0; i < cells.size(); ++i) cells[i] = uint16_t(i);
        QByteArray packed(FieldStore::fileSize, Qt::Uninitialized);
        const auto pack = [&](const uint16_t *from) { return qsizetype(salt_pack(from, reinterpret_cast<uint8_t *>(packed.data()), size_t(packed.size()))); };
        // Every pattern of bits there is.
        const qsizetype length = pack(cells.data());
        QVERIFY(length > SALT_PACKED_HEADER && salt_unpack(reinterpret_cast<const uint8_t *>(packed.constData()), size_t(length), again.data()) && cells == again);

        const QByteArray field = NASAFeed::decode(sent(Species::Salt), Species::Salt, step);
        const QByteArray bytes = packed.first(pack(reinterpret_cast<const uint16_t *>(field.constData())));
        const QString plain = folder.filePath(step.fileName()), small = plain + u'z';
        const auto write = [&](const QByteArray &data) { QFile file(small); QVERIFY(file.open(QIODevice::WriteOnly) && file.write(data) == data.size()); };
        write(bytes);
        FieldStore store(Species::Salt, folder.path());
        const Halves read = store.field({step, {}});
        QVERIFY(store.available().size() == 1 && read && memcmp(read.get(), field.constData(), size_t(field.size())) == 0);
        for (const qsizetype at : {0, 5, 9, 13, 5000}) {
            QByteArray bad = bytes;
            bad[at] = char(bad[at] ^ 0xFF);
            write(bad);
            QVERIFY(!FieldStore::read(plain, Species::Salt));
        }
        for (const QByteArray &bad : {bytes.chopped(1), bytes + 'x', field}) {
            write(bad);
            QVERIFY(!FieldStore::read(plain, Species::Salt));
        }
        store.recheck({step, {}});
        QVERIFY(store.available().isEmpty());
        store.save(field, step);
        QVERIFY(!QFile::exists(small) && store.field({step, {}}));
        write(bytes);
        store.prune(step.advanced(1));
        QVERIFY(!QFile::exists(small) && !QFile::exists(plain));
    }

    /// A saved picture of someone's own folder leaves the folder as it was.
    void aReadOnlyFolderIsLeftAlone() {
        const QTemporaryDir folder;
        const QString path = folder.filePath(u"fields"_s);
        FieldStore(Species::Salt, folder.filePath(u"none"_s), true);
        QVERIFY(!QFile::exists(folder.filePath(u"none"_s)));
        {
            FieldStore store(Species::Salt, path);
            for (const int k : {-400, 0}) store.save(flat(0.1f), step.advanced(k));
            for (const int i : {0, 8, 16}) store.forecast(ForecastRun::dayOf(step.advanced(i)))->save(flat(0), step.advanced(i));
            QFile part(path + u"/20261215_1330.f16.sb-AbCdEf"_s);
            QVERIFY(part.open(QIODevice::WriteOnly) && part.setFileTime(QDateTime::currentDateTime().addSecs(-9000), QFileDevice::FileModificationTime));
        }
        const auto list = [&] {
            QStringList all;
            for (QDirIterator i(path, QDir::AllEntries | QDir::NoDotAndDotDot, QDirIterator::Subdirectories); i.hasNext();) all << i.next();
            all.sort();
            return all;
        };
        const QStringList before = list();
        FieldStore store(Species::Salt, path, true);
        QCOMPARE(store.available().size(), 2);
        store.markShown();
        store.lastShown();
        store.prune(step);
        store.pruneForecasts(FieldWindow{step, ForecastRun::dayOf(step.advanced(16))});
        store.pruneForecasts(std::vector<ForecastRun>{});
        store.forecast(ForecastRun::dayOf(step.advanced(80)));
        QCOMPARE(list(), before);
    }

    /// A link in place of the forecasts, of one run or of the mark leads to what belongs to someone else.
    void nothingIsDeletedOrWrittenThroughALink() {
        const QTemporaryDir folder;
        const QString other = folder.filePath(u"other"_s), path = folder.filePath(u"fields"_s);
        {
            FieldStore theirs(Species::Salt, other);
            for (const int i : {0, 8, 16}) theirs.forecast(ForecastRun::dayOf(step.advanced(i)))->save(flat(0), step.advanced(i));
        }
        const auto count = [&] {
            int all = 0;
            for (QDirIterator i(other, QDir::Files, QDirIterator::Subdirectories); i.hasNext(); i.next()) ++all;
            return all;
        };
        const FieldWindow window{step.advanced(100), {}};
        {
            FieldStore store(Species::Salt, path);
            QVERIFY(QFile::link(other + u"/forecast"_s, path + u"/forecast"_s));
            store.pruneForecasts(window);
            store.pruneForecasts(std::vector<ForecastRun>{});
            QVERIFY(!store.forecast(run) && count() == 3);
            // A picture only reads.
            QVERIFY(FieldStore(Species::Salt, path, true).forecast(run));
        }
        QVERIFY(QFile::remove(path + u"/forecast"_s) && QDir(path).mkdir(u"forecast"_s));
        QVERIFY(QFile::link(other + u"/forecast/"_s + run.name(), path + u"/forecast/"_s + run.name()));
        FieldStore store(Species::Salt, path);
        store.pruneForecasts(window);
        QVERIFY(!store.forecast(run) && count() == 3 && QFileInfo(path + u"/forecast/"_s + run.name()).isSymLink());

        QFile words(other + u"/notes"_s);
        QVERIFY(words.open(QIODevice::WriteOnly) && words.write("mine") == 4);
        words.close();
        QVERIFY(QFile::link(words.fileName(), path + u"/last-shown"_s));
        store.markShown();
        QVERIFY(words.size() == 4 && store.wasShown() && !QFileInfo(path + u"/last-shown"_s).isSymLink());
        QCOMPARE(QDir(path).entryList(QDir::Files), QStringList{u"last-shown"_s});
    }

    void aSmallValueNeverReadsAsNothing() {
        using namespace species;
        QCOMPARE(here(Species::Rain, 0.04f), u"0.04"_s); QCOMPARE(here(Species::Rain, 0.004f), u"<0.01"_s);
        QCOMPARE(here(Species::Rain, 0), u"0.00"_s); QCOMPARE(here(Species::Rain, 12.34f), u"12.3"_s);
        QCOMPARE(here(Species::Salt, 0.0004f), u"<0.001"_s); QCOMPARE(here(Species::Salt, 0.0123f), u"0.012"_s); QCOMPARE(here(Species::Vapor, 8.25f), u"8.2"_s);
        // Not finer than half precision.
        QCOMPARE(peak(Species::Dust, 0.4567f), u"0.457"_s); QCOMPARE(peak(Species::Dust, 4.103f), u"4.10"_s);
        QCOMPARE(peak(Species::Rain, 46.25f), u"46.2"_s); QCOMPARE(peak(Species::Rain, 130.125f), u"130"_s);
    }

    void eachLayerHasItsOwnLimit() {
        QVERIFY(std::abs(value(NASAFeed::decode(sent(Species::Vapor, 7, 83.77f), Species::Vapor, own(Species::Vapor)), 7) - 83.77f) <= 0.032f);
        QVERIFY(refused(Species::Vapor, sent(Species::Vapor, 7, 121)) && refused(Species::Salt, sent(Species::Salt, 7, 51)));
        QVERIFY(std::abs(value(NASAFeed::decode(sent(Species::Rain, 1, 150.0f / 3600), Species::Rain, step), 1) - 150) < 0.1f);
        for (const float bad : {1e15f, -1e-9f, std::numeric_limits<float>::infinity(), 0.3f}) QVERIFY(refused(Species::Rain, sent(Species::Rain, 5, bad)));
    }

    void eachRequestGoesToItsOwnDataset() {
        const Catalog catalog = Catalog::read(das(u"22:30z30dec2026"_s, 81));
        const ForecastRun served = *ForecastRun::named(u"20261231_00"_s);
        const auto query = [&](Species s, bool isRun, int t = 0) {
            return NASAFeed::query(served.first.advanced(t), s, catalog, isRun ? std::optional(NASAFeed::address(served, s)) : std::nullopt);
        };
        QVERIFY(query(Species::Dust, true).contains(u"/fcast/tavg3_2d_aer_Nx/tavg3_2d_aer_Nx.20261231_00.dods?duexttau"));
        QVERIFY(query(Species::Rain, true).contains(u"/fcast/tavg3_2d_smp_Nx/tavg3_2d_smp_Nx.20261231_00.dods?prectot"));
        QVERIFY(query(Species::Salt, false).contains(u"/assim/tavg3_2d_aer_Nx.dods?ssexttau"));
        QVERIFY(query(Species::Rain, false).contains(u"/assim/tavg3_2d_smp_Nx.dods?prectot"));
        // Every part of a sum must come from the forecast run, not only the first.
        const QString part = u"[3:3][0:720][0:1151]"_s;
        QVERIFY(!query(Species::Carbon, true, 3).contains(u'['));
        QVERIFY(QUrl::fromPercentEncoding(query(Species::Carbon, true, 3).toLatin1()).endsWith(u"20261231_00.dods?ocexttau%1,bcexttau%1,brexttau%1"_s.arg(part)));
        QVERIFY(throws<FeedError>([&] { query(Species::Salt, false, -1); }) && throws<FeedError>([&] { query(Species::Salt, false, 81); }));
    }

    void leftoverPartsOfFilesAreCleared() {
        const QTemporaryDir folder;
        for (const auto &[name, age] : {std::pair(u"20261215_1330.f16.sb-AbCdEf"_s, 7200), {u"20261215_1330.f16.sb-GhIjKl"_s, 10}, {u"last-shown.sb-AbCdEf"_s, 7200}, {u"20261215_1330.f16.backup"_s, 7200}, {u"20261215_1330.f16.sb-ad16a09f"_s, 7200}, {u"notes.txt"_s, 7200}, {u"notes.f16.AbCdEf"_s, 7200}, {u"20261215_1330.f16.old-copy"_s, 7200}}) {
            QFile file(folder.filePath(name));
            QVERIFY(file.open(QIODevice::WriteOnly) && file.setFileTime(QDateTime::currentDateTime().addSecs(-age), QFileDevice::FileModificationTime));
        }
        FieldStore store(Species::Salt, folder.path());
        QCOMPARE(QDir(folder.path()).entryList(QDir::Files), (QStringList{u"20261215_1330.f16.backup"_s, u"20261215_1330.f16.old-copy"_s, u"20261215_1330.f16.sb-GhIjKl"_s, u"notes.f16.AbCdEf"_s, u"notes.txt"_s}));
        store.save(flat(0.1f), step);
        QCOMPARE(QDir(folder.path()).entryList(QDir::Files).size(), 6);
        QCOMPARE(store.bytesOnDisk(), FieldStore::fileSize);
        // A cut file is not a field.
        QFile cut(folder.filePath(u"20261215_1630.f16"_s));
        QVERIFY(cut.open(QIODevice::WriteOnly) && cut.write("cut") == 3);
        cut.close();
        QCOMPARE(FieldStore(Species::Salt, folder.path()).available(), QSet{step});
    }

    void forecastsNeverMixWithAnalysis() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        for (int i = 1; i <= 40; ++i) store->forecast(run)->save(flat(0.2f), step.advanced(i));
        const ModelStep next = step.advanced(1);
        QVERIFY(!store->has({next, {}}) && store->has({next, run}));
        QVERIFY(store->bestWindow() == (FieldWindow{step, {}}));
        // An analysis for the same hour is another file, and it is the one shown.
        store->save(flat(0.3f), next);
        QVERIFY(value(store->field({next, {}}).get(), 0) == float(_Float16(0.3f)) && value(store->field({next, run}).get(), 0) == float(_Float16(0.2f)));
        // Numbers: a forecast field has its own, and the 30 days have none of them.
        const FieldWindow window{step, run};
        StatsCache stats(*store);
        stats.computeNow(window);
        QCOMPARE(stats.values().size(), 240);
        for (auto it = stats.values().begin(); it != stats.values().end(); ++it) QVERIFY(it.key() <= step && std::abs(it->mean - 0.1f) < 1e-3f);
        QVERIFY(std::abs(stats.value(window.forecast()[0])->mean - 0.2f) < 1e-3f && !stats.value({next, {}}));
        // In the background the same.
        StatsCache later(*store);
        later.prepare(window);
        QTRY_COMPARE(later.revision(), 280);
        QCOMPARE(later.value({step, {}})->mean, stats.value({step, {}})->mean);
    }

    /// Paused for weeks, new data keeps arriving but only the days on screen and the newest 30 days stay.
    void aPausedLoopDoesNotFillTheDisk() {
        const QTemporaryDir folder;
        FieldStore store(Species::Salt, folder.path());
        const FieldWindow shown{step, {}}, latest{step.advanced(300), {}};
        const QSet<ModelStep> kept{shown.oldest(), shown.newest, latest.oldest(), latest.newest};
        for (const ModelStep &s : kept) store.save(flat(0), s);
        for (const ModelStep &s : {step.advanced(30), shown.oldest().advanced(-1)}) store.save(flat(0), s);
        store.prune(latest.oldest(), shown);
        QCOMPARE(store.available(), kept);
        std::vector<ForecastRun> runs;
        for (int i = 0; i < 5; ++i) runs.push_back(ForecastRun::dayOf(step.advanced(8 * i)));
        for (const ForecastRun &r : runs) store.forecast(r)->save(flat(0), r.first);
        store.pruneForecasts({runs[0]});
        for (const int i : range(0, 4)) QCOMPARE(store.has({runs[size_t(i)].first, runs[size_t(i)]}), i == 0 || i > 2);
    }

    /// A field stays readable for whoever holds it, even after its file is gone.
    void aHeldFieldOutlivesItsFile() {
        const QTemporaryDir folder;
        Halves held;
        {
            FieldStore store(Species::Salt, folder.path());
            store.save(flat(0.25f), step);
            held = store.field({step, {}});
            store.prune(step.advanced(1));
            QVERIFY(!store.has({step, {}}) && !QFile::exists(store.file({step, {}})));
        }
        QCOMPARE(value(held.get(), SALT_CELLS - 1), 0.25f);
    }

    void statisticsWeightByLatitude() {
        const auto stats = [](const std::function<float(int)> &cell) {
            std::vector<float> cells(SALT_CELLS);
            for (int i = 0; i < SALT_CELLS; ++i) cells[size_t(i)] = cell(i);
            const QByteArray field = halves(cells);
            SaltStats out;
            salt_stats_above(reinterpret_cast<const uint16_t *>(field.constData()), 0.1f, &out);
            return out;
        };
        const SaltStats even = stats([](int) { return 0.5f; });
        QVERIFY(std::abs(even.mean - 0.5f) < 1e-6f && std::abs(even.shareAbove - 1) < 1e-6f);
        // North of 30N is a quarter of a sphere's area, though a third of the rows.
        const SaltStats cap = stats([](int i) { return i >= 481 * 1152 ? 1.0f : 0; });
        QVERIFY(std::abs(cap.mean - 0.25f) < 0.002f && std::abs(cap.shareAbove - 0.25f) < 0.002f);
        const SaltStats one = stats([](int i) { return i == 360 * 1152 + 576 + 4 ? 2.0f : 0; });
        QVERIFY(one.max == 2 && one.maxLatitude == 0 && one.maxLongitude == 1.25f);
    }

    void followsAMovingStorm() {
        const auto storm = [](float column) {
            auto cells = std::make_shared<std::vector<_Float16>>(SALT_CELLS);
            for (int y = 0; y < SALT_ROWS; ++y) for (int x = 0; x < SALT_COLUMNS; ++x) {
                float dx = std::abs(float(x) - column);
                dx = std::min(dx, float(SALT_COLUMNS) - dx);
                const float dy = float(y) - 300;
                (*cells)[size_t(y * SALT_COLUMNS + x)] = _Float16(0.01f + 0.2f * std::exp(-(dx * dx + dy * dy) / 450));
            }
            return Halves(cells, reinterpret_cast<const uint16_t *>(cells->data()));
        };
        // Crosses the date line, where the grid wraps.
        const Halves motion = MotionCache::compute(SALT_LAYER_SEA_SALT, storm(1148), storm(4));
        const int center = 2 * (150 * SALT_MOTION_COLUMNS);
        QVERIFY(std::abs(value(motion.get(), center) - 8) < 1 && std::abs(value(motion.get(), center + 1)) < 0.5f);
        for (int i = 0; i < SALT_MOTION_VALUES; ++i) QVERIFY(std::isfinite(value(motion.get(), i)));
    }

    void movementAskedForIsReadyOnceAwaited() {
        const QTemporaryDir folder;
        const auto store = stored(Species::Salt, folder.path(), {0, 1});
        const FieldPair pair = FieldWindow{step.advanced(1), {}}.pair(step);
        MotionCache motions(*store);
        motions.prepare({pair});
        QVERIFY(motions.isPreparing() && motions.isPreparing({pair}) && !motions[pair]);
        QTRY_VERIFY(!motions.isPreparing());
        QVERIFY(motions[pair]);
        // A layer that left keeps none.
        motions.clear();
        motions.prepare({pair});
        motions.clear();
        QThreadPool::globalInstance()->waitForDone();
        QCoreApplication::processEvents();
        QVERIFY(!motions[pair] && !motions.isPreparing());
        motions.fill({{&motions, pair}, {&motions, pair}});
        QVERIFY(motions[pair]);
        // Gone while it is worked out.
        { MotionCache brief(*store); brief.prepare({pair}); }
        QThreadPool::globalInstance()->waitForDone();
        QCoreApplication::processEvents();
    }
};
QTEST_GUILESS_MAIN(DataFields)
#include "data_fields.moc"
