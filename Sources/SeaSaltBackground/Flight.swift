import Foundation

/// A visit to one city: the view glides there, stays, and eases back to wherever the turning globe is by then.
struct Flight {
    /// Seconds each way, and there. With Reduce Motion the globe fades out and in again at the other place instead.
    static let way = 4.0, stay = 20.0, cut = 1.0
    /// A texel of Black Marble then covers about four pixels, on any screen up to 2600 pixels high. Closer, the lights turn to blots.
    static let closest = 3.5

    /// What the globe, the borders and the names are drawn with, beside the longitude.
    struct View {
        let place: Place
        /// How much of the way from the usual latitude to the city's.
        var share = 1.0, zoom = Flight.closest
        /// Of the whole globe with its names.
        var opacity = 1.0
        var isLeaving = false
        /// Too fast to read names. All are hidden but the city's own, which shows once it is near the middle.
        var isMoving = false
        var showsPlace: Bool { !isLeaving && share > 0.9 }
        func latitude(from tilt: Tilt) -> Double { Double(tilt.latitude) * (1 - share) + place.latitude * share }
    }

    let place: Place, isCut: Bool
    /// Chosen on the way, for when the globe is whole again.
    var next: Place?
    private(set) var isReturning = false
    /// Since this way began, where it began from 0 to 1, and the rate there. A flight turned around slows down first.
    private var time = 0.0, start = 0.0, rate: Double
    /// Degrees from the turning globe to the city, the short way when it sets out.
    private var turn: Double?

    init(to place: Place, isCut: Bool = false) {
        (self.place, self.isCut) = (place, isCut)
        rate = 1 / (isCut ? Self.cut : Self.way)
    }

    private var goal: Double { (isReturning ? -1 : 1) / (isCut ? Self.cut : Self.way) }
    /// Seconds to change from one rate to the other.
    private var bend: Double { abs(goal - rate) * (isCut ? Self.cut * Self.cut : Self.way * Self.way) * 0.075 }

    /// How much of the way there, in time.
    var along: Double {
        let t = max(time, 0), eased = t < bend ? t - t * t / (2 * bend) : bend / 2
        return min(max(start + goal * t + (rate - goal) * eased, 0), 1)
    }
    var isOver: Bool { isReturning && along == 0 }

    mutating func turnAround() {
        let now = along, pace = time < bend ? rate + (goal - rate) * max(time, 0) / bend : goal
        isReturning.toggle()
        // At either end the view stands still whatever the rate. From there it takes the short way anew.
        let stands = now == 0 || now == 1
        (start, rate, time) = (now, stands ? goal : pace, 0)
        if stands { turn = nil }
    }

    /// The longitude is that of the turning globe. Returns the longitude to draw.
    mutating func advance(by elapsed: Double, longitude: Double) -> Double {
        time += elapsed
        let late = time - (1 - start - (rate - goal) * bend / 2) / goal - Self.stay
        if !isReturning, late > 0 {
            turnAround()
            time = late
        }
        // Followed from frame to frame, because the globe may turn past the far side of the city on the way.
        let before = turn ?? 0
        turn = before + (place.longitude - longitude - before).remainder(dividingBy: 360)
        return longitude + share * turn!
    }

    /// For a still.
    mutating func seek(_ along: Double) { (start, time) = (along, 0) }

    /// Level at both ends, in speed and in its change.
    private static func ease(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }
    /// Most of the turn is done before the globe is close, so that little rushes by.
    private var share: Double { isCut ? along < 0.5 ? 0 : 1 : Self.ease(along / 0.8) }
    var view: View {
        View(place: place, share: share, zoom: isCut ? share == 0 ? 1 : Self.closest : pow(Self.closest, Self.ease((along - 0.25) / 0.75)),
             opacity: isCut ? Self.ease(abs(2 * along - 1)) : 1, isLeaving: isReturning, isMoving: along > 0.05 && along < 0.95)
    }
}

extension Engine {
    /// Where the globe is going or staying, or will go next.
    var destination: Place? { flight.flatMap { $0.next ?? ($0.isReturning ? nil : $0.place) } }

    /// Chosen again, it goes back early. From one city to another it goes by way of the whole globe.
    func fly(to place: Place) {
        if place.isSame(destination) { return flyBack() }
        guard flight != nil else { return flight = Flight(to: place, isCut: cutsFlights) }
        let isSame = place.isSame(flight!.place)
        flight!.next = isSame ? nil : place
        if flight!.isReturning == isSame { flight!.turnAround() }
    }

    func flyBack() {
        flight?.next = nil
        if flight?.isReturning == false { flight!.turnAround() }
    }
}
