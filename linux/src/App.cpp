#include "App.h"
#include "FieldStore.h"
#include "LayerState.h"
#include "Layout.h"
#include "Track.h"
#include <QDeadlineTimer>
#include <QFileInfo>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLocalSocket>
#include <QStandardPaths>
#include <QStyleHints>
#include <algorithm>
#include <filesystem>

const QString App::help = R"(geos-visualization-background                 start, if no copy runs
geos-visualization-background COMMAND         tell the running copy

  layer NAME        salt, dust, together, carbon, sulfate-nitrate, all-aerosols, vapor, rain, turns
  next              the next layer that is already downloaded
  layers            every layer, and how much of it is here
  theme NAME        night, dusk, day, match
  colors NAME       byLayer, neon, aurora, ember, soft
  globe NAME        lights, dark, outlines
  from NAME         arctic, north, equator, south, antarctic
  daylight NAME     day and night: off, shown (at the time shown) or now
  places, borders, panels, events, forecast    on, off or toggle
  home-value        on, off or toggle the model's value under the name of your home city
  chart NAME        what the 30-day chart draws once a home city is set: global, home
  panel NAME        on, off or toggle one of dataset, date, legend, numbers, chart, timeline, method, sources
  swap ROW          the left and right of top, middle or bottom change places, and again to change back
  panels reset      every panel back where it was, at its usual size
  text NAME         the size of the words: small, standard, large
  globe-size NAME   small, medium, full
  cities NAME       how many city names: own (only yours), few, standard, many, most
  home set NAME LATITUDE LONGITUDE             your home city, in a color of its own
  home NAME         makes a city you added the home. home off makes it an ordinary one again
  city add NAME LATITUDE LONGITUDE             such as city add "Salt Lake City" 40.76 -111.89
  city remove NAME
  city list
  fly home          a closer look at your home city for 20 seconds. Again, and it goes back early
  fly NAME          the same for a city you added
  fly back
  pause             on, off or toggle. Alone it is on
  resume
  speed NAME        fast, normal, slow
  turn              on, off or toggle the turn of the globe. auto follows the desktop's reduced motion
  full-rate         on, off or toggle the smoothest motion on battery
  first-day, newest-day
  check             look for new data now
  remove NAME       delete the downloaded data of a layer that is not in use
  margins T R B L   room for bars, in logical pixels, where the desktop does not tell. auto asks the desktop
  status [--json]   without your cities and where they are, which city list tells
  quit

geos-visualization-background watch           say "drawing" and "gone" as the globe comes and goes
geos-visualization-background omarchy on|off  the Omarchy plugin and its menu entries
geos-visualization-background --snapshot out.png WIDTHxHEIGHT@SCALE PHASE [FIELDS] [options]
geos-visualization-background --version)";

static std::vector<std::shared_ptr<FieldStore>> stores() {
    std::vector<std::shared_ptr<FieldStore>> all;
    for (Species s : species::all()) all.push_back(std::make_shared<FieldStore>(s, FieldStore::defaultFolder(s)));
    return all;
}

/// What the program was called before. A copy from then may still run, and has left its folders under that name.
static const QString formerName = "goddard-geos-backgrounds";

/// The settings and the downloaded data under the former name become this program's, once. Renamed and never copied, as they can be gigabytes.
static void takeOverFolders() {
    for (const auto place : {QStandardPaths::GenericConfigLocation, QStandardPaths::GenericDataLocation}) {
        const QString all = QStandardPaths::writableLocation(place) + '/', former = all + formerName, now = all + "geos-visualization-background";
        if (!QFileInfo(former).isDir() || QFileInfo::exists(now) || QFileInfo(now).isSymLink()) continue;
        std::error_code error;
        std::filesystem::rename(former.toStdString(), now.toStdString(), error);
        // To go on would be to start over with nothing, and never look there again.
        if (error) throw CannotRename(("Cannot rename " + former + " to " + now + ": ").toStdString() + error.message());
    }
}

