#include "FieldStore.h"
#include "GlobeItem.h"
#include "GlobeStill.h"
#include <QElapsedTimer>
#include <QGuiApplication>
#include <QLoggingCategory>
#include <QOffscreenSurface>
#include <QQuickGraphicsDevice>
#include <QQuickRenderControl>
#include <QQuickRenderTarget>
#include <QQuickWindow>
#include <QSignalSpy>
#include <QTest>
#include <QVulkanDeviceFunctions>
#include <QVulkanInstance>
#include <cmath>

static QStringList complaints;
static QtMessageHandler earlier;
static void listen(QtMsgType type, const QMessageLogContext &context, const QString &text) {
    if (text.startsWith("vkDebug") || text.contains("VUID") || (type != QtDebugMsg && type != QtInfoMsg)) complaints << text;
    earlier(type, context, text);
}

struct Scene { std::shared_ptr<Engine> engine; ScreenState state; };

static ScreenState screen(QSizeF size, double scale, QPointF center, double radius, Look look = {}) {
    ScreenState s;
    s.size = size;
    s.free = QRectF(0, 34, size.width(), size.height() - 104);
    s.scale = scale;
    s.center = center;
    s.radius = radius;
    s.look = look;
    return s;
}

static Halves halves(int count, const std::function<float(int)> &value) {
    std::shared_ptr<uint16_t> out(new uint16_t[size_t(count)], std::default_delete<uint16_t[]>());
    for (int i = 0; i < count; ++i) { const qfloat16 half(float(value(i))); std::memcpy(out.get() + i, &half, 2); }
    return out;
}

// Mean absolute difference per channel inside the globe, and the share of pixels further apart than 24.
// Where one picture has city names over the globe, those pixels are not in the mean.
struct Difference { double mean[3] = {}, far = 0; int most = 0; double worst() const { return std::max({mean[0], mean[1], mean[2]}); } };
static Difference compare(const QImage &a, const QImage &b, const ScreenState &s, bool hasNames = false, QImage *picture = nullptr) {
    Difference d;
    double count = 0;
    const double cx = s.center.x() * s.scale, cy = s.center.y() * s.scale, r = s.radius * s.scale;
    if (picture) { *picture = QImage(a.size(), QImage::Format_RGB888); picture->fill(Qt::black); }
    for (int y = 0; y < a.height(); ++y) for (int x = 0; x < a.width(); ++x) {
        if (std::hypot(x + 0.5 - cx, y + 0.5 - cy) > r) continue;
        const QRgb p = a.pixel(x, y), q = b.pixel(x, y);
        const int each[] = {std::abs(qRed(p) - qRed(q)), std::abs(qGreen(p) - qGreen(q)), std::abs(qBlue(p) - qBlue(q))};
        const int most = std::max({each[0], each[1], each[2]});
        ++count;
        d.far += most > 24;
        d.most = std::max(d.most, most);
        if (!hasNames || most <= 24) for (int k = 0; k < 3; ++k) d.mean[k] += each[k];
        if (picture) picture->setPixel(x, y, qRgb(std::min(each[0] * 16, 255), std::min(each[1] * 16, 255), std::min(each[2] * 16, 255)));
    }
    for (double &m : d.mean) m /= count;
    d.far /= count;
    return d;
}

class GlobeTest : public QObject {
    Q_OBJECT
    std::unique_ptr<GlobeStill> stills[2];

    // Made up, smooth, and different in every layer.
    static GlobeLayer made(SaltLayer kind, float top) {
        const auto field = [&](int shift) {
            return halves(SALT_CELLS, [=](int i) {
                const float x = float(i % SALT_COLUMNS) * 6.2832f / 1152, y = float(i / SALT_COLUMNS) * 3.1416f / 721;
                return top * (0.5f + 0.5f * std::sin(3 * x + float(shift + kind) * 0.3f)) * std::sin(y);
            });
        };
        GlobeLayer l;
        l.kind = kind;
        l.a = field(0);
        l.b = field(1);
        l.across = l.before = l.after = halves(SALT_MOTION_VALUES, [](int i) { return i % 2 ? 0.0f : 1.5f; });
        l.idA = 10; l.idB = 11; l.idBefore = 20; l.idAcross = 21; l.idAfter = 22;
        return l;
    }

