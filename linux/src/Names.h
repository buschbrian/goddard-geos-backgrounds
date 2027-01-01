#pragma once
// Port of PlacesLayer.swift and the rules of EventsLayer.swift, without any drawing.
// Everything is in text points from the top left, so y goes down here and up in the Swift.
#include "Engine.h"
#include "Events.h"
#include "Place.h"
#include <QPointF>
#include <QRectF>
#include <QString>
#include <functional>
#include <optional>
#include <vector>

/// How the shader sees the globe, the other way around: from a place to a point on the screen.
class Sight {
public:
    /// The camera's distance in Earth radii, kDistance in Shaders.hpp.
    static constexpr double distance = 6;
    struct Seen { QPointF point; double facing; };

    Sight(QPointF center, double radius, double longitude, double latitude);
    /// Facing is 1 at the middle of the globe and 0 at its edge. Nothing on the far side.
    std::optional<Seen> see(const NaturalEvent::Point &) const;

private:
    QPointF center;
    double radius, lonCos, lonSin, latCos, latSin;
};

/// A city on the globe, to find your way by.
struct City {
    QString name;
    NaturalEvent::Point point;
    bool isSouth;
    bool isHome = false;
};
constexpr double cityDot = 2.5, homeDot = 4;
/// A person's own cities come first, so a name too close to one gives way, and one of the same name replaces the built-in one.
std::vector<City> citiesWith(const std::vector<Place> &own = {}, CityDensity = CityDensity::Standard);

struct Shown {
    QString name;
    QPointF anchor;
    QRectF box;
    double opacity;
    int city = 0;       // place in the list of cities
    bool operator==(const Shown &) const = default;
};

/// The size of a name as it is drawn.
struct NameSize {
    std::function<double(const QString &)> width;
    double height = 0;
};

/// For a crowded list: how far each name has faded in, and whether it has its place.
struct CityFades {
    struct Fade {
        double value = 0;
        bool isOn = false;
        QRectF box;
    };
    std::vector<Fade> marks;
    std::optional<double> last;     // the time of the frame before
    bool isSettled() const;
};

/// Every strength follows from where the globe is, so names fade as they meet and never blink. Events come first.
/// With fades, for a crowded list, each name is shown or not. Only those need the time: without one, as in a still, names are there at once.
std::vector<Shown> placeCities(const std::vector<City> &, const Sight &, QPointF center, double radius, const std::vector<double> &widths, double height,
                               const std::vector<Shown> &events = {}, CityFades *fades = nullptr, std::optional<double> time = {}, double homeHeight = 0);

/// Which reported events are named, and how strongly. Times of the screen are in seconds on a steady clock.
class EventNames {
public:
    static constexpr int most = 6;

    EventNames(NameSize size) : size(std::move(size)) {}

    /// Every event, those to choose first at the front.
    void setEvents(std::vector<NaturalEvent>);
    /// Call with the moment the globe is drawn for. Without a time there is no later frame, so labels do not fade in.
    void update(const Moment &, double latitude, QPointF center, double radius, std::optional<double> time, double secondsPerDay = 8);
    /// The longest shown first.
    std::vector<Shown> shown() const;
    /// No name is part way through fading in or out.
    bool isSettled() const;

private:
    struct Label {
        NaturalEvent event;
        double alpha = 0, opacity = 0;
        bool leaving = false;
        QPointF anchor;
        QRectF box;
    };
    struct Spot { QPointF anchor; QRectF box; double strength; };

    NameSize size;
    std::vector<NaturalEvent> events;
    std::vector<const NaturalEvent *> wanted;
    std::vector<Species> layers;
    std::vector<Label> held;        // the longest shown first
    /// Left because another came too close. They stay away until their time or place is over.
    std::vector<QString> gone;
    std::optional<double> last;
    double opacity = 0;
    bool isStale = false;

    std::optional<Spot> spot(const NaturalEvent &, double now, const Sight &, QPointF center, double radius, double latitude) const;
};
