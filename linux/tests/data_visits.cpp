// The home city's own values, and flights to a city.
#include "data_help.h"
#include <QSignalSpy>
#include <cmath>

static const Place home{u"Millcreek"_s, 40.69, -111.88, true}, ogden{u"Ogden"_s, 41.22, -111.97, false}, suva{u"Suva"_s, -18.13, 178.44, false};
static const FieldWindow window{step, {}};
static const ForecastRun run = ForecastRun::dayOf(step);
static double wrapped(double degrees) { return std::remainder(degrees, 360.0); }

/// A field with one value in one cell.
static QByteArray field(float value, GridCell cell = GridCell::of(home), float elsewhere = 0) {
    std::vector<_Float16> cells(SALT_CELLS, _Float16(elsewhere));
    cells[size_t(cell.row * SALT_COLUMNS + cell.column)] = _Float16(value);
    return QByteArray(reinterpret_cast<const char *>(cells.data()), FieldStore::fileSize);
}
/// A layer with these of the 240 fields. Each holds its own number at home, and a far larger one everywhere else.
static std::shared_ptr<FieldStore> numbered(Species s, const QString &folder, const std::vector<int> &fields = range(0, 239), bool hasRun = false) {
    auto store = std::make_shared<FieldStore>(s, folder + u'/' + species::folderName(s));
    for (const int i : fields) store->save(field(float(i) / 1000, GridCell::of(home), 8.888f), own(s, i - 239));
    if (hasRun) for (int i = 1; i <= FieldWindow::forecastCount; ++i) store->forecast(run)->save(field(5), own(s, i));
    return store;
}
static std::vector<int> without(int gap) {
    auto all = range(0, 239);
    std::erase(all, gap);
    return all;
}
static float half(float v) { return float(_Float16(v)); }

/// One frame after another at 120 a second, beside an engine that never flies.
struct Watch {
    struct Frame { double time; Moment moment, usual; };
    Engine &engine, &usual;
    double rate = 120, time = 0;
    std::vector<Frame> all;
    Watch(Engine &engine, Engine &usual) : engine(engine), usual(usual) { next(); }
    void next() {
        all.push_back({time, engine.advance(time), usual.advance(time)});
        time += 1 / rate;
    }
    void go(double seconds) { for (int i = 0; i < int(seconds * rate); ++i) next(); }
    const Moment &last() const { return all.back().moment; }
    /// The largest change of speed between two frames, in degrees a second or as a part of the zoom.
    double jolt(const std::function<double(const Moment &)> &value, bool isAngle = false) const {
        double worst = 0;
        const auto gap = [&](size_t i) {
            const double d = value(all[i].moment) - value(all[i - 1].moment);
            return isAngle ? wrapped(d) : d;
        };
        for (size_t i = 2; i < all.size(); ++i) worst = std::max(worst, std::abs(gap(i) - gap(i - 1)) * rate);
        return worst;
    }
    bool isSmooth(double longitude, double latitude, double zoom) const {
        const double a = jolt([](const Moment &m) { return m.longitude; }, true), b = jolt([](const Moment &m) { return m.view ? m.view->latitude(-14) : -14; }),
                     c = jolt([](const Moment &m) { return std::log(m.view ? m.view->zoom : 1); });
        if (a < longitude && b < latitude && c < zoom) return true;
        qWarning("jolts of %f, %f and %f", a, b, c);
        return false;
    }
};

class DataVisits : public QObject {
    Q_OBJECT
    QTemporaryDir shared;
    std::shared_ptr<FieldStore> salt, dust;
private slots:
    void initTestCase() {
        salt = filled(Species::Salt, shared.path());
        dust = filled(Species::Dust, shared.path());
    }

