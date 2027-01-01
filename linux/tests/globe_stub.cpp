// Just enough of the data part for the globe's tests. Used only where that part is not in the build.
#include "Engine.h"
#include "FieldStore.h"
#include "Look.h"
#include <QFile>
#include <QTimeZone>
#include <cmath>

SaltStyle Look::core(int layers) const {
    const bool same = palette == Palette::Aurora || palette == Palette::Ember;
    return {theme == Theme::Day ? SALT_LOOK_DAY : SALT_LOOK_NIGHT, layers > 1 && same ? SALT_PALETTE_BY_LAYER : SaltPalette(palette)};
}
SaltGlobe Look::coreGlobe() const { return SaltGlobe(globe); }
float Look::latitude() const { return std::array{65.0f, 30.0f, 0.0f, -14.0f, -65.0f}[size_t(tilt)]; }
std::array<float, 3> Look::page() const {
    if (theme == Theme::Night) return {0, 0, 0};
    return theme == Theme::Dusk ? std::array{0.030f, 0.062f, 0.150f} : std::array{0.985f, 0.968f, 0.930f};
}
QColor Look::pageColor() const { const auto p = page(); return QColor::fromRgbF(p[0], p[1], p[2]); }

SaltLayer species::core(Species s) { return SaltLayer(s); }
std::vector<Species> show::species(Show s) {
    switch (s) {
    case Show::Dust: return {Species::Dust};
    case Show::Together: return {Species::Salt, Species::Dust};
    case Show::Vapor: return {Species::Vapor};
    case Show::Rain: return {Species::Rain};
    default: return {Species::Salt};
    }
}

QDateTime ModelStep::date() const { return QDateTime::fromSecsSinceEpoch(index * seconds + offset, QTimeZone::UTC); }
QString ModelStep::fileName() const { return date().toString("yyyyMMdd_HHmm") + ".f16"; }
FieldWindow::Bracket FieldWindow::bracket(double phase) const {
    const double position = std::clamp(phase, 0.0, 1.0) * intervals();
    const int i = std::min(int(position), intervals() - 1);
    return {oldest().advanced(i), oldest().advanced(i + 1), position - i};
}

struct FieldStore::Private { std::map<int64_t, Halves> read; };
FieldStore::FieldStore(Species species, const QString &folder) : species(species), folder(folder), d(std::make_unique<Private>()) {}
FieldStore::~FieldStore() = default;
Halves FieldStore::field(const FieldID &id) const {
    Halves &known = d->read[id.number()];
    if (known) return known;
    // The one run in the frozen copy.
    const QString run = id.run ? "/forecast/" + QDir(folder + "/forecast").entryList(QDir::Dirs | QDir::NoDotAndDotDot).value(0) : QString();
    QFile file(folder + run + "/" + id.step.fileName());
    if (!file.open(QIODevice::ReadOnly) || file.size() != fileSize) return nullptr;
    std::shared_ptr<uint16_t> bytes(new uint16_t[SALT_CELLS], std::default_delete<uint16_t[]>());
    file.read(reinterpret_cast<char *>(bytes.get()), fileSize);
    return known = bytes;
}
std::optional<FieldWindow> FieldStore::bestWindow() const {
    const QString newest = QDir(folder).entryList({"*.f16"}, QDir::Files, QDir::Name).value(0).isEmpty()
        ? QString() : QDir(folder).entryList({"*.f16"}, QDir::Files, QDir::Name).last();
    QDateTime date = QDateTime::fromString(newest.left(13), "yyyyMMdd_HHmm");
    if (!date.isValid()) return {};
    date.setTimeZone(QTimeZone::UTC);
    const int offset = species == Species::Vapor ? 0 : ModelStep::seconds / 2;
    return FieldWindow{ModelStep{(date.toSecsSinceEpoch() - offset) / ModelStep::seconds, offset}, {}};
}

struct Engine::Private { std::vector<std::shared_ptr<FieldStore>> stores; std::optional<FieldWindow> window; double phase = 0; };
Engine::Engine(std::vector<std::shared_ptr<FieldStore>> stores, Show, bool includesForecast, QObject *parent)
    : QObject(parent), d(std::make_unique<Private>()) {
    d->window = stores[0]->bestWindow();
    if (includesForecast) d->window->run = ForecastRun{ModelStep{(d->window->newest.index + 1) / 8 * 8 - 1}};
    d->stores = std::move(stores);
}
Engine::~Engine() = default;
FieldStore &Engine::store(Species s) {
    for (auto &store : d->stores) if (store->species == s) return *store;
    return *d->stores[0];
}
void Engine::seek(double phase) { d->phase = phase; }
Moment Engine::advance(double) {
    const FieldWindow window = *d->window;
    Moment m;
    m.species = d->stores[0]->species;
    m.phase = d->phase;
    m.window = window;
    m.longitude = -150 - 360 * m.phase * window.span();
    m.saltOpacity = 1;
    m.pair = window.bracket(m.phase);
    const auto motion = [&](FieldStore &store, ModelStep a) -> Halves {
        const Halves from = store.field(window.id(a)), to = store.field(window.id(a.advanced(1)));
        if (!from || !to) return nullptr;
        std::shared_ptr<uint16_t> out(new uint16_t[SALT_MOTION_VALUES], std::default_delete<uint16_t[]>());
        salt_motion(species::core(store.species), from.get(), to.get(), out.get());
        return out;
    };
    const auto path = [&](FieldStore &store) {
        const ModelStep a = m.pair->a;
        return Path{motion(store, a.advanced(-1)), motion(store, a), motion(store, a.advanced(1))};
    };
    m.path = path(*d->stores[0]);
    if (d->stores.size() > 1) {
        m.second = d->stores[1]->species;
        m.secondPath = path(*d->stores[1]);
        m.top = species::sharedTop;
    }
    return m;
}
