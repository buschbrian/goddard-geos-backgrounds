#include "Layout.h"
#include <algorithm>
#include <cmath>
#include <initializer_list>
#include <limits>

namespace {
struct Corners { QRectF timeline, scale, sources, method, data, statistics; };
using Flanks = std::pair<QRectF, QRectF>;

QRectF taller(const QRectF &r, int bars) { return r.adjusted(0, -(bars - 1) * Layout::barHeight, 0, 0); }
}

QRectF Layout::scaleFor(int bars) const { return taller(scale, bars); }

std::set<TextSize> Layout::textSizes(QSizeF size, QRectF free, Arrangement a) {
    const auto at = [&](TextSize text) { a.text = text; return Layout(size, free, a).zoom; };
    const double usual = at(TextSize::Standard);
    std::set<TextSize> out{TextSize::Standard};
    for (TextSize text : textSize::all())
        if (std::abs(at(text) - usual) > 0.01) out.insert(text);
    return out;
}

std::set<GlobeSize> Layout::globeSizes(QSizeF size, QRectF free, Arrangement a) {
    double last = std::numeric_limits<double>::infinity();
    std::set<GlobeSize> out;
    for (GlobeSize globe : {GlobeSize::Full, GlobeSize::Medium, GlobeSize::Small}) {
        a.globe = globe;
        if (const double radius = Layout(size, free, a).radius; radius < last * 0.96) {
            last = radius;
            out.insert(globe);
        }
    }
    return out;
}

Layout::Layout(QSizeF, QRectF free, const Arrangement &chosen) : arrangement(chosen) {
    QRectF area = free.adjusted(14, 14, -14, -14);
    const auto clears = [&](std::initializer_list<QRectF> rects, double zoom) {
        const double r = std::min(area.width(), area.height()) / 2 + 10;
        const QPointF c = area.center();
        return std::all_of(rects.begin(), rects.end(), [&](const QRectF &label) {
            const double x = std::min(std::max(c.x(), label.left() * zoom), label.right() * zoom);
            const double y = std::min(std::max(c.y(), label.top() * zoom), label.bottom() * zoom);
            return std::hypot(x - c.x(), y - c.y()) > r;
        });
    };
    // The four corners at a zoom: timeline and sources, scale and method, data, statistics.
    const auto corners = [&](double zoom) {
        const double w = labelWidth, left = free.left() / zoom + margin, right = free.right() / zoom - margin - w;
        const double bottom = free.bottom() / zoom - 20, top = free.top() / zoom + 20, y = bottom - labelHeight, above = y - 34 - 90;
        return Corners{{left, y, w, labelHeight}, {right, y, w, labelHeight}, {left, above, w, 90}, {right, above, w, 90},
                       {left, top, w, panelHeight}, {right, top, w, panelHeight}};
    };
    // Beside the middle of the globe, if that is clear of the globe and of the corners.
    const auto sides = [&](double zoom) -> std::optional<Flanks> {
        const Corners c = corners(zoom);
        const double y = area.center().y() / zoom - sideHeight / 2;
        const QRectF left(c.timeline.left(), y, sideWidth, sideHeight), right(c.scale.right() - sideWidth, y, sideWidth, sideHeight);
        for (const QRectF &other : {c.sources, c.data, c.statistics, c.method}) {
            const QRectF o = other.adjusted(0, -12, 0, 12);
            if (o.intersects(left) || o.intersects(right)) return std::nullopt;
        }
        if (!clears({left, right}, zoom)) return std::nullopt;
        return Flanks{left, right};
    };
    const bool isWide = free.width() > free.height() * 1.3;
    const auto fits = [&](double zoom) {
        const bool beside = sides(zoom).has_value();
        if (isWide && !beside) return false;
        const Corners c = corners(zoom);
        if (!(c.sources.top() > c.data.bottom() + 20 && c.scale.left() > c.timeline.right() + 24)) return false;
        QRectF numbers = c.statistics;
        if (!beside) numbers.setHeight(numbers.height() + chartRoom);
        return clears({c.timeline, taller(c.scale, 2), c.sources, c.method, c.data, numbers}, zoom);
    };
    // A slightly smaller globe is better than no panels, and slightly small text better than a small globe.
    std::optional<double> best;
    const QRectF whole = area;
    for (auto [inset, smallest] : {std::pair{0, 1.0}, {10, 1.0}, {20, 1.0}, {30, 1.0}, {30, 0.85}}) {
        area = whole.adjusted(inset, inset, -inset, -inset);
        for (int i = 0; !best && 1.6 - i * 0.05 >= smallest - 0.01; ++i)
            if (fits(1.6 - i * 0.05)) best = 1.6 - i * 0.05;
        if (best) break;
    }
    if (!best) area = whole;
    if (arrangement.globe != GlobeSize::Full || arrangement.text == TextSize::Small || (arrangement.text == TextSize::Large && best)) {
        // A chosen size starts from the standard one. Larger words take their room from the globe, and stop where they would meet each other.
        const QRectF usual = area;
        const double side = std::min(whole.width(), whole.height()), smaller = side * (1 - globeSize::factor(arrangement.globe)) / 2;
        const double wanted = std::max(best.value_or(1) * textSize::factor(arrangement.text), 0.75);
        const double stop = std::min(wanted, best.value_or(0.85)) - 0.001;
        bool found = false;
        for (int i = 0; !found && wanted - 0.02 * i > stop; ++i) {
            const double at = wanted - 0.02 * i;
            for (double inset = std::max(smaller, usual.left() - whole.left()); !found && inset <= side * 0.25; inset += 5) {
                area = whole.adjusted(inset, inset, -inset, -inset);
                if (fits(at)) { best = at; found = true; }
            }
            if (!found) area = usual.width() < whole.width() - 2 * smaller ? usual : whole.adjusted(smaller, smaller, -smaller, -smaller);
        }
    }
    zoom = best.value_or(1);
    const Corners c = corners(zoom);
    const std::optional<Flanks> beside = best ? sides(zoom) : std::nullopt;
    const auto swapped = [&](Row row) { return arrangement.swapped.contains(row); };
    flanks = beside;
    if (flanks && swapped(Row::Middle)) std::swap(flanks->first, flanks->second);
    // The left and right of the lowest row. The timeline is on the left where the scale needs the right.
    const bool isSwapped = swapped(Row::Bottom);
    const QRectF foot = isSwapped ? c.scale : c.timeline, other = isSwapped ? c.timeline : c.scale;
    timeline = beside ? other : foot;
    scale = beside ? c.scale : other;
    if (best) {
        data = swapped(Row::Top) ? c.statistics : c.data;
        statistics = swapped(Row::Top) ? c.data : c.statistics;
        // In place of the timeline, standing on the same line.
        sources = beside ? QRectF(QPointF(foot.left(), foot.bottom() - c.sources.height()), c.sources.size()) : isSwapped ? c.method : c.sources;
        method = beside ? sources->translated(0, -106) : isSwapped ? c.sources : c.method;
        // Its heading is level with the heading across the globe. The lines reach down to the timeline.
        if (beside) chart = QRectF(QPointF(other.left(), method->top()), method->size());
    } else if (!clears({c.timeline, taller(c.scale, 2)}, 1)) {
        // On screens too narrow for labels beside the globe, lift it above them.
        area.setHeight(area.height() - (labelHeight + 24));
    }
    radius = std::min(area.width(), area.height()) / 2;
    center = area.center();
}
