#include "NASAFeed.h"
#include "FieldStore.h"
#include <QHttp1Configuration>
#include <QLocale>
#include <QNetworkAccessManager>
#include <QNetworkInformation>
#include <QNetworkReply>
#include <QPointer>
#include <QRegularExpression>
#include <QScopeGuard>
#include <QTimeZone>
#include <QTimer>
#include <QtEndian>
#include <algorithm>
#include <bit>
#include <cmath>
#include <cstring>
#include <ctime>

using namespace Qt::StringLiterals;

static const auto server = u"https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/"_s;

// "01:30z27feb2026", and "00z01dec2017" because the server drops zero minutes.
static QDateTime catalogDate(const QString &text) {
    static const QRegularExpression form(u"^(\\d\\d)(?::(\\d\\d))?z(\\d\\d)([a-z]{3})(\\d{4})$"_s, QRegularExpression::CaseInsensitiveOption);
    static const QStringList months{u"jan"_s, u"feb"_s, u"mar"_s, u"apr"_s, u"may"_s, u"jun"_s, u"jul"_s, u"aug"_s, u"sep"_s, u"oct"_s, u"nov"_s, u"dec"_s};
    const auto m = form.match(text);
    if (!m.hasMatch()) return {};
    return QDateTime(QDate(m.captured(5).toInt(), int(months.indexOf(m.captured(4).toLower())) + 1, m.captured(3).toInt()),
                     QTime(m.captured(1).toInt(), m.captured(2).toInt()), QTimeZone::UTC);
}

Catalog Catalog::read(const QString &das, int offset) {
    static const QRegularExpression time(u"\\n\\s*time \\{(.*?)\\}"_s, QRegularExpression::DotMatchesEverythingOption),
        size(u"grads_size \"(\\d+)\""_s), start(u"grads_min \"([\\w:]+)\""_s);
    const QString block = time.match(das).captured(1);
    const int count = size.match(block).captured(1).toInt();
    const auto first = ModelStep::at(catalogDate(start.match(block).captured(1)), offset);
    if (count <= 0 || !block.contains(u"grads_step \"180mn\""_s) || !first) throw FeedError(FeedError::BadReply, u"NASA's catalog page has changed"_s);
    return {*first, count, {}};
}

bool Catalog::covers(const ForecastRun &run, const ModelStep &analysis) const {
    return first == run.first && first <= analysis.advanced(1) && newest() >= analysis.advanced(FieldWindow::forecastCount);
}

QString NASAFeed::base(Species s) { return server + u"assim/"_s + species::collection(s); }
/// The analysis with the latest forecast after it.
QString NASAFeed::combined(Species s) { return server + u"seamless/"_s + species::collection(s) + u".latest"_s; }
QString NASAFeed::address(const ForecastRun &run, Species s) { return server + u"fcast/%1/%1.%2"_s.arg(species::collection(s), run.name()); }

Task<Catalog> NASAFeed::catalog(Species species) const {
    const auto has = [species](const QString &page) {
        for (const QString &part : species::variable(species).split(u',')) if (!page.contains(u' ' + part + u" {"_s)) return false;
        return true;
    };
    const QString page = QString::fromUtf8(co_await ask(base(species) + u".das"_s, 25, longestPage));
    Catalog catalog = Catalog::read(page, species::timeOffset(species));
    if (has(page)) co_return catalog;
    // On December 31, 2026 brown carbon came to the analysis series and went again the same day.
    const QString other = QString::fromUtf8(co_await ask(combined(species) + u".das"_s, 25, longestPage));
    if (!has(other)) throw FeedError(FeedError::BadReply, u"NASA's server does not have every part of "_s + species::name(species));
    catalog.combined = Catalog::read(other, species::timeOffset(species)).first;
    co_return catalog;
}

Task<std::optional<std::pair<ForecastRun, Catalog>>> NASAFeed::run(Species species, ModelStep newest) const {
    for (int daysAgo = 0; daysAgo <= 3; ++daysAgo) {
        // The latest run that can still meet the analysis starts up to two fields after it. The computer's clock has no part in this.
        const ForecastRun run = ForecastRun::dayOf(newest.advanced(2 - 8 * daysAgo));
        QString page;
        // NASA answers for a run that is not there with an error page, as 200 or 404. Neither passes for a catalog.
        try { page = QString::fromUtf8(co_await ask(address(run, species) + u".das"_s, 25, longestPage)); } catch (const FeedError &e) { if (e.kind != FeedError::Missing) throw; }
        std::optional<Catalog> catalog;
        try { catalog = Catalog::read(page); } catch (const FeedError &) {}
        if (catalog && catalog->covers(run, newest)) co_return std::pair(run, *catalog);
    }
    co_return std::nullopt;
}

