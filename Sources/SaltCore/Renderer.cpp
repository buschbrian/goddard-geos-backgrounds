#define NS_PRIVATE_IMPLEMENTATION
#define CA_PRIVATE_IMPLEMENTATION
#define MTL_PRIVATE_IMPLEMENTATION
#include <Foundation/Foundation.hpp>
#include <Metal/Metal.hpp>
#include <QuartzCore/QuartzCore.hpp>

#include "Layers.hpp"
#include "Shaders.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>
#include <string>
#include <tuple>
#include <unistd.h>
#include <vector>

namespace {

struct alignas(8) Uniforms {
    float center[2];
    float radius, longitude, latitude, saltOpacity, mix, hasSalt, hasMotion, colorStep;
    float scaleTop, beyondRate, beyond[3], scaleBottom, hasSecond, secondHasMotion;
    float page[3];
    float zoom;
    float sun[3];
};

// The shader's Lines.
struct Lines {
    float size[2];
    float width, padding;
    float color[4];
};

// The glass shader's Glass.
struct alignas(16) Pane {
    float origin[2], size[2], screen[2], lamp[2];
    float corner, strength, isDay, pixels;
    float page[4];
};

struct Slot {
    NS::SharedPtr<MTL::Texture> texture;
    int64_t id = INT64_MIN;
    uint64_t lastUsed = 0;
};

}  // namespace

struct SaltRenderer {
    NS::SharedPtr<MTL::Device> device;
    NS::SharedPtr<MTL::CommandQueue> queue;
    MTL::PixelFormat pixelFormat;
    NS::SharedPtr<MTL::Library> libraries[2];   // for the whole globe and for a closer view
    static constexpr int kGlobes = 3, kScales = 4;
    NS::SharedPtr<MTL::RenderPipelineState> pipelines[SALT_LOOK_COUNT][kGlobes][kScales][2][2];
    NS::SharedPtr<MTL::Texture> earth, land, sea;   // sea is one texel of water, the land until there is a map
    NS::SharedPtr<MTL::RenderPipelineState> borderPipelines[2];
    NS::SharedPtr<MTL::Buffer> borders;   // int16 pairs, as in the file
    std::vector<NS::SharedPtr<MTL::Texture>> coverages;   // one for each size of drawing
    NS::SharedPtr<MTL::Texture> ramps[SALT_LOOK_COUNT][SALT_PALETTE_COUNT][SALT_LAYER_COUNT];
    // Two fields are visible at once. Four slots keep a new upload off any texture the GPU may still read.
    struct Pool {
        std::array<Slot, 4> slots;
        std::array<Slot, 5> motionSlots;
    };
    // The second layer has its own, made when first needed, so neither layer can push out the other's.
    std::array<Pool, 2> pools;
    uint64_t tick = 0;
    NS::SharedPtr<MTL::RenderPipelineState> glassPipeline;   // made when glass is first drawn
    NS::SharedPtr<MTL::Texture> behind;   // the picture the glass shows

    NS::SharedPtr<MTL::Texture> makeTexture(MTL::PixelFormat format, uint32_t w, uint32_t h, bool mips,
                                            MTL::TextureUsage usage = MTL::TextureUsageShaderRead) {
        auto *d = MTL::TextureDescriptor::texture2DDescriptor(format, w, h, mips);
        d->setStorageMode(MTL::StorageModeShared);
        d->setUsage(usage);
        return NS::TransferPtr(device->newTexture(d));
    }

