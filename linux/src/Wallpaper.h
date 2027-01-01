#pragma once
// One borderless surface per screen, on the background layer and below every window. It takes no clicks and no keys.
#include "Arrangement.h"
#include "Desktop.h"
#include "Engine.h"
#include "Events.h"
#include "Layout.h"
#include "Look.h"
#include "Place.h"
#include <QQuickWindow>
#include <QTimer>

class GlobeItem;
class PanelsItem;
class PlacesItem;
struct Settings;

class Wallpaper : public QObject {
    Q_OBJECT
public:
    Wallpaper(QScreen *, Engine &, QObject *parent = nullptr);
    ~Wallpaper() override;

    /// Every frame a fast screen can show. The slowest speed looks the same with fewer.
    static double framesPerSecond(double screen, bool slow, bool saving, bool lowPower);
    /// Saving holds a fast screen to about 60.
    void setFrameRate(bool saving, bool lowPower);
    void setFacts(const ScreenFacts &);
    void apply(const Settings &, const Look &);
    /// Nothing hides them.
    void setEvents(std::optional<std::vector<NaturalEvent>>);

    /// One picture now, and the next ones if nothing stands in the way.
    void wake();

    bool isRunning() const;
    /// The one it was made for. Its window has moved elsewhere by the time that one is gone.
    QScreen *screen() const { return output; }
    const ScreenFacts &facts() const { return now; }
    QSize size() const { return window.size(); }
    /// Whether bars this wide leave the globe its room: they may take up to half of each side.
    static bool leavesRoom(QSizeF size, const QMargins &bars) {
        return bars.left() + qint64(bars.right()) <= size.width() / 2 && bars.top() + qint64(bars.bottom()) <= size.height() / 2;
    }
    /// Not covered by bars.
    QRectF free() const {
        const QRectF all(QPointF(), window.size());
        const QMargins bars = now.reserved.value_or(QMargins());
        return leavesRoom(all.size(), bars) ? all.marginsRemoved(bars) : all;
    }
    double scale() const { return window.effectiveDevicePixelRatio(); }
    double frameRate() const { return rate; }
    quint64 frames() const { return drawn; }
    /// The globe itself has been on this screen, not only its window.
    bool hasShown() const { return isShown; }

signals:
    void shown();
    void resized();

protected:
    bool eventFilter(QObject *, QEvent *) override;

private:
    void draw();
    void takeLook();
    void follow();
    double refresh() const;
    /// Paused, with no visit under way.
    bool isStill() const;

    Engine &engine;
    QScreen *const output;
    QQuickWindow window;
    GlobeItem *globe;
    PlacesItem *places;
    PanelsItem *panels;
    QTimer next;
    ScreenFacts now;
    Look look, wanted;
    Arrangement arrangement;
    std::vector<Place> ownCities;
    CityDensity cities = CityDensity::Standard;
    /// For these, worked out again only when one of them changes.
    Layout layout;
    QSizeF laidSize;
    QRectF laidFree;
    std::optional<Arrangement> laid;
    bool showsBorders = true, showsPlaces = true, showsPanels = true, showsHomeValue = true;
    /// Names still fade for a moment after a visit ends.
    double restsFrom = 0;
    double rate = 60, last = 0, frameTime = 0;
    bool isFlying = false, isSaving = false, isLowPower = false, isShown = false;
    quint64 drawn = 0;
};
