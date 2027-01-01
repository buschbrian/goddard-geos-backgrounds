#pragma once
// The names on the globe: cities, and storms and wildfires reported by NASA EONET, with the credit for those.
#include "Layout.h"
#include "NameArt.h"
#include "Names.h"
#include "ScreenState.h"
#include <QElapsedTimer>
#include <QQuickItem>

class PlacesItem : public QQuickItem {
    Q_OBJECT
public:
    explicit PlacesItem(QQuickItem *parent = nullptr);

    /// Once a frame.
    void setState(const ScreenState &);
    /// The list to name, or nothing while events are off. Takes effect at the next setState.
    void setEvents(std::optional<std::vector<NaturalEvent>>);
    /// For a picture of one frame: names do not fade in. A paused engine means the same.
    void setStill(bool on) { still = on; }

    /// What is drawn now, in text points from the top left.
    const std::vector<Shown> &cities() const { return shownCities; }
    std::vector<Shown> events() const;
    /// The events' credit: its lines, each from the end of its baseline at the edge of the screen.
    struct Line {
        QString text;
        QPointF at;
        bool isRight;
    };
    std::vector<Line> credit() const;

protected:
    QSGNode *updatePaintNode(QSGNode *, UpdatePaintNodeData *) override;

private:
    struct Root;
    enum class Kind { CityName, CityDot, EventName, Ring, Heading, Credit, HeadingRight, CreditRight };
    /// One picture and where it goes: its middle, or for the credit the end of its baseline at the edge of the screen.
    struct Sprite {
        Kind kind;
        QString text;
        QPointF at;
        double opacity;
        int city = 0;       // two of a person's own cities may share a name
        bool operator==(const Sprite &) const = default;
    };
    struct Inputs {
        double longitude, phase, opacity, radius, scale, secondsPerDay;
        bool isWaiting, showsPlaces, showsPanels, isStill;
        std::optional<FieldWindow> window;
        std::vector<Species> layers;
        Look look;
        QPointF center;
        QSizeF size;
        QRectF free;
        int list, cities;
        Arrangement arrangement;
        bool operator==(const Inputs &) const = default;
    };

    NameArt cityArt, homeArt, eventArt, headingArt, creditArt;
    std::vector<Place> own;
    std::vector<City> cityList;
    std::vector<double> cityWidths;
    CityDensity density = CityDensity::Standard;
    CityFades fades;
    int cityVersion = 0;
    EventNames eventNames;
    bool showsEvents = false, still = false;
    int list = 0;
    QElapsedTimer clock;
    std::optional<Inputs> last;
    Layout layout;
    std::vector<Shown> shownCities;
    std::vector<Sprite> sprites;
    Look look;
    double scale = 1;

    void listCities(std::vector<Place>, CityDensity);
    QImage picture(const Sprite &, double pixelsPerPoint) const;
};