    /// In the GPU's own compressed form, which a shared texture cannot have. Colors may lose a little where the GPU knows how to halve their memory.
    NS::SharedPtr<MTL::Texture> makeMipmapped(MTL::PixelFormat format, uint32_t w, uint32_t h, const uint8_t *data, size_t bytesPerTexel) {
        auto *d = MTL::TextureDescriptor::texture2DDescriptor(format, w, h, true);
        d->setStorageMode(MTL::StorageModePrivate);
        d->setUsage(MTL::TextureUsageShaderRead | MTL::TextureUsageRenderTarget);
        if (bytesPerTexel == 4 && device->supportsFamily(MTL::GPUFamilyApple8)) d->setCompressionType(MTL::TextureCompressionTypeLossy);
        auto texture = NS::TransferPtr(device->newTexture(d));
        if (!texture) {
            d->setCompressionType(MTL::TextureCompressionTypeLossless);
            texture = NS::TransferPtr(device->newTexture(d));
        }
        // Read where it is if it starts on a page, as large pictures do. The rest of its last page is then readable too.
        const size_t length = size_t(w) * h * bytesPerTexel, page = size_t(getpagesize());
        auto from = NS::TransferPtr(uintptr_t(data) % page ? device->newBuffer(data, length, MTL::ResourceStorageModeShared)
                                                           : device->newBuffer(const_cast<uint8_t *>(data), (length + page - 1) / page * page, MTL::ResourceStorageModeShared, nullptr));
        if (!texture || !from) return {};
        auto *buffer = queue->commandBuffer();
        auto *blit = buffer->blitCommandEncoder();
        blit->copyFromBuffer(from.get(), 0, w * bytesPerTexel, length, MTL::Size(w, h, 1), texture.get(), 0, 0, MTL::Origin(0, 0, 0));
        blit->generateMipmaps(texture.get());
        blit->endEncoding();
        buffer->commit();
        buffer->waitUntilCompleted();
        return buffer->status() == MTL::CommandBufferStatusCompleted ? texture : NS::SharedPtr<MTL::Texture>();
    }

    // How much of each pixel borders cover so far, so that lines that meet are no stronger there. Lives only on the GPU during a pass.
    MTL::Texture *coverage(NS::UInteger width, NS::UInteger height) {
        for (auto &known : coverages) if (known->width() == width && known->height() == height) return known.get();
        auto *d = MTL::TextureDescriptor::texture2DDescriptor(MTL::PixelFormatR8Unorm, width, height, false);
        d->setStorageMode(MTL::StorageModeMemoryless);
        d->setUsage(MTL::TextureUsageRenderTarget);
        auto made = NS::TransferPtr(device->newTexture(d));
        return made ? coverages.emplace_back(made).get() : nullptr;
    }

    // Made when first needed. The scale is numbered as in the shader.
    MTL::RenderPipelineState *pipeline(SaltLook look, SaltGlobe globe, int scale, bool isClose, bool hasSun, NS::Error **problem = nullptr) {
        auto &known = pipelines[look][globe][scale][isClose][hasSun];
        if (known) return known.get();
        auto constants = NS::TransferPtr(MTL::FunctionConstantValues::alloc()->init());
        const bool isDay = look == SALT_LOOK_DAY;
        const int kind = globe;
        constants->setConstantValue(&isDay, MTL::DataTypeBool, NS::UInteger(0));
        constants->setConstantValue(&kind, MTL::DataTypeInt, NS::UInteger(1));
        constants->setConstantValue(&scale, MTL::DataTypeInt, NS::UInteger(2));
        constants->setConstantValue(&hasSun, MTL::DataTypeBool, NS::UInteger(3));
        auto &library = libraries[isClose];
        auto vertex = NS::TransferPtr(library->newFunction(MTLSTR("screenTriangle")));
        auto fragment = NS::TransferPtr(library->newFunction(MTLSTR("globe"), constants.get(), problem));
        if (!fragment) return nullptr;
        auto d = NS::TransferPtr(MTL::RenderPipelineDescriptor::alloc()->init());
        d->setVertexFunction(vertex.get());
        d->setFragmentFunction(fragment.get());
        d->colorAttachments()->object(0)->setPixelFormat(pixelFormat);
        d->colorAttachments()->object(1)->setPixelFormat(MTL::PixelFormatR8Unorm);
        d->colorAttachments()->object(1)->setWriteMask(MTL::ColorWriteMaskNone);
        known = NS::TransferPtr(device->newRenderPipelineState(d.get(), problem));
        return known.get();
    }

    template <size_t N>
    MTL::Texture *upload(std::array<Slot, N> &pool, int64_t id, const uint16_t *data, size_t bytesPerCell) {
        Slot *oldest = &pool[0];
        for (auto &slot : pool) {
            if (slot.id == id) { slot.lastUsed = tick; return slot.texture.get(); }
            if (slot.lastUsed < oldest->lastUsed) oldest = &slot;
        }
        const auto w = oldest->texture->width(), h = oldest->texture->height();
        oldest->texture->replaceRegion(MTL::Region(0, 0, w, h), 0, data, w * bytesPerCell);
        oldest->id = id;
        oldest->lastUsed = tick;
        return oldest->texture.get();
    }

