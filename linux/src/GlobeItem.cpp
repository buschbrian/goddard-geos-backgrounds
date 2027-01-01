#include "GlobeItem.h"
#include <QFuture>
#include <QPromise>
#include <QQuickWindow>
#include <QSGRenderNode>
#include <QThreadPool>

namespace {

class GlobeNode : public QSGRenderNode {
public:
    explicit GlobeNode(QQuickWindow *window) : window(window) {}

    GlobeFrame frame;
    GlobePictures arrived;
    bool keepsLights = false;
    bool isReleased = false;
    std::shared_ptr<std::atomic<bool>> drawn;
    std::function<bool(const char *)> refuses;

    void prepare() override {
        isReleased = false;
        if (!renderer) renderer = std::make_unique<GlobeRenderer>(window->rhi());
        renderer->refuses = refuses;
        if (!arrived.land.isNull()) renderer->setLand(arrived.land, arrived.landSize);
        if (!arrived.lights.isNull() || !keepsLights) renderer->setLights(arrived.lights);
        arrived = {};
        QMatrix4x4 toClip = *projectionMatrix() * *matrix();
        toClip.scale(float(1 / frame.scale));
        renderer->prepare(commandBuffer(), frame, toClip, float(inheritedOpacity()), renderTarget());
    }
    void render(const RenderState *) override {
        if (renderer->draw(commandBuffer(), renderTarget()->pixelSize()) && !frame.drawn().isEmpty()) *drawn = true;
    }
    void releaseResources() override {
        renderer.reset();
        isReleased = true;
    }
    StateFlags changedStates() const override { return ViewportState; }
    RenderingFlags flags() const override { return BoundedRectRendering | NoExternalRendering; }
    QRectF rect() const override {
        const QRectF r = frame.drawn();
        return QRectF(r.topLeft() / frame.scale, r.size() / frame.scale);
    }

private:
    QQuickWindow *window;
    std::unique_ptr<GlobeRenderer> renderer;
};

}  // namespace

GlobeItem::GlobeItem(QQuickItem *parent) : QQuickItem(parent) { setFlag(ItemHasContents); }

void GlobeItem::setState(const ScreenState &state) {
    GlobeFrame next = GlobeFrame::of(state);
    if (next == frame) return;
    if (!(next.look == frame.look) || !width) prepare(next.look);
    frame = std::move(next);
    const int needed = GlobePictures::width(std::min(frame.size.width(), frame.size.height()));
    if (needed > width) {
        // A wider screen needs a larger picture, or the lights are soft.
        width = needed;
        hasLand = hasLights = false;
        load();
    }
    update();
}

bool GlobeItem::isReady(const Look &look) const { return hasLand && (hasLights || !look.showsLights()); }

void GlobeItem::prepare(const Look &look) {
    const bool had = wantsLights;
    wantsLights = look.showsLights();
    if (had && !wantsLights) {
        hasLights = false;
        arrived.lights = {};
        update();
    }
    load();
}

void GlobeItem::load() {
    const bool withLand = !hasLand, withLights = wantsLights && !hasLights;
    if (!width || isLoading || !(withLand || withLights)) return;
    isLoading = true;
    auto promise = std::make_shared<QPromise<std::shared_ptr<GlobePictures>>>();
    promise->future().then(this, [this, width = width, withLand, withLights](const std::shared_ptr<GlobePictures> &read) {
        take(std::move(*read), width, withLand, withLights);
    });
    QThreadPool::globalInstance()->start([promise, width = width, withLand, withLights] {
        promise->start();
        promise->addResult(std::make_shared<GlobePictures>(GlobePictures::read(width, withLand, withLights)));
        promise->finish();
    });
}

// A picture that could not be read counts as here, so that nobody waits for it forever.
void GlobeItem::take(GlobePictures &&read, int readWidth, bool withLand, bool withLights) {
    isLoading = false;
    if (readWidth == width) {
        if (withLand) {
            hasLand = true;
            arrived.land = std::move(read.land);
            arrived.landSize = read.landSize;
        }
        if (withLights && wantsLights) {
            hasLights = true;
            arrived.lights = std::move(read.lights);
        }
        update();
    }
    load();
    emit readyChanged();
}

QSGNode *GlobeItem::updatePaintNode(QSGNode *old, UpdatePaintNodeData *) {
    auto *node = static_cast<GlobeNode *>(old);
    if (!node || node->isReleased) {
        // What an earlier node had went with it.
        if (!node) node = new GlobeNode(window());
        node->isReleased = false;
        hasLand = hasLand && !arrived.land.isNull();
        hasLights = hasLights && !arrived.lights.isNull();
        QMetaObject::invokeMethod(this, &GlobeItem::load, Qt::QueuedConnection);
    }
    node->frame = frame;
    node->drawn = drawn;
    node->refuses = refuses;
    if (!arrived.land.isNull()) {
        node->arrived.land = std::exchange(arrived.land, {});
        node->arrived.landSize = arrived.landSize;
    }
    if (!arrived.lights.isNull()) node->arrived.lights = std::exchange(arrived.lights, {});
    node->keepsLights = wantsLights;
    node->markDirty(QSGNode::DirtyMaterial);
    return node;
}
