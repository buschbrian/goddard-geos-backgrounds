// Downloads from a stand-in for NASA's server.
#include "Events.h"
#include "Updater.h"
#include "data_help.h"
#include <QHash>
#include <QScopeGuard>
#include <QLoggingCategory>
#include <QRegularExpression>
#include <QTcpServer>
#include <QTcpSocket>
#include <cmath>

using Layers = std::vector<Species>;
static const std::vector<int> whole = range(-239, 0);

/// Catalogs up to `newest`, a flat field for each time, and any fault a test asks for.
struct FakeNASA {
    /// Fields after `step`.
    int newest = 0;
    int count = 4000;
    std::vector<ForecastRun> runs;
    /// Every field asked for, as fields after `step`.
    std::vector<int> asked;
    int pages = 0;
    /// Requests under way now, and the most there were.
    int running = 0, most = 0;
    /// Seconds on the clock that the wait after failures goes by. Without one an hour passes at every look, so that none holds up a test of something else.
    std::optional<double> clock;
    double hours = 0;
    bool isOutOfRange = false;
    /// Called for each field, before it is sent. Throw to fail, or return other data.
    std::function<QByteArray(int, const QString &)> fault = [](int, const QString &) { return QByteArray(); };
    std::function<QByteArray()> catalogFault = [] { return QByteArray(); };
    /// A variable the analysis series lacks. The combined series has it, from `combinedFirst` on.
    QString lacks;
    static constexpr int combinedFirst = -500;

    static QByteArray page(const ModelStep &first, int count, const QString &lacks) {
        QString text = das(QLocale::c().toString(first.date(), first.offset == 0 ? u"HH'z'ddMMMyyyy"_s : u"HH:mm'z'ddMMMyyyy"_s).toLower(), count);
        for (const Species s : species::all()) for (const QString &name : species::variable(s).split(u',')) if (name != lacks) text += u"\n    "_s + name + u" {\n    }"_s;
        return text.toLatin1();
    }
    /// NASA sends the parts of a sum in an order of its own, and here each has its own values.
    static QByteArray field(QStringList names, const ModelStep &step, float value = 0.1f) {
        names.sort();
        static QHash<QPair<QStringList, float>, QByteArray> made;
        QByteArray &even = made[{names, value}];
        if (even.isEmpty()) even = reply(names, 0, [&](int part, int) { return names[part] == u"bcexttau" ? value / 2 : value; });
        QByteArray d = even;
        const qint64 days = qToBigEndian(std::bit_cast<qint64>(step.serverDays()));
        const qsizetype part = (d.size() - d.indexOf("\nData:\n") - 7) / names.size();
        for (qsizetype i = 0; i < names.size(); ++i) memcpy(d.data() + d.size() - (i + 1) * part + 8 + SALT_CELLS * 4 + 8, &days, 8);
        return d;
    }
    /// A field with a hole, which is refused every time.
    static QByteArray holed(int k) { return field({u"ssexttau"_s}, step.advanced(k), 1e15f); }

    NASAFeed feed() {
        NASAFeed feed;
        feed.get = [this](QString address, int, qint64 largest) -> Task<QByteArray> {
            most = std::max(most, ++running);
            const auto after = qScopeGuard([this] { --running; });
            const QByteArray reply = co_await answer(address);
            if (reply.size() > largest) throw FeedError(FeedError::BadReply, u"too long"_s);
            co_return reply;
        };
        feed.pace->now = [this] { return clock ? *clock : hours += 3600; };
        return feed;
    }
    Task<QByteArray> answer(QString encoded) {
        co_await nextTurn();
        static const QRegularExpression time(u"\\[(\\d+):\\d+\\]"_s), runName(u"/fcast/.*\\.(\\d{8}_\\d\\d)\\."_s), variable(u"[?,](\\w+)\\["_s);
        const QString address = QUrl::fromPercentEncoding(encoded.toLatin1());
        const int offset = address.contains(u"inst3") ? 0 : ModelStep::seconds / 2;
        const auto t = time.match(address);
        if (!t.hasMatch()) {
            ++pages;
            if (const QByteArray page = catalogFault(); !page.isEmpty()) co_return page;
        }
        ModelStep first{step.index + newest - count + 1, offset};
        int size = count;
        if (const auto name = runName.match(address); name.hasMatch()) {
            const auto run = ForecastRun::named(name.captured(1));
            if (!run || std::ranges::find(runs, *run) == runs.end()) co_return QByteArray("Error {\n    code = 0;\n};");
            first = run->first;
            size = 81;
        }
        const bool isCombined = address.contains(u"/seamless/");
        if (isCombined) {
            first = {step.index + combinedFirst, offset};
            size = newest - combinedFirst + 41;
        }
        if (!t.hasMatch()) co_return page(first, size, isCombined || address.contains(u"/fcast/") ? QString() : lacks);
        const ModelStep wanted = first.advanced(t.captured(1).toInt());
        const int k = int(wanted.index - step.index);
        asked.push_back(k);
        if (t.captured(1).toInt() >= size) isOutOfRange = true;
        QStringList names;
        for (auto all = variable.globalMatch(address); all.hasNext();) names += all.next().captured(1);
        const QByteArray other = fault(k, address);
        co_return !other.isEmpty() ? other : address.contains(u"[360:360]") ? strip(names[0], wanted.serverDays(), 0.1f) : field(names, wanted);
    }
    std::vector<int> sorted() const {
        auto all = asked;
        std::ranges::sort(all);
        return all;
    }
};

static QString first(const QString &address) {
    static const QRegularExpression name(u"\\?(\\w+)"_s);
    return name.match(address).captured(1);
}
/// Answers one request at a time on this computer, each with the same bytes.
struct Local {
    QTcpServer server;
    QByteArray bytes;
    Local(const QByteArray &reply) : bytes(reply) {
        QObject::connect(&server, &QTcpServer::newConnection, &server, [this] {
            QTcpSocket *client = server.nextPendingConnection();
            QObject::connect(client, &QTcpSocket::readyRead, client, [this, client] {
                if (!client->readAll().contains("\r\n\r\n")) return;
                client->write(bytes);
                client->disconnectFromHost();
            });
        });
        if (!server.listen(QHostAddress::LocalHost)) qFatal("no port");
    }
    Task<QByteArray> fetch(qint64 largest = 1000) const { return NASAFeed::fetch(u"http://127.0.0.1:%1/x"_s.arg(server.serverPort()), 5, largest); }
};
static QByteArray http(const char *status, const QByteArray &body, const QByteArray &header = {}) {
    return QByteArray("HTTP/1.1 ") + status + "\r\n" + header + "Connection: close\r\n\r\n" + body;
}

