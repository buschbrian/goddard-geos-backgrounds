#pragma once
// What a person has chosen, kept in $XDG_CONFIG_HOME/geos-visualization-background/settings.conf. Same names and standards as the Mac app's.
#include "Arrangement.h"
#include "Daylight.h"
#include "Look.h"
#include "Place.h"
#include "Species.h"
#include <QMargins>
#include <QSettings>

/// night, dusk, day, or match: what the desktop prefers.
enum class ThemeChoice { Night, Dusk, Day, Match };
namespace themeChoice {
QString raw(ThemeChoice);
std::optional<ThemeChoice> named(const QString &);
}

/// The word without case and hyphens is the same: byLayer is also by-layer.
template <class T, class Name> std::optional<T> chosen(const std::vector<T> &all, Name raw, QString word) {
    word = word.remove('-').toLower();
    for (T one : all) if (raw(one).remove('-').toLower() == word) return one;
    return {};
}

struct Settings {
    struct Speed { QString raw, name; double seconds; };
    static const std::vector<Speed> &speeds();
    static const std::vector<ThemeChoice> &themes();
    static const std::vector<Palette> &palettes();
    static const std::vector<Globe> &globes();
    static const std::vector<Tilt> &tilts();

    /// Reads the file, and writes every setting back, so that a menu can look one up.
    explicit Settings(const QString &file = defaultFile());
    static QString defaultFile();

    Show show = Show::Salt;
    ThemeChoice theme = ThemeChoice::Night;
    Palette colors = Palette::ByLayer;
    Globe globe = Globe::Lights;
    Tilt from = Tilt::South;
    Daylight daylight = Daylight::Off;
    double secondsPerDay = 8;
    bool showPlaces = true, showHomeValue = true, showBorders = true, showPanels = true, showEvents = false, includeForecast = false, fullRateOnBattery = false;
    /// Empty follows the desktop's reduced motion.
    std::optional<bool> turnsGlobe;
    /// Room for bars that the desktop does not tell of. Empty asks the desktop.
    std::optional<QMargins> margins;

    /// Panels turned off, and rows with their sides the other way around.
    Arrangement arrangement;
    std::vector<Place> ownCities;
    CityDensity cities = CityDensity::Standard;
    /// Choices that change nothing on the screens there are, for the menu to leave out. Written only.
    QStringList unavailable;

    Look look(bool prefersLight) const;
    /// False if the file could not be written.
    bool save();

private:
    QString path;
    /// The cities of a file that could not all be read. Its text stays as it is until they are changed.
    std::optional<std::vector<Place>> damaged;
};
