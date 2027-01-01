// Labels, time steps, the loop's window, words and scales.
#include "Look.h"
#include "data_help.h"
#include <cmath>

static const ForecastRun run = ForecastRun::dayOf(step);   // starts 15 Dec 00 UTC, and step is 13:30 that day

class DataSteps : public QObject {
    Q_OBJECT
private slots:
    void matchesServerCalendar() {
        // Time value NASA returned for this field, whose contents match the original 13:30 file.
        QCOMPARE(step.serverDays(), 739966.5625);
        QCOMPARE(step.fileName(), u"20261215_1330.f16"_s);
        QCOMPARE(step.date(), at(u"2026-12-15T13:30:00Z"_s));
    }

    void readsCatalog() {
        const Catalog catalog = Catalog::read(das(u"01:30z27feb2026"_s, 2453));
        QCOMPARE(catalog.newest().label(), u"30 Dec 2026  12:00–15:00 UTC"_s);
        QCOMPARE(catalog.first.distance(step), 2332);
        QVERIFY(throws<FeedError>([] { Catalog::read(u"Attributes {}"_s); }));
    }

    void blendsOnlyNeighbors() {
        const FieldWindow w{step, {}};
        for (int i = 0; i <= 1000; ++i) {
            const auto p = w.bracket(i / 1000.0);
            QVERIFY(p.a.distance(p.b) == 1 && p.a >= w.oldest() && p.b <= w.newest && p.mix >= 0 && p.mix <= 1);
        }
        QVERIFY(w.bracket(1).b == w.newest && w.bracket(1).mix == 1);
    }

