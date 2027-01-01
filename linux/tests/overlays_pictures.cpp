// The names over a plain page, set up as one of the Mac app's stills, and the cost of a frame.
//   overlays_pictures OUT.png WIDTHxHEIGHT PHASE [--theme day] [--from north] [--layer salt] [--span N] [--events FILE] [--mac STILL.png] [--bench]
// The screen's scale is Qt's, so set QT_SCALE_FACTOR for @2.
#include "PlacesItem.h"
#include <QFile>
#include <QGuiApplication>
#include <QImage>
#include <QPainter>
#include <QQuickWindow>
#include <QTimeZone>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <numbers>

namespace {
struct Timed : PlacesItem {
    using PlacesItem::PlacesItem;
    using PlacesItem::updatePaintNode;
};

double gray(const QImage &image, double x, double y)
{
    const int i = int(std::floor(x)), j = int(std::floor(y));
    const double u = x - i, v = y - j;
    auto at = [&](int a, int b) { return double(qGray(image.pixel(std::clamp(a, 0, image.width() - 1), std::clamp(b, 0, image.height() - 1)))); };
    return (at(i, j) * (1 - u) + at(i + 1, j) * u) * (1 - v) + (at(i, j + 1) * (1 - u) + at(i + 1, j + 1) * u) * v;
}

/// How far the Mac still's dot is from ours: the shift at which the two discs agree best.
std::pair<QPointF, double> match(const QImage &ours, const QImage &mac, QPointF at, double reach)
{
    auto score = [&](QPointF shift) {
        double n = 0, a = 0, b = 0, aa = 0, bb = 0, ab = 0;
        for (double y = -reach; y <= reach; y += 1)
            for (double x = -reach; x <= reach; x += 1) {
                if (std::hypot(x, y) > reach) continue;
                const double p = gray(ours, at.x() + x - 0.5, at.y() + y - 0.5), q = gray(mac, at.x() + x + shift.x() - 0.5, at.y() + y + shift.y() - 0.5);
                ++n, a += p, b += q, aa += p * p, bb += q * q, ab += p * q;
            }
        const double d = std::sqrt(std::max(aa - a * a / n, 0.0) * std::max(bb - b * b / n, 0.0));
        return d > 0 ? (ab - a * b / n) / d : 0;
    };
    QPointF best;
    double top = -2;
    for (int j = -24; j <= 24; ++j)
        for (int i = -24; i <= 24; ++i)
            if (const double s = score({i / 4.0, j / 4.0}); s > top) top = s, best = {i / 4.0, j / 4.0};
    return {best, top};
}
}