    bool fill(Pool &pool) {
        for (auto &slot : pool.slots) {
            if (!slot.texture) slot.texture = makeTexture(MTL::PixelFormatR16Float, SALT_COLUMNS, SALT_ROWS, false);
            if (!slot.texture) return false;
        }
        for (auto &slot : pool.motionSlots) {
            if (!slot.texture) slot.texture = makeTexture(MTL::PixelFormatRG16Float, SALT_MOTION_COLUMNS, SALT_MOTION_ROWS, false);
            if (!slot.texture) return false;
        }
        return true;
    }

    // Uploads what one layer needs and binds it from the given index on. True if it has motion.
    bool bind(MTL::RenderCommandEncoder *encoder, Pool &pool, const SaltFrame &f, bool hasSalt, SaltStyle style, NS::UInteger first) {
        auto &[slots, motionSlots] = pool;
        // The same time in two layers must not share a texture.
        auto key = [&](int64_t step) { return step * SALT_LAYER_COUNT + f.layer; };
        MTL::Texture *a = hasSalt ? upload(slots, key(f.idA), f.fieldA, 2) : slots[0].texture.get();
        MTL::Texture *b = hasSalt ? upload(slots, key(f.idB), f.fieldB, 2) : slots[0].texture.get();
        const bool hasMotion = hasSalt && f.motion;
        MTL::Texture *motion = hasMotion ? upload(motionSlots, key(f.idMotion), f.motion, 4) : motionSlots[0].texture.get();
        MTL::Texture *before = hasMotion && f.motionBefore ? upload(motionSlots, key(f.idBefore), f.motionBefore, 4) : motion;
        MTL::Texture *after = hasMotion && f.motionAfter ? upload(motionSlots, key(f.idAfter), f.motionAfter, 4) : motion;
        for (MTL::Texture *t : {a, b, ramps[style.look][style.palette][f.layer].get(), motion, before, after}) encoder->setFragmentTexture(t, first++);
        return hasMotion;
    }

