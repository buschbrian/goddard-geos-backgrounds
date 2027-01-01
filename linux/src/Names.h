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

    /// The radius is that of the whole globe. Zoomed, the globe reaches past the disc that shows it.
    Sight(QPointF center, double radius, double longitude, double latitude, double zoom = 1);
    /// Facing is 1 at the middle of the globe and 0 at its edge. Nothing on the far side.
    std::optional<Seen> see(const NaturalEvent::Point &) const;

private:
    QPointF center;
    double radius, lonCos, lonSin, latCos, latSin;
};

/// A city on the globe, to find your way by.
struct City {
    Place place;
    NaturalEvent::Point point;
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
    bool hasNote = false;
    bool operator==(const Shown &) const = default;
};

/// What stands under the home's name, and how large it is. The longest it gets for these layers keeps its room, so that this does not change with every field.
struct NoteSize {
    double width = 0, widest = 0, height = 0;
};

/// The size of a name as it is drawn.
struct NameSize {
    std::function<double(const QString &)> width;
    double height = 0;
};


/// The names of the cities on one globe. The sizes are in text points.
class CityNames {
public:
    std::vector<City> cities;
    std::vector<double> widths;
    double height = 0, homeHeight = 0;
    /// So many names that one is always near another. Each is then shown or not, with a short fade between, and none stays half faded.
    bool isCrowded = false;
    std::optional<NoteSize> note;
    QPointF center;
    double radius = 0;
    double tilt = 0;    // the usual latitude of the view

    /// Every strength follows from where the globe is, so names fade as they meet and never blink. Events come first.
    /// Without a time, as in a still, names are there at once. During a visit names take turns as in a crowded list, and the city visited comes first.
    std::vector<Shown> place(double longitude, const std::optional<Flight::View> & = {}, const std::vector<Shown> &events = {}, std::optional<double> time = {});
    /// Where the city visited has its name, in the middle of the globe, from shortly before it gets there.
    std::optional<QRectF> kept(const std::optional<Flight::View> &) const;
    /// No name is part way through fading in or out.
    bool isSettled() const;
    double dot(const City &city) const { return city.place.isHome ? homeDot : cityDot; }

private:
    /// How far each name has faded in, and whether it has its place.
    struct Fade {
        double value = 0;
        bool isOn = false;
        QRectF box;
    };
    std::vector<Fade> fades;
    std::optional<double> last;     // the time of the frame before
    double settling = 0;            // seconds after a visit in which names still take their time
    bool takesTurns = false;
    struct Size { double width, height; bool hasNote; };
    Size size(size_t, const std::optional<Flight::View> &) const;
    std::optional<size_t> visited(const std::optional<Flight::View> &) const;
};

/// Which reported events are named, and how strongly. Times of the screen are in seconds on a steady clock.
class EventNames {
public:
    static constexpr int most = 6;

    EventNames(NameSize size) : size(std::move(size)) {}

    /// Every event, those to choose first at the front.
    void setEvents(std::vector<NaturalEvent>);
    /// Call with the moment the globe is drawn for. Without a time there is no later frame, so labels do not fade in.
    /// What is kept is for the name of a city visited, which labels make room for.
    void update(const Moment &, double latitude, QPointF center, double radius, std::optional<double> time, double secondsPerDay = 8,
                const std::optional<QRectF> &kept = {});
    /// The longest shown first.
    std::vector<Shown> shown() const;
    /// The events of the kinds the layers show, as of the last update.
    const std::vector<const NaturalEvent *> &ofTheLayers() const { return wanted; }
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
    int stage = 0;

    std::optional<Spot> spot(const NaturalEvent &, double now, const Sight &, QPointF center, double radius, double latitude) const;
};
