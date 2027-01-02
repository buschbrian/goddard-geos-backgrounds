// What plays, when, and how it fades.
#include "data_help.h"
#include <QElapsedTimer>
#include <cmath>
#include <filesystem>
#include <set>

static const ForecastRun run = ForecastRun::dayOf(step);
static const FieldWindow plain{step, {}};
using Stores = std::vector<std::shared_ptr<FieldStore>>;
using Layers = std::vector<Species>;

static void save(const ForecastRun &run, FieldStore &store, const ModelStep &newest, const QSet<int> &skipping = {}) {
    const QByteArray field = flat(0.2f);
    for (int i = 1; i <= FieldWindow::forecastCount; ++i) if (!skipping.contains(i)) store.forecast(run)->save(field, newest.advanced(i));
}
/// Runs to the end of the loop and just past it.
static Moment restart(Engine &engine, double time) {
    engine.seek(0.99999);
    engine.advance(time);
    return engine.advance(time + 0.2);
}
static double apart(double a, double b) { return std::abs(std::remainder(a - b, 360)); }
static std::shared_ptr<FieldStore> none(Species s, const QTemporaryDir &folder) { return std::make_shared<FieldStore>(s, folder.filePath(u"none"_s)); }

class DataEngine : public QObject {
    Q_OBJECT
private slots:
    void newDataWaitsForTheLoopToEnd() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        const FieldWindow next{step.advanced(1), {}};
        Engine engine({store});
        QVERIFY(engine.window() == plain);
        // One field NASA never repairs must not hold back the rest.
        engine.offer(next, Species::Salt);
        engine.advance(0);
        QVERIFY(engine.window() == plain);
        engine.seek(0.9999);
        engine.advance(10);
        QVERIFY(engine.advance(10.2).phase < 0.01 && engine.window() == next);
        QVERIFY2(!store->available().contains(plain.oldest()), "fields older than 30 days are cleared");
        // Too many holes: keep showing the complete days.
        engine.offer({next.newest.advanced(20), {}}, Species::Salt);
        restart(engine, 20);
        QVERIFY(engine.window() == next);
    }

    void aPartialLayerFollowsTheNewestDays() {
        const QTemporaryDir folder;
        const auto store = stored(Species::Salt, folder.path(), range(-219, 0));
        const FieldWindow later{step.advanced(60), {}};
        Engine engine({store});
        QVERIFY(engine.window() == plain);
        engine.offer(later, Species::Salt);
        QVERIFY(engine.window() == later);
        // A whole one waits for the end of the loop with whole days.
        for (const ModelStep &s : store->missing(later)) store->save(flat(0), s);
        engine.offer({later.newest.advanced(60), {}}, Species::Salt);
        QVERIFY(engine.window() == later);
    }

    void pathsAreReadyAndNeverCrossTheLoop() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path())});
        // The first interval already has its path.
        const Moment first = engine.advance(0);
        QVERIFY(first.path && first.path->across && !first.path->before && first.path->after);
        engine.seek(0.5);
        const Moment middle = engine.advance(1);
        QVERIFY(middle.path->across && middle.path->before && middle.path->after);
        engine.seek(0.9999);
        QVERIFY(!engine.advance(2).path->after);
    }

    void twoScreensKeepTheSameClock() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path())});
        engine.advance(100);
        for (int i = 1; i <= 600; ++i) for (const double time : {100 + i / 60.0, 100 + i / 60.0 - 0.006}) {
            QVERIFY(std::abs(engine.advance(time).phase - (time - 100) / engine.secondsPerTurn()) < 1e-9);
        }
    }

    void layersTakeTurnsAtTheEndOfTheLoop() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path());
        // A layer still loading does not get a turn.
        Engine waiting({salt, none(Species::Dust, folder)}, Show::Turns);
        waiting.seek(0.9999);
        waiting.advance(0);
        QVERIFY(waiting.advance(0.2).species == Species::Salt);
        Engine engine({salt, filled(Species::Dust, folder.path())}, Show::Turns);
        engine.seek(0.5);
        QVERIFY(engine.advance(0).species == Species::Salt);
        double time = 0;
        for (const Species expected : {Species::Dust, Species::Salt, Species::Dust}) {
            const Moment moment = restart(engine, time += 10);
            QVERIFY(moment.species == expected && moment.saltOpacity < 0.05);
        }
    }

    void aChosenLayerWaitsForTheOldOneToFade() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path()), filled(Species::Dust, folder.path())});
        engine.seek(0.5);
        Moment last = engine.advance(0);
        engine.setShow(Show::Dust);
        for (int i = 1; i <= 300; ++i) {
            const Moment moment = engine.advance(i / 60.0);
            if (moment.species != last.species) QVERIFY(last.saltOpacity < 0.02 && moment.saltOpacity < 0.05);
            last = moment;
        }
        QVERIFY(last.species == Species::Dust && last.saltOpacity > 0.95);
    }

    // Movement

    void theFadeWaitsForMovementInsteadOfTheFrame() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path())});
        QVERIFY2(engine.advance(0).path->across, "a still has only one frame");
        engine.jump(0.5);
        const Moment first = engine.advance(0.01);
        QVERIFY(!first.path && first.saltOpacity == 0 && first.label && !first.isWaiting);
        QTRY_VERIFY(!engine[Species::Salt].motions.isPreparing());
        const Moment next = engine.advance(0.02);
        QVERIFY(next.pair->a == plain.bracket(next.phase).a && next.path->before && next.path->across && next.path->after && next.saltOpacity > 0);
        // A busy computer does not keep the globe empty for long, and each jump has a wait of its own.
        engine.jump(0.35);
        for (int i = 1; i <= 12; ++i) QVERIFY(!engine.advance(0.02 + i / 60.0).path);
        engine.jump(0.2);
        int frames = 1;
        while (frames < 100 && !engine.advance(0.22 + frames / 60.0).path) ++frames;
        QVERIFY2(frames >= 10 && frames <= 20, qPrintable(QString::number(frames)));
        // While paused there is one picture, so it has to be whole.
        engine.paused = true;
        engine.jump(0.8);
        QVERIFY(engine.advance(9).path->across);
    }

    /// At 2 seconds a day the date passes several fields while the old layer fades out.
    void theNextLayerIsReadyWhenTheOldOneIsGone() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path()), filled(Species::Dust, folder.path())});
        engine.secondsPerDay = 2;
        engine.seek(0.3);
        engine.advance(0);
        engine.setShow(Show::Dust);
        Moment moment = engine.advance(0);
        for (double time = 0; moment.species == Species::Salt && time < 5;) {
            QTRY_VERIFY(!engine[Species::Dust].motions.isPreparing());
            moment = engine.advance(time += 1.0 / 120);
        }
        QVERIFY(moment.species == Species::Dust && moment.pair && moment.path && moment.path->across);
        QVERIFY(!engine[Species::Salt].motions[plain.pair(plain.bracket(moment.phase).a)]);
        // Dashes would stand where the numbers go until they are worked out.
        QTRY_COMPARE(engine.statistics(Species::Dust).values().size(), FieldWindow::count);
    }

    // Forecast

    void aForecastMustMeetTheAnalysis() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        QVERIFY2(store->withForecast(plain) == plain, "no run yet");
        save(run, *store, step, {1});
        QVERIFY2(store->withForecast(plain) == plain, "the field after the analysis is missing");
        QVERIFY(Engine({store}, Show::Salt, true).window() == plain);
        const ForecastRun older = ForecastRun::dayOf(step.advanced(-8));
        save(older, *store, step, {7, 20});
        QVERIFY2(store->withForecast(plain).run == older, "a few later holes only fade");
        save(run, *store, step);
        QVERIFY2(store->withForecast(plain).run == run, "the newest run that fits");
        // A run too incomplete to use.
        Engine engine({store}, Show::Salt, true);
        QVERIFY(engine.window() == (FieldWindow{step, run}));
        engine.offer({step.advanced(20), {}}, Species::Salt);
        QVERIFY(restart(engine, 0).window == (FieldWindow{step, run}));
    }

    void aNewRunWaitsForTheLoopToRestart() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        save(run, *store, step);
        Engine engine({store}, Show::Salt, true);
        engine.seek(0.9);
        QVERIFY(engine.advance(0).run == run);
        const ForecastRun newer = ForecastRun::dayOf(step.advanced(8));
        const ModelStep later = step.advanced(4);
        // Four fields of analysis replace four of forecast, and the rest is all from the newer run.
        for (int i = 1; i <= 4; ++i) store->save(flat(0), step.advanced(i));
        save(newer, *store, later);
        engine.offer({later, {}}, Species::Salt);
        QVERIFY(engine.advance(0.1).run == run && engine.window()->newest == step);
        const FieldWindow window = *restart(engine, 10).window;
        QVERIFY(window == (FieldWindow{later, newer}));
        QVERIFY2(!store->has({later.advanced(1), run}), "the old run is cleared");
        QVERIFY(store->missing(window).empty() && std::ranges::all_of(window.forecast(), [&](const FieldID &id) { return store->has(id); }));
    }

    void theForecastLengthensTheLoopWithoutSpeedingIt() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        Engine without({store});
        save(run, *store, step);
        Engine off({store}), on({store}, Show::Salt, true);
        // From 48 seconds before the end of the analysis, through the restart of both loops.
        without.seek(0.8);
        off.seek(0.8);
        on.seek(0.8 * 239 / 279);
        Moment last = on.advance(0);
        without.advance(0);
        off.advance(0);
        for (int i = 1; i <= 500; ++i) {
            const double t = i / 5.0;
            const Moment a = without.advance(t), b = off.advance(t), c = on.advance(t);
            // Off is the same as having no forecast at all.
            QVERIFY(a.phase == b.phase && a.label == b.label && a.longitude == b.longitude && a.saltOpacity == b.saltOpacity && !b.run && b.window == plain);
            QCOMPARE(b.longitude, -150 - 360 * b.phase);
            if (t < 45) QVERIFY(std::abs(c.phase * 279 - a.phase * 239) < 1e-6 && std::abs(c.longitude - a.longitude) < 1e-6);
            // The globe turns evenly, through the restart of the longer loop too.
            QVERIFY(std::abs(apart(last.longitude, c.longitude) - 72 / on.secondsPerTurn()) < 1e-6);
            last = c;
        }
        QVERIFY(last.phase < 0.1 && last.window->run == run);
    }

    void theOptionWorksInTheMiddleOfTheLoop() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        save(run, *store, step);
        Engine engine({store});
        engine.seek(0.5);
        Moment last = engine.advance(0);
        engine.setIncludesForecast(true);
        QVERIFY2(engine.advance(0).window == last.window, "waits for the restart");
        QVERIFY(engine.nextRun() == run);
        QVERIFY(restart(engine, 10).window->run == run);
        // Off during the analysis: only the length changes.
        engine.seek(0.4);
        last = engine.advance(20);
        engine.setIncludesForecast(false);
        Moment now = engine.advance(20);
        QVERIFY(!now.window->run && now.label == last.label && now.pair->a == last.pair->a && std::abs(now.longitude - last.longitude) < 1e-6 && now.saltOpacity > 0.99);
        // Off during the forecast: it fades out, then the loop restarts. No jump in the globe or the fields.
        engine.setIncludesForecast(true);
        restart(engine, 30);
        engine.seek(0.9);
        last = engine.advance(40);
        QVERIFY(last.run == run);
        engine.setIncludesForecast(false);
        for (int i = 1; i <= 300; ++i) {
            now = engine.advance(40 + i / 60.0);
            QVERIFY(std::abs(now.longitude - last.longitude) < 0.1 && std::abs(now.saltOpacity - last.saltOpacity) < 0.05);
            if (now.window != last.window) QVERIFY(last.saltOpacity < 0.02 && now.phase < 0.001);
            last = now;
        }
        QVERIFY(last.window == plain && !last.run);
        // Off while paused: the newest analysis, at once.
        engine.setIncludesForecast(true);
        restart(engine, 50);
        engine.seek(0.9);
        engine.advance(60);
        engine.paused = true;
        engine.setIncludesForecast(false);
        now = engine.advance(61);
        QVERIFY(!now.run && !now.window->run && now.saltOpacity > 0.9 && now.pair->b >= step.advanced(-2));
    }

    void layersWithAndWithoutAForecastTakeTurns() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), dust = filled(Species::Dust, folder.path());
        save(run, *salt, step);
        Engine engine({salt, dust}, Show::Turns, true);
        QVERIFY(engine.window()->run == run);
        Moment moment = restart(engine, 0);
        QVERIFY(moment.species == Species::Dust && !moment.window->run && moment.saltOpacity < 0.05);
        moment = restart(engine, 10);
        QVERIFY(moment.species == Species::Salt && moment.window->run == run);
        // Choosing dust during salt's forecast starts dust from its first day.
        engine.seek(0.9);
        engine.advance(20);
        engine.setShow(Show::Dust);
        for (int i = 1; i <= 300; ++i) moment = engine.advance(20 + i / 60.0);
        QVERIFY(moment.species == Species::Dust && !moment.run && moment.phase < 0.02);
        // Choosing salt in the middle keeps the date.
        engine.seek(0.5);
        const Moment before = engine.advance(30);
        engine.paused = true;
        engine.setShow(Show::Salt);
        moment = engine.advance(30);
        QVERIFY(moment.species == Species::Salt && moment.label == before.label && moment.window->run == run);
    }

    void aMissingForecastFieldFades() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        save(run, *store, step, {10});
        Engine engine({store}, Show::Salt, true);
        engine.seek((239 + 9.5) / 279);
        Moment moment = engine.advance(0);
        engine.secondsPerDay = 1e9;
        for (int i = 1; i <= 100; ++i) moment = engine.advance(i / 5.0);
        QVERIFY(moment.saltOpacity < 0.01);
    }

    void twoScreensAgreeAcrossTheBoundary() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        save(run, *store, step);
        Engine engine({store}, Show::Salt, true);
        engine.seek(239.0 / 279 - 0.001);
        const double start = engine.advance(100).phase;
        for (int i = 1; i <= 600; ++i) for (const double time : {100 + i / 60.0, 100 + i / 60.0 - 0.006}) {
            const Moment moment = engine.advance(time);
            QVERIFY(std::abs(moment.phase - start - (time - 100) / (engine.secondsPerTurn() * 279 / 239)) < 1e-9);
            QVERIFY(moment.run.has_value() == (moment.phase > 239.0 / 279) && moment.saltOpacity > 0.99);
        }
    }

    void vaporRunsWithoutAForecast() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), vapor = filled(Species::Vapor, folder.path());
        save(run, *salt, step);
        Engine engine({salt, vapor}, Show::Turns, true);
        const Moment moment = restart(engine, 0);
        QVERIFY(moment.species == Species::Vapor && !moment.window->run && !moment.run);
        QVERIFY(restart(engine, 10).window->run == run);
    }

    // Day and night

    /// Worked out from the formula in Daylight.swift, on its own. The first two are the March equinox and the June solstice of 2026.
    void theSunIsWhereTheFormulaPutsIt() {
        const std::pair<QString, Sun> known[] = {{u"2026-03-20T14:46:00Z"_s, {0.0021, -39.6429}}, {u"2026-06-21T08:25:00Z"_s, {23.4351, 54.1984}},
                                                 {u"2026-12-19T19:30:00Z"_s, {-23.4184, -113.1938}}, {u"2027-01-01T15:00:00Z"_s, {-22.9830, -44.1227}},
                                                 {u"2026-11-03T00:00:00Z"_s, {-14.9921, 175.8879}}};
        for (const auto &[time, there] : known) {
            const Sun sun = Sun::at(at(time));
            QVERIFY2(std::abs(sun.latitude - there.latitude) < 0.001 && std::abs(sun.longitude - there.longitude) < 0.001,
                     qPrintable(QString("%1: %2 %3").arg(time).arg(sun.latitude).arg(sun.longitude)));
        }
    }

    void theSunOfTheTimeShownIsNotDrawnAtTheFastSpeed() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path())});
        const FieldWindow window = *engine.window();
        QVERIFY(window.date(0) == window.oldest().date() && window.date(1) == window.newest.date());
        engine.seek(100.25 / 239);
        QVERIFY2(!engine.advance(0).sun, "off unless chosen");
        engine.daylight = Daylight::Shown;
        const Sun shown = Sun::at(window.oldest().advanced(100).date().addSecs(2700));
        const auto sun = engine.advance(0).sun;
        QVERIFY(sun && std::abs(sun->longitude - shown.longitude) < 0.01 && std::abs(sun->latitude - shown.latitude) < 0.01);
        for (const auto &speed : {std::pair{2.0, false}, {8.0, true}, {40.0, true}}) {
            engine.secondsPerDay = speed.first;
            QCOMPARE(engine.advance(0).sun.has_value(), speed.second);
        }
        engine.secondsPerDay = 2;
        engine.paused = true;
        QVERIFY2(!engine.advance(0).sun, "a pause at the Fast speed does not turn the day on");
        engine.secondsPerDay = 8;
        QVERIFY(engine.advance(0).sun);
        engine.setCutsFlights(true);
        QVERIFY(!engine.advance(0).sun);
        // Now follows the clock, even at the Fast speed, with reduced motion and while paused.
        const QDateTime now = at(u"2027-01-01T15:00:00Z"_s);
        engine.clock = [&] { return now; };
        engine.daylight = Daylight::Now;
        QVERIFY(engine.advance(0).sun == Sun::at(now));
        engine.paused = false;
        QVERIFY(engine.advance(0).sun == Sun::at(now));
    }

    /// The loop's last field and its first are 3 hours short of a whole number of days apart. The sun glides across.
    void theSunGlidesWhereTheTimeJumps() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path())});
        const FieldWindow window = *engine.window();
        engine.daylight = Daylight::Shown;
        engine.seek(0.9995);
        Sun last = *engine.advance(1).sun, end;
        for (int i = 1; i <= 240; ++i) {
            const Moment moment = engine.advance(1 + i / 60.0);
            QVERIFY(moment.sun);
            QVERIFY(std::abs(std::remainder(moment.sun->longitude - last.longitude, 360.0)) < 6);
            last = *moment.sun;
            end = Sun::at(window.date(moment.phase));
        }
        QVERIFY(engine.phase() < 0.1 && std::abs(std::remainder(last.longitude - end.longitude, 360.0)) < 0.1);
    }

    /// In a first download the loop waits for a field again and again. The globe does not go back to all night each time.
    void theSunWaitsWithTheLoop() {
        const QTemporaryDir folder;
        const auto none = std::make_shared<FieldStore>(Species::Dust, folder.filePath("none"));
        Engine engine({filled(Species::Salt, folder.path()), none});
        engine.daylight = Daylight::Shown;
        engine.seek(0.4);
        QVERIFY(engine.advance(0).sun);
        engine.setShow(Show::Dust);
        Moment last = engine.advance(1.0 / 60);
        std::optional<Sun> first;
        for (int i = 2; i <= 180; ++i) {
            const Moment moment = engine.advance(i / 60.0);
            QVERIFY2(moment.sun && last.sun, qPrintable(QString("frame %1").arg(i)));
            QVERIFY(std::abs(std::remainder(moment.sun->longitude - last.sun->longitude, 360.0)) < 6);
            if (moment.isWaiting && !first) first = moment.sun;
            last = moment;
        }
        QVERIFY(first && last.isWaiting && !last.label && std::abs(std::remainder(last.sun->longitude - first->longitude, 360.0)) < 1);
    }

    // Two layers

    /// Offline, a look at both layers must not cost the older one the days it has.
    void lookingAtBothKeepsAStaleLayersDays() {
        const QTemporaryDir folder;
        const auto salt = stored(Species::Salt, folder.path(), range(-239, 60)), dust = filled(Species::Dust, folder.path());
        Engine engine({salt, dust}, Show::Together);
        QVERIFY(engine[Species::Salt].window() == engine[Species::Dust].window() && dust->missing(plain).empty());
        engine.paused = true;
        engine.setShow(Show::Dust);
        QVERIFY(engine.advance(0).window == plain && dust->missing(plain).empty());
        // It still gets its turn.
        engine.setShow(Show::Together);
        engine.advance(1);
        engine.setShow(Show::Turns);
        QVERIFY(engine.advance(2).species == Species::Salt);
        engine.paused = false;
        const Moment turn = restart(engine, 3);
        QVERIFY(turn.species == Species::Dust && turn.window == plain);
    }

    void anOfferThatChangesNothingDoesNotRestartTheLoop() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), dust = filled(Species::Dust, folder.path());
        Engine engine({salt, dust}, Show::Together);
        dust->prune(plain.oldest().advanced(8));
        engine.seek(0.5);
        engine.offer({step.advanced(8), {}}, Species::Dust);
        QVERIFY(engine[Species::Salt].window() == engine[Species::Dust].window());
        QCOMPARE(engine.phase() == 0.5, engine.window() == plain);
    }

    void twoLayersShowOnlyDaysBothHave() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), dust = filled(Species::Dust, folder.path());
        const FieldWindow next{step.advanced(1), {}};
        Engine engine({salt, dust}, Show::Together);
        const auto both = [&](const FieldWindow &w) { return engine[Species::Salt].window() == w && engine[Species::Dust].window() == w; };
        engine.seek(0.5);
        const Moment moment = engine.advance(0);
        QVERIFY(moment.layers() == (Layers{Species::Salt, Species::Dust}) && moment.path->across && moment.secondPath->across && moment.top == species::sharedTop);
        // Salt is ahead. Both wait on the old days.
        salt->save(flat(0), next.newest);
        engine.offer(next, Species::Salt);
        QVERIFY(restart(engine, 10).window == plain && both(plain) && salt->available().contains(plain.oldest()));
        // Then both move together.
        dust->save(flat(0), next.newest);
        engine.offer(next, Species::Dust);
        QVERIFY(engine.window() == plain);
        QVERIFY(restart(engine, 20).window == next && both(next));
    }

    /// At every speed the last picture before a gap is gone by the time the date reaches the missing field.
    void noPictureStandsUnderAnotherDate() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), whole = filled(Species::Dust, folder.path());
        const ModelStep gap = plain.oldest().advanced(100);
        QVERIFY(QFile::remove(whole->file({gap, {}})));
        const auto dust = std::make_shared<FieldStore>(Species::Dust, whole->folder);
        for (const auto &[show, speed] : {std::pair(Show::Together, 2.0), {Show::Dust, 2}, {Show::Dust, 8}}) {
            Engine engine({salt, dust}, show);
            engine.secondsPerDay = speed;
            engine.seek(96.0 / 239);
            double time = 0, seen = 0, after = 0;
            Moment last = engine.advance(0);
            while (engine.phase() * 239 < 106) {
                time += 1.0 / 60;
                const Moment m = engine.advance(time);
                const auto now = plain.bracket(m.phase);
                if (m.pair) QVERIFY(m.pair->a == now.a && std::abs(m.pair->mix - now.mix) < 1e-9);
                else QCOMPARE(m.saltOpacity, 0.0);
                QVERIFY2(std::abs(m.saltOpacity - last.saltOpacity) < 0.25, "no jump");
                if (now.a == gap || now.b == gap) QVERIFY(!m.pair);
                if (now.b < gap) seen = std::max(seen, m.saltOpacity);
                if (now.a > gap) after = m.saltOpacity;
                last = m;
            }
            QVERIFY(seen > 0.99 && after > 0.3);
            // Exactly at its own time a field beside the gap needs no other.
            for (const int near : {99, 101}) {
                engine.seek(near / 239.0);
                const Moment m = engine.advance(time + 1000);
                QVERIFY(m.pair && m.saltOpacity == 1 && plain.oldest().distance(m.pair->mix < 0.5 ? m.pair->a : m.pair->b) == near);
                QVERIFY(std::min(m.pair->mix, 1 - m.pair->mix) < 1e-6);
            }
        }
    }

    /// Most fields do not fall on a whole number when their place in the loop is worked out, and a still shows each one in full.
    void aStillBesideAGapShowsItsField() {
        const QTemporaryDir folder;
        std::vector<int> some;
        for (const int i : range(0, 239)) if (i < 40 || i >= 200 || i % 2) some.push_back(i - 239);
        Engine engine({stored(Species::Salt, folder.path(), some)});
        for (int k = 41; k < 199; k += 2) {
            engine.seek(k / 239.0);
            const Moment m = engine.advance(k * 100);
            QVERIFY2(m.pair && m.saltOpacity == 1, qPrintable(QString::number(k)));
        }
    }

    /// A forecast whose first field is damaged does not carry on from the analysis.
    void aDamagedJoinLeavesTheForecastOut() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        save(run, *store, step);
        QFile first(store->file({step.advanced(1), run}));
        QVERIFY(first.open(QIODevice::WriteOnly) && first.write(QByteArray(FieldStore::fileSize, char(0xFF))) == FieldStore::fileSize);
        first.close();
        QVERIFY(!Engine({std::make_shared<FieldStore>(Species::Salt, store->folder)}, Show::Salt, true).window()->run);
    }

    /// The estimate is made a few rows at a time. These values are from the version that swept whole grids, near both poles and across the date line.
    void motionIsAsItWasBeforeItWasStreamed() {
        using Half = _Float16;
        constexpr int columns = SALT_MOTION_COLUMNS, rows = SALT_MOTION_ROWS;
        const auto field = [](double t) {
            std::vector<Half> cells(SALT_CELLS);
            for (int y = 0; y < SALT_ROWS; ++y)
                for (int x = 0; x < SALT_COLUMNS; ++x) {
                    const double a = x * 2 * M_PI / 1152, b = y;
                    const double broad = 0.06 * (1 + std::sin(9 * a + 0.021 * b - t)) * (1 + std::cos(14 * a - 0.043 * b + t));
                    cells[size_t(y * SALT_COLUMNS + x)] = Half(broad + 0.03 * (1 + std::sin(31 * a + 0.11 * b - 2 * t)));
                }
            return cells;
        };
        const auto motion = [](const std::vector<Half> &a, const std::vector<Half> &b) {
            std::vector<Half> out(SALT_MOTION_VALUES);
            salt_motion(species::core(Species::Salt), reinterpret_cast<const uint16_t *>(a.data()), reinterpret_cast<const uint16_t *>(b.data()), reinterpret_cast<uint16_t *>(out.data()));
            return out;
        };
        const auto a = field(0), b = field(0.3), moved = motion(a, b);
        struct Known { int x, y; double east, north; };
        for (const auto &[x, y, east, north] : std::initializer_list<Known>{
                 {0, 9, 0.0797, 0.1989}, {575, 9, 0.0795, 0.1993}, {288, 10, 0.1624, 0.4353}, {0, 40, -0.5283, 5.9492}, {575, 40, -0.5210, 5.9336}, {288, 120, -0.3330, 5.9844},
                 {1, 180, -0.5112, 5.9023}, {574, 250, -0.4465, 5.9570}, {288, 330, 0.3110, 5.1836}, {0, 350, 0.0141, 0.6396}, {288, 351, 0.1510, 0.1490}, {575, 351, 0.0187, 0.3044}}) {
            const size_t i = size_t(2 * (y * columns + x));
            QVERIFY2(std::abs(double(moved[i]) - east) < 0.01 && std::abs(double(moved[i + 1]) - north) < 0.01,
                     qPrintable(QString("%1, %2: %3, %4").arg(x).arg(y).arg(double(moved[i])).arg(double(moved[i + 1]))));
        }
        // Upside down, the same movement goes the other way, to every row.
        const auto flipped = [](const std::vector<Half> &cells) {
            std::vector<Half> out;
            for (int y = SALT_ROWS - 1; y >= 0; --y) out.insert(out.end(), cells.begin() + y * SALT_COLUMNS, cells.begin() + (y + 1) * SALT_COLUMNS);
            return out;
        };
        const auto other = motion(flipped(a), flipped(b));
        double worst = 0;
        for (int y = 0; y < rows; ++y)
            for (int x = 0; x < columns; ++x) {
                const size_t here = size_t(2 * (y * columns + x)), there = size_t(2 * ((rows - 1 - y) * columns + x));
                worst = std::max({worst, std::abs(double(moved[here]) - double(other[there])), std::abs(double(moved[here + 1]) + double(other[there + 1]))});
            }
        QVERIFY2(worst < 0.03, qPrintable(QString::number(worst)));
    }

    /// The join is looked at again each time the days move on, on both sides.
    void aJoinIsCheckedAgainWhenTheDaysMoveOn() {
        const QByteArray bad(FieldStore::fileSize, char(0xFF));
        const auto write = [&](const QString &path) { QFile file(path); return file.open(QIODevice::WriteOnly) && file.write(bad) == bad.size(); };
        {
            const QTemporaryDir folder;
            const auto store = filled(Species::Salt, folder.path());
            save(run, *store, step);
            QCOMPARE(store->runs(step).size(), 1u);
            store->save(flat(0), step.advanced(1));
            QVERIFY(write(store->file({step.advanced(2), run})));
            QVERIFY2(store->runs(step.advanced(1)).empty(), "a damaged forecast field");
        }
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        save(run, *store, step);
        QFile::remove(store->file({step, {}}));
        QVERIFY(write(store->file({step, {}})));
        QVERIFY2(FieldStore(Species::Salt, store->folder).runs(step).empty(), "a damaged analysis");
    }

    /// A still exactly at its field is drawn whatever its neighbors hold.
    void aStillBesideADamagedFieldShowsItsField() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        for (const int k : {99, 101}) {
            QFile file(store->file({plain.oldest().advanced(k), {}}));
            file.remove();
            QVERIFY(file.open(QIODevice::WriteOnly) && file.write(QByteArray(FieldStore::fileSize, char(0xFF))) == FieldStore::fileSize);
        }
        Engine engine({store});
        QCOMPARE(store->available().size(), 240);
        engine.seek(100.0 / 239);
        const Moment m = engine.advance(0);
        QVERIFY(m.pair && m.saltOpacity == 1 && store->field(plain.id(m.pair->a)) && store->field(plain.id(m.pair->b)));
    }

    /// A file named for the year 9999 must not make the search long, and the days both have may end at neither layer's newest field.
    void twoLayersMeetBeforeAStrayField() {
        const QTemporaryDir folder;
        const int far = int(step.distance(*ModelStep::at(at(u"9998-12-31T01:30:00Z"_s))));
        auto some = range(-240, -1), others = some;
        for (const int k : {0, far}) some.push_back(k);
        others.push_back(1);
        const auto salt = stored(Species::Salt, folder.path(), some), dust = stored(Species::Dust, folder.path(), others);
        QElapsedTimer timer;
        timer.start();
        QVERIFY(Engine({salt, dust}, Show::Together).window()->newest == step.advanced(-1));
        QVERIFY(timer.elapsed() < 2000);
    }

    /// What the forecast says must not change a picture of the past.
    void aForecastLeavesTheAnalysisAlone() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        save(run, *store, step);
        Engine engine({store}, Show::Salt, true);
        QVERIFY(engine.window()->run == run);
        engine.seek(238.5 / 279);
        const Moment past = engine.advance(0);
        QVERIFY(past.path->before && past.path->across && !past.path->after);
        engine.seek(239.5 / 279);
        QVERIFY(engine.advance(100).path->after);
    }

    /// One layer two fields ahead and the other one: the day both have is shown, not the day they started from.
    void twoLayersMoveToTheNewestDayBothHave() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), dust = filled(Species::Dust, folder.path());
        Engine engine({salt, dust}, Show::Together);
        // Neither offers the day that both have.
        for (const int k : {1, 3}) salt->save(flat(0), step.advanced(k));
        for (const int k : {1, 2}) dust->save(flat(0), step.advanced(k));
        engine.offer({step.advanced(3), {}}, Species::Salt);
        engine.offer({step.advanced(2), {}}, Species::Dust);
        engine.seek(0.9999);
        for (int i = 0; i <= 60; ++i) engine.advance(i / 30.0);
        for (const Species s : {Species::Salt, Species::Dust}) QVERIFY(engine[s].window()->newest == step.advanced(1));
    }

    void aFieldMissingFromOneLayerHidesBoth() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), whole = filled(Species::Dust, folder.path());
        QFile::remove(whole->file({plain.bracket(0.5).a, {}}));
        Engine engine({salt, std::make_shared<FieldStore>(Species::Dust, whole->folder)}, Show::Together);
        engine.seek(0.5);
        QVERIFY(!engine.advance(0).pair);
        engine.seek(0.4);
        QVERIFY(engine.advance(1).pair);
    }

    void choosingTwoLayersFadesAndLinesUpTheirDays() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), dust = filled(Species::Dust, folder.path());
        // Dust was last looked at one field ago.
        const FieldWindow next{step.advanced(1), {}};
        salt->save(flat(0), next.newest);
        salt->prune(next.oldest());
        Engine engine({salt, dust});
        QVERIFY(engine.window() == next && engine[Species::Dust].window() == plain);
        engine.seek(0.5);
        Moment last = engine.advance(0);
        double time = 0;
        const Layers both{Species::Salt, Species::Dust};
        for (const auto &[show, layers] : {std::pair(Show::Together, both), {Show::Dust, {Species::Dust}}, {Show::Together, both}, {Show::Turns, {Species::Salt}}}) {
            engine.setShow(show);
            for (int i = 0; i < 300; ++i) {
                const Moment moment = engine.advance(time += 1.0 / 60);
                if (moment.layers() != last.layers()) QVERIFY(last.saltOpacity < 0.02 && moment.saltOpacity < 0.05);
                if (moment.second) {
                    QVERIFY(engine[Species::Salt].window() == engine[Species::Dust].window());
                    for (const auto &store : {salt, dust}) if (moment.pair) QVERIFY(store->available().contains(moment.pair->a) && store->available().contains(moment.pair->b));
                }
                last = moment;
            }
            QVERIFY(last.layers() == layers && last.saltOpacity > 0.95);
        }
    }

    void aNewWindowKeepsTheDateWhileBothLoad() {
        const QTemporaryDir folder;
        const auto salt = stored(Species::Salt, folder.path(), range(-231, 0)), dust = stored(Species::Dust, folder.path(), range(-231, 0));
        const FieldWindow next{step.advanced(8), {}};
        Engine engine({salt, dust}, Show::Together);
        for (const int i : range(1, 8)) salt->save(flat(0), step.advanced(i));
        engine.seek(0.5);
        const ModelStep date = engine.window()->bracket(engine.phase()).a;
        engine.offer(next, Species::Salt);
        QVERIFY(engine[Species::Salt].window() == next && engine[Species::Dust].window() == next);
        // Both were still loading, so the date on screen stays.
        QVERIFY(next.bracket(engine.phase() + 1e-9).a == date);
    }

    void twoLayersShowAForecastOnlyFromOneRun() {
        const QTemporaryDir folder;
        const ForecastRun older = ForecastRun::dayOf(step.advanced(-8));
        const auto salt = filled(Species::Salt, folder.path()), dust = filled(Species::Dust, folder.path());
        const auto window = [&](bool on = true) {
            Engine engine({salt, dust}, Show::Together, on);
            return engine[Species::Salt].window() == engine[Species::Dust].window() ? engine.window() : std::nullopt;
        };
        save(run, *salt, step);
        QVERIFY2(window() == plain, "dust has no run");
        QVERIFY2(Engine({salt, dust}, Show::Salt, true).window()->run == run, "salt alone still has its own");
        save(older, *dust, step);
        QVERIFY2(window() == plain, "two different runs");
        QVERIFY2(salt->runs(step) == std::vector{run} && dust->runs(step) == std::vector{older}, "neither run is lost");
        // A run both have, though salt also has a newer one.
        save(older, *salt, step);
        QVERIFY(salt->withForecast(plain).run == run && window() == (FieldWindow{step, older}) && salt->runs(step) == (std::vector{run, older}));
        // Dust's copy does not meet the analysis.
        save(run, *dust, step, {1});
        QVERIFY(window()->run == older);
        save(run, *dust, step);
        QVERIFY(window(false) == plain && window()->run == run);
    }

    void twoLayersAgreeThroughTheForecast() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), dust = filled(Species::Dust, folder.path());
        save(run, *salt, step);
        save(run, *dust, step, {20});
        Engine engine({salt, dust}, Show::Together, true);
        for (const double phase : {0.2, 0.7713, 0.772, 0.8, 0.95}) {
            engine.seek(phase);
            const Moment m = engine.advance(phase * 1000);
            QVERIFY(m.layers().size() == 2 && m.window->run == run && m.pair);
            QCOMPARE(m.run.has_value(), m.pair->a > step || (m.pair->b > step && m.pair->mix > 0));
            QVERIFY(m.path->across && m.secondPath->across);
        }
        // A forecast field only dust lacks hides both.
        engine.seek((239 + 19.5) / 279);
        engine.secondsPerDay = 1e9;
        Moment moment = engine.advance(2000);
        for (int i = 1; i <= 100; ++i) moment = engine.advance(2000 + i / 5.0);
        QVERIFY(moment.saltOpacity < 0.01);
    }

    void theForecastOptionReachesBothLayers() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path()), dust = filled(Species::Dust, folder.path());
        for (const auto &store : {salt, dust}) save(run, *store, step);
        Engine engine({salt, dust}, Show::Together);
        const auto agree = [&] { return engine[Species::Salt].window() == engine[Species::Dust].window(); };
        engine.seek(0.5);
        engine.advance(0);
        engine.setIncludesForecast(true);
        QVERIFY2(agree() && engine.window() == plain && engine.nextRun() == run, "waits for the restart");
        QVERIFY(restart(engine, 10).window->run == run && agree());
        // Off during the analysis, at once and for both.
        engine.seek(0.4);
        const auto label = engine.advance(20).label;
        engine.setIncludesForecast(false);
        Moment now = engine.advance(20);
        QVERIFY(agree() && engine.window() == plain && now.label == label && now.saltOpacity > 0.99);
        // Off during the forecast: both fade, then the loop restarts.
        engine.setIncludesForecast(true);
        restart(engine, 30);
        engine.seek(0.9);
        Moment last = engine.advance(40);
        QVERIFY(last.run == run);
        engine.setIncludesForecast(false);
        for (int i = 1; i <= 300; ++i) {
            now = engine.advance(40 + i / 60.0);
            QVERIFY(agree() && std::abs(now.saltOpacity - last.saltOpacity) < 0.05);
            if (now.window != last.window) QVERIFY(last.saltOpacity < 0.02);
            last = now;
        }
        QVERIFY(agree() && engine.window() == plain && !last.run);
    }

    void leavingTheSharedViewBringsBackALayersOwnForecast() {
        const QTemporaryDir folder;
        const auto salt = filled(Species::Salt, folder.path());
        save(run, *salt, step);
        Engine engine({salt, filled(Species::Dust, folder.path()), filled(Species::Vapor, folder.path())}, Show::Together, true);
        engine.paused = true;
        engine.seek(0.5);
        const Moment before = engine.advance(0);
        QVERIFY(!before.window->run);
        engine.setShow(Show::Salt);
        Moment moment = engine.advance(1);
        QVERIFY(moment.layers() == Layers{Species::Salt} && moment.window->run == run && moment.label == before.label && !moment.top);
        engine.setShow(Show::Together);
        moment = engine.advance(2);
        QVERIFY(moment.second == Species::Dust && !moment.window->run && moment.label == before.label);
        // Vapor is always alone.
        engine.setShow(Show::Vapor);
        moment = engine.advance(3);
        QVERIFY(moment.layers() == Layers{Species::Vapor} && !moment.run && !moment.top);
    }

    // First load

    /// A layer chosen for the first time gets its window while the globe is turning.
    void aLayerArrivingDoesNotJumpTheGlobe() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path()), none(Species::Dust, folder)});
        engine.seek(0.4);
        engine.advance(0);
        engine.setShow(Show::Dust);
        Moment last = engine.advance(0);
        for (int i = 1; i <= 300; ++i) last = engine.advance(i / 60.0);
        QVERIFY(last.species == Species::Dust && !last.window);
        engine.offer(plain, Species::Dust);
        const Moment next = engine.advance(301.0 / 60);
        // No field has arrived, so the date waits clear of the faded start.
        QVERIFY(next.phase < 0.02 && next.isWaiting && apart(next.longitude, last.longitude) < 0.1);
    }

    /// While paused nothing moves on, so a layer that arrives must show at once.
    void aLayerArrivingWhilePausedIsVisible() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path()), none(Species::Dust, folder)});
        engine.seek(0.4);
        engine.advance(0);
        engine.paused = true;
        engine.setShow(Show::Dust);
        const Moment before = engine.advance(1);
        QVERIFY(before.species == Species::Dust && before.saltOpacity == 0);
        for (ModelStep s = plain.oldest(); s <= step; s = s.advanced(1)) engine.store(Species::Dust).save(flat(0), s);
        engine.offer(plain, Species::Dust);
        const Moment after = engine.advance(60);
        QVERIFY(after.saltOpacity > 0.99 && after.pair && apart(after.longitude, before.longitude) < 0.001);
    }

    void aFirstLoadNeverPlaysAheadOfItsData() {
        const QTemporaryDir folder;
        Engine engine({none(Species::Rain, folder)}, Show::Rain);
        int dark = 0;
        std::set<QString> dates;
        firstLoad(engine, Species::Rain, 400, {}, [&](const Moment &moment, double time) {
            if (time > 10 && moment.saltOpacity < 0.9) ++dark;
            if (moment.label) dates.insert(*moment.label);
        });
        QVERIFY2(dark < 160, qPrintable(u"%1 seconds of a blank globe"_s.arg(dark / 20.0)));
        QVERIFY2(dates.size() > 100, "the dates go on as fields arrive");
    }

    /// Fields NASA will not give must not stop a first load.
    void aFirstLoadPassesFieldsThatFail() {
        const QTemporaryDir folder;
        Engine engine({none(Species::Carbon, folder)}, Show::Carbon);
        const ModelStep oldest = plain.oldest();
        std::set<QString> dates;
        firstLoad(engine, Species::Carbon, 120, {oldest.advanced(10), oldest.advanced(11), oldest.advanced(25)}, [&](const Moment &moment, double) {
            if (moment.label) dates.insert(*moment.label);
        });
        QVERIFY(engine.phase() * 239 > 27 && dates.size() > 25);
    }

    /// Rain was left at 63 fields. Coming back must show them at once, not wait where the last layer was.
    void aHalfLoadedLayerStartsWhereItHasData() {
        const QTemporaryDir folder;
        std::vector<int> here = range(-239, -177);
        here.push_back(0);   // the newest field anchors the same 30 days
        Engine engine({filled(Species::Salt, folder.path()), stored(Species::Rain, folder.path(), here)});
        engine.seek(0.8);
        Moment last = engine.advance(0);
        const double turn = last.longitude;
        engine.setShow(Show::Rain);
        for (int i = 1; i <= 120; ++i) {
            const Moment moment = engine.advance(i / 60.0);
            QVERIFY2(apart(moment.longitude, last.longitude) < 0.2, "the globe never jumps");
            last = moment;
        }
        QVERIFY(last.species == Species::Rain && last.pair && last.saltOpacity > 0.9 && !last.isWaiting && last.label);
        QVERIFY(last.loaded == (std::vector<std::pair<int, int>>{{0, 62}, {239, 239}}));
        QVERIFY(engine.status() == u"Loading rain and snow, 64 of 240 fields"_s && engine.statuses().size() == 1);
        QVERIFY2(std::abs(std::remainder(last.longitude - turn, 360) + 3) < 0.2, "and turns at its usual speed");
    }

    /// The words of a layer go with its picture, and the next layer's never stand beside the last one's globe.
    void wordsLeaveWithTheirLayer() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Vapor, folder.path()), none(Species::SulfateNitrate, folder)}, Show::Vapor);
        engine.seek(0.4);
        Moment last = engine.advance(0);
        double changed = 0;
        engine.setShow(Show::SulfateNitrate);
        for (int i = 1; i <= 120; ++i) {
            const Moment moment = engine.advance(i / 60.0);
            if (moment.species != last.species) {
                QVERIFY(last.captions < 0.02 && last.saltOpacity < 0.02);
                changed = i / 60.0;
            }
            if (moment.species == Species::Vapor) QVERIFY(moment.captions < moment.saltOpacity + 0.05);
            last = moment;
        }
        QVERIFY2(changed > 0 && changed < 0.8, "and the change is quick");
        QVERIFY(last.isWaiting && !last.label && last.captions > 0.99);
        QVERIFY(engine.status() == u"Loading sulfate and nitrate, 0 of 240 fields"_s);
        engine[Species::SulfateNitrate].problem = u"No internet connection. Trying again soon"_s;
        QVERIFY(engine.status() == u"No internet connection. Trying again soon"_s);
    }

    void aWholeLayerSaysNothingAboutLoading() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Rain, folder.path())}, Show::Rain);
        engine[Species::Rain].problem = u"NASA's server is not answering. Trying again soon"_s;
        const Moment moment = engine.advance(0);
        QVERIFY(!engine.status() && !moment.loaded && !moment.isWaiting && moment.captions == 1);
    }

    /// Quit with 63 fields and opened again after NASA published more.
    void aRelaunchedFirstLoadGoesOn() {
        const QTemporaryDir folder;
        Engine engine({stored(Species::Rain, folder.path(), range(-241, -177))}, Show::Rain);
        QVERIFY(engine.window()->newest == plain.oldest().advanced(62));
        engine.advance(0);
        engine.offer(plain, Species::Rain);
        QVERIFY(engine.window() == plain && engine.status() == u"Loading rain and snow, 63 of 240 fields"_s);
        for (int i = 1; i <= 60; ++i) engine.advance(i / 60.0);
        QVERIFY(!engine.advance(1.02).isWaiting);
    }

    /// NASA stops answering after 45 fields: the last tries fail and the rest is never asked for.
    void anOutageNeverLeavesAnEmptyGlobe() {
        const QTemporaryDir folder;
        Engine engine({stored(Species::Rain, folder.path(), range(-239, -195))}, Show::Rain);
        engine.offer(plain, Species::Rain);
        for (const int i : range(45, 55)) engine[Species::Rain].failed.insert(plain.oldest().advanced(i));
        int dark = 0;
        double time = 0;
        const auto play = [&](int seconds) { for (int i = 0; i < seconds * 20; ++i) if (engine.advance(time += 0.05).saltOpacity < 0.5) ++dark; };
        play(300);
        QVERIFY2(dark < 80 && engine.phase() * 239 < 45, qPrintable(u"%1 seconds of a blank globe"_s.arg(dark / 20.0)));
        // Even from inside the gap it finds its way back.
        engine.seek(50.0 / 239);
        dark = 0;
        play(20);
        QVERIFY2(dark < 120, qPrintable(u"%1 seconds of a blank globe"_s.arg(dark / 20.0)));
    }

    /// Forecast fields that are missing were never promised, so the loop passes them even while analysis fields are still loading.
    void aMissingForecastFieldNeverStopsAFirstLoad() {
        const QTemporaryDir folder;
        std::vector<int> here = range(-239, 0);
        here.erase(here.begin() + 40, here.begin() + 46);
        const auto store = stored(Species::Salt, folder.path(), here);
        save(run, *store, step, {20});
        Engine engine({store}, Show::Salt, true);
        for (const int i : range(40, 45)) engine[Species::Salt].failed.insert(plain.oldest().advanced(i));
        QVERIFY(engine.window()->run == run);
        engine.seek(254.0 / 279);
        for (int i = 0; i < 1200; ++i) engine.advance(i / 20.0);
        QVERIFY2(engine.phase() < 0.5, "the loop went on past the hole and started again");
    }

    /// The speeds are true: a day of data takes as many seconds as its name says.
    void aDayTakesAsLongAsItSays() {
        const QTemporaryDir folder;
        const auto store = filled(Species::Salt, folder.path());
        for (const int seconds : {2, 8, 40}) {
            Engine engine({store});
            engine.secondsPerDay = seconds;
            engine.seek(0.1);
            const double before = engine.advance(0).phase;
            double phase = before;
            for (int i = 1; i <= 20 * seconds; ++i) phase = engine.advance(i / 20.0).phase;
            QVERIFY(std::abs((phase - before) * 29.875 - 1) < 1e-6);
        }
    }

    void theGlobeCanStandStill() {
        const QTemporaryDir folder;
        Engine engine({filled(Species::Salt, folder.path())});
        engine.turnsGlobe = false;
        const double turn = engine.advance(0).longitude;
        Moment last;
        for (int i = 1; i <= 100; ++i) last = engine.advance(i / 5.0);
        QVERIFY(last.phase > 0.05 && apart(last.longitude, turn) < 1e-6);
        engine.jumpToNewestDay();
        QVERIFY(std::abs(engine.phase() - 231.0 / 239) < 1e-9 && apart(engine.advance(20).longitude, turn) < 0.01);
    }

    void removesOnlyALayerNotInUse() {
        const QTemporaryDir folder;
        const auto dust = filled(Species::Dust, folder.path());
        save(run, *dust, step);
        Engine engine({filled(Species::Salt, folder.path()), dust});
        QCOMPARE(engine.others(), Layers{Species::Dust});
        engine.remove(Species::Salt);
        QCOMPARE(engine.store(Species::Salt).available().size(), 240);
        engine.remove(Species::Dust);
        QVERIFY(engine.store(Species::Dust).available().isEmpty() && engine.store(Species::Dust).bytesOnDisk() == 0 && !engine[Species::Dust].window());
    }

private:
    /// A layer's first load at the pace measured from NASA: three fields at a time, each 6.6 seconds, against a loop that plays one every 1.8.
    static void firstLoad(Engine &engine, Species species, int seconds, const QSet<ModelStep> &failing, const std::function<void(const Moment &, double)> &each) {
        Track &track = engine[species];
        const QByteArray field = flat(0.1f);
        engine.offer(plain, species);
        std::vector<ModelStep> queue = track.store->missing(plain);
        std::ranges::stable_partition(queue, [next = plain.bracket(engine.phase()).a](const ModelStep &s) { return s >= next; });
        size_t sent = 0;
        double arrived = 0;
        for (int i = 0; i < seconds * 20; ++i) {
            const double time = i / 20.0;
            for (; sent < queue.size() && arrived + 2.2 <= time; ++sent) {
                arrived += 2.2;
                if (failing.contains(queue[sent])) track.failed.insert(queue[sent]); else track.store->save(field, queue[sent]);
            }
            each(engine.advance(time), time);
        }
    }
};
QTEST_GUILESS_MAIN(DataEngine)
#include "data_engine.moc"