    void encode(MTL::CommandBuffer *buffer, MTL::Texture *target, const SaltFrame &f) {
        ++tick;
        // Two layers are drawn together or not at all, and never at different times.
        const SaltFrame *second = f.second;
        const bool agrees = !second || (second->fieldA && second->fieldB && second->idA == f.idA && second->idB == f.idB && fill(pools[1]));
        const bool hasSalt = f.fieldA && f.fieldB && f.saltOpacity > 0 && agrees;
        const Layer &layer = layerInfo(f.layer);
        const float rad = float(M_PI) / 180.0f;
        Uniforms u{{f.centerX, f.centerY}, f.radius, f.centerLongitude * rad, f.centerLatitude * rad,
                         f.saltOpacity, f.mix, hasSalt ? 1.0f : 0.0f, 0.0f,
                         target->pixelFormat() == MTL::PixelFormatBGR10A2Unorm ? 1.0f / 1023 : 1.0f / 255,
                         f.scaleTop > 0 ? f.scaleTop : layer.scaleTop, f.scaleTop > 0 ? 0.0f : layer.beyondRate,
                         {layer.beyond[0], layer.beyond[1], layer.beyond[2]}, layer.scaleBottom, 0.0f, 0.0f, {}, std::max(f.zoom, 1.0f), {}};

        for (int i = 0; i < 3; ++i) u.page[i] = toLinear(f.page[i]);
        // Past the scale's end the color goes on the same way: lighter on the dark globe, darker on the pale one.
        if (f.style.look == SALT_LOOK_DAY || f.style.palette != SALT_PALETTE_BY_LAYER) {
            float stops[6][4];
            rampStops(f.style, f.layer, stops);
            for (int i = 0; i < 3; ++i) u.beyond[i] = f.style.look == SALT_LOOK_DAY ? toLinear(stops[5][i]) * 0.35f : 0.4f * toLinear(stops[5][i]) + 0.6f;
        }

        // Toward the sun, with north up and the globe's own middle longitude toward the camera.
        const bool hasSun = f.hasSun && f.style.look != SALT_LOOK_DAY;
        const float east = (f.sunLongitude - f.centerLongitude) * rad, north = f.sunLatitude * rad;
        if (hasSun) std::tie(u.sun[0], u.sun[1], u.sun[2]) = std::tuple(std::cos(north) * std::sin(east), std::sin(north), std::cos(north) * std::cos(east));

        auto *pass = MTL::RenderPassDescriptor::renderPassDescriptor();
        auto *color = pass->colorAttachments()->object(0);
        color->setTexture(target);
        auto *covered = coverage(target->width(), target->height());
        pass->colorAttachments()->object(1)->setTexture(covered);
        pass->colorAttachments()->object(1)->setLoadAction(MTL::LoadActionClear);
        pass->colorAttachments()->object(1)->setStoreAction(MTL::StoreActionDontCare);
        auto *state = !covered ? nullptr : pipeline(f.style.look, f.globe, f.scaleTop > 0 ? 3 : layer.logarithmic ? 2 : layer.linear ? 1 : 0, u.zoom > 1, hasSun);
        color->setLoadAction(state ? MTL::LoadActionDontCare : MTL::LoadActionClear);
        color->setStoreAction(MTL::StoreActionStore);
        auto *encoder = buffer->renderCommandEncoder(pass);
        // A look the GPU refused is an empty picture, not a crash.
        if (!state) return encoder->endEncoding();
        encoder->setRenderPipelineState(state);
        if (f.style.look == SALT_LOOK_NIGHT && f.globe == SALT_GLOBE_LIGHTS) encoder->setFragmentTexture(earth.get(), 0);
        encoder->setFragmentTexture(land.get(), 13);
        u.hasMotion = bind(encoder, pools[0], f, hasSalt, f.style, 1);
        if (second && hasSalt) {
            u.hasSecond = 1;
            u.secondHasMotion = bind(encoder, pools[1], *second, true, f.style, 7);
        } else {
            bind(encoder, pools[0], f, false, f.style, 7);   // unread, but every texture must be set
        }
        encoder->setFragmentBytes(&u, sizeof u, 0);
        encoder->drawPrimitives(MTL::PrimitiveTypeTriangle, NS::UInteger(0), NS::UInteger(3));
        if (borders && f.borderWidth > 0) {
            const Lines lines = f.style.look == SALT_LOOK_DAY
                ? Lines{{float(target->width()), float(target->height())}, f.borderWidth, 0, {0.07f, 0.13f, 0.27f, 0.24f}}
                : Lines{{float(target->width()), float(target->height())}, f.borderWidth, 0, {0.70f, 0.85f, 1.00f, 0.28f}};
            encoder->setRenderPipelineState(borderPipelines[u.zoom > 1].get());
            encoder->setVertexBytes(&u, sizeof u, 0);
            encoder->setVertexBytes(&lines, sizeof lines, 1);
            encoder->setVertexBuffer(borders.get(), 0, 2);
            encoder->setFragmentBytes(&lines, sizeof lines, 1);
            // One quad from each point to the next.
            encoder->drawPrimitives(MTL::PrimitiveTypeTriangleStrip, NS::UInteger(0), NS::UInteger(4), borders->length() / 4 - 1);
        }
        encoder->endEncoding();
    }

    bool prepareGlass(MTL::PixelFormat target, NS::UInteger width, NS::UInteger height) {
        if (!behind || behind->width() != width || behind->height() != height) {
            auto *d = MTL::TextureDescriptor::texture2DDescriptor(pixelFormat, width, height, true);
            d->setStorageMode(MTL::StorageModePrivate);
            d->setUsage(MTL::TextureUsageShaderRead | MTL::TextureUsageRenderTarget);
            behind = NS::TransferPtr(device->newTexture(d));
        }
        if (glassPipeline) return bool(behind);
        NS::Error *problem = nullptr;
        auto library = NS::TransferPtr(device->newLibrary(NS::String::string(kGlassSource, NS::UTF8StringEncoding), nullptr, &problem));
        if (!library) return false;
        auto vertex = NS::TransferPtr(library->newFunction(MTLSTR("paneTriangle")));
        auto fragment = NS::TransferPtr(library->newFunction(MTLSTR("pane")));
        auto d = NS::TransferPtr(MTL::RenderPipelineDescriptor::alloc()->init());
        d->setVertexFunction(vertex.get());
        d->setFragmentFunction(fragment.get());
        d->colorAttachments()->object(0)->setPixelFormat(target);
        glassPipeline = NS::TransferPtr(device->newRenderPipelineState(d.get(), &problem));
        return behind && glassPipeline;
    }