int main(int argc, char **argv)
{
    qputenv("QT_QPA_PLATFORM", "offscreen");
    qputenv("QT_QUICK_BACKEND", "software");
    QGuiApplication app(argc, argv);
    const QStringList args = app.arguments();
    if (args.size() < 4) return 2;
    auto option = [&](const char *name, const QString &otherwise = {}) {
        const qsizetype i = args.indexOf(name);
        return i < 0 ? otherwise : args.value(i + 1);
    };
    const QSize size(args[2].section('x', 0, 0).toInt(), args[2].section('x', 1, 1).toInt());
    const double phase = args[3].toDouble(), span = option("--span", "1").toDouble();

    ScreenState state;
    state.look.theme = look::theme(option("--theme", "night")).value();
    state.look.tilt = look::tilt(option("--from", "south")).value();
    if (const QString city = option("--city"); !city.isEmpty()) {
        const auto at = places::coordinates(city.section('=', 0, 0)).value();
        state.ownCities = {{city.section('=', 1), at.first, at.second}};
    }
    state.size = size;
    state.free = QRectF(0, 34, size.width(), size.height() - 104);
#if __has_include("Arrangement.h")
    if (args.contains("--swap")) state.arrangement.swapped = {Row::Top, Row::Middle, Row::Bottom};
    const Layout layout(state.size, state.free, state.arrangement);
#else
    const Layout layout(state.size, state.free);
#endif
    state.center = layout.center;
    state.radius = layout.radius;
    state.moment.species = species::named(option("--layer", "salt")).value();
    state.moment.phase = phase;
    state.moment.window = FieldWindow{*ModelStep::at(QDateTime::fromString("2026-12-31T13:30:00Z", Qt::ISODate)), std::nullopt};
    state.moment.saltOpacity = 1;
    state.moment.longitude = -150 - 360 * phase * span;

    QQuickWindow window;
    window.setColor(state.look.pageColor());
    window.resize(size);
    auto *item = new Timed(window.contentItem());
    item->setSize(size);
    state.scale = window.effectiveDevicePixelRatio();
    const QString list = option("--events");
    if (!list.isEmpty()) {
        QFile file(list);
        if (!file.open(QIODevice::ReadOnly)) return 2;
        item->setEvents(eventfeed::decode(file.readAll()));
    }
    item->setStill(true);
    item->setState(state);
    window.show();
    const QImage picture = window.grabWindow();
    if (!picture.save(args[1])) return 1;

    std::printf("%s zoom %.2f scale %.0f:", qPrintable(args[1].section('/', -1)), layout.zoom, state.scale);
    for (const Shown &city : item->cities()) std::printf(" %s %.2f;", qPrintable(city.name), city.opacity);
    for (const Shown &event : item->events()) std::printf(" [%s] %.2f;", qPrintable(event.name), event.opacity);
    std::printf("\n");

    if (const QString still = option("--mac"); !still.isEmpty()) {
        const QImage mac = QImage(still).convertToFormat(QImage::Format_RGB32), ours = picture.convertToFormat(QImage::Format_RGB32);
        const double ppp = state.scale * layout.zoom;
        double worst = 0;
        int dots = 0;
        QImage pair(mac.width() * 2, mac.height(), QImage::Format_RGB32);
        QPainter painter(&pair);
        painter.drawImage(0, 0, mac);
        painter.drawImage(mac.width(), 0, ours);
        for (const Shown &city : item->cities()) {
            if (city.opacity < 0.9) continue;
            const auto [shift, score] = match(ours, mac, city.anchor * ppp, 4 * ppp);
            const double off = std::hypot(shift.x(), shift.y());
            std::printf("  %-16s off %.2f px (%+.2f %+.2f), likeness %.2f\n", qPrintable(city.name), off, shift.x(), shift.y(), score);
            worst = std::max(worst, off);
            ++dots;
        }
        std::printf("  %d dots, worst %.2f px\n", dots, worst);
        pair.save(args[1].chopped(4) + "-beside.png");
    }

    if (args.contains("--bench")) {
        // A loop of 240 seconds at 120 frames a second, as costOfNames does.
        item->setStill(false);
        QSGNode *node = nullptr;
        std::vector<double> state_ms, paint_ms;
        QElapsedTimer pace, clock;
        pace.start();
        for (int frame = 0; frame < 28'800; ++frame) {
            const double at = frame / 28'800.0;
            state.moment.phase = at;
            state.moment.longitude = -150 - 360 * at;
            clock.start();
            item->setState(state);
            const double first = clock.nsecsElapsed() / 1e6;
            node = item->updatePaintNode(node, nullptr);
            state_ms.push_back(first);
            paint_ms.push_back(clock.nsecsElapsed() / 1e6 - first);
        }
        clock.start();
        for (int i = 0; i < 10'000; ++i) item->setState(state);
        const double idle = clock.nsecsElapsed() / 1e6 / 10'000;
        delete node;
        for (auto *ms : {&state_ms, &paint_ms}) {
            const double later = *std::max_element(ms->begin() + 120, ms->end());
            std::sort(ms->begin(), ms->end());
            std::printf("COST %s: median %.4f ms, 99.9%% %.4f ms, max %.4f ms, %.4f ms after the first second\n", ms == &state_ms ? "setState" : "updatePaintNode",
                        (*ms)[14'400], (*ms)[28'771], ms->back(), later);
        }
        std::printf("COST unchanged setState: %.5f ms\n", idle);
    }
    return 0;
}
