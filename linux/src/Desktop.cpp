#include "Desktop.h"
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegion>
#include <QStandardPaths>
#include <QtEndian>

static QRect box(const QJsonObject &r) { return {r["x"].toInt(), r["y"].toInt(), r["width"].toInt(), r["height"].toInt()}; }

DesktopFacts hyprlandFacts(const QByteArray &monitors, const QByteArray &clients) {
    constexpr int gap = 16;
    DesktopFacts all;
    const QJsonArray windows = QJsonDocument::fromJson(clients).array();
    for (const auto &value : QJsonDocument::fromJson(monitors).array()) {
        const QJsonObject monitor = value.toObject();
        const double scale = std::max(monitor["scale"].toDouble(1), 0.1);
        QSize size(qRound(monitor["width"].toInt() / scale), qRound(monitor["height"].toInt() / scale));
        if (monitor["transform"].toInt() % 2) size.transpose();
        const QJsonArray r = monitor["reserved"].toArray();
        const QMargins reserved(r[0].toInt(), r[1].toInt(), r[2].toInt(), r[3].toInt());
        const QRect free = QRect(QPoint(monitor["x"].toInt(), monitor["y"].toInt()), size) - reserved;
        const int shown = monitor["activeWorkspace"]["id"].toInt(), special = monitor["specialWorkspace"]["id"].toInt();
        QRegion open(free);
        for (const auto &one : windows) {
            const QJsonObject window = one.toObject();
            const int workspace = window["workspace"]["id"].toInt();
            if (!window["mapped"].toBool(true) || window["hidden"].toBool() || workspace == 0 || (workspace != shown && workspace != special)) continue;
            const QJsonArray at = window["at"].toArray(), extent = window["size"].toArray();
            open -= QRect(at[0].toInt(), at[1].toInt(), extent[0].toInt(), extent[1].toInt()) + QMargins(gap, gap, gap, gap);
        }
        qint64 left = 0;
        for (const QRect &part : open) left += qint64(part.width()) * part.height();
        all[monitor["name"].toString()] = {reserved, left * 100 <= qint64(free.width()) * free.height()};
    }
    return all;
}

DesktopFacts swayFacts(const QByteArray &outputs, const QByteArray &workspaces) {
    DesktopFacts all;
    QHash<QString, QRect> screens;
    for (const auto &value : QJsonDocument::fromJson(outputs).array()) {
        const QJsonObject output = value.toObject();
        screens[output["name"].toString()] = box(output["rect"].toObject());
    }
    for (const auto &value : QJsonDocument::fromJson(workspaces).array()) {
        const QJsonObject workspace = value.toObject();
        const QString name = workspace["output"].toString();
        if (!workspace["visible"].toBool() || !screens.contains(name)) continue;
        const QRect screen = screens[name], free = box(workspace["rect"].toObject());
        all[name].reserved = QMargins(free.left() - screen.left(), free.top() - screen.top(), screen.right() - free.right(), screen.bottom() - free.bottom());
    }
    return all;
}

static QByteArray swayMessage(quint32 type, const QByteArray &text = {}) {
    const quint32 head[]{quint32(text.size()), type};
    return "i3-ipc" + QByteArray(reinterpret_cast<const char *>(head), 8) + text;
}

Desktop::Desktop(QObject *parent) : QObject(parent) {
    soon.setSingleShot(true);
    connect(&soon, &QTimer::timeout, this, &Desktop::ask);
    deadline.setSingleShot(true);
    connect(&deadline, &QTimer::timeout, this, &Desktop::finish);
    connect(&events, &QLocalSocket::connected, this, [this] {
        if (kind == Kind::Sway) events.write(swayMessage(2, R"(["workspace","output","window"])"));
        ask();
    });
    connect(&events, &QLocalSocket::readyRead, this, [this] {
        const QByteArray news = events.readAll();
        // Titles and focus come often and change nothing here.
        static const QByteArrayList idle{"activewindow", "activewindowv2", "windowtitle", "windowtitlev2", "activelayout", "submap", "urgent", "bell"};
        if (kind == Kind::Hyprland) {
            const auto lines = news.split('\n');
            if (std::ranges::all_of(lines, [](const QByteArray &line) { return line.isEmpty() || idle.contains(line.first(std::max<qsizetype>(line.indexOf(">>"), 0))); })) return;
        }
        // Once a window or bar has settled.
        if (!soon.isActive()) soon.start(150);
    });
    connect(&events, &QLocalSocket::disconnected, this, [this] { QTimer::singleShot(2000, this, &Desktop::listen); });

    const QString signature = qEnvironmentVariable("HYPRLAND_INSTANCE_SIGNATURE"), swaySocket = qEnvironmentVariable("SWAYSOCK");
    if (!signature.isEmpty()) {
        kind = Kind::Hyprland;
        commands = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + "/hypr/" + signature + "/.socket.sock";
    } else if (!swaySocket.isEmpty()) {
        kind = Kind::Sway;
        commands = swaySocket;
    }
    listen();
}

void Desktop::listen() {
    if (kind == Kind::Unknown) return;
    events.connectToServer(kind == Kind::Hyprland ? QFileInfo(commands).path() + "/.socket2.sock" : commands);
}

void Desktop::ask() {
    // News that came while asking may not be in the answer.
    if (asking) { isStale = true; return; }
    asking = std::make_unique<QObject>();
    awaited = 2;
    deadline.start(500);
    for (int i : {0, 1}) {
        replies[i].clear();
        auto *socket = new QLocalSocket(asking.get());
        const bool isSway = kind == Kind::Sway;
        const QByteArray question = isSway ? swayMessage(i ? 1 : 3) : QByteArray(i ? "j/clients" : "j/monitors");
        connect(socket, &QLocalSocket::connected, this, [socket, question] { socket->write(question); });
        connect(socket, &QLocalSocket::readyRead, this, [this, socket, isSway, i] {
            replies[i] += socket->readAll();
            // Sway says how long its answer is. Hyprland closes after its own.
            if (!isSway || replies[i].size() < 14 || replies[i].size() < 14 + qFromUnaligned<quint32>(replies[i].constData() + 6)) return;
            replies[i].remove(0, 14);
            socket->disconnect(this);
            answered();
        });
        if (!isSway) connect(socket, &QLocalSocket::disconnected, this, [this, socket, i] {
            replies[i] += socket->readAll();
            answered();
        });
        socket->connectToServer(commands);
    }
}

void Desktop::answered() {
    if (!--awaited) finish();
}

void Desktop::finish() {
    const DesktopFacts next = awaited ? DesktopFacts()
        : kind == Kind::Hyprland ? hyprlandFacts(replies[0], replies[1]) : swayFacts(replies[0], replies[1]);
    deadline.stop();
    for (auto *socket : asking->findChildren<QLocalSocket *>()) socket->disconnect(this);
    asking.release()->deleteLater();
    // No answer: what was known still holds, and a busy compositor is asked again.
    if (next.isEmpty()) return soon.start(2000);
    if (std::exchange(isStale, false)) soon.start(150);
    if (next == now) return;
    now = next;
    emit changed();
}
