#include "GlobeRenderer.h"
#include "Layers.hpp"
#include <QFile>
#include <QImageReader>
#include <QOpenGLContext>
#include <QOpenGLFunctions>
#include <cmath>
#include <cstring>
#include <vector>

// The same order as in globe_uniforms.glsl.
struct Uniforms {
    float toClip[16];
    float drawn[4], page[4], beyond[4], lineColor[4];
    float center[2];
    float radius, longitude, latitude, saltOpacity, between, hasSalt;
    float hasMotion, hasSecond, secondHasMotion, zoom;
    float scaleTop, scaleBottom, colorStep, lineWidth;
    float linesFrom[2], linesSize[2];
    float sun[4];   // toward it, in the frame where the globe's middle longitude faces the camera
};
static_assert(sizeof(Uniforms) == 224);

static QShader shader(const QString &name) {
    QFile file(":/globe/shaders/" + name + ".qsb");
    return file.open(QIODevice::ReadOnly) ? QShader::fromSerialized(file.readAll()) : QShader();
}

// Makes an RGBX picture smaller as ImageIO does on the Mac, so that the lights are the same: by a Catmull-Rom curve as
// wide as the reduction, with the first and last pixels of both pictures in the same places.
static QImage smaller(const QImage &from, QSize size) {
    struct Tap { int first; std::vector<float> weights; };
    const auto taps = [](int from, int to) {
        const double reach = double(from) / to;
        std::vector<Tap> all;
        for (int i = 0; i < to; ++i) {
            const double at = double(i) * (from - 1) / (to - 1);
            Tap tap{std::max(int(std::ceil(at - 2 * reach)), 0), {}};
            float sum = 0;
            for (int j = tap.first; j <= std::min(int(at + 2 * reach), from - 1); ++j) {
                const double d = std::abs(j - at) / reach;
                tap.weights.push_back(float(d < 1 ? (1.5 * d - 2.5) * d * d + 1 : ((2.5 - 0.5 * d) * d - 4) * d + 2));
                sum += tap.weights.back();
            }
            for (float &weight : tap.weights) weight /= sum;
            all.push_back(std::move(tap));
        }
        return all;
    };
    const auto across = taps(from.width(), size.width()), down = taps(from.height(), size.height());
    QImage to(size, QImage::Format_RGBX8888);
    std::vector<float> row(size_t(from.width()) * 4);
    for (int y = 0; y < size.height(); ++y) {
        std::fill(row.begin(), row.end(), 0.0f);
        for (size_t j = 0; j < down[size_t(y)].weights.size(); ++j) {
            const uchar *line = from.constScanLine(down[size_t(y)].first + int(j));
            const float weight = down[size_t(y)].weights[j];
            for (size_t x = 0; x < row.size(); ++x) row[x] += weight * line[x];
        }
        uchar *out = to.scanLine(y);
        for (const Tap &tap : across) {
            float sum[4] = {0.5f, 0.5f, 0.5f, 0.5f};
            const float *in = row.data() + size_t(tap.first) * 4;
            for (const float weight : tap.weights)
                for (int k = 0; k < 4; ++k) sum[k] += weight * *in++;
            for (const float value : sum) *out++ = uchar(std::clamp(value, 0.0f, 255.0f));
        }
    }
    return to;
}

