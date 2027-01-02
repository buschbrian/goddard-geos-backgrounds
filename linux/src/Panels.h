#pragma once
// Port of PanelsLayer.swift and LabelsLayer.swift: everything written beside the globe, as a fixed list of pieces.
// A piece is a line of text, a picture or a plain rectangle, placed in text points from the top left of the screen.
#include "Layout.h"
#include "ScreenState.h"
#include <QFont>
#include <QStringList>
#include <QImage>
#include <array>
#include <deque>
#include <functional>

class StatsCache;

struct Piece {
    enum Kind { Text, Picture, Box };
    enum Edge { Left, Center, Right };
    /// Each group shows and fades as one. Dates is the timeline with its words. Credit is the short one, which cannot be turned off.
    enum Group { Labels, Dates, Data, Statistics, Forecast, Credit, GroupCount };

    Kind kind = Box;
    Group group = Labels;
    bool hidden = false;
    QRectF rect;                 // device pixels
    QColor color;
    QImage image;                // of a text or picture, in device pixels. Its size is that of rect unless source says otherwise
    QRectF source;               // the part of the image shown, if not all

    // Text only.
    QString text;
    int size = 13;
    QFont::Weight weight = QFont::Normal;
    double x = 0, baseline = 0;
    Edge edge = Left;            // x and baseline are in points from the top left of the screen
    QRectF glyphs;               // what is seen, from the start of the baseline
    QPoint offset;               // of the image from there, device pixels
    QRectF ink;                  // what is seen, in points from the top left of the screen
    double seenBaseline = 0;     // the same
};

class Panels {
public:
    /// The statistics of a layer.
    using Statistics = std::function<StatsCache &(Species)>;

    explicit Panels(const Look & = {});
    /// True when anything to draw has changed. Does next to nothing otherwise.
    bool update(const ScreenState &, const Statistics &);

    const std::deque<Piece> &pieces() const { return all; }
    double opacity(Piece::Group g) const { return groups[g]; }
    QRectF sparkline() const { return chartArea; }   // points from the top left of the screen

private:
    struct Column { Piece *name, *mean, *peak, *place, *share, *line, *marker; };
    struct Row { Piece *label; std::array<Piece *, 2> values; };
    struct Tick { Piece *line, *text; };
    struct Mark { Piece *across, *up; };

    std::deque<Piece> all;
    std::array<double, Piece::GroupCount> groups{};

    Piece *subject, *source, *center, *more, *day, *time, *average, *computed, *computedBelow, *spans, *range, *leftRule, *headRule, *rightRule;
    std::array<std::pair<Piece *, Piece *>, 6> facts;
    std::array<Piece *, 4> method;
    std::array<Row, 4> rows;
    std::array<Column, 2> columns;
    std::array<std::pair<Piece *, Piece *>, 2> large;
    Piece *measureName, *upName, *legendNote, *legend;
    std::array<Mark, 7> marks;

    Piece *date, *span, *percent, *run, *first, *last, *markDate, *note, *credit, *banner, *title, *unit, *scaleNote, *word;
    std::array<Piece *, 5> sources;
    Piece *loadingName, *loadingPercent;
    std::array<Piece *, 3> loadingCount;
    Piece *track, *loaded, *ahead, *fill, *aheadFill, *mark, *knob;
    std::array<Piece *, 2> bars, barNames;
    std::array<Tick, 7> ticks;

    std::optional<Layout> layout;
    /// The home city, whose own line the chart shows unless the global mean was chosen.
    std::optional<Place> home;
    Look look;
    Arrangement arrangement;
    QSizeF screen;
    QRectF free;
    double scale = 1, k = 1, zoom = 1;     // k: device pixels to a text point
    std::vector<Species> arranged;
    std::optional<float> top;
    std::vector<float> tickValues;
    bool hasMarker[2] = {};
    std::optional<FieldWindow> window;
    QRectF timeline, chartArea;
    bool isNoted = false;
    struct Written;
    std::shared_ptr<const Written> written;
    struct Numbers;
    std::shared_ptr<const Numbers> numbers;
    std::optional<double> drawnTo;
    std::optional<std::vector<std::pair<int, int>>> drawnLoaded;
    bool changed = false;

    void arrange(int species);
    void show(const std::vector<Species> &);
    void showLabels(std::optional<float> sharedTop);
    void placeLabels();
    void divide();
    void updatePanels(const Moment &, const Statistics &, Engine *);
    void updateLabels(const Moment &, const std::optional<QString> &status);
    void tell(std::optional<int> here, const std::vector<Species> &, std::optional<QString> problem, bool beside, const QString &usual);

    Piece *add(Piece::Group, Piece::Kind);
    Piece *text(Piece::Group, const QString & = {}, int size = int(Layout::text), QFont::Weight = QFont::Normal, double alpha = 0.9);
    void say(Piece *, const QString &);
    void color(Piece *, const QColor &);
    void put(Piece *, QPointF panel, double x, double baseline, Piece::Edge = Piece::Left);
    void settle(Piece *, bool redraw);
    void box(Piece *, const QRectF &points, const QColor &);
    void picture(Piece *, const QRectF &points, const QImage &);
    void hide(Piece *, bool);
    QImage canvas(const QSizeF &points) const;
    QPointF snapped(QPointF) const;
};
