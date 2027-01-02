#pragma once
// Port of Painter.frame: what the renderer draws, in pixels from the top left of the drawing.
#include "ScreenState.h"
#include <QRect>
#include <array>

/// One layer's fields and movement, kept alive while the frame is.
struct GlobeLayer {
    SaltLayer kind = SALT_LAYER_SEA_SALT;
    Halves a, b, before, across, after;                      // null where there is none
    int64_t idA = 0, idB = 0, idBefore = 0, idAcross = 0, idAfter = 0;
    bool operator==(const GlobeLayer &) const = default;
};

struct GlobeFrame {
    Look look;
    double scale = 1;                                        // pixels to a logical one
    QSize size;                                              // of the whole drawing
    float centerX = 0, centerY = 0, radius = 0;
    float longitude = 0, latitude = 0;                       // degrees
    float zoom = 1;                                          // of the globe within its disc
    float saltOpacity = 0, mix = 0;
    float top = 0;                                           // the shared scale's end, or 0 for the layer's own scale
    float borderWidth = 0;                                   // 0 draws none
    std::optional<Sun> sun;                                  // lights one side. The Day look ignores it
    GlobeLayer first;
    std::optional<GlobeLayer> second;
    bool operator==(const GlobeFrame &) const = default;

    static GlobeFrame of(const ScreenState &);
    /// The globe and its glow. Only this part of the screen is drawn.
    QRect drawn() const;
};