    QImage draw(GlobeStill &still, const GlobeFrame &frame) {
        auto *rhi = still.rhi.get();
        GlobeRenderer renderer(rhi);
        static const GlobePictures pictures = GlobePictures::read(4096, true, true);
        renderer.setLand(pictures.land, pictures.landSize);
        renderer.setLights(pictures.lights);
        return still.draw(renderer, frame);
    }

private slots:
    void initTestCase() {
        earlier = qInstallMessageHandler(listen);   // here, since Qt Test puts its own in place first
        for (auto backend : {GlobeStill::Vulkan, GlobeStill::OpenGL}) {
            stills[backend] = std::make_unique<GlobeStill>(backend);
            if (stills[backend]->isValid()) qInfo() << stills[backend]->rhi->backendName() << stills[backend]->rhi->driverInfo();
            else stills[backend].reset();
        }
        QVERIFY(stills[0] || stills[1]);
        // Which one works depends on Qt's platform. GEOS_BACKENDS says how many must.
        QVERIFY(bool(stills[0]) + bool(stills[1]) >= qEnvironmentVariableIntValue("GEOS_BACKENDS"));
        complaints.clear();
    }
    void init() { complaints.clear(); }
    void cleanup() {
        QCOMPARE(complaints, QStringList());
    }
    void cleanupTestCase() {
        stills[0].reset();
        stills[1].reset();
        qInstallMessageHandler(earlier);
        QCOMPARE(complaints, QStringList());
    }

    /// From Natural Earth's map, and not from how bright Black Marble is: dark forest is land.
    void knownPlacesAreLandOrWater() {
        const GlobePictures pictures = GlobePictures::read(8192, true, false);
        QVERIFY(pictures.lights.isNull());
        const int width = pictures.landSize.width(), height = pictures.landSize.height();
        QCOMPARE(pictures.land.size(), qsizetype(width) * height);
        const auto land = [&](QPointF at) {   // latitude and longitude
            const int x = std::min(int((at.y() + 180) / 360 * width), width - 1), y = std::min(int((90 - at.x()) / 180 * height), height - 1);
            return int(uchar(pictures.land[y * width + x]));
        };
        for (const QPointF at : {QPointF(48.25, -124), {42, 50.5}, {47.5, -87}, {41.15, -112.6}, {60, -85}, {44, -126}, {89.9, 0}, {-17, 176.5}})
            QVERIFY2(land(at) < 64, qPrintable(QString("water at %1 %2").arg(at.x()).arg(at.y())));
        for (const QPointF at : {QPointF(43.5, -122.5), {53, -125}, {50, -72}, {40.69, -111.85}, {51.5, -0.12}, {-89.9, 0}, {-17.8, 178}, {67, -175}})
            QVERIFY2(land(at) > 192, qPrintable(QString("land at %1 %2").arg(at.x()).arg(at.y())));
    }

    void aBadLandFileIsRefused() {
        QFile file(":/globe/land-50m.bin");
        QVERIFY(file.open(QIODevice::ReadOnly));
        const QByteArray whole = file.readAll();
        std::vector<uint8_t> out(64 * 32);
        const auto takes = [&](const QByteArray &d) { return salt_land_map(reinterpret_cast<const uint8_t *>(d.constData()), size_t(d.size()), 64, 32, out.data()); };
        QVERIFY(takes(whole));
        QByteArray open = whole;
        open[4] = char(open[4] ^ 1);
        for (const QByteArray &bad : {QByteArray(), whole.chopped(4), whole.first(1001), whole.sliced(4), open, QByteArray("<html>not found, sorry</html>")}) QVERIFY(!takes(bad));
    }

    // Otherwise a quiet run would prove nothing.
    void validationIsHeard() {
        if (!stills[0] || !stills[0]->instance->supportedLayers().contains("VK_LAYER_KHRONOS_validation")) QSKIP("No validation layer");
        const auto device = static_cast<const QRhiVulkanNativeHandles *>(stills[0]->rhi->nativeHandles())->dev;
        auto *vulkan = stills[0]->instance->deviceFunctions(device);
        VkBufferCreateInfo empty{};
        empty.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
        VkBuffer buffer = VK_NULL_HANDLE;
        vulkan->vkCreateBuffer(device, &empty, nullptr, &buffer);
        vulkan->vkDestroyBuffer(device, buffer, nullptr);
        QVERIFY(!complaints.isEmpty());
        complaints.clear();
    }

