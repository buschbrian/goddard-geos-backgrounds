#pragma once
// Everything written beside the globe, as one item that fills the screen.
#include "Panels.h"
#include <QPointer>
#include <QQuickItem>

class PanelsItem : public QQuickItem {
    Q_OBJECT
public:
    explicit PanelsItem(QQuickItem *parent = nullptr);
    void setState(const ScreenState &);
    const Panels &panels() const { return content; }

protected:
    QSGNode *updatePaintNode(QSGNode *, UpdatePaintNodeData *) override;

private:
    Panels content;
    double scale = 1;
};
