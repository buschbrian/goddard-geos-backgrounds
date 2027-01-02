#pragma once
// Port of App.swift: the running program. What its menu did on the Mac arrives here as commands.
#include "Control.h"
#include "Desktop.h"
#include "Engine.h"
#include "Events.h"
#include "LayerState.h"
#include "Power.h"
#include "Settings.h"
#include "Updater.h"
#include "Wallpaper.h"
#include <QJsonObject>
#include <stdexcept>

struct AlreadyRunning : std::runtime_error {
    AlreadyRunning() : std::runtime_error("already running") {}
};

class App : public QObject {
    Q_OBJECT
public:
    /// Throws AlreadyRunning, before anything is read or written, if another copy runs.
    App();
    ~App() override;
    /// Throws std::runtime_error if it cannot start.
    void start();
    /// Empty words and wrong ones get an answer that lists what there is.
    Reply run(const QStringList &words);
    static const QString help;

private:
    /// Screens wait for the first movement, worked out in the background.
    void showScreens();
    void add(QScreen *);
    void apply();
    void matchPower();
    void matchScreens();
    /// Keeps which sizes and swaps change nothing on the screens there are.
    void findChoices();
    /// Whether any screen shows this choice differently from the standard. With no screens, every choice may.
    bool changes(const QString &choice) const;
    void showEvents();
    void wake();
    QString words();
    QJsonObject json();
    LayerState state(Show);
    /// What a removal came to, and who waits to hear it.
    struct Removal { std::optional<Reply> reply; std::function<void(const Reply &)> send; };
    Task<void> removeLayer(Species, std::shared_ptr<Removal>);

    Control control;   // first: nothing shared is touched without its lock
    QLockFile former;   // that of a copy under the former name
    Settings settings;
    Engine engine;
    Updater updater;
    EventStore events;
    Power power;
    Desktop desktop;
    std::vector<std::unique_ptr<Wallpaper>> wallpapers;
    Task<void> removal;
    bool isRemoving = false;
};