    /// The grid's origin, order and edges are those of the decoded file and of the shader: row 0 at 90S, column 0 at 180W, a value at the middle of its cell.
    void aPlaceIsInTheCellAroundIt() {
        const QTemporaryDir folder;
        const QString file = folder.filePath(u"one.f16"_s);
        constexpr int last = SALT_COLUMNS - 1, top = SALT_ROWS - 1;
        for (const auto &[column, row] : {std::pair(218, 523), {0, 360}, {last, 360}, {1, 360}, {700, 0}, {41, top}, {0, 0}, {last, top}, {900, 137}}) {
            const double longitude = -180 + 0.3125 * column, latitude = -90 + 0.25 * row;
            const QByteArray cells = field(0.625f, GridCell::of(latitude, longitude));
            QFile out(file);
            QVERIFY(out.open(QIODevice::WriteOnly) && out.write(cells) == cells.size());
            out.close();
            SaltStats stats;
            salt_stats_above(reinterpret_cast<const uint16_t *>(cells.constData()), 0.1f, &stats);
            QVERIFY(double(stats.maxLatitude) == latitude && double(stats.maxLongitude) == longitude);
            const auto at = [&](double north, double east) {
                const double lat = std::clamp(latitude + north * 0.25, -90.0, 90.0), lon = std::fmod(longitude + east * 0.3125 + 540, 360) - 180;
                return HomeCache::read(file, Species::Salt, GridCell::of(lat, lon));
            };
            for (const auto &[north, east] : {std::pair(0.0, 0.0), {0.49, 0.49}, {-0.49, -0.49}, {0.49, -0.49}, {-0.49, 0.49}}) QVERIFY(at(north, east) == 0.625f);
            for (const auto &[north, east] : {std::pair(0.0, 0.51), {0.0, -0.51}, {0.51, 0.0}, {-0.51, 0.0}})
                if (std::abs(latitude + north * 0.25) <= 90) QVERIFY(at(north, east) == 0.0f);
        }
        QVERIFY(GridCell::of(0, 180) == GridCell::of(0, -180) && GridCell::of(0, 179.9).column == 0);
        QVERIFY(GridCell::of(90, 0).row == top && GridCell::of(-90, 0).row == 0);
        QVERIFY(!HomeCache::read(folder.filePath(u"none.f16"_s), Species::Salt, GridCell::of(home)));
    }

    void theHomeIsReadOnceForEveryFieldAndAgainWhenItMoves() {
        const QTemporaryDir folder;
        const auto store = numbered(Species::Salt, folder.path(), without(100), true);
        Engine engine({store}, Show::Salt, true);
        const FieldWindow w = *engine.window();
        HomeCache &cache = engine[Species::Salt].home;
        cache.prepare(w, GridCell::of(home));
        QVERIFY2(cache.values().isEmpty(), "nothing is read on the main thread");
        QTRY_COMPARE(cache.values().size(), 239);
        const auto at = [&](int i) { return w.oldest().advanced(i); };
        QVERIFY(cache.value(w.forecast().back()) == 5.0f && !cache.values().contains(at(100)) && cache.values()[at(7)] == half(0.007f));
        for (auto it = cache.values().begin(); it != cache.values().end(); ++it) QVERIFY2(it.key() <= step, "no forecast field is in the 30 days");
        // A field that arrives is read, and no other again.
        const int before = cache.revision();
        store->save(field(0.5f), at(100));
        cache.prepare(w, GridCell::of(home));
        QTRY_VERIFY(cache.values().value(at(100)) == 0.5f);
        QCOMPARE(cache.revision(), before + 1);
        // Another home starts from nothing and gets its own values.
        cache.prepare(w, GridCell::of(0, 0));
        QVERIFY(cache.values().isEmpty() && !cache.value(w.forecast()[0]));
        QTRY_COMPARE(cache.values().size(), 240);
        QCOMPARE(cache.values()[at(7)], half(8.888f));
    }

