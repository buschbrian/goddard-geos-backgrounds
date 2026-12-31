#define NS_PRIVATE_IMPLEMENTATION
#define CA_PRIVATE_IMPLEMENTATION
#define MTL_PRIVATE_IMPLEMENTATION
#include <Foundation/Foundation.hpp>
#include <Metal/Metal.hpp>
#include <QuartzCore/QuartzCore.hpp>

#include "Layers.hpp"
#include "Shaders.hpp"

#include <array>
#include <cmath>
#include <cstdio>
#include <memory>
#include <vector>

namespace {

struct alignas(8) Uniforms {
    float center[2];
    float radius, longitude, latitude, saltOpacity, mix, hasSalt, hasMotion, colorStep;
    float scaleTop, beyondRate, beyond[3], scaleBottom, linear, hasSecond, secondHasMotion, coast, isShared;
};

struct Slot {
    NS::SharedPtr<MTL::Texture> texture;
    int64_t id = INT64_MIN;
    uint64_t lastUsed = 0;
};

float toLinear(float c) { return c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f); }

}  // namespace

struct SaltRenderer {
    NS::SharedPtr<MTL::Device> device;
    NS::SharedPtr<MTL::CommandQueue> queue;
    NS::SharedPtr<MTL::RenderPipelineState> pipeline;
    NS::SharedPtr<MTL::Texture> earth;
    std::array<NS::SharedPtr<MTL::Texture>, SALT_LAYER_COUNT> ramps;
    // Two fields are visible at once. Four slots keep a new upload off any texture the GPU may still read.
    struct Pool {
        std::array<Slot, 4> slots;
        std::array<Slot, 5> motionSlots;
    };
    // The second layer has its own, made when first needed, so neither layer can push out the other's.
    std::array<Pool, 2> pools;
    uint64_t tick = 0;

