// What is written on a screen, and where it is seen. Carried over from TextTests.swift.
#include "FieldStore.h"
#include "NameArt.h"
#include "Panels.h"
#include "PlacesItem.h"
#include "StatsCache.h"
#include "Track.h"
#include <QPainterPath>
#include <QRegularExpression>
#include <QTemporaryDir>
#include <QTest>
#include <QTimeZone>
#include <QtCore/qfloat16.h>
#include <algorithm>
#include <cmath>

namespace {
const std::vector<QSizeF> screens{{1280, 800}, {1440, 900}, {1512, 982}, {1800, 1169}, {1920, 1080}, {2560, 1440}, {3440, 1440}};

struct Screen {
    QByteArray name;
    QSizeF size;
    QRectF free;
    Layout layout;
};

std::vector<Screen> layouts(QSizeF size, const Arrangement &arrangement = {}) {
    const QByteArray s = QByteArray::number(size.width()) + "x" + QByteArray::number(size.height());
    const QRectF bottom(0, 34, size.width(), size.height() - 104), side(70, 34, size.width() - 70, size.height() - 34);
    return {{s + " bottom Dock", size, bottom, Layout(size, bottom, arrangement)}, {s + " side Dock", size, side, Layout(size, side, arrangement)}};
}

/// Fields whose strongest place needs the longest words, and which fill the globe with wide numbers.
std::shared_ptr<FieldStore> store(Species species, const QString &folder, int from = 0, int to = FieldWindow::count, bool run = false) {
    const QString path = folder + "/" + species::folderName(species);
    auto store = std::make_shared<FieldStore>(species, path);
    const QDateTime date(QDate(2026, 12, 30), QTime(13, 30), QTimeZone::UTC);
    const ModelStep newest{ModelStep::at(date)->index, species::timeOffset(species)};
    std::vector<qfloat16> cells(SALT_CELLS, qfloat16(species == Species::Vapor ? 28.88f : 0.0888f));
    // 68.5 N, 128.75 W, or as near as the grid has.
    cells[634 * 1152 + 164] = qfloat16(species == Species::Vapor ? 88.8f : 8.888f);
    const QByteArray field(reinterpret_cast<const char *>(cells.data()), qsizetype(cells.size() * 2));
    const FieldWindow window{newest, std::nullopt};
    for (int i = from; i < to; ++i) store->save(field, window.oldest().advanced(i));
    if (run) {
        const ForecastRun r = ForecastRun::dayOf(newest.advanced(1));
        for (int i = 1; i <= FieldWindow::forecastCount; ++i) store->forecast(r)->save(field, newest.advanced(i));
    }
    return std::make_shared<FieldStore>(species, path);
}

std::vector<std::shared_ptr<FieldStore>> stores(Show show, const QString &folder, int from = 0, int to = FieldWindow::count, bool run = false) {
    std::vector<std::shared_ptr<FieldStore>> out;
    for (Species s : show::species(show)) out.push_back(store(s, folder, from, to, run));
    return out;
}

ScreenState state(Engine &engine, const Screen &screen, Look look = {}, std::optional<QString> status = {}) {
    ScreenState s;
    s.engine = &engine;
    s.moment = engine.advance(0);
    s.look = look;
    s.size = screen.size;
    s.free = screen.free;
    s.arrangement = screen.layout.arrangement;
    s.scale = 2;
    s.status = status ? status : engine.status();
    return s;
}

bool update(Panels &panels, const ScreenState &s) {
    return panels.update(s, [&](Species species) -> StatsCache & { return s.engine->statistics(species); });
}

struct Seen {
    QString text;
    int size;
    QRectF ink;        // in text points of the whole screen
    double baseline;
    QColor color;
    QString what() const { return QStringLiteral("\"%1\" x %2 to %3, baseline %4").arg(text).arg(ink.left()).arg(ink.right()).arg(baseline); }
};

std::vector<Seen> seen(const Panels &panels) {
    std::vector<Seen> out;
    for (const Piece &p : panels.pieces())
        if (p.kind == Piece::Text && !p.hidden && !p.text.isEmpty() && panels.opacity(p.group) > 0)
            out.push_back({p.text, p.size, p.ink, p.seenBaseline, p.color});
    return out;
}

/// Everything written on a screen at one moment.
std::vector<Seen> written(Engine &engine, const Screen &screen, Look look = {}, std::optional<QString> status = {}) {
    const ScreenState s = state(engine, screen, look, status);
    // Once is enough for each engine.
    if (const auto window = engine.window())
        for (Species species : s.moment.layers())
            if (engine.statistics(species).values().isEmpty()) engine.statistics(species).computeNow(*window);
    Panels panels;
    update(panels, s);
    return seen(panels);
}

bool matches(const QString &text, const char *pattern) {
    return QRegularExpression(QRegularExpression::anchoredPattern(QString::fromUtf8(pattern))).match(text).hasMatch();
}

/// The rules every screen keeps.
QStringList problems(const std::vector<Seen> &all, const Screen &screen) {
    QStringList out;
    const Layout &layout = screen.layout;
    QRectF blocks = layout.timeline.united(layout.scale);
    for (const auto &r : {layout.sources, layout.data, layout.statistics})
        if (r) blocks = blocks.united(*r);
    const double left = blocks.left(), right = blocks.right(), near = std::max(0.6, 0.5 / layout.zoom + 0.01);
    const double middle = layout.center.x() / layout.zoom, column = right - Layout::labelWidth;
    for (const Seen &t : all) {
        // The first glyphs of a column are in line, whatever their size, and so are the last at the edge of the screen.
        // Words that only happen to end near the end of a column are ragged, not out of line.
        const bool isDay = matches(t.text, "\\d+ [A-Z][a-z]{2}"), startsRight = std::abs(t.ink.left() - column) < 6 && std::abs(t.ink.right() - right) > near;
        const struct { const char *edge; double x, reach; bool counts; } edges[] = {
            {"left", left, t.ink.left(), true}, {"right column", column, t.ink.left(), startsRight},
            {"timeline end", layout.timeline.right(), t.ink.right(), isDay}, {"right", right, t.ink.right(), !startsRight}};
        for (const auto &e : edges)
            if (e.counts && std::abs(e.reach - e.x) > near && std::abs(e.reach - e.x) < 6)
                out << QStringLiteral("%1 edge off by %2: %3").arg(e.edge).arg(e.reach - e.x).arg(t.what());
        if (t.ink.left() < left - near || t.ink.right() > right + near) out << "outside the columns: " + t.what();
        // The nearest point of the words to the globe.
        const QRectF r(t.ink.topLeft() * layout.zoom, t.ink.size() * layout.zoom);
        const double x = std::min(std::max(layout.center.x(), r.left()), r.right()), y = std::min(std::max(layout.center.y(), r.top()), r.bottom());
        if (std::hypot(x - layout.center.x(), y - layout.center.y()) < layout.radius + 6) out << "over the globe: " + t.what();
        if (r.left() < 0 || r.top() < 0 || r.right() > screen.size.width() || r.bottom() > screen.size.height()) out << "off the screen: " + t.what();
        if (t.size < 12) out << "too small: " + t.what();
    }
    for (size_t i = 0; i < all.size(); ++i) {
        for (size_t j = i + 1; j < all.size(); ++j) {
            const Seen &a = all[i], &b = all[j];
            // Lines that nearly share a baseline share it, in one row and across the globe.
            // Ticks stand where their values are.
            const double apart = std::abs(a.baseline - b.baseline);
            const bool isTick = (a.size == 12 && matches(a.text, "[\\d.]+\\+?")) || (b.size == 12 && matches(b.text, "[\\d.]+\\+?"));
            if (!isTick && apart > near && apart < 5) out << QStringLiteral("baselines %1 apart: %2 and %3").arg(apart).arg(a.what(), b.what());
            if (a.ink.adjusted(-4, -1, 4, 1).intersects(b.ink)) out << "too close: " + a.what() + " and " + b.what();
        }
    }
    // The lines of one block of small text are evenly spaced.
    const auto isLeft = [&](const Seen &t) { return t.ink.center().x() < middle; };
    for (bool side : {true, false}) {
        for (const char *heading : {"SOURCES", "HOW IT IS MADE"}) {
            const auto top = std::find_if(all.begin(), all.end(), [&](const Seen &t) { return t.text == heading && isLeft(t) == side; });
            if (top == all.end()) continue;
            std::vector<double> lines, gaps;
            for (const Seen &t : all)
                if (isLeft(t) == side && t.baseline > top->baseline + 2 && t.baseline < top->baseline + 85) lines.push_back(t.baseline);
            std::sort(lines.begin(), lines.end());
            for (size_t i = 1; i < lines.size(); ++i) gaps.push_back(lines[i] - lines[i - 1]);
            if (gaps.empty()) continue;
            const auto [least, most] = std::minmax_element(gaps.begin(), gaps.end());
            if (*most - *least > near) out << QStringLiteral("uneven lines under %1: %2 to %3").arg(heading).arg(*least).arg(*most);
        }
    }
    return out;
}

/// The events' credit and its heading, which the names' layer writes.
std::vector<Seen> reported(Engine &engine, const Screen &screen, const std::vector<NaturalEvent> &events, bool showsPanels) {
    PlacesItem item;
    item.setEvents(events);
    ScreenState s = state(engine, screen);
    s.showsPanels = showsPanels;
    s.showsPlaces = false;
    s.isStill = true;
    s.center = screen.layout.center;
    s.radius = screen.layout.radius;
    item.setState(s);
    std::vector<Seen> out;
    for (const auto &line : item.credit()) {
        const bool isHeading = line.text == "EVENTS";
        const int size = isHeading ? 12 : int(Layout::text);
        const double width = NameArt(size, isHeading ? QFont::DemiBold : QFont::Normal).width(line.text);
        const QRectF ink(line.isRight ? line.at.x() - width : line.at.x(), line.at.y() - size * 0.75, width, size);
        out.push_back({line.text, size, ink, line.at.y(), s.look.ink(0.9)});
    }
    return out;
}

std::optional<double> baseline(const std::vector<Seen> &all, const QString &start) {
    for (const Seen &t : all)
        if (t.text.startsWith(start)) return t.baseline;
    return {};
}

bool says(const std::vector<Seen> &all, const QString &start) { return baseline(all, start).has_value(); }
bool exactly(const std::vector<Seen> &all, const QString &text) {
    return std::any_of(all.begin(), all.end(), [&](const Seen &t) { return t.text == text; });
}
}

