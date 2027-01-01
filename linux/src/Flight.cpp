#include "Flight.h"
#include <algorithm>

/// Seconds to change from one rate to the other.
double Flight::bend() const { return std::abs(goal() - rate) * (isCut ? cut * cut : way * way) * 0.075; }

double Flight::along() const {
    const double t = std::max(time, 0.0), eased = t < bend() ? t - t * t / (2 * bend()) : bend() / 2;
    return std::clamp(start + goal() * t + (rate - goal()) * eased, 0.0, 1.0);
}

void Flight::turnAround() {
    const double now = along(), pace = time < bend() ? rate + (goal() - rate) * std::max(time, 0.0) / bend() : goal();
    returns = !returns;
    // At either end the view stands still whatever the rate. From there it takes the short way anew.
    const bool stands = now == 0 || now == 1;
    start = now;
    rate = stands ? goal() : pace;
    time = 0;
    if (stands) turn.reset();
}

double Flight::advance(double elapsed, double longitude) {
    time += elapsed;
    const double late = time - (1 - start - (rate - goal()) * bend() / 2) / goal() - stay;
    if (!returns && late > 0) {
        turnAround();
        time = late;
    }
    // Followed from frame to frame, because the globe may turn past the far side of the city on the way.
    const double before = turn.value_or(0);
    turn = before + std::remainder(place.longitude - longitude - before, 360.0);
    return longitude + share() * *turn;
}

/// Level at both ends, in speed and in its change.
static double ease(double x) {
    const double t = std::clamp(x, 0.0, 1.0);
    return t * t * t * (t * (t * 6 - 15) + 10);
}
/// Most of the turn is done before the globe is close, so that little rushes by.
double Flight::share() const { return isCut ? (along() < 0.5 ? 0 : 1) : ease(along() / 0.8); }

Flight::View Flight::view() const {
    const double part = share(), at = along();
    return {place, part, isCut ? (part == 0 ? 1 : closest) : std::pow(closest, ease((at - 0.25) / 0.75)),
            isCut ? ease(std::abs(2 * at - 1)) : 1, returns, at > 0.05 && at < 0.95};
}
