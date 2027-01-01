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
    void prepare(const FieldWindow &);
    void computeNow(const FieldWindow &);                   // for stills

private:
    struct Private;
    std::unique_ptr<Private> d;
};
