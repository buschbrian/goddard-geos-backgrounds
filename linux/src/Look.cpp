#include "Look.h"
#include <algorithm>
#include <cmath>

using namespace Qt::StringLiterals;

float toSRGB(float c) { return c <= 0.0031308f ? c * 12.92f : 1.055f * std::pow(c, 1 / 2.4f) - 0.055f; }

SaltStyle Look::core(int layers) const {
    // Two layers at once need a hue each.
    const bool tellsLayersApart = palette != Palette::Aurora && palette != Palette::Ember;
    return {theme == Theme::Day ? SALT_LOOK_DAY : SALT_LOOK_NIGHT, SaltPalette(layers > 1 && !tellsLayersApart ? Palette::ByLayer : palette)};
}
static_assert(int(Palette::ByLayer) == SALT_PALETTE_BY_LAYER && int(Palette::Neon) == SALT_PALETTE_NEON && int(Palette::Aurora) == SALT_PALETTE_AURORA
              && int(Palette::Ember) == SALT_PALETTE_EMBER && int(Palette::Soft) == SALT_PALETTE_SOFT);
SaltGlobe Look::coreGlobe() const { return SaltGlobe(globe); }
static_assert(int(Globe::Lights) == SALT_GLOBE_LIGHTS && int(Globe::Dark) == SALT_GLOBE_DARK && int(Globe::Outlines) == SALT_GLOBE_OUTLINES);

float Look::latitude() const {
    switch (tilt) {
    case Tilt::Arctic: return 65;
    case Tilt::North: return 30;
    case Tilt::Equator: return 0;
    case Tilt::South: return -14;
    case Tilt::Antarctic: return -65;
    }
    Q_UNREACHABLE();
}
std::array<float, 3> Look::page() const {
    switch (theme) {
    case Theme::Night: return {0, 0, 0};
    case Theme::Dusk: return {0.030f, 0.062f, 0.150f};
    case Theme::Day: return {0.985f, 0.968f, 0.930f};
    }
    Q_UNREACHABLE();
}
QColor Look::pageColor() const {
    const auto p = page();
    return QColor::fromRgbF(p[0], p[1], p[2]);
}
/// Text. On a light page faint ink needs to be a little stronger to read as well.
QColor Look::ink(double alpha) const {
    return theme == Theme::Day ? QColor::fromRgbF(0.07f, 0.13f, 0.27f, float(std::min(alpha + 0.08, 1.0))) : QColor::fromRgbF(0.90f, 0.95f, 1, float(alpha));
}
/// Warm and light at night, warm and deep by day, so it reads over any layer's color.
QColor Look::home() const { return theme == Theme::Day ? QColor::fromRgbF(0.72f, 0.16f, 0.04f) : QColor::fromRgbF(1, 0.80f, 0.28f); }
/// Thin rules, tracks and borders.
QColor Look::rule(double alpha) const {
    return theme == Theme::Day ? QColor::fromRgbF(0.10f, 0.20f, 0.38f, float(alpha)) : QColor::fromRgbF(0.7f, 0.85f, 1, float(alpha));
}
/// The globe's open ocean as the shader lights it, which the color bars are drawn over.
std::array<float, 3> Look::ocean() const { return theme == Theme::Day ? std::array{0.80f, 0.89f, 0.93f} : std::array{0.04f, 0.05f, 0.11f}; }

namespace look {
// In the order of each enum.
static const QStringList themes{u"night"_s, u"dusk"_s, u"day"_s}, palettes{u"byLayer"_s, u"neon"_s, u"aurora"_s, u"ember"_s, u"soft"_s},
    globes{u"lights"_s, u"dark"_s, u"outlines"_s}, tilts{u"arctic"_s, u"north"_s, u"equator"_s, u"south"_s, u"antarctic"_s};

QString raw(Theme t) { return themes[int(t)]; }
QString raw(Palette p) { return palettes[int(p)]; }
QString raw(Globe g) { return globes[int(g)]; }
QString raw(Tilt t) { return tilts[int(t)]; }

QString name(Theme t) { return QStringList{u"Night"_s, u"Dusk"_s, u"Day"_s}[int(t)]; }
QString name(Palette p) { return QStringList{u"By Layer"_s, u"Neon"_s, u"Aurora"_s, u"Ember"_s, u"Soft"_s}[int(p)]; }
/// The Day globe is a sunlit one, so it has no lights to show.
QString name(Globe g, Theme t) {
    if (g == Globe::Outlines) return u"Outlines"_s;
    if (g == Globe::Lights) return t == Theme::Day ? u"City Lights (Night and Dusk only)"_s : u"City Lights"_s;
    return t == Theme::Day ? u"Plain Land"_s : u"Dark Land"_s;
}
QString name(Tilt t) { return QStringList{u"From the Arctic"_s, u"From the North"_s, u"From the Equator"_s, u"From the South"_s, u"From the Antarctic"_s}[int(t)]; }

template <class T> static std::optional<T> find(const QStringList &names, const QString &name) {
    const auto i = names.indexOf(name);
    return i < 0 ? std::nullopt : std::optional(T(i));
}
std::optional<Theme> theme(const QString &name) { return find<Theme>(themes, name); }
std::optional<Palette> palette(const QString &name) { return find<Palette>(palettes, name); }
std::optional<Globe> globe(const QString &name) { return find<Globe>(globes, name); }
std::optional<Tilt> tilt(const QString &name) { return find<Tilt>(tilts, name); }
}

Tilt look::showing(Tilt now, double latitude) {
    const auto away = [&](Tilt t) { return std::abs(Look{.tilt = t}.latitude() - latitude); };
    if (away(now) <= 35) return now;
    return std::ranges::min({Tilt::Arctic, Tilt::North, Tilt::Equator, Tilt::South, Tilt::Antarctic}, {}, away);
}
