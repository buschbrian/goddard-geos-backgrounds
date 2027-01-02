#include "Control.h"
#include <QCoreApplication>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLocalSocket>
#include <QStandardPaths>
#include <csignal>
#include <cstdio>
#include <stdexcept>
#include <sys/prctl.h>
#include <unistd.h>

QString Control::defaultPath(const QString &name) { return QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + '/' + name + ".sock"; }

Control::Control(std::function<Reply(const QStringList &)> answer, const QString &path, QObject *parent)
    : QObject(parent), answer(std::move(answer)), path(path), lock(path + ".lock") {
    lock.setStaleLockTime(0);
    server.setSocketOptions(QLocalServer::UserAccessOption);
    connect(&server, &QLocalServer::newConnection, this, [this] {
        while (QLocalSocket *socket = server.nextPendingConnection()) {
            connect(socket, &QLocalSocket::disconnected, socket, &QObject::deleteLater);
            connect(socket, &QLocalSocket::readyRead, this, [this, socket] { read(socket); });
        }
    });
}

bool Control::claim() {
    if (lock.isLocked() || lock.tryLock(0)) return true;
    if (lock.error() == QLockFile::LockFailedError) return false;
    throw std::runtime_error(("Cannot write in " + QFileInfo(path).path()).toStdString());
}

bool Control::listen() {
    if (!claim()) return false;
    QLocalServer::removeServer(path);   // left by a crash
    if (!server.listen(path)) throw std::runtime_error(server.errorString().toStdString());
    return true;
}

void Control::read(QLocalSocket *socket) {
    if (socket->bytesAvailable() > 65'536) return socket->abort();
    if (!socket->canReadLine()) return;
    QStringList words;
    for (const auto &word : QJsonDocument::fromJson(socket->readLine()).array()) words << word.toString();
    if (words == QStringList{"watch"}) {
        std::erase_if(watchers, [](auto &w) { return !w; });
        watchers.emplace_back(socket);
        if (isDrawing) socket->write("drawing\n");
        return;
    }
    Reply reply = words.isEmpty() ? Reply{false, "Not a command"} : answer(words);
    const auto send = [socket = QPointer(socket)](const Reply &r) {
        if (!socket) return;
        socket->write((r.ok ? "0" : "1") + r.text.toUtf8());
        socket->disconnectFromServer();
    };
    if (reply.later) reply.later(send);
    else send(reply);
}

void Control::announceDrawing(bool on) {
    if (std::exchange(isDrawing, on) == on) return;
    for (auto &watcher : watchers) if (watcher) watcher->write(on ? "drawing\n" : "gone\n");
}

int send(const QStringList &words, const QString &path) {
    QLocalSocket socket;
    socket.connectToServer(path);
    if (!socket.waitForConnected(2000)) {
        fputs("GEOS Visualization Background is not running\n", stderr);
        return 3;
    }
    socket.write(QJsonDocument(QJsonArray::fromStringList(words)).toJson(QJsonDocument::Compact) + "\n");
    while (socket.state() != QLocalSocket::UnconnectedState && socket.waitForReadyRead(20'000)) {}
    const QByteArray reply = socket.readAll();
    if (reply.isEmpty()) {
        fputs("No answer\n", stderr);
        return 1;
    }
    const bool ok = reply[0] == '0';
    if (reply.size() > 1) fprintf(ok ? stdout : stderr, "%s\n", reply.constData() + 1);
    return ok ? 0 : 1;
}

int watch(const QString &path) {
    // The one who asked may be killed without a word.
    prctl(PR_SET_PDEATHSIG, SIGTERM);
    if (getppid() == 1) return 0;
    QLocalSocket socket;
    QFileSystemWatcher folder({QFileInfo(path).path()});
    bool isShown = false;
    auto say = [](const char *word) { puts(word); fflush(stdout); };
    auto join = [&] { if (socket.state() == QLocalSocket::UnconnectedState && QFileInfo::exists(path)) socket.connectToServer(path); };
    QObject::connect(&socket, &QLocalSocket::connected, [&] { socket.write("[\"watch\"]\n"); });
    QObject::connect(&socket, &QLocalSocket::readyRead, [&] {
        while (socket.canReadLine())
            if (const QByteArray line = socket.readLine(); line == "drawing\n") { isShown = true; say("drawing"); }
            else if (line == "gone\n" && std::exchange(isShown, false)) say("gone");
    });
    QObject::connect(&socket, &QLocalSocket::disconnected, &socket, [&] {
        if (std::exchange(isShown, false)) say("gone");
        join();
    }, Qt::QueuedConnection);
    QObject::connect(&folder, &QFileSystemWatcher::directoryChanged, &socket, join);
    join();
    return QCoreApplication::exec();
}
