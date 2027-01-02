#pragma once
// Port of Events.swift: natural events as NASA's EONET lists them. Reports, not model output.
// The overlays read EventStore::events() (sorted, those to choose first at the front) and ask each event for its place at a time.
#include "ModelStep.h"
#include "Species.h"
#include "Task.h"
#include <QByteArray>
#include <QObject>
#include <functional>

struct NaturalEvent {
    /// In the order they are chosen. Dust storms are left out: EONET has listed none since 2018.
    enum class Kind { Storm, Fire };
    /// On a globe of radius 1: x at 90°E, y at the North Pole, z at 0°E.
    struct Point {
        double x, y, z;
        bool operator==(const Point &) const = default;
    };
    struct Fix {
        double time;                // seconds since 1970
        Point place;
        bool operator==(const Fix &) const = default;
    };
    /// Reports that follow each other. Nothing is known before the first or after the last.
    struct Span {
        double start, end;
        std::vector<Fix> fixes;
        bool operator==(const Span &) const = default;
    };
    struct Seen { Point point; double strength; };

    QString id, name;
    Kind kind;
    double hectares;                // burned area, only to choose between fires. It is not shown
    std::vector<Span> spans;
    QStringList sources = {};       // who reported it, as EONET abbreviates them, such as GDACS

    static constexpr double day = 86'400;
    /// A label comes and goes over this much of the data's time, always inside the time of the reports.
    static constexpr double fade = 3 * 3'600;

    /// An event with only a date is on screen for a day. At the fastest speed that is too short to read.
    bool isReadable(double secondsPerDay) const { return kind == Kind::Storm || secondsPerDay >= 5; }
    /// Where the event is reported to be, and how strongly to show it, 0 to 1. Nothing at any time without a report.
    std::optional<Seen> place(double time) const;
    static Point point(double latitude, double longitude);
    static std::vector<Span> spansOf(Kind, std::vector<Fix>);
    bool operator==(const NaturalEvent &) const = default;
};

namespace species {
/// Whether this kind of event can explain something seen in this layer.
bool showsEvents(Species, NaturalEvent::Kind);
}

/// NASA's Earth Observatory Natural Event Tracker, https://eonet.gsfc.nasa.gov/docs/v3. No key.
namespace eventfeed {
inline constexpr qsizetype largest = 4'000'000, longestName = 60;
/// Entries without a usable name, place or date are left out. Throws FeedError if there are none at all.
std::vector<NaturalEvent> decode(const QByteArray &, const QDateTime &now = QDateTime::currentDateTimeUtc());
/// Names those who reported the events, the most frequent first. The best wording that fits, where names count for more than the other words.
QString credit(const std::vector<const NaturalEvent *> &, const std::function<bool(const QString &)> &fits);
Task<QByteArray> fetch();
}

/// The last good list, kept on disk. Asks NASA only while events are on, and says nothing when that fails.
class EventStore : public QObject {
    Q_OBJECT
public:
    using Fetch = std::function<Task<QByteArray>()>;
    explicit EventStore(QString file = defaultFile(), Fetch = eventfeed::fetch, QObject *parent = nullptr);
    ~EventStore() override;
    /// $XDG_DATA_HOME/geos-visualization-background/events.json
    static QString defaultFile();

    const std::vector<NaturalEvent> &events() const;
    /// Not from a slot of changed().
    void run(bool on);
    /// Whether there is anything to show. Unknown, so true, until a first list is here.
    bool has(const std::vector<Species> &, const std::optional<FieldWindow> &, double secondsPerDay = 8) const;

    Task<void> load();
    Task<void> refresh(QDateTime now = QDateTime::currentDateTimeUtc());

signals:
    void changed();

private:
    struct Private;
    std::unique_ptr<Private> d;
};
