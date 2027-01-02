import Foundation

/// The place where the sun is overhead, in degrees. Worked out from the time alone with the Astronomical Almanac's short formula,
/// good to about 0.01 degrees from 1950 to 2050.
struct Sun: Equatable {
    var latitude, longitude: Double
}

extension Sun {
    init(at date: Date) {
        let days = date.timeIntervalSince1970 / 86_400 - 10_957.5, degree = Double.pi / 180   // since noon on 1 January 2000
        let anomaly = (357.528 + 0.9856003 * days) * degree
        let along = (280.460 + 0.9856474 * days + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly)) * degree, tilt = (23.439 - 0.0000004 * days) * degree
        // The sun among the stars, less how far the Earth has turned under them.
        let ascension = atan2(cos(tilt) * sin(along), cos(along)) / degree
        latitude = asin(sin(tilt) * sin(along)) / degree
        longitude = (ascension - 280.46062 - 360.98564737 * days).remainder(dividingBy: 360)
    }
}

/// Which side of the globe is lit. Off shows every place at night.
enum Daylight: String, CaseIterable, Sendable {
    case off, shown, now

    var name: String {
        switch self {
        case .off: "Off"
        case .shown: "At the Time Shown"
        case .now: "Now"
        }
    }

    /// The time the sun is drawn for, if it is drawn. At the Fast speed the day sweeps round too quickly to follow, and Reduce Motion asks for less.
    func time(shown: Date?, now: Date, secondsPerDay: Double, reducesMotion: Bool) -> Date? {
        switch self {
        case .off: nil
        case .shown: reducesMotion || secondsPerDay < 5 ? nil : shown
        case .now: now
        }
    }
}

/// The sun from frame to frame. Where the time jumps, as when the loop starts again, it glides to its new place in about a second.
struct SunPath {
    private var last: Sun?
    private var lag = Sun(latitude: 0, longitude: 0)

    /// Without an elapsed time there is no later frame to glide in.
    mutating func follow(_ sun: Sun?, elapsed: Double?) -> Sun? {
        defer { last = sun }
        guard let sun, let last, let elapsed else {
            lag = Sun(latitude: 0, longitude: 0)
            return sun
        }
        // At the Normal speed a frame that came late moves it 11 degrees at most.
        let jump = (last.longitude - sun.longitude).remainder(dividingBy: 360)
        if abs(jump) > 15 { lag = Sun(latitude: lag.latitude + last.latitude - sun.latitude, longitude: (lag.longitude + jump).remainder(dividingBy: 360)) }
        let left = exp(-max(elapsed, 0) * 4)
        lag = Sun(latitude: lag.latitude * left, longitude: lag.longitude * left)
        return Sun(latitude: sun.latitude + lag.latitude, longitude: (sun.longitude + lag.longitude).remainder(dividingBy: 360))
    }
}
