// PanelsItem over a plain page, for the cases the Mac stills in /ref/mac show. Writes to linux/build/compare.
#include "FieldStore.h"
#include "PanelsItem.h"
#include "StatsCache.h"
#include <QDir>
#include <QPainter>
#include <QQuickWindow>
#include <QTest>

namespace {
const QString reference = qEnvironmentVariable("GEOS_REF", "/ref");
}

class PictureTest : public QObject {
    Q_OBJECT
private slots:
    /// A screen that has changed looks as one made for that moment would.
    void aChangedItemIsDrawnAgain() {
        if (!QDir(reference + "/data").exists()) QSKIP("No reference fields");
        Engine engine({std::make_shared<FieldStore>(Species::Salt, reference + "/data/fields", true)}, Show::Salt);
        const QSizeF size(1440, 900);
        ScreenState state;
        state.engine = &engine;
        state.size = size;
        state.free = QRectF(QPointF(), size);
        const auto at = [&](double phase, bool panels) {
            engine.seek(phase);
            state.moment = engine.advance(0);
            state.showsPanels = panels;
            engine.statistics(Species::Salt).computeNow(*engine.window());
        };
        QQuickWindow window;
        window.setColor(state.look.pageColor());
        window.resize(size.toSize());
        PanelsItem item(window.contentItem());
        item.setSize(size);
        at(0.3, true);
        item.setState(state);
        window.show();
        const QImage before = window.grabWindow();
        at(0.3, false);
        item.setState(state);
        QImage hidden = window.grabWindow();
        // Only the short credit is left.
        for (const Piece &p : item.panels().pieces())
            if (p.group == Piece::Credit) {
                QPainter painter(&hidden);
                painter.fillRect(p.rect.adjusted(-2, -2, 2, 2), state.look.pageColor());
            }
        QImage page(hidden.size(), hidden.format());
        page.fill(state.look.pageColor());
        QCOMPARE(hidden, page);
        at(0.7, true);
        item.setState(state);
        const QImage after = window.grabWindow();
        QVERIFY(after != before);
        PanelsItem fresh(window.contentItem());
        fresh.setSize(size);
        fresh.setState(state);
        item.setVisible(false);
        QCOMPARE(window.grabWindow(), after);
    }

    void pictures_data() {
        QTest::addColumn<QSizeF>("size");
        QTest::addColumn<double>("scale");
        QTest::addColumn<double>("phase");
        QTest::addColumn<QString>("shown");
        QTest::addColumn<QString>("theme");
        QTest::addColumn<QString>("globe");
        QTest::addColumn<bool>("forecast");
        QTest::addColumn<QString>("hidden");
        QTest::addColumn<QString>("swapped");
        const QSizeF wide(1800, 1169);
        const auto row = [&](const char *name, QSizeF size, double phase, const char *shown = "salt", const char *theme = "night",
                             const char *globe = "lights", double scale = 1, bool forecast = false,
                             const char *hidden = "", const char *swapped = "") {
            QTest::newRow(name) << size << scale << phase << QString(shown) << QString(theme) << QString(globe) << forecast
                                << QString(hidden) << QString(swapped);
        };
        row("salt-lights-south", wide, 0.4);
        row("salt-dark-north", wide, 0.6, "salt", "night", "dark");
        row("salt-day", wide, 0.4, "salt", "day");
        row("rain-outlines", wide, 0.3, "rain", "night", "outlines");
        row("vapor-dusk", wide, 0.5, "vapor", "dusk");
        row("together", wide, 0.6, "together");
        row("salt-tall", {1080, 1920}, 0.6);
        row("salt-small", {1024, 768}, 0.6);
        row("salt-forecast", wide, 0.95, "salt", "night", "lights", 1, true);
        row("salt-lights-noborders", wide, 0.4);
        row("dust-2x", {1512, 982}, 0.5, "dust", "night", "lights", 2);
        row("salt-swapped", wide, 0.6, "salt", "night", "lights", 1, false, "", "top,middle,bottom");
        row("salt-hidden", wide, 0.6, "salt", "night", "lights", 1, false, "legend,chart", "");
    }

    void pictures() {
        if (!QDir(reference + "/data").exists()) QSKIP("No reference fields");
        QFETCH(QSizeF, size);
        QFETCH(double, scale);
        QFETCH(double, phase);
        QFETCH(QString, shown);
        QFETCH(bool, forecast);
        QFETCH(QString, theme);
        QFETCH(QString, globe);
        QFETCH(QString, hidden);
        QFETCH(QString, swapped);
        const Show show = *show::named(shown);
        std::vector<std::shared_ptr<FieldStore>> stores;
        for (Species s : show::species(show))
            stores.push_back(std::make_shared<FieldStore>(s, reference + "/data/" + species::folderName(s), true));
        Engine engine(stores, show, forecast);
        engine.seek(phase);

        ScreenState state;
        state.engine = &engine;
        state.moment = engine.advance(0);
        state.look.theme = *look::theme(theme);
        state.look.globe = *look::globe(globe);
        for (const QString &name : hidden.split(',', Qt::SkipEmptyParts)) state.arrangement.hidden.insert(*panel::named(name));
        for (const QString &name : swapped.split(',', Qt::SkipEmptyParts)) state.arrangement.swapped.insert(*row::named(name));
        state.size = size;
        state.free = QRectF(0, 34, size.width(), size.height() - 104);
        state.scale = scale;
        for (Species s : state.moment.layers()) engine.statistics(s).computeNow(*engine.window());

        QQuickWindow window;
        window.setColor(state.look.pageColor());
        window.resize((size * scale).toSize());
        PanelsItem item(window.contentItem());
        item.setSize(size);
        item.setTransformOrigin(QQuickItem::TopLeft);
        item.setScale(scale);
        item.setState(state);
        window.show();
        const QImage out = window.grabWindow();
        QCOMPARE(out.size(), (size * scale).toSize());
        QVERIFY(QDir().mkpath(COMPARE));
        const QString path = QStringLiteral(COMPARE) + "/" + QTest::currentDataTag();
        QVERIFY(out.save(path + ".png"));

        // The Mac still with this one's words over it in red, to see how far apart they are.
        // Stills made since /ref was frozen are put beside the pictures.
        QImage mac(QStringLiteral(COMPARE) + "/mac/" + QTest::currentDataTag() + ".png");
        if (mac.isNull()) mac.load(reference + "/mac/" + QTest::currentDataTag() + ".png");
        if (mac.size() != out.size()) return;
        mac = mac.convertToFormat(QImage::Format_RGB32);
        const QRgb page = state.look.pageColor().rgb();
        for (int y = 0; y < out.height(); ++y)
            for (int x = 0; x < out.width(); ++x) {
                const QRgb p = out.pixel(x, y);
                if (std::abs(qRed(p) - qRed(page)) + std::abs(qGreen(p) - qGreen(page)) + std::abs(qBlue(p) - qBlue(page)) > 90)
                    mac.setPixel(x, y, qRgb(255, qGreen(mac.pixel(x, y)) / 3, qBlue(mac.pixel(x, y)) / 3));
            }
        QVERIFY(mac.save(path + "-over.png"));
    }
};

int main(int argc, char **argv) {
    qputenv("QT_QUICK_BACKEND", "software");
    QGuiApplication app(argc, argv);
    PictureTest test;
    return QTest::qExec(&test, argc, argv);
}
#include "screen_pictures.moc"
