#pragma once
// Port of StatsCache.swift: statistics for each stored field, computed once in the background.
#include "FieldStore.h"
#include <QHash>

class StatsCache : public QObject {
    Q_OBJECT
public:
    explicit StatsCache(FieldStore &, QObject *parent = nullptr);
    ~StatsCache() override;
    std::optional<SaltStats> value(const FieldID &) const;
    const QHash<ModelStep, SaltStats> &values() const;      // analysis only
    int revision() const;
    /// The field is no longer here. What comes in its place is read again.
    void forget(const FieldID &);
    void prepare(const FieldWindow &);
    void computeNow(const FieldWindow &);                   // for stills
    /// Nothing for a field that is gone or damaged. Any thread may call it.
    static std::optional<SaltStats> compute(const QString &file, Species);

signals:
    /// Everything asked for is worked out, as a paused picture draws no more frames of its own.
    void finished();

private:
    struct Private;
    std::unique_ptr<Private> d;
};