    NS::SharedPtr<MTL::Texture> makeTexture(MTL::PixelFormat format, uint32_t w, uint32_t h, bool mips,
                                            MTL::TextureUsage usage = MTL::TextureUsageShaderRead) {
        auto *d = MTL::TextureDescriptor::texture2DDescriptor(format, w, h, mips);
        d->setStorageMode(MTL::StorageModeShared);
        d->setUsage(usage);
        return NS::TransferPtr(device->newTexture(d));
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
    bool bind(MTL::RenderCommandEncoder *encoder, Pool &pool, const SaltFrame &f, bool hasSalt, NS::UInteger first) {
        auto &[slots, motionSlots] = pool;
        // The same time in two layers must not share a texture.
        auto key = [&](int64_t step) { return step * SALT_LAYER_COUNT + f.layer; };
        MTL::Texture *a = hasSalt ? upload(slots, key(f.idA), f.fieldA, 2) : slots[0].texture.get();
        MTL::Texture *b = hasSalt ? upload(slots, key(f.idB), f.fieldB, 2) : slots[0].texture.get();
        const bool hasMotion = hasSalt && f.motion;
        MTL::Texture *motion = hasMotion ? upload(motionSlots, key(f.idMotion), f.motion, 4) : motionSlots[0].texture.get();
        MTL::Texture *before = hasMotion && f.motionBefore ? upload(motionSlots, key(f.idBefore), f.motionBefore, 4) : motion;
        MTL::Texture *after = hasMotion && f.motionAfter ? upload(motionSlots, key(f.idAfter), f.motionAfter, 4) : motion;
        for (MTL::Texture *t : {a, b, ramps[f.layer].get(), motion, before, after}) encoder->setFragmentTexture(t, first++);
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
                         {layer.beyond[0], layer.beyond[1], layer.beyond[2]}, layer.scaleBottom, layer.linear ? 1.0f : 0.0f, 0.0f, 0.0f, f.scaleTop > 0 ? 0.8f : layer.coast, f.scaleTop > 0 ? 1.0f : 0.0f};

        auto *pass = MTL::RenderPassDescriptor::renderPassDescriptor();
        auto *color = pass->colorAttachments()->object(0);
        color->setTexture(target);
        color->setLoadAction(MTL::LoadActionDontCare);
        color->setStoreAction(MTL::StoreActionStore);
        auto *encoder = buffer->renderCommandEncoder(pass);
        encoder->setRenderPipelineState(pipeline.get());
        encoder->setFragmentTexture(earth.get(), 0);
        u.hasMotion = bind(encoder, pools[0], f, hasSalt, 1);
        if (second && hasSalt) {
            u.hasSecond = 1;
            u.secondHasMotion = bind(encoder, pools[1], *second, true, 7);
        } else {
            bind(encoder, pools[0], f, false, 7);   // unread, but every texture must be set
        }
        encoder->setFragmentBytes(&u, sizeof u, 0);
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
    auto library = NS::TransferPtr(r->device->newLibrary(
        NS::String::string(kShaderSource, NS::UTF8StringEncoding), nullptr, &problem));
    if (!library) return fail("Shader did not compile");

    auto vertex = NS::TransferPtr(library->newFunction(MTLSTR("screenTriangle")));
    auto fragment = NS::TransferPtr(library->newFunction(MTLSTR("globe")));
    auto d = NS::TransferPtr(MTL::RenderPipelineDescriptor::alloc()->init());
    d->setVertexFunction(vertex.get());
    d->setFragmentFunction(fragment.get());
    d->colorAttachments()->object(0)->setPixelFormat(MTL::PixelFormat(pixelFormat));
    r->pipeline = NS::TransferPtr(r->device->newRenderPipelineState(d.get(), &problem));
    if (!r->pipeline) return fail("Render pipeline was not created");

    if (!r->fill(r->pools[0])) return fail("Field textures were not created");

    for (int layer = 0; layer < SALT_LAYER_COUNT; ++layer) {
        // 32-bit float textures cannot be filtered on every GPU, so store halves.
        std::array<__fp16, 512 * 4> halves;
        for (int i = 0; i < 512; ++i) {
            const float t = i / 511.0f;
            float c[4];
            salt_color(SaltLayer(layer), salt_scale_value(SaltLayer(layer), t), c);
            for (int k = 0; k < 4; ++k) halves[size_t(i * 4 + k)] = static_cast<__fp16>(k < 3 ? toLinear(c[k]) : c[k]);
        }
        auto &ramp = r->ramps[size_t(layer)];
        ramp = r->makeTexture(MTL::PixelFormatRGBA16Float, 512, 1, false);
        if (!ramp) return fail("Color scale was not created");
        ramp->replaceRegion(MTL::Region(0, 0, 512, 1), 0, halves.data(), 512 * 8);
    }
    return r.release();
}

void salt_renderer_destroy(SaltRenderer *renderer) { delete renderer; }

bool salt_renderer_set_earth(SaltRenderer *r, const uint8_t *rgba, uint32_t width, uint32_t height) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    auto texture = r->makeTexture(MTL::PixelFormatRGBA8Unorm_sRGB, width, height, true,
                                  MTL::TextureUsageShaderRead | MTL::TextureUsageRenderTarget);
    if (!texture) return false;
    texture->replaceRegion(MTL::Region(0, 0, width, height), 0, rgba, size_t(width) * 4);
    auto *buffer = r->queue->commandBuffer();
    auto *blit = buffer->blitCommandEncoder();
    blit->generateMipmaps(texture.get());
    blit->endEncoding();
    buffer->commit();
    buffer->waitUntilCompleted();
    r->earth = texture;
    return buffer->status() == MTL::CommandBufferStatusCompleted;
}

void salt_renderer_present(SaltRenderer *r, void *metalDrawable, const SaltFrame *frame, double time) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    auto *drawable = static_cast<CA::MetalDrawable *>(metalDrawable);
    auto *buffer = r->queue->commandBuffer();
    r->encode(buffer, drawable->texture(), *frame);
    // Not as soon as drawn: one 120 Hz refresh of slack keeps a busy compositor from showing frames late.
    buffer->presentDrawableAtTime(drawable, time + 1.0 / 120 - 0.002);
    buffer->commit();
}

void salt_renderer_draw(SaltRenderer *r, void *texture, const SaltFrame *frame) {
    auto pool = NS::TransferPtr(NS::AutoreleasePool::alloc()->init());
    auto *buffer = r->queue->commandBuffer();
    r->encode(buffer, static_cast<MTL::Texture *>(texture), *frame);
    buffer->commit();
    buffer->waitUntilCompleted();
}