    // Every look and scale, on both backends, which must agree.
    void looks_data() {
        QTest::addColumn<int>("theme"); QTest::addColumn<int>("globe"); QTest::addColumn<int>("kind"); QTest::addColumn<bool>("shared");
        for (int theme : {0, 2}) for (int globe : {0, 1, 2}) {
            for (int kind : {SALT_LAYER_SEA_SALT, SALT_LAYER_WATER_VAPOR, SALT_LAYER_RAIN})
                QTest::addRow("%d %d %d", theme, globe, kind) << theme << globe << kind << false;
            QTest::addRow("%d %d shared", theme, globe) << theme << globe << int(SALT_LAYER_SEA_SALT) << true;
        }
    }
    void looks() {
        QFETCH(int, theme); QFETCH(int, globe); QFETCH(int, kind); QFETCH(bool, shared);
        const auto s = screen({400, 300}, 1, {200, 150}, 130, Look{Theme(theme), Palette::ByLayer, Globe(globe), Tilt::North});
        GlobeFrame f = GlobeFrame::of(s);
        f.first = made(SaltLayer(kind), salt_layer_top(SaltLayer(kind)));
        f.saltOpacity = 1;
        f.mix = 0.4f;
        f.longitude = 20;
        if (shared) { f.top = 1; f.second = made(SALT_LAYER_DUST, 0.8f); }
        for (auto &still : stills) {
            if (!still) continue;
            const QImage image = draw(*still, f);
            QVERIFY(!image.isNull());
            QVERIFY(image.pixelColor(200, 150) != image.pixelColor(2, 2));
        }
        if (!stills[0] || !stills[1]) return;
        const QImage a = draw(*stills[0], f), b = draw(*stills[1], f);
        const Difference d = compare(a, b, s);
        QVERIFY2(d.worst() < 0.25 && d.far < 0.001, qPrintable(QString("%1 %2 %3").arg(d.worst()).arg(d.far).arg(d.most)));
    }

    // With a sun, every look that has a night and every scale, on both backends, which must agree.
    void litFromOneSide_data() {
        QTest::addColumn<int>("globe"); QTest::addColumn<int>("kind"); QTest::addColumn<bool>("shared");
        for (int globe : {0, 1, 2}) {
            for (int kind : {SALT_LAYER_SEA_SALT, SALT_LAYER_WATER_VAPOR, SALT_LAYER_RAIN})
                QTest::addRow("%d %d", globe, kind) << globe << kind << false;
            QTest::addRow("%d shared", globe) << globe << int(SALT_LAYER_SEA_SALT) << true;
        }
    }
    void litFromOneSide() {
        QFETCH(int, globe); QFETCH(int, kind); QFETCH(bool, shared);
        const auto s = screen({400, 300}, 1, {200, 150}, 130, Look{Theme::Night, Palette::ByLayer, Globe(globe), Tilt::North});
        GlobeFrame f = GlobeFrame::of(s);
        f.first = made(SaltLayer(kind), salt_layer_top(SaltLayer(kind)));
        f.saltOpacity = 1;
        f.mix = 0.4f;
        f.longitude = 20;
        if (shared) { f.top = 1; f.second = made(SALT_LAYER_DUST, 0.8f); }
        GlobeFrame lit = f;
        lit.sun = Sun{10, 100};
        for (auto &still : stills) if (still) QVERIFY(draw(*still, lit) != draw(*still, f));
        if (!stills[0] || !stills[1]) return;
        const QImage a = draw(*stills[0], lit), b = draw(*stills[1], lit);
        const Difference d = compare(a, b, s);
        QVERIFY2(d.worst() < 0.25 && d.far < 0.001, qPrintable(QString("%1 %2 %3").arg(d.worst()).arg(d.far).arg(d.most)));
    }

