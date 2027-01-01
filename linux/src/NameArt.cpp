#include "NameArt.h"
#include <QFontDatabase>
#include <QFontMetricsF>
#include <QPainter>
#include <QPainterPath>
#include <cmath>

static constexpr double fine = 16;

NameArt::NameArt(double size, int weight)
{
    font.setFamily(QFontDatabase::hasFamily("Inter") ? "Inter" : QFontDatabase::systemFont(QFontDatabase::GeneralFont).family());
    font.setStyleHint(QFont::SansSerif);
    font.setPixelSize(int(std::lround(size * fine)));
    font.setWeight(QFont::Weight(weight));
    font.setHintingPreference(QFont::PreferNoHinting);
    const QFontMetricsF metrics(font);
    descent = metrics.descent() / fine;
    rise = metrics.ascent() / fine;
    lineHeight = std::ceil((metrics.ascent() + metrics.descent()) / fine);
}

double NameArt::width(const QString &name) const
{
    return std::ceil(QFontMetricsF(font).horizontalAdvance(name) / fine);
}

/// A rim in the color of the page keeps the ink readable over any field, without a box that hides it.
static QColor rim(const Look &look)
{
    QColor color = look.pageColor();
    color.setAlphaF(0.8f);
    return color;
}

template <class Body> static QImage picture(double width, double height, double pixelsPerPoint, Body body)
{
    QImage image(int(std::ceil(width * pixelsPerPoint)), int(std::ceil(height * pixelsPerPoint)), QImage::Format_RGBA8888_Premultiplied);
    image.fill(Qt::transparent);
    QPainter painter(&image);
    painter.setRenderHint(QPainter::Antialiasing);
    painter.scale(pixelsPerPoint, pixelsPerPoint);
    body(painter);
    return image;
}

QImage NameArt::name(const QString &name, const Look &look, double pixelsPerPoint) const
{
    const double w = width(name) + 2 * halo, h = lineHeight + 2 * halo;
    return picture(w, h, pixelsPerPoint, [&](QPainter &p) {
        // From the bottom of the picture, which may be a fraction of a pixel taller than asked.
        const double baseline = std::ceil(h * pixelsPerPoint) / pixelsPerPoint - halo - descent;
        QPainterPath letters;
        letters.addText(0, 0, font, name);
        const QPainterPath path = QTransform(1 / fine, 0, 0, 1 / fine, halo, baseline).map(letters);
        p.strokePath(path, QPen(rim(look), 2 * halo, Qt::SolidLine, Qt::FlatCap, Qt::RoundJoin));
        p.fillPath(path, look.ink(1));
    });
}

QImage NameArt::line(const QString &text, const QColor &color, double pixelsPerPoint) const
{
    QPainterPath letters;
    letters.addText(0, 0, font, text);
    return picture(width(text) + 1, lineHeight + 1, pixelsPerPoint, [&](QPainter &p) {
        p.fillPath(QTransform(1 / fine, 0, 0, 1 / fine, -letters.boundingRect().left() / fine, rise).map(letters), color);
    });
}

QImage NameArt::dot(double radius, const Look &look, double pixelsPerPoint)
{
    const double side = 2 * (radius + halo);
    return picture(side, side, pixelsPerPoint, [&](QPainter &p) {
        const QRectF box(0, 0, side, side);
        p.setPen(Qt::NoPen);
        p.setBrush(rim(look));
        p.drawEllipse(box.adjusted(0.5, 0.5, -0.5, -0.5));
        p.setBrush(look.ink(1));
        p.drawEllipse(box.adjusted(halo, halo, -halo, -halo));
    });
}

QImage NameArt::ring(double radius, const Look &look, double pixelsPerPoint)
{
    const double side = 2 * (radius + halo);
    return picture(side, side, pixelsPerPoint, [&](QPainter &p) {
        const QRectF circle = QRectF(0, 0, side, side).adjusted(halo + 1, halo + 1, -halo - 1, -halo - 1);
        p.setBrush(Qt::NoBrush);
        p.setPen(QPen(rim(look), 2 + 2 * halo - 1));
        p.drawEllipse(circle);
        p.setPen(QPen(look.ink(1), 2));
        p.drawEllipse(circle);
    });
}
