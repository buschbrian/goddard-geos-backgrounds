#pragma once
// Port of Engine.swift, and the only door to the data for everything that draws.
// Everything here runs on the main thread. Field and motion bytes are shared, so a renderer may keep them while it draws.
#include "Daylight.h"
#include "Flight.h"
#include "ModelStep.h"
#include "Species.h"
#include <QObject>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <utility>
#include <vector>

class FieldStore;
class StatsCache;
class Track;

/// Half floats, kept alive while anyone holds them.
using Halves = std::shared_ptr<const uint16_t>;

/// Movement across the pair, and across the intervals on both sides, which only bend the path.
struct Path { Halves before, across, after; };

/// What every screen shows at one time. Same meaning as Engine.Moment in Swift.
struct Moment {
    Species species = Species::Salt;
    double phase = 0;
    std::optional<FieldWindow> window;
    std::optional<QString> label;
    double longitude = 0;
    /// During a visit to a city. The longitude is then that of the visit.
    std::optional<Flight::View> view;
    double saltOpacity = 0;
    /// Where the sun is drawn overhead. Empty shows every place at night.
    std::optional<Sun> sun;
    std::optional<FieldWindow::Bracket> pair;
    std::optional<Path> path;
    std::optional<Species> second;
    std::optional<Path> secondPath;
    std::optional<float> top;
    std::optional<ForecastRun> run;
    double captions = 1;
    bool isWaiting = false;
    std::optional<std::vector<std::pair<int, int>>> loaded;   // closed ranges of places in the loop
    std::vector<Species> layers() const { return second ? std::vector{species, *second} : std::vector{species}; }
};

class Engine : public QObject {
    Q_OBJECT
public:
    Engine(std::vector<std::shared_ptr<FieldStore>> stores, Show show = Show::Salt, bool includesForecast = false, QObject *parent = nullptr);
    ~Engine() override;

    double secondsPerDay = 8;
    bool paused = false;
    bool turnsGlobe = true;             // off keeps the globe still while the data goes on
    Daylight daylight = Daylight::Off;
    /// The present, for Daylight::Now.
    std::function<QDateTime()> clock = [] { return QDateTime::currentDateTimeUtc(); };
    /// Nothing changes until something is chosen.
    bool isStill() const;
    /// Read for the next layer before it shows, as its numbers are.
    std::optional<GridCell> homeCell;

    const std::optional<Flight> &flight() const;
    /// Where the globe is going or staying, or will go next.
    std::optional<Place> destination() const;
    /// Chosen again, it goes back early. From one city to another it goes by way of the whole globe.
    void fly(const Place &);
    void flyBack();
    /// For a still: this much of the way there, and no further.
    void flyTo(const Place &, double along);
    /// For reduced motion: a fade in place of a flight.
    void setCutsFlights(bool);
    bool cutsFlights() const;
    double secondsPerTurn() const;      // the analysis from its first field to its last, and one turn of the globe

    Show show() const;
    void setShow(Show);
    bool includesForecast() const;
    void setIncludesForecast(bool);
    std::optional<FieldWindow> window() const;
    std::vector<Species> layers() const;
    std::optional<QString> status() const;
    std::vector<QString> statuses() const;
    std::optional<QString> forecastStatus;
    double phase() const;

    /// now is in seconds on a steady clock. Call once per frame for each screen.
    Moment advance(double now);
    void seek(double phase);
    void jump(double place);
    void jumpToStart();
    void jumpToNewestDay();
    void offer(const FieldWindow &, Species);
    void remove(Species);                       // throws std::runtime_error
    std::vector<Species> others() const;
    std::optional<ForecastRun> nextRun() const;
    Track &operator[](Species);
    /// Keeps a layer's data alive across a wait, even if the layer is removed meanwhile.
    std::shared_ptr<Track> track(Species);

    FieldStore &store(Species);
    StatsCache &statistics(Species);

signals:
    /// A layer's numbers are worked out, or the values at home are here. A paused picture draws no more frames of its own.
    void arrived();

private:
    struct Private;
    std::unique_ptr<Private> d;
};
