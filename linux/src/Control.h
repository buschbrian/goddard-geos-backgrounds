#pragma once
// The program's only control: one local socket, and the same program as its client.
#include <QLocalServer>
#include <QLockFile>
#include <QPointer>
#include <QStringList>
#include <functional>

class QLocalSocket;

struct Reply {
    bool ok = true;
    QString text;
};

class Control : public QObject {
    Q_OBJECT
public:
    /// $XDG_RUNTIME_DIR/goddard-geos-backgrounds.sock
    static QString defaultPath();

    explicit Control(std::function<Reply(const QStringList &)> answer, const QString &path = defaultPath(), QObject *parent = nullptr);
    /// False if another copy already runs. Throws std::runtime_error if the socket cannot be made.
    bool listen();
    /// Tells every watcher, now and later, that the globe is on screen.
    void announceDrawing();

private:
    void read(QLocalSocket *);
    std::function<Reply(const QStringList &)> answer;
    QString path;
    QLockFile lock;
    QLocalServer server;
    std::vector<QPointer<QLocalSocket>> watchers;
    bool isDrawing = false;
};

/// Sends one command to the running copy and prints its answer. Returns the exit code: 0, 1 if refused, 3 if none runs.
int send(const QStringList &words, const QString &path = Control::defaultPath());
/// Prints "drawing" when the globe is on screen and "gone" when the program stops, however it stops. Waits for the next one without polling.
int watch(const QString &path = Control::defaultPath());
