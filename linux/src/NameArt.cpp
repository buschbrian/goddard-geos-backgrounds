#include "NameArt.h"
#include <QFontDatabase>
#include <QFontMetricsF>
#include <QPainter>
#include <QPainterPath>
#include <algorithm>
#include <cmath>
#include <vector>

static constexpr double fine = 16;

NameArt::NameArt(double size, int weight, bool isHome, bool isNumber) : isHome(isHome)
{
    font.setFamily(QFontDatabase::hasFamily("Inter") ? "Inter" : QFontDatabase::systemFont(QFontDatabase::GeneralFont).family());
    font.setStyleHint(QFont::SansSerif);
    font.setPixelSize(int(std::lround(size * fine)));
    font.setWeight(QFont::Weight(weight));
    font.setHintingPreference(QFont::PreferNoHinting);
    if (isNumber) font.setFeature(QFont::Tag("tnum"), 1);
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

/// A disc of `radius` pixels around every pixel of the words, in the rim's color. Stroking their outlines looks the
/// same but takes several milliseconds a name, which a frame does not have.
static void spread(const QImage &words, double radius, const QColor &color, QImage &onto)
{
    struct Tap { int x, y, weight; };
    std::vector<Tap> disc;
    const int reach = int(std::ceil(radius));
    for (int y = -reach; y <= reach; ++y)
        for (int x = -reach; x <= reach; ++x)
            if (const double w = std::min(radius + 0.5 - std::hypot(x, y), 1.0); w > 0) disc.push_back({x, y, int(w * 256)});
    std::vector<uchar> cover(size_t(onto.width()) * onto.height());
    for (int y = 0; y < words.height(); ++y)
        for (int x = 0; x < words.width(); ++x) {
            const int a = qAlpha(words.pixel(x, y));
            if (!a) continue;
            for (const Tap &tap : disc) {
                const int i = x + tap.x, j = y + tap.y;
                if (i < 0 || j < 0 || i >= onto.width() || j >= onto.height()) continue;
                uchar &at = cover[size_t(j) * onto.width() + i];
                at = std::max(at, uchar(a * tap.weight >> 8));
            }
        }
    for (int y = 0; y < onto.height(); ++y) {
        uchar *row = onto.scanLine(y);
        for (int x = 0; x < onto.width(); ++x) {
            const float a = color.alphaF() * cover[size_t(y) * onto.width() + x] / 255.f;
            const float rgba[] = {color.redF() * a, color.greenF() * a, color.blueF() * a, a};
            for (int c = 0; c < 4; ++c) row[4 * x + c] = uchar(std::lround(rgba[c] * 255));
        }
    }
}

QImage NameArt::name(const QString &name, const Look &look, double pixelsPerPoint) const
{
    const double w = width(name) + 2 * halo, h = lineHeight + 2 * halo;
    // From the bottom of the picture, which may be a fraction of a pixel taller than asked.
    const double baseline = std::ceil(h * pixelsPerPoint) / pixelsPerPoint - halo - descent;
    QPainterPath letters;
    letters.addText(0, 0, font, name);
    const QPainterPath path = QTransform(1 / fine, 0, 0, 1 / fine, halo, baseline).map(letters);
    const QImage words = picture(w, h, pixelsPerPoint, [&](QPainter &p) { p.fillPath(path, isHome ? look.home() : look.ink(1)); });
    QImage out(words.size(), words.format());
    spread(words, halo * pixelsPerPoint, rim(look), out);
    QPainter(&out).drawImage(0, 0, words);
    return out;
}

QImage NameArt::line(const QString &text, const QColor &color, double pixelsPerPoint) const
{
    QPainterPath letters;
    letters.addText(0, 0, font, text);
    const QRectF ink = letters.boundingRect();
    // No wider than the ink, so that words at the right edge of the screen end there.
    return picture(ink.width() / fine, lineHeight + 1, pixelsPerPoint, [&](QPainter &p) {
        p.fillPath(QTransform(1 / fine, 0, 0, 1 / fine, -ink.left() / fine, rise).map(letters), color);
    });
}

QImage NameArt::dot(double radius, const Look &look, double pixelsPerPoint, bool isHome)
{
    const double side = 2 * (radius + halo);
    return picture(side, side, pixelsPerPoint, [&](QPainter &p) {
        const QRectF box(0, 0, side, side);
        p.setPen(Qt::NoPen);
        p.setBrush(rim(look));
        p.drawEllipse(box.adjusted(0.5, 0.5, -0.5, -0.5));
        p.setBrush(isHome ? look.home() : look.ink(1));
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
