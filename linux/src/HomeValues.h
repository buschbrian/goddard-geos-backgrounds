#pragma once
// Port of HomeValues.swift.
#include "FieldStore.h"
#include "Place.h"
#include <QHash>
#include <QThreadPool>

/// The value of one cell in each stored field of a layer, read once in the background.
class HomeCache : public QObject {
    Q_OBJECT
public:
    explicit HomeCache(FieldStore &store) : store(store) { pool.setMaxThreadCount(1); }
    ~HomeCache() override { pool.clear(); }

    static std::optional<float> read(const QString &file, Species, GridCell);
    std::optional<float> value(const FieldID &) const;
    /// Analysis only. Forecast fields are kept apart, so they cannot reach the 30-day line.
    const QHash<ModelStep, float> &values() const { return analysis; }
    int revision() const { return changes; }
    /// The field is no longer here. What comes in its place is read again.
    void forget(const FieldID &);
    void prepare(const FieldWindow &, GridCell);
    /// For stills, which cannot wait.
    void computeNow(const FieldWindow &, GridCell);

signals:
    /// For a picture that nothing else would draw again.
    void arrived();

private:
    using Read = std::vector<std::pair<FieldID, std::optional<float>>>;
    void turnTo(GridCell);
    void keep(const Read &, GridCell);

    FieldStore &store;
    std::optional<GridCell> cell;
    QSet<FieldID> asked;
    std::optional<std::pair<FieldWindow, qsizetype>> last;
    QHash<ModelStep, float> analysis;
    QHash<FieldID, float> forecasts;
    int changes = 0;
    QThreadPool pool;
};

/// What stands under the home's name.
struct HomeNote {
    QString text;
    /// The widest it usually is, so that its box keeps its size.
    QString widest;
    double strength = 1;
    bool operator==(const HomeNote &) const = default;
};
/// The model's value in the home's cell for the field the date is about. Nothing while a first load waits.
std::optional<HomeNote> homeNote(Engine &, const Moment &, const Place &home);