    // City lights are left to the night, the air around the globe tells which side is day, and the Day theme has no night.
    void dayAndNight() {
        const auto s = screen({600, 600}, 1, {300, 300}, 240, Look{Theme::Night, Palette::ByLayer, Globe::Lights, Tilt::North});
        GlobeFrame f = GlobeFrame::of(s);
        f.longitude = 20;
        GlobeFrame noon = f, midnight = f, dawn = f;
        noon.sun = Sun{30, 20};
        midnight.sun = Sun{-30, -160};
        dawn.sun = Sun{0, 110};   // overhead to the east, on the right
        // Warm pixels well inside the disc: only city lights are.
        const auto lamps = [](const QImage &image) {
            int count = 0;
            for (int y = 0; y < 600; ++y) for (int x = 0; x < 600; ++x) {
                const QRgb p = image.pixel(x, y);
                count += std::hypot(x + 0.5 - 300, y + 0.5 - 300) < 0.8 * 240 && qRed(p) > qBlue(p) + 20;
            }
            return count;
        };
        for (auto &still : stills) {
            if (!still) continue;
            const int before = lamps(draw(*still, f)), byDay = lamps(draw(*still, noon)), byNight = lamps(draw(*still, midnight));
            QVERIFY2(before > 500 && byDay == 0 && byNight > before / 2, qPrintable(QString("%1 %2 %3").arg(before).arg(byDay).arg(byNight)));
            const QImage side = draw(*still, dawn);
            const int east = qBlue(side.pixel(300 + 247, 300)), west = qBlue(side.pixel(300 - 248, 300));
            QVERIFY2(east >= 4 * std::max(west, 1), qPrintable(QString("%1 %2").arg(east).arg(west)));
            // One renderer goes between them, as when the speed changes under a running globe.
            GlobeRenderer renderer(still->rhi.get());
            const QImage unlit = still->draw(renderer, f), lit = still->draw(renderer, dawn);
            QVERIFY(unlit != lit);
            QCOMPARE(still->draw(renderer, f), unlit);
            QCOMPARE(still->draw(renderer, dawn), lit);
            GlobeFrame day = f;
            day.look.theme = Theme::Day;
            GlobeFrame dayLit = day;
            dayLit.sun = dawn.sun;
            QCOMPARE(draw(*still, dayLit), draw(*still, day));
        }
    }

    // The meridians meet at the poles and a pixel there spans many. There is only sea at one and land at the other, so no shore is drawn:
    // within 20 logical pixels of a pole the picture with the map of the land is the picture without one.
    void noShoreAtThePoles() {
        const GlobePictures pictures = GlobePictures::read(GlobePictures::width(2400), true, true);
        for (auto &still : stills) {
            if (!still) continue;
            GlobeRenderer mapped(still->rhi.get()), bare(still->rhi.get());
            mapped.setLand(pictures.land, pictures.landSize);
            for (GlobeRenderer *renderer : {&mapped, &bare}) renderer->setLights(pictures.lights);
            for (SaltLayer kind : {SALT_LAYER_ALL_AEROSOLS, SALT_LAYER_SEA_SALT}) for (Tilt tilt : {Tilt::Arctic, Tilt::Antarctic})
                for (const auto &[scale, longitude] : {std::pair{1, 0.0}, {1, 77.0}, {2, 0.0}, {2, 45.0}, {2, 163.3}}) {
                    const auto s = screen({1200, 1200}, scale, {600, 600}, 520, Look{Theme::Night, Palette::ByLayer, Globe::Lights, tilt});
                    GlobeFrame f = GlobeFrame::of(s);
                    f.first.kind = kind;
                    f.first.a = f.first.b = halves(SALT_CELLS, [&](int) { return salt_layer_top(kind); });
                    f.first.idA = f.first.idB = 30 + kind;
                    f.saltOpacity = 1;
                    f.longitude = float(longitude);
                    const QImage with = still->draw(mapped, f), without = still->draw(bare, f);
                    // Where the pole stands, as the shader's onScreen in borders.vert puts it.
                    const double north = tilt == Tilt::Arctic ? 1 : -1, l = s.look.latitude() * M_PI / 180;
                    const double y = north * std::cos(l), z = north * std::sin(l);
                    const QPoint pole(600 * scale, int((600 - 520 * y * std::sqrt(35.0) / (6 - z)) * scale));
                    int most = 0;
                    for (int dy = -20 * scale; dy <= 20 * scale; ++dy) for (int dx = -20 * scale; dx <= 20 * scale; ++dx) {
                        const QRgb p = with.pixel(pole + QPoint(dx, dy)), q = without.pixel(pole + QPoint(dx, dy));
                        most = std::max({most, std::abs(qRed(p) - qRed(q)), std::abs(qGreen(p) - qGreen(q)), std::abs(qBlue(p) - qBlue(q))});
                    }
                    QVERIFY2(most <= 2, qPrintable(QString("layer %1, pole %2, longitude %3, scale %4: %5").arg(kind).arg(north).arg(longitude).arg(scale).arg(most)));
                    // The map is read: its coasts show elsewhere.
                    QVERIFY(with != without);
                }
        }
    }

