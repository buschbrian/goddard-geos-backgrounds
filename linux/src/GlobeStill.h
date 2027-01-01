#pragma once
// The globe as an image, without a window.
#include "GlobeRenderer.h"

class GlobeStill {
public:
    enum Backend { Vulkan, OpenGL };
    /// Needs a QGuiApplication. isValid is false if the machine has no such driver.
    explicit GlobeStill(Backend);
    ~GlobeStill();
    bool isValid() const { return bool(rhi); }
    /// The page with the globe on it, and nothing else. Reads what the look needs on the spot. Null if the GPU refused.
    QImage draw(const ScreenState &);
    /// With a renderer that has its pictures already.
    QImage draw(GlobeRenderer &, const GlobeFrame &);
    /// The first backend here that works.
    static QImage drawn(const ScreenState &);

    std::unique_ptr<QVulkanInstance> instance;
    std::unique_ptr<QOffscreenSurface> surface;
    std::unique_ptr<QRhi> rhi;

private:
    std::unique_ptr<GlobeRenderer> renderer;
    int width = 0;
    bool hasLights = false;
};