    /// A damaged field has no value at home until it has been downloaded again. So has one that goes bad while it is still open.
    void aDamagedFieldHasNoValueAtHome() {
        const QTemporaryDir folder;
        const auto store = numbered(Species::Salt, folder.path());
        const auto at = [&](int i) { return window.oldest().advanced(i); };
        QVERIFY(store->field({at(7), {}}));
        QFile::remove(store->file({at(7), {}}));
        for (const auto &[i, data] : {std::pair(10, field(0.01f, GridCell::of(home), NAN)), {20, field(10'000)}, {30, field(-1)}}) {
            QFile file(store->file({at(i), {}}));
            QVERIFY(file.open(QIODevice::WriteOnly) && file.write(data) == data.size());
        }
        HomeCache cache(*store);
        cache.prepare(window, GridCell::of(home));
        QTRY_COMPARE(cache.values().size(), 236);
        for (const int i : {7, 10, 20, 30}) QVERIFY(!cache.values().contains(at(i)) && !store->available().contains(at(i)) && !store->field({at(i), {}}));
        for (const int i : {7, 10, 20, 30}) store->save(field(0.5f), at(i));
        cache.prepare(window, GridCell::of(home));
        QTRY_COMPARE(cache.values().size(), 240);
        QCOMPARE(cache.values()[at(20)], 0.5f);
    }

    /// What was read from a field goes with it, and is read again from the one that replaces it.
    void aFieldLostAfterItWasReadLeavesNothingBehind() {
        const QTemporaryDir folder;
        Engine engine({numbered(Species::Salt, folder.path(), range(0, 239), true)}, Show::Salt, true);
        Track &track = engine[Species::Salt];
        const FieldWindow w = *engine.window();
        const ModelStep lost = w.oldest().advanced(50);
        track.statistics.computeNow(w);
        track.home.computeNow(w, GridCell::of(home));
        QVERIFY(track.home.values().size() == 240 && track.statistics.values().size() == 240);
        for (const FieldID &id : {FieldID{lost, {}}, w.forecast()[3]}) {
            QVERIFY(track.home.value(id) && track.statistics.value(id));
            QFile file(track.store->file(id));
            QVERIFY(file.open(QIODevice::WriteOnly) && file.write(field(NAN)) == FieldStore::fileSize);
            file.close();
            track.store->recheck(id);
            QVERIFY(!track.home.value(id) && !track.statistics.value(id) && track.home.values().size() == 239);
        }
        track.store->save(field(0.5f), lost);
        track.home.prepare(w, GridCell::of(home));
        QTRY_COMPARE(track.home.values().value(lost), 0.5f);
    }

    void aFieldLostWhileItIsReadLeavesNothingBehind() {
        const QTemporaryDir folder;
        Engine engine({numbered(Species::Salt, folder.path(), range(0, 239), true)}, Show::Salt, true);
        Track &track = engine[Species::Salt];
        const FieldWindow w = *engine.window();
        const FieldID analysis{w.oldest().advanced(50), {}}, forecast = w.forecast()[3];
        QSignalSpy home(&track.home, &HomeCache::arrived), statistics(&track.statistics, &StatsCache::finished);
        track.home.prepare(w, GridCell::of(::home));
        track.statistics.prepare(w);
        // Nothing read can arrive before this, as it arrives on this thread.
        for (const FieldID &id : {analysis, forecast}) track.store->onLoss(id);
        QTRY_VERIFY(!home.isEmpty() && !statistics.isEmpty());
        for (const FieldID &id : {analysis, forecast}) QVERIFY(!track.home.value(id) && !track.statistics.value(id));
        QVERIFY(track.home.values().size() == 239 && track.statistics.values().size() == 239);
    }

    /// So its first picture says the value, not that there is none. And a paused picture hears of it.
    void theNextLayersValuesAreReadBeforeItShows() {
        Engine engine({salt, dust});
        int arrivals = 0;
        connect(&engine, &Engine::arrived, [&] { ++arrivals; });
        engine.homeCell = GridCell::of(home);
        engine.setShow(Show::Dust);
        QCOMPARE(engine.layers(), std::vector{Species::Salt});
        QTRY_COMPARE(engine[Species::Dust].home.values().size(), 240);
        QVERIFY(arrivals > 0);
    }

    void theValueUnderTheNameIsThatOfTheDate() {
        const QTemporaryDir folder;
        const GridCell cell = GridCell::of(home);
        Engine engine({numbered(Species::Salt, folder.path(), range(0, 239), true)}, Show::Salt, true);
        const FieldWindow w = *engine.window();
        engine.seek(100.2 / w.intervals());
        Moment moment = engine.advance(0);
        QCOMPARE(homeNote(engine, moment, home)->text, u"—"_s);
        engine[Species::Salt].home.computeNow(w, cell);
        QVERIFY(homeNote(engine, moment, home) == (HomeNote{u"0.100"_s, u"0.250"_s, 1}));
        engine.seek(0.95);
        moment = engine.advance(0);
        QVERIFY2(moment.run && homeNote(engine, moment, home)->text == u"5.00", "a forecast, with the word on screen");

        const QString gap = folder.filePath(u"gap"_s);
        std::vector<int> some = without(50);
        std::erase(some, 51);
        Engine both({numbered(Species::Salt, gap), numbered(Species::Dust, gap, some)}, Show::Together);
        both.seek(50.2 / both.window()->intervals());
        for (const Species s : {Species::Salt, Species::Dust}) both[s].home.computeNow(*both.window(), cell);
        QCOMPARE(homeNote(both, both.advance(0), home)->text, u"Sea salt 0.050 · Dust —"_s);

        for (const auto &[s, show, value] : {std::tuple(Species::Vapor, Show::Vapor, u"0.1 kg/m²"_s), {Species::Rain, Show::Rain, u"0.10 mm/h"_s}}) {
            Engine one({numbered(s, folder.path())}, show);
            one.seek(100.2 / 239);
            one[s].home.computeNow(*one.window(), cell);
            QCOMPARE(homeNote(one, one.advance(0), home)->text, value);
        }
        Engine empty({std::make_shared<FieldStore>(Species::Salt, folder.filePath(u"none"_s))});
        QVERIFY2(!homeNote(empty, empty.advance(0), home), "nothing while the first load waits");
    }

    // Flights

    void aFlightIsSmoothAndEndsWhereTheGlobeWouldBe() {
        for (const double phase : {0.05, 0.3, 0.55, 0.8}) for (const Place &place : {home, suva}) {
            Engine engine({salt}), usual({salt});
            engine.seek(phase);
            usual.seek(phase);
            Watch w(engine, usual);
            w.go(0.5);
            const double start = w.last().longitude;
            engine.fly(place);
            w.go(4.1);
            QVERIFY(std::abs(wrapped(w.last().longitude - place.longitude)) < 1e-6 && w.last().view->latitude(-14) == place.latitude && w.last().view->zoom == Flight::closest);
            double way = 0;
            for (size_t i = 1; i < w.all.size(); ++i) way += wrapped(w.all[i].moment.longitude - w.all[i - 1].moment.longitude);
            QVERIFY2(std::abs(way) < 190 && std::abs(wrapped(start + way - place.longitude)) < 1, "the short way");
            w.go(19.5);
            QVERIFY2(std::abs(wrapped(w.last().longitude - place.longitude)) < 1e-6 && !w.last().view->isLeaving, "it stays");
            w.go(5);
            QVERIFY(!engine.flight() && !w.last().view);
            for (const auto &f : w.all) {
                QVERIFY2(f.moment.phase == f.usual.phase && f.moment.label == f.usual.label, "the data goes on");
                if (!f.moment.view) QCOMPARE(f.moment.longitude, f.usual.longitude);
            }
            QVERIFY(w.isSmooth(2, 1, 0.03));
        }
    }

    /// Chosen again at any time it slows down, turns and goes back. From one city to another it goes by way of the globe.
    void aFlightTurnsAroundSmoothly() {
        for (const double seconds : {0.02, 0.7, 1.6, 2.4, 3.8, 9.0}) {
            Engine engine({salt}), usual({salt});
            engine.seek(0.3);
            usual.seek(0.3);
            Watch w(engine, usual);
            engine.fly(home);
            w.go(seconds);
            engine.fly(home);
            QVERIFY(!engine.destination());
            w.go(0.9);
            engine.fly(home);
            QVERIFY(home.isSame(engine.destination()));
            w.go(5.5);
            QCOMPARE(w.last().view->zoom, Flight::closest);
            engine.fly(suva);
            QVERIFY(suva.isSame(engine.destination()));
            w.go(4.1);
            QVERIFY(suva.isSame(w.last().view->place));
            w.go(4);
            QVERIFY(std::abs(wrapped(w.last().longitude - suva.longitude)) < 1e-6);
            engine.flyBack();
            w.go(4.5);
            QVERIFY(!engine.flight() && w.last().longitude == w.all.back().usual.longitude);
            QVERIFY(w.isSmooth(5, 2, 0.1));
        }
    }

    /// The view goes on without a jump while the layer changes, the loop restarts, the data is paused or the computer sleeps.
    void nothingElseDisturbsAFlight() {
        Engine engine({salt, dust}), usual({salt});
        engine.seek(0.985);
        usual.seek(0.985);
        Watch w(engine, usual);
        engine.fly(home);
        w.go(1);
        engine.setShow(Show::Dust);
        w.go(4);
        QVERIFY(w.last().phase < 0.1 && w.last().species == Species::Dust && w.last().view->zoom == Flight::closest);
        engine.jump(0.5);
        w.go(1);
        engine.paused = true;
        const double phase = w.last().phase;
        QVERIFY(!engine.isStill());
        w.go(24);
        QVERIFY(engine.isStill() && w.last().phase == phase && !w.last().view);
        engine.fly(home);
        QVERIFY(!engine.isStill());
        w.go(3);
        QCOMPARE(w.last().saltOpacity, 1.0);
        QVERIFY(w.isSmooth(4, 1, 0.03));
        // Asleep for an hour, it is where it was.
        const double before = w.last().view->zoom;
        QVERIFY(std::abs(engine.advance(w.time + 3600).view->zoom - before) < 0.1);

        // A first load has no data, and its globe flies all the same.
        const QTemporaryDir folder;
        Engine empty({std::make_shared<FieldStore>(Species::Salt, folder.path())});
        empty.fly(home);
        Moment moment;
        for (int i = 0; i <= 600; ++i) moment = empty.advance(i / 120.0);
        QVERIFY(moment.isWaiting && std::abs(wrapped(moment.longitude - home.longitude)) < 1e-6);
    }

    /// A second screen asks for moments a little earlier and later than the first.
    void twoScreensSeeOneFlight() {
        Engine engine({salt});
        engine.seek(0.3);
        engine.advance(0);
        engine.fly(home);
        std::optional<Moment> last;
        for (int i = 0; i < 30 * 120; ++i) for (const double late : {0.0, 0.004, -0.003}) {
            const Moment m = engine.advance(0.01 + i / 120.0 + late);
            const auto zoom = [](const Moment &m) { return m.view ? m.view->zoom : 1; };
            if (last) QVERIFY(std::abs(wrapped(m.longitude - last->longitude)) < 1.5 && std::abs(zoom(m) - zoom(*last)) < 0.05);
            last = m;
        }
        QVERIFY(!engine.flight());
    }

    /// With reduced motion the globe is never seen on the way.
    void reducedMotionFadesInsteadOfFlying() {
        Engine engine({salt}), usual({salt});
        engine.seek(0.3);
        usual.seek(0.3);
        Watch w(engine, usual);
        engine.setCutsFlights(true);
        engine.fly(home);
        w.go(23);
        QVERIFY(!engine.flight());
        const Flight::View whole{{}, 0, 1, 1, false, false};
        bool wasThere = false;
        for (size_t i = 1; i < w.all.size(); ++i) {
            const auto now = w.all[i].moment.view.value_or(whole), before = w.all[i - 1].moment.view.value_or(whole);
            QVERIFY((now.zoom == 1 || now.zoom == Flight::closest) && (now.share == 0 || now.share == 1));
            QVERIFY(std::abs(now.opacity - before.opacity) < 0.05);
            if (now.zoom != before.zoom) QVERIFY(now.opacity < 0.01 || before.opacity < 0.01);
            wasThere = wasThere || (now.zoom == Flight::closest && now.opacity == 1);
        }
        QVERIFY(wasThere);
    }

    /// Turned on during a visit, reduced motion holds for the rest of it.
    void reducedMotionReachesAFlightUnderWay() {
        for (const auto &[seconds, isBack] : {std::pair(2.0, false), {10.0, false}, {2.0, true}}) {
            Engine engine({salt}), usual({salt});
            Watch w(engine, usual);
            engine.fly(home);
            w.go(seconds);
            if (isBack) { engine.flyBack(); w.go(1); }
            engine.setCutsFlights(true);
            QVERIFY(isBack ? !engine.flight() : engine.flight()->isCut && home.isSame(engine.destination()));
            w.go(23);
            QVERIFY(!engine.flight());
        }
    }
};
QTEST_GUILESS_MAIN(DataVisits)
#include "data_visits.moc"
