#include "Daylight.h"
#include <algorithm>
#include <cmath>
#include <numbers>

using namespace Qt::StringLiterals;

Sun Sun::at(const QDateTime &date) {
    const double days = double(date.toMSecsSinceEpoch()) / 86'400'000 - 10'957.5, degree = std::numbers::pi / 180;   // since noon on 1 January 2000
    const double anomaly = (357.528 + 0.9856003 * days) * degree;
    const double along = (280.460 + 0.9856474 * days + 1.915 * std::sin(anomaly) + 0.020 * std::sin(2 * anomaly)) * degree, tilt = (23.439 - 0.0000004 * days) * degree;
    // The sun among the stars, less how far the Earth has turned under them.
    const double ascension = std::atan2(std::cos(tilt) * std::sin(along), std::cos(along)) / degree;
    return {std::asin(std::sin(tilt) * std::sin(along)) / degree, std::remainder(ascension - 280.46062 - 360.98564737 * days, 360.0)};
}

const std::vector<Daylight> &daylightChoice::all() {
    static const std::vector list{Daylight::Off, Daylight::Shown, Daylight::Now};
    return list;
}
QString daylightChoice::raw(Daylight d) { return d == Daylight::Off ? u"off"_s : d == Daylight::Shown ? u"shown"_s : u"now"_s; }
std::optional<Daylight> daylightChoice::named(const QString &word) {
    for (Daylight d : all()) if (raw(d) == word) return d;
    return {};
}

std::optional<QDateTime> daylightChoice::time(Daylight d, const std::optional<QDateTime> &shown, const QDateTime &now, double secondsPerDay, bool reducesMotion) {
    switch (d) {
    case Daylight::Off: return {};
    case Daylight::Shown: return reducesMotion || secondsPerDay < 5 ? std::nullopt : shown;
    case Daylight::Now: return now;
    }
    Q_UNREACHABLE();
}

std::optional<Sun> SunPath::follow(const std::optional<Sun> &sun, std::optional<double> elapsed) {
    const std::optional<Sun> before = std::exchange(last, sun);
    if (!sun || !before || !elapsed) {
        lag = {};
        return sun;
    }
    // At the Normal speed a frame that came late moves it 11 degrees at most.
    const double jump = std::remainder(before->longitude - sun->longitude, 360.0);
    if (std::abs(jump) > 15) lag = {lag.latitude + before->latitude - sun->latitude, std::remainder(lag.longitude + jump, 360.0)};
    const double left = std::exp(-std::max(*elapsed, 0.0) * 4);
    lag = {lag.latitude * left, lag.longitude * left};
    return Sun{sun->latitude + lag.latitude, std::remainder(sun->longitude + lag.longitude, 360.0)};
}
