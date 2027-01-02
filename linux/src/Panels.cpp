// Left of the globe, what is shown: the data, the legend and how it is made. Right, when and how much: the time,
// the numbers computed from the fields on screen, and their chart. Below, the timeline, credit and color scale.
#include "Panels.h"
#include "StatsCache.h"
#include "Track.h"
#include <QFontMetricsF>
#include <QLinearGradient>
#include <QPainter>
#include <QPainterPath>
#include <algorithm>
#include <cmath>

using E = Piece::Edge;

struct Panels::Written {
    std::optional<FieldWindow> window;
    std::optional<QString> label;
    std::optional<ForecastRun> run;
    std::optional<QString> status;
    bool isWaiting;
    std::optional<int> here;
    bool isNoted;
    bool operator==(const Written &) const = default;
};

struct Panels::Numbers {
    std::vector<Species> species;
    ModelStep step;
    FieldWindow window;
    std::vector<int> revisions;
    bool isNoted;
    bool operator==(const Numbers &) const = default;
};

namespace {
const QString computedWords = QStringLiteral("Numbers computed by this app, area-weighted");
const QString none = QStringLiteral("—");
/// For the notes under the numbers and the timeline.
constexpr double quiet = 0.72, factColumn = 82;
/// Glyph outlines are taken large and scaled down, so that nothing is rounded to the size they are drawn at.
constexpr double fine = 16;

QString u(const char *s) { return QString::fromUtf8(s); }

QFont face(int size, QFont::Weight weight, bool isNumber = false) {
    QFont f(QStringLiteral("Inter"));
    // As the Mac's typeface does, large words take the cut made for them, which is a little narrower.
    if (size >= 28) f.setFamilies({QStringLiteral("Inter Display"), QStringLiteral("Inter")});
    f.setStyleHint(QFont::SansSerif);
    f.setPixelSize(int(size * fine));
    f.setWeight(weight);
    f.setHintingPreference(QFont::PreferNoHinting);
    // Digits of one width, so that a changing number does not jump.
    if (isNumber) f.setFeature(QFont::Tag("tnum"), 1);
    return f;
}

/// Adds the line's outline, if asked, and returns its width. Only the digits are set that way: Inter would also widen
/// hyphens and signs, which the Mac's digits of one width leave alone.
double setLine(const QString &text, int size, QFont::Weight weight, QPainterPath *path) {
    double x = 0;
    for (qsizetype from = 0, to = 0; from < text.size(); from = to) {
        const bool isNumber = text[from].isDigit();
        while (to < text.size() && text[to].isDigit() == isNumber) ++to;
        const QString run = text.mid(from, to - from);
        const QFont font = face(size, weight, isNumber);
        if (path) path->addText(x, 0, font, run);
        x += QFontMetricsF(font).horizontalAdvance(run);
    }
    return x;
}

/// Breaks a text between words so that each line fits.
QStringList broken(const QString &text, const Piece *like, double width) {
    QStringList lines;
    for (const QString &word : text.split(u(" "), Qt::SkipEmptyParts)) {
        if (!lines.isEmpty() && setLine(lines.last() + u(" ") + word, like->size, like->weight, nullptr) <= width * fine) lines.last() += u(" ") + word;
        else lines << word;
    }
    return lines;
}

/// WCAG contrast of an opaque sRGB color with the page.
double contrast(const std::array<double, 3> &color, const Look &look) {
    const auto light = [](double r, double g, double b) {
        const auto l = [](double c) { return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4); };
        return 0.2126 * l(r) + 0.7152 * l(g) + 0.0722 * l(b);
    };
    const auto page = look.page();
    const double a = light(color[0], color[1], color[2]), b = light(page[0], page[1], page[2]);
    return (std::max(a, b) + 0.05) / (std::min(a, b) + 0.05);
}

/// The layer's color for words, moved toward the ink only as far as easy reading needs.
QColor textColor(Species s, const SaltStyle &style, const Look &look) {
    const QColor own = species::color(s, species::accent(s), 1, style), ink = look.ink(1);
    for (int step = 0; step <= 20; ++step) {
        const double t = step / 20.0;
        const std::array<double, 3> mixed{own.redF() * (1 - t) + ink.redF() * t, own.greenF() * (1 - t) + ink.greenF() * t,
                                          own.blueF() * (1 - t) + ink.blueF() * t};
        if (contrast(mixed, look) >= 4.5) return QColor::fromRgbF(float(mixed[0]), float(mixed[1]), float(mixed[2]));
    }
    return ink;
}

QColor faded(QColor c, double alpha) { c.setAlphaF(float(alpha)); return c; }

/// The layer's colors from the foot up, over the globe's ocean. With two layers the first goes across, mixed by the rule in the shader.
QImage legendPicture(const Look &look, const std::vector<Species> &layers) {
    constexpr int n = 150;
    const bool isShared = layers.size() > 1;
    const int columns = isShared ? n : 1;
    const auto ramp = [&](Species s) {
        std::vector<std::array<float, 4>> colors(n);
        const SaltLayer layer = species::core(s);
        for (int i = 0; i < n; ++i) {
            float c[4];
            salt_color(look.core(int(layers.size())), layer, salt_scale_value(layer, float(i) / (n - 1)), c);
            colors[i] = {toLinear(c[0]), toLinear(c[1]), toLinear(c[2]), c[3]};
        }
        return colors;
    };
    const auto first = ramp(layers.front()), up = ramp(layers.back());
    const auto ocean = look.ocean();
    QImage out(columns, n, QImage::Format_RGB32);
    for (int y = 0; y < n; ++y) {
        QRgb *row = reinterpret_cast<QRgb *>(out.scanLine(n - 1 - y));
        for (int x = 0; x < columns; ++x) {
            const auto a = isShared ? first[x] : std::array<float, 4>{};
            const auto b = up[y];
            const float cover = 1 - (1 - a[3]) * (1 - b[3]), last = n - 1;
            const float mine = a[3] * std::pow(x / last, 2.f), theirs = b[3] * std::pow(y / last, 2.f), total = mine + theirs;
            int c[3];
            for (int i = 0; i < 3; ++i) {
                const float body = total > 0 ? (a[i] * mine + b[i] * theirs) / total : b[i];
                c[i] = int(std::lround(toSRGB(toLinear(ocean[i]) * (1 - cover) + body * cover) * 255));
            }
            row[x] = qRgb(c[0], c[1], c[2]);
        }
    }
    return out;
}