    void encodeGlass(MTL::CommandBuffer *buffer, MTL::Texture *target, const SaltFrame &f, const SaltGlass &g) {
        const bool isReady = prepareGlass(target->pixelFormat(), NS::UInteger(std::max(g.screenWidth * g.detail, 1.0f)), NS::UInteger(std::max(g.screenHeight * g.detail, 1.0f)));
        if (isReady) {
            encode(buffer, behind.get(), f);
            auto *blit = buffer->blitCommandEncoder();
            blit->generateMipmaps(behind.get());
            blit->endEncoding();
        }
        auto *pass = MTL::RenderPassDescriptor::renderPassDescriptor();
        auto *color = pass->colorAttachments()->object(0);
        color->setTexture(target);
        color->setLoadAction(MTL::LoadActionClear);
        color->setClearColor(MTL::ClearColor(0, 0, 0, 0));
        color->setStoreAction(MTL::StoreActionStore);
        auto *encoder = buffer->renderCommandEncoder(pass);
        // Glass the GPU refused is clear, not a crash.
        if (!isReady) return encoder->endEncoding();
        const Pane u{{g.x, g.y}, {g.width, g.height}, {g.screenWidth, g.screenHeight}, {g.lampX, g.lampY},
                     g.corner, g.strength, f.style.look == SALT_LOOK_DAY ? 1.0f : 0.0f, float(target->width()) / g.width, {f.page[0], f.page[1], f.page[2], 1}};
        encoder->setRenderPipelineState(glassPipeline.get());
        encoder->setFragmentBytes(&u, sizeof u, 0);
        encoder->setFragmentTexture(behind.get(), 0);
        encoder->drawPrimitives(MTL::PrimitiveTypeTriangle, NS::UInteger(0), NS::UInteger(3));
        encoder->endEncoding();
    }
};

SaltRenderer *salt_renderer_create(void *device, uint64_t pixelFormat, char *error, size_t errorLength) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    auto r = std::make_unique<SaltRenderer>();
    r->device = NS::RetainPtr(static_cast<MTL::Device *>(device));
    r->queue = NS::TransferPtr(r->device->newCommandQueue());

    NS::Error *problem = nullptr;
    auto fail = [&](const char *what) -> SaltRenderer * {
        std::snprintf(error, errorLength, "%s: %s", what,
                      problem ? problem->localizedDescription()->utf8String() : "unknown error");
        return nullptr;
    };
    r->pixelFormat = MTL::PixelFormat(pixelFormat);
    for (bool isClose : {false, true}) {
        const auto source = std::string(isClose ? "#define CLOSE 1\n" : "#define CLOSE 0\n") + kShaderSource;
        r->libraries[isClose] = NS::TransferPtr(r->device->newLibrary(NS::String::string(source.c_str(), NS::UTF8StringEncoding), nullptr, &problem));
        if (!r->libraries[isClose]) return fail("Shader did not compile");
    }
    if (!r->pipeline(SALT_LOOK_NIGHT, SALT_GLOBE_LIGHTS, 0, false, false, &problem)) return fail("Render pipeline was not created");

    if (!r->fill(r->pools[0])) return fail("Field textures were not created");
    r->sea = r->land = r->makeTexture(MTL::PixelFormatR8Unorm, 1, 1, false);
    if (!r->sea) return fail("Land texture was not created");
    constexpr uint8_t water = 0;
    r->sea->replaceRegion(MTL::Region(0, 0, 1, 1), 0, &water, 1);

    for (int look = 0; look < SALT_LOOK_COUNT; ++look)
    for (int palette = 0; palette < SALT_PALETTE_COUNT; ++palette)
    for (int layer = 0; layer < SALT_LAYER_COUNT; ++layer) {
        // 32-bit float textures cannot be filtered on every GPU, so store halves.
        std::array<SaltHalf, 512 * 4> halves;
        for (int i = 0; i < 512; ++i) {
            const float t = i / 511.0f;
            float c[4];
            salt_color({SaltLook(look), SaltPalette(palette)}, SaltLayer(layer), salt_scale_value(SaltLayer(layer), t), c);
            for (int k = 0; k < 4; ++k) halves[size_t(i * 4 + k)] = static_cast<SaltHalf>(k < 3 ? toLinear(c[k]) : c[k]);
        }
        auto &ramp = r->ramps[look][palette][layer];
        ramp = r->makeTexture(MTL::PixelFormatRGBA16Float, 512, 1, false);
        if (!ramp) return fail("Color scale was not created");
        ramp->replaceRegion(MTL::Region(0, 0, 512, 1), 0, halves.data(), 512 * 8);
    }
    return r.release();
}

void salt_renderer_destroy(SaltRenderer *renderer) { delete renderer; }