    // At a field's own time the picture does not depend on the next field or on the movement.
    void fieldIsExact() {
        const auto s = screen({300, 300}, 1, {150, 150}, 130, Look{Theme::Night, Palette::ByLayer, Globe::Dark, Tilt::South});
        GlobeFrame f = GlobeFrame::of(s), g;
        f.first = made(SALT_LAYER_SEA_SALT, 0.25f);
        f.saltOpacity = 1;
        g = f;
        g.first.b = halves(SALT_CELLS, [](int) { return 0.2f; });
        g.first.across = g.first.before = g.first.after = nullptr;
        for (auto &still : stills) if (still) QCOMPARE(draw(*still, f), draw(*still, g));
    }

    // Lines that meet are no stronger than one: no pixel changes by more than a whole line does.
    void bordersDoNotAddUp() {
        auto s = screen({400, 400}, 1, {200, 200}, 190, Look{Theme::Night, Palette::ByLayer, Globe::Dark, Tilt::North});
        GlobeFrame with = GlobeFrame::of(s), without = with;
        with.borderWidth = 1.5f;
        without.borderWidth = 0;
        for (auto &still : stills) {
            if (!still) continue;
            const QImage a = draw(*still, with), b = draw(*still, without);
            int changed = 0;
            for (int y = 0; y < 400; ++y) for (int x = 0; x < 400; ++x) {
                const int from = qBlue(b.pixel(x, y)), to = qBlue(a.pixel(x, y));
                changed += to > from + 20;
                QVERIFY2(to <= from + int(std::ceil((255 - from) * 0.28)) + 1, qPrintable(QString("%1 %2: %3 to %4").arg(x).arg(y).arg(from).arg(to)));
            }
            QVERIFY(changed > 1000);
        }
    }

    // Borders, names and the globe itself agree up close, and outside the disc nothing changes.
    void aCloserViewKeepsItsPlacesAndItsDisc() {
        const Place home{"Millcreek", 40.69, -111.88, true};
        constexpr double zoom = 3;
        for (Theme theme : {Theme::Night, Theme::Day}) {
            auto s = screen({900, 900}, 1, {450, 450}, 400, Look{theme, Palette::ByLayer, Globe::Lights, Tilt::North});
            s.moment.longitude = home.longitude;
            const auto at = [&](double zoom) {
                s.moment.view = Flight::View{.place = home, .zoom = zoom};
                return GlobeFrame::of(s);
            };
            GlobeFrame close = at(zoom), bare = close, whole = at(1), barely = at(1.00001);
            QVERIFY(close.zoom == 3 && std::abs(close.latitude - home.latitude) < 1e-4);
            close.borderWidth = 1;
            for (GlobeFrame *f : {&bare, &whole, &barely}) f->borderWidth = 0;
            // Where the names are placed, as Sight does it.
            const auto place = [&](double latitude, double longitude) {
                const double a = latitude * M_PI / 180, o = (longitude - home.longitude) * M_PI / 180, l = home.latitude * M_PI / 180;
                const double x = std::cos(a) * std::sin(o), east = std::cos(a) * std::cos(o), y = std::sin(a) * std::cos(l) - east * std::sin(l);
                const double k = 400 * zoom * std::sqrt(35) / (6 - (east * std::cos(l) + std::sin(a) * std::sin(l)));
                return QPoint(int(450 + x * k), int(450 - y * k));
            };
            for (auto &still : stills) {
                if (!still) continue;
                const QImage lined = draw(*still, close), plain = draw(*still, bare), far = draw(*still, whole), start = draw(*still, barely);
                const auto differs = [&](double latitude, double longitude) {
                    const QPoint c = place(latitude, longitude);
                    int count = 0;
                    for (int y = -5; y <= 5; ++y) for (int x = -5; x <= 5; ++x) count += lined.pixel(c + QPoint(x, y)) != plain.pixel(c + QPoint(x, y));
                    return count;
                };
                for (double longitude : {-100.0, -110.0, -115.0}) QVERIFY2(differs(49, longitude) >= 11 && differs(49, longitude) <= 33, qPrintable(QString::number(differs(49, longitude))));
                QCOMPARE(differs(44, -105), 0);
                int outside = 0, moved = 0;
                for (int y = 0; y < 900; ++y) for (int x = 0; x < 900; ++x) {
                    const double r = std::hypot(x + 0.5 - 450, y + 0.5 - 450) / 400;
                    const QRgb a = lined.pixel(x, y), b = far.pixel(x, y), c = start.pixel(x, y);
                    const auto gap = [](QRgb p, QRgb q) { return std::max({std::abs(qRed(p) - qRed(q)), std::abs(qGreen(p) - qGreen(q)), std::abs(qBlue(p) - qBlue(q))}); };
                    outside += r > 1.01 && gap(a, b) > 1;
                    moved += r < 0.95 && gap(c, b) > 8;
                }
                QVERIFY2(outside == 0 && moved < 50 && plain != far, qPrintable(QString("%1 outside, %2 at the start of a flight").arg(outside).arg(moved)));
                if (theme != Theme::Day) continue;
                // Dark forest in Oregon is land, and the sea beside it is not.
                const int forest = qRed(plain.pixel(place(43.8, -122.3))), desert = qRed(plain.pixel(place(43.5, -119))), sea = qRed(plain.pixel(place(40, -126)));
                QVERIFY2(std::abs(forest - desert) < 12 && desert - sea > 20, qPrintable(QString("%1 %2 %3").arg(forest).arg(desert).arg(sea)));
            }
        }
    }

