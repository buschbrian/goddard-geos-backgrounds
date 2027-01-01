#pragma once
// Port of NASAFeed.swift: what NASA's subset server holds, and its fields, checked.
#include "ModelStep.h"
#include "Species.h"
#include "Task.h"
#include <QByteArray>
#include <functional>
#include <stdexcept>

struct FeedError : std::runtime_error {
    /// BadReply: the server did not send a field: a page, an error, or a reply cut short.
    /// BadField: the server sent this field, and it is no good.
    enum Kind { BadReply, BadField } kind;
    FeedError(Kind kind, const QString &what) : std::runtime_error(what.toStdString()), kind(kind) {}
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

struct NASAFeed {
    /// NASA paces each connection. On December 31, 2026 six took twice as many fields a second as three,
    /// and ten took about half as many again as six, with none refused.
    static constexpr int atOnce = 10;
    /// Seconds for one whole reply. Ten carbon fields at once on a slow line.
    static constexpr int longestReply = 900;

    /// An address and the seconds to wait for a server that sends nothing. Tests put a server of their own here.
    std::function<Task<QByteArray>(QString, int)> get = [](QString address, int timeout) { return fetch(address, timeout); };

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
    static Task<QByteArray> fetch(QString address, int timeout, qint64 largest = 0);
};
