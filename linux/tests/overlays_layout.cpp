// Only for these tests until geosscreen is there: where Layout.swift puts the globe and the credits.
#include "Layout.h"
#include <algorithm>
#include <cmath>
#include <vector>

Layout::Layout(QSizeF, QRectF free)
{
    QRectF area = free.adjusted(14, 14, -14, -14);
    auto scaled = [](const QRectF &r, double k) { return QRectF(r.x() * k, r.y() * k, r.width() * k, r.height() * k); };
    auto clears = [&](const std::vector<QRectF> &rects, double z) {
        const double r = std::min(area.width(), area.height()) / 2 + 10;
        return std::all_of(rects.begin(), rects.end(), [&](const QRectF &label) {
            const QRectF s = scaled(label, z);
            const double x = std::min(std::max(area.center().x(), s.left()), s.right()), y = std::min(std::max(area.center().y(), s.top()), s.bottom());
            return std::hypot(x - area.center().x(), y - area.center().y()) > r;
        });
    };
    struct Corners { QRectF timeline, scale, sources, method, data, statistics; };
    auto corners = [&](double z) {
        const QRectF f = scaled(free, 1 / z);
        const double w = labelWidth, left = f.left() + margin, right = f.right() - margin - w, bottom = f.bottom() - 20, top = f.top() + 20;
        const QRectF timeline(left, bottom - labelHeight, w, labelHeight), scale(right, bottom - labelHeight, w, labelHeight);
        return Corners{timeline, scale, {left, timeline.top() - 34 - 90, w, 90}, {right, scale.top() - 34 - 90, w, 90},
                       {left, top, w, panelHeight}, {right, top, w, panelHeight}};
    };
    auto sides = [&](double z) -> std::optional<std::pair<QRectF, QRectF>> {
        const Corners c = corners(z);
        const QSizeF s(224, 214);
        const double y = area.center().y() / z - s.height() / 2;
        const QRectF l(QPointF(c.timeline.left(), y), s), r(QPointF(c.scale.right() - s.width(), y), s);
        for (const QRectF &o : {c.sources, c.data, c.statistics, c.method})
            if (const QRectF other = o.adjusted(0, -12, 0, 12); other.intersects(l) || other.intersects(r)) return std::nullopt;
        if (!clears({l, r}, z)) return std::nullopt;
        return std::pair{l, r};
    };
    const bool isWide = free.width() > free.height() * 1.3;
    auto fits = [&](double z) {
        if (isWide && !sides(z)) return false;
        const Corners c = corners(z);
        if (!(c.data.bottom() < c.sources.top() - 20 && c.scale.left() > c.timeline.right() + 24)) return false;
        const QRectF numbers = sides(z) ? c.statistics : c.statistics.adjusted(0, 0, 0, chartRoom);
        return clears({c.timeline, c.scale.adjusted(0, -barHeight, 0, 0), c.sources, c.method, c.data, numbers}, z);
    };
    std::optional<double> best;
    const QRectF whole = area;
    for (auto [inset, smallest] : {std::pair{0.0, 1.0}, {10, 1}, {20, 1}, {30, 1}, {30, 0.85}}) {
        area = whole.adjusted(inset, inset, -inset, -inset);
        for (int i = 0; !best && 1.6 - 0.05 * i > smallest - 0.01; ++i)
            if (fits(1.6 - 0.05 * i)) best = 1.6 - 0.05 * i;
        if (best) break;
    }
    if (!best) area = whole;
    zoom = best.value_or(1);
    const Corners c = corners(zoom);
    if (best) flanks = sides(zoom);
    scale = c.scale;
    timeline = flanks ? c.scale : c.timeline;
    if (best) {
        data = c.data;
        statistics = c.statistics;
        sources = flanks ? QRectF(c.timeline.left(), c.timeline.bottom() - 90, c.sources.width(), 90) : c.sources;
        method = flanks ? sources->translated(0, -106) : c.method;
    } else if (!clears({c.timeline, c.scale.adjusted(0, -barHeight, 0, 0)}, 1)) {
        area.adjust(0, 0, 0, -(labelHeight + 24));
    }
    radius = std::min(area.width(), area.height()) / 2;
    center = area.center();
}
