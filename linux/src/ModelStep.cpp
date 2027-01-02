#include "ModelStep.h"
#include <QLocale>
#include <QTimeZone>
#include <algorithm>
#include <cfloat>

using namespace Qt::StringLiterals;

static QDateTime utc(int64_t seconds) { return QDateTime::fromSecsSinceEpoch(seconds, QTimeZone::UTC); }
static QString format(const QDateTime &date, const QString &pattern) { return QLocale::c().toString(date, pattern); }

std::optional<ModelStep> ModelStep::at(const QDateTime &date, int offset) {
    if (!date.isValid()) return {};
    const int64_t since = qRound64(date.toMSecsSinceEpoch() / 1000.0) - offset;
    if (since % seconds) return {};
    return ModelStep{since / seconds, offset};
}

QDateTime ModelStep::date() const { return utc(index * seconds + offset); }
/// The server counts days from 1-1-1 in the Julian calendar, and in the Gregorian one since 1582.
double ModelStep::serverDays() const { return double(index * seconds + offset) / 86'400 + 719'164; }
QString ModelStep::fileName() const { return format(date(), u"yyyyMMdd_HHmm"_s) + u".f16"_s; }

/// The day and, for an average, the three hours it covers, or for an instant its time.
QString ModelStep::label() const {
    if (offset == 0) return format(date(), u"d MMM yyyy  HH:mm 'UTC'"_s);
    const int hour = int((index * seconds + offset - seconds / 2) % 86'400 / 3600);
    return format(date(), u"d MMM yyyy"_s) + u"  %1:00–%2:00 UTC"_s.arg(hour, 2, 10, QChar(u'0')).arg(hour + 3, 2, 10, QChar(u'0'));
}
std::pair<QString, QString> ModelStep::labelParts() const {
    const QString day = format(date(), u"d MMM yyyy"_s);
    return {day, label().mid(day.size() + 2)};
}
QString ModelStep::dayLabel() const { return format(date(), u"d MMM"_s); }

/// The 00 UTC run of the day, the one that reaches 10 days. Those of 06, 12 and 18 UTC stop too soon to
/// give 5 days beyond the newest analysis.
ForecastRun ForecastRun::dayOf(const ModelStep &step) {
    constexpr int perDay = 86'400 / ModelStep::seconds;
    return {ModelStep{step.index / perDay * perDay - 1}};
}
std::optional<ForecastRun> ForecastRun::named(const QString &name) {
    const QDateTime date(QDate::fromString(name.left(8), u"yyyyMMdd"_s), QTime(0, 0), QTimeZone::UTC);
    if (!date.isValid()) return {};
    const ForecastRun run = dayOf({date.toSecsSinceEpoch() / ModelStep::seconds});
    return run.name() == name ? std::optional(run) : std::nullopt;
}
QDateTime ForecastRun::start() const { return utc((first.index + 1) * ModelStep::seconds); }
QString ForecastRun::name() const { return format(start(), u"yyyyMMdd_HH"_s); }
QString ForecastRun::label() const { return format(start(), u"d MMM yyyy  HH:mm 'UTC'"_s); }

size_t qHash(const ModelStep &s, size_t seed) { return qHashMulti(seed, qint64(s.index), s.offset); }
size_t qHash(const ForecastRun &r, size_t seed) { return qHash(r.first, seed); }
size_t qHash(const FieldID &id, size_t seed) { return qHashMulti(seed, qint64(id.number()), id.step.offset); }
size_t qHash(const FieldPair &p, size_t seed) { return qHashMulti(seed, p.a, p.b); }

std::vector<FieldID> FieldWindow::forecast() const {
    std::vector<FieldID> all;
    if (run) for (int i = 1; i <= forecastCount; ++i) all.push_back(id(newest.advanced(i)));
    return all;
}

/// The field that dates and numbers describe: the nearest, but the forecast as soon as any of it shows.
FieldID FieldWindow::shown(double phase) const {
    const Bracket p = bracket(phase);
    return id(p.mix < (p.a == newest ? DBL_TRUE_MIN : 0.5) ? p.a : p.b);
}

QDateTime FieldWindow::date(double phase) const {
    const Bracket p = bracket(phase);
    return p.a.date().addMSecs(qRound64(p.mix * ModelStep::seconds * 1000));
}

/// The two adjacent fields around a point in the loop, and the blend between them.
FieldWindow::Bracket FieldWindow::bracket(double phase) const {
    const double position = std::clamp(phase, 0.0, 1.0) * intervals();
    const int i = std::min(int(position), intervals() - 1);
    return {oldest().advanced(i), oldest().advanced(i + 1), position - i};
}
