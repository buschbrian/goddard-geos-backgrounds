#pragma once
// Port of Renderer.cpp to QRhi. Belongs to the thread of its QRhi.
#include "GlobeFrame.h"
#include <QImage>
#include <QMatrix4x4>
#include <rhi/qrhi.h>
#include <algorithm>
#include <cmath>
#include <functional>
#include <map>
#include <memory>
#include <tuple>

/// Black Marble and the land, read off the main thread. Either part may be empty.
struct GlobePictures {
    QImage lights;                   // RGBX8888
    QByteArray land;                 // salt_land_map, half as wide
    QSize landSize;

    /// One texel per pixel at the middle of the globe is enough, and saves memory on small screens.
    static int width(double widestGlobe) { return std::clamp(int(widestGlobe * M_PI), 4096, 8192); }
    static GlobePictures read(int width, bool withLand, bool withLights);
};

class GlobeRenderer {
public:
    explicit GlobeRenderer(QRhi *);
    ~GlobeRenderer();

    /// For tests, in place of a GPU that is out of memory or refuses: "field", "lines" or "globe".
    std::function<bool(const char *)> refuses;

    void setLand(const QByteArray &map, QSize);
    /// The city lights are most of the memory. A null image frees them. Without them a globe that wants them has dark land.
    void setLights(const QImage &);

    /// Before the pass: uploads what is new and draws the borders' own texture. The frame must live until the QRhi frame ends. toClip is from pixels, and opacity is of the whole picture.
    void prepare(QRhiCommandBuffer *, const GlobeFrame &, const QMatrix4x4 &toClip, float opacity, QRhiRenderTarget *);
    /// Inside the pass. False if the GPU refused the globe, and nothing was drawn.
    bool draw(QRhiCommandBuffer *, QSize target);

private:
    using Texture = std::unique_ptr<QRhiTexture>;
    struct Slot { Texture texture; int64_t id = INT64_MIN; uint64_t lastUsed = 0; };
    // QRhi puts an upload after the frames that still read the texture, so there are only as many as one frame shows.
    struct Pool { std::array<Slot, 2> fields; std::array<Slot, 3> motions; };

    void dropLights();
    bool allowed(const char *what) const { return !refuses || !refuses(what); }
    QRhiResourceUpdateBatch *batch();
    Texture makeTexture(QRhiTexture::Format, QSize, QRhiTexture::Flags = {});
    template <size_t N> QRhiTexture *upload(std::array<Slot, N> &, int64_t id, const Halves &);
    QRhiTexture *ramp(SaltStyle, SaltLayer);
    bool bind(Pool &, const GlobeLayer &, bool hasSalt, SaltStyle, std::vector<QRhiTexture *> &);
    void preparePipelines(SaltLook, int globe, bool hasSun, QRhiRenderTarget *);
    bool prepareLines(QSize);

    QRhi *rhi;
    QRhiResourceUpdateBatch *updates = nullptr;
    uint64_t tick = 0;
    Texture blank, land, lights, lines;
    unsigned ownLights = 0;          // the OpenGL texture under lights
    std::map<std::tuple<SaltLook, SaltPalette, SaltLayer>, Texture> ramps;
    std::array<Pool, 2> pools;       // one for each layer, so neither can push out the other's
    std::unique_ptr<QRhiBuffer> uniforms, points;
    quint32 segments = 0;
    std::unique_ptr<QRhiSampler> pictureSampler, fieldSampler, rampSampler;
    std::unique_ptr<QRhiShaderResourceBindings> bindings, lineBindings;
    std::vector<QRhiTexture *> bound;
    std::array<std::unique_ptr<QRhiGraphicsPipeline>, 4> pipelines;
    std::vector<quint32> pipelineKey;
    QRhiGraphicsPipeline *current = nullptr;   // this frame's, or null to draw nothing
    bool isRefused = false;
    std::unique_ptr<QRhiTextureRenderTarget> lineTarget;
    std::unique_ptr<QRhiRenderPassDescriptor> linePass;
    std::unique_ptr<QRhiGraphicsPipeline> linePipeline;
};
