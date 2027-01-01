#pragma once
// Port of Cities.swift without its dialog: how many cities to show, and one a person adds to those on the globe.
#include "SaltCore.h"
#include <QRegularExpression>
#include <QString>
#include <QVariant>
#include <algorithm>
#include <cmath>
#include <optional>
#include <utility>
#include <vector>

struct Place {
    QString name;
    double latitude = 0, longitude = 0;
    /// At most one of a person's own cities. Its name has its own color and comes before every other.
    bool isHome = false;
    bool operator==(const Place &) const = default;
    /// The same city, whether it is the home or not.
    bool isSame(const std::optional<Place> &other) const;
};

inline bool Place::isSame(const std::optional<Place> &other) const {
    return other && name == other->name && latitude == other->latitude && longitude == other->longitude;
}

/// The one cell of the model's grid that holds a place. A value stands at the middle of its cell, as the shader draws it:
/// column 0 at 180W, 0.3125° apart and around the date line, and row 0 at 90S, 0.25° apart. The rows at the poles are half as tall.
struct GridCell {
    int column = 0, row = 0;
    static GridCell of(double latitude, double longitude) {
        const int east = int(std::floor((longitude + 180) / 0.3125 + 0.5));
        return {(east % SALT_COLUMNS + SALT_COLUMNS) % SALT_COLUMNS, std::clamp(int(std::floor((latitude + 90) / 0.25 + 0.5)), 0, SALT_ROWS - 1)};
    }
    static GridCell of(const Place &p) { return of(p.latitude, p.longitude); }
    bool operator==(const GridCell &) const = default;
};

/// How many cities there are to show. Each choice adds to the one before it, and names still give way where they would meet.
enum class CityDensity { Own, Few, Standard, Many, Most };
namespace cityDensity {
inline const std::vector<CityDensity> &all()
{
    static const std::vector<CityDensity> list{CityDensity::Own, CityDensity::Few, CityDensity::Standard, CityDensity::Many, CityDensity::Most};
    return list;
}
inline QString raw(CityDensity c) { static const char *const names[] = {"own", "few", "standard", "many", "most"}; return QString::fromLatin1(names[int(c)]); }
inline std::optional<CityDensity> named(const QString &word)
{
    for (CityDensity c : all())
        if (raw(c) == word) return c;
    return std::nullopt;
}
/// So many names that one is always near another. Each is then shown or not, with a short fade between, and none stays half faded.
inline bool isCrowded(CityDensity c) { return c == CityDensity::Many || c == CityDensity::Most; }
}

