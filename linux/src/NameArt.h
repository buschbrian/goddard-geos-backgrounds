#pragma once
// Port of NameArt in PlacesLayer.swift. Each picture is drawn once, and then only moved.
#include "Look.h"
#include <QFont>
#include <QImage>
#include <QString>

class NameArt {
public:
    static constexpr double halo = 2;

    /// size in text points. Inter, else the system sans. A home's name is in a color of its own. The digits of a value that changes have one width.
    NameArt(double size, int weight, bool isHome = false, bool isNumber = false);

    double height() const { return lineHeight; }
    double width(const QString &) const;
    /// With a rim of `halo` around the words' box. A pixel of the picture is one of the screen's.
    QImage name(const QString &, const Look &, double pixelsPerPoint) const;
    /// Words without a rim, from their ink's left edge, with the baseline ascent() below the top.
    QImage line(const QString &, const QColor &, double pixelsPerPoint) const;
    double ascent() const { return rise; }
    static QImage dot(double radius, const Look &, double pixelsPerPoint, bool isHome = false);
    static QImage ring(double radius, const Look &, double pixelsPerPoint);

private:
    QFont font;        // 16 times the size, so that no glyph is rounded to a pixel
    double lineHeight, descent, rise;
    bool isHome;
};
