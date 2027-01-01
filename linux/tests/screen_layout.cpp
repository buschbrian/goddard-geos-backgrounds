#include "Layout.h"
#include <QTest>
#include <cmath>
#include <vector>

class LayoutTest : public QObject {
    Q_OBJECT
private slots:
    void panelsStayClearOfTheGlobe() {
        const std::vector<std::pair<QSizeF, bool>> cases{{{1512, 982}, true}, {{1800, 1169}, true}, {{1470, 956}, true}, {{3440, 1440}, true},
            {{1920, 1080}, true}, {{1080, 1920}, true}, {{1280, 800}, true}, {{1440, 900}, true}, {{1024, 768}, false}, {{800, 600}, false}};
        for (const auto &[size, hasPanels] : cases) {
            const Layout l(size, QRectF(0, 34, size.width(), size.height() - 104));
            const QByteArray what = QByteArray::number(size.width()) + "x" + QByteArray::number(size.height());
            QVERIFY2(l.data.has_value() == hasPanels, what);
            QVERIFY2(l.flanks.has_value() == (hasPanels && size.width() > size.height()), what);
            QVERIFY2(l.zoom >= 0.849 && l.zoom <= 1.601, what);
            for (int bars = 1; bars <= 2; ++bars) {
                std::vector<QRectF> all{l.timeline};
                if (!l.flanks) all.push_back(l.scaleFor(bars));
                for (const auto &r : {l.chart, l.sources, l.data, l.statistics, l.method})
                    if (r) all.push_back(*r);
                if (l.flanks) all.insert(all.end(), {l.flanks->first, l.flanks->second});
                for (size_t i = 0; i < all.size(); ++i) {
                    const QRectF r(all[i].topLeft() * l.zoom, all[i].size() * l.zoom);
                    const double x = std::min(std::max(l.center.x(), r.left()), r.right()), y = std::min(std::max(l.center.y(), r.top()), r.bottom());
                    const QByteArray which = what + " " + QByteArray::number(qulonglong(i));
                    QVERIFY2(std::hypot(x - l.center.x(), y - l.center.y()) > l.radius, which);
                    QVERIFY2(r.left() >= 0 && r.right() <= size.width() && r.top() >= 34 && r.bottom() <= size.height() - 70, which);
                    for (size_t j = i + 1; j < all.size(); ++j) QVERIFY2(!all[j].intersects(all[i]), which);
                }
            }
        }
    }
};

QTEST_APPLESS_MAIN(LayoutTest)
#include "screen_layout.moc"
