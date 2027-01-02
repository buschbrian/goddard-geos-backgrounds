#pragma once
// Port of Layout.swift. Here y goes down from the top of the screen, as in Qt.
#include "Arrangement.h"
#include <QPointF>
#include <QRectF>
#include <QSizeF>
#include <optional>
#include <utility>

struct Layout {
    static constexpr double labelWidth = 304, labelHeight = 72, margin = 24, text = 13, line = 18,
                            panelHeight = 205, chartRoom = 24, barHeight = line;
    // Baselines of the lower corners, up from the bottom of the timeline and scale: the note, the dates or tick labels, and the date or title.
    // track is the middle of the timeline and of the color bar.
    static constexpr double noteLine = 4, dateLine = 22, titleLine = 58, track = 44;
    // Beside the globe, each side: a label over the legend on the left and over each of two numbers on the right.
    // Down from the top of the flank. The legend is as tall as the numbers.
    static constexpr double sideWidth = 224, sideHeight = 214, sideLabel[] = {14, 120}, sideNumber[] = {73, 179}, legendTop = 29, legendFoot = 179;
    /// Baseline of line i of the sources and of how it is made, down from their top. The heading is line 0.
    static constexpr double lowerLine(int i) { return i == 0 ? 11 : 32 + (i - 1) * line; }
    /// The same for the upper corners. The large title is line 0. Below a rule there is a little more room.
    static constexpr double upperLine(int i, int ruleAfter = 2) {
        return (i < 1 ? 21 : 48) + (i > 1 ? (i - 1) * line : 0) + (i > ruleAfter ? 8 : 0);
    }
    Layout() = default;
    /// The text sizes that change something here. Large needs room that some screens do not have.
    static std::set<TextSize> textSizes(QSizeF size, QRectF free, Arrangement);
    /// The globe sizes that look different here. Large words may already have made it smaller.
    static std::set<GlobeSize> globeSizes(QSizeF size, QRectF free, Arrangement);
    /// size, free and arrangement as in ScreenState.
    Layout(QSizeF size, QRectF free, const Arrangement & = {});

    Arrangement arrangement;
    bool shows(Panel p) const { return !arrangement.hidden.contains(p); }
    /// Whether the panels, when on, give the full credit.
    bool hasFullCredit() const { return sources && shows(Panel::Sources); }
    /// The baseline of the short credit, a line below where the full one ends or below the timeline's note.
    double creditLine() const { return sources.value_or(timeline).bottom() - (noteLine - 16); }
    /// Words keep to the edge of the screen they are at.
    bool isOnLeft(const QRectF &r) const { return r.center().x() * zoom < center.x(); }

    QPointF center;      // logical pixels
    double radius = 0;
    double zoom = 1;     // logical pixels to a text point
    // In text points from the top left.
    QRectF timeline, scale;
    std::optional<QRectF> sources, data, statistics, method, chart;
    // Beside the middle of the globe. The first is the legend's, and the second the numbers', whichever side each is on.
    std::optional<std::pair<QRectF, QRectF>> flanks;
    QRectF scaleFor(int bars) const;
};