class TextTest : public QObject {
    Q_OBJECT
private slots:
    /// Also without room beside the globe, where it hangs under the numbers.
    void theChartIsTallEnoughToRead() {
        QTemporaryDir folder;
        for (Show show : {Show::Salt, Show::Carbon, Show::Vapor, Show::Together}) {
            Engine engine(stores(show, folder.filePath(show::raw(show)), 0, 3), show);
            auto sizes = screens;
            sizes.insert(sizes.end(), {{1080, 1920}, {1440, 2560}});
            for (const QSizeF &size : sizes) {
                for (const Screen &screen : layouts(size)) {
                    Panels panels;
                    update(panels, state(engine, screen));
                    const QByteArray what = screen.name + " " + show::raw(show).toUtf8();
                    const QRectF line = panels.sparkline();
                    QVERIFY2(line.height() >= 40, what);
                    const Layout &l = screen.layout;
                    const QRectF r(line.topLeft() * l.zoom, line.size() * l.zoom);
                    const double x = std::min(std::max(l.center.x(), r.left()), r.right()), y = std::min(std::max(l.center.y(), r.top()), r.bottom());
                    QVERIFY2(std::hypot(x - l.center.x(), y - l.center.y()) > l.radius + 6, what);
                }
            }
        }
    }

    void wordsLineUpOnEveryScreen() {
        QTemporaryDir folder;
        QStringList failures;
        for (Show show : {Show::Salt, Show::Carbon, Show::Vapor, Show::SulfateNitrate, Show::Together}) {
            Engine engine(stores(show, folder.filePath(show::raw(show))), show);
            engine.seek(0.5);
            const Species first = show::species(show)[0];
            for (const QSizeF &size : screens) {
                for (const Screen &screen : layouts(size)) {
                    const auto all = written(engine, screen);
                    const QString what = show::raw(show) + " " + screen.name;
                    for (const QString &p : problems(all, screen)) failures << what + ": " + p;
                    const auto check = [&](bool ok, const char *rule) { if (!ok) failures << what + ": " + rule; };
                    // Title with title, and sources with how it is made.
                    std::vector<double> titles;
                    for (const Seen &t : all)
                        if (t.size == 28) titles.push_back(t.baseline);
                    check(titles.size() == 2 && std::abs(titles[0] - titles[1]) < 0.6, "titles");
                    // Beside the globe there is one legend, and how it is made is above the sources, level with the chart's heading.
                    const bool isWide = screen.layout.flanks.has_value();
                    const auto other = baseline(all, isWide ? "GLOBAL MEAN" : "SOURCES"), how = baseline(all, "HOW IT IS MADE");
                    check(other && how && std::abs(*other - *how) < 0.6, "heading of how it is made");
                    const auto measure = std::count_if(all.begin(), all.end(), [&](const Seen &t) { return t.text == species::legend(first).first; });
                    check((measure == 1 && !exactly(all, "dimensionless")) || !isWide, "one legend");
                    check(std::any_of(all.begin(), all.end(), [&](const Seen &t) { return t.size == 28 && matches(t.text, "\\d+ \\w+ 2026"); })
                              && std::any_of(all.begin(), all.end(), [](const Seen &t) { return t.text.endsWith(" UTC"); }), "date and time");
                    if (show != Show::Together && !isWide) {
                        const auto a = baseline(all, "30 days"), b = baseline(all, species::title(first).left(12));
                        check(a && b && std::abs(*a - *b) < 0.6, "date line and title");
                    }
                    // The right side is the left side mirrored: its headings and sentences end at the edge of the screen.
                    QStringList mirrored = isWide ? QStringList{"Model output", "Global mean"} : species::method(first) + QStringList{"HOW IT IS MADE"};
                    mirrored += {"Average over", "Values at", "Numbers computed"};
                    for (const Seen &t : all)
                        if (std::any_of(mirrored.begin(), mirrored.end(), [&](const QString &m) { return t.text.startsWith(m); }))
                            if (std::abs(t.ink.right() - screen.layout.scale.right()) >= 0.6) failures << what + ": not mirrored: " + t.what();
                }
            }
        }
        QVERIFY2(failures.isEmpty(), qPrintable(QString::number(failures.size()) + "\n" + failures.mid(0, 30).join("\n")));
    }