/// Takes the lock of the former name. A copy from then that holds it is asked to quit, and asked again until it answers, as one that only just started does not listen yet.
static void outwait(QLockFile &former) {
    const QDeadlineTimer end(App::formerPatience);
    const QString path = Control::defaultPath(formerName);
    bool isLeaving = false;
    former.setStaleLockTime(0);
    while (!former.tryLock(int(std::min<qint64>(end.remainingTime(), 250)))) {
        if (former.error() != QLockFile::LockFailedError) throw std::runtime_error(("Cannot write in " + QFileInfo(path).path()).toStdString());
        if (end.hasExpired())
            throw std::runtime_error(QString("%1, its former name, still runs and did not quit within %2 seconds. Quit it with: %1 quit").arg(formerName).arg(App::formerPatience / 1000).toStdString());
        if (isLeaving) continue;
        QLocalSocket socket;
        socket.connectToServer(path);
        if (!socket.waitForConnected(int(end.remainingTime()))) continue;
        socket.write("[\"quit\"]\n");
        isLeaving = socket.waitForReadyRead(int(end.remainingTime())) && socket.read(1) == "0";
    }
}

/// The former lock is held too, so that no copy from then starts beside this one.
static QString claimed(Control &control, QLockFile &former) {
    if (!control.claim()) throw AlreadyRunning();
    outwait(former);
    takeOverFolders();
    return Settings::defaultFile();
}

App::App()
    : control([this](const QStringList &words) { return run(words); }), former(Control::defaultPath(formerName) + ".lock"), settings(claimed(control, former)),
      engine(stores(), settings.show, settings.includeForecast), updater(engine) {}
App::~App() = default;