/// One part of a whole field in a reply: its length twice, its values, and its time, latitudes and longitudes in the same form.
static constexpr qsizetype wholePart = 8 + qsizetype(SALT_CELLS) * 4 + 16 + 16 + (SALT_ROWS + SALT_COLUMNS) * 8;
/// More than the words before the values, or than one row.
static constexpr qint64 spare = 100'000;

/// The equator.
static constexpr int equator = 360;
/// One row of a whole field in a reply. NASA sends the parts of a sum in an order of its own.
static QByteArray values(const QString &variable, const QByteArray &reply, int row) {
    static const QByteArray mark = "\nData:\n";
    static const QRegularExpression part(u"Float32 (\\w+)\\[time"_s);
    const qsizetype start = reply.indexOf(mark) + mark.size();
    if (start < mark.size()) return {};
    qsizetype place = 0;
    for (auto all = part.globalMatch(QString::fromUtf8(reply.first(start))); all.hasNext(); ++place) {
        if (all.next().captured(1) != variable) continue;
        constexpr qsizetype size = SALT_COLUMNS * 4;
        const qsizetype at = start + place * wholePart + 8 + row * size;
        return at + size <= reply.size() ? reply.sliced(at, size) : QByteArray();
    }
    return {};
}

/// The same row asked for alone. It must be one row, at its own time.
static QByteArray oneRow(const QString &variable, const ModelStep &step, const QByteArray &reply) {
    static const QByteArray mark = "\nData:\n";
    constexpr qsizetype size = SALT_COLUMNS * 4, time = 8 + size, latitude = time + 16, across = latitude + 16;
    const qsizetype start = reply.indexOf(mark) + mark.size();
    if (start < mark.size() || reply.size() < start + across + 8 + SALT_COLUMNS * 8
        || !reply.first(start).contains(u" %1[time = 1][lat = 1][lon = %2]"_s.arg(variable).arg(SALT_COLUMNS).toLatin1())) return {};
    const char *data = reply.constData() + start;
    // Each list is its length twice, then its values.
    const auto holds = [&](qsizetype at, quint32 count) { return qFromBigEndian<quint32>(data + at) == count && qFromBigEndian<quint32>(data + at + 4) == count; };
    const auto number = [&](qsizetype at, int i) { return std::bit_cast<double>(qFromBigEndian<quint64>(data + at + 8 + i * 8)); };
    if (!holds(0, SALT_COLUMNS) || !holds(time, 1) || !holds(latitude, 1) || !holds(across, SALT_COLUMNS) || number(latitude, 0) != 0) return {};
    for (int i = 0; i < SALT_COLUMNS; ++i) if (!(std::abs(number(across, i) - (-180 + 0.3125 * i)) < 1e-6)) return {};
    return std::abs(number(time, 0) - step.serverDays()) < 0.001 ? reply.sliced(start + 8, size) : QByteArray();
}

/// The server wants its brackets percent-encoded.
static QString encoded(const QString &query) { return QString::fromLatin1(QUrl::toPercentEncoding(query, ",:")); }

void Pace::failed(double asked) {
    ++failures;
    const double at = now();
    // What was under way when the wait began is part of the same trouble.
    if (at >= until && (asked > 0 || failures >= patience)) until = at + std::min(shortest * (1 << std::min(rests++, 4)), longest);
    until = std::max(until, at + std::min(asked, longestAsked));
}

Task<QByteArray> NASAFeed::ask(QString address, int timeout, qint64 largest) const {
    const auto pace = this->pace;
    while (!pace->isResting() && pace->running >= atOnce) {
        Gate turn;
        pace->waiting.push_back(turn);
        co_await turn;
    }
    if (pace->isResting()) throw NetworkError(NetworkError::NoAnswer, u"Waiting before the server is asked again"_s);
    ++pace->running;
    // Also when nobody waits for the reply any more.
    const auto after = qScopeGuard([pace] {
        --pace->running;
        for (const Gate &turn : std::exchange(pace->waiting, {})) turn.open();
    });
    std::exception_ptr error;
    try { co_return co_await get(address, timeout, largest); } catch (const BusyError &e) {
        // At once, and for as long as it asks.
        pace->failed(std::max(e.wait, 1.0));
        error = std::current_exception();
    } catch (const FeedError &e) {
        // A run that is not there yet is no failure.
        if (e.kind != FeedError::Missing || address.contains(u".dods?")) pace->failed();
        error = std::current_exception();
    } catch (const NetworkError &e) {
        // Without a network the server was not asked. A failed secure greeting counts: a server that refuses an address answers so.
        if (e.kind == NetworkError::NoAnswer || e.kind == NetworkError::Insecure) pace->failed();
        error = std::current_exception();
    }
    std::rethrow_exception(error);
}