    // A frame draws only the globe's square, and the glow ends inside it.
    void nothingOutsideTheGlobe() {
        const auto s = screen({500, 300}, 1, {250, 150}, 100, Look{Theme::Dusk, Palette::ByLayer, Globe::Lights, Tilt::South});
        const GlobeFrame f = GlobeFrame::of(s);
        QCOMPARE(f.drawn(), QRect(125, 25, 250, 250));
        for (auto &still : stills) {
            if (!still) continue;
            const QImage image = draw(*still, f);
            const QColor page = image.pixelColor(0, 0);
            for (int x = 0; x < 500; ++x) QVERIFY(std::abs(image.pixelColor(x, 26).blue() - page.blue()) <= 1);
        }
    }

    // The item in a scene gives the same picture as the still, at a whole and a broken scale, with and without lights.
    void item_data() {
        QTest::addColumn<int>("backend"); QTest::addColumn<double>("scale");
        for (int backend : {0, 1}) for (double scale : {1.0, 1.25, 2.0}) QTest::addRow("%s %g", backend ? "opengl" : "vulkan", scale) << backend << scale;
    }
    void item() {
        QFETCH(int, backend); QFETCH(double, scale);
        if (!stills[backend]) QSKIP("Not on this platform");
        QQuickWindow::setGraphicsApi(backend ? QSGRendererInterface::OpenGL : QSGRendererInterface::Vulkan);
        GlobeStill &still = *stills[backend];
        QRhi *rhi = still.rhi.get();
        const auto s = screen({400, 320}, scale, {200, 150}, 130);
        const QSize pixels = GlobeFrame::of(s).size;
        QQuickRenderControl control;
        QQuickWindow window(&control);
        if (!backend) window.setVulkanInstance(still.instance.get());
        window.setGraphicsDevice(QQuickGraphicsDevice::fromRhi(rhi));
        window.resize(400, 320);
        window.setColor(s.look.pageColor());
        QVERIFY(control.initialize());
        std::unique_ptr<QRhiTexture> texture(rhi->newTexture(QRhiTexture::RGBA8, pixels, 1, QRhiTexture::RenderTarget | QRhiTexture::UsedAsTransferSource));
        std::unique_ptr<QRhiRenderBuffer> depth(rhi->newRenderBuffer(QRhiRenderBuffer::DepthStencil, pixels));
        QVERIFY(texture->create() && depth->create());
        QRhiTextureRenderTargetDescription description{QRhiColorAttachment(texture.get())};
        description.setDepthStencilBuffer(depth.get());
        std::unique_ptr<QRhiTextureRenderTarget> target(rhi->newTextureRenderTarget(description));
        std::unique_ptr<QRhiRenderPassDescriptor> pass(target->newCompatibleRenderPassDescriptor());
        target->setRenderPassDescriptor(pass.get());
        QVERIFY(target->create());
        auto render = QQuickRenderTarget::fromRhiRenderTarget(target.get());
        render.setDevicePixelRatio(scale);
        render.setMirrorVertically(rhi->isYUpInFramebuffer());
        window.setRenderTarget(render);

        const auto grab = [&] {
            control.polishItems();
            control.beginFrame();
            control.sync();
            control.render();
            QRhiReadbackResult result;
            auto *batch = rhi->nextResourceUpdateBatch();
            batch->readBackTexture(texture.get(), &result);
            control.commandBuffer()->resourceUpdate(batch);
            control.endFrame();
            rhi->finish();
            return QImage(reinterpret_cast<const uchar *>(result.data.constData()), pixels.width(), pixels.height(), QImage::Format_RGBX8888).copy();
        };
        // Refused, it is never said to have been drawn.
        {
            GlobeItem refused(window.contentItem());
            refused.refuses = [](const char *what) { return !qstrcmp(what, "globe"); };
            refused.setState(s);
            grab();
            QTRY_VERIFY(refused.isReady(s.look));
            grab();
            QVERIFY(!refused.hasDrawn());
        }
        complaints.clear();
        GlobeItem globe(window.contentItem());
        QSignalSpy ready(&globe, &GlobeItem::readyChanged), frames(&control, &QQuickRenderControl::sceneChanged);
        globe.setState(s);
        QVERIFY(!globe.isReady(s.look));
        QVERIFY(!grab().isNull());
        QTRY_VERIFY(globe.isReady(s.look));
        QCOMPARE(grab(), still.draw(s));
        QVERIFY(globe.hasDrawn());

        // Nothing new, so no frame is asked for.
        frames.clear();
        globe.setState(s);
        QCOMPARE(frames.count(), 0);

        ScreenState day = s;
        day.look.theme = Theme::Day;
        window.setColor(day.look.pageColor());
        globe.prepare(day.look);
        QVERIFY(globe.isReady(day.look) && !globe.isReady(s.look));
        globe.setState(day);
        QVERIFY(frames.count() > 0);
        QCOMPARE(grab(), still.draw(day));
        globe.prepare(s.look);
        QTRY_VERIFY(globe.isReady(s.look));
        window.setColor(s.look.pageColor());
        globe.setState(s);
        QCOMPARE(grab(), still.draw(s));
    }