/// Rounded, with a thin border inside its edge.
void rounded(QImage &image, double radius, double pixel, const QColor &border, const std::function<void(QPainter &, const QRectF &)> &fill) {
    QPainter p(&image);
    p.setRenderHints(QPainter::Antialiasing | QPainter::SmoothPixmapTransform);
    const QRectF all(image.rect());
    QPainterPath shape;
    shape.addRoundedRect(all, radius, radius);
    p.save();
    p.setClipPath(shape);
    fill(p, all);
    p.restore();
    p.setPen(QPen(border, pixel));
    p.setBrush(Qt::NoBrush);
    p.drawRoundedRect(all.adjusted(pixel / 2, pixel / 2, -pixel / 2, -pixel / 2), radius - pixel / 2, radius - pixel / 2);
}

/// Dashes from a little past the mark.
QImage dashes(QImage image, double width, double k, const QColor &color) {
    QPainter p(&image);
    p.setRenderHint(QPainter::Antialiasing);
    p.scale(k, k);
    QPen pen(color, 2, Qt::CustomDashLine, Qt::FlatCap);
    pen.setDashPattern({2, 1.5});
    p.setPen(pen);
    if (width > 3) p.drawLine(QPointF(3, 1), QPointF(width, 1));
    p.end();
    return image;
}

QString number(float value) { return QString::asprintf("%g", value); }
/// Coastlines, borders and city places are Natural Earth's over the lights too.
QString earthCredit(const Look &look) { return u(look.showsLights() ? "Lights: NASA Black Marble. Map: Natural Earth" : "Map: Natural Earth"); }
}

// MARK: Pieces

Panels::Panels(const Look &chosen) : look(chosen) {
    using G = Piece::Group;
    const auto box = [&](G g) { return add(g, Piece::Box); };
    const auto art = [&](G g) { return add(g, Piece::Picture); };
    const auto medium = QFont::Medium;
    const int small = int(Layout::text);

    date = text(G::Dates, {}, 17, medium, 1);
    span = text(G::Dates, {}, 14, medium, 1);
    percent = text(G::Dates, {}, small, medium, 1);
    run = text(G::Dates, {}, small, medium);
    first = text(G::Dates);
    last = text(G::Dates);
    markDate = text(G::Dates);
    note = text(G::Dates);
    credit = text(G::Credit);
    banner = text(G::Labels, u("Forecast"), 30, medium);
    banner->hidden = true;
    title = text(G::Labels, {}, 14, medium, 1);
    unit = text(G::Labels);
    scaleNote = text(G::Labels);
    for (auto &n : barNames) n = text(G::Labels, {}, small, medium);
    loadingName = text(G::Labels, {}, 14, medium);
    loadingPercent = text(G::Labels, {}, 62, QFont::Light, 1);
    for (auto &t : loadingCount) t = text(G::Labels, {}, 14, medium);
    for (int i = 0; i < 5; ++i) sources[i] = i == 0 ? text(G::Labels, {}, 12, QFont::DemiBold) : text(G::Labels);
    // From the bottom of the timeline up.
    track = box(G::Dates);
    loaded = art(G::Dates);
    ahead = art(G::Dates);
    fill = box(G::Dates);
    aheadFill = art(G::Dates);
    mark = box(G::Dates);
    knob = art(G::Dates);
    for (auto &b : bars) b = art(G::Labels);
    for (auto &t : ticks) t = {box(G::Labels), text(G::Labels, {}, 12)};

    const auto heads = [&](G g, const char *words) { return text(g, u(words), 12, QFont::DemiBold); };
    leftRule = box(G::Data);
    subject = text(G::Data, {}, 28, QFont::Normal, 1);
    source = text(G::Data, u("GEOS Forward Processing (GEOS-FP)"), 15, medium, 1);
    center = text(G::Data, u("NASA Goddard Space Flight Center"));
    const char *names[] = {"Collection", "Variable", "Units", "Grid", "Cadence", "Window"};
    for (int i = 0; i < 6; ++i) facts[i] = {text(G::Data, u(names[i])), text(G::Data)};
    facts[3].second->text = u("0.3125° × 0.25°  (1152 × 721)");
    more = text(G::Data);
    method = {heads(G::Data, "HOW IT IS MADE"), nullptr, nullptr, nullptr};
    for (int i = 1; i < 4; ++i) method[i] = text(G::Data);
    // The fourth line, which is only there when the numbers are not large.
    computedBelow = text(G::Data);
    measureName = text(G::Data, {}, 14, medium);
    upName = text(G::Data);
    legendNote = text(G::Data);
    legend = art(G::Data);
    for (auto &m : marks) m = {text(G::Data, {}, 12), text(G::Data, {}, 12)};

    headRule = box(G::Statistics);
    rightRule = box(G::Statistics);
    day = text(G::Statistics, {}, 28, QFont::Normal, 1);
    time = text(G::Statistics, {}, 15, medium, 1);
    average = text(G::Statistics);
    const char *measures[] = {"Global mean", "Maximum", "Where", "Area above"};
    for (int i = 0; i < 4; ++i)
        rows[i] = {text(G::Statistics, u(measures[i])),
                   {text(G::Statistics, {}, small, medium, 1), text(G::Statistics, {}, small, medium, 1)}};
    for (int i = 0; i < 2; ++i)
        columns[i] = {text(G::Statistics, {}, small, medium, 1), rows[0].values[i], rows[1].values[i], rows[2].values[i], rows[3].values[i], nullptr, nullptr};
    computed = text(G::Statistics, computedWords, small, QFont::Normal, quiet);
    spans = heads(G::Statistics, "");
    range = text(G::Statistics);
    for (auto &c : columns) {
        c.line = art(G::Statistics);
        c.marker = art(G::Statistics);
    }
    for (auto &l : large) l = {text(G::Statistics, {}, 14, medium), text(G::Statistics, {}, 62, QFont::Light, 1)};

    word = text(G::Forecast, u("Forecast, experimental"), 17, medium, 1);
}

Piece *Panels::add(Piece::Group group, Piece::Kind kind) {
    Piece &p = all.emplace_back();
    p.group = group;
    p.kind = kind;
    return &p;
}

Piece *Panels::text(Piece::Group group, const QString &words, int size, QFont::Weight weight, double alpha) {
    Piece *p = add(group, Piece::Text);
    p->size = size;
    p->weight = weight;
    p->color = look.ink(alpha);
    p->text = words;
    return p;
}

void Panels::say(Piece *p, const QString &words) {
    if (p->text == words) return;
    p->text = words;
    settle(p, true);
}

void Panels::color(Piece *p, const QColor &c) {
    if (p->color == c) return;
    p->color = c;
    settle(p, true);
}

void Panels::put(Piece *p, QPointF panel, double x, double baseline, E edge) {
    const double left = panel.x() + x, down = panel.y() + baseline;
    if (p->x == left && p->baseline == down && p->edge == edge && !p->image.isNull()) return;
    p->x = left;
    p->baseline = down;
    p->edge = edge;
    settle(p, false);
}

