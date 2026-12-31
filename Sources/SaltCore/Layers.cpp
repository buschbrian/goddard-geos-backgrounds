#include "Layers.hpp"

#include <iterator>

namespace {

constexpr Layer kLayers[] = {
    {"ssexttau", 0.25f, 0.5f, {0.80f, 0.97f, 0.90f}, 3.5f,
     {{0.020f, 0.090f, 0.260f, 0.00f},
      {0.030f, 0.180f, 0.460f, 0.16f},
      {0.035f, 0.390f, 0.580f, 0.46f},
      {0.050f, 0.530f, 0.600f, 0.74f},
      {0.210f, 0.690f, 0.690f, 0.87f},
      {0.600f, 0.850f, 0.780f, 0.94f}}},
    {"duexttau", 1.0f, 2.0f, {0.98f, 0.90f, 0.76f}, 0.9f,
     {{0.180f, 0.090f, 0.050f, 0.00f},
      {0.330f, 0.170f, 0.090f, 0.16f},
      {0.550f, 0.300f, 0.140f, 0.46f},
      {0.740f, 0.470f, 0.240f, 0.74f},
      {0.870f, 0.660f, 0.420f, 0.87f},
      {0.950f, 0.850f, 0.680f, 0.94f}}},
    // Kilograms per square meter. Vapor is everywhere, so the scale starts at 15 and is linear.
    {"tqv", 70.0f, 90.0f, {0.93f, 0.95f, 1.00f}, 0.08f,
     {{0.100f, 0.060f, 0.300f, 0.00f},
      {0.190f, 0.110f, 0.500f, 0.40f},
      {0.310f, 0.210f, 0.670f, 0.62f},
      {0.430f, 0.390f, 0.800f, 0.74f},
      {0.610f, 0.610f, 0.890f, 0.82f},
      {0.840f, 0.870f, 0.980f, 0.88f}},
     120.0f, 15.0f, true},
};
static_assert(std::size(kLayers) == SALT_LAYER_COUNT);

}  // namespace

const Layer &layerInfo(SaltLayer layer) { return kLayers[layer]; }
const char *salt_layer_variable(SaltLayer layer) { return layerInfo(layer).variable; }
float salt_layer_top(SaltLayer layer) { return layerInfo(layer).scaleTop; }
float salt_layer_bottom(SaltLayer layer) { return layerInfo(layer).scaleBottom; }