namespace places {
/// A latitude and longitude as people write them: 40.69, -111.88 or 40.69° N, 111.88° W or 40°41′ N 111°53′ W. Nothing for anything else.
inline std::optional<std::pair<double, double>> coordinates(const QString &text)
{
    QString words = text.toUpper();
    static constexpr const char *swaps[][2] = {{"NORTH", "N"}, {"SOUTH", "S"}, {"EAST", "E"}, {"WEST", "W"}, {"−", "-"}, {"–", "-"}, {"—", "-"}, {"º", "°"},
                                               {"’", "′"}, {"'", "′"}, {"”", "″"}, {"\"", "″"}, {"(", " "}, {")", " "}, {"[", " "}, {"]", " "}};
    for (const auto &[from, to] : swaps) words.replace(QString::fromUtf8(from), QString::fromUtf8(to));
    static const QRegularExpression form(QString::fromUtf8(R"(\s*([NSEW])?\s*([+-])?(\d+(?:\.\d+)?)(?:\s*°)?(?:\s*(\d+(?:\.\d+)?)\s*′(?:\s*(\d+(?:\.\d+)?)\s*″)?)?)"),
                                         QRegularExpression::UseUnicodePropertiesOption);
    static const QRegularExpression letter(QStringLiteral("\\s*([NSEW])"), QRegularExpression::UseUnicodePropertiesOption);
    static const QRegularExpression gap(QStringLiteral("\\s*[,;/]\\s*|\\s+"), QRegularExpression::UseUnicodePropertiesOption);
    qsizetype at = 0;
    const auto next = [&](const QRegularExpression &what) {
        const auto match = what.match(words, at, QRegularExpression::NormalMatch, QRegularExpression::AnchorAtOffsetMatchOption);
        if (match.hasMatch()) at = match.capturedEnd();
        return match;
    };
    /// An angle, with its letter before or after it.
    struct Angle { double value; QChar way; };
    const auto angle = [&]() -> std::optional<Angle> {
        const auto m = next(form);
        if (!m.hasMatch()) return std::nullopt;
        QChar way = m.captured(1).isEmpty() ? QChar() : m.captured(1).front();
        if (way.isNull())
            if (const auto after = next(letter); after.hasMatch()) way = after.captured(1).front();
        bool isRead = true, ok = true;
        const auto number = [&](int i) {
            const double v = m.captured(i).isEmpty() ? 0 : m.captured(i).toDouble(&ok);
            isRead = isRead && ok;
            return v;
        };
        const double degrees = number(3), minutes = number(4), seconds = number(5);
        if (!isRead || minutes >= 60 || seconds >= 60 || (!way.isNull() && !m.captured(2).isEmpty())) return std::nullopt;
        const double size = degrees + minutes / 60 + seconds / 3600;
        return Angle{m.captured(2) == QLatin1String("-") || way == u'S' || way == u'W' ? -size : size, way};
    };
    const auto first = angle();
    if (!first || !next(gap).hasMatch()) return std::nullopt;
    const auto second = angle();
    if (!second || !words.mid(at).trimmed().isEmpty() || first->way.isNull() != second->way.isNull()) return std::nullopt;
    const bool isTurned = first->way == u'E' || first->way == u'W';
    if (!second->way.isNull() && (second->way == u'N' || second->way == u'S') != isTurned) return std::nullopt;
    const double latitude = isTurned ? second->value : first->value, longitude = isTurned ? first->value : second->value;
    if (std::abs(latitude) > 90 || std::abs(longitude) > 180) return std::nullopt;
    return std::pair{latitude, longitude};
}

/// The saved form, for the ownCities setting: a list of name, latitude and longitude. A bad entry is left out.
inline std::vector<Place> read(const QVariantList &saved)
{
    std::vector<Place> all;
    bool hasHome = false;
    for (const QVariant &entry : saved) {
        const QVariantMap map = entry.toMap();
        const QString name = map.value(QStringLiteral("name")).toString();
        bool hasLatitude = false, hasLongitude = false;
        const double latitude = map.value(QStringLiteral("latitude")).toDouble(&hasLatitude), longitude = map.value(QStringLiteral("longitude")).toDouble(&hasLongitude);
        if (!name.isEmpty() && hasLatitude && hasLongitude && std::abs(latitude) <= 90 && std::abs(longitude) <= 180) {
            const bool isHome = !hasHome && map.value(QStringLiteral("home")).toBool();
            hasHome = hasHome || isHome;
            all.push_back({name, latitude, longitude, isHome});
        }
    }
    return all;
}

inline QVariantList saved(const std::vector<Place> &all)
{
    QVariantList list;
    for (const Place &p : all)
        list << QVariantMap{{QStringLiteral("name"), p.name}, {QStringLiteral("latitude"), p.latitude}, {QStringLiteral("longitude"), p.longitude}, {QStringLiteral("home"), p.isHome}};
    return list;
}

/// One more city, in place of another of the same name. A new home takes over from the old one, which stays as a city.
inline std::vector<Place> adding(Place place, const std::vector<Place> &own)
{
    for (const Place &p : own) place.isHome = place.isHome || (p.name == place.name && p.isHome);
    std::vector<Place> all;
    for (Place p : own) {
        if (p.name == place.name) continue;
        p.isHome = p.isHome && !place.isHome;
        all.push_back(p);
    }
    all.push_back(place);
    return all;
}
}
