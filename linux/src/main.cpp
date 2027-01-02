#include "App.h"
#include "Snapshot.h"
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QSocketNotifier>
#include <csignal>
#include <optional>
#include <sys/signalfd.h>
#include <unistd.h>
#include <wayland-client.h>

/// Whether the compositor can hold a background: GNOME, for one, cannot. Empty if none answers.
static std::optional<bool> hasLayerShell() {
    wl_display *display = wl_display_connect(nullptr);
    if (!display) return {};
    bool found = false;
    static const wl_registry_listener listener{
        [](void *found, wl_registry *, uint32_t, const char *name, uint32_t) { if (!strcmp(name, "zwlr_layer_shell_v1")) *static_cast<bool *>(found) = true; },
        [](void *, wl_registry *, uint32_t) {}};
    wl_registry_add_listener(wl_display_get_registry(display), &listener, &found);
    wl_display_roundtrip(display);
    wl_display_disconnect(display);
    return found;
}

static int fail(const char *why) {
    fprintf(stderr, "GEOS Visualization Background could not start: %s\n", why);
    return 1;
}

/// Why none answers.
static QByteArray noDesktop() {
    const QByteArray runtime = qgetenv("XDG_RUNTIME_DIR"), display = qgetenv("WAYLAND_DISPLAY");
    if (!display.startsWith('/') && !QFileInfo(QFile::decodeName(runtime)).isDir()) return "XDG_RUNTIME_DIR does not name a folder, and the Wayland desktop is looked for there";
    if (display.isEmpty()) return "WAYLAND_DISPLAY is not set, so there is no Wayland desktop here";
    return "no Wayland desktop answers at WAYLAND_DISPLAY=" + display;
}

static int runApp(int count, char **words) {
    qputenv("QT_QPA_PLATFORM", "wayland");
    const auto shell = hasLayerShell();
    if (!shell) return fail(noDesktop().constData());
    // A code of its own, on which the systemd unit does not try again.
    if (!*shell) return fail("this desktop has no wlr-layer-shell, which a background needs. Hyprland and sway have it, and GNOME does not"), 69;
    // The usual ways a session, a terminal or systemd ends a program. Before Qt starts any thread.
    sigset_t ends;
    sigemptyset(&ends);
    for (int s : {SIGTERM, SIGINT, SIGHUP}) sigaddset(&ends, s);
    sigprocmask(SIG_BLOCK, &ends, nullptr);
    const int endings = signalfd(-1, &ends, SFD_CLOEXEC);
    QGuiApplication app(count, words);
    app.setQuitOnLastWindowClosed(false);
    QSocketNotifier ending(endings, QSocketNotifier::Read);
    QObject::connect(&ending, &QSocketNotifier::activated, &app, &QCoreApplication::quit);
    try {
        App globe;
        globe.start();
        return app.exec();
    } catch (const AlreadyRunning &) {
        fputs("GEOS Visualization Background is already running\n", stderr);
        return 0;
    } catch (const CannotRename &error) { return fail(error.what()), CannotRename::exitCode;
    } catch (const std::exception &error) { return fail(error.what()); }
}

int main(int count, char **words) {
    QCoreApplication::setApplicationName("geos-visualization-background");
    QCoreApplication::setApplicationVersion(VERSION);
    const QString first = QString::fromLocal8Bit(count > 1 ? words[1] : "");
    if (first.isEmpty()) return runApp(count, words);
    if (first == "--snapshot") return snapshot(count, words);

    QCoreApplication app(count, words);
    if (first == "--version") return puts(VERSION) < 0;
    if (first == "help" || first == "--help" || first == "-h") return puts(qPrintable(App::help)) < 0;
    if (first == "watch") return watch();
    if (first == "omarchy") {
        // Beside the program wherever it was installed.
        const QByteArray setup = QFile::encodeName(QCoreApplication::applicationDirPath() + "/" OMARCHY_SETUP);
        words[1] = const_cast<char *>(setup.constData());
        execv(setup.constData(), words + 1);
        return fail("the Omarchy files are not installed");
    }
    return send(app.arguments().mid(1));
}
