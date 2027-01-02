#pragma once
// Port of Updater.swift: keeps every layer in use current. Downloads a few fields at a time, in the order they will play.
#include "Engine.h"
#include "NASAFeed.h"
#include <QTimeZone>

/// How current one layer is, for the menu.
struct Freshness {
    /// The newest analysis field on this computer.
    std::optional<ModelStep> newest;
    /// Fields on this computer, of the newest 30 days.
    int here = 0;
    /// When NASA last answered about this layer, since the program started.
    std::optional<QDateTime> checked;
    /// Nothing for a layer that is not kept current, and while a check is under way.
    std::optional<QDateTime> next;
    /// One plain sentence without a period.
    QString state;
    /// The days on screen are whole, and newer ones could not be loaded. Nothing else says so.
    bool isStopped = false;
    bool operator==(const Freshness &) const = default;

    struct Words { QString title, times; };
    /// The least current of the layers shown, in words. Nothing while one is being loaded, because the download then says more.
    static std::optional<Words> summary(const std::vector<Freshness> &, const QTimeZone & = QTimeZone::systemTimeZone());
};

class Updater : public QObject {
    Q_OBJECT
public:
    /// The engine must outlive it.
    explicit Updater(Engine &, NASAFeed = {}, QObject *parent = nullptr);
    ~Updater() override;

    /// Checks for new data from now on.
    void start();
    /// Calls checkSoon when the computer wakes or the network returns.
    void followSystem();
    /// Does nothing if data was checked in the last 10 minutes.
    void checkSoon();
    /// Call when a layer is chosen. A pass under way goes on if the same has to be loaded.
    void choiceChanged();
    /// Call when what has to be loaded changes, the forecast is turned on or off, or someone asks.
    void checkNow();
    /// Stops loading a layer that is not on screen, so that it can be removed. Wait for it before Engine::remove.
    Task<void> stop(Species);
    /// One check of everything in use. True if nothing is left to ask for now.
    Task<bool> update();

    Freshness freshness(Species) const;
    /// The layer a check or download is about now.
    std::optional<Species> loading() const;
    /// Layers already here stay current while another is on screen, until nobody has looked at them for 30 days.
    bool keepsOtherLayers = true;

    // Tests replace these three.
    std::function<Task<void>(double)> rest = sleepFor;
    std::function<QDateTime()> now = [] { return QDateTime::currentDateTimeUtc(); };
    /// Bytes free for a folder.
    std::function<qint64(const QString &)> room;

    static int minutesAfter(int failures);
    static QDateTime dueAfter(const ModelStep &newest);
    /// Seconds.
    static double waitAfter(const ModelStep &newest, const QDateTime &now);
    static QString reason(const std::exception_ptr &);

signals:
    void changed();

private:
    struct Private;
    std::unique_ptr<Private> d;
};