static Task<void> anHour() { return sleepFor(3600); }

class DataUpdater : public QObject {
    Q_OBJECT
private slots:
    void initTestCase() { QLoggingCategory::setFilterRules(u"default.warning=false"_s); }

    /// Quit partway. The next start asks only for what is not here, and then for nothing.
    void aRestartAsksOnlyForWhatIsMissing() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        std::vector<int> here, gone;
        for (const int k : whole) (k % 4 ? here : gone).push_back(k);
        const auto store = stored(Species::Salt, folder.path(), here);
        Engine engine({store});
        Updater updater(engine, nasa.feed());
        QVERIFY(finish(updater.update()));
        QCOMPARE(nasa.sorted(), gone);
        QVERIFY(finish(updater.update()) && nasa.asked.size() == 60 && !nasa.isOutOfRange);
        nasa.newest = 2;
        nasa.asked.clear();
        Engine later({std::make_shared<FieldStore>(Species::Salt, store->folder)});
        Updater again(later, nasa.feed());
        QVERIFY(finish(again.update()));
        QCOMPARE(nasa.sorted(), (std::vector{1, 2}));
    }

    /// Left at 165 of 240 fields and opened days later. The loop moves to the days being loaded, and the count goes on.
    void aPartLoadedLayerMovesToTheDaysBeingLoaded() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        auto here = range(-239, -76);
        here.push_back(0);
        nasa.newest = 100;
        Engine engine({stored(Species::Salt, folder.path(), here)});
        Updater updater(engine, nasa.feed());
        QVERIFY(engine.window()->newest == step);
        QSet<QString> words;
        connect(&updater, &Updater::changed, [&] { if (engine.status()) words.insert(*engine.status()); });
        QVERIFY(finish(updater.update()));
        QVERIFY(words.size() > 40 && words.contains(u"Loading sea salt, 100 of 240 fields"_s));
        QVERIFY(engine.window()->newest == step.advanced(100) && !engine.status());
    }

    /// A field NASA cannot give must not cost 3 MB every 15 minutes, nor count as a fault for good.
    void aFieldAlwaysRefusedIsLeftAlone() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({stored(Species::Salt, folder.path(), range(-239, -1))});
        nasa.fault = [](int k, const QString &) { return k == 0 ? FakeNASA::holed(0) : QByteArray(); };
        Updater updater(engine, nasa.feed());
        bool last = false;
        for (int i = 0; i < 10; ++i) last = finish(updater.update());
        QVERIFY(last);
        QCOMPARE(nasa.asked.size(), size_t(3));
    }

    /// More bad fields than are asked for at once, all before the good ones.
    void badFieldsDoNotBlockTheRest() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        const auto store = stored(Species::Salt, folder.path(), {});
        nasa.fault = [](int k, const QString &) { return k < -224 ? FakeNASA::holed(k) : QByteArray(); };
        Engine engine({store});
        Updater updater(engine, nasa.feed());
        int tries = 0;
        while (tries < 8 && !finish(updater.update())) ++tries;
        QVERIFY(store->available().size() == 225 && tries < 8);
        QVERIFY2(!engine.status(), "and it does not say Loading for 30 days");
        QVERIFY(nasa.asked.size() <= 225 + 15 * 3);
    }

    /// NASA's own gap of a day must not hold back everything after it.
    void aGapAtNASADoesNotFreezeTheDays() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({filled(Species::Salt, folder.path())});
        nasa.newest = 20;
        nasa.fault = [](int k, const QString &) { return k >= 3 && k < 12 ? FakeNASA::holed(k) : QByteArray(); };
        Updater updater(engine, nasa.feed());
        for (int i = 0; i < 6; ++i) finish(updater.update());
        QVERIFY(engine[Species::Salt].pending() && engine[Species::Salt].pending()->newest == step.advanced(20));
    }

    /// After an upgrade NASA starts a series anew, as on February 27, 2026. Then it has fewer than 30 days.
    void aShortSeriesLoadsWhatThereIs() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        nasa.count = 50;
        Engine engine({stored(Species::Salt, folder.path(), {})});
        Updater updater(engine, nasa.feed());
        QVERIFY(finish(updater.update()));
        QVERIFY(engine.store(Species::Salt).available().size() == 50 && !engine.status() && engine.window()->newest == step);
    }

    /// A series that begins anew far from the days here makes them all count as not coming. They stay until half of the new ones are here.
    void aNewSeriesDoesNotTakeTheMonthThatPlays() {
        for (const bool arrives : {false, true}) {
            const QTemporaryDir folder;
            FakeNASA nasa;
            const auto store = filled(Species::Salt, folder.path());
            Engine engine({store});
            Updater updater(engine, nasa.feed());
            nasa.newest = 300;
            nasa.count = 1;
            nasa.fault = [&](int, const QString &) -> QByteArray { if (!arrives) throw NetworkError(NetworkError::NoAnswer, u"timed out"_s); return {}; };
            QCOMPARE(finish(updater.update()), arrives);
            QVERIFY(!engine[Species::Salt].pending());
            // The loop restarts.
            engine[Species::Salt].takePending();
            QCOMPARE(store->missing({step, {}}).size(), size_t(0));
            QVERIFY(engine.window()->newest == step);
            QVERIFY(FieldStore(Species::Salt, store->folder).bestWindow()->newest == step);
            nasa.fault = [](int, const QString &) { return QByteArray(); };
            nasa.newest = 430;
            nasa.count = 131;
            QVERIFY(finish(updater.update()));
            engine[Species::Salt].takePending();
            QVERIFY(engine.window()->newest == step.advanced(430) && store->available().size() == 131);
        }
        // Nor the part of a month.
        const QTemporaryDir folder;
        FakeNASA nasa;
        const auto store = stored(Species::Salt, folder.path(), range(-199, 0));
        Engine engine({store});
        Updater updater(engine, nasa.feed());
        nasa.newest = 300;
        nasa.count = 1;
        nasa.fault = [](int, const QString &) -> QByteArray { throw NetworkError(NetworkError::NoAnswer, u"timed out"_s); };
        QVERIFY(!finish(updater.update()));
        QVERIFY(store->available().size() == 200 && engine.window()->newest == step);
        // Beside a layer that has the new series only, too.
        const QTemporaryDir mixed;
        const auto old = filled(Species::Salt, mixed.path()), fresh = stored(Species::Dust, mixed.path(), {});
        Engine uneven({old, fresh}, Show::Together);
        Updater third(uneven, nasa.feed());
        nasa.fault = [](int, const QString &address) -> QByteArray { if (address.contains(u"ssexttau")) throw NetworkError(NetworkError::NoAnswer, u"timed out"_s); return {}; };
        for (int i = 0; i < 3; ++i) finish(third.update());
        for (int i = 0; i < 900; ++i) uneven.advance(i / 5.0);
        QVERIFY(fresh->available().size() == 1 && old->missing({step, {}}).empty());
        // Two layers together meet on the days both have, not on the one new field.
        const QTemporaryDir other;
        const auto salt = filled(Species::Salt, other.path()), dust = filled(Species::Dust, other.path());
        Engine both({salt, dust}, Show::Together);
        Updater pair(both, nasa.feed());
        nasa.fault = [](int, const QString &) { return QByteArray(); };
        QVERIFY(finish(pair.update()));
        both.jumpToStart();
        both.setShow(Show::Salt);
        both.setShow(Show::Together);
        for (int i = 0; i < 900; ++i) both.advance(i / 5.0);
        QVERIFY(both.window()->newest == step && salt->missing({step, {}}).empty() && dust->missing({step, {}}).empty());
    }

    /// A catalog that steps back, as when NASA reloads it, must not bring back older days.
    void aCatalogThatStepsBackChangesNothing() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        nasa.newest = -3;
        Engine engine({stored(Species::Salt, folder.path(), range(-244, 0))});
        Updater updater(engine, nasa.feed());
        QVERIFY(finish(updater.update()));
        QVERIFY(engine.window()->newest == step && !engine[Species::Salt].pending() && nasa.asked.empty());
    }

    /// A file named for a day that has not come must not hold up a first load.
    void aFileFromTheFutureDoesNotStopTheLoad() {
        for (const int ahead : {6, 8, 9, 9000}) {
            const QTemporaryDir folder;
            FakeNASA nasa;
            const auto store = stored(Species::Salt, folder.path(), {-3, ahead});
            Engine engine({store});
            QVERIFY(engine.window()->newest == step.advanced(ahead));
            Updater updater(engine, nasa.feed());
            QVERIFY(finish(updater.update()));
            QVERIFY(engine.window()->newest == step && store->missing({step, {}}).empty() && !engine[Species::Salt].isFilling());
            QVERIFY(!store->available().contains(step.advanced(ahead)));
            QVERIFY2(QFile::exists(store->file({step.advanced(ahead), {}})), "left on disk");
        }
    }

    /// NASA's list can fall behind by more than a day. What is here and whole stays on screen.
    void aCatalogFarBehindChangesNothing() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        nasa.newest = -20;
        const auto store = filled(Species::Salt, folder.path());
        Engine engine({store});
        Updater updater(engine, nasa.feed());
        finish(updater.update());
        QVERIFY(engine.window()->newest == step && store->available().size() == 240 && nasa.asked.empty());
    }

    /// The comparison with the analysis counts only if it is one row, at the same time.
    void aComparisonOfAnotherKindProvesNothing() {
        for (const int wrong : {-1, 0, 1, 2, 3}) {
            const QTemporaryDir folder;
            FakeNASA nasa;
            nasa.lacks = u"brexttau"_s;
            const auto store = stored(Species::Carbon, folder.path(), range(-239, -1));
            nasa.fault = [wrong](int k, const QString &address) {
                const QString name = u"ocexttau"_s;
                const double days = step.advanced(k).serverDays();
                if (!address.contains(u"[360:360]")) return QByteArray();
                return wrong == 0 ? strip(name, step.advanced(k - 1).serverDays(), 0.1f) : wrong == 1 ? FakeNASA::field({name}, step.advanced(k))
                    : wrong == 2 ? strip(name, days, 0.1f, 10) : wrong == 3 ? strip(name, days, 0.1f).chopped(4) : strip(name, days, 0.1f);
            };
            Engine engine({store}, Show::Carbon);
            Updater updater(engine, nasa.feed());
            QCOMPARE(finish(updater.update()), wrong < 0);
            QCOMPARE(store->available().contains(step), wrong < 0);
        }
    }

    /// Nothing can be saved: stop at once instead of downloading fields to throw away.
    void aFailedSaveStopsTheDownload() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        const auto store = stored(Species::Salt, folder.path(), {0});
        // Gone rather than read-only, which would not stop a test run by root.
        QVERIFY(QDir(store->folder).removeRecursively());
        Engine engine({store});
        Updater updater(engine, nasa.feed());
        QVERIFY(!finish(updater.update()));
        QVERIFY(nasa.asked.size() <= NASAFeed::atOnce && engine.status()->contains(u"could not be saved"));
    }

    /// The forecast is found from the data's own dates, so a computer with the wrong date still gets it.
    void aWrongClockStillFindsTheForecast() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        const ForecastRun run = ForecastRun::dayOf(step);
        nasa.runs = {run};
        Engine engine({filled(Species::Salt, folder.path())}, Show::Salt, true);
        Updater updater(engine, nasa.feed());
        QVERIFY(finish(updater.update()));
        QVERIFY(engine.nextRun() == run && nasa.sorted() == range(1, 40) && !engine.forecastStatus);
    }

    /// A sign-in page, an error page and a cut reply change nothing here, and the next good reply mends it.
    void aBadReplyChangesNothing() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        const auto store = stored(Species::Salt, folder.path(), range(-239, -8));
        Engine engine({store});
        Updater updater(engine, nasa.feed());
        nasa.catalogFault = [] { return QByteArray("<html>Please sign in to this network</html>"); };
        QVERIFY(!finish(updater.update()) && nasa.asked.empty() && engine.status()->contains(u"no usable data"));
        nasa.catalogFault = [] { return QByteArray(); };
        // Hours of errors and cut replies while the catalog still answers.
        for (int i = 0; i < 12; ++i) {
            nasa.fault = [i](int k, const QString &) -> QByteArray {
                if (i % 3 == 0) throw FeedError(FeedError::BadReply, u"500"_s);
                return i % 3 == 1 ? QByteArray("Error {\n    code = 0;\n};") : FakeNASA::field({u"ssexttau"_s}, step.advanced(k)).first(100'000);
            };
            QVERIFY(!finish(updater.update()));
        }
        QCOMPARE(store->available().size(), 232);
        nasa.fault = [](int, const QString &) { return QByteArray(); };
        QVERIFY2(finish(updater.update()) && store->available().size() == 240, "all are asked for again as soon as the server is well");
    }

    /// The network comes back while a try is still failing. The next try follows at once, not after the long wait.
    void aCheckAskedForDuringATryIsNotLost() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({filled(Species::Salt, folder.path())});
        Updater updater(engine, nasa.feed());
        std::vector<double> waits;
        updater.rest = [&](double seconds) {
            waits.push_back(seconds);
            return sleepFor(waits.size() < 6 ? 0 : 3600);
        };
        nasa.catalogFault = [&]() -> QByteArray {
            if (nasa.pages == 5) updater.checkSoon();
            if (nasa.pages <= 6) throw NetworkError(NetworkError::Offline, u"offline"_s);
            return {};
        };
        updater.start();
        QTRY_COMPARE(waits.size(), size_t(6));
        QCOMPARE((std::vector(waits.begin(), waits.begin() + 5)), (std::vector<double>{60, 120, 240, 480, 60}));
        // Asked for now, the long wait ends.
        const int pages = nasa.pages;
        updater.checkNow();
        QTRY_VERIFY(nasa.pages > pages);
    }

    /// Carbon needs two replies for each field here, and still no more are under way at once.
    void neverMoreRequestsAtOnceThanTheLimit() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        nasa.lacks = u"brexttau"_s;
        Engine engine({stored(Species::Carbon, folder.path(), range(-239, -40))}, Show::Carbon);
        Updater updater(engine, nasa.feed());
        QVERIFY(finish(updater.update()));
        QCOMPARE(nasa.most, NASAFeed::atOnce);
        QVERIFY(engine.store(Species::Carbon).available().size() == 240 && nasa.running == 0);
    }

    /// Seven layers, and a server that gives catalogs and refuses every field. One layer finds out for all of them.
    void aServerInTroubleIsLeftAlone() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        std::vector<std::shared_ptr<FieldStore>> stores;
        for (const Species s : species::all()) stores.push_back(stored(s, folder.path(), {}));
        Engine engine(stores, Show::Turns);
        Updater updater(engine, nasa.feed());
        nasa.clock = 1000;
        const auto asks = [&] {
            nasa.asked.clear();
            nasa.pages = 0;
            finish(updater.update());
            return nasa.pages + int(nasa.asked.size());
        };
        nasa.fault = [](int, const QString &) -> QByteArray { throw BusyError(0); };
        QCOMPARE(asks(), 1 + NASAFeed::atOnce);
        QCOMPARE(asks(), 0);
        QVERIFY(engine.status()->contains(u"not answering"));
        *nasa.clock += Pace::shortest - 1;
        QCOMPARE(asks(), 0);
        *nasa.clock += 1;
        QCOMPARE(asks(), 1 + NASAFeed::atOnce);
        // Twice as long the second time.
        *nasa.clock += Pace::shortest * 2 - 1;
        QCOMPARE(asks(), 0);
        *nasa.clock += 1;
        // As long as the server says, but no more than an hour.
        nasa.fault = [](int, const QString &) -> QByteArray { throw BusyError(2000); };
        QCOMPARE(asks(), 1 + NASAFeed::atOnce);
        *nasa.clock += 1999;
        QCOMPARE(asks(), 0);
        *nasa.clock += 1;
        nasa.fault = [](int, const QString &) -> QByteArray { throw BusyError(1e9); };
        QCOMPARE(asks(), 1 + NASAFeed::atOnce);
        *nasa.clock += Pace::longestAsked - 1;
        QCOMPARE(asks(), 0);
        *nasa.clock += 1;
        // Without a word about it, or with an error page as if all were well, after a few.
        for (const bool isPage : {false, true}) {
            nasa.fault = [isPage](int, const QString &) -> QByteArray { if (!isPage) throw NetworkError(NetworkError::NoAnswer, u"timed out"_s); return "<html>busy</html>"; };
            const int few = asks();
            QVERIFY2(few > NASAFeed::atOnce && few < 1 + NASAFeed::atOnce + Pace::patience, qPrintable(QString::number(few)));
            QCOMPARE(asks(), 0);
            *nasa.clock += Pace::longest;
        }
        // Well again, and nothing was given up.
        nasa.fault = [](int, const QString &) { return QByteArray(); };
        QVERIFY(finish(updater.update()));
        for (const auto &store : stores) QCOMPARE(store->available().size(), 240);
    }

    /// Without a network the server was not asked, so the first try after it returns is not held up.
    void beingOfflineIsNotTheServersFault() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        nasa.clock = 1000;
        Engine engine({stored(Species::Salt, folder.path(), range(-239, -3))});
        Updater updater(engine, nasa.feed());
        nasa.catalogFault = []() -> QByteArray { throw NetworkError(NetworkError::Offline, u"offline"_s); };
        for (int i = 0; i < 5; ++i) QVERIFY(!finish(updater.update()));
        nasa.catalogFault = [] { return QByteArray(); };
        QVERIFY(finish(updater.update()));
    }

    void whatTheServerSaysIsTakenAsItIsMeant() {
        const auto fails = [](const QByteArray &reply) -> std::pair<int, double> {
            const Local local(reply);
            try { finish(local.fetch()); } catch (const BusyError &e) { return {-1, e.wait}; } catch (const FeedError &e) { return {e.kind, 0}; } catch (const NetworkError &) { return {-2, 0}; }
            return {-3, 0};
        };
        QCOMPARE(finish(Local(http("200 OK", QByteArray(1000, 'a'))).fetch()).size(), 1000);
        QCOMPARE(fails(http("200 OK", QByteArray(1001, 'a'))).first, int(FeedError::BadReply));
        QCOMPARE(fails(http("200 OK", QByteArray(20'000'000, 'a'))).first, int(FeedError::BadReply));
        QCOMPARE(fails(http("404 Not Found", "Error")).first, int(FeedError::Missing));
        QCOMPARE(fails(http("500 Internal Server Error", "Error")).first, int(FeedError::BadReply));
        QCOMPARE(fails(http("429 Too Many Requests", "Error", "Retry-After: 120\r\n")), (std::pair{-1, 120.0}));
        QCOMPARE(fails(http("503 Service Unavailable", "Error")), (std::pair{-1, 0.0}));
        const QDateTime now = at(u"2027-01-01T08:00:00Z"_s);
        QCOMPARE(NASAFeed::retryAfter("Fri, 01 Jan 2027 08:05:00 GMT", now), 300.0);
        for (const char *none : {"", "soon", "-5", "nan", "inf", "Fri, 01 Jan 2027 07:00:00 GMT"}) QCOMPARE(NASAFeed::retryAfter(none, now), 0.0);
    }

    /// A list of events with an error's status is no list, though it can be read.
    void anErrorDoesNotReplaceTheEvents() {
        const QTemporaryDir folder;
        const QString file = folder.filePath(u"events.json"_s);
        const auto list = [](const QByteArray &id) {
            return QByteArray(R"({"events": [{"id": ")" + id + R"(", "title": "A fire", "categories": [{"id": "wildfires"}], "sources": [],
                "geometry": [{"date": "2026-12-20T00:00:00Z", "type": "Point", "coordinates": [0, 0], "magnitudeValue": 9000, "magnitudeUnit": "hectare"}]}]})");
        };
        Local local(http("200 OK", list("good")));
        EventStore store(file, [&] { return local.fetch(eventfeed::largest); });
        finish(store.refresh());
        QCOMPARE(store.events().size(), size_t(1));
        local.bytes = http("404 Not Found", list("bad"));
        finish(store.refresh(QDateTime::currentDateTimeUtc().addSecs(7 * 3600)));
        QCOMPARE(store.events()[0].id, u"good"_s);
        QFile kept(file);
        QVERIFY(kept.open(QIODevice::ReadOnly) && kept.readAll() == list("good"));
    }

    /// Chosen again while it loads, a layer is not checked once more after that.
    void theSameChoiceAgainAsksNothingMore() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({filled(Species::Salt, folder.path()), filled(Species::Dust, folder.path())});
        Updater updater(engine, nasa.feed());
        updater.keepsOtherLayers = false;
        int naps = 0;
        updater.rest = [&](double) { ++naps; return anHour(); };
        nasa.catalogFault = [&]() -> QByteArray {
            engine.setShow(Show::Salt);
            updater.choiceChanged();
            throw NetworkError(NetworkError::NoAnswer, u"timed out"_s);
        };
        updater.start();
        QTRY_VERIFY(naps > 0);
        QCOMPARE(nasa.pages, 1);
        // Another one is checked at once, and so is the same one while nothing is under way.
        nasa.catalogFault = [] { return QByteArray(); };
        engine.setShow(Show::Dust);
        updater.choiceChanged();
        QTRY_COMPARE(naps, 2);
        QCOMPARE(nasa.pages, 2);
        updater.choiceChanged();
        QTRY_COMPARE(naps, 3);
    }

    /// The days on screen are whole, so nothing says Loading, but newer ones wait for room.
    void newDaysThatCannotBeSavedAreNotKeptQuiet() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        nasa.newest = 2;
        Engine engine({filled(Species::Salt, folder.path())});
        Updater updater(engine, nasa.feed());
        updater.room = [](const QString &) { return 1'000'000; };
        QVERIFY(!finish(updater.update()) && !engine.status());
        const auto words = Freshness::summary({updater.freshness(Species::Salt)});
        QVERIFY(words && words->title == u"Data: The disk is nearly full. New data waits for room" && words->times.startsWith(u"Checked at "));
        updater.room = [](const QString &) { return 2'000'000'000; };
        QVERIFY(finish(updater.update()) && !updater.freshness(Species::Salt).isStopped);
    }

    /// NASA's file times from December 21 to 31, 2026: when two fields of one set appeared.
    void checksWhenNASAUsuallyHasNewFields() {
        const auto time = [](const QString &text) { return at(u"2026-12-"_s + text + u":00Z"_s); };
        const auto newest = [&](const QString &text, int offset = 5400) { return *ModelStep::at(time(text), offset); };
        // From either field of a set the next set is due at one time, whether averages or instants.
        for (const auto &[have, seen] : {std::pair(u"29T01:30"_s, u"29T14:30"_s), {u"29T07:30"_s, u"29T21:23"_s}, {u"29T13:30"_s, u"30T02:43"_s}, {u"29T19:30"_s, u"30T10:46"_s}}) {
            const qint64 after = time(seen).secsTo(Updater::dueAfter(newest(have)));
            QVERIFY2(after >= 0 && after <= 4500, qPrintable(have));
        }
        QCOMPARE(Updater::dueAfter(newest(u"29T04:30"_s)), Updater::dueAfter(newest(u"29T01:30"_s)));
        QCOMPARE(Updater::dueAfter(newest(u"29T03:00"_s, 0)), Updater::dueAfter(newest(u"29T01:30"_s)));
        QCOMPARE(Updater::dueAfter(newest(u"29T21:00"_s, 0)), Updater::dueAfter(newest(u"29T19:30"_s)));
        const ModelStep have = newest(u"29T01:30"_s);
        const auto wait = [&](double hours) { return Updater::waitAfter(have, Updater::dueAfter(have).addMSecs(qint64(hours * 3'600'000))); };
        QVERIFY(wait(-1) == 3600 && wait(0.1) == 900 && wait(5) == 3600);
        QVERIFY2(wait(-0.001) == 60 && wait(-24 * 400) == 10'800 && wait(24 * 400) == 3600, "a wrong clock changes little");
        for (const auto &[failures, minutes] : {std::pair(1, 1), {2, 2}, {3, 4}, {4, 8}, {5, 15}, {6, 15}, {64, 15}, {100'000, 15}}) QCOMPARE(Updater::minutesAfter(failures), minutes);
    }

    /// Less than 1 GB would be left: nothing is downloaded, and it says why.
    void aNearlyFullDiskStopsTheDownloadFirst() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({stored(Species::Salt, folder.path(), {})});
        Updater updater(engine, nasa.feed());
        updater.room = [](const QString &) { return 1'100'000'000; };
        QVERIFY(!finish(updater.update()) && nasa.asked.empty() && engine.status()->contains(u"disk is nearly full"));
        updater.room = [](const QString &) { return 1'500'000'000; };
        QVERIFY(finish(updater.update()) && nasa.asked.size() == 240 && !engine.status());
    }

    /// Layers already here stay current behind the one on screen, and one begun is finished last. One not looked at for 30 days is left alone.
    void otherLayersStayCurrentAfterTheOneOnScreen() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        const auto salt = filled(Species::Salt, folder.path()), dust = filled(Species::Dust, folder.path());
        const auto rain = stored(Species::Rain, folder.path(), {-3, -2, 0}), vapor = filled(Species::Vapor, folder.path());
        vapor->markShown();
        QFile mark(vapor->folder + u"/last-shown"_s);
        QVERIFY(mark.open(QIODevice::ReadWrite) && mark.setFileTime(QDateTime::currentDateTime().addDays(-31), QFileDevice::FileModificationTime));
        Engine engine({salt, dust, rain, vapor});
        Updater updater(engine, nasa.feed());
        nasa.newest = 2;
        QStringList names;
        nasa.fault = [&](int, const QString &address) { names += first(address); return QByteArray(); };
        updater.keepsOtherLayers = false;
        QVERIFY(finish(updater.update()));
        QCOMPARE(names, QStringList(2, u"ssexttau"_s));
        updater.keepsOtherLayers = true;
        QVERIFY(finish(updater.update()));
        QCOMPARE(names.first(4), (QStringList{u"ssexttau"_s, u"ssexttau"_s, u"duexttau"_s, u"duexttau"_s}));
        QVERIFY2(names.sliced(4) == QStringList(names.size() - 4, u"prectot"_s) && rain->available().size() == 240, "chosen once, it goes on loading");
        QVERIFY(vapor->available().size() == 240 && engine[Species::Vapor].window()->newest.index == step.index);
        QVERIFY2(engine[Species::Dust].window()->newest == step.advanced(2) && dust->available().size() == 240, "older days go at once");
        QVERIFY2(engine.window()->newest == step && engine[Species::Salt].pending(), "the one on screen waits for the loop");
        // With trouble on the layer on screen, the others wait.
        nasa.newest = 4;
        names.clear();
        nasa.fault = [&](int, const QString &address) -> QByteArray { names += first(address); throw NetworkError(NetworkError::NoAnswer, u"timed out"_s); };
        QVERIFY(!finish(updater.update()));
        QCOMPARE(names, QStringList(2, u"ssexttau"_s));
    }

    /// Choosing a layer stops a quiet update of another one at once.
    void aChoiceComesBeforeTheOtherLayers() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({filled(Species::Salt, folder.path()), filled(Species::Dust, folder.path()), stored(Species::Rain, folder.path(), {})});
        Updater updater(engine, nasa.feed());
        nasa.newest = 100;
        int dust = 0, rainAfter = -1;
        bool isDone = false;
        nasa.fault = [&](int, const QString &address) {
            if (address.contains(u"duexttau") && ++dust == 10) { engine.setShow(Show::Rain); updater.checkNow(); }
            if (address.contains(u"prectot") && rainAfter < 0) rainAfter = dust;
            return QByteArray();
        };
        updater.rest = [&](double) { isDone = true; return anHour(); };
        updater.start();
        QTRY_VERIFY_WITH_TIMEOUT(isDone, 60'000);
        QVERIFY2(rainAfter >= 10 && rainAfter <= 16, qPrintable(u"rain started after %1 fields of dust"_s.arg(rainAfter)));
        QCOMPARE(engine.store(Species::Rain).available().size(), 240);
    }

    /// Taking turns loads the one on screen first, and one that fails does not hold up the rest.
    void takingTurnsLoadsEveryLayer() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        std::vector<std::shared_ptr<FieldStore>> stores;
        for (const Species s : species::all()) stores.push_back(stored(s, folder.path(), s == Species::Salt ? whole : range(-233, 0)));
        Engine engine(stores, Show::Turns);
        Updater updater(engine, nasa.feed());
        nasa.newest = 1;
        QStringList order;
        nasa.fault = [&](int, const QString &address) {
            const QString name = first(address);
            if (order.isEmpty() || order.last() != name) order += name;
            if (name == u"ocexttau") throw FeedError(FeedError::BadReply, u"500"_s);
            return QByteArray();
        };
        QVERIFY(!finish(updater.update()));
        QCOMPARE(order, (QStringList{u"ssexttau"_s, u"duexttau"_s, u"tqv"_s, u"ocexttau"_s, u"suexttau"_s, u"totexttau"_s, u"prectot"_s}));
        for (const Species s : species::all()) QCOMPARE(engine.store(s).missing({own(s, 1), {}}).empty(), s != Species::Carbon);
        QVERIFY(engine[Species::Carbon].problem && !engine[Species::Dust].problem);
    }

    /// What the menu can say about each layer.
    void saysHowFreshEachLayerIs() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({filled(Species::Salt, folder.path()), stored(Species::Dust, folder.path(), {-1, 0}), stored(Species::Rain, folder.path(), {}), filled(Species::Carbon, folder.path())});
        Updater updater(engine, nasa.feed());
        QDateTime clock = step.date().addSecs(8 * 3600);
        updater.now = [&] { return clock; };
        const auto state = [&](Species s) { return updater.freshness(s).state; };
        QCOMPARE(state(Species::Salt), u"Not checked yet"_s);
        QCOMPARE(state(Species::Dust), u"Partly downloaded"_s);
        QCOMPARE(state(Species::Rain), u"Not downloaded"_s);
        QStringList during;
        connect(&updater, &Updater::changed, [&] { during += state(Species::Salt); });
        nasa.newest = 1;
        QVERIFY(finish(updater.update()));
        QCOMPARE(during.first(), u"Loading, 239 of 240 fields"_s);
        QVERIFY(updater.freshness(Species::Salt) == (Freshness{step.advanced(1), 240, clock, {}, u"Up to date"_s}));
        QVERIFY(state(Species::Carbon) == u"Up to date" && updater.freshness(Species::Carbon).newest == step.advanced(1));
        updater.keepsOtherLayers = false;
        QCOMPARE(state(Species::Carbon), u"Not updated since it was last shown"_s);

        clock = clock.addDays(1);
        QCOMPARE(state(Species::Salt), u"NASA's next fields are late"_s);
        nasa.catalogFault = []() -> QByteArray { throw NetworkError(NetworkError::Insecure, u"bad date"_s); };
        finish(updater.update());
        QVERIFY(state(Species::Salt).contains(u"clock"));
        QVERIFY2(updater.freshness(Species::Salt).checked == clock.addDays(-1), "the last answer, not the last try");

        nasa.catalogFault = [] { return QByteArray(); };
        int naps = 0;
        updater.rest = [&](double) { ++naps; return anHour(); };
        updater.start();
        QTRY_VERIFY(naps > 0);
        QVERIFY(updater.freshness(Species::Salt).next == clock.addSecs(3600) && !updater.freshness(Species::Rain).next);
    }

    void saysItInWords() {
        const QDateTime noon = at(u"2026-12-15T12:00:00Z"_s);
        const Freshness current{step, 240, noon, noon.addSecs(3600), u"Up to date"_s}, late{step.advanced(-4), 240, noon.addSecs(60), noon.addSecs(900), u"NASA's next fields are late"_s};
        QLocale::setDefault(QLocale::c());
        const std::vector all{current, late}, unchecked{Freshness{step, 100, noon, {}, u"Loading"_s}};
        const auto words = Freshness::summary(all, QTimeZone::UTC);
        QCOMPARE(words->title, u"Data: NASA's next fields are late"_s);
        QCOMPARE(words->times, u"Checked at 12:00, next check at 12:15"_s);
        QVERIFY(!Freshness::summary({}) && !Freshness::summary(unchecked));
        // Before NASA has answered once, it follows the period after the title.
        const auto unanswered = Freshness::summary({Freshness{step, 240, {}, noon, u"No internet connection. Trying again soon"_s}}, QTimeZone::UTC);
        QCOMPARE(unanswered->times, u"Next check at 12:00"_s);
    }

    /// Salt and dust together, both empty: a field missing from one hides both, so the same times come first for each.
    void twoLayersLoadSideBySide() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        const auto salt = stored(Species::Salt, folder.path(), {}), dust = stored(Species::Dust, folder.path(), {});
        Engine engine({salt, dust}, Show::Together);
        Updater updater(engine, nasa.feed());
        qsizetype apart = 0;
        connect(&updater, &Updater::changed, [&] { apart = std::max(apart, std::abs(salt->available().size() - dust->available().size())); });
        QVERIFY(finish(updater.update()) && salt->available().size() == 240 && dust->available().size() == 240);
        QVERIFY2(apart <= NASAFeed::atOnce, qPrintable(u"one layer was %1 fields ahead"_s.arg(apart)));
        // One layer's trouble is its own.
        nasa.newest = 2;
        nasa.fault = [](int, const QString &address) { if (address.contains(u"duexttau")) throw NetworkError(NetworkError::NoAnswer, u"timed out"_s); return QByteArray(); };
        QVERIFY(!finish(updater.update()));
        QVERIFY(!engine[Species::Salt].problem && engine[Species::Dust].problem && salt->available().contains(step.advanced(2)));
    }

    /// The reply about a forecast lands just after another layer was chosen, whose forecast it says nothing about.
    void wordsAboutAForecastStayWithTheirLayer() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({filled(Species::Salt, folder.path()), filled(Species::Vapor, folder.path())}, Show::Salt, true);
        Updater updater(engine, nasa.feed());
        nasa.catalogFault = [&] { if (nasa.pages == 5) engine.setShow(Show::Vapor); return QByteArray(); };
        finish(updater.update());
        QVERIFY(nasa.pages >= 5 && !engine.forecastStatus);
    }

    /// Turned off partway, the forecast stops loading.
    void turningTheForecastOffStopsItsDownload() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({filled(Species::Salt, folder.path())}, Show::Salt, true);
        nasa.runs = {ForecastRun::dayOf(step)};
        nasa.fault = [&](int, const QString &) { if (nasa.asked.size() == 8) engine.setIncludesForecast(false); return QByteArray(); };
        Updater updater(engine, nasa.feed());
        finish(updater.update());
        QVERIFY(nasa.asked.size() <= 8 + NASAFeed::atOnce);
    }

    /// A layer removed while others were being updated must not come back.
    void aRemovedLayerIsNotDownloadedAgain() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({filled(Species::Salt, folder.path()), filled(Species::Dust, folder.path()), filled(Species::Rain, folder.path())});
        nasa.newest = 1;
        int rain = 0;
        nasa.fault = [&](int, const QString &address) {
            if (address.contains(u"duexttau")) engine.remove(Species::Rain);
            if (address.contains(u"prectot")) ++rain;
            return QByteArray();
        };
        Updater updater(engine, nasa.feed());
        finish(updater.update());
        QVERIFY(rain == 0 && engine.store(Species::Rain).available().isEmpty());
    }

    /// Brown carbon left the analysis series on December 31, 2026. The combined series has it, and a forecast after the analysis.
    void carbonComesFromTheCombinedSeriesOnlyWhereItIsTheAnalysis() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        const auto store = stored(Species::Carbon, folder.path(), range(-239, -3));
        const auto newest = [&] { return *std::max_element(store->available().begin(), store->available().end()); };
        nasa.lacks = u"brexttau"_s;
        QStringList asked;
        // The newest time in the combined series is still a forecast.
        int stale = 0;
        nasa.fault = [&](int k, const QString &address) {
            asked += address;
            return address.contains(u"/seamless/") && k == stale ? FakeNASA::field({u"ocexttau"_s, u"bcexttau"_s, u"brexttau"_s}, step.advanced(k), 0.2f) : QByteArray();
        };
        Engine engine({store}, Show::Carbon);
        Updater updater(engine, nasa.feed());
        QVERIFY(!finish(updater.update()));
        QVERIFY(newest() == step.advanced(-1) && store->available().size() == 239);
        for (const QString &address : asked) QVERIFY(address.contains(u"/seamless/") == address.contains(u"brexttau") && (address.contains(u"/seamless/") || address.contains(u"/assim/")));
        // Once it is the analysis, it is taken.
        stale = 99;
        QVERIFY(finish(updater.update()) && newest() == step);
        // And the analysis series is used again when it is whole.
        nasa.lacks.clear();
        nasa.newest = 1;
        asked.clear();
        QVERIFY(finish(updater.update()));
        QVERIFY(newest() == step.advanced(1) && asked.size() == 1 && asked[0].contains(u"/assim/"));
    }

    void aChoiceComesBeforeWhatLoadsBehind_data() {
        QTest::addColumn<int>("before");
        QTest::newRow("behind another") << int(Show::Vapor);
        QTest::newRow("on screen") << int(Show::Salt);
    }
    /// The layers just chosen never wait for others, whether the choice comes while one of them loads on screen or behind another.
    void aChoiceComesBeforeWhatLoadsBehind() {
        QFETCH(const int, before);
        const QTemporaryDir folder;
        FakeNASA nasa;
        // Rain has more than dust, so among the others it would come first.
        const std::map<Species, int> begun{{Species::Vapor, 239}, {Species::Salt, 150}, {Species::Rain, 100}, {Species::Dust, 10}};
        std::vector<std::shared_ptr<FieldStore>> stores;
        for (const Species s : species::all()) stores.push_back(stored(s, folder.path(), begun.contains(s) ? range(-begun.at(s), 0) : std::vector<int>()));
        Engine engine(stores, Show(before));
        Updater updater(engine, nasa.feed());
        QStringList order;
        nasa.fault = [&](int, const QString &address) {
            const QString name = first(address);
            if (!order.contains(name)) order += name;
            if (name == u"ssexttau" && engine.show() == Show(before)) { engine.setShow(Show::Together); updater.checkNow(); }
            return QByteArray();
        };
        updater.rest = [](double) { return anHour(); };
        updater.start();
        QTRY_VERIFY_WITH_TIMEOUT(engine[Species::Rain].isReady(), 60'000);
        QCOMPARE(order.first(3), (QStringList{u"ssexttau"_s, u"duexttau"_s, u"prectot"_s}));
    }

    /// Chosen and left before its first field, it still loads. Removed while it loads, it stays away.
    void aLayerLeftEarlyLoadsAndARemovedOneStops() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        const auto rain = stored(Species::Rain, folder.path(), {});
        rain->markShown();
        Engine engine({filled(Species::Salt, folder.path()), rain, stored(Species::Dust, folder.path(), {})});
        Updater updater(engine, nasa.feed());
        bool isRemoved = false;
        const auto remove = [&]() -> Task<void> {
            co_await updater.stop(Species::Rain);
            engine.remove(Species::Rain);
            isRemoved = true;
        };
        Task<void> removal;
        nasa.fault = [&](int, const QString &address) {
            if (address.contains(u"prectot") && nasa.asked.size() == 40) removal = remove();
            return QByteArray();
        };
        updater.rest = [](double) { return anHour(); };
        updater.start();
        QTRY_VERIFY_WITH_TIMEOUT(isRemoved, 30'000);
        QTest::qWait(300);
        QCOMPARE(engine.store(Species::Rain).available().size(), 0);
        QVERIFY2(nasa.asked.size() >= 40 && nasa.asked.size() < 60, qPrintable(QString::number(nasa.asked.size())));
    }

    /// A long download behind it does not hold up the next check of the layer on screen, and goes on right after it.
    void loadingBehindStopsWhenACheckIsDue() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        const auto dust = stored(Species::Dust, folder.path(), {0});
        Engine engine({filled(Species::Salt, folder.path()), dust});
        Updater updater(engine, nasa.feed());
        QDateTime clock = step.date().addSecs(3600);
        std::vector<std::pair<double, qsizetype>> rests;
        updater.now = [&] { return clock; };
        nasa.fault = [&](int, const QString &) { clock = clock.addSecs(600); return QByteArray(); };
        updater.rest = [&](double seconds) {
            rests.emplace_back(seconds, dust->available().size());
            return sleepFor(seconds > 0 ? 3600 : 0);
        };
        updater.start();
        QTRY_VERIFY_WITH_TIMEOUT(!rests.empty() && rests.back().first > 0, 60'000);
        // Cut short many times, each time checked again at once, and only idle when all is here. The last cut may come with the last field.
        QVERIFY(rests.size() > 3 && rests.back().first >= 60 && rests.back().second == 240);
        for (size_t i = 0; i + 1 < rests.size(); ++i) {
            QVERIFY(rests[i].first == 0 && (i + 2 >= rests.size() || rests[i].second < 240));
            QVERIFY2(rests[i].second < rests[i + 1].second || rests[i + 1].second == 240, "each pass gets somewhere");
        }
    }

    /// Gone in the middle of a download, it leaves nothing behind that could still run.
    void stopsWithTheProgram() {
        const QTemporaryDir folder;
        FakeNASA nasa;
        Engine engine({stored(Species::Salt, folder.path(), {})});
        {
            Updater updater(engine, nasa.feed());
            updater.start();
            QTRY_VERIFY(nasa.asked.size() > 20);
            updater.checkNow();
        }
        const size_t asked = nasa.asked.size();
        QTest::qWait(50);
        QCOMPARE(nasa.asked.size(), asked);
    }

    void theReasonOnScreenMatchesTheProblem() {
        const auto reason = [](const auto &error) { return Updater::reason(std::make_exception_ptr(error)); };
        QVERIFY(reason(FeedError(FeedError::BadReply, u"x"_s)).contains(u"no usable data"));
        QVERIFY(reason(NetworkError(NetworkError::NoAnswer, u"x"_s)).contains(u"not answering"));
        QVERIFY(reason(NetworkError(NetworkError::Offline, u"x"_s)).contains(u"No internet"));
        QVERIFY(reason(NetworkError(NetworkError::Insecure, u"x"_s)).contains(u"sign-in page"));
        QVERIFY(reason(NetworkError(NetworkError::Metered, u"x"_s)).contains(u"metered"));
        QVERIFY(reason(SaveError("x", false)).contains(u"could not be saved"));
        QVERIFY(reason(SaveError("x", true)).contains(u"disk is nearly full"));
    }
};
QTEST_GUILESS_MAIN(DataUpdater)
#include "data_updater.moc"
