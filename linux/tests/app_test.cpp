// The program's own parts: settings, commands, the socket, what the desktop tells, and the words about downloads.
#include "App.h"
#include "FieldStore.h"
#include <QCryptographicHash>
#include <QLockFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QProcess>
#include <QSemaphore>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QThread>
#include <QtTest>
#include <sys/stat.h>

static const ModelStep newest = *ModelStep::at(QDateTime::fromString("2026-12-31T13:30:00Z", Qt::ISODate));

/// Config and data folders with nothing in them, until the end of a test. QSettings would also remember what other tests could not save.
struct Fresh {
    const QByteArray config = qgetenv("XDG_CONFIG_HOME"), data = qgetenv("XDG_DATA_HOME");
    QTemporaryDir root;
    Fresh() {
        for (const char *name : {"CONFIG", "DATA"}) {
            QDir(root.path()).mkdir(name);
            qputenv(("XDG_" + QByteArray(name) + "_HOME").constData(), root.filePath(name).toUtf8());
        }
    }
    ~Fresh() { qputenv("XDG_CONFIG_HOME", config); qputenv("XDG_DATA_HOME", data); }
};

class AppTest : public QObject {
    Q_OBJECT
    QTemporaryDir home;

    /// This many of the 240 fields. The files are empty but have the right size.
    static void fill(Species s, int count) {
        QDir().mkpath(FieldStore::defaultFolder(s));
        const ModelStep last{newest.index, species::timeOffset(s)};
        for (int i = 0; i < count; i++) {
            QFile file(FieldStore::defaultFolder(s) + "/" + last.advanced(-i).fileName());
            QVERIFY(file.open(QFile::WriteOnly) && file.resize(FieldStore::fileSize));
        }
    }
    static QJsonArray windows(std::initializer_list<QRect> all, int workspace = 1) {
        QJsonArray list;
        for (const QRect &r : all) list << QJsonObject{{"mapped", true}, {"hidden", false}, {"at", QJsonArray{r.x(), r.y()}}, {"size", QJsonArray{r.width(), r.height()}}, {"workspace", QJsonObject{{"id", workspace}}}};
        return list;
    }
    static QByteArray bytes(const QJsonArray &a) { return QJsonDocument(a).toJson(); }

private slots:
    void initTestCase() {
        for (const char *name : {"CONFIG_HOME", "DATA_HOME", "RUNTIME_DIR"}) {
            const QString folder = home.filePath(name);
            QDir().mkpath(folder);
            QFile::setPermissions(folder, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
            qputenv(("XDG_" + QByteArray(name)).constData(), folder.toUtf8());
        }
        for (const char *name : {"HYPRLAND_INSTANCE_SIGNATURE", "SWAYSOCK"}) qunsetenv(name);
    }

    void settingsAreKept() {
        const QString file = home.filePath("kept.conf");
        const std::vector<Place> own{{"Saint-Jérôme, \"QC\"", 45.78, -74}};
        {
            Settings s(file);
            QVERIFY(s.show == Show::Salt && s.secondsPerDay == 8 && s.showBorders && s.showHomeValue && s.arrangement.chart == ChartSubject::Home && !s.showEvents && !s.turnsGlobe && !s.margins);
            s.show = Show::SulfateNitrate;
            s.theme = ThemeChoice::Match;
            s.colors = Palette::ByLayer;
            s.from = Tilt::Antarctic;
            s.turnsGlobe = false;
            s.margins = QMargins(4, 1, 2, 3);
            s.arrangement = {{Panel::Chart, Panel::Legend}, {Row::Middle}, TextSize::Large, GlobeSize::Medium};
            s.cities = CityDensity::Most;
            s.showHomeValue = false;
            s.arrangement.chart = ChartSubject::Global;
            s.ownCities = own;
            s.save();
        }
        Settings s(file);
        QVERIFY(s.show == Show::SulfateNitrate && s.theme == ThemeChoice::Match && s.from == Tilt::Antarctic && s.turnsGlobe == false && s.margins == QMargins(4, 1, 2, 3));
        QVERIFY(s.arrangement == Arrangement({Panel::Chart, Panel::Legend}, {Row::Middle}, TextSize::Large, GlobeSize::Medium, ChartSubject::Global) && s.ownCities == own && !s.showHomeValue);
        QVERIFY(s.cities == CityDensity::Most);
        QVERIFY(s.look(true).theme == Theme::Day && s.look(false).theme == Theme::Night);
    }

    void dayAndNightIsKept() {
        const QString file = home.filePath("daylight.conf");
        const auto stored = [&] { return QSettings(file, QSettings::IniFormat).value("daylight").toString(); };
        { QVERIFY(Settings(file).daylight == Daylight::Off); }
        QCOMPARE(stored(), "off");
        for (const auto &[one, word] : {std::pair{Daylight::Shown, "shown"}, {Daylight::Now, "now"}, {Daylight::Off, "off"}}) {
            Settings s(file);
            s.daylight = one;
            QVERIFY(s.save());
            QCOMPARE(stored(), word);
            QVERIFY(Settings(file).daylight == one);
        }
        QSettings(file, QSettings::IniFormat).setValue("daylight", "noon");
        QVERIFY(Settings(file).daylight == Daylight::Off);

        App app;
        const auto run = [&](const QString &line) { return app.run(line.split(' ', Qt::SkipEmptyParts)); };
        const auto now = [&] { return QJsonDocument::fromJson(run("status --json").text.toUtf8())["daylight"].toString(); };
        QVERIFY(run("theme night").ok && run("daylight shown").ok && now() == "shown" && Settings().daylight == Daylight::Shown);
        QCOMPARE(run("speed fast").text, "");
        QCOMPARE(run("daylight shown").text, "Not drawn at the Fast speed");
        // A pause at the Fast speed does not turn the day on.
        QVERIFY(run("pause").ok);
        QCOMPARE(run("daylight shown").text, "Not drawn at the Fast speed");
        QVERIFY(run("resume").ok);
        QVERIFY(run("daylight now").text.isEmpty() && now() == "now");
        QVERIFY(run("theme day").ok && run("daylight now").text.contains("Day theme"));
        QVERIFY(!run("daylight noon").ok && !run("daylight").ok && !run("daylight now please").ok && now() == "now");
        QVERIFY(run("daylight off").ok && run("theme night").ok && run("speed normal").ok && now() == "off");
    }

    void aBrokenSettingFallsBack() {
        const QString path = home.filePath("broken.conf");
        QFile file(path);
        QVERIFY(file.open(QFile::WriteOnly));
        file.write("[General]\nshow=cheese\ntheme=\nsecondsPerDay=-3\nmargins=1 2\n");
        file.close();
        Settings s(path);
        QVERIFY(s.show == Show::Salt && s.theme == ThemeChoice::Night && s.secondsPerDay == 8 && !s.margins);
    }

    void framesFollowTheMac() {
        QCOMPARE(Wallpaper::framesPerSecond(144, false, false, false), 144);
        QCOMPARE(Wallpaper::framesPerSecond(119.88, false, false, false), 119.88);
        QCOMPARE(Wallpaper::framesPerSecond(144, false, true, false), 60);
        QCOMPARE(Wallpaper::framesPerSecond(75, false, false, false), 60);
        QCOMPARE(Wallpaper::framesPerSecond(144, true, false, false), 30);
        QCOMPARE(Wallpaper::framesPerSecond(144, false, false, true), 30);
        QCOMPARE(Wallpaper::framesPerSecond(60, true, true, true), 15);
    }

    void hyprlandTellsWhatIsCovered() {
        // A 2880x1800 screen at 1.5 is 1920x1200, with a 26 pixel bar, to the right of a turned 1080p one.
        const QJsonArray monitors{
            QJsonObject{{"name", "eDP-1"}, {"x", 1080}, {"y", 0}, {"width", 2880}, {"height", 1800}, {"scale", 1.5}, {"transform", 0}, {"reserved", QJsonArray{0, 26, 0, 0}},
                        {"activeWorkspace", QJsonObject{{"id", 1}}}, {"specialWorkspace", QJsonObject{{"id", 0}}}},
            QJsonObject{{"name", "DP-2"}, {"x", 0}, {"y", 0}, {"width", 1920}, {"height", 1080}, {"scale", 1}, {"transform", 1}, {"reserved", QJsonArray{0, 0, 0, 40}},
                        {"activeWorkspace", QJsonObject{{"id", 2}}}, {"specialWorkspace", QJsonObject{{"id", -99}}}}};
        const auto facts = [&](const QJsonArray &w) { return hyprlandFacts(bytes(monitors), bytes(w)); };
        QVERIFY(!facts({})["eDP-1"].isCovered);
        QCOMPARE(facts({})["eDP-1"].reserved, QMargins(0, 26, 0, 0));
        QCOMPARE(facts({})["DP-2"].reserved, QMargins(0, 0, 0, 40));
        // Two tiles with Omarchy's gaps.
        const auto tiles = windows({{1092, 38, 941, 1150}, {2047, 38, 941, 1150}});
        QVERIFY(facts(tiles)["eDP-1"].isCovered && !facts(tiles)["DP-2"].isCovered);
        QVERIFY(!facts(windows({{1092, 38, 941, 1150}}))["eDP-1"].isCovered);
        // The same tiles on a workspace that is not shown, and hidden ones.
        QVERIFY(!facts(windows({{1092, 38, 1896, 1150}}, 7))["eDP-1"].isCovered);
        QJsonArray hidden = windows({{1092, 38, 1896, 1150}});
        QJsonObject one = hidden[0].toObject();
        one["hidden"] = true;
        QVERIFY(!facts({one})["eDP-1"].isCovered);
        // A turned screen is 1080 wide and 1920 tall, here under a special workspace.
        QVERIFY(facts(windows({{12, 12, 1056, 1856}}, -99))["DP-2"].isCovered);
        QVERIFY(hyprlandFacts("nonsense", "").isEmpty());
    }

    void swayTellsTheFreeArea() {
        const auto facts = swayFacts(R"([{"name":"HEADLESS-1","rect":{"x":100,"y":0,"width":1800,"height":1000}}])",
                                     R"([{"output":"HEADLESS-1","visible":false,"rect":{"x":0,"y":0,"width":1,"height":1}},{"output":"HEADLESS-1","visible":true,"rect":{"x":100,"y":30,"width":1800,"height":920}}])");
        QCOMPARE(facts["HEADLESS-1"].reserved, QMargins(0, 30, 0, 50));
        QVERIFY(!facts["HEADLESS-1"].isCovered);
    }

    void hyprlandEventsAreHeard() {
        QDir().mkpath(home.filePath("RUNTIME_DIR/hypr/test"));
        QLocalServer commands, events;
        bool isFull = false;
        connect(&commands, &QLocalServer::newConnection, [&] {
            QLocalSocket *socket = commands.nextPendingConnection();
            connect(socket, &QLocalSocket::readyRead, socket, [&, socket] {
                socket->write(socket->readAll() == "j/monitors" ? QByteArray(R"([{"name":"DP-1","x":0,"y":0,"width":1000,"height":1000,"scale":1,"reserved":[0,10,0,0],"activeWorkspace":{"id":1}}])")
                                                                : isFull ? bytes(windows({{0, 0, 1000, 1000}})) : "[]");
                socket->disconnectFromServer();
            });
        });
        QVERIFY(commands.listen(home.filePath("RUNTIME_DIR/hypr/test/.socket.sock")) && events.listen(home.filePath("RUNTIME_DIR/hypr/test/.socket2.sock")));
        qputenv("HYPRLAND_INSTANCE_SIGNATURE", "test");
        // The compositor here is on this same thread, which can only answer a question that nothing waits for.
        Desktop *desktop = new Desktop(this);
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");
        QTRY_COMPARE(desktop->facts("DP-1").reserved, QMargins(0, 10, 0, 0));
        QVERIFY(!desktop->facts("DP-1").isCovered);
        QTRY_VERIFY(events.hasPendingConnections());
        QLocalSocket *told = events.nextPendingConnection();
        QSignalSpy changed(desktop, &Desktop::changed);
        isFull = true;
        told->write("activewindow>>kitty,nvim\n");
        QTest::qWait(300);
        QCOMPARE(changed.count(), 0);
        told->write("openwindow>>80,1,kitty,kitty\nfullscreen>>1\n");
        QTRY_VERIFY(desktop->facts("DP-1").isCovered);
        delete desktop;
    }

    void sizesFollowFromTheData() {
        QCOMPARE(LayerState::downloadBytes(Species::Salt), 240LL * (721 * 1152 * 4 + (721 + 1152) * 8));
        QStringList sizes;
        for (Species s : species::all()) sizes << LayerState::size(LayerState::downloadBytes(s));
        QCOMPARE(sizes, QStringList({"800 MB", "800 MB", "800 MB", "2.4 GB", "1.6 GB", "800 MB", "800 MB"}));
        QVERIFY(LayerState::size(FieldStore::fileSize * 240) == "400 MB" && LayerState::size(3'300'000) == "5 MB" && LayerState::size(10) == "1 MB");
    }

    void oneHomeAtMost() {
        const auto home = places::adding({"Murray", 40.67, -111.89, true}, {{"Millcreek", 40.69, -111.88}});
        const auto moved = places::adding({"Sandy", 40.56, -111.86, true}, home);
        QVERIFY(moved == (std::vector<Place>{{"Millcreek", 40.69, -111.88}, {"Murray", 40.67, -111.89}, {"Sandy", 40.56, -111.86, true}}));
        QVERIFY(places::adding({"Sandy", 40.57, -111.85}, moved).back().isHome);   // put in again, it is still home
        const QVariantList two{QVariantMap{{"name", "A"}, {"latitude", 1.0}, {"longitude", 1.0}, {"home", true}},
                               QVariantMap{{"name", "B"}, {"latitude", 1.0}, {"longitude", 1.0}, {"home", true}}};
        const auto read = places::read(two);
        QVERIFY(read.size() == 2 && read[0].isHome && !read[1].isHome);
        QCOMPARE(places::read(places::saved(moved)), moved);
    }

    /// An exact half rounds to the even digit, as on the Mac.
    void halvesRoundAsOnTheMac() {
        QCOMPARE(species::fixed(0.625, 2), "0.62");
        QCOMPARE(species::fixed(83.25, 1), "83.2");
        QCOMPARE(species::fixed(0.5625, 3), "0.562");
    }

    void homeIsChosenByCommand() {
        App app;
        const auto run = [&](const QStringList &words) { return app.run(words); };
        const auto now = [&](const char *key) { return QJsonDocument::fromJson(run({"status", "--json"}).text.toUtf8())[key]; };
        for (const QString name : {"Here", "Millcreek", "There"}) run({"city", "remove", name});
        QVERIFY(run({"from", "south"}).ok && run({"cities", "standard"}).ok);
        QVERIFY(!run({"cities", "own"}).ok && !run({"home", "Millcreek"}).ok && !run({"home"}).ok && !run({"home", "set", "Millcreek"}).ok);
        const Reply added = run({"city", "add", "Millcreek", "40.69", "-111.88"});
        QVERIFY2(added.ok && added.text.contains("from north") && now("from") == "south", qPrintable(added.text));
        const Reply home = run({"home", "Millcreek"});
        QVERIFY2(home.ok && home.text.contains("from the north") && now("from") == "north", qPrintable(home.text));
        QVERIFY(run({"city", "list"}).text.endsWith("(home)"));
        // Added again under its name it may have moved, and the view goes with it.
        QVERIFY(run({"city", "add", "Millcreek", "-33.9", "18.4"}).text.contains("from the south") && run({"city", "add", "Millcreek", "40.69", "-111.88"}).text.contains("from the north"));
        QVERIFY(run({"home", "set", "There", "-33.9,", "18.4"}).text.contains("from the south") && now("from") == "south");
        QCOMPARE(run({"city", "list"}).text, "Millcreek  40.69, -111.88\nThere  -33.9, 18.4  (home)");
        QVERIFY(run({"home", "off"}).ok && !run({"city", "list"}).text.contains("(home)"));
        QVERIFY(run({"cities", "own"}).ok && now("cities") == "own");
        QVERIFY(run({"city", "remove", "Millcreek"}).ok && now("cities") == "own" && run({"city", "remove", "There"}).ok && now("cities") == "standard");
    }

    void theGlobeFliesByCommand() {
        App app;
        const auto run = [&](const QStringList &words) { return app.run(words); };
        const auto now = [&](const char *key) { return QJsonDocument::fromJson(run({"status", "--json"}).text.toUtf8())[key]; };
        const auto isListed = [] { return Settings().unavailable.contains("home"); };
        QVERIFY(run({"home", "off"}).ok && isListed() && !run({"fly", "home"}).ok && !run({"fly"}).ok && !run({"fly", "Ogden"}).ok && run({"fly", "back"}).ok && !now("flying").toBool());
        QVERIFY(run({"home", "set", "Millcreek", "40.69", "-111.88"}).ok && run({"city", "add", "Ogden", "41.22", "-111.97"}).ok && !isListed());
        QVERIFY(run({"fly", "home"}).ok && now("flying").toBool());
        QVERIFY2(run({"fly", "Millcreek"}).ok && !now("flying").toBool(), "chosen again, it goes back");
        QVERIFY(run({"fly", "Ogden"}).ok && now("flying").toBool() && run({"fly", "back"}).ok && !now("flying").toBool());
        QVERIFY(!run({"fly", "home", "now"}).ok);
        // A city that was moved or removed is no place to be. One that is no longer the home is.
        QVERIFY(run({"fly", "home"}).ok && run({"home", "off"}).ok && now("flying").toBool());
        QVERIFY(run({"city", "add", "Millcreek", "40.7", "-111.9"}).ok && !now("flying").toBool());
        QVERIFY(run({"fly", "Ogden"}).ok && run({"city", "remove", "Ogden"}).ok && !now("flying").toBool());
        QVERIFY(!run({"status", "--json"}).text.contains("Millcreek"));
        QVERIFY(run({"home-value", "off"}).ok && !now("homeValue").toBool() && run({"home-value", "toggle"}).ok && now("homeValue").toBool() && !run({"home-value"}).ok);
        QVERIFY(run({"chart", "global"}).ok && now("chart") == "global" && !run({"chart", "both"}).ok && run({"panels", "reset"}).ok && now("chart") == "home");
        QVERIFY(run({"city", "remove", "Millcreek"}).ok);
    }

    void commandsAreObeyed() {
        fill(Species::Salt, 240);
        fill(Species::Vapor, 240);
        fill(Species::Dust, 60);
        fill(Species::Rain, 237);
        App app;
        const auto run = [&](const QString &line) { return app.run(line.split(' ', Qt::SkipEmptyParts)); };
        const auto now = [&](const char *key) { return QJsonDocument::fromJson(run("status --json").text.toUtf8())[key]; };
        QCOMPARE(now("layer").toString(), "salt");
        QCOMPARE(now("layers")["salt"]["state"].toString(), "Downloaded up to 31 Dec, 400 MB on disk");
        QCOMPARE(now("layers")["dust"]["state"].toString(), "Partly downloaded, 60 of 240 fields, about 600 MB to go");
        QCOMPARE(now("layers")["carbon"]["state"].toString(), "Not downloaded yet, about 2.4 GB");
        QCOMPARE(now("layers")["together"]["state"].toString(), "Partly downloaded, 300 of 480 fields, about 600 MB to go");
        QVERIFY2(run("status").text.startsWith("Sea salt\n1 Dec to 31 Dec 2026 12:00"), qPrintable(run("status").text));

        // Next passes what is not here.
        QStringList seen;
        for (int i = 0; i < 4; i++) { QVERIFY(run("next").ok); seen << now("layer").toString(); }
        QCOMPARE(seen, QStringList({"vapor", "rain", "salt", "vapor"}));

        QVERIFY(run("layer sulfate-nitrate").ok && now("layer") == "sulfate-nitrate");
        QVERIFY(!run("layer cheese").ok && run("layer").text.contains("turns") && now("layer") == "sulfate-nitrate");
        QVERIFY(run("theme day").ok && now("theme") == "day" && run("colors by-layer").ok && now("colors") == "byLayer" && run("colors neon").ok && run("globe dark").ok && run("from north").ok);
        QVERIFY(now("colors") == "neon" && now("globe") == "dark" && now("from") == "north");
        QVERIFY(run("speed fast").ok && now("secondsPerDay") == 2 && !run("speed 9").ok);
        QVERIFY(run("places off").ok && run("borders off").ok && run("panels toggle").ok && run("forecast on").ok && !now("places").toBool() && !now("borders").toBool() && !now("panels").toBool() && now("forecast").toBool());
        QVERIFY(!run("places maybe").ok && !run("places").ok);
        QVERIFY(run("pause").ok && now("paused").toBool() && run("status").text.startsWith("Paused: ") && run("pause toggle").ok && !now("paused").toBool() && run("pause").ok && run("resume").ok && !now("paused").toBool());
        QVERIFY(run("turn off").ok && !now("turnsGlobe").toBool() && run("turn auto").ok && now("turnsGlobe").toBool());
        QVERIFY(run("margins 30 0 10 5").ok && !run("margins 30").ok && !run("margins a b c d").ok && run("margins auto").ok);
        QVERIFY(run("panel legend off").ok && run("panel chart toggle").ok && run("swap middle").ok && run("swap top on").ok && !run("panel legend").ok && !run("panel lid off").ok && !run("swap left").ok);
        QCOMPARE(now("hiddenPanels").toArray(), QJsonArray({"legend", "chart"}));
        QCOMPARE(now("swappedPanels").toArray(), QJsonArray({"top", "middle"}));
        QVERIFY(run("swap middle").ok && now("swappedPanels").toArray().size() == 1 && run("panels reset").ok && now("hiddenPanels").toArray().isEmpty() && now("swappedPanels").toArray().isEmpty());
        QVERIFY(app.run({"city", "add", "Salt Lake City", "40.76", "-111.89"}).ok && app.run({"city", "add", "Salt Lake City", "40.8,", "-111.9"}).ok && now("places").toBool());
        QCOMPARE(run("city list").text, "Salt Lake City  40.8, -111.9");
        QVERIFY(!run("city add Millcreek").ok && !run("city add Nowhere 91 0").ok && !run("city remove Nowhere").ok && !run("city").ok);
        QVERIFY(app.run({"city", "remove", "Salt Lake City"}).ok && run("city list").text == "No cities of your own" && run("city add Here 1 2").ok);
        QVERIFY(app.run({"city", "add", "There", "40°41′24″ N, 111°52′48″ W"}).ok && app.run({"city", "remove", "There"}).ok);
        QVERIFY(run("text large").ok && run("globe-size medium").ok && run("cities most").ok && run("places off").ok && run("cities few").ok);
        QVERIFY(now("textSize") == "large" && now("globeSize") == "medium" && now("cities") == "few" && now("places").toBool());
        QVERIFY(!run("text huge").ok && !run("globe-size").ok && !run("cities all").ok);
        QVERIFY(run("panels reset").ok && now("textSize") == "standard" && now("globeSize") == "full" && now("cities") == "few");
        QVERIFY(run("first-day").ok && run("newest-day").ok && run("check").ok);
        QVERIFY(!run("").ok && !run("dance").ok && run("dance").text.contains("first-day") && run("help").ok);

        // The next start finds the same.
        Settings again;
        QVERIFY(again.show == Show::SulfateNitrate && again.theme == ThemeChoice::Day && again.secondsPerDay == 2 && again.showPlaces && again.ownCities.size() == 1 && again.includeForecast);
    }

    void theProgramSaysItsVersion() {
        QProcess program;
        program.start(PROGRAM, {"--version"});
        QVERIFY(program.waitForFinished() && program.exitCode() == 0);
        QCOMPARE(program.readAllStandardOutput(), QByteArray("0.1.0\n"));
    }

    void onlyWhatIsNotInUseIsRemoved() {
        App app;
        QVERIFY(app.run({"layer", "salt"}).ok);
        QVERIFY(!app.run({"remove", "salt"}).ok && !app.run({"remove", "carbon"}).ok && !app.run({"remove"}).ok);
        const Reply reply = app.run({"remove", "dust"});
        QVERIFY2(reply.ok && reply.text.startsWith("Removed 100 MB") && reply.text.contains("about 800 MB"), qPrintable(reply.text));
        QTRY_VERIFY(QDir(FieldStore::defaultFolder(Species::Dust)).isEmpty());
        QCOMPARE(QDir(FieldStore::defaultFolder(Species::Salt)).count(), 242u);
    }

    /// Every entry of the Omarchy menu is a command that works, and its mark says so afterwards.
    void theOmarchyMenuMatches() {
        QFile file(SOURCE "/omarchy/menu.jsonc");
        QVERIFY(file.open(QFile::ReadOnly));
        const auto menu = QJsonDocument::fromJson("{" + file.readAll().trimmed().chopped(1) + "}").object();
        QVERIFY(menu.size() > 40);
        App app;
        QVERIFY(app.run({"home", "set", "Here", "40", "-111"}).ok);   // for Only Yours and Fly Home
        int actions = 0, marks = 0;
        for (auto row = menu.begin(); row != menu.end(); ++row) {
            QVERIFY2(row.key().startsWith("appearance.background.geos"), qPrintable(row.key()));
            QStringList words = row.value().toObject()["action"].toString().split(' ');
            if (words.takeFirst() != "geos-visualization-background" || words == QStringList{"quit"}) continue;
            if (words[0] == "swap" || words[0] == "panels") QVERIFY(app.run({"panels", "reset"}).ok);
            if (words == QStringList{"next"}) QVERIFY(app.run({"layer", "salt"}).ok);
            if (words.last() == "toggle" && words.first() != "pause") { words.last() = "off"; QVERIFY(app.run(words).ok); words.last() = "toggle"; }
            QVERIFY2(app.run(words).ok, qPrintable(row.key()));
            actions++;
            const QString mark = row.value().toObject()["checked"].toString();
            if (!mark.isEmpty()) QVERIFY2(QProcess::execute("bash", {"-c", mark}) == 0 && ++marks, qPrintable(row.key()));
            if (words[0] == "layer") {
                const auto show = show::named(words[1]);
                QVERIFY(show);
                QCOMPARE(row.value().toObject()["label"].toString().toLower(), show::name(*show).toLower());
            }
        }
        QVERIFY(actions > 35 && marks > 30);
    }

    void aBusyCompositorStallsNothing() {
        QDir().mkpath(home.filePath("RUNTIME_DIR/hypr/busy"));
        QLocalServer commands, events;   // answers nothing
        QVERIFY(commands.listen(home.filePath("RUNTIME_DIR/hypr/busy/.socket.sock")) && events.listen(home.filePath("RUNTIME_DIR/hypr/busy/.socket2.sock")));
        qputenv("HYPRLAND_INSTANCE_SIGNATURE", "busy");
        Desktop desktop;
        qunsetenv("HYPRLAND_INSTANCE_SIGNATURE");
        QElapsedTimer since;
        since.start();
        qint64 longest = 0;
        QTimer tick;
        connect(&tick, &QTimer::timeout, [&] { longest = std::max(longest, since.restart()); });
        tick.start(10);
        QTest::qWait(700);
        QVERIFY2(longest < 150, qPrintable(QString::number(longest)));
    }

    void aDamagedSettingIsNotWrittenOver() {
        const QString path = home.filePath("damaged.conf");
        const auto write = [&](const QByteArray &text) { QFile file(path); QVERIFY(file.open(QFile::WriteOnly)); file.write(text); };
        const auto stored = [&](const char *key) { return QSettings(path, QSettings::IniFormat).value(key).toString(); };
        write("[General]\nownCities=\"[{broken\"\nshowEvents=yes please\nincludeForecast=1x\nturnsGlobe=maybe\n");
        {
            Settings s(path);
            QVERIFY(s.ownCities.empty() && !s.showEvents && !s.includeForecast && !s.turnsGlobe);
            QCOMPARE(stored("ownCities"), "[{broken");
            s.theme = ThemeChoice::Day;
            QVERIFY(s.save());
            QCOMPARE(stored("ownCities"), "[{broken");
            s.ownCities = {{"Here", 1, 2}};
            QVERIFY(s.save() && stored("ownCities").contains("Here"));
            QCOMPARE(stored("ownCitiesUnread"), "[{broken");
        }
        // One entry of two that cannot be read.
        const QByteArray half = R"([{"name":"A","latitude":1,"longitude":1},{"name":"B"}])";
        QFile::remove(path);
        { QSettings file(path, QSettings::IniFormat); file.setValue("ownCities", QString::fromUtf8(half)); }
        Settings s(path);
        QVERIFY(s.ownCities.size() == 1 && s.save());
        QCOMPARE(stored("ownCities"), QString::fromUtf8(half));
    }

    void aSaveThatFailsIsTold() {
        // A folder stands where the file should be, which stops root too.
        const QString path = Settings::defaultFile();
        QFile::remove(path);
        QVERIFY(QDir().mkpath(path));
        {
            Settings s(path);
            QVERIFY(!s.save());
            App app;
            const Reply reply = app.run({"theme", "day"});
            QVERIFY2(!reply.ok && reply.text.contains("could not be written"), qPrintable(reply.text));
            QVERIFY(!app.run({"city", "add", "Here", "1", "2"}).ok);
        }
        QVERIFY(QDir(path).removeRecursively());
    }

    void aSecondCopyTouchesNothing() {
        QLockFile first(Control::defaultPath() + ".lock");
        first.setStaleLockTime(0);
        QVERIFY(first.tryLock(0));
        const QString path = Settings::defaultFile();
        QDir().mkpath(QFileInfo(path).path());
        QFile::remove(path);
        QVERIFY_THROWS_EXCEPTION(AlreadyRunning, App app);
        QVERIFY(!QFile::exists(path));
    }

    static QStringList folders(const QString &name) {
        return {QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + '/' + name, QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + '/' + name};
    }
    static void write(const QString &path, const QByteArray &text) {
        QDir().mkpath(QFileInfo(path).path());
        QFile file(path);
        QVERIFY(file.open(QFile::WriteOnly) && file.write(text) == text.size());
    }

    void foldersOfTheFormerNameAreTakenOver() {
        const Fresh fresh;
        const QStringList former = folders("goddard-geos-backgrounds"), now = folders("geos-visualization-background");
        QCOMPARE(now[0] + "/settings.conf", Settings::defaultFile());
        QCOMPARE(now[1] + '/' + species::folderName(Species::Salt), FieldStore::defaultFolder(Species::Salt));
        write(former[0] + "/settings.conf", "[General]\nshow=dust\ntheme=day\nownCities=\"[{\\\"name\\\":\\\"Null Island\\\",\\\"latitude\\\":0,\\\"longitude\\\":0}]\"\n");
        write(former[1] + "/kept", "gigabytes");
        struct stat before, after;
        QVERIFY(stat(qPrintable(former[1] + "/kept"), &before) == 0);
        {
            App app;
            QVERIFY(app.run({"status"}).ok);
            Settings settings;
            QCOMPARE(show::raw(settings.show), "dust");
            QCOMPARE(themeChoice::raw(settings.theme), "day");
            QCOMPARE(settings.ownCities.size(), size_t(1));
            // The very same file, so nothing was copied.
            QVERIFY(stat(qPrintable(now[1] + "/kept"), &after) == 0 && after.st_ino == before.st_ino);
            for (const QString &folder : former) QVERIFY2(!QFileInfo::exists(folder), qPrintable(folder));
            // No copy of the former name starts beside this one.
            QLockFile other(Control::defaultPath("goddard-geos-backgrounds") + ".lock");
            other.setStaleLockTime(0);
            QVERIFY(!other.tryLock(0));
        }
        // With both there, the new ones count and the others are left as they are.
        write(former[0] + "/settings.conf", "[General]\nshow=vapor\n");
        write(former[1] + "/kept", "other");
        App again;
        QVERIFY(Settings().show == Show::Dust);
        QCOMPARE(QFileInfo(now[1] + "/kept").size(), 9);
        QCOMPARE(QFileInfo(former[1] + "/kept").size(), 5);
        QFile left(former[0] + "/settings.conf");
        QVERIFY(left.open(QFile::ReadOnly) && left.readAll() == "[General]\nshow=vapor\n");
    }

    void aFolderThatCannotBeRenamedIsNamed() {
        const Fresh fresh;
        // So deep that there is room for the former name and not for the longer new one, which stops root too.
        QString deep = fresh.root.path();
        while (deep.size() < 3900) deep += '/' + QString(150, 'd');
        deep += '/' + QString(4068 - deep.size() - 1, 'd');
        QVERIFY(QDir().mkpath(deep + "/goddard-geos-backgrounds"));
        qputenv("XDG_DATA_HOME", deep.toUtf8());
        QString why;
        try { App app; } catch (const CannotRename &error) { why = error.what(); }
        QVERIFY2(why.startsWith("Cannot rename " + deep + "/goddard-geos-backgrounds to " + deep + "/geos-visualization-background: ") && why.endsWith("too long"), qPrintable(why));
        QVERIFY(QFileInfo(deep + "/goddard-geos-backgrounds").isDir());
    }

    void aCopyOfTheFormerNameIsAskedToQuit() {
        const QString path = Control::defaultPath("goddard-geos-backgrounds");
        {
            // One that does not answer keeps its place, and nothing is moved from under it.
            const Fresh fresh;
            QLockFile silent(path + ".lock");
            silent.setStaleLockTime(0);
            QVERIFY(silent.tryLock(0));
            const QString former = folders("goddard-geos-backgrounds")[1];
            write(former + "/kept", "here");
            const QString now = folders("geos-visualization-background")[1];
            const auto patience = qScopeGuard([usual = App::formerPatience] { App::formerPatience = usual; });
            App::formerPatience = 1000;
            QString why;
            // Not AlreadyRunning, which systemd would take for a good end.
            try { App app; } catch (const AlreadyRunning &) { why = "already running"; } catch (const std::runtime_error &error) { why = error.what(); }
            QVERIFY2(why.contains("goddard-geos-backgrounds, its former name, still runs") && why.contains("within 1 seconds"), qPrintable(why));
            QVERIFY(QFileInfo::exists(former + "/kept") && !QFileInfo::exists(now));
        }
        // One that started at the same moment has its lock before it listens, and takes a while to go.
        QStringList heard;
        QSemaphore ready;
        std::unique_ptr<QThread> other(QThread::create([&] {
            QEventLoop loop;
            Control old([&](const QStringList &words) { heard += words; QTimer::singleShot(700, &loop, &QEventLoop::quit); return Reply{}; }, path);
            if (!old.claim()) qWarning("no former copy");
            ready.release();
            QThread::msleep(700);
            old.listen();
            loop.exec();
        }));
        other->start();
        QVERIFY(ready.tryAcquire(1, 10'000));
        App app;
        QVERIFY(other->wait(10'000));
        QCOMPARE(heard, QStringList{"quit"});
    }

    /// A removal that fails says so, and one after another both happen.
    void aRemovalTellsWhatHappened() {
        const QString dust = FieldStore::defaultFolder(Species::Dust), carbon = FieldStore::defaultFolder(Species::Carbon);
        for (Species s : {Species::Dust, Species::Carbon}) QDir(FieldStore::defaultFolder(s)).removeRecursively();
        // A link cannot be removed as a folder, which stops root too.
        const QString elsewhere = home.filePath("elsewhere");
        fill(Species::Dust, 2);
        QVERIFY(QDir().rename(dust, elsewhere) && QFile::link(elsewhere, dust));
        {
            App linked;
            QVERIFY(linked.run({"layer", "salt"}).ok);
            const Reply failed = linked.run({"remove", "dust"});
            QVERIFY2(!failed.ok && failed.text.contains("could not be removed") && !failed.later, qPrintable(failed.text));
        }
        QFile::remove(dust);
        fill(Species::Dust, 2);
        fill(Species::Carbon, 2);
        App whole;
        QVERIFY(whole.run({"layer", "salt"}).ok);
        const Reply one = whole.run({"remove", "dust"}), two = whole.run({"remove", "carbon"});
        QVERIFY2(one.ok && two.ok, qPrintable(one.text + two.text));
        QVERIFY(QDir(dust).isEmpty() && QDir(carbon).isEmpty());
    }

    /// The unit must not go on restarting where no background can ever be held, and must where the desktop is only not up yet.
    void aDesktopWithoutLayerShellEndsItForGood() {
        const QString socket = home.filePath("RUNTIME_DIR/bare");
        QLocalServer desktop;   // a compositor that offers nothing
        QVERIFY(desktop.listen(socket));
        connect(&desktop, &QLocalServer::newConnection, [&] {
            QLocalSocket *client = desktop.nextPendingConnection();
            connect(client, &QLocalSocket::readyRead, client, [client] {
                // Each request is its object, its size and number, and a new id. Only the wish to be told when all is said needs an answer.
                quint32 asked[3];
                while (client->read(reinterpret_cast<char *>(asked), sizeof asked) == sizeof asked) {
                    const quint32 done[]{asked[2], 12u << 16, 0};
                    if (asked[0] == 1 && (asked[1] & 0xffff) == 0) client->write(reinterpret_cast<const char *>(done), sizeof done);
                }
            });
        });
        const auto ended = [&] {
            QProcess program;
            QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
            environment.insert("WAYLAND_DISPLAY", socket);
            program.setProcessEnvironment(environment);
            program.start(PROGRAM, QStringList());
            return QTest::qWaitFor([&] { return program.state() == QProcess::NotRunning; }) ? program.exitCode() : -1;
        };
        QCOMPARE(ended(), 69);
        desktop.close();
        QCOMPARE(ended(), 1);
        QFile unit(SOURCE "/packaging/geos-visualization-background.service.in");
        QVERIFY(unit.open(QFile::ReadOnly) && unit.readAll().contains("\nRestartPreventExitStatus=69 " + QByteArray::number(CannotRename::exitCode) + "\n"));
    }

    void wordsTooManyAndBarsTooWideAreRefused() {
        App app;
        const auto run = [&](const QString &line) { return app.run(line.split(' ', Qt::SkipEmptyParts)); };
        for (const char *line : {"layer dust extra", "quit now", "layers all", "theme day now", "home off now", "city list all", "check now", "pause on now"})
            QVERIFY2(!run(line).ok && run(line).text.contains("too many words"), line);
        QVERIFY(!run("margins 99999 99999 99999 99999").ok && !run("margins 0 0 0 1001").ok && run("margins 30 0 10 5").ok && run("margins auto").ok);
        QVERIFY(Wallpaper::leavesRoom({1920, 1080}, QMargins(0, 30, 0, 50)) && !Wallpaper::leavesRoom({1920, 1080}, QMargins(1000, 600, 1000, 600))
                && !Wallpaper::leavesRoom({1920, 1080}, QMargins(0, 600, 0, 0)));
    }

    /// Run as a person would, to see what it says.
    static std::pair<int, QString> started(const QStringList &words, const QProcessEnvironment &environment) {
        QProcess program;
        program.setProcessEnvironment(environment);
        program.start(PROGRAM, words);
        if (!program.waitForFinished()) return {-1, {}};
        return {program.exitCode(), QString::fromUtf8(program.readAllStandardError())};
    }

    void whatStopsItIsNamed() {
        auto environment = QProcessEnvironment::systemEnvironment();
        environment.remove("WAYLAND_DISPLAY");
        const auto unset = started({}, environment);
        QVERIFY2(unset.first == 1 && unset.second.contains("WAYLAND_DISPLAY is not set") && !unset.second.contains("layer-shell"), qPrintable(unset.second));
        environment.insert("WAYLAND_DISPLAY", "wayland-9");
        environment.insert("XDG_RUNTIME_DIR", home.filePath("nowhere"));
        const auto bad = started({}, environment);
        QVERIFY2(bad.first == 1 && bad.second.contains("XDG_RUNTIME_DIR") && !bad.second.contains("GNOME"), qPrintable(bad.second));
    }

    void aStillRefusesWhatItDoesNotKnow() {
        const auto environment = QProcessEnvironment::systemEnvironment();
        const QStringList still{"--snapshot", home.filePath("still.png"), "64x64@1"};
        for (const QStringList &more : {QStringList{"5"}, QStringList{"nan"}, QStringList{"-0.1"}, QStringList{"0.5", "--bogus"}}) {
            const auto [code, said] = started(still + more, environment);
            QVERIFY2(code == 1 && said.contains("WIDTHxHEIGHT"), qPrintable(more.join(' ') + ": " + said));
        }
        for (const auto &[more, word] : {std::pair{QStringList{"0.5", "--daylight", "noon"}, "--daylight"}, {QStringList{"0.5", "--now", "noon"}, "--now"}}) {
            const auto [code, said] = started(still + more, environment);
            QVERIFY2(code == 1 && said.contains(word), qPrintable(said));
        }
    }

    void aStillFliesOnlyToACity() {
        const QStringList still{"--snapshot", home.filePath("still.png"), "64x64@1", "0.5", "--fly"};
        for (const QStringList &more : {QStringList{"1.0"}, QStringList{"2", "--home", "40.69,-111.88=Millcreek"}, QStringList{"far", "--home", "40.69,-111.88=Millcreek"}}) {
            const auto [code, said] = started(still + more, QProcessEnvironment::systemEnvironment());
            QVERIFY2(code == 1 && said.contains("--fly needs"), qPrintable(said));
        }
    }

    void aPictureChangesNothingInItsFolder() {
        const QString folder = home.filePath("pictures");
        FieldStore store(Species::Salt, folder);
        const ModelStep step = *ModelStep::at(QDateTime::fromString("2026-12-30T13:30:00Z", Qt::ISODate));
        // One older than any kept, and what a save left behind.
        for (const int i : {-400, -1, 0}) store.save(QByteArray(FieldStore::fileSize, 0), step.advanced(i));
        QFile old(folder + "/20261215_1330.f16.sb-V2XuRo");
        QVERIFY(old.open(QFile::WriteOnly) && old.write("old") == 3 && old.flush() && old.setFileTime(QDateTime::currentDateTime().addSecs(-9000), QFile::FileModificationTime));
        old.close();
        const auto list = [&] {
            QStringList all;
            for (const QFileInfo &one : QDir(folder).entryInfoList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot)) {
                QFile file(one.filePath());
                QCryptographicHash sum(QCryptographicHash::Sha256);
                all << one.fileName() + (file.open(QFile::ReadOnly) && sum.addData(&file) ? " " + sum.result().toHex() : QString());
            }
            return all;
        };
        const QStringList before = list();
        const QString picture = home.filePath("changes-nothing.png");
        QVERIFY(!QFile::exists(picture));
        // The last moment, which is the field that is here.
        const auto [code, said] = started({"--snapshot", picture, "64x64@1", "1", folder}, QProcessEnvironment::systemEnvironment());
        QVERIFY2(code == 0, qPrintable(said));
        QCOMPARE(QImage(picture, "PNG").size(), QSize(64, 64));
        QCOMPARE(list(), before);
        QCOMPARE(before.size(), 4);
        // The app clears its own folder.
        FieldStore(Species::Salt, folder);
        QVERIFY(!QFile::exists(old.fileName()));
    }

    /// Its fields would be shown as analyses, without a word that they are a forecast.
    void aStillRefusesAForecastRunAsTheAnalysis() {
        const QString folder = home.filePath("runs"), run = folder + "/forecast/20261231_00", picture = home.filePath("run.png");
        QVERIFY(QDir().mkpath(run) && QFile::link(run, home.filePath("linked")));
        for (const QString &one : {run, run + "/", run + "/.", home.filePath("linked")}) {
            const auto [code, said] = started({"--snapshot", picture, "64x64@1", "0.95", one}, QProcessEnvironment::systemEnvironment());
            QVERIFY2(code == 1 && said.contains("is a forecast run") && !QFile::exists(picture), qPrintable(one + ": " + said));
        }
    }

    void theStatusCallsAForecastExperimental() {
        fill(Species::Salt, FieldWindow::count);
        const QString runs = FieldStore::defaultFolder(Species::Salt) + "/forecast/" + ForecastRun::dayOf(newest.advanced(1)).name();
        QVERIFY(QDir().mkpath(runs));
        for (int i = 1; i <= FieldWindow::forecastCount; ++i) {
            QFile file(runs + "/" + newest.advanced(i).fileName());
            QVERIFY(file.open(QFile::WriteOnly) && file.resize(FieldStore::fileSize));
        }
        {
            Settings s;
            s.show = Show::Salt;
            s.includeForecast = true;
            QVERIFY(s.save());
        }
        {
            App app;
            const QString words = app.run({"status"}).text;
            QVERIFY2(words.contains("\nForecast, experimental: to 5 Jan 2027"), qPrintable(words));
            QVERIFY(app.run({"forecast", "off"}).ok);
        }
        QVERIFY(QDir(FieldStore::defaultFolder(Species::Salt)).removeRecursively());
    }

    void thePackageCanRunItsChecks() {
        QFile file(SOURCE "/packaging/PKGBUILD");
        QVERIFY(file.open(QFile::ReadOnly));
        const QByteArray text = file.readAll();
        const auto at = text.indexOf("\ncheckdepends=(");
        QVERIFY(at >= 0 && text.mid(at + 1, text.indexOf(')', at) - at).contains("vulkan-swrast"));
    }

    void oneCopyAnswers() {
        const QString path = home.filePath("RUNTIME_DIR/test.sock");
        int asked = 0;
        auto answer = [&](const QStringList &words) { asked++; return Reply{words[0] == "yes", words.join('+')}; };
        auto first = std::make_unique<Control>(answer, path);
        QVERIFY(first->listen());
        Control second(answer, path);
        QVERIFY(!second.listen());

        QLocalSocket socket, watcher;
        const auto say = [&](const QByteArray &line) {
            socket.connectToServer(path);
            socket.write(line);
            (void)QTest::qWaitFor([&] { return socket.state() == QLocalSocket::UnconnectedState; });
            return socket.readAll();
        };
        QCOMPARE(say("[\"yes\",\"a b\"]\n"), "0yes+a b");
        QCOMPARE(say("[\"no\"]\n"), "1no");
        QCOMPARE(say("rubbish\n"), "1Not a command");
        QCOMPARE(asked, 2);
        watcher.connectToServer(path);
        watcher.write("[\"watch\"]\n");
        QTest::qWait(50);
        QCOMPARE(watcher.readAll(), "");
        first->announceDrawing();
        QTRY_VERIFY(watcher.canReadLine());
        QCOMPARE(watcher.readAll(), "drawing\n");
        first->announceDrawing(false);
        QTRY_VERIFY(watcher.canReadLine());
        QCOMPARE(watcher.readAll(), "gone\n");
        // A line that is too long is not answered, also when it ends.
        QCOMPARE(say("[\"yes\",\"" + QByteArray(70'000, 'a') + "\"]\n"), "");
        QCOMPARE(asked, 2);
        // An answer that comes later.
        std::function<void(const Reply &)> send;
        const QString slowPath = home.filePath("RUNTIME_DIR/slow.sock");
        Control slow([&](const QStringList &) { return Reply{true, {}, [&](auto s) { send = s; }}; }, slowPath);
        QVERIFY(slow.listen());
        QLocalSocket asker;
        asker.connectToServer(slowPath);
        asker.write("[\"remove\"]\n");
        QTRY_VERIFY(send);
        QCOMPARE(asker.bytesAvailable(), 0);
        send({false, "no"});
        QTRY_COMPARE(asker.state(), QLocalSocket::UnconnectedState);
        QCOMPARE(asker.readAll(), "1no");
        first.reset();
        QTRY_COMPARE(watcher.state(), QLocalSocket::UnconnectedState);
        QVERIFY(second.listen());
    }
};
QTEST_MAIN(AppTest)
#include "app_test.moc"
