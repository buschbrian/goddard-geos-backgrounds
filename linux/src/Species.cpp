#include "Species.h"
#include <algorithm>
#include <charconv>

using namespace Qt::StringLiterals;

namespace species {
const std::vector<Species> &all() {
    static const std::vector list{Species::Salt, Species::Dust, Species::Vapor, Species::Carbon, Species::SulfateNitrate, Species::AllAerosols, Species::Rain};
    return list;
}
SaltLayer core(Species s) { return SaltLayer(s); }
static_assert(int(Species::Salt) == SALT_LAYER_SEA_SALT && int(Species::Dust) == SALT_LAYER_DUST && int(Species::Vapor) == SALT_LAYER_WATER_VAPOR
              && int(Species::Carbon) == SALT_LAYER_CARBON && int(Species::SulfateNitrate) == SALT_LAYER_SULFATE_NITRATE
              && int(Species::AllAerosols) == SALT_LAYER_ALL_AEROSOLS && int(Species::Rain) == SALT_LAYER_RAIN);

QString raw(Species s) {
    switch (s) {
    case Species::Salt: return u"salt"_s;
    case Species::Dust: return u"dust"_s;
    case Species::Vapor: return u"vapor"_s;
    case Species::Carbon: return u"carbon"_s;
    case Species::SulfateNitrate: return u"sulfate-nitrate"_s;
    case Species::AllAerosols: return u"all-aerosols"_s;
    case Species::Rain: return u"rain"_s;
    }
    Q_UNREACHABLE();
}
std::optional<Species> named(const QString &name) {
    const auto it = std::ranges::find(all(), name, raw);
    return it == all().end() ? std::nullopt : std::optional(*it);
}
QString variable(Species s) { return QString::fromLatin1(salt_layer_variable(core(s))); }
float top(Species s) { return salt_layer_top(core(s)); }
float bottom(Species s) { return salt_layer_bottom(core(s)); }

QString collection(Species s) { return s == Species::Vapor ? u"inst3_2d_asm_Nx"_s : s == Species::Rain ? u"tavg3_2d_smp_Nx"_s : u"tavg3_2d_aer_Nx"_s; }
/// Seconds after 00:00 UTC of the first field each day: the middle of a 3-hour average, or an instant.
int timeOffset(Species s) { return s == Species::Vapor ? 0 : 5'400; }
/// The forecast code follows the clock of the 3-hour averages.
bool hasForecast(Species s) { return s != Species::Vapor; }
/// Salt keeps the folder it had before there were other layers.
QString folderName(Species s) { return s == Species::Salt ? u"fields"_s : raw(s); }

/// Not "smoke": organic carbon also comes from plants and pollution. Not "pollution": sulfate also comes from volcanoes and the sea.
QString name(Species s) {
    switch (s) {
    case Species::Salt: return u"Sea salt"_s;
    case Species::Dust: return u"Dust"_s;
    case Species::Vapor: return u"Water vapor"_s;
    case Species::Carbon: return u"Carbon aerosols"_s;
    case Species::SulfateNitrate: return u"Sulfate and nitrate"_s;
    case Species::AllAerosols: return u"All aerosols"_s;
    case Species::Rain: return u"Rain and snow"_s;
    }
    Q_UNREACHABLE();
}
QString title(Species s) {
    switch (s) {
    case Species::Vapor: return u"Total water vapor in the air column (kg/m²)"_s;
    case Species::SulfateNitrate: return u"Sulfate + nitrate optical depth (dimensionless)"_s;
    case Species::AllAerosols: return u"Total aerosol optical depth (dimensionless)"_s;
    case Species::Rain: return u"Rain and snow (mm per hour)"_s;
    case Species::Carbon: return u"Carbon aerosol optical depth (dimensionless)"_s;
    default: return name(s) + u" aerosol optical depth (dimensionless)"_s;
    }
}
static QString clear(Species s) { return QString::asprintf("clear below %g", bottom(s)); }
QString scaleNote(Species s) {
    switch (s) {
    case Species::Vapor: return u"Fixed linear scale, "_s + clear(s) + u" kg/m²"_s;
    case Species::Rain: return u"Fixed logarithmic scale, "_s + clear(s) + u" mm/h"_s;
    default: return u"Fixed square-root scale, optical depth at 550 nm"_s;
    }
}
/// What the legend beside the globe measures, and its kind of scale.
std::pair<QString, QString> legend(Species s) {
    switch (s) {
    case Species::Vapor: return {u"kg per m²"_s, u"Linear scale, "_s + clear(s)};
    case Species::Rain: return {u"mm per hour"_s, u"Log scale, "_s + clear(s)};
    default: return {u"Optical depth at 550 nm"_s, u"Square-root scale"_s};
    }
}
/// The variable, wavelength or units, and cadence lines of the data panel.
QString variableNote(Species s) {
    const QStringList parts = variable(s).toUpper().split(u',');
    if (parts.size() > 1) return parts.join(u" + "_s);
    if (s == Species::Rain) return parts[0] + u", total precipitation"_s;
    return parts[0] + u", "_s + (s == Species::Vapor ? u"total water vapor"_s : s == Species::AllAerosols ? u"total optical depth"_s : name(s).toLower() + u" optical depth"_s);
}
std::pair<QString, QString> measure(Species s) {
    switch (s) {
    case Species::Vapor: return {u"Units"_s, u"kg/m² of air column"_s};
    case Species::Rain: return {u"Units"_s, u"mm of water per hour"_s};
    default: return {u"Wavelength"_s, u"550 nm"_s};
    }
}
QString cadence(Species s) { return s == Species::Vapor ? u"3-hourly instants"_s : u"3-hourly time averages"_s; }
QStringList method(Species s) {
    const QString weather = u"Weather: hybrid 4D-EnVar data assimilation"_s;
    if (s == Species::Rain) return {weather, u"Rain and snow are made by the model"_s, u"Model grid ~12.5 km"_s};
    if (s == Species::Vapor) return {weather, u"Inputs include radiosondes and satellite radiances"_s, u"Model grid ~12.5 km"_s};
    return {weather, u"Aerosols: GOCART-2G, ~12.5 km model grid"_s,
            s == Species::AllAerosols ? u"Assimilates observations of this total"_s : u"Only total aerosol optical depth is assimilated"_s};
}
/// Statistics count the share of the globe above this.
float shareLevel(Species s) { return s == Species::Vapor ? 40 : s == Species::Rain ? 1 : 0.1f; }
QString shareUnit(Species s) { return s == Species::Vapor ? u" kg/m²"_s : s == Species::Rain ? u" mm/h"_s : QString(); }
QString fixed(double value, int decimals) {
    char text[64];
    const auto end = std::to_chars(text, text + sizeof text, value, std::chars_format::fixed, decimals).ptr;
    return QString::fromLatin1(text, end - text);
}
QString mean(Species s, float value) { return fixed(value, s == Species::Vapor ? 2 : s == Species::Rain ? 3 : 4); }
QString peak(Species s, float value) { return fixed(value, s == Species::Vapor || s == Species::Rain ? (value < 100 ? 1 : 0) : value < 1 ? 3 : 2); }
QString here(Species s, float value) {
    if (s != Species::Vapor && value > 0 && value < (s == Species::Rain ? 0.01f : 0.001f)) return s == Species::Rain ? u"<0.01"_s : u"<0.001"_s;
    return s == Species::Rain && value < 10 ? fixed(value, 2) : peak(s, value);
}
/// Where on its scale a layer takes the color of its name and numbers. Rain is seldom near its top, so those match the blue on the globe.
float accent(Species s) { return s == Species::Rain ? 0.55f : 0.85f; }
/// The layer's own scale color, for lines and marks.
QColor color(Species s, float position, float alpha, SaltStyle style) {
    float c[4];
    salt_color(style, core(s), salt_scale_value(core(s), position), c);
    return QColor::fromRgbF(c[0], c[1], c[2], alpha);
}

std::vector<float> ticks(Species s) {
    switch (s) {
    case Species::Salt: return {0, 0.01f, 0.025f, 0.05f, 0.1f, 0.15f, 0.25f};
    case Species::Dust: case Species::Carbon: return {0, 0.05f, 0.1f, 0.2f, 0.4f, 0.6f, 1};
    case Species::Vapor: return {15, 30, 40, 50, 60, 70};
    case Species::SulfateNitrate: return {0, 0.05f, 0.1f, 0.2f, 0.4f, 0.75f};
    case Species::AllAerosols: return {0, 0.1f, 0.25f, 0.5f, 1, 1.5f};
    case Species::Rain: return {0.03f, 0.1f, 0.3f, 1, 3, 10, 30};
    }
    Q_UNREACHABLE();
}

/// One scale for salt and dust side by side, so equal position means equal optical depth.
/// A cube root keeps faint salt visible beside dust. In the 17 days to 31 Dec 2026, 0.02% of the globe's dust and almost no salt was stronger than this.
std::vector<float> sharedTicks() { return {0, 0.01f, 0.1f, 0.2f, 0.5f, 1}; }
}

namespace show {
// Particles in the air, then water, then all of them.
const std::vector<Show> &all() {
    static const std::vector list{Show::Salt, Show::Dust, Show::Together, Show::Carbon, Show::SulfateNitrate, Show::AllAerosols, Show::Vapor, Show::Rain, Show::Turns};
    return list;
}
std::vector<Species> species(Show s) {
    switch (s) {
    case Show::Salt: return {Species::Salt};
    case Show::Dust: return {Species::Dust};
    case Show::Together: return {Species::Salt, Species::Dust};
    case Show::Carbon: return {Species::Carbon};
    case Show::SulfateNitrate: return {Species::SulfateNitrate};
    case Show::AllAerosols: return {Species::AllAerosols};
    case Show::Vapor: return {Species::Vapor};
    case Show::Rain: return {Species::Rain};
    case Show::Turns: return species::all();
    }
    Q_UNREACHABLE();
}
QString name(Show s) { return s == Show::Turns ? u"Take Turns"_s : s == Show::Together ? u"Salt and dust"_s : species::name(species(s)[0]); }
QString raw(Show s) { return s == Show::Turns ? u"turns"_s : s == Show::Together ? u"together"_s : species::raw(species(s)[0]); }
std::optional<Show> named(const QString &name) {
    const auto it = std::ranges::find(all(), name, raw);
    return it == all().end() ? std::nullopt : std::optional(*it);
}
}
