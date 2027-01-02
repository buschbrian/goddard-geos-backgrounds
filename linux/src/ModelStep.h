#pragma once
// Port of ModelStep.swift. Same names and rules; see the comments there.
#include <QDateTime>
#include <QString>
#include <compare>
#include <cstdint>
#include <optional>
#include <utility>
#include <vector>

/// One 3-hourly GEOS-FP field, named by its time.
struct ModelStep {
    static constexpr int seconds = 10'800;
    int64_t index = 0;
    int offset = seconds / 2;

    static std::optional<ModelStep> at(const QDateTime &date, int offset = seconds / 2);
    QDateTime date() const;             // UTC
    double serverDays() const;
    QString fileName() const;           // "20261231_0130.f16"
    QString label() const;              // "31 Dec 2026  00:00–03:00 UTC"
    std::pair<QString, QString> labelParts() const;
    QString dayLabel() const;           // "31 Dec"
    ModelStep advanced(int64_t n) const { return {index + n, offset}; }
    int64_t distance(const ModelStep &other) const { return other.index - index; }
    bool operator==(const ModelStep &) const = default;
    auto operator<=>(const ModelStep &o) const { return index <=> o.index; }
};
size_t qHash(const ModelStep &, size_t seed = 0);

/// A forecast, named by its 00 UTC start. Its first field is centered 90 minutes before that.
struct ForecastRun {
    ModelStep first;
    static ForecastRun dayOf(const ModelStep &);
    static std::optional<ForecastRun> named(const QString &);
    QDateTime start() const;
    QString name() const;               // "20261231_00"
    QString label() const;
    bool operator==(const ForecastRun &) const = default;
    auto operator<=>(const ForecastRun &o) const { return first <=> o.first; }
};
size_t qHash(const ForecastRun &, size_t seed = 0);

struct FieldID {
    ModelStep step;
    std::optional<ForecastRun> run;
    int64_t number() const { return step.index + ((run ? run->first.index + 1 : 0) << 20); }
    bool operator==(const FieldID &) const = default;
};
size_t qHash(const FieldID &, size_t seed = 0);

struct FieldPair {
    FieldID a, b;
    int64_t number() const { return b.number() * 2 + (a.run ? 1 : 0); }
    bool operator==(const FieldPair &) const = default;
};
size_t qHash(const FieldPair &, size_t seed = 0);

/// 240 consecutive fields of analysis: 30 days. With a run, 40 forecast fields (5 days) follow.
struct FieldWindow {
    static constexpr int days = 30, count = days * 86'400 / ModelStep::seconds, forecastCount = 40;
    struct Bracket { ModelStep a, b; double mix; };

    ModelStep newest;
    std::optional<ForecastRun> run;

    ModelStep oldest() const { return newest.advanced(1 - count); }
    ModelStep last() const { return run ? newest.advanced(forecastCount) : newest; }
    std::vector<FieldID> forecast() const;
    int intervals() const { return int(oldest().distance(last())); }
    double span() const { return double(intervals()) / (count - 1); }   // 1 is the analysis
    double boundary() const { return 1 / span(); }
    FieldID id(const ModelStep &s) const { return {s, s > newest ? run : std::nullopt}; }
    FieldPair pair(const ModelStep &s) const { return {id(s), id(s.advanced(1))}; }
    QDateTime date(double phase) const;   // of what is on screen, between the two fields too
    FieldID shown(double phase) const;
    Bracket bracket(double phase) const;
    bool operator==(const FieldWindow &) const = default;
};