bool salt_renderer_set_land(SaltRenderer *r, const uint8_t *bytes, size_t length, uint32_t width, uint32_t height) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    r->land = r->sea;
    if (width > 16384 || height > 16384) return false;
    std::vector<uint8_t> map(size_t(width) * size_t(height));
    if (!salt_land_map(bytes, length, width, height, map.data())) return false;
    auto made = r->makeMipmapped(MTL::PixelFormatR8Unorm, width, height, map.data(), 1);
    if (made) r->land = made;
    return bool(made);
}

bool salt_renderer_set_lights(SaltRenderer *r, const uint8_t *rgba, uint32_t width, uint32_t height) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    r->earth = rgba ? r->makeMipmapped(MTL::PixelFormatRGBA8Unorm_sRGB, width, height, rgba, 4) : nullptr;
    return !rgba || r->earth;
}

bool salt_renderer_set_borders(SaltRenderer *r, const uint8_t *bytes, size_t length) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    r->borders.reset();
    // Every line stands between two breaks, so the shader never looks past either end.
    const auto points = mapPoints(bytes, length);
    if (points.empty()) return false;
    for (bool isClose : {false, true}) {
        if (r->borderPipelines[isClose]) continue;
        NS::Error *problem = nullptr;
        auto &library = r->libraries[isClose];
        auto vertex = NS::TransferPtr(library->newFunction(MTLSTR("borderQuad")));
        auto fragment = NS::TransferPtr(library->newFunction(MTLSTR("borderLine")));
        auto d = NS::TransferPtr(MTL::RenderPipelineDescriptor::alloc()->init());
        d->setVertexFunction(vertex.get());
        d->setFragmentFunction(fragment.get());
        auto *color = d->colorAttachments()->object(0);
        color->setPixelFormat(r->pixelFormat);
        color->setBlendingEnabled(true);
        color->setSourceRGBBlendFactor(MTL::BlendFactorSourceAlpha);
        color->setDestinationRGBBlendFactor(MTL::BlendFactorOneMinusSourceAlpha);
        color->setSourceAlphaBlendFactor(MTL::BlendFactorZero);
        color->setDestinationAlphaBlendFactor(MTL::BlendFactorOne);
        d->colorAttachments()->object(1)->setPixelFormat(MTL::PixelFormatR8Unorm);
        r->borderPipelines[isClose] = NS::TransferPtr(r->device->newRenderPipelineState(d.get(), &problem));
        if (!r->borderPipelines[isClose]) return false;
    }
    r->borders = NS::TransferPtr(r->device->newBuffer(points.data(), length, MTL::ResourceStorageModeShared));
    return bool(r->borders);
}

void salt_renderer_prepare(SaltRenderer *r, SaltLook look, SaltGlobe globe, bool withSun) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    for (int scale = 0; scale < SaltRenderer::kScales; ++scale)
        for (bool isClose : {false, true})
            for (int sun = 0; sun <= (withSun && look != SALT_LOOK_DAY); ++sun) r->pipeline(look, globe, scale, isClose, sun);
}

void salt_renderer_present(SaltRenderer *r, void *metalDrawable, const SaltFrame *frame) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    auto *drawable = static_cast<CA::MetalDrawable *>(metalDrawable);
    auto *buffer = r->queue->commandBuffer();
    r->encode(buffer, drawable->texture(), *frame);
    buffer->presentDrawable(drawable);
    buffer->commit();
}

void salt_renderer_draw(SaltRenderer *r, void *texture, const SaltFrame *frame) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    auto *buffer = r->queue->commandBuffer();
    r->encode(buffer, static_cast<MTL::Texture *>(texture), *frame);
    buffer->commit();
    buffer->waitUntilCompleted();
}

void salt_renderer_present_glass(SaltRenderer *r, void *metalDrawable, const SaltFrame *frame, const SaltGlass *glass) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    auto *drawable = static_cast<CA::MetalDrawable *>(metalDrawable);
    auto *buffer = r->queue->commandBuffer();
    r->encodeGlass(buffer, drawable->texture(), *frame, *glass);
    buffer->presentDrawable(drawable);
    buffer->commit();
}

void salt_renderer_draw_glass(SaltRenderer *r, void *texture, const SaltFrame *frame, const SaltGlass *glass) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    auto *buffer = r->queue->commandBuffer();
    r->encodeGlass(buffer, static_cast<MTL::Texture *>(texture), *frame, *glass);
    buffer->commit();
    buffer->waitUntilCompleted();
}
