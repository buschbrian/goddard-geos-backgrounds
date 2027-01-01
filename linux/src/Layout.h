#pragma once
// Port of Layout.swift. Here y goes down from the top of the screen, as in Qt.
#include <QPointF>
#include <QRectF>
#include <QSizeF>
#include <optional>
#include <utility>

struct Layout {
    static constexpr double labelWidth = 304, labelHeight = 72, margin = 24, text = 13, line = 18,
                            panelHeight = 205, chartRoom = 24, barHeight = line;
    Layout() = default;
    /// size and free as in ScreenState.
    Layout(QSizeF size, QRectF free);

    QPointF center;      // logical pixels
    double radius = 0;
    double zoom = 1;     // logical pixels to a text point
    // In text points from the top left.
    QRectF timeline, scale;
    std::optional<QRectF> sources, data, statistics, method, chart;
    std::optional<std::pair<QRectF, QRectF>> flanks;
    QRectF scaleFor(int bars) const;
};