    void tickLabelsAreBesideTheirColors() {
        QTemporaryDir folder;
        for (Species species : {Species::Salt, Species::Carbon, Species::Vapor, Species::Rain}) {
            const Show show = *show::named(species::raw(species));
            Engine engine(stores(show, folder.path()), show);
            engine.seek(0.5);
            const Screen screen = layouts(screens[3])[0];
            const double foot = screen.layout.flanks->first.top() + Layout::legendFoot;
            const auto all = written(engine, screen);
            const auto ticks = species::ticks(species);
            for (size_t i = 1; i + 1 < ticks.size(); ++i) {
                const QString words = QString::asprintf("%g", ticks[i]);
                const double y = foot - (Layout::legendFoot - Layout::legendTop) * salt_scale_position(species::core(species), ticks[i]);
                std::vector<Seen> found;
                for (const Seen &t : all)
                    if (t.text == words && t.size == 12) found.push_back(t);
                QVERIFY2(found.size() == 1 && std::abs(found[0].ink.center().y() - y) < 1, qPrintable(species::raw(species) + " " + words));
            }
        }
    }

    void theLongestWordsFit() {
        QTemporaryDir folder;
        QStringList failures;
        for (Show show : {Show::SulfateNitrate, Show::Together}) {
            Engine forecast(stores(show, folder.filePath(show::raw(show)), 0, FieldWindow::count, true), show, true);
            forecast.seek(0.9);
            Engine loading(stores(show, folder.filePath("part-" + show::raw(show)), 207, 240), show);
            for (const QSizeF &size : screens) {
                for (const Screen &screen : layouts(size)) {
                    const auto check = [&](const char *what, const std::vector<Seen> &all, const QStringList &words) {
                        const QString where = QString(what) + ", " + show::raw(show) + " " + screen.name;
                        for (const QString &p : problems(all, screen)) failures << where + ": " + p;
                        for (const QString &w : words)
                            if (!says(all, w)) failures << where + ": does not say " + w;
                    };
                    check("forecast", written(forecast, screen),
                          {"Forecast, ", screen.layout.flanks ? "Run started " : "Forecast, run started ", "Experimental"});
                    const QString error = "NASA's server sent no usable data. Trying again soon";
                    const QString of = show == Show::Together ? "salt and dust" : "sulfate and nitrate";
                    // Before the first field that can be shown, large beside the globe.
                    loading.seek(0.1);
                    check("waiting", written(loading, screen), {"Loading " + of, "13%", "33 of 240 fields", "Waiting for NASA data"});
                    // A blank globe moves to the fields that are here with its next frame.
                    loading.seek(0.1);
                    check("waiting with a problem", written(loading, screen, {}, error), {"13%", "33 of 240 fields", "NASA's server sent"});
                    // Then beside the date.
                    loading.seek(0.9);
                    check("playing", written(loading, screen), {"Loading " + of + ", 33 of 240 fields", "13%"});
                    check("playing with a problem", written(loading, screen, {}, error), {error, "13%"});
                }
            }
        }
        QVERIFY2(failures.isEmpty(), qPrintable(QString::number(failures.size()) + "\n" + failures.mid(0, 30).join("\n")));
    }

