#pragma once
// Port of Daylight.swift.
#include <QDateTime>
#include <QString>
#include <optional>
#include <vector>

/// The place where the sun is overhead, in degrees. Worked out from the time alone with the Astronomical Almanac's short formula,
/// good to about 0.01 degrees from 1950 to 2050.
struct Sun {
    double latitude = 0, longitude = 0;
    static Sun at(const QDateTime &);
    bool operator==(const Sun &) const = default;
};

/// Which side of the globe is lit. Off shows every place at night.
enum class Daylight { Off, Shown, Now };
namespace daylightChoice {
const std::vector<Daylight> &all();
QString raw(Daylight);
std::optional<Daylight> named(const QString &);
/// The time the sun is drawn for, if it is drawn. At the Fast speed the day sweeps round too quickly to follow, and reduced motion asks for less.
std::optional<QDateTime> time(Daylight, const std::optional<QDateTime> &shown, const QDateTime &now, double secondsPerDay, bool reducesMotion);
}

/// The sun from frame to frame. Where the time jumps, as when the loop starts again, it glides to its new place in about a second.
class SunPath {
public:
    /// Without an elapsed time there is no later frame to glide in.
    std::optional<Sun> follow(const std::optional<Sun> &, std::optional<double> elapsed);

private:
    std::optional<Sun> last;
    Sun lag;
};