Task<QByteArray> NASAFeed::field(ModelStep step, Species species, Catalog catalog, std::optional<QString> address) const {
    const QString query = NASAFeed::query(step, species, catalog, address);
    const qint64 largest = qint64(species::variable(species).count(u',') + 1) * wholePart + spare;
    const auto checked = [=, pace = pace](QByteArray reply) -> Task<QByteArray> {
        std::exception_ptr error;
        try {
            const QByteArray field = co_await inBackground([=] { return decode(reply, species, step); });
            pace->arrived();
            co_return field;
        } catch (const FeedError &e) {
            // A server in trouble may send an error page as if all were well.
            if (e.kind == FeedError::BadField) pace->arrived(); else pace->failed();
            error = std::current_exception();
        }
        std::rethrow_exception(error);
    };
    if (address || !catalog.combined) {
        const QByteArray reply = co_await ask(query, 90, largest);
        co_return co_await checked(reply);
    }
    // A new time may still be a forecast in the combined series. One row of the analysis tells, to the last bit.
    const QString variable = species::variable(species).section(u',', 0, 0);
    const QString row = u"%1[%2:%2][%3:%3][0:%4]"_s.arg(variable).arg(catalog.first.distance(step)).arg(equator).arg(SALT_COLUMNS - 1);
    Task<QByteArray> strip = ask(base(species) + u".dods?"_s + encoded(row), 90, spare);
    const QByteArray reply = co_await ask(query, 90, largest);
    const QByteArray field = co_await checked(reply);
    const QByteArray analysis = co_await strip;
    const QByteArray mine = values(variable, reply, equator), theirs = oneRow(variable, step, analysis);
    if (mine.isEmpty() || mine != theirs) throw FeedError(FeedError::BadReply, step.label() + u" is not the analysis yet in NASA's combined series"_s);
    co_return field;
}

QString NASAFeed::query(const ModelStep &step, Species species, const Catalog &catalog, const std::optional<QString> &address) {
    const auto series = address ? std::nullopt : catalog.combined;
    const int64_t t = series.value_or(catalog.first).distance(step);
    if (t < 0 || !catalog.contains(step)) throw FeedError(FeedError::BadReply, step.label() + u" is not on the server"_s);
    const QString part = u"[%1:%1][0:%2][0:%3]"_s.arg(t).arg(SALT_ROWS - 1).arg(SALT_COLUMNS - 1);
    QStringList parts = species::variable(species).split(u',');
    for (QString &name : parts) name += part;
    return (address ? *address : series ? combined(species) : base(species)) + u".dods?"_s + encoded(parts.join(u','));
}

QByteArray NASAFeed::decode(const QByteArray &reply, Species species, const ModelStep &step) {
    QByteArray field(FieldStore::fileSize, Qt::Uninitialized);
    double days = 0;
    const auto result = salt_decode(species::core(species), reinterpret_cast<const uint8_t *>(reply.constData()), size_t(reply.size()),
                                    reinterpret_cast<uint16_t *>(field.data()), &days);
    if (result == SALT_DECODE_MALFORMED) throw FeedError(FeedError::BadReply, step.label() + u" did not come whole"_s);
    if (result != SALT_DECODE_OK) throw FeedError(FeedError::BadField, step.label() + u" failed its data check"_s);
    if (std::abs(days - step.serverDays()) >= 0.001) throw FeedError(FeedError::BadField, step.label() + u" came back with another date"_s);
    return field;
}

static NetworkError::Kind kind(QNetworkReply::NetworkError error) {
    const auto *info = QNetworkInformation::instance();
    const auto reach = info ? info->reachability() : QNetworkInformation::Reachability::Unknown;
    const bool isOnline = reach == QNetworkInformation::Reachability::Online, isUnknown = reach == QNetworkInformation::Reachability::Unknown;
    if (!isOnline && !isUnknown) return NetworkError::Offline;
    switch (error) {
    case QNetworkReply::SslHandshakeFailedError: return NetworkError::Insecure;
    case QNetworkReply::TemporaryNetworkFailureError: case QNetworkReply::NetworkSessionFailedError: return NetworkError::Offline;
    // Without a name server there is most likely no network.
    case QNetworkReply::HostNotFoundError: case QNetworkReply::UnknownNetworkError: return isUnknown ? NetworkError::Offline : NetworkError::NoAnswer;
    default: return NetworkError::NoAnswer;
    }
}