    /// Nothing is said about loading once everything is here, and the forecast is not counted as loaded analysis.
    void onlyAFirstLoadHasAPercentage() {
        QTemporaryDir folder;
        const Screen screen = layouts(screens[3])[0];
        Engine whole(stores(Show::Dust, folder.path()), Show::Dust);
        whole.seek(0.5);
        for (const Seen &t : written(whole, screen)) QVERIFY(!t.text.contains("oad") && !t.text.endsWith(" so far"));
        Engine part(stores(Show::Salt, folder.path(), 204, 240, true), Show::Salt, true);
        part.seek(0.78);
        const auto all = written(part, screen);
        QVERIFY(exactly(all, "15%") && exactly(all, "Loading sea salt, 36 of 240 fields"));
        Engine empty({std::make_shared<FieldStore>(Species::Rain, folder.filePath("none"))}, Show::Rain);
        const auto nothing = written(empty, screen);
        QVERIFY(exactly(nothing, "0%") && exactly(nothing, "0 of 240 fields"));
    }

    /// While nothing changes, nothing is written again, on any frame.
    void aStillScreenIsWrittenOnce() {
        QTemporaryDir folder;
        Engine engine(stores(Show::Salt, folder.path()), Show::Salt);
        engine.seek(0.5);
        const Screen screen = layouts(screens[3])[0];
        ScreenState s = state(engine, screen);
        engine.statistics(Species::Salt).computeNow(*engine.window());
        Panels panels;
        QVERIFY(update(panels, s));
        QVERIFY(!update(panels, s));
        s.showsPanels = false;
        QVERIFY(update(panels, s));
        QVERIFY(seen(panels).size() == 1 && says(seen(panels), "GEOS-FP: NASA Goddard · "));
        QVERIFY(!update(panels, s));

        Engine waiting({std::make_shared<FieldStore>(Species::Rain, folder.filePath("none"))}, Show::Rain);
        const ScreenState empty = state(waiting, screen);
        Panels other;
        QVERIFY(update(other, empty));
        QVERIFY(!update(other, empty));
        QVERIFY(exactly(seen(other), "Rain and snow"));
    }

    void aHiddenForecastKeepsItsWord() {
        QTemporaryDir folder;
        Engine engine(stores(Show::Salt, folder.path(), 0, FieldWindow::count, true), Show::Salt, true);
        engine.seek(0.95);
        const Screen screen = layouts(screens[3])[0];
        ScreenState s = state(engine, screen);
        s.showsPanels = false;
        Panels panels;
        update(panels, s);
        const auto all = seen(panels);
        QCOMPARE(all.size(), size_t(2));
        QVERIFY(exactly(all, "Forecast, experimental") && says(all, "GEOS-FP: NASA Goddard · "));
    }