/// A line of text is placed by what is seen: the baseline, and the edge of the first or last glyph. Whole pixels keep the glyphs sharp.
void Panels::settle(Piece *p, bool redraw) {
    if (p->text.isEmpty()) {
        changed |= !p->image.isNull();
        p->image = {};
        p->ink = {};
        return;
    }
    if (redraw || p->image.isNull()) {
        QPainterPath path;
        setLine(p->text, p->size, p->weight, &path);
        const QRectF bounds = path.boundingRect();
        p->glyphs = QRectF(bounds.topLeft() / fine, bounds.size() / fine);
        const QRect pixels = QRectF(p->glyphs.topLeft() * k, p->glyphs.size() * k).toAlignedRect().adjusted(-1, -1, 1, 1);
        p->image = QImage(pixels.size(), QImage::Format_ARGB32_Premultiplied);
        p->image.fill(Qt::transparent);
        p->offset = pixels.topLeft();
        QPainter painter(&p->image);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.translate(-pixels.topLeft());
        painter.scale(k / fine, k / fine);
        painter.fillPath(path, p->color);
    }
    const QRectF &ink = p->glyphs;
    const double start = p->x - (p->edge == E::Left ? ink.left() : p->edge == E::Right ? ink.right() : ink.center().x());
    const QPoint origin(int(std::lround(start * k)), int(std::lround(p->baseline * k)));
    p->rect = QRectF(origin + p->offset, p->image.size());
    p->ink = ink.translated(origin.x() / k, origin.y() / k);
    p->seenBaseline = origin.y() / k;
    changed = true;
}

QPointF Panels::snapped(QPointF p) const { return {std::round(p.x() * k) / k, std::round(p.y() * k) / k}; }

void Panels::box(Piece *p, const QRectF &r, const QColor &c) {
    const QRectF pixels(std::round(r.x() * k), std::round(r.y() * k), r.width() > 0 ? std::max(std::round(r.width() * k), 1.0) : 0,
                        std::max(std::round(r.height() * k), 1.0));
    if (p->rect == pixels && p->color == c) return;
    p->rect = pixels;
    p->color = c;
    changed = true;
}

