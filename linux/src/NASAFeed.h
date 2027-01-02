#pragma once
// Port of NASAFeed.swift: what NASA's subset server holds, and its fields, checked.
#include "ModelStep.h"
#include "Species.h"
#include "Task.h"
#include <QByteArray>
#include <functional>
#include <memory>
#include <stdexcept>
#include <vector>

struct FeedError : std::runtime_error {
    /// BadReply: the server did not send a field: a page, an error, or a reply cut short.
    /// BadField: the server sent this field, and it is no good.
    /// Missing: the server has no such page.
    enum Kind { BadReply, BadField, Missing } kind;
    FeedError(Kind kind, const QString &what) : std::runtime_error(what.toStdString()), kind(kind) {}
};
/// The server asked for fewer requests. Seconds to wait, or 0 if it did not say.
struct BusyError : FeedError {
    double wait;
    explicit BusyError(double wait) : FeedError(BadReply, QStringLiteral("The server is busy")), wait(wait) {}
};
struct NetworkError : std::runtime_error {
    enum Kind { Offline, Metered, Insecure, NoAnswer } kind;
    NetworkError(Kind kind, const QString &what) : std::runtime_error(what.toStdString()), kind(kind) {}
};

/// What the server holds right now, from its attribute page.
struct Catalog {
    ModelStep first;
    int count = 0;
    /// Where NASA's combined series starts, when only that one has every part of the layer. It goes on into a forecast, so each field is checked.
    std::optional<ModelStep> combined;

    /// Throws FeedError.
    static Catalog read(const QString &das, int offset = ModelStep::seconds / 2);
    ModelStep newest() const { return first.advanced(count - 1); }
    bool contains(const ModelStep &s) const { return s >= first && s <= newest(); }
    /// The run starts when its name says, and has every field from the next one on.
    bool covers(const ForecastRun &, const ModelStep &analysis) const;
};

/// What every layer's requests to NASA's server have in common: how many are under way, and a wait after the server fails.
struct Pace {
    /// Failures with no field arriving between them, before all requests wait.
    static constexpr int patience = 3;
    /// Seconds. The wait doubles each time, and a longer one that the server asks for is not believed.
    static constexpr double shortest = 60, longest = 900, longestAsked = 3600;

    int running = 0;
    std::vector<Gate> waiting;
    std::function<double()> now = secondsSinceStart;

    bool isResting() const { return now() < until; }
    void failed(double asked = 0);
    /// A field arrived. A wait that has begun goes on.
    void arrived() { failures = rests = 0; }

private:
    int failures = 0, rests = 0;
    double until = 0;
};

struct NASAFeed {
    /// Requests under way at one time, whatever they are for. On December 31, 2026 NASA's server gave fields faster the more
    /// were asked for, up to ten at once. The next day it refused a computer after a burst.
    static constexpr int atOnce = 4;
    /// Seconds for one whole reply. Carbon fields side by side on a slow line.
    static constexpr int longestReply = 900;
    /// Bytes. NASA's catalog pages are far smaller.
    static constexpr qint64 longestPage = 2'000'000;

    /// An address, the seconds to wait for a server that sends nothing, and the most bytes to take. Tests put a server of their own here.
    std::function<Task<QByteArray>(QString, int, qint64)> get = fetch;
    std::shared_ptr<Pace> pace = std::make_shared<Pace>();

    /// The feed must outlive these.
    Task<Catalog> catalog(Species) const;
    /// The newest run that covers the 5 days after an analysis field. Nothing if NASA has none yet.
    Task<std::optional<std::pair<ForecastRun, Catalog>>> run(Species, ModelStep newest) const;
    /// address is a forecast run's. Without one, the analysis.
    Task<QByteArray> field(ModelStep, Species, Catalog, std::optional<QString> address = {}) const;

    static QString base(Species);
    static QString combined(Species);
    static QString address(const ForecastRun &, Species);
    static QString query(const ModelStep &, Species, const Catalog &, const std::optional<QString> &address = {});
    /// Rejects a field unless its grid, values and own timestamp are all as expected.
    static QByteArray decode(const QByteArray &reply, Species, const ModelStep &expecting);
    /// Never on a metered network. Throws NetworkError or FeedError. Stops a reply longer than `largest` as it arrives.
    static Task<QByteArray> fetch(QString address, int timeout, qint64 largest);
    /// Seconds from a Retry-After header, as a number or a date.
    static double retryAfter(const QByteArray &header, const QDateTime &now);

private:
    /// Waits for its turn. While the server is left alone it throws at once, and nothing is asked.
    Task<QByteArray> ask(QString address, int timeout, qint64 largest) const;
};