    /// Whatever is hidden or still loading, and however small the screen.
    void aForecastIsAlwaysCalledExperimental() {
        QTemporaryDir folder;
        QStringList failures;
        Engine whole(stores(Show::Salt, folder.filePath("whole"), 0, FieldWindow::count, true), Show::Salt, true);
        Engine part(stores(Show::Salt, folder.filePath("part"), 204, FieldWindow::count, true), Show::Salt, true);
        bool hadSmall = false;
        for (Engine *engine : {&whole, &part}) {
            for (const QSizeF &size : {screens[0], screens[3], QSizeF(1080, 1920), QSizeF(900, 1440), QSizeF(1024, 640), QSizeF(640, 480)}) {
                for (const std::set<Panel> &hidden : {std::set<Panel>{}, {Panel::Timeline}, {Panel::Date}, {Panel::Legend}, {Panel::Timeline, Panel::Date}, {Panel::Timeline, Panel::Legend}, {Panel::Timeline, Panel::Date, Panel::Method, Panel::Legend}}) {
                    for (const bool showsPanels : {true, false}) {
                        for (const Screen &screen : layouts(size, {hidden, {}})) {
                            engine->seek(0.95);
                            ScreenState s = state(*engine, screen);
                            QVERIFY(s.moment.run && s.moment.loaded.has_value() == (engine == &part));
                            s.showsPanels = showsPanels;
                            hadSmall |= !screen.layout.statistics;
                            Panels panels;
                            update(panels, s);
                            const auto all = seen(panels);
                            const QString what = QStringLiteral("%1 %2, %3 hidden, panels %4").arg(engine == &part ? "part" : "whole", screen.name).arg(hidden.size()).arg(showsPanels);
                            const auto any = [&](const char *word) { return std::any_of(all.begin(), all.end(), [&](const Seen &t) { return t.text.contains(word); }); };
                            if (!any("xperimental") || !any("Forecast")) failures << what;
                            // The narrowest had no room for all of it before either.
                            if (size.width() > 640) for (const QString &p : problems(all, screen)) failures << what + ": " + p;
                        }
                    }
                }
            }
        }
        QVERIFY(hadSmall);
        QVERIFY2(failures.isEmpty(), qPrintable(QString::number(failures.size()) + "\n" + failures.mid(0, 30).join("\n")));
    }

    /// Also once the first fields are on screen and more are on their way.
    void aFirstLoadSaysHowFarItIsWithoutTheTimeline() {
        QTemporaryDir folder;
        Engine engine(stores(Show::Salt, folder.path(), 100, 230), Show::Salt);
        engine.seek(0.6);
        const Screen screen = layouts(screens[3], {{Panel::Timeline}, {}})[0];
        QVERIFY(engine.advance(0).loaded);
        const auto all = written(engine, screen, {}, QString("Loading sea salt, 130 of 240 fields"));
        QVERIFY(std::any_of(all.begin(), all.end(), [](const Seen &t) { return t.text.contains("130 of 240"); }));
    }

    /// Every size keeps the rules, smaller words are smaller everywhere, and larger ones never cost the panels.
    void wordsAndGlobeComeInSizes() {
        QTemporaryDir folder;
        QStringList failures;
        auto sizes = screens;
        sizes.push_back({1080, 1920});
        for (Show show : {Show::Carbon, Show::Together}) {
            Engine engine(stores(show, folder.filePath(show::raw(show)), 0, FieldWindow::count, true), show, true);
            engine.seek(0.95);
            for (const QSizeF &size : sizes) {
                const auto usual = layouts(size);
                for (GlobeSize globe : globeSize::all()) {
                    for (TextSize text : textSize::all()) {
                        if (text == TextSize::Standard && globe == GlobeSize::Full) continue;
                        const auto chosen = layouts(size, {{}, {}, text, globe});
                        for (size_t i = 0; i < chosen.size(); ++i) {
                            const Layout &layout = chosen[i].layout, &before = usual[i].layout;
                            const QString what = show::raw(show) + " " + chosen[i].name + " " + textSize::raw(text) + " " + globeSize::raw(globe);
                            for (const QString &p : problems(written(engine, chosen[i]), chosen[i])) failures << what + ": " + p;
                            const auto check = [&](bool ok, const char *rule) { if (!ok) failures << what + ": " + rule; };
                            check(text == TextSize::Small ? layout.zoom < before.zoom - 0.05 : layout.zoom >= before.zoom, "zoom");
                            check(layout.flanks.has_value() == before.flanks.has_value() && layout.data.has_value(), "panels kept");
                            check(globe == GlobeSize::Full ? layout.radius > before.radius * 0.7 : layout.radius <= before.radius * 0.95, "radius");
                            // What can be chosen looks different from every other choice.
                            std::vector<double> radii;
                            for (GlobeSize one : Layout::globeSizes(size, chosen[i].free, {{}, {}, text}))
                                radii.push_back(Layout(size, chosen[i].free, {{}, {}, text, one}).radius);
                            std::sort(radii.begin(), radii.end());
                            for (size_t r = 1; r < radii.size(); ++r) check(radii[r - 1] < radii[r] * 0.97, "choices that look alike");
                        }
                    }
                }
            }
        }
        QVERIFY2(failures.isEmpty(), qPrintable(QString::number(failures.size()) + "\n" + failures.mid(0, 30).join("\n")));
    }

