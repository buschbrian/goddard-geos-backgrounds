#include "Snapshot.h"
#include "FieldStore.h"
#include "GlobeStill.h"
#include "Layout.h"
#include "Panels.h"
#include "PlacesItem.h"
#include "Settings.h"
#include "StatsCache.h"
#include "Track.h"
#include <QFile>
#include <QGuiApplication>
#include <QPainter>
#include <QQuickRenderControl>
#include <QQuickWindow>
#include <QRegularExpression>
#include <stdexcept>

static const char *usage = "Usage: --snapshot out.png WIDTHxHEIGHT@SCALE PHASE [FIELDS] [--layer NAME] [--theme NAME] [--colors NAME] [--globe NAME] [--from NAME] "
                           "[--daylight shown|now] [--now 2027-01-01T15:00:00Z] [--forecast] [--events FILE] [--no-places] [--no-borders] "
                           "[--hide legend,chart] [--swap top,middle] [--text large] [--globe-size small] [--cities many] [--city 40.69,-111.88=Millcreek] [--home 40.69,-111.88=Millcreek] [--chart global] [--no-home-value] [--fly 1.0]\nWith --layer together, FIELDS holds one folder for each layer: fields and dust.";

static void draw(QStringList arguments) {
    /// Reads "--name value" and takes it out of the arguments.
    const auto option = [&](const QString &name) -> std::optional<QString> {
        const auto i = arguments.indexOf(name);
        if (i < 0) return {};
        if (i + 1 >= arguments.size()) throw std::runtime_error(usage);
        const QString value = arguments[i + 1];
        arguments.remove(i, 2);
        return value;
    };
    const auto pick = [&]<class T, class Raw>(const QString &name, const std::vector<T> &all, Raw raw, T standard) {
        const auto word = option(name);
        if (!word) return standard;
        if (const auto one = chosen(all, raw, *word)) return *one;
        QStringList names;
        for (T one : all) names << raw(one);
        throw std::runtime_error((name + ": " + names.join(", ")).toStdString());
    };
    std::vector<Show> shows = show::all();
    std::erase(shows, Show::Turns);
    const Show show = pick("--layer", shows, show::raw, Show::Salt);
    ScreenState state;
    state.look = {pick("--theme", std::vector{Theme::Night, Theme::Dusk, Theme::Day}, [](Theme t) { return look::raw(t); }, Theme::Night),
                  pick("--colors", Settings::palettes(), [](Palette p) { return look::raw(p); }, Palette::ByLayer),
                  pick("--globe", Settings::globes(), [](Globe g) { return look::raw(g); }, Globe::Lights),
                  pick("--from", Settings::tilts(), [](Tilt t) { return look::raw(t); }, Tilt::South)};
    const Daylight daylight = pick("--daylight", daylightChoice::all(), daylightChoice::raw, Daylight::Off);
    std::optional<QDateTime> now;
    if (const auto word = option("--now")) {
        now = QDateTime::fromString(*word, Qt::ISODate);
        if (!now->isValid()) throw std::runtime_error("--now needs a time such as 2027-01-01T15:00:00Z");
    }
    std::optional<std::vector<NaturalEvent>> events;
    if (const auto name = option("--events")) {
        QFile file(*name);
        if (!file.open(QFile::ReadOnly)) throw std::runtime_error("--events needs a saved reply");
        events = eventfeed::decode(file.read(eventfeed::largest + 1));
    }
    const auto set = [&]<class T, class Raw>(const QString &name, const std::vector<T> &all, Raw raw) {
        std::set<T> some;
        QStringList names;
        for (T one : all) names << raw(one);
        for (const QString &word : option(name).value_or("").split(',', Qt::SkipEmptyParts)) {
            const auto one = chosen(all, raw, word);
            if (!one) throw std::runtime_error((name + ": " + names.join(", ")).toStdString());
            some.insert(*one);
        }
        return some;
    };
    state.arrangement = {set("--hide", panel::all(), panel::raw), set("--swap", row::all(), row::raw),
                         pick("--text", textSize::all(), textSize::raw, TextSize::Standard), pick("--globe-size", globeSize::all(), globeSize::raw, GlobeSize::Full),
                         pick("--chart", chartSubject::all(), chartSubject::raw, ChartSubject::Home)};
    state.cities = pick("--cities", cityDensity::all(), cityDensity::raw, CityDensity::Standard);
    for (const char *name : {"--city", "--home"}) {
        const auto city = option(name);
        if (!city) continue;
        const auto at = places::coordinates(city->section('=', 0, 0));
        if (!at || city->section('=', 1).isEmpty()) throw std::runtime_error(std::string(name) + " needs LATITUDE,LONGITUDE=NAME");
        state.ownCities.push_back({city->section('=', 1), at->first, at->second, QString(name) == "--home"});
    }
    std::optional<double> along;
    std::optional<Place> visited;
    if (const auto value = option("--fly")) {
        bool isNumber = false;
        along = value->toDouble(&isNumber);
        if (!isNumber || !(*along >= 0 && *along <= 1) || state.ownCities.empty())
            throw std::runtime_error("--fly needs how far along the flight is, from 0 to 1, and a --home or --city to fly to");
        visited = state.home().value_or(state.ownCities[0]);
    }
    state.showsHomeValue = !arguments.removeAll("--no-home-value");
    state.showsPlaces = !arguments.removeAll("--no-places");
    if (!state.showsPlaces) state.ownCities.clear();
    state.showsBorders = !arguments.removeAll("--no-borders");
    const bool forecast = arguments.removeAll("--forecast");
    const auto size = QRegularExpression(R"(^(\d+)x(\d+)@[\d.]+$)").match(arguments.value(1));
    bool isNumber = false;
    const double phase = arguments.value(2).toDouble(&isNumber);
    const bool isUnknown = std::ranges::any_of(arguments, [](const QString &word) { return word.startsWith("--"); });
    if (arguments.size() < 3 || arguments.size() > 4 || !size.hasMatch() || !isNumber || !(phase >= 0 && phase <= 1) || isUnknown) throw std::runtime_error(usage);

    std::vector<std::shared_ptr<FieldStore>> stores;
    for (Species s : show::species(show)) {
        const QString folder = arguments.size() < 4 ? FieldStore::defaultFolder(s) : show == Show::Together ? arguments[3] + "/" + species::folderName(s) : arguments[3];
        // A run's fields have the same names, and would be shown as analyses.
        if (const QDir real(QDir(folder).canonicalPath()); ForecastRun::named(real.dirName())) throw std::runtime_error("FIELDS is a forecast run. Give the folder that its forecast folder is in, and --forecast");
        stores.push_back(std::make_shared<FieldStore>(s, folder, true));
    }
    Engine engine(stores, show, forecast);
    if (forecast && !(engine.window() && engine.window()->run)) throw std::runtime_error("No forecast run in that folder meets the analysis");
    engine.seek(phase);
    engine.daylight = daylight;
    if (now) engine.clock = [time = *now] { return time; };
    if (visited) engine.flyTo(*visited, *along);
    state.engine = &engine;
    state.moment = engine.advance(0);
    if (const auto window = engine.window())
        for (Species s : state.moment.layers()) {
            engine.statistics(s).computeNow(*window);
            if (const auto home = state.home()) engine[s].home.computeNow(*window, GridCell::of(*home));
        }

    state.isStill = true;
    state.size = {size.captured(1).toDouble(), size.captured(2).toDouble()};
    state.scale = qGuiApp->devicePixelRatio();
    // Room for a bar above and one below, as in the Mac app's stills.
    state.free = {0, 34, state.size.width(), state.size.height() - 104};
    const Layout layout(state.size, state.free, state.arrangement);
    state.center = layout.center;
    state.radius = layout.radius;
    QImage picture = GlobeStill::drawn(state);
    if (picture.isNull()) throw std::runtime_error("The globe was not drawn. A still needs Vulkan");

    // The words need no GPU.
    QQuickRenderControl control;
    QQuickWindow window(&control);
    window.setColor(Qt::transparent);
    window.resize(state.size.toSize());
    PlacesItem places(window.contentItem());
    places.setEvents(events);
    places.setSize(state.size);
    places.setState(state);
    QImage names = window.grabWindow();
    if (names.isNull()) throw std::runtime_error("The names were not drawn");
    names.setDevicePixelRatio(1);
    picture.setDevicePixelRatio(1);
    QPainter painter(&picture);
    painter.setRenderHint(QPainter::SmoothPixmapTransform);
    painter.drawImage(0, 0, names);
    // Qt's software renderer leaves these out.
    Panels panels;
    panels.update(state, [&](Species s) -> StatsCache & { return engine.statistics(s); });
    for (const Piece &p : panels.pieces()) {
        if (p.hidden || p.rect.isEmpty()) continue;
        painter.setOpacity(panels.opacity(p.group));
        if (p.kind == Piece::Box) painter.fillRect(p.rect, p.color);
        else if (!p.image.isNull()) painter.drawImage(p.rect, p.image, p.source.isNull() ? QRectF(p.image.rect()) : p.source);
    }
    painter.end();
    if (!picture.convertToFormat(QImage::Format_RGB888).save(arguments[0], "PNG")) throw std::runtime_error("The snapshot was not saved");
}

int snapshot(int count, char **words) {
    // The only platform of Qt's with Vulkan and without a desktop. Nothing is shown.
    qputenv("QT_QPA_PLATFORM", "vkkhrdisplay");
    // The scale belongs to the whole program in Qt, so it is read before anything else.
    for (int i = 0; i < count; i++) if (const char *at = strchr(words[i], '@'); at && i == 3) qputenv("QT_SCALE_FACTOR", at + 1);
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    QGuiApplication app(count, words);
    try { draw(app.arguments().mid(2)); } catch (const std::exception &error) {
        fprintf(stderr, "%s\n", error.what());
        return 1;
    }
    return 0;
}
