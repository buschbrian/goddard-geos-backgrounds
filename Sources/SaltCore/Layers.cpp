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
};
static_assert(std::size(kLayers) == SALT_LAYER_COUNT);

}  // namespace

const Layer &layerInfo(SaltLayer layer) { return kLayers[layer]; }
const char *salt_layer_variable(SaltLayer layer) { return layerInfo(layer).variable; }
float salt_layer_top(SaltLayer layer) { return layerInfo(layer).scaleTop; }