static QByteArray contents(const QString &name) {
    QFile file(name);
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

GlobePictures GlobePictures::read(int width, bool withLand, bool withLights) {
    GlobePictures pictures;
    if (withLand) {
        const QByteArray rings = contents(":/globe/land-50m.bin");
        const QSize size(width / 2, width / 4);   // as on the Mac
        QByteArray map(size.width() * size.height(), 0);
        if (salt_land_map(reinterpret_cast<const uint8_t *>(rings.constData()), size_t(rings.size()), quint32(size.width()),
                          quint32(size.height()), reinterpret_cast<uint8_t *>(map.data()))) {
            pictures.land = std::move(map);
            pictures.landSize = size;
        } else {
            qWarning("The map of the land could not be read");
        }
    }
    if (!withLights) return pictures;
    QImageReader reader(":/globe/black-marble-2016.jpg");
    QImage image = reader.read();
    if (image.isNull()) {
        qWarning("The Black Marble image could not be read: %s", qPrintable(reader.errorString()));
        return pictures;
    }
    image.convertTo(QImage::Format_RGBX8888);
    pictures.lights = image.width() > width ? smaller(image, QSize(width, width / 2)) : std::move(image);
    return pictures;
}

GlobeRenderer::GlobeRenderer(QRhi *rhi) : rhi(rhi) {
    uniforms.reset(rhi->newBuffer(QRhiBuffer::Dynamic, QRhiBuffer::UniformBuffer, sizeof(Uniforms)));
    uniforms->create();
    const auto sampler = [&](QRhiSampler::Filter mips, QRhiSampler::AddressMode across) {
        std::unique_ptr<QRhiSampler> made(rhi->newSampler(QRhiSampler::Linear, QRhiSampler::Linear, mips, across, QRhiSampler::ClampToEdge));
        made->create();
        return made;
    };
    pictureSampler = sampler(QRhiSampler::Linear, QRhiSampler::Repeat);
    // OpenGL reads nothing but black where a sampler wants smaller copies and the texture has none.
    fieldSampler = sampler(QRhiSampler::None, QRhiSampler::Repeat);
    rampSampler = sampler(QRhiSampler::None, QRhiSampler::ClampToEdge);
    blank = makeTexture(QRhiTexture::RGBA8, {1, 1});
    batch()->uploadTexture(blank.get(), QRhiTextureUploadEntry(0, 0, QRhiTextureSubresourceUploadDescription(QByteArray(4, 0))));

    const QByteArray bytes = contents(":/globe/borders-50m.bin");
    if (bytes.size() < 16) return;
    points.reset(rhi->newBuffer(QRhiBuffer::Immutable, QRhiBuffer::VertexBuffer, quint32(bytes.size())));
    if (!points->create()) return;
    batch()->uploadStaticBuffer(points.get(), bytes.constData());
    // The file starts and ends with a break, so the first and the last pair of points are not a segment.
    segments = quint32(bytes.size() / 4 - 3);
}

GlobeRenderer::~GlobeRenderer() {
    if (updates) updates->release();
    dropLights();
}

// Everything to upload before the next pass.
QRhiResourceUpdateBatch *GlobeRenderer::batch() {
    if (!updates) updates = rhi->nextResourceUpdateBatch();
    return updates;
}

GlobeRenderer::Texture GlobeRenderer::makeTexture(QRhiTexture::Format format, QSize size, QRhiTexture::Flags flags) {
    bound.clear();   // a new texture may stand where an old one stood in memory
    Texture texture(rhi->newTexture(format, size, 1, flags));
    if (!texture->create()) {
        qWarning("A texture of %d by %d was not created", size.width(), size.height());
        return nullptr;
    }
    return texture;
}

void GlobeRenderer::setLand(const QByteArray &map, QSize size) {
    land = makeTexture(QRhiTexture::R8, size, QRhiTexture::MipMapped | QRhiTexture::UsedWithGenerateMips);
    if (!land) return;
    QRhiTextureSubresourceUploadDescription data(map);
    data.setDataStride(quint32(size.width()));
    batch()->uploadTexture(land.get(), QRhiTextureUploadEntry(0, 0, data));
    batch()->generateMips(land.get());
}

void GlobeRenderer::setLights(const QImage &image) {
    if (lights) dropLights();
    if (image.isNull()) return;
    const int most = rhi->resourceLimit(QRhi::TextureSizeMax);
    const QImage fits = image.width() <= most ? image : image.scaledToWidth(most, Qt::SmoothTransformation);
    const QRhiTexture::Flags flags = QRhiTexture::MipMapped | QRhiTexture::UsedWithGenerateMips | QRhiTexture::sRGB;
    if (rhi->backend() != QRhi::OpenGLES2) {
        lights = makeTexture(QRhiTexture::RGBA8, fits.size(), flags);
        if (!lights) return;
        batch()->uploadTexture(lights.get(), fits);
        batch()->generateMips(lights.get());
        return;
    }
    // QRhi 6.12 leaves sRGB out of this format on OpenGL, and the lights would be too bright. So the texture is made here.
    rhi->makeThreadLocalNativeContextCurrent();
    auto *gl = QOpenGLContext::currentContext()->functions();
    gl->glGenTextures(1, &ownLights);
    gl->glBindTexture(GL_TEXTURE_2D, ownLights);
    gl->glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    gl->glTexImage2D(GL_TEXTURE_2D, 0, 0x8C43 /* GL_SRGB8_ALPHA8 */, fits.width(), fits.height(), 0, GL_RGBA, GL_UNSIGNED_BYTE, fits.constBits());
    gl->glGenerateMipmap(GL_TEXTURE_2D);
    gl->glBindTexture(GL_TEXTURE_2D, 0);
    lights.reset(rhi->newTexture(QRhiTexture::RGBA8, fits.size(), 1, flags));
    if (!lights->createFrom({ownLights, 0})) dropLights();
}

void GlobeRenderer::dropLights() {
    lights.reset();
    bound.clear();
    if (!ownLights) return;
    rhi->makeThreadLocalNativeContextCurrent();
    QOpenGLContext::currentContext()->functions()->glDeleteTextures(1, &ownLights);
    ownLights = 0;
}

template <size_t N>
QRhiTexture *GlobeRenderer::upload(std::array<Slot, N> &pool, int64_t id, const Halves &data) {
    Slot *oldest = &pool[0];
    for (auto &slot : pool) {
        if (slot.id == id) { slot.lastUsed = tick; return slot.texture.get(); }
        if (slot.lastUsed < oldest->lastUsed) oldest = &slot;
    }
    constexpr bool isMotion = N == 3;
    constexpr QSize size = isMotion ? QSize(SALT_MOTION_COLUMNS, SALT_MOTION_ROWS) : QSize(SALT_COLUMNS, SALT_ROWS);
    if (!oldest->texture && allowed("field")) oldest->texture = makeTexture(isMotion ? QRhiTexture::RGBA16F : QRhiTexture::R16F, size);
    if (!oldest->texture) return nullptr;
    QByteArray texels;
    if (isMotion) {
        // QRhi has no texture of two halves.
        texels.resize(qsizetype(SALT_MOTION_VALUES) * 4);
        auto *to = reinterpret_cast<uint32_t *>(texels.data());
        for (int i = 0; i < SALT_MOTION_VALUES / 2; ++i) {
            std::memcpy(to + i * 2, data.get() + i * 2, 4);
            to[i * 2 + 1] = 0;
        }
    } else {
        // Not copied: the frame keeps it until the batch is used.
        texels = QByteArray::fromRawData(reinterpret_cast<const char *>(data.get()), qsizetype(SALT_CELLS) * 2);
    }
    batch()->uploadTexture(oldest->texture.get(), QRhiTextureUploadEntry(0, 0, QRhiTextureSubresourceUploadDescription(texels)));
    oldest->id = id;
    oldest->lastUsed = tick;
    return oldest->texture.get();
}

// Made when first needed.
QRhiTexture *GlobeRenderer::ramp(SaltStyle style, SaltLayer layer) {
    auto &known = ramps[{style.look, style.palette, layer}];
    if (known) return known.get();
    known = makeTexture(QRhiTexture::RGBA16F, {512, 1});
    if (!known) return nullptr;
    std::array<SaltHalf, 512 * 4> halves;
    for (int i = 0; i < 512; ++i) {
        float c[4];
        salt_color(style, layer, salt_scale_value(layer, float(i) / 511), c);
        for (int k = 0; k < 4; ++k) halves[size_t(i * 4 + k)] = static_cast<SaltHalf>(k < 3 ? toLinear(c[k]) : c[k]);
    }
    batch()->uploadTexture(known.get(), QRhiTextureUploadEntry(0, 0, QRhiTextureSubresourceUploadDescription(halves.data(), sizeof halves)));
    return known.get();
}

// Uploads what one layer needs and lists its textures. True if it has motion.
bool GlobeRenderer::bind(Pool &pool, const GlobeLayer &layer, bool hasSalt, SaltStyle style, std::vector<QRhiTexture *> &textures) {
    if (!hasSalt) {
        textures.insert(textures.end(), 6, blank.get());   // unread, but every texture must be set
        return false;
    }
    // The same time in two layers must not share a texture, and the slots outlive a change of layer.
    const auto key = [&](int64_t id) { return id * SALT_LAYER_COUNT + layer.kind; };
    textures.push_back(upload(pool.fields, key(layer.idA), layer.a));
    textures.push_back(upload(pool.fields, key(layer.idB), layer.b));
    textures.push_back(ramp(style, layer.kind));
    QRhiTexture *across = layer.across ? upload(pool.motions, key(layer.idAcross), layer.across) : blank.get();
    textures.push_back(across);
    textures.push_back(layer.across && layer.before ? upload(pool.motions, key(layer.idBefore), layer.before) : across);
    textures.push_back(layer.across && layer.after ? upload(pool.motions, key(layer.idAfter), layer.after) : across);
    return bool(layer.across);
}

// All four scales of a look at once, so that no later frame waits for one.
void GlobeRenderer::preparePipelines(SaltLook look, int globe, bool hasSun, QRhiRenderTarget *target) {
    std::vector<quint32> key = {quint32(look), quint32(globe), quint32(hasSun), quint32(target->sampleCount())};
    for (quint32 part : target->renderPassDescriptor()->serializedFormat()) key.push_back(part);
    if (key == pipelineKey) return;
    const QShader vertex = shader("globe.vert");
    for (int scale = 0; scale < 4; ++scale) {
        auto &pipeline = pipelines[size_t(scale)];
        pipeline.reset(rhi->newGraphicsPipeline());
        pipeline->setTopology(QRhiGraphicsPipeline::TriangleStrip);
        pipeline->setShaderStages({{QRhiShaderStage::Vertex, vertex},
                                   {QRhiShaderStage::Fragment, shader(QString("globe_%1%2%3%4.frag").arg(int(look)).arg(globe).arg(scale).arg(hasSun ? "_sun" : ""))}});
        QRhiGraphicsPipeline::TargetBlend blend;   // over what is there, with the color already multiplied
        blend.enable = true;
        pipeline->setTargetBlends({blend});
        pipeline->setSampleCount(target->sampleCount());
        pipeline->setShaderResourceBindings(bindings.get());
        pipeline->setRenderPassDescriptor(target->renderPassDescriptor());
        if (!pipeline->create() || !allowed("globe")) {
            qWarning("The globe's shader was refused");
            pipeline.reset();
        }
    }
    pipelineKey = std::move(key);
}

// How much of each pixel borders cover.
bool GlobeRenderer::prepareLines(QSize size) {
    if (lines && lines->pixelSize() == size) return true;
    linePipeline.reset();
    lineTarget.reset();
    lines.reset();
    bound.clear();
    Texture made = makeTexture(QRhiTexture::R8, size, QRhiTexture::RenderTarget);   // kept only if all that uses it is made too
    if (!made) return false;
    lineTarget.reset(rhi->newTextureRenderTarget({QRhiColorAttachment(made.get())}));
    linePass.reset(lineTarget->newCompatibleRenderPassDescriptor());
    lineTarget->setRenderPassDescriptor(linePass.get());
    if (!lineTarget->create()) return false;
    lineBindings.reset(rhi->newShaderResourceBindings());
    lineBindings->setBindings({QRhiShaderResourceBinding::uniformBuffer(
        0, QRhiShaderResourceBinding::VertexStage | QRhiShaderResourceBinding::FragmentStage, uniforms.get())});
    if (!lineBindings->create()) return false;
    linePipeline.reset(rhi->newGraphicsPipeline());
    linePipeline->setTopology(QRhiGraphicsPipeline::TriangleStrip);
    linePipeline->setShaderStages({{QRhiShaderStage::Vertex, shader("borders.vert")}, {QRhiShaderStage::Fragment, shader("borders.frag")}});
    // The same points four times, each a point further: the one before the segment, its two ends, and the one after.
    QRhiVertexInputLayout layout;
    const QRhiVertexInputBinding each(4, QRhiVertexInputBinding::PerInstance);
    layout.setBindings({each, each, each, each});
    layout.setAttributes({{0, 0, QRhiVertexInputAttribute::SInt, 0}, {1, 1, QRhiVertexInputAttribute::SInt, 0},
                          {2, 2, QRhiVertexInputAttribute::SInt, 0}, {3, 3, QRhiVertexInputAttribute::SInt, 0}});
    linePipeline->setVertexInputLayout(layout);
    QRhiGraphicsPipeline::TargetBlend larger;
    larger.enable = true;
    larger.srcColor = larger.dstColor = larger.srcAlpha = larger.dstAlpha = QRhiGraphicsPipeline::One;
    larger.opColor = larger.opAlpha = QRhiGraphicsPipeline::Max;
    linePipeline->setTargetBlends({larger});
    linePipeline->setShaderResourceBindings(lineBindings.get());
    linePipeline->setRenderPassDescriptor(linePass.get());
    if (!linePipeline->create() || !allowed("lines")) return false;
    lines = std::move(made);
    return true;
}

void GlobeRenderer::prepare(QRhiCommandBuffer *commands, const GlobeFrame &f, const QMatrix4x4 &toClip, float opacity, QRhiRenderTarget *target) {
    ++tick;
    current = nullptr;
    isRefused = false;
    const QRect drawn = f.drawn();
    if (drawn.isEmpty()) return;

    // Two layers are drawn together or not at all, and never at different times.
    const bool agrees = !f.second || (f.second->a && f.second->b && f.second->idA == f.first.idA && f.second->idB == f.first.idB);
    const bool hasSalt = f.first.a && f.first.b && f.saltOpacity > 0 && agrees;
    const SaltStyle style = f.look.core(f.second ? 2 : 1);
    const bool isDay = style.look == SALT_LOOK_DAY;
    int globe = f.look.coreGlobe();
    if (globe == SALT_GLOBE_LIGHTS && (isDay || !lights)) globe = SALT_GLOBE_DARK;
    const Layer &layer = layerInfo(f.first.kind);
    const bool isShared = f.top > 0;

    const int around = int(std::ceil(f.radius)) + 2;
    const QPoint linesFrom(int(f.centerX) - around, int(f.centerY) - around);
    const QSize linesSize(2 * around + 1, 2 * around + 1);
    const bool hasLines = f.borderWidth > 0 && segments && prepareLines(linesSize);

    Uniforms u{};
    std::memcpy(u.toClip, toClip.constData(), sizeof u.toClip);
    u.drawn[0] = float(drawn.x()); u.drawn[1] = float(drawn.y()); u.drawn[2] = float(drawn.width()); u.drawn[3] = float(drawn.height());
    const auto page = f.look.page();
    for (size_t i = 0; i < 3; ++i) u.page[i] = toLinear(page[i]);
    u.page[3] = opacity;
    std::copy(layer.beyond, layer.beyond + 3, u.beyond);
    u.beyond[3] = isShared ? 0 : layer.beyondRate;
    // Past the scale's end the color goes on the same way: lighter on the dark globe, darker on the pale one.
    if (isDay || style.palette != SALT_PALETTE_BY_LAYER) {
        float stops[6][4];
        rampStops(style, f.first.kind, stops);
        for (int i = 0; i < 3; ++i) u.beyond[i] = isDay ? toLinear(stops[5][i]) * 0.35f : 0.4f * toLinear(stops[5][i]) + 0.6f;
    }
    const float dark[] = {0.07f, 0.13f, 0.27f, 0.24f}, light[] = {0.70f, 0.85f, 1.00f, 0.28f};
    if (hasLines) std::copy_n(isDay ? dark : light, 4, u.lineColor);
    const float rad = float(M_PI) / 180;
    u.center[0] = f.centerX; u.center[1] = f.centerY;
    u.radius = f.radius;
    u.longitude = f.longitude * rad;
    u.latitude = f.latitude * rad;
    u.saltOpacity = f.saltOpacity;
    u.between = f.mix;
    u.hasSalt = hasSalt;
    u.scaleTop = isShared ? f.top : layer.scaleTop;
    u.scaleBottom = layer.scaleBottom;
    u.colorStep = 1.0f / 255;
    u.lineWidth = f.borderWidth;
    u.linesFrom[0] = float(linesFrom.x()); u.linesFrom[1] = float(linesFrom.y());
    u.linesSize[0] = float(linesSize.width()); u.linesSize[1] = float(linesSize.height());
    u.zoom = f.zoom;
    const bool hasSun = f.sun && !isDay;
    if (hasSun) {
        const float east = (float(f.sun->longitude) - f.longitude) * rad, north = float(f.sun->latitude) * rad;
        u.sun[0] = std::cos(north) * std::sin(east); u.sun[1] = std::sin(north); u.sun[2] = std::cos(north) * std::cos(east);
    }

    std::vector<QRhiTexture *> textures = {globe == SALT_GLOBE_LIGHTS ? lights.get() : blank.get(), land ? land.get() : blank.get(),
                                           hasLines ? lines.get() : blank.get()};
    u.hasMotion = bind(pools[0], f.first, hasSalt, style, textures);
    u.hasSecond = hasSalt && f.second;
    u.secondHasMotion = bind(pools[1], f.second.value_or(GlobeLayer()), hasSalt && f.second, style, textures);
    // A field that got no texture takes both layers with it, and is never read as zeros.
    if (std::ranges::find(textures, nullptr) != textures.end()) {
        u.hasSalt = u.hasMotion = u.hasSecond = u.secondHasMotion = 0;
        std::ranges::replace(textures, nullptr, blank.get());
    }
    batch()->updateDynamicBuffer(uniforms.get(), 0, sizeof u, &u);

    if (!bindings || textures != bound) {
        const bool isNew = !bindings;
        if (isNew) bindings.reset(rhi->newShaderResourceBindings());
        std::vector<QRhiShaderResourceBinding> all = {QRhiShaderResourceBinding::uniformBuffer(
            0, QRhiShaderResourceBinding::VertexStage | QRhiShaderResourceBinding::FragmentStage, uniforms.get())};
        for (size_t i = 0; i < textures.size(); ++i)
            all.push_back(QRhiShaderResourceBinding::sampledTexture(int(i) + 1, QRhiShaderResourceBinding::FragmentStage, textures[i],
                                                                    (i < 2 ? pictureSampler : i % 6 == 5 ? rampSampler : fieldSampler).get()));
        bindings->setBindings(all.begin(), all.end());
        if (isNew) bindings->create(); else bindings->updateResources();
        bound = textures;
    }

    if (hasLines) {
        commands->beginPass(lineTarget.get(), Qt::black, {1.0f, 0}, std::exchange(updates, nullptr));
        commands->setGraphicsPipeline(linePipeline.get());
        commands->setViewport(QRhiViewport(0, 0, float(linesSize.width()), float(linesSize.height())));
        commands->setShaderResources(lineBindings.get());
        const QRhiCommandBuffer::VertexInput inputs[] = {{points.get(), 0}, {points.get(), 4}, {points.get(), 8}, {points.get(), 12}};
        commands->setVertexInput(0, 4, inputs);
        commands->draw(4, segments);
        commands->endPass();
    } else {
        commands->resourceUpdate(std::exchange(updates, nullptr));
    }
    preparePipelines(style.look, globe, hasSun, target);
    current = pipelines[isShared ? 3 : layer.logarithmic ? 2 : layer.linear ? 1 : 0].get();
    isRefused = !current;
}

bool GlobeRenderer::draw(QRhiCommandBuffer *commands, QSize target) {
    if (!current) return !isRefused;   // a look the GPU refused is an empty picture, not a crash
    commands->setGraphicsPipeline(current);
    commands->setViewport(QRhiViewport(0, 0, float(target.width()), float(target.height())));
    commands->setShaderResources(bindings.get());
    commands->draw(4);
    return true;
}
