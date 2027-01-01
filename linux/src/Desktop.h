#pragma once
// What the compositor knows and Wayland does not say: the room that bars take, and whether windows cover a screen.
// Hyprland and sway tell it over their own sockets. Elsewhere nothing is known, and drawing stops when frame callbacks do.
#include <QHash>
#include <QLocalSocket>
#include <QMargins>
#include <QTimer>
#include <memory>
#include <optional>

struct ScreenFacts {
    std::optional<QMargins> reserved;   // logical pixels
    bool isCovered = false;
    bool operator==(const ScreenFacts &) const = default;
};
/// By the name of the output, such as DP-1.
using DesktopFacts = QHash<QString, ScreenFacts>;

/// From Hyprland's own JSON for monitors and clients. Covered means that windows, each grown by a usual gap, hide all but 1% of the free area.
DesktopFacts hyprlandFacts(const QByteArray &monitors, const QByteArray &clients);
/// From sway's GET_OUTPUTS and GET_WORKSPACES. Sway stops the frame callbacks of a covered surface, so covered stays false.
DesktopFacts swayFacts(const QByteArray &outputs, const QByteArray &workspaces);

class Desktop : public QObject {
    Q_OBJECT
public:
    explicit Desktop(QObject *parent = nullptr);
    ScreenFacts facts(const QString &screen) const { return now.value(screen); }
signals:
    void changed();

private:
    void listen();
    /// Both questions at once, and one deadline for the two. Nothing here waits.
    void ask();
    void answered();
    void finish();
    enum class Kind { Unknown, Hyprland, Sway } kind = Kind::Unknown;
    QString commands;
    QLocalSocket events;
    QTimer soon, deadline;
    std::unique_ptr<QObject> asking;   // holds the sockets of the questions under way
    QByteArray replies[2];
    int awaited = 0;
    bool isStale = false;
    DesktopFacts now;
};