    /// A layer without a texture of its own is not drawn at all, and never as zeros.
    void aRefusedFieldIsNotReadAsZero() {
        for (auto &still : stills) {
            if (!still) continue;
            GlobeFrame frame = GlobeFrame::of(screen({400, 320}, 1, {200, 150}, 130));
            frame.saltOpacity = 1;
            frame.mix = 0.5f;
            frame.first = made(SALT_LAYER_SEA_SALT, 0.5f);
            frame.second = made(SALT_LAYER_DUST, 0.5f);
            frame.second->idA = frame.first.idA;
            frame.second->idB = frame.first.idB;
            GlobeFrame none = frame;
            none.saltOpacity = 0;
            const QImage without = draw(*still, none);
            QVERIFY(without != draw(*still, frame));
            for (int refused : {1, 2, 7}) {   // the later time of the first layer, and fields of the second
                GlobeRenderer renderer(still->rhi.get());
                int asked = 0;
                renderer.refuses = [&](const char *what) { return !qstrcmp(what, "field") && asked++ == refused; };
                static const GlobePictures pictures = GlobePictures::read(4096, true, true);
                renderer.setLand(pictures.land, pictures.landSize);
                renderer.setLights(pictures.lights);
                QCOMPARE(still->draw(renderer, frame), without);
            }
            complaints.clear();
        }
    }

    /// What was not made whole is not used later, and a refused globe is not a picture.
    void aRefusedPipelineIsNotUsed() {
        for (auto &still : stills) {
            if (!still) continue;
            static const GlobePictures pictures = GlobePictures::read(4096, true, true);
            GlobeFrame frame = GlobeFrame::of(screen({400, 320}, 1, {200, 150}, 130));
            frame.borderWidth = 1;
            GlobeFrame bare = frame;
            bare.borderWidth = 0;
            GlobeRenderer renderer(still->rhi.get());
            renderer.setLand(pictures.land, pictures.landSize);
            renderer.setLights(pictures.lights);
            renderer.refuses = [](const char *what) { return !qstrcmp(what, "lines"); };
            const QImage without = still->draw(renderer, bare);
            QCOMPARE(still->draw(renderer, frame), without);
            QCOMPARE(still->draw(renderer, frame), without);
            renderer.refuses = {};
            QVERIFY(still->draw(renderer, frame) != without);

            GlobeRenderer refused(still->rhi.get());
            refused.refuses = [](const char *what) { return !qstrcmp(what, "globe"); };
            QVERIFY(still->draw(refused, frame).isNull());
            QVERIFY(still->draw(refused, frame).isNull());
        }
        complaints.clear();
    }

