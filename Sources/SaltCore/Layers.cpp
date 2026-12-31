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
    {"duexttau", 1.0f, 1.0f, {0.98f, 0.93f, 0.78f}, 0.8f,
     {{0.180f, 0.130f, 0.100f, 0.00f},
      {0.340f, 0.260f, 0.190f, 0.14f},
      {0.550f, 0.440f, 0.310f, 0.40f},
      {0.730f, 0.610f, 0.430f, 0.62f},
      {0.860f, 0.760f, 0.560f, 0.74f},
      {0.960f, 0.900f, 0.720f, 0.84f}}},
    // Kilograms per square meter. Vapor is everywhere, so the scale starts at 15 and is linear.
    {"tqv", 70.0f, 90.0f, {0.93f, 0.95f, 1.00f}, 0.08f,
     {{0.100f, 0.060f, 0.300f, 0.00f},
      {0.190f, 0.110f, 0.500f, 0.40f},
      {0.310f, 0.210f, 0.670f, 0.62f},
      {0.430f, 0.390f, 0.800f, 0.74f},
      {0.610f, 0.610f, 0.890f, 0.82f},
      {0.840f, 0.870f, 0.980f, 0.88f}},
     120.0f, 15.0f, true, 0.8f},
    {"ocexttau,bcexttau,brexttau", 1.0f, 1.0f, {1.00f, 0.84f, 0.78f}, 0.9f,
     {{0.227f, 0.059f, 0.180f, 0.00f},
      {0.400f, 0.086f, 0.247f, 0.16f},
      {0.592f, 0.145f, 0.310f, 0.46f},
      {0.776f, 0.263f, 0.373f, 0.74f},
      {0.933f, 0.490f, 0.490f, 0.87f},
      {1.000f, 0.827f, 0.784f, 0.94f}}},
    {"suexttau,niexttau", 0.75f, 1.0f, {0.97f, 1.00f, 0.86f}, 0.9f,
     {{0.100f, 0.120f, 0.020f, 0.00f},
      {0.190f, 0.240f, 0.030f, 0.16f},
      {0.340f, 0.450f, 0.050f, 0.46f},
      {0.520f, 0.680f, 0.100f, 0.74f},
      {0.740f, 0.880f, 0.240f, 0.87f},
      {0.930f, 0.990f, 0.660f, 0.94f}}},
    {"totexttau", 1.5f, 1.5f, {1.00f, 1.00f, 1.00f}, 0.6f,
     {{0.120f, 0.130f, 0.150f, 0.00f},
      {0.240f, 0.260f, 0.290f, 0.16f},
      {0.450f, 0.480f, 0.520f, 0.44f},
      {0.660f, 0.690f, 0.720f, 0.68f},
      {0.830f, 0.850f, 0.870f, 0.82f},
      {0.980f, 0.980f, 0.990f, 0.92f}}},
};
static_assert(std::size(kLayers) == SALT_LAYER_COUNT);

}  // namespace

const Layer &layerInfo(SaltLayer layer) { return kLayers[layer]; }
const char *salt_layer_variable(SaltLayer layer) { return layerInfo(layer).variables; }
float salt_layer_top(SaltLayer layer) { return layerInfo(layer).scaleTop; }
float salt_layer_bottom(SaltLayer layer) { return layerInfo(layer).scaleBottom; }
