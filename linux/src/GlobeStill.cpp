#include "GlobeStill.h"
#include <QOffscreenSurface>
#include <QVulkanInstance>

GlobeStill::GlobeStill(Backend backend) {
    if (backend == Vulkan) {
        instance = std::make_unique<QVulkanInstance>();
        instance->setApiVersion(instance->supportedApiVersion());
        instance->setExtensions(QRhiVulkanInitParams::preferredInstanceExtensions());
        if (!instance->create()) return;
        QRhiVulkanInitParams params;
        params.inst = instance.get();
        rhi.reset(QRhi::create(QRhi::Vulkan, &params));
    } else {
        QRhiGles2InitParams params;
        surface.reset(QRhiGles2InitParams::newFallbackSurface());
        params.fallbackSurface = surface.get();
        rhi.reset(QRhi::create(QRhi::OpenGLES2, &params));
    }
}

GlobeStill::~GlobeStill() {
    renderer.reset();
    rhi.reset();
}

QImage GlobeStill::drawn(const ScreenState &state) {
    for (Backend backend : {Vulkan, OpenGL})
        if (GlobeStill still(backend); still.isValid())
            if (QImage image = still.draw(state); !image.isNull()) return image;
    return {};
}

QImage GlobeStill::draw(const ScreenState &state) {
    if (!rhi) return {};
    const GlobeFrame frame = GlobeFrame::of(state);
    if (!renderer) renderer = std::make_unique<GlobeRenderer>(rhi.get());
    const int needed = GlobePictures::width(std::min(frame.size.width(), frame.size.height()));
    const bool withLand = needed != width, withLights = frame.look.showsLights() && (withLand || !hasLights);
    if (withLand || withLights) {
        const GlobePictures pictures = GlobePictures::read(needed, withLand, withLights);
        if (!pictures.land.isNull()) renderer->setLand(pictures.land, pictures.landSize);
        if (withLand || withLights) renderer->setLights(pictures.lights);
        width = needed;
        hasLights = withLights;
    }
    return draw(*renderer, frame);
}

// The caller keeps the frame until this returns, since uploads read its fields.
QImage GlobeStill::draw(GlobeRenderer &renderer, const GlobeFrame &frame) {
    std::unique_ptr<QRhiTexture> texture(rhi->newTexture(QRhiTexture::RGBA8, frame.size, 1, QRhiTexture::RenderTarget | QRhiTexture::UsedAsTransferSource));
    if (!texture->create()) return {};
    std::unique_ptr<QRhiTextureRenderTarget> target(rhi->newTextureRenderTarget({QRhiColorAttachment(texture.get())}));
    std::unique_ptr<QRhiRenderPassDescriptor> pass(target->newCompatibleRenderPassDescriptor());
    target->setRenderPassDescriptor(pass.get());
    if (!target->create()) return {};

    QMatrix4x4 toClip = rhi->clipSpaceCorrMatrix();
    // OpenGL reads a texture back from its last row, so there the picture is drawn upside down.
    const float height = float(frame.size.height()), bottom = rhi->isYUpInFramebuffer() ? 0 : height;
    toClip.ortho(0, float(frame.size.width()), bottom, height - bottom, -1, 1);
    QRhiCommandBuffer *commands = nullptr;
    if (rhi->beginOffscreenFrame(&commands) != QRhi::FrameOpSuccess) return {};
    renderer.prepare(commands, frame, toClip, 1, target.get());
    commands->beginPass(target.get(), frame.look.pageColor(), {1.0f, 0});
    const bool isDrawn = renderer.draw(commands, frame.size);
    QRhiReadbackResult result;
    auto *read = rhi->nextResourceUpdateBatch();
    read->readBackTexture(texture.get(), &result);
    commands->endPass(read);
    rhi->endOffscreenFrame();
    if (!isDrawn || result.data.isEmpty()) return {};
    return QImage(reinterpret_cast<const uchar *>(result.data.constData()), frame.size.width(), frame.size.height(), QImage::Format_RGBX8888).copy();
}