    // Against stills of the Mac app, where they are. GEOS_STILLS may hold some without city names.
    void mac_data() {
        QTest::addColumn<QString>("name"); QTest::addColumn<int>("backend");
        for (const char *name : {"salt-lights-south", "salt-lights-noborders", "salt-dark-north", "salt-day", "rain-outlines", "vapor-dusk",
                                 "together", "salt-tall", "salt-small", "salt-forecast", "dust-2x"})
            for (int backend : {0, 1}) QTest::addRow("%s %s", name, backend ? "opengl" : "vulkan") << QString(name) << backend;
    }
    void mac() {
        QFETCH(QString, name); QFETCH(int, backend);
        if (!stills[backend]) QSKIP("Not on this platform");
        const QString ref = qEnvironmentVariable("GEOS_REF", "/ref"), data = ref + "/data/";
        const QString macStills = qEnvironmentVariable("GEOS_STILLS", ref + "/mac");
        const QImage mac(macStills + "/" + name + ".png");
        if (!QDir(macStills).exists()) QSKIP("No stills from the Mac app here");
        QVERIFY2(!mac.isNull(), qPrintable("There are stills here, but not " + name));
        ScreenState s = name == "salt-tall" ? screen({1080, 1920}, 1, {540, 942}, 526) : name == "salt-small" ? screen({1024, 768}, 1, {512, 318}, 270)
            : name == "dust-2x" ? screen({1512, 982}, 2, {756, 473}, 425) : screen({1800, 1169}, 1, {900, 566.5}, 518.5);
        Show show = Show::Salt;
        double phase = 0.6;
        std::vector<std::shared_ptr<FieldStore>> stores;
        const auto store = [&](Species species, const char *folder) { stores.push_back(std::make_shared<FieldStore>(species, data + folder, true)); };
        if (name == "rain-outlines") { show = Show::Rain; phase = 0.3; s.look.globe = Globe::Outlines; store(Species::Rain, "rain"); }
        else if (name == "vapor-dusk") { show = Show::Vapor; phase = 0.5; s.look.theme = Theme::Dusk; store(Species::Vapor, "vapor"); }
        else if (name == "dust-2x") { show = Show::Dust; phase = 0.5; store(Species::Dust, "dust"); }
        else store(Species::Salt, "fields");
        if (name == "together") { show = Show::Together; store(Species::Dust, "dust"); }
        if (name.startsWith("salt-lights")) phase = 0.4;
        if (name == "salt-day") { phase = 0.4; s.look.theme = Theme::Day; }
        if (name == "salt-dark-north") { s.look.globe = Globe::Dark; s.look.tilt = Tilt::North; }
        if (name == "salt-forecast") phase = 0.95;
        s.showsBorders = name != "salt-lights-noborders";
        Engine engine(stores, show, name == "salt-forecast");
        engine.seek(phase);
        s.engine = &engine;
        s.moment = engine.advance(0);
        QCOMPARE(s.moment.saltOpacity, 1.0);
        QElapsedTimer timer;
        timer.start();
        const QImage own = stills[backend]->draw(s);
        const qint64 ms = timer.elapsed();
        QCOMPARE(own.size(), mac.size());
        const bool hasNames = !qEnvironmentVariableIsSet("GEOS_STILLS") && name != "salt-lights-noborders";
        QImage picture;
        const Difference d = compare(own, mac, s, hasNames, &picture);
        const QString folder = qEnvironmentVariable("GEOS_COMPARE");
        if (!folder.isEmpty()) {
            QDir().mkpath(folder);
            const QString file = folder + "/" + name + (backend ? "-opengl" : "-vulkan");
            own.save(file + ".png");
            picture.save(file + "-difference-x16.png");
        }
        const QString words = QString("red %1 green %2 blue %3, %4% further than 24, most %5, %6 ms")
            .arg(d.mean[0], 0, 'f', 3).arg(d.mean[1], 0, 'f', 3).arg(d.mean[2], 0, 'f', 3).arg(d.far * 100, 0, 'f', 3).arg(d.most).arg(ms);
        qInfo().noquote() << name << words;
        QVERIFY2(d.worst() < 0.5 && d.far < (hasNames ? 0.03 : 0.003), qPrintable(words));
    }
};

int main(int argc, char **argv) {
    qputenv("VK_INSTANCE_LAYERS", "VK_LAYER_KHRONOS_validation");
    if (qEnvironmentVariableIsSet("GEOS_GLES")) {
        QSurfaceFormat format;
        format.setRenderableType(QSurfaceFormat::OpenGLES);
        format.setVersion(3, 1);
        QSurfaceFormat::setDefaultFormat(format);
    }
    // Some distributions turn off the debug messages that Qt passes Vulkan's complaints on with.
    QLoggingCategory::setFilterRules("default.debug=true");
    QGuiApplication app(argc, argv);
    GlobeTest test;
    return QTest::qExec(&test, argc, argv);
}

#include "globe_test.moc"
