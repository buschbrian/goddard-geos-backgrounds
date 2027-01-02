#include "Settings.h"
#include <QJsonArray>
#include <QJsonDocument>
#include <QStandardPaths>

namespace themeChoice {
QString raw(ThemeChoice t) { return t == ThemeChoice::Match ? QStringLiteral("match") : look::raw(Theme(t)); }
std::optional<ThemeChoice> named(const QString &word) { return chosen(Settings::themes(), raw, word); }
}

const std::vector<Settings::Speed> &Settings::speeds() {
    static const std::vector<Speed> all{{"fast", "Fast, 2 seconds a day", 2}, {"normal", "Normal, 8 seconds a day", 8}, {"slow", "Slow, 40 seconds a day", 40}};
    return all;
}
const std::vector<ThemeChoice> &Settings::themes() {
    static const std::vector all{ThemeChoice::Night, ThemeChoice::Dusk, ThemeChoice::Day, ThemeChoice::Match};
    return all;
}
const std::vector<Palette> &Settings::palettes() {
    static const std::vector all{Palette::ByLayer, Palette::Neon, Palette::Aurora, Palette::Ember, Palette::Soft};
    return all;
}
const std::vector<Globe> &Settings::globes() {
    static const std::vector all{Globe::Lights, Globe::Dark, Globe::Outlines};
    return all;
}
const std::vector<Tilt> &Settings::tilts() {
    static const std::vector all{Tilt::Arctic, Tilt::North, Tilt::Equator, Tilt::South, Tilt::Antarctic};
    return all;
}

QString Settings::defaultFile() {
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/geos-visualization-background/settings.conf";
}

Settings::Settings(const QString &path) : path(path) {
    QSettings file(path, QSettings::IniFormat);
    auto word = [&](const char *key) { return file.value(key).toString(); };
    // Only the two words count, so that anything else turns nothing on.
    auto flag = [&](const char *key, bool standard) { return word(key) == "true" || (word(key) != "false" && standard); };
    show = show::named(word("show")).value_or(show);
    theme = themeChoice::named(word("theme")).value_or(theme);
    colors = look::palette(word("colors")).value_or(colors);
    globe = look::globe(word("globe")).value_or(globe);
    from = look::tilt(word("from")).value_or(from);
    daylight = daylightChoice::named(word("daylight")).value_or(daylight);
    if (double seconds = file.value("secondsPerDay").toDouble(); seconds > 0) secondsPerDay = std::max(seconds, 1.0);
    showPlaces = flag("showPlaces", showPlaces);
    showHomeValue = flag("homeValue", showHomeValue);
    showBorders = flag("showBorders", showBorders);
    showPanels = flag("showPanels", showPanels);
    showEvents = flag("showEvents", showEvents);
    includeForecast = flag("includeForecast", includeForecast);
    fullRateOnBattery = flag("fullRateOnBattery", fullRateOnBattery);
    if (word("turnsGlobe") == "true" || word("turnsGlobe") == "false") turnsGlobe = flag("turnsGlobe", true);
    if (auto sides = word("margins").split(' ', Qt::SkipEmptyParts); sides.size() == 4)
        margins = QMargins(sides[3].toInt(), sides[0].toInt(), sides[1].toInt(), sides[2].toInt());
    for (const QString &one : word("hiddenPanels").split(' ')) if (const auto p = panel::named(one)) arrangement.hidden.insert(*p);
    for (const QString &one : word("swappedPanels").split(' ')) if (const auto r = row::named(one)) arrangement.swapped.insert(*r);
    arrangement.text = textSize::named(word("textSize")).value_or(arrangement.text);
    arrangement.globe = globeSize::named(word("globeSize")).value_or(arrangement.globe);
    arrangement.chart = chartSubject::named(word("chartShows")).value_or(arrangement.chart);
    cities = cityDensity::named(word("cities")).value_or(cities);
    unavailable = word("unavailable").split(' ', Qt::SkipEmptyParts);
    const QString cityText = file.value("ownCities").toStringList().join(',');   // a comma outside quotes makes a list of it
    const QJsonDocument cityList = QJsonDocument::fromJson(cityText.toUtf8());
    ownCities = places::read(cityList.array().toVariantList());
    if (!cityText.isEmpty() && (!cityList.isArray() || size_t(cityList.array().size()) != ownCities.size())) {
        qWarning("Not every city in %s could be read. They are kept as ownCitiesUnread", qPrintable(path));
        damaged = ownCities;
        file.setValue("ownCitiesUnread", cityText);
    }
    save();
}

Look Settings::look(bool prefersLight) const {
    return {theme == ThemeChoice::Match ? (prefersLight ? Theme::Day : Theme::Night) : Theme(theme), colors, globe, from};
}

bool Settings::save() {
    QSettings file(path, QSettings::IniFormat);   // a new one each time, as its error would stay
    file.setValue("show", show::raw(show));
    file.setValue("theme", themeChoice::raw(theme));
    file.setValue("colors", look::raw(colors));
    file.setValue("globe", look::raw(globe));
    file.setValue("from", look::raw(from));
    file.setValue("daylight", daylightChoice::raw(daylight));
    file.setValue("secondsPerDay", secondsPerDay);
    file.setValue("showPlaces", showPlaces);
    file.setValue("homeValue", showHomeValue);
    file.setValue("showBorders", showBorders);
    file.setValue("showPanels", showPanels);
    file.setValue("showEvents", showEvents);
    file.setValue("includeForecast", includeForecast);
    file.setValue("fullRateOnBattery", fullRateOnBattery);
    if (turnsGlobe) file.setValue("turnsGlobe", *turnsGlobe); else file.remove("turnsGlobe");
    if (margins) file.setValue("margins", QString("%1 %2 %3 %4").arg(margins->top()).arg(margins->right()).arg(margins->bottom()).arg(margins->left()));
    else file.remove("margins");
    QStringList hidden, swapped;
    for (Panel p : arrangement.hidden) hidden << panel::raw(p);
    for (Row r : arrangement.swapped) swapped << row::raw(r);
    file.setValue("hiddenPanels", hidden.join(' '));
    file.setValue("swappedPanels", swapped.join(' '));
    file.setValue("textSize", textSize::raw(arrangement.text));
    file.setValue("globeSize", globeSize::raw(arrangement.globe));
    file.setValue("chartShows", chartSubject::raw(arrangement.chart));
    file.setValue("cities", cityDensity::raw(cities));
    file.setValue("unavailable", unavailable.join(' '));
    if (!damaged || ownCities != *damaged) {
        damaged.reset();
        file.setValue("ownCities", QString::fromUtf8(QJsonDocument(QJsonArray::fromVariantList(places::saved(ownCities))).toJson(QJsonDocument::Compact)));
    }
    file.sync();
    return file.status() == QSettings::NoError && file.isWritable();
}
