#pragma once
#include "SaltCore.h"

#include <cmath>
#include <vector>

// A 16-bit float. Clang on Apple silicon and GCC or Clang elsewhere have different names for it.
#ifdef __APPLE__
using SaltHalf = __fp16;
#else
using SaltHalf = _Float16;
#endif

// One sRGB channel to linear light.
inline float toLinear(float c) { return c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f); }

// Everything the core needs to know about one kind of field. Wording and ticks are in Species.swift.
struct Layer {
    const char *variables;   // names on NASA's server, comma separated; the field is their sum
    float scaleTop;          // end of the color scale
    float motionTop;         // stronger values are flat to the motion estimate
    float beyond[3];         // linear color that values past the scale approach
    float beyondRate;        // how fast they approach it, per unit of the field
    float stops[6][4];       // evenly spaced straight-alpha sRGB
    float limit = 50;        // larger values, after the factor, fail the data check
    float scaleBottom = 0;   // start of the color scale
    bool linear = false;     // square-root otherwise, unless logarithmic
    float coast = 0;         // how much coastlines darken the color, for a field that hides the land
    bool logarithmic = false;   // needs scaleBottom above 0
    float factor = 1;           // from the server's units to the shown ones
    float rampBottom = scaleBottom;   // logarithmic only: where the colors would start, if the scale did not start further along them
};

const Layer &layerInfo(SaltLayer layer);
// The six color stops of a layer in a style, straight-alpha sRGB.
void rampStops(SaltStyle style, SaltLayer layer, float out[6][4]);
// The int16 pairs of a file of lines or rings. Empty unless a break stands first and last and every other pair is a place.
std::vector<int16_t> mapPoints(const uint8_t *bytes, size_t length);
