#pragma once
// Port of Flight.swift.
#include "Place.h"

/// A visit to one city: the view glides there, stays, and eases back to wherever the turning globe is by then.
class Flight {
public:
    /// Seconds each way, and there. With reduced motion the globe fades out and in again at the other place instead.
    static constexpr double way = 4, stay = 20, cut = 1;
    /// A texel of Black Marble then covers about four pixels, on any screen up to 2600 pixels high. Closer, the lights turn to blots.
    static constexpr double closest = 3.5;

    /// What the globe, the borders and the names are drawn with, beside the longitude.
    struct View {
        Place place;
        /// How much of the way from the usual latitude to the city's.
        double share = 1, zoom = closest;
        /// Of the whole globe with its names.
        double opacity = 1;
        bool isLeaving = false;
        /// Too fast to read names. All are hidden but the city's own, which shows once it is near the middle.
        bool isMoving = false;
        bool showsPlace() const { return !isLeaving && share > 0.9; }
        double latitude(double tilt) const { return tilt * (1 - share) + place.latitude * share; }
        bool operator==(const View &) const = default;
    };

    explicit Flight(const Place &place, bool isCut = false) : place(place), isCut(isCut), rate(1 / (isCut ? cut : way)) {}

    Place place;
    bool isCut;
    /// Chosen on the way, for when the globe is whole again.
    std::optional<Place> next;

    bool isReturning() const { return returns; }
    /// How much of the way there, in time.
    double along() const;
    bool isOver() const { return returns && along() == 0; }
    void turnAround();
    /// The longitude is that of the turning globe. Returns the longitude to draw.
    double advance(double elapsed, double longitude);
    /// For a still.
    void seek(double along) { start = along; time = 0; }
    View view() const;

private:
    double goal() const { return (returns ? -1 : 1) / (isCut ? cut : way); }
    double bend() const;
    double share() const;

    bool returns = false;
    /// Since this way began, where it began from 0 to 1, and the rate there. A flight turned around slows down first.
    double time = 0, start = 0, rate;
    /// Degrees from the turning globe to the city, the short way when it sets out.
    std::optional<double> turn;
};