QImage Panels::canvas(const QSizeF &points) const {
    QImage image(std::max(int(std::lround(points.width() * k)), 1), std::max(int(std::lround(points.height() * k)), 1),
                 QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    return image;
}

void Panels::picture(Piece *p, const QRectF &r, const QImage &image) {
    const QRectF pixels(std::round(r.x() * k), std::round(r.y() * k), image.width(), image.height());
    if (p->rect == pixels && p->image.cacheKey() == image.cacheKey()) return;
    p->rect = pixels;
    p->image = image;
    p->source = {};
    changed = true;
}

void Panels::hide(Piece *p, bool hidden) {
    if (p->hidden == hidden) return;
    p->hidden = hidden;
    changed = true;
}

// MARK: Update

bool Panels::update(const ScreenState &state, const Statistics &statistics) {
    bool rebuilt = false;
    const auto chosen = state.engine && state.arrangement.chart == ChartSubject::Home ? state.home() : std::nullopt;
    if (!layout || state.size != screen || state.free != free || state.scale != scale || !(state.look == look) || chosen != home
        || !(state.arrangement == arrangement)) {
        *this = Panels(state.look);
        screen = state.size;
        free = state.free;
        scale = state.scale;
        arrangement = state.arrangement;
        home = chosen;
        layout.emplace(screen, free, arrangement);
        zoom = layout->zoom;
        k = scale * zoom;
        rebuilt = true;
    }
    changed = rebuilt;
    const Moment &moment = state.moment;
    const auto layers = moment.layers();
    if (rebuilt || layers != arranged || moment.top != top) {
        top = moment.top;
        arranged = layers;
        show(layers);
        showLabels(moment.top);
        arrange(int(layers.size()));
        placeLabels();
    }

    // An empty globe says why, whatever else is hidden.
    const bool labels = state.showsPanels || moment.isWaiting;
    // With no data yet, the numbers still there belong to another layer.
    const bool counts = moment.window && !moment.isWaiting;
    // A first load says how far it is, whatever is turned off.
    const bool dates = labels && (layout->shows(Panel::Timeline) || moment.isWaiting || moment.loaded);
    // The note at the timeline says that a forecast is experimental. Without it, or while it counts a first load, the words beside the date do.
    isNoted = dates && !moment.loaded;
    // The word Forecast is on screen whenever a forecast is, with or without the date panel that says it.
    const bool isSaid = labels && (layout->statistics ? layout->shows(Panel::Date) : dates);
    if (!layout->statistics) {
        // At the color scale, or if that is there, in place of the timeline.
        const bool hasScale = labels && layout->shows(Panel::Legend), onLeft = layout->isOnLeft(hasScale ? timeline : layout->scale);
        const QRectF &r = hasScale ? timeline : layout->scale;
        put(word, {}, onLeft ? r.left() : r.right(), r.bottom() - (hasScale ? Layout::titleLine : Layout::noteLine), onLeft ? E::Left : E::Right);
    }
    // The short credit is there whenever the full one is not.
    const std::array<double, Piece::GroupCount> next{labels ? moment.captions : 0, dates ? moment.captions : 0,
                                                     state.showsPanels ? moment.captions : 0, state.showsPanels && counts ? moment.captions : 0,
                                                     !isSaid && moment.run ? 1.0 : 0, labels && layout->hasFullCredit() ? 0.0 : 1};
    if (next != groups) {
        if ((next[Piece::Statistics] > 0) != (groups[Piece::Statistics] > 0)) numbers.reset();
        groups = next;
        changed = true;
    }
    if (state.showsPanels) updatePanels(moment, statistics, state.engine);
    updateLabels(moment, state.status);
    return changed;
}

// MARK: Panels

/// Closes up the rows that are shown large beside the globe and gives their room to the line.
void Panels::arrange(int count) {
    const bool isLarge = layout->flanks.has_value(), isShared = count > 1;
    const bool hasData = layout->data && layout->shows(Panel::Dataset), hasStatistics = layout->statistics.has_value();
    const bool hasDate = hasStatistics && layout->shows(Panel::Date), hasChart = hasStatistics && layout->shows(Panel::Chart);
    // Without room beside the globe the mean and the share are here, and still belong to the numbers.
    const bool hasNumbers = hasStatistics && !isLarge && layout->shows(Panel::Numbers);
    const bool hasMethod = layout->method && layout->shows(Panel::Method);
    const bool hasLegend = isLarge && layout->shows(Panel::Legend), hasLarge = isLarge && layout->shows(Panel::Numbers);
    const double width = Layout::labelWidth;
    const auto upper = [](int i) { return Layout::upperLine(i); };
    const auto at = [&](const std::optional<QRectF> &r) { return r ? snapped(r->topLeft()) : QPointF(); };
    const QPointF data = at(layout->data), stats = at(layout->statistics), how = at(layout->method);
    const auto ruled = [&](Piece *rule, QPointF panel, int after) {
        box(rule, {panel.x(), panel.y() + upper(after) + 10 - 1 / k, width, 1 / k}, look.rule(0.25));
    };

    // Words keep to the edge of the screen their side is at.
    const auto isOnLeft = [&](const std::optional<QRectF> &r) { return r && layout->isOnLeft(*r); };
    const auto atEdge = [&](Piece *p, QPointF panel, double wide, double baseline, bool isLeft) {
        put(p, panel, isLeft ? 0 : wide, baseline, isLeft ? E::Left : E::Right);
    };
    // At the right edge of the screen the values end there, like the numbers.
    const bool dataOnLeft = isOnLeft(layout->data);
    const double column = dataOnLeft ? factColumn : width;
    const E valueEdge = dataOnLeft ? E::Left : E::Right;
    atEdge(subject, data, width, upper(0), dataOnLeft);
    atEdge(source, data, width, upper(1), dataOnLeft);
    atEdge(center, data, width, upper(2), dataOnLeft);
    const bool isLong = !more->text.isEmpty();
    for (int i = 0; i < 6; ++i) {
        const double y = upper(3 + i + (isLong && i > 1 ? 1 : 0));
        put(facts[i].first, data, 0, y);
        put(facts[i].second, data, column, y, valueEdge);
        hide(facts[i].first, !hasData);
        hide(facts[i].second, !hasData);
    }
    put(more, data, column, upper(5), valueEdge);
    for (Piece *p : {subject, source, center, more, leftRule}) hide(p, !hasData);
    ruled(leftRule, data, 2);
    ruled(headRule, stats, 2);

    const bool statsOnLeft = isOnLeft(layout->statistics);
    atEdge(day, stats, width, upper(0), statsOnLeft);
    atEdge(time, stats, width, upper(1), statsOnLeft);
    atEdge(average, stats, width, upper(2), statsOnLeft);
    const double middle = width - 128;
    // The names of two layers head their columns. Without room for a row of their own they replace the words about the average,
    // which the cadence also says.
    const int names = isLarge ? 3 : 2;
    for (int i = 0; i < 2; ++i) {
        put(columns[i].name, stats, isShared && i == 0 ? middle : width, upper(names), E::Right);
        hide(columns[i].name, !(hasDate || hasNumbers) || !isShared);
        hide(columns[i].line, !hasChart || i >= count);
        hide(columns[i].marker, !hasChart || i >= count || !hasMarker[i]);
    }
    for (Piece *p : {day, time, headRule}) hide(p, !hasDate);
    for (Piece *p : {spans, range}) hide(p, !hasChart);
    hide(average, !hasDate || (isShared && !isLarge));
    int line = isShared ? names : 2;
    // The lines this panel has with nothing turned off, so that the chart stays where it is.
    const int end = line + (isLarge ? isShared ? 3 : 2 : 4);
    for (int i = 0; i < 4; ++i) {
        const bool isMean = i == 0 || i == 3;
        const bool hidden = isLarge ? !hasDate || i == 0 || (i == 3 && !isShared) : !(isMean ? hasNumbers : hasDate);
        hide(rows[i].label, hidden);
        for (int j = 0; j < 2; ++j) hide(rows[i].values[j], hidden || j >= count);
        if (hidden) continue;
        line += 1;
        put(rows[i].label, stats, 0, upper(line));
        for (int j = 0; j < 2; ++j) put(rows[i].values[j], stats, isShared && j == 0 ? middle : width, upper(line), E::Right);
    }
    hide(rightRule, isLarge || !(hasDate || hasNumbers));
    ruled(rightRule, stats, end);
    hide(computed, !hasDate || !isLarge);
    atEdge(computed, stats, width, upper(end + 1) + 8, statsOnLeft);
    for (int i = 0; i < 4; ++i) {
        atEdge(method[i], how, width, Layout::lowerLine(i), isOnLeft(layout->method));
        hide(method[i], !hasMethod);
    }
    // With the numbers small, the fourth line says who computed them.
    atEdge(computedBelow, how, width, Layout::lowerLine(4), isOnLeft(layout->method));
    hide(computedBelow, !hasMethod || isLarge);

    // The chart stands on the timeline, or ends in the room the layout leaves under the panel.
    const QRectF trend = layout->chart.value_or(layout->statistics.value_or(QRectF()));
    const QPointF corner = snapped(trend.topLeft());
    const double up = isLarge ? Layout::lowerLine(0) : upper(end + 1) + 8;
    const double bottom = trend.height() + (isLarge ? 48 : Layout::chartRoom);
    put(spans, corner, 0, up);
    put(range, corner, width, up, E::Right);
    const double height = bottom - up - (isLarge ? 18 : 11);
    const QRectF area(corner.x(), corner.y() + bottom - height, width, height);
    if (area != chartArea) {
        chartArea = area;
        numbers.reset();
    }

    const QPointF right = layout->flanks ? snapped(layout->flanks->second.topLeft()) : QPointF();
    const bool numbersOnLeft = layout->flanks && layout->isOnLeft(layout->flanks->second);
    for (int i = 0; i < 2; ++i) {
        atEdge(large[i].first, right, Layout::sideWidth, Layout::sideLabel[i], numbersOnLeft);
        atEdge(large[i].second, right, Layout::sideWidth, Layout::sideNumber[i], numbersOnLeft);
        hide(large[i].first, !hasLarge);
        hide(large[i].second, !hasLarge);
    }

    // The legend. The numbers stand on the side of the colors that faces the globe.
    const QPointF left = layout->flanks ? snapped(layout->flanks->first.topLeft()) : QPointF();
    const bool isLeft = !layout->flanks || layout->isOnLeft(layout->flanks->first);
    const double tall = Layout::legendFoot - Layout::legendTop, wide = isShared ? tall : 22, foot = Layout::legendFoot;
    const double start = isLeft ? 0 : Layout::sideWidth - wide, beside = isLeft ? wide + 8 : start - 8;
    const E edge = isLeft ? E::Left : E::Right;
    QImage colors = canvas({wide, tall});
    const QImage key = legendPicture(look, arranged);
    rounded(colors, 2 * k, k, look.rule(0.35), [&](QPainter &p, const QRectF &r) { p.drawImage(r, key); });
    picture(legend, {left.x() + start, left.y() + Layout::legendTop, wide, tall}, colors);
    atEdge(measureName, left, Layout::sideWidth, Layout::sideLabel[0], isLeft);
    put(upName, left, beside, Layout::sideNumber[0], edge);
    // Two layers have their ticks across under the square too.
    atEdge(legendNote, left, Layout::sideWidth, foot + (isShared ? 35 : 23), isLeft);
    for (Piece *p : {legend, measureName, upName, legendNote}) hide(p, !hasLegend);
    for (size_t i = 0; i < marks.size(); ++i) {
        const bool used = i < tickValues.size();
        hide(marks[i].across, !hasLegend || !used || !isShared);
        hide(marks[i].up, !hasLegend || !used);
        if (!used) continue;
        const float value = tickValues[i];
        const double t = tall * (isShared ? std::cbrt(value / species::sharedTop) : salt_scale_position(species::core(arranged[0]), value));
        put(marks[i].across, left, start + t, foot + 17, t < 1 ? E::Left : t > tall - 1 ? E::Right : E::Center);
        put(marks[i].up, left, beside, foot - std::min(std::max(t - 4.5, 0.0), tall - 9), edge);
    }
}

/// The words and colors that depend only on the layers shown.
void Panels::show(const std::vector<Species> &layers) {
    // Two layers shown together are of one collection and measured alike.
    const Species s = layers[0];
    const bool isShared = layers.size() > 1;
    const SaltStyle colors = look.core(int(layers.size()));
    say(subject, isShared ? show::name(Show::Together) : species::name(s));
    color(subject, isShared ? look.ink(1) : textColor(s, colors, look));
    say(facts[0].second, species::collection(s));
    QStringList parts;
    if (isShared)
        for (Species l : layers) parts << species::variable(l).toUpper() + u(", ") + species::name(l).toLower();
    else parts = broken(species::variableNote(s), facts[1].second, Layout::labelWidth - factColumn);
    say(facts[1].second, parts.value(0));
    say(more, parts.mid(1).join(u(" ")));
    say(facts[2].first, species::measure(s).first);
    say(facts[2].second, species::measure(s).second);
    say(facts[4].second, species::cadence(s));
    QStringList words = species::method(s);
    for (int i = 1; i < 4; ++i) say(method[i], words.value(i - 1));
    say(computedBelow, computedWords);
    const QString above = u("above ") + number(species::shareLevel(s)) + species::shareUnit(s);
    say(rows[3].label, u("Area ") + above);
    for (size_t i = 0; i < 2; ++i) {
        if (i >= layers.size()) continue;
        say(columns[i].name, species::name(layers[i]));
        color(columns[i].name, textColor(layers[i], colors, look));
    }
    // The mean of each layer, or the mean of one and the area it covers.
    for (int i = 0; i < 2; ++i) {
        const QString unit = species::shareUnit(s);
        say(large[i].first, isShared ? species::name(layers[i]) + u(", global mean")
                            : i == 0 ? u("Global mean") + (unit.isEmpty() ? QString() : u(",") + unit)
                                     : u("Global area ") + above);
        color(large[i].second, textColor(layers[isShared ? i : 0], colors, look));
    }

    const float end = isShared ? species::sharedTop : species::top(s);
    say(measureName, species::legend(s).first);
    say(upName, isShared ? species::name(layers[1]) + u(" ↑") : QString());
    say(legendNote, isShared ? species::name(s) + u(" →") : species::legend(s).second);
    tickValues = isShared ? std::vector<float>{0, 0.1f, end} : species::ticks(s);
    for (size_t i = 0; i < marks.size(); ++i) {
        const QString words = i < tickValues.size() ? number(tickValues[i]) + (tickValues[i] == end ? u("+") : QString()) : QString();
        say(marks[i].across, words);
        say(marks[i].up, words);
    }
    numbers.reset();
    hasMarker[0] = hasMarker[1] = false;
}

void Panels::updatePanels(const Moment &moment, const Statistics &statistics, Engine *engine) {
    if (!layout->statistics || moment.isWaiting || !moment.window) return;
    const auto &layers = arranged;
    const FieldWindow &window = *moment.window;
    std::vector<StatsCache *> caches;
    std::vector<int> revisions;
    for (Species s : layers) {
        caches.push_back(&statistics(s));
        caches.back()->prepare(window);
        revisions.push_back(caches.back()->revision());
    }
    if (home)
        for (Species s : layers) {
            HomeCache &cache = (*engine)[s].home;
            cache.prepare(window, GridCell::of(*home));
            revisions.push_back(cache.revision());
        }
    const FieldID shown = window.shown(moment.phase);
    const ModelStep step = shown.step;
    const Numbers current{layers, step, window, revisions, isNoted};
    if (numbers && *numbers == current) return;
    numbers = std::make_shared<const Numbers>(current);

    const bool isForecast = shown.run.has_value(), isShared = layers.size() > 1;
    const auto label = step.labelParts();
    say(day, (isForecast ? u("Forecast, ") : QString()) + label.first);
    say(time, label.second + (isForecast && !isNoted ? u(", experimental") : QString()));
    say(average, shown.run && layout->flanks ? u("Run started ") + shown.run->label()
                 : u(step.offset == 0 ? "Values at this moment" : "Average over these 3 hours"));
    say(facts[5].second, !window.run ? QString::asprintf("%d fields, %d days", FieldWindow::count, FieldWindow::days)
                                     : QString::asprintf("%d days, then 5 of forecast", FieldWindow::days));
    std::vector<std::vector<std::optional<float>>> lines;
    int fewest = FieldWindow::count;
    for (size_t j = 0; j < layers.size(); ++j) {
        auto &line = lines.emplace_back();
        for (int i = 0; i < FieldWindow::count; ++i) {
            const ModelStep at = window.oldest().advanced(i);
            if (home) {
                const auto &values = (*engine)[layers[j]].home.values();
                const auto found = values.constFind(at);
                line.push_back(found == values.constEnd() ? std::nullopt : std::optional(*found));
            } else {
                const auto found = caches[j]->values().constFind(at);
                line.push_back(found == caches[j]->values().constEnd() ? std::nullopt : std::optional(found->mean));
            }
        }
        fewest = std::min(fewest, int(std::ranges::count_if(line, [](const auto &v) { return v.has_value(); })));
    }
    const auto amount = [&](float value) { return home ? species::here(layers[0], value) : species::mean(layers[0], value); };
    // The heading says whose line it is, and a long name is cut short before it reaches the range.
    const auto head = [&](const QString &words) {
        say(range, words);
        const QString ending = moment.loaded ? QString::asprintf(", %d FIELDS", fewest) : QString::asprintf(", %d DAYS", FieldWindow::days);
        QString name = home ? home->name.toUpper() : u("GLOBAL MEAN");
        const double room = Layout::labelWidth - (words.isEmpty() ? 0 : range->glyphs.width() + 12);
        const auto fits = [&](const QString &text) { return setLine(text + ending, spans->size, spans->weight, nullptr) <= room * fine; };
        if (home && !fits(name)) {
            while (!name.isEmpty() && !fits(name + u("…"))) name.chop(name.back().isLowSurrogate() ? 2 : 1);
            while (name.endsWith(u' ') || name.endsWith(u',')) name.chop(1);
            name += u("…");
        }
        say(spans, name + ending);
    };
    for (size_t i = 0; i < layers.size(); ++i) {
        const Species s = layers[i];
        const auto now = caches[i]->value(shown);
        const QString mean = now ? species::mean(s, now->mean) : none;
        const QString share = now ? species::fixed(now->shareAbove * 100, 1) + u("%") : none;
        say(columns[i].mean, mean);
        say(large[i].second, mean);
        say(columns[i].peak, now ? species::peak(s, now->max) : none);
        // Two places side by side leave room for one decimal.
        const int decimals = isShared ? 1 : 2;
        say(columns[i].place, now ? species::fixed(std::fabs(now->maxLatitude), decimals) + u(now->maxLatitude < 0 ? "° S, " : "° N, ")
                                        + species::fixed(std::fabs(now->maxLongitude), decimals) + u(now->maxLongitude < 0 ? "° W" : "° E")
                                  : none);
        say(columns[i].share, share);
        if (!isShared) say(large[1].second, share);
    }

    // Two lines share one axis, so their heights compare.
    std::optional<float> low, high;
    for (const auto &line : lines)
        for (const auto &v : line)
            if (v) {
                low = std::min(low.value_or(*v), *v);
                high = std::max(high.value_or(*v), *v);
            }
    if (!low) {
        for (int i = 0; i < 2; ++i) {
            picture(columns[i].line, {}, QImage());
            hasMarker[i] = false;
            hide(columns[i].marker, true);
        }
        head(QString());
        return;
    }
    head((isShared ? u("Both ") : QString()) + amount(*low) + u(" to ") + amount(*high) + (home ? species::shareUnit(layers[0]) : QString()));
    // On the timeline each day of the chart is over its own date, so a forecast shortens it.
    const double width = chartArea.width() * (layout->chart ? window.boundary() : 1), height = chartArea.height();
    const auto point = [&](int i, float v) {
        const double y = *high > *low ? (v - *low) / (*high - *low) : 0.5;
        return QPointF(width * i / (FieldWindow::count - 1), height - (2 + y * (height - 4)));
    };
    const SaltStyle colors = look.core(int(layers.size()));
    // The home's line is in its color. Two of them keep their layers' colors, which tell them apart.
    const bool isOfHome = home && !isShared;
    for (size_t j = 0; j < layers.size(); ++j) {
        QPainterPath path;
        bool open = false;
        for (int i = 0; i < FieldWindow::count; ++i) {
            const auto v = lines[j][i];
            if (!v) {
                open = false;
                continue;
            }
            if (open) path.lineTo(point(i, *v));
            else {
                path.moveTo(point(i, *v));
                // A field alone between gaps still shows, as a dot.
                path.lineTo(point(i, *v) + QPointF(0.01, 0));
            }
            open = true;
        }
        const QRectF around = chartArea.adjusted(-1, -1, 1, 1);
        QImage image = canvas(around.size());
        {
            QPainter p(&image);
            p.setRenderHint(QPainter::Antialiasing);
            p.scale(k, k);
            p.translate(1, 1);
            p.strokePath(path, QPen(isOfHome ? look.home() : species::color(layers[j], species::accent(layers[j]), 0.9, colors), 1.6, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        }
        picture(columns[j].line, around, image);

        // The line is analysis only, so a forecast field has no place on it.
        const int i = int(window.oldest().distance(step));
        const auto now = isForecast || i < 0 || i >= FieldWindow::count ? std::nullopt : lines[j][i];
        hasMarker[j] = now.has_value();
        hide(columns[j].marker, !now || !layout->shows(Panel::Chart));
        if (!now) continue;
        QImage dot = canvas({6, 6});
        {
            QPainter p(&dot);
            p.setRenderHint(QPainter::Antialiasing);
            p.setPen(Qt::NoPen);
            p.setBrush(isOfHome ? look.home() : species::color(layers[j], 1, 1, colors));
            p.drawEllipse(QRectF(dot.rect()));
        }
        const QPointF at = chartArea.topLeft() + point(i, *now) - QPointF(3, 3);
        // The same dot moves.
        if (columns[j].marker->image == dot) dot = columns[j].marker->image;
        picture(columns[j].marker, {at, QSizeF(6, 6)}, dot);
    }
}

// MARK: Labels

/// The title, colors and tick marks of one layer, or of two on one scale.
void Panels::showLabels(std::optional<float> shared) {
    const Species s = arranged[0];
    const bool isShared = arranged.size() > 1;
    const SaltStyle colors = look.core(int(arranged.size()));
    // The unit stands apart, at the other end of the line.
    const QStringList words = (isShared ? u("Aerosol optical depth (dimensionless)") : species::title(s)).split(u(" ("));
    say(title, words.value(0));
    say(unit, words.size() > 1 ? words[1].chopped(1) : QString());
    say(scaleNote, isShared ? u("One cube-root scale for both, at 550 nm") : species::scaleNote(s));
    color(loadingPercent, isShared ? look.ink(1) : textColor(s, colors, look));
    for (size_t i = 0; i < arranged.size() && i < 2; ++i) say(barNames[i], species::name(arranged[i]));
    say(sources[0], u("SOURCES"));
    // Short form. About the Data has the full acknowledgements.
    say(sources[1], u("GEOS-FP: NASA Goddard Space Flight Center,"));
    say(sources[2], u("Global Modeling and Assimilation Office"));
    say(sources[3], earthCredit(look));
    say(sources[4], u("This app is not made or endorsed by NASA"));
    say(credit, u("GEOS-FP: NASA Goddard · ") + earthCredit(look));
    const float end = shared.value_or(species::top(s));
    const auto values = isShared ? species::sharedTicks() : species::ticks(s);
    for (size_t i = 0; i < ticks.size(); ++i)
        say(ticks[i].text, i < values.size() ? number(values[i]) + (values[i] == end ? u("+") : QString()) : QString());
    top = shared;
    written.reset();
    drawnTo.reset();
}

void Panels::placeLabels() {
    const int count = int(arranged.size());
    const Species s = arranged[0];
    const bool isShared = count > 1, hasLegend = layout->flanks.has_value();
    const SaltStyle colors = look.core(count);
    const QRectF l = layout->timeline, r = layout->scaleFor(std::max(count, 1));
    timeline = l;
    const QPointF o;
    const auto below = [](const QRectF &rect, double up) { return rect.bottom() - up; };
    // Under the chart the line of words above the timeline is empty. Elsewhere it starts at the edge of the screen.
    const bool isLeft = hasLegend || layout->isOnLeft(l);
    const double near = isLeft ? l.left() : l.right(), far = isLeft ? l.right() : l.left();
    const E nearEdge = isLeft ? E::Left : E::Right, farEdge = isLeft ? E::Right : E::Left;
    put(date, o, near, below(l, Layout::titleLine), nearEdge);
    put(span, o, near, below(l, Layout::titleLine), nearEdge);
    // Under the chart there is no room above the line, and the panel names the run.
    put(percent, o, hasLegend ? l.center().x() : far, below(l, hasLegend ? Layout::dateLine : Layout::titleLine), hasLegend ? E::Center : farEdge);
    hide(run, hasLegend);
    put(run, o, near, below(l, Layout::titleLine + (layout->statistics ? 0 : Layout::line)), nearEdge);
    // The color scale, where there is no legend beside the globe.
    const bool hasScale = !hasLegend && layout->shows(Panel::Legend);
    for (Piece *p : {title, unit, scaleNote}) hide(p, !hasScale);
    for (int i = 0; i < 2; ++i) {
        hide(bars[i], !hasScale || i >= count);
        hide(barNames[i], !hasScale || !isShared);
    }
    divide();
    put(first, o, l.left(), below(l, Layout::dateLine));
    put(last, o, l.right(), below(l, Layout::dateLine), E::Right);
    const bool datesOnLeft = layout->isOnLeft(l);
    put(note, o, datesOnLeft ? l.left() : l.right(), below(l, Layout::noteLine), datesOnLeft ? E::Left : E::Right);
    const QRectF block = layout->sources.value_or(l);
    const bool creditOnLeft = layout->isOnLeft(block);
    put(credit, o, creditOnLeft ? block.left() : block.right(), layout->creditLine(), creditOnLeft ? E::Left : E::Right);
    const QPointF credits = layout->sources ? snapped(layout->sources->topLeft()) : QPointF();
    const bool creditsOnLeft = !layout->sources || layout->isOnLeft(*layout->sources);
    for (int i = 0; i < 5; ++i) {
        put(sources[i], credits, creditsOnLeft ? 0 : layout->sources->width(), Layout::lowerLine(i), creditsOnLeft ? E::Left : E::Right);
        hide(sources[i], !layout->hasFullCredit());
    }
    const QPointF side = layout->flanks ? snapped(layout->flanks->second.topLeft()) : QPointF();
    const double number0 = Layout::sideNumber[0];
    const bool loadingOnLeft = layout->flanks && layout->isOnLeft(layout->flanks->second);
    const double sideAt = loadingOnLeft ? 0 : Layout::sideWidth;
    const E sideEdge = loadingOnLeft ? E::Left : E::Right;
    put(loadingName, side, sideAt, Layout::sideLabel[0], sideEdge);
    put(loadingPercent, side, sideAt, number0, sideEdge);
    for (int i = 0; i < 3; ++i) put(loadingCount[i], side, sideAt, number0 + 26 + i * Layout::line, sideEdge);
    const bool scaleOnLeft = layout->isOnLeft(r);
    const double outer = scaleOnLeft ? r.left() : r.right(), inner = scaleOnLeft ? r.right() : r.left();
    const E outerEdge = scaleOnLeft ? E::Left : E::Right, innerEdge = scaleOnLeft ? E::Right : E::Left;
    put(banner, o, outer, r.top() - 22, outerEdge);
    const double titleLine = below(r, Layout::titleLine + (std::max(count, 1) - 1) * Layout::barHeight);
    put(title, o, outer, titleLine, outerEdge);
    put(unit, o, inner, titleLine, innerEdge);
    put(scaleNote, o, outer, below(r, Layout::noteLine), outerEdge);
    // Where the date would be.
    if (const auto &r = layout->statistics)
        put(word, o, layout->isOnLeft(*r) ? r->left() : r->right(), r->top() + Layout::upperLine(0), layout->isOnLeft(*r) ? E::Left : E::Right);

    // The first bar is on top. Two bars leave room for their names.
    const double left = isShared ? r.left() + 62 : r.left(), width = r.right() - left;
    for (int i = 0; i < std::min(count, 2); ++i) {
        const double middle = below(r, Layout::track + std::max(count - 1 - i, 0) * Layout::barHeight);
        const QRectF area(left, middle - 6.5, width, 13);
        QImage image = canvas(area.size());
        const Species layer = arranged[i];
        const auto ocean = look.ocean();
        rounded(image, 2 * k, k, look.rule(0.35), [&](QPainter &p, const QRectF &all) {
            // Blended in linear light over the globe's own ocean color, as the shader does it.
            constexpr int stops = 48;
            QLinearGradient gradient(all.topLeft(), all.topRight());
            for (int stop = 0; stop <= stops; ++stop) {
                const float t = float(stop) / stops;
                float c[4], mixed[3];
                salt_color(colors, species::core(layer), salt_scale_value(species::core(layer), t), c);
                for (int j = 0; j < 3; ++j) mixed[j] = toSRGB(toLinear(ocean[j]) * (1 - c[3]) + toLinear(c[j]) * c[3]);
                gradient.setColorAt(t, QColor::fromRgbF(mixed[0], mixed[1], mixed[2]));
            }
            p.fillRect(all, gradient);
        });
        picture(bars[i], area, image);
        put(barNames[i], o, r.left(), middle + 4);
    }
    const float end = top.value_or(species::top(s)), start = isShared ? 0 : species::bottom(s);
    const auto values = isShared ? species::sharedTicks() : species::ticks(s);
    for (size_t i = 0; i < ticks.size(); ++i) {
        const bool used = i < values.size();
        hide(ticks[i].line, !hasScale || !used);
        hide(ticks[i].text, !hasScale || !used);
        if (!used) continue;
        const float value = values[i];
        const double x = left + width * (isShared ? std::cbrt(value / end) : salt_scale_position(species::core(s), value));
        box(ticks[i].line, {std::min(std::max(x - 0.5, left), r.right() - 1), below(r, Layout::track - 6.5), 1, 4}, look.ink(0.5));
        put(ticks[i].text, o, value == start ? left : value == end ? r.right() : x, below(r, Layout::dateLine),
            value == start ? E::Left : value == end ? E::Right : E::Center);
    }
    written.reset();
    drawnTo.reset();
}

/// Solid for the analysis, dashed for the forecast.
void Panels::divide() {
    const QRectF l = timeline;
    const double end = l.width() * (window ? window->boundary() : 1), y = l.bottom() - Layout::track;
    box(track, {l.left(), y - 1, end, 2}, look.rule(0.22));
    drawnLoaded.reset();
    picture(loaded, {}, QImage());
    const bool hidden = !window || !window->run;
    for (Piece *p : {ahead, aheadFill, mark, markDate}) hide(p, hidden);
    if (hidden) return;
    picture(ahead, {l.left() + end, y - 1, l.width() - end, 2}, dashes(canvas({l.width() - end, 2}), l.width() - end, k, look.rule(0.5)));
    box(mark, {l.left() + end - 0.75, y - 6, 1.5, 12}, look.ink(0.9));
    put(markDate, QPointF(), l.left() + end, l.bottom() - Layout::dateLine, E::Right);
}

void Panels::updateLabels(const Moment &moment, const std::optional<QString> &status) {
    // The forecast has its own fields and is not part of what a first load waits for.
    std::optional<int> here;
    if (moment.loaded) {
        int sum = 0;
        for (auto [a, b] : *moment.loaded) sum += std::max(std::min(b, FieldWindow::count - 1) - a + 1, 0);
        here = sum;
    } else if (!moment.isWaiting) here = std::nullopt;
    else here = 0;
    const Written words{moment.window, moment.label, moment.run, status, moment.isWaiting, here, isNoted};
    // Whole half-points keep this from redrawing on every frame.
    const double to = std::round(timeline.width() * moment.phase * 2) / 2;
    if (moment.window != window) {
        window = moment.window;
        divide();
        written.reset();
        drawnTo.reset();
    }
    const QRectF l = timeline;
    const double y = l.bottom() - Layout::track;
    if (moment.loaded != drawnLoaded) {
        drawnLoaded = moment.loaded;
        QImage image = canvas({l.width(), 2});
        const Species s = arranged[0];
        const QColor played = arranged.size() > 1 ? look.ink(0.65) : species::color(s, species::accent(s), 0.75, look.core(1));
        const double step = l.width() / (moment.window ? moment.window->intervals() : 1);
        {
            QPainter p(&image);
            p.setRenderHint(QPainter::Antialiasing);
            p.scale(k, k);
            p.setPen(QPen(played, 2, Qt::SolidLine, Qt::FlatCap));
            // A field alone is a short mark.
            if (moment.loaded)
                for (auto [a, b] : *moment.loaded)
                    p.drawLine(QPointF(std::max(a - 0.4, 0.0) * step, 1), QPointF(std::min((b + 0.4) * step, l.width()), 1));
        }
        picture(loaded, {l.left(), y - 1, l.width(), 2}, image);
    }
    // What has played says nothing about what is here, so only one of the two is drawn.
    hide(loaded, !moment.loaded);
    hide(fill, moment.loaded.has_value());
    hide(knob, moment.isWaiting);
    const bool forecast = moment.run.has_value();
    // The panel says Forecast itself. With no panels the globe may be close, so keep to the edge of the screen.
    hide(banner, !(forecast && !layout->method));
    // Dates are formatted only when something they say has changed, not on every frame.
    if (!written || !(*written == words)) {
        if (written && written->run != words.run) drawnTo.reset();
        written = std::make_shared<const Written>(words);
        const bool hasPanels = layout->statistics.has_value(), hasLegend = layout->flanks.has_value();
        const QString waiting = u("Waiting for NASA data");
        say(date, hasPanels ? QString() : moment.label.value_or(waiting));
        say(span, !hasPanels ? QString() : !moment.label ? waiting : hasLegend || forecast ? QString()
                  : QString::asprintf("%d days", FieldWindow::days) + (moment.window && moment.window->run ? u(", then 5 of forecast") : QString()));
        say(run, !moment.run ? QString() : isNoted ? u("Forecast, run started ") + moment.run->label() : u("Forecast, experimental"));
        say(markDate, moment.window ? moment.window->newest.dayLabel() : QString());
        say(first, moment.window ? moment.window->oldest().dayLabel() : QString());
        say(last, moment.window ? moment.window->last().dayLabel() : QString());
        const bool beside = moment.isWaiting && hasLegend;
        std::optional<QString> problem = status;
        if (problem && problem->startsWith(u("Loading"))) problem.reset();
        tell(here, moment.layers(), problem, beside,
             u(forecast ? "Experimental, for research. Motion is estimated." : "Model output. Between fields it is an estimate."));
    }
    if (drawnTo == to) return;
    drawnTo = to;
    const Species s = arranged[0];
    const bool isShared = arranged.size() > 1;
    const SaltStyle colors = look.core(int(arranged.size()));
    const QColor played = isShared ? look.ink(0.65) : species::color(s, species::accent(s), 0.75, colors);
    const QColor tip = isShared ? look.ink(1) : species::color(s, 1, 1, colors);
    const double end = l.width() * (window ? window->boundary() : 1);
    box(fill, {l.left(), y - 1, std::min(to, end), 2}, played);
    if (window && window->run) {
        const double width = l.width() - end, shown = std::max(to - end, 0.0);
        // Made once for each run, then only as much of it is shown as has played.
        if (aheadFill->image.isNull() || aheadFill->color != tip || aheadFill->image.width() != canvas({width, 2}).width()) {
            picture(aheadFill, {l.left() + end, y - 1, width, 2}, dashes(canvas({width, 2}), width, k, faded(tip, 0.9)));
            aheadFill->color = tip;
        }
        const QRectF source(0, 0, std::min(std::round(shown * k), double(aheadFill->image.width())), aheadFill->image.height());
        aheadFill->source = source;
        aheadFill->rect = {std::round((l.left() + end) * k), std::round((y - 1) * k), source.width(), source.height()};
        changed = true;
    }
    // Hollow in the forecast.
    QImage dot = canvas({8, 8});
    {
        QPainter p(&dot);
        p.setRenderHint(QPainter::Antialiasing);
        p.setBrush(forecast ? look.pageColor() : tip);
        p.setPen(forecast ? QPen(tip, 1.5 * k) : QPen(Qt::NoPen));
        const double inset = forecast ? 0.75 * k : 0;
        p.drawEllipse(QRectF(dot.rect()).adjusted(inset, inset, -inset, -inset));
    }
    if (knob->image == dot) dot = knob->image;
    picture(knob, {l.left() + to - 4, y - 4, 8, 8}, dot);
}

/// How much of a first load is here: large beside the globe while there is nothing else to show, else at the timeline.
void Panels::tell(std::optional<int> here, const std::vector<Species> &layers, std::optional<QString> problem, bool beside, const QString &usual) {
    const QString name = layers.size() > 1 ? show::name(Show::Together) : species::name(layers[0]);
    const QString share = here ? QString::asprintf("%d%%", *here * 100 / FieldWindow::count) : QString();
    const QString count = here ? QString::asprintf("%d of %d fields", *here, FieldWindow::count) : QString();
    const bool usually = beside || !here;
    say(percent, usually ? QString() : share);
    color(note, look.ink(usually ? quiet : 1));
    say(note, usually ? usual : problem ? *problem : u("Loading ") + name.toLower() + u(", ") + count);
    hide(loadingName, !beside);
    hide(loadingPercent, !beside);
    for (Piece *p : loadingCount) hide(p, !beside);
    if (!beside) return;
    say(loadingName, problem ? name + u(" so far") : u("Loading ") + name.toLower());
    say(loadingPercent, share);
    QStringList lines{count};
    if (problem) lines << broken(*problem, loadingCount[0], Layout::sideWidth);
    for (int i = 0; i < 3; ++i) say(loadingCount[i], lines.value(i));
}
