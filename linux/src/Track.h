#pragma once
// Port of Track.swift: one layer's fields, statistics and motion, and the 30 days it shows.
#include "HomeValues.h"
#include "MotionCache.h"
#include "StatsCache.h"
#include <QHash>

struct Catalog;

class Track {
public:
    Track(std::shared_ptr<FieldStore>, bool includesForecast);

    const std::shared_ptr<FieldStore> store;
    StatsCache statistics;
    /// The home city's own values.
    HomeCache home;
    MotionCache motions;

    Species species() const { return store->species; }
    const std::optional<FieldWindow> &window() const { return shown; }
    const std::optional<FieldWindow> &pending() const { return waiting; }

    /// Fields NASA would not give on the last try. The loop passes them instead of waiting.
    QSet<ModelStep> failed;
    /// Why the last download stopped, in words for the desktop.
    std::optional<QString> problem;
    /// When NASA's catalog last answered.
    std::optional<QDateTime> checked;
    /// Attached only here, and only to a window that is not on screen yet.
    bool includesForecast;

    /// A few fields that keep failing may fade out. They must not hold back everything newer.
    static constexpr int holesAllowed = 4;
    /// Fields that are not here and may still come.
    int holes(const FieldWindow &) const;
    /// Days that NASA does not have are no holes, so a new series can have none and still be almost empty. It must not take the place of days that play.
    bool isNearlyWhole(const FieldWindow &w) const { return holes(w) <= holesAllowed && hasEnough(w); }
    /// Nobody is waiting for this field.
    bool willNotCome(const ModelStep &s) const { return failed.contains(s) || isGone({s, {}}); }

    /// A new check found these days. What was refused before is asked for last, so the loop does not wait for it.
    void load(const FieldWindow &, const Catalog &, const QDateTime &now);
    void refuse(const FieldID &, const QDateTime &now);
    void arrived(const FieldID &);
    bool mayAsk(const FieldID &, const QDateTime &now) const;
    /// What to ask for now, with what was refused before at the end.
    std::vector<FieldID> queue(const std::vector<FieldID> &, const QDateTime &now) const;

    /// Too few fields yet for the whole loop. A few new ones a day are routine and do not count.
    bool isFilling() const { return missing() > holesAllowed; }
    /// Shown on the desktop only while there is something to say.
    std::optional<QString> status() const;
    /// Fields on disk, of the days being loaded.
    int here() const;
    /// Enough fields on disk to take a turn.
    bool isReady() const;

    /// A newer window waits for the end of the loop, so the date never jumps mid-turn. True if it is shown at once.
    bool offer(const FieldWindow &);
    void dropForecast();
    /// Only while nothing of this layer is on screen.
    void takePending();
    /// The analysis days this layer can show now. Two layers settle on a forecast between them.
    std::vector<FieldWindow> offered() const;
    /// Older days stay until half of the new ones are here.
    bool mayPrune() const { return (!isBeside || isReady()) && here() >= FieldWindow::count / 2; }
    /// Only while nothing of this layer is on screen. Used to keep two layers on the same days.
    void show(const FieldWindow &);
    /// Beside another layer it may have moved to days it has not loaded, or left out its own forecast.
    void leaveOther();
    /// The numbers too, so that both are here when the layer is.
    void prepareMotion(double phase, const std::optional<FieldWindow> &shared = {}, const std::optional<GridCell> &cell = {});

private:
    struct Refusal { int count; QDateTime again; };
    struct Count { FieldWindow window; qsizetype stored; int missing; };

    int missing() const;
    /// Half of the days on disk, or no fewer than there are of other days.
    bool hasEnough(const FieldWindow &) const;
    bool isGone(const FieldID &) const;
    FieldWindow complete(const FieldWindow &) const;

    std::optional<FieldWindow> shown, waiting;
    /// The days being loaded. The window on screen may still be older.
    std::optional<FieldWindow> target;
    std::optional<ModelStep> seriesStart;
    /// How often NASA refused a field, and when to ask again.
    QHash<FieldID, Refusal> refusals;
    mutable std::optional<Count> counted;
    /// Set while the window was chosen to suit another layer too.
    bool isBeside = false;
};