void App::start() {
    if (!control.listen()) throw AlreadyRunning();
    engine.secondsPerDay = settings.secondsPerDay;
    engine.daylight = settings.daylight;
    // The present goes on while the loop is paused.
    auto *minutes = new QTimer(this);
    connect(minutes, &QTimer::timeout, this, [this] {
        if (engine.daylight != Daylight::Now || !engine.paused) return;
        for (auto &wallpaper : wallpapers) if (!wallpaper->facts().isCovered) wallpaper->wake();
    });
    minutes->start(10'000);
    connect(&power, &Power::changed, this, &App::matchPower);
    connect(&desktop, &Desktop::changed, this, &App::matchScreens);
    connect(&events, &EventStore::changed, this, &App::showEvents);
    connect(qGuiApp->styleHints(), &QStyleHints::colorSchemeChanged, this, &App::apply);
    connect(qGuiApp, &QGuiApplication::screenRemoved, this, [this](QScreen *screen) {
        std::erase_if(wallpapers, [&](auto &w) { return w->screen() == screen; });
        findChoices();
        // With no screen left that shows the globe, whoever hid another background for it brings that back.
        if (std::ranges::none_of(wallpapers, [](auto &w) { return w->hasShown(); })) control.announceDrawing(false);
    });
    for (Species s : engine.layers()) engine[s].prepareMotion(engine.phase());
    showScreens();

    connect(&updater, &Updater::changed, this, [this] { if (engine.paused) wake(); });
    connect(&engine, &Engine::arrived, this, [this] { if (engine.paused) wake(); });
    updater.start();
    updater.followSystem();
    events.run(settings.showEvents);
}

void App::showScreens() {
    for (Species s : engine.layers()) if (engine[s].motions.isPreparing()) return QTimer::singleShot(20, this, &App::showScreens);
    // A new screen has to stay a moment: taking down a window that was only just made has crashed inside Qt.
    connect(qGuiApp, &QGuiApplication::screenAdded, this, [this](QScreen *screen) {
        QTimer::singleShot(200, this, [this, screen = QPointer(screen)] { if (screen && qGuiApp->screens().contains(screen)) add(screen); });
    });
    for (QScreen *screen : qGuiApp->screens()) add(screen);
}

void App::add(QScreen *screen) {
    // Without any output Qt has a screen with no name, to have one at all.
    if (screen->name().isEmpty()) return;
    auto &wallpaper = wallpapers.emplace_back(std::make_unique<Wallpaper>(screen, engine));
    connect(wallpaper.get(), &Wallpaper::shown, this, [this] {
        control.announceDrawing();
        findChoices();
    });
    connect(wallpaper.get(), &Wallpaper::resized, this, &App::findChoices);
    matchPower();
    matchScreens();
    wallpaper->setEvents(settings.showEvents ? std::optional(events.events()) : std::nullopt);
    apply();
}

void App::apply() {
    const auto &own = settings.ownCities;
    const auto home = std::ranges::find_if(own, &Place::isHome);
    engine.homeCell = home == own.end() ? std::nullopt : std::optional(GridCell::of(*home));
    // A city that was removed or moved is no place to be.
    if (const auto place = engine.destination(); place && std::ranges::none_of(own, [&](const Place &p) { return p.isSame(place); })) engine.flyBack();
    const Look look = settings.look(qGuiApp->styleHints()->colorScheme() == Qt::ColorScheme::Light);
    for (auto &wallpaper : wallpapers) wallpaper->apply(settings, look);
    findChoices();
}

void App::matchPower() {
    const bool isNewMotion = engine.cutsFlights() != power.reducedMotion;
    engine.turnsGlobe = settings.turnsGlobe.value_or(!power.reducedMotion);
    engine.setCutsFlights(power.reducedMotion);
    // A paused picture draws no more frames of its own, and reduced motion takes the sun of the time shown away.
    if (isNewMotion) wake();
    for (auto &wallpaper : wallpapers) wallpaper->setFrameRate(power.onBattery && !settings.fullRateOnBattery, power.savesPower);
}

void App::matchScreens() {
    for (auto &wallpaper : wallpapers) {
        ScreenFacts facts = desktop.facts(wallpaper->screen()->name());
        if (settings.margins) facts.reserved = settings.margins;
        wallpaper->setFacts(facts);
    }
    findChoices();
}

bool App::changes(const QString &choice) const {
    if (wallpapers.empty()) return true;
    return std::ranges::any_of(wallpapers, [&](const auto &w) {
        const QSizeF size = w->size();
        const QRectF free = w->free();
        const Arrangement &a = settings.arrangement;
        if (choice == "swap-middle") return Layout(size, free, a).flanks.has_value();
        const QString value = choice.section('-', 1);
        if (choice.startsWith("text-")) return Layout::textSizes(size, free, a).contains(*textSize::named(value));
        return Layout::globeSizes(size, free, a).contains(*globeSize::named(value));
    });
}

void App::findChoices() {
    QStringList none;
    if (settings.ownCities.empty() && settings.cities != CityDensity::Own) none << "cities-own";
    if (std::ranges::none_of(settings.ownCities, &Place::isHome)) none << "home";
    // What is chosen stays listed, so that it can be seen and undone.
    if (!settings.arrangement.swapped.contains(Row::Middle) && !changes("swap-middle")) none << "swap-middle";
    for (TextSize t : textSize::all())
        if (t != settings.arrangement.text && !changes("text-" + textSize::raw(t))) none << "text-" + textSize::raw(t);
    for (GlobeSize g : globeSize::all())
        if (g != settings.arrangement.globe && !changes("globe-" + globeSize::raw(g))) none << "globe-" + globeSize::raw(g);
    if (none == settings.unavailable) return;
    settings.unavailable = none;
    settings.save();
}

void App::showEvents() { for (auto &wallpaper : wallpapers) wallpaper->setEvents(settings.showEvents ? std::optional(events.events()) : std::nullopt); }
void App::wake() { for (auto &wallpaper : wallpapers) wallpaper->wake(); }

LayerState App::state(Show show) {
    const auto loading = updater.loading();
    return LayerState(engine, show, show == engine.show() || (loading && show::species(show) == std::vector{*loading}));
}

template <class T, class Raw> static QString list(const std::vector<T> &all, Raw raw) {
    QStringList names;
    for (T one : all) names << raw(one);
    return names.join(", ");
}

Reply App::run(const QStringList &words) {
    const QString command = words.value(0), value = words.value(1);
    const auto refused = [&](const QString &why) { return Reply{false, command + ": " + why}; };
    const auto done = [&](auto &&...changes) {
        (changes(), ...);
        const bool isSaved = settings.save();
        wake();
        return isSaved ? Reply{} : refused("done for now, but " + Settings::defaultFile() + " could not be written, so it will be forgotten");
    };
    /// on, off or toggle.
    const auto flip = [](const QString &word, bool now) -> std::optional<bool> {
        if (word == "on") return true;
        if (word == "off") return false;
        if (word == "toggle") return !now;
        return {};
    };
    const auto choose = [&](Show show) {
        return done([&] { settings.show = show; engine.setShow(show); updater.choiceChanged(); });
    };

    // A word too many may be a mistake in what matters, so nothing is done.
    static const QHash<QString, int> most{{"layer", 2}, {"next", 1}, {"layers", 1}, {"theme", 2}, {"colors", 2}, {"globe", 2}, {"from", 2}, {"daylight", 2}, {"places", 2}, {"home-value", 2}, {"chart", 2}, {"fly", 2}, {"borders", 2}, {"panels", 2},
        {"events", 2}, {"forecast", 2}, {"panel", 3}, {"swap", 3}, {"text", 2}, {"globe-size", 2}, {"cities", 2}, {"pause", 2}, {"resume", 1}, {"speed", 2}, {"turn", 2},
        {"full-rate", 2}, {"first-day", 1}, {"newest-day", 1}, {"check", 1}, {"remove", 2}, {"status", 2}, {"quit", 1}};
    const bool isLong = command == "home" ? value != "set" && words.size() > 2 : command == "city" ? (value == "list" && words.size() > 2) || (value == "remove" && words.size() > 3)
        : most.contains(command) && words.size() > most.value(command);
    if (isLong) return refused("too many words");
    if (command == "layer") {
        const auto show = chosen(show::all(), [](Show s) { return show::raw(s); }, value);
        return show ? choose(*show) : refused(list(show::all(), [](Show s) { return show::raw(s); }));
    }
    if (command == "next") {
        const auto show = nextShow(engine);
        return show ? choose(*show) : refused("no other layer is downloaded");
    }
    if (command == "layers") {
        QStringList lines;
        for (Show show : show::all()) lines << QString("%1 %2 %3").arg(show == engine.show() ? "*" : " ", show::raw(show).leftJustified(16), state(show).words());
        return {true, lines.join('\n')};
    }
    if (command == "theme") {
        const auto theme = themeChoice::named(value);
        return theme ? done([&] { settings.theme = *theme; apply(); }) : refused(list(Settings::themes(), themeChoice::raw));
    }
    if (command == "colors") {
        const auto raw = [](Palette p) { return look::raw(p); };
        const auto colors = chosen(Settings::palettes(), raw, value);
        return colors ? done([&] { settings.colors = *colors; apply(); }) : refused(list(Settings::palettes(), raw));
    }
    if (command == "globe") {
        const auto raw = [](Globe g) { return look::raw(g); };
        const auto globe = chosen(Settings::globes(), raw, value);
        return globe ? done([&] { settings.globe = *globe; apply(); }) : refused(list(Settings::globes(), raw));
    }
    if (command == "from") {
        const auto raw = [](Tilt t) { return look::raw(t); };
        const auto from = chosen(Settings::tilts(), raw, value);
        return from ? done([&] { settings.from = *from; apply(); }) : refused(list(Settings::tilts(), raw));
    }
    if (command == "daylight") {
        const auto one = chosen(daylightChoice::all(), daylightChoice::raw, value);
        if (!one) return refused(list(daylightChoice::all(), daylightChoice::raw));
        Reply reply = done([&] { settings.daylight = engine.daylight = *one; });
        // Saved, and why it may not be seen.
        if (reply.ok && *one != Daylight::Off) {
            if (settings.look(qGuiApp->styleHints()->colorScheme() == Qt::ColorScheme::Light).theme == Theme::Day) reply.text = "The Day theme is sunlit all round, so nothing changes there";
            else if (*one == Daylight::Shown && !daylightChoice::time(*one, QDateTime::currentDateTimeUtc(), {}, engine.secondsPerDay, engine.cutsFlights()))
                reply.text = engine.cutsFlights() ? "Not drawn with reduced motion" : "Not drawn at the Fast speed";
        }
        return reply;
    }
    const auto place = [&](auto &set, const auto &one, bool on) { return done([&] { if (on) set.insert(one); else set.erase(one); apply(); }); };
    if (command == "panel") {
        const auto one = chosen(panel::all(), panel::raw, value);
        if (!one) return refused(list(panel::all(), panel::raw));
        auto &hidden = settings.arrangement.hidden;
        const auto on = flip(words.value(2), !hidden.contains(*one));
        return on ? place(hidden, *one, !*on) : refused("on, off or toggle");
    }
    if (command == "swap") {
        const auto one = chosen(row::all(), row::raw, value);
        if (!one) return refused(list(row::all(), row::raw));
        auto &swapped = settings.arrangement.swapped;
        const auto on = flip(words.value(2, "toggle"), swapped.contains(*one));
        if (!on) return refused("on, off or toggle");
        if (*one == Row::Middle && *on && !swapped.contains(*one) && !changes("swap-middle"))
            return refused("no screen here has the legend and the numbers beside the globe, so they cannot change places");
        return place(swapped, *one, *on);
    }
    if (command == "panels" && value == "reset") return done([&] { settings.arrangement = {}; apply(); });
    if (command == "text") {
        const auto one = chosen(textSize::all(), textSize::raw, value);
        if (!one) return refused(list(textSize::all(), textSize::raw));
        if (*one != settings.arrangement.text && !changes("text-" + textSize::raw(*one)))
            return refused(textSize::raw(*one) + " words would look no different on any screen here, so the size stays " + textSize::raw(settings.arrangement.text));
        return done([&] { settings.arrangement.text = *one; apply(); });
    }
    if (command == "globe-size") {
        const auto one = chosen(globeSize::all(), globeSize::raw, value);
        if (!one) return refused(list(globeSize::all(), globeSize::raw));
        if (*one != settings.arrangement.globe && !changes("globe-" + globeSize::raw(*one)))
            return refused("a " + globeSize::raw(*one) + " globe would look no different on any screen here, where the words have already made it smaller");
        return done([&] { settings.arrangement.globe = *one; apply(); });
    }
    if (command == "chart") {
        const auto one = chosen(chartSubject::all(), chartSubject::raw, value);
        return one ? done([&] { settings.arrangement.chart = *one; apply(); }) : refused(list(chartSubject::all(), chartSubject::raw));
    }
    if (command == "fly") {
        const auto &own = settings.ownCities;
        const QString name = value.simplified().left(40);
        auto place = std::ranges::find(own, name, &Place::name);
        if (place == own.end() && name == "home") place = std::ranges::find_if(own, &Place::isHome);
        if (place != own.end()) engine.fly(*place);
        else if (name == "back") engine.flyBack();
        else return refused(name == "home" ? "set a home city first, with home set" : "home, back, or the name of a city you added");
        wake();
        return {};
    }
    if (command == "cities") {
        const auto one = chosen(cityDensity::all(), cityDensity::raw, value);
        if (!one) return refused(list(cityDensity::all(), cityDensity::raw));
        if (*one == CityDensity::Own && settings.ownCities.empty()) return refused("add a city of your own first, with city add or home set");
        return done([&] { settings.cities = *one; settings.showPlaces = true; apply(); });
    }
    const auto badPlace = [&](const QString &use) {
        return refused(use + " NAME LATITUDE LONGITUDE, with coordinates like 40.69 -111.88 or '40.69° N, 111.88° W'. Names are not looked up");
    };
    /// A home that the view from here hardly shows brings another view with it.
    const auto showHome = [&] {
        QString changed;
        for (const Place &p : settings.ownCities)
            if (const Tilt better = look::showing(settings.from, p.latitude); p.isHome && better != settings.from) {
                settings.from = better;
                changed = "The view is now " + look::name(better).toLower() + ", so that " + p.name + " shows";
            }
        const Reply saved = done([&] { settings.showPlaces = true; apply(); });
        return saved.ok ? Reply{true, changed} : saved;
    };
    if (command == "home") {
        auto &own = settings.ownCities;
        if (value == "off") {
            for (Place &p : own) p.isHome = false;
            return showHome();
        }
        if (value == "set") {
            const QString name = words.value(2).simplified().left(40);
            const auto at = places::coordinates(words.mid(3).join(' '));
            if (name.isEmpty() || !at) return badPlace("set");
            own = places::adding({name, at->first, at->second, true}, own);
            return showHome();
        }
        const QString name = value.simplified().left(40);
        if (std::ranges::none_of(own, [&](const Place &p) { return p.name == name; }))
            return refused("set NAME LATITUDE LONGITUDE, off, or the name of a city you added");
        for (Place &p : own) p.isHome = p.name == name;
        return showHome();
    }
    if (command == "city") {
        auto &own = settings.ownCities;
        const QString name = words.value(2).simplified().left(40);
        if (value == "list") {
            QStringList lines;
            for (const Place &p : own) lines << QString("%1  %2, %3%4").arg(p.name).arg(p.latitude).arg(p.longitude).arg(p.isHome ? "  (home)" : "");
            return {true, lines.isEmpty() ? "No cities of your own" : lines.join('\n')};
        }
        if (value == "add") {
            const auto at = places::coordinates(words.mid(3).join(' '));
            if (name.isEmpty() || !at) return badPlace("add");
            own = places::adding({name, at->first, at->second}, own);
            // A home that was added again may have moved.
            if (own.back().isHome) return showHome();
            if (const Reply saved = done([&] { settings.showPlaces = true; apply(); }); !saved.ok) return saved;
            const Tilt better = look::showing(settings.from, at->first);
            if (better == settings.from) return {};
            return {true, name + " hardly shows " + look::name(settings.from).toLower() + ". To see it: from " + look::raw(better)};
        }
        if (value == "remove") {
            if (!std::erase_if(own, [&](const Place &p) { return p.name == name; })) return refused("no city of yours has that name");
            // Without any, only yours would leave the globe with no names and no way to see why.
            return done([&] { if (own.empty() && settings.cities == CityDensity::Own) settings.cities = CityDensity::Standard; apply(); });
        }
        return refused("add, remove or list");
    }
    for (auto [name, setting] : {std::pair{"places", &Settings::showPlaces}, {"home-value", &Settings::showHomeValue}, {"borders", &Settings::showBorders}, {"panels", &Settings::showPanels},
                                 {"events", &Settings::showEvents}, {"forecast", &Settings::includeForecast}, {"full-rate", &Settings::fullRateOnBattery}}) {
        if (command != name) continue;
        const auto on = flip(value, settings.*setting);
        if (!on) return refused("on, off or toggle");
        const bool isNew = settings.*setting != *on;
        settings.*setting = *on;
        if (setting == &Settings::showEvents) { events.run(*on); showEvents(); }
        if (setting == &Settings::includeForecast && isNew) { engine.setIncludesForecast(*on); updater.checkNow(); }
        return done([&] { matchPower(); }, [&] { apply(); });
    }
    if (command == "pause" || command == "resume") {
        const auto on = command == "resume" ? false : value.isEmpty() ? true : flip(value, engine.paused);
        if (!on) return refused("on, off or toggle");
        engine.paused = *on;
        wake();
        return {};
    }
    if (command == "speed") {
        for (const auto &speed : Settings::speeds()) if (speed.raw == value) return done([&] { settings.secondsPerDay = engine.secondsPerDay = speed.seconds; matchPower(); });
        return refused("fast, normal, slow");
    }
    if (command == "turn") {
        const auto on = flip(value, engine.turnsGlobe);
        if (!on && value != "auto") return refused("on, off, toggle or auto");
        // Back to the usual, it follows the desktop's reduced motion again.
        return done([&] { settings.turnsGlobe = on == !power.reducedMotion ? std::nullopt : on; matchPower(); });
    }
    if (command == "first-day") return done([&] { engine.jumpToStart(); });
    if (command == "newest-day") return done([&] { engine.jumpToNewestDay(); });
    if (command == "check") { updater.checkNow(); return {}; }
    if (command == "margins") {
        std::vector<int> sides;
        for (const auto &word : words.mid(1)) { bool ok; if (int n = word.toInt(&ok); ok && n >= 0) sides.push_back(n); }
        if (value != "auto" && (sides.size() != 4 || words.size() != 5)) return refused("top, right, bottom and left, or auto");
        const auto margins = value == "auto" ? std::nullopt : std::optional(QMargins(sides[3], sides[0], sides[1], sides[2]));
        // No bar is wider than this, and on a screen that is there the globe keeps its room.
        if (margins && (std::ranges::max(sides) > 1000 || std::ranges::any_of(wallpapers, [&](auto &w) { return !Wallpaper::leavesRoom(w->size(), *margins); })))
            return refused("that leaves no room for the globe. Bars may take up to half of a screen");
        return done([&] { settings.margins = margins; matchScreens(); });
    }
    if (command == "remove") {
        const auto layer = chosen(species::all(), species::raw, value);
        if (!layer) return refused(list(species::all(), species::raw));
        const auto shown = show::species(engine.show()), fading = engine.layers();
        if (std::ranges::find(shown, *layer) != shown.end() || std::ranges::find(fading, *layer) != fading.end()) return refused(species::raw(*layer) + " is on screen. Choose another layer first");
        const qint64 bytes = engine.store(*layer).bytesOnDisk();
        if (bytes == 0) return refused("nothing of " + species::raw(*layer) + " is downloaded");
        if (isRemoving) return refused("another layer is still being removed. Try again in a moment");
        isRemoving = true;
        const auto outcome = std::make_shared<Removal>();
        removal = removeLayer(*layer, outcome);
        if (outcome->reply) return *outcome->reply;
        // A download of it has to stop first, and the answer waits for that.
        return {true, {}, [outcome](std::function<void(const Reply &)> send) { outcome->send = std::move(send); }};
    }
    if (command == "status") return {true, value == "--json" ? QString::fromUtf8(QJsonDocument(json()).toJson()).trimmed() : this->words()};
    if (command == "quit") { QTimer::singleShot(0, qGuiApp, &QGuiApplication::quit); return {}; }
    return {command == "help", command == "help" ? help : "Not a command: " + command + "\n\n" + help};
}

Task<void> App::removeLayer(Species layer, std::shared_ptr<Removal> outcome) {
    const qint64 bytes = engine.store(layer).bytesOnDisk();
    Reply reply;
    try {
        co_await updater.stop(layer);
        engine.remove(layer);
        // It does nothing to a layer that came into use meanwhile.
        reply = engine.store(layer).bytesOnDisk() ? Reply{false, "remove: " + species::raw(layer) + " is on screen. Choose another layer first"}
            : Reply{true, QString("Removed %1. To see it again, about %2 is downloaded from NASA").arg(LayerState::size(bytes), LayerState::size(LayerState::downloadBytes(layer)))};
    } catch (const std::exception &error) {
        reply = {false, QString("remove: ") + error.what()};
    }
    isRemoving = false;
    outcome->reply = reply;
    if (outcome->send) outcome->send(reply);
}

static QString plain(QString label) { return label.replace("  ", " "); }

/// What the Mac's menu starts with.
QString App::words() {
    QStringList names, lines;
    for (Species s : engine.layers()) names << (names.isEmpty() ? species::name(s) : species::name(s).toLower());
    lines << (engine.paused ? "Paused: " : "") + names.join(" and ");
    const auto window = engine.window();
    lines << (window ? plain(window->oldest().dayLabel() + " to " + window->newest.label()) : "No data yet");
    for (const QString &status : engine.statuses()) lines << status;
    std::vector<Freshness> fresh;
    for (Species s : show::species(engine.show())) fresh.push_back(updater.freshness(s));
    if (const auto summary = Freshness::summary(fresh)) lines << summary->title + ". " + summary->times;
    if (engine.includesForecast() && window) {
        const auto layers = engine.layers();
        lines << (window->run ? "Forecast, experimental: " : "Forecast: ") + (!std::ranges::all_of(layers, species::hasForecast) ? "none for " + species::name(layers.front()).toLower()
            : window->run ? plain("to " + window->last().label() + ", run started " + window->run->label())
            : engine.nextRun() ? QString("starts when the loop restarts") : engine.forecastStatus.value_or("No forecast to show yet"));
    }
    if (settings.showEvents && !events.has(engine.layers(), window, engine.paused ? INFINITY : engine.secondsPerDay)) lines << "Storms and wildfires: none now";
    return lines.join('\n');
}

QJsonObject App::json() {
    QJsonObject layers;
    for (Show show : show::all()) {
        const LayerState one = state(show);
        layers[show::raw(show)] = QJsonObject{{"state", one.words()}, {"fields", one.have}, {"of", one.all}, {"bytesOnDisk", one.bytes}};
    }
    QJsonArray screens;
    for (auto &wallpaper : wallpapers) {
        const QMargins bars = wallpaper->facts().reserved.value_or(QMargins());
        screens << QJsonObject{{"name", wallpaper->screen()->name()}, {"width", wallpaper->size().width()}, {"height", wallpaper->size().height()}, {"scale", wallpaper->scale()},
                               {"margins", QJsonArray{bars.top(), bars.right(), bars.bottom(), bars.left()}}, {"framesPerSecond", wallpaper->frameRate()},
                               {"frames", qint64(wallpaper->frames())}, {"covered", wallpaper->facts().isCovered}, {"drawing", wallpaper->isRunning()}};
    }
    QJsonArray hidden, swapped;
    for (Panel p : settings.arrangement.hidden) hidden << panel::raw(p);
    for (Row r : settings.arrangement.swapped) swapped << row::raw(r);
    const auto window = engine.window();
    return {{"version", QCoreApplication::applicationVersion()}, {"status", words()}, {"layer", show::raw(engine.show())}, {"paused", engine.paused}, {"phase", engine.phase()},
            {"first", window ? QJsonValue(window->oldest().date().toString(Qt::ISODate)) : QJsonValue()}, {"last", window ? QJsonValue(window->last().date().toString(Qt::ISODate)) : QJsonValue()},
            {"forecast", settings.includeForecast}, {"forecastRun", window && window->run ? QJsonValue(window->run->name()) : QJsonValue()},
            {"theme", themeChoice::raw(settings.theme)}, {"colors", look::raw(settings.colors)}, {"globe", look::raw(settings.globe)}, {"from", look::raw(settings.from)}, {"daylight", daylightChoice::raw(settings.daylight)},
            {"secondsPerDay", engine.secondsPerDay}, {"turnsGlobe", engine.turnsGlobe}, {"places", settings.showPlaces}, {"borders", settings.showBorders}, {"panels", settings.showPanels},
            {"hiddenPanels", hidden}, {"swappedPanels", swapped}, {"textSize", textSize::raw(settings.arrangement.text)},
            {"globeSize", globeSize::raw(settings.arrangement.globe)}, {"cities", cityDensity::raw(settings.cities)},
            {"homeValue", settings.showHomeValue}, {"chart", chartSubject::raw(settings.arrangement.chart)}, {"flying", engine.destination().has_value()},
            {"events", settings.showEvents}, {"fullRateOnBattery", settings.fullRateOnBattery}, {"onBattery", power.onBattery}, {"savesPower", power.savesPower},
            {"layers", layers}, {"screens", screens}};
}
