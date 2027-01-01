#pragma once
// The globe on a screen. Port of Painter.swift. Draws only the globe and its glow: the window's own color is the page behind them.
//
// A render node, not a QQuickRhiItem: it draws straight into the window's pass, so it needs no texture as large as the screen and
// each of its pixels is one of the screen's, whatever the scale. Borders are drawn to a small texture before the pass.
#include "GlobeRenderer.h"
#include <QQuickItem>
#include <atomic>

class GlobeItem : public QQuickItem {
    Q_OBJECT
public:
    explicit GlobeItem(QQuickItem *parent = nullptr);

    /// Asks for a new picture only if something here has changed.
    void setState(const ScreenState &);

    /// The pictures a look needs are here. Until then it is drawn without lights, or without land.
    bool isReady(const Look &) const;
    /// Call when a look is chosen, and show it after readyChanged says isReady: reading the lights takes a third of a second.
    /// A look without lights frees them.
    void prepare(const Look &);

    /// The globe has been drawn into the window, and not only asked for.
    bool hasDrawn() const { return *drawn; }
    /// For tests, handed on to the renderer.
    std::function<bool(const char *)> refuses;

signals:
    void readyChanged();

protected:
    QSGNode *updatePaintNode(QSGNode *, UpdatePaintNodeData *) override;

private:
    void load();
    void take(GlobePictures &&, int width, bool withLand, bool withLights);

    std::shared_ptr<std::atomic<bool>> drawn = std::make_shared<std::atomic<bool>>(false);   // set where it renders
    GlobeFrame frame;
    GlobePictures arrived;      // and not on the GPU yet
    int width = 0;              // of the picture for this screen
    bool hasLand = false, hasLights = false, wantsLights = false, isLoading = false;
};
