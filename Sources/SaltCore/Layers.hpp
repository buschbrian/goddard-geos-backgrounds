#pragma once
#include "SaltCore.h"

// Everything the core needs to know about one kind of field. Wording and ticks are in Species.swift.
struct Layer {
    const char *variables;   // names on NASA's server, comma separated; the field is their sum
    float scaleTop;          // end of the square-root color scale
    float motionTop;         // stronger values are flat to the motion estimate
    float beyond[3];         // linear color that values past the scale approach
    float beyondRate;        // how fast they approach it, per unit of optical depth
    float stops[6][4];       // evenly spaced straight-alpha sRGB
};

const Layer &layerInfo(SaltLayer layer);
