#pragma once
// Port of Cities.swift without its dialog: a city a person adds to those on the globe.
#include <QRegularExpression>
#include <QString>
#include <QVariant>
#include <cmath>
#include <optional>
#include <utility>
#include <vector>

struct Place {
    QString name;
    double latitude = 0, longitude = 0;
    bool operator==(const Place &) const = default;
};

namespace places {
/// Two numbers, such as 40.69, -111.88, as latitude and longitude. Nothing for anything else.
inline std::optional<std::pair<double, double>> coordinates(const QString &text)
{
    static const auto form = QRegularExpression(QRegularExpression::anchoredPattern(
        QStringLiteral("\\s*([-\u2212]?\\d+(?:\\.\\d+)?)\u00b0?\\s*[,\\s]\\s*([-\u2212]?\\d+(?:\\.\\d+)?)\u00b0?\\s*")));
    const auto match = form.match(text);
    if (!match.hasMatch()) return std::nullopt;
    auto number = [&](int i) { return match.captured(i).replace(QChar(0x2212), QLatin1Char('-')).toDouble(); };
    const double latitude = number(1), longitude = number(2);
    if (std::abs(latitude) > 90 || std::abs(longitude) > 180) return std::nullopt;
    return std::pair{latitude, longitude};
}

/// The saved form, for the ownCities setting: a list of name, latitude and longitude. A bad entry is left out.
inline std::vector<Place> read(const QVariantList &saved)
{
    std::vector<Place> all;
    for (const QVariant &entry : saved) {
        const QVariantMap map = entry.toMap();
        const QString name = map.value(QStringLiteral("name")).toString();
        bool hasLatitude = false, hasLongitude = false;
        const double latitude = map.value(QStringLiteral("latitude")).toDouble(&hasLatitude), longitude = map.value(QStringLiteral("longitude")).toDouble(&hasLongitude);
        if (!name.isEmpty() && hasLatitude && hasLongitude && std::abs(latitude) <= 90 && std::abs(longitude) <= 180) all.push_back({name, latitude, longitude});
    }
    return all;
}

inline QVariantList saved(const std::vector<Place> &all)
{
    QVariantList list;
    for (const Place &p : all)
        list << QVariantMap{{QStringLiteral("name"), p.name}, {QStringLiteral("latitude"), p.latitude}, {QStringLiteral("longitude"), p.longitude}};
    return list;
}
}