    /// Each row can have its sides the other way around, and every panel can go, without anything touching or leaving its edge.
    void panelsCanChangePlacesAndGo() {
        QTemporaryDir folder;
        QStringList failures;
        for (Show show : {Show::Carbon, Show::Together}) {
            Engine engine(stores(show, folder.filePath(show::raw(show)), 0, FieldWindow::count, true), show, true);
            engine.seek(0.95);
            const Species species = show::species(show)[0];
            const std::set<Row> rows[] = {{Row::Top}, {Row::Middle}, {Row::Bottom}, {Row::Top, Row::Middle, Row::Bottom}};
            for (const QSizeF &size : {screens[0], screens[3], QSizeF(1080, 1920)}) {
                for (const auto &swapped : rows) {
                    for (const Screen &screen : layouts(size, {{}, swapped})) {
                        const auto all = written(engine, screen);
                        QString what = show::raw(show) + " " + screen.name + " swapped";
                        for (Row r : swapped) what += " " + row::raw(r);
                        for (const QString &p : problems(all, screen)) failures << what + ": " + p;
                        const double middle = screen.layout.center.x() / screen.layout.zoom;
                        const auto side = [&](const QString &start, Row row) {
                            const auto t = std::find_if(all.begin(), all.end(), [&](const Seen &t) { return t.text.startsWith(start); });
                            if (t == all.end() || (t->ink.center().x() > middle) != swapped.contains(row)) failures << what + ": wrong side: " + start;
                        };
                        side("GEOS Forward", Row::Top);
                        side("SOURCES", Row::Bottom);
                        // At the right edge the words end there, whatever their size.
                        if (swapped.contains(Row::Top))
                            for (const char *start : {"GEOS Forward", "NASA Goddard Space", "0.3125°"}) {
                                const auto t = std::find_if(all.begin(), all.end(), [&](const Seen &t) { return t.text.startsWith(QString::fromUtf8(start)); });
                                if (t == all.end() || std::abs(t->ink.right() - screen.layout.data->right()) >= 1) failures << what + ": not at the edge: " + start;
                            }
                        if (screen.layout.flanks) side(species::legend(species).first, Row::Middle);
                    }
                }
            }
            // Nor does anything of the chart stay behind, such as the dot on its line.
            const Screen bare = layouts(screens[3], {{Panel::Chart}, {}})[0];
            Panels panels;
            update(panels, state(engine, bare));
            const QRectF area = QRectF(panels.sparkline().topLeft() * 2 * bare.layout.zoom, panels.sparkline().size() * 2 * bare.layout.zoom);
            for (const Piece &p : panels.pieces())
                if (p.group == Piece::Statistics && p.kind == Piece::Picture && !p.hidden && !p.image.isNull() && p.rect.intersects(area))
                    failures << show::raw(show) + " keeps a picture of a hidden chart";
            const std::vector<std::pair<Panel, QString>> marks{
                {Panel::Dataset, "Collection"}, {Panel::Date, "Maximum"}, {Panel::Legend, "Optical depth at 550 nm"}, {Panel::Chart, "GLOBAL MEAN"},
                {Panel::Timeline, "Experimental"}, {Panel::Method, "HOW IT IS MADE"}, {Panel::Sources, "SOURCES"},
                {Panel::Numbers, show == Show::Together ? "Sea salt, global mean" : "Global mean"}};
            for (const auto &[gone, unused] : marks) {
                const Screen without = layouts(screens[3], {{gone}, {}})[0];
                const auto all = written(engine, without);
                for (const QString &p : problems(all, without)) failures << show::raw(show) + " without " + panel::raw(gone) + ": " + p;
                for (const auto &[other, words] : marks)
                    if (says(all, words) != (other != gone)) failures << show::raw(show) + " without " + panel::raw(gone) + ": " + words;
                // The word is there whenever the date panel does not say it.
                if (exactly(all, "Forecast, experimental") != (gone == Panel::Date)) failures << show::raw(show) + " without " + panel::raw(gone) + ": the word";
                // Without the note at the timeline, it is said beside the date.
                if (std::any_of(all.begin(), all.end(), [](const Seen &t) { return t.text.endsWith(" UTC, experimental"); }) != (gone == Panel::Timeline))
                    failures << show::raw(show) + " without " + panel::raw(gone) + ": experimental beside the date";
            }
            // Without room beside the globe the mean and the share stand with the maximum, and each still goes with its own panel.
            const std::vector<std::pair<Panel, QString>> rows_{{Panel::Date, "Maximum"}, {Panel::Date, "Where"}, {Panel::Numbers, "Global mean"},
                                                              {Panel::Numbers, "Area above"}, {Panel::Chart, "GLOBAL MEAN"}};
            for (const std::set<Panel> &hidden : {std::set<Panel>{Panel::Date}, {Panel::Numbers}, {Panel::Date, Panel::Numbers}}) {
                const Screen upright = layouts({1080, 1920}, {hidden, {}})[0];
                const auto all = written(engine, upright);
                for (const QString &p : problems(all, upright)) failures << show::raw(show) + " upright: " + p;
                for (const auto &[panel, words] : rows_)
                    if (says(all, words) == hidden.contains(panel)) failures << show::raw(show) + " upright without " + QString::number(hidden.size()) + ": " + words;
            }
        }
        QVERIFY2(failures.isEmpty(), qPrintable(QString::number(failures.size()) + "\n" + failures.mid(0, 30).join("\n")));
    }