    void timesOnScreenAreThePeriodsAveraged() {
        const auto label = [](const QString &text, int offset) { return ModelStep::at(at(text), offset)->label(); };
        QCOMPARE(label(u"2026-12-22T22:30:00Z"_s, 5400), u"22 Dec 2026  21:00–24:00 UTC"_s);
        QCOMPARE(label(u"2027-01-01T01:30:00Z"_s, 5400), u"1 Jan 2027  00:00–03:00 UTC"_s);
        QCOMPARE(label(u"2026-12-22T21:00:00Z"_s, 0), u"22 Dec 2026  21:00 UTC"_s);
        QCOMPARE(step.labelParts(), std::pair(u"15 Dec 2026"_s, u"12:00–15:00 UTC"_s));
        QCOMPARE(step.dayLabel(), u"15 Dec"_s);
        const FieldWindow window{step, {}};
        const double one = 1.0 / window.intervals();
        for (const int i : {0, 7, 100}) {
            QVERIFY(window.shown((i + 0.49) * one).step == window.oldest().advanced(i));
            QVERIFY(window.shown((i + 0.51) * one).step == window.oldest().advanced(i + 1));
        }
        QCOMPARE(window.oldest().date().secsTo(step.date()), qint64(29.875 * 86'400));
    }

    void readsForecastRuns() {
        QVERIFY(run.name() == u"20261215_00" && run.label() == u"15 Dec 2026  00:00 UTC");
        QVERIFY(ForecastRun::named(u"20261215_00"_s) == run);
        QVERIFY(!ForecastRun::named(u"20261215_12"_s) && !ForecastRun::named(u".DS_Store"_s));
        // The time block NASA served for this run on 31 Dec 2026.
        const Catalog catalog = Catalog::read(das(u"22:30z30dec2026"_s, 81));
        const ForecastRun served = *ForecastRun::named(u"20261231_00"_s);
        const ModelStep analysis = served.first.advanced(3);
        QCOMPARE(analysis.label(), u"31 Dec 2026  06:00–09:00 UTC"_s);
        QVERIFY(catalog.covers(served, analysis));
        QVERIFY2(!catalog.covers(run, analysis), "another run's name");
        QVERIFY2(!catalog.covers(served, served.first.advanced(-2)), "a gap after the analysis");
        QVERIFY(catalog.covers(served, served.first.advanced(40)) && !catalog.covers(served, served.first.advanced(41)));
    }

    void theForecastFollowsTheAnalysisWithoutAGap() {
        const FieldWindow w{step, run};
        QVERIFY(w.forecast().size() == 40 && w.oldest().distance(w.last()) == 279);
        for (ModelStep s = w.oldest(); s <= w.last(); s = s.advanced(1)) QCOMPARE(w.id(s).run.has_value(), s > step);
        QVERIFY(w.forecast()[0].step == step.advanced(1));
        for (int i = 0; i <= 1000; ++i) {
            const double phase = i / 1000.0;
            const auto p = w.bracket(phase);
            QVERIFY(p.a.distance(p.b) == 1 && p.a >= w.oldest() && p.b <= w.last() && p.mix >= 0 && p.mix <= 1);
            // Any forecast on screen is called a forecast.
            QCOMPARE(w.shown(phase).run.has_value(), p.a > step || (p.b > step && p.mix > 0));
        }
        QVERIFY(w.shown(w.boundary() - 1e-6).step == step && w.shown(w.boundary() + 1e-6).step == step.advanced(1));
        // The same hour from an analysis, a run and a newer run are three fields, to the renderer too.
        const ForecastRun newer = ForecastRun::dayOf(step.advanced(8));
        const ModelStep next = step.advanced(1);
        QCOMPARE((QSet<qint64>{FieldID{next, {}}.number(), FieldID{next, run}.number(), FieldID{next, newer}.number()}).size(), 3);
        const std::vector<FieldWindow> pairs{{step.advanced(2), {}}, {next, {}}, {step, {}}, w, {next, run}, {step, newer}};
        QVERIFY(pairs[3].pair(step).number() != pairs[1].pair(step).number() && pairs[3].pair(step).number() != pairs[5].pair(step).number());
        QVERIFY(pairs[3].pair(next).number() != pairs[4].pair(next).number() && pairs[4].pair(next).number() != pairs[0].pair(next).number());
    }

    void vaporKeepsItsOwnTimeGrid() {
        const ModelStep noon = *ModelStep::at(at(u"2026-12-15T12:00:00Z"_s), species::timeOffset(Species::Vapor));
        QVERIFY(noon.fileName() == u"20261215_1200.f16" && noon.advanced(1).fileName() == u"20261215_1500.f16");
        QCOMPARE(noon.serverDays(), 739966.5);
        QVERIFY(!ModelStep::at(noon.date()) && !ModelStep::at(step.date(), 0));
        QVERIFY(FieldStore::step(u"20261215_1200.f16"_s, 0) == noon && !FieldStore::step(u"20261215_1200.f16"_s));
        const FieldWindow w{noon, {}};
        QVERIFY(w.oldest().offset == 0 && w.bracket(1).b == noon);
        // The server writes whole hours without minutes, and other hours with them.
        QCOMPARE(Catalog::read(das(u"00z01dec2017"_s, 26540), 0).newest().label(), u"31 Dec 2026  09:00 UTC"_s);
        QCOMPARE(Catalog::read(das(u"03:00z01dec2017"_s, 1), 0).first.fileName(), u"20171201_0300.f16"_s);
        QVERIFY(throws<FeedError>([] { Catalog::read(das(u"00z01dec2017"_s, 5)); }));
        QVERIFY(throws<FeedError>([] { Catalog::read(das(u"01:30z01dec2017"_s, 5), 0); }));
        QVERIFY(throws<FeedError>([] { Catalog::read(das(u"01:30z01abc2017"_s, 5)); }));
        QVERIFY(species::collection(Species::Salt) == u"tavg3_2d_aer_Nx" && species::collection(Species::Vapor) == u"inst3_2d_asm_Nx");
    }

    void onlyRealTimesAreFields() {
        for (const QString &name : {u"20260229_0130"_s, u"20260230_0130"_s, u"20261301_0130"_s, u"20261215_2430"_s, u"20261215_1300"_s, u"20261215_133"_s,
                                    u" 0261215_1330"_s, u"20261215 1330"_s, u"20261215_13 0"_s, u"2026-12-15_13"_s, u"20261215_1330x"_s, u""_s}) {
            QVERIFY2(!FieldStore::step(name + u".f16"_s), qPrintable(name));
        }
        QCOMPARE(FieldStore::step(u"20261215_1330.f16"_s)->fileName(), u"20261215_1330.f16"_s);
        QVERIFY(FieldStore::step(u"20280229_0130.f16"_s) && !FieldStore::step(u"20261215_1330.f32"_s));
    }

    void eachLayerHasItsOwnScale() {
        for (const Species s : species::all()) {
            const auto ticks = species::ticks(s);
            QVERIFY(ticks.front() == species::bottom(s) && ticks.back() == species::top(s) && std::ranges::is_sorted(ticks));
            QVERIFY(salt_scale_position(species::core(s), species::top(s)) == 1 && salt_scale_position(species::core(s), species::bottom(s)) == 0);
            for (const float position : {0.0f, 0.25f, 0.7f, 1.0f}) QVERIFY(std::abs(salt_scale_position(species::core(s), salt_scale_value(species::core(s), position)) - position) < 1e-6f);
            QVERIFY(species::named(species::raw(s)) == s && show::species(*show::named(species::raw(s))) == std::vector{s});
            const QString words = (species::method(s) + QStringList{species::name(s), species::title(s), species::variableNote(s)}).join(u' ').toLower();
            QVERIFY(!words.contains(u"pollution"));
        }
        QCOMPARE(salt_scale_position(SALT_LAYER_SEA_SALT, 0), 0.0f);
        QVERIFY(std::abs(salt_scale_position(SALT_LAYER_SEA_SALT, 0.01f) - 0.2f) < 1e-6f);
    }

    void wordsMatchTheMac() {
        QCOMPARE(species::scaleNote(Species::Vapor), u"Fixed linear scale, clear below 15 kg/m²"_s);
        QCOMPARE(species::legend(Species::Rain).second, u"Log scale, clear below 0.03"_s);
        QCOMPARE(species::variableNote(Species::Carbon), u"OCEXTTAU + BCEXTTAU + BREXTTAU"_s);
        QCOMPARE(species::variableNote(Species::Salt), u"SSEXTTAU, sea salt optical depth"_s);
        QVERIFY(species::mean(Species::Salt, 0.02345f) == u"0.0234" || species::mean(Species::Salt, 0.02345f) == u"0.0235");
        QCOMPARE(species::peak(Species::Rain, 45.25f), QString::asprintf("%.1f", 45.25));
        QVERIFY(species::method(Species::SulfateNitrate).last() == u"Only total aerosol optical depth is assimilated");
        QVERIFY(species::method(Species::AllAerosols).last() == u"Assimilates observations of this total");
        const QString v = QStringList{species::title(Species::Vapor), species::scaleNote(Species::Vapor), species::variableNote(Species::Vapor), species::cadence(Species::Vapor),
                                      species::measure(Species::Vapor).second, species::method(Species::Vapor).join(u' ')}.join(u' ').toLower();
        for (const QString &word : {u"aerosol"_s, u"optical"_s, u"550"_s, u"salt"_s, u"dust"_s}) QVERIFY2(!v.contains(word), qPrintable(word));
        QVERIFY(show::name(Show::Turns) == u"Take Turns" && show::name(Show::Together) == u"Salt and dust" && show::name(Show::Vapor) == u"Water vapor");
        QVERIFY(show::species(Show::Together) == (std::vector{Species::Salt, Species::Dust}) && show::named(u"turns"_s) == Show::Turns && !show::named(u"snow"_s));
    }

    void looks() {
        for (const Palette p : {Palette::ByLayer, Palette::Neon, Palette::Aurora, Palette::Ember, Palette::Soft}) {
            const Look look{.palette = p};
            // One ramp for every layer cannot tell two apart, so two at once keep a hue each.
            QVERIFY(look.core(2).palette != SALT_PALETTE_AURORA && look.core(2).palette != SALT_PALETTE_EMBER);
            QCOMPARE(int(look.core(1).palette), int(p));
            QVERIFY(look::palette(look::raw(p)) == p);
        }
        QVERIFY(look::theme(u"dusk"_s) == Theme::Dusk && look::globe(u"outlines"_s) == Globe::Outlines && look::tilt(u"antarctic"_s) == Tilt::Antarctic && !look::theme(u"mac"_s));
        // City lights are left out of the Day globe on purpose, so nothing there may say they are shown.
        QVERIFY(look::name(Globe::Lights, Theme::Night) == u"City Lights" && look::name(Globe::Lights, Theme::Dusk) == u"City Lights");
        QVERIFY(look::name(Globe::Lights, Theme::Day) != u"City Lights" && look::name(Globe::Outlines, Theme::Day) == u"Outlines");
        QVERIFY(!Look{.theme = Theme::Day}.showsLights() && Look{}.showsLights() && Look{}.latitude() == -14);
        QVERIFY(std::abs(toSRGB(toLinear(0.5f)) - 0.5f) < 1e-6f);
    }
};
QTEST_GUILESS_MAIN(DataSteps)
#include "data_steps.moc"
