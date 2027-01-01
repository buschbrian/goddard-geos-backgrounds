#pragma once
// Port of MotionCache.swift: movement between neighboring fields, worked out off the main thread before it is needed.
#include "FieldStore.h"
#include <QObject>
#include <deque>

class MotionCache : public QObject {
public:
    explicit MotionCache(FieldStore &store) : store(store) {}

    /// Movement across this pair, if it is ready.
    Halves operator[](const FieldPair &) const;
    void prepare(const std::vector<FieldPair> &);
    bool isPreparing() const { return !working.isEmpty(); }
    bool isPreparing(const std::vector<FieldPair> &) const;
    /// Works it out on the spot if it is not ready. Null only where a field is missing.
    Halves now(const FieldPair &);
    /// A layer that is not on screen needs none.
    void clear();

    /// Works out whatever is not ready, all at once, so that two layers do not wait twice as long as one.
    static void fill(const std::vector<std::pair<MotionCache *, FieldPair>> &);
    static Halves compute(SaltLayer, const Halves &a, const Halves &b);

private:
    void keep(const FieldPair &, const Halves &motion);

    FieldStore &store;
    std::deque<std::pair<FieldPair, Halves>> ready;
    QSet<FieldPair> working;
};