    /// Whatever is off, the data, the map and the events are credited once, and the words touch nothing.
    void theCreditCannotBeHidden() {
        QTemporaryDir folder;
        const auto events = eventfeed::decode(
            R"({"events": [{"id": "1", "title": "A fire", "categories": [{"id": "wildfires"}], "sources": [{"id": "GDACS"}, {"id": "IRWIN"}, {"id": "JTWC"}],
                "geometry": [{"date": "2026-12-20T00:00:00Z", "type": "Point", "coordinates": [0, 0], "magnitudeValue": 9000, "magnitudeUnit": "hectare"}]}]})",
            QDateTime(QDate(2026, 12, 31), QTime(20, 0), QTimeZone::UTC));
        struct Case { std::set<Panel> hidden; std::set<Row> swapped; bool showsPanels; };
        const std::vector<Case> cases{{{}, {}, true}, {{Panel::Sources}, {}, true}, {{Panel::Sources}, {Row::Bottom}, true}, {{}, {}, false}, {{}, {Row::Bottom}, false}};
        QStringList failures;
        for (Show show : {Show::AllAerosols, Show::Together}) {
            Engine engine(stores(show, folder.filePath(show::raw(show)), 0, FieldWindow::count, true), show, true);
            engine.seek(0.95);
            engine.statistics(show::species(show)[0]).computeNow(*engine.window());
            for (const QSizeF &size : {screens[0], screens[3], QSizeF(1080, 1920), QSizeF(900, 1440), QSizeF(1024, 640)}) {
                for (const Case &c : cases) {
                    for (const Screen &screen : layouts(size, {c.hidden, c.swapped})) {
                        ScreenState s = state(engine, screen);
                        s.showsPanels = c.showsPanels;
                        Panels panels;
                        update(panels, s);
                        auto all = seen(panels);
                        for (const Seen &t : reported(engine, screen, events, c.showsPanels)) all.push_back(t);
                        const QString what = QStringLiteral("%1 %2, %3 hidden, %4 swapped, panels %5")
                            .arg(show::raw(show), screen.name).arg(c.hidden.size()).arg(c.swapped.size()).arg(c.showsPanels);
                        const auto credits = std::count_if(all.begin(), all.end(), [](const Seen &t) { return t.text.startsWith("GEOS-FP: NASA Goddard"); });
                        if (credits != 1) failures << what + ": " + QString::number(credits) + " data credits";
                        const QString expected = show == Show::Together ? "Events: NASA EONET reports, approximate" : "Events: GDACS, IRWIN, JTWC via NASA EONET";
                        const auto named = std::count_if(all.begin(), all.end(), [&](const Seen &t) { return t.text == expected; });
                        if (named != 1) {
                            QStringList got;
                            for (const Seen &t : all) if (t.text.startsWith("Events")) got << t.text;
                            failures << what + ": events credit " + got.join(" | ");
                        }
                        for (const QString &p : problems(all, screen)) failures << what + ": " + p;
                    }
                }
            }
        }
        QVERIFY2(failures.isEmpty(), qPrintable(QString::number(failures.size()) + "\n" + failures.mid(0, 30).join("\n")));
    }

    /// The home's line has its own scale, from its own values. The missing field stays a gap, and the forecast is not among them.
    void theChartDrawsTheHomeUnlessTheGlobalMeanIsChosen() {
        QTemporaryDir folder;
        const Place home{"Millcreek", 40.69, -111.88, true};
        const GridCell cell = GridCell::of(home);
        const auto shared = store(Species::Salt, folder.path(), 0, 0);
        const ModelStep newest = ModelStep::at(QDateTime(QDate(2026, 12, 30), QTime(13, 30), QTimeZone::UTC)).value();
        const auto field = [&](float value) {
            std::vector<qfloat16> cells(SALT_CELLS, qfloat16(0.5f));
            cells[size_t(cell.row * SALT_COLUMNS + cell.column)] = qfloat16(value);
            return QByteArray(reinterpret_cast<const char *>(cells.data()), qsizetype(cells.size() * 2));
        };
        for (int i = 0; i < FieldWindow::count; ++i) if (i != 100) shared->save(field(float(i) / 1000), newest.advanced(i - 239));
        for (int i = 1; i <= FieldWindow::forecastCount; ++i) shared->forecast(ForecastRun::dayOf(newest.advanced(1)))->save(field(5), newest.advanced(i));
        Engine engine({std::make_shared<FieldStore>(Species::Salt, shared->folder)}, Show::Salt, true);
        const FieldWindow window = engine.window().value();
        QVERIFY(window.run);
        engine.seek(0.4);
        engine[Species::Salt].home.computeNow(window, cell);
        engine.statistics(Species::Salt).computeNow(window);
        for (const auto &[chart, place, heading] : std::vector<std::tuple<ChartSubject, std::optional<Place>, QString>>{
                 {ChartSubject::Home, home, "MILLCREEK, 30 DAYS"}, {ChartSubject::Global, home, "GLOBAL MEAN, 30 DAYS"}, {ChartSubject::Home, {}, "GLOBAL MEAN, 30 DAYS"}}) {
            const bool isHome = heading.startsWith("M");
            const Screen screen = layouts(screens[3], Arrangement{.chart = chart})[0];
            ScreenState s = state(engine, screen);
            if (place) s.ownCities = {*place};
            Panels panels;
            update(panels, s);
            const auto all = seen(panels);
            QVERIFY(says(all, heading));
            QCOMPARE(says(all, "0.000 to 0.239"), isHome);
            const double k = 2 * screen.layout.zoom;
            const QRectF area(panels.sparkline().topLeft() * k, panels.sparkline().size() * k);
            const Piece *line = nullptr;
            for (const Piece &p : panels.pieces())
                if (p.kind == Piece::Picture && p.group == Piece::Statistics && !p.hidden && p.rect.width() > area.width() * 0.9) line = &p;
            QVERIFY(line);
            int colored = 0, last = 0, gap = 0;
            const QColor own = Look{}.home();
            for (int x = 0; x < line->image.width(); ++x) {
                bool isEmpty = true;
                for (int y = 0; y < line->image.height(); ++y) {
                    const QColor c = line->image.pixelColor(x, y);
                    if (c.alpha() < 128) continue;
                    isEmpty = false;
                    last = x;
                    colored += std::abs(c.red() - own.red()) + std::abs(c.green() - own.green()) + std::abs(c.blue() - own.blue()) < 12;
                }
                gap += isEmpty && x > area.width() * 0.3 && x < area.width() * 0.5;
            }
            QCOMPARE(colored > 100, isHome);
            QVERIFY2(last <= area.width() * window.boundary() + 2 * k, "no forecast in the line");
            QVERIFY2(gap > 0, "the missing field stays a gap");
        }
    }

    /// A long name gives way to the range, also with large words and on upright screens.
    void aLongNameLeavesRoomForTheRange() {
        QTemporaryDir folder;
        const Place place{"Wolverhampton Heights and Mount Magnolia", 40.69, -111.88, true};
        for (Show show : {Show::Vapor, Show::Together}) {
            Engine engine(stores(show, folder.path()), show);
            engine.seek(0.4);
            for (Species s : show::species(show)) engine[s].home.computeNow(engine.window().value(), GridCell::of(place));
            for (const QSizeF &size : {QSizeF(1280, 800), QSizeF(1800, 1169), QSizeF(1080, 1920)})
                for (TextSize text : {TextSize::Standard, TextSize::Large}) {
                    const Screen screen = layouts(size, Arrangement{.text = text})[0];
                    ScreenState s = state(engine, screen);
                    s.ownCities = {place};
                    Panels panels;
                    update(panels, s);
                    const auto all = seen(panels);
                    const auto heading = std::find_if(all.begin(), all.end(), [](const Seen &t) { return t.text.startsWith("WOLVER"); });
                    const auto range = std::find_if(all.begin(), all.end(), [](const Seen &t) { return t.text.contains(" to ") && t.size == 13; });
                    QVERIFY(heading != all.end() && range != all.end());
                    QVERIFY2(heading->text.endsWith("…, 30 DAYS") && heading->ink.right() + 8 <= range->ink.left(), qPrintable(heading->what() + " " + range->what()));
                }
        }
    }

    void everyWordCanBeReadOnItsPage() {
        QTemporaryDir folder;
        const Screen screen = layouts(screens[3])[0];
        std::vector<std::pair<Show, std::unique_ptr<Engine>>> engines;
        for (Show show : show::all())
            if (show != Show::Turns) engines.emplace_back(show, std::make_unique<Engine>(stores(show, folder.filePath(show::raw(show))), show));
        for (Theme theme : {Theme::Night, Theme::Dusk, Theme::Day}) {
            const Look page{theme};
            const auto under = page.page();
            const auto light = [](double r, double g, double b) {
                const auto l = [](double c) { return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4); };
                return 0.2126 * l(r) + 0.7152 * l(g) + 0.0722 * l(b);
            };
            for (Palette palette : {Palette::ByLayer, Palette::Neon, Palette::Aurora, Palette::Ember, Palette::Soft}) {
                for (auto &[show, engine] : engines) {
                    engine->seek(0.5);
                    for (const Seen &t : written(*engine, screen, Look{theme, palette})) {
                        const double a = t.color.alphaF();
                        const auto over = [&](double c, int i) { return c * a + under[i] * (1 - a); };
                        const double x = light(over(t.color.redF(), 0), over(t.color.greenF(), 1), over(t.color.blueF(), 2));
                        const double y = light(under[0], under[1], under[2]);
                        const double contrast = (std::max(x, y) + 0.05) / (std::min(x, y) + 0.05);
                        QVERIFY2(contrast >= 4.5, qPrintable(show::raw(show) + " " + QString::number(contrast) + " " + t.text));
                    }
                }
            }
        }
    }

    /// Glyph paths must follow the font's features, or changing numbers jump.
    void digitsHaveOneWidth() {
        QFont font("Inter");
        font.setPixelSize(62 * 16);
        font.setFeature(QFont::Tag("tnum"), 1);
        const auto end = [&](const char *text) {
            QPainterPath path;
            path.addText(0, 0, font, QString(text) + "|");
            return path.boundingRect().right();
        };
        QCOMPARE(end("1111111"), end("0000000"));
        QCOMPARE(end("4444444"), end("8888888"));
    }
};

QTEST_MAIN(TextTest)
#include "screen_text.moc"