double NASAFeed::retryAfter(const QByteArray &header, const QDateTime &now) {
    bool isNumber = false;
    const double seconds = header.trimmed().toDouble(&isNumber);
    if (isNumber) return std::isfinite(seconds) ? std::max(seconds, 0.0) : 0;
    QDateTime date = QLocale::c().toDateTime(QString::fromLatin1(header.trimmed()), u"ddd, dd MMM yyyy HH:mm:ss 'GMT'"_s);
    date.setTimeZone(QTimeZone::UTC);
    return date.isValid() ? std::max(double(now.secsTo(date)), 0.0) : 0;
}

Task<QByteArray> NASAFeed::fetch(QString address, int timeout, qint64 largest) {
    [[maybe_unused]] static const bool isKnown = QNetworkInformation::loadDefaultBackend();
    // The first run is 450 MB or more for each layer, so stay off metered networks, where the system knows of them.
    if (const auto *info = QNetworkInformation::instance(); info && info->isMetered()) throw NetworkError(NetworkError::Metered, u"The network is metered"_s);

    static QPointer<QNetworkAccessManager> manager;
    if (!manager) manager = new QNetworkAccessManager(qApp);
    QNetworkRequest request{QUrl(address)};
    request.setHeader(QNetworkRequest::UserAgentHeader, u"GEOSVisualizationBackground"_s);
    request.setTransferTimeout(timeout * 1000);
    // A connection for each field, because that is what NASA paces.
    request.setAttribute(QNetworkRequest::Http2AllowedAttribute, false);
    QHttp1Configuration connections;
    connections.setNumberOfConnectionsPerHost(atOnce);
    request.setHttp1Configuration(connections);

    Gate done;
    struct Later { void operator()(QNetworkReply *r) const { r->disconnect(); r->abort(); r->deleteLater(); } };
    const std::unique_ptr<QNetworkReply, Later> reply(manager->get(request));
    bool isTooLong = false;
    QByteArray body;
    // The server may give no length, so it is read and counted as it arrives.
    const auto take = [&, r = reply.get()] {
        if (!isTooLong) body += r->read(std::min(r->bytesAvailable(), largest + 1 - body.size()));
        isTooLong = body.size() > largest;
    };
    QObject::connect(reply.get(), &QIODevice::readyRead, reply.get(), [&, r = reply.get()] {
        take();
        if (isTooLong) r->abort();
    });
    QObject::connect(reply.get(), &QNetworkReply::finished, reply.get(), [done] { done.open(); });
    QTimer limit;
    limit.setSingleShot(true);
    QObject::connect(&limit, &QTimer::timeout, reply.get(), &QNetworkReply::abort);
    limit.start(longestReply * 1000);
    co_await done;

    const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if (status == 404) throw FeedError(FeedError::Missing, u"The server does not have it"_s);
    if (status == 429 || status == 503) throw BusyError(retryAfter(reply->rawHeader("Retry-After"), QDateTime::currentDateTimeUtc()));
    if (status != 0 && status != 200) throw FeedError(FeedError::BadReply, u"The server returned an error"_s);
    if (isTooLong) throw FeedError(FeedError::BadReply, u"The reply is too long"_s);
    if (reply->error() != QNetworkReply::NoError) throw NetworkError(kind(reply->error()), reply->errorString());
    take();
    if (isTooLong) throw FeedError(FeedError::BadReply, u"The reply is too long"_s);
    co_return body;
}

double secondsSinceStart() {
    timespec t;
    clock_gettime(CLOCK_BOOTTIME, &t);
    return double(t.tv_sec) + double(t.tv_nsec) / 1e9;
}

Task<void> sleepFor(double seconds) {
    // Qt's timers stop while the computer sleeps, so none runs for long.
    for (const double end = secondsSinceStart() + seconds; secondsSinceStart() < end;) {
        Gate done;
        QTimer timer;
        timer.setSingleShot(true);
        QObject::connect(&timer, &QTimer::timeout, [done] { done.open(); });
        timer.start(int(std::ceil(std::min(end - secondsSinceStart(), 60.0) * 1000)));
        co_await done;
    }
}
