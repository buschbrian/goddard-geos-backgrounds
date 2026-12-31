#include "Layers.hpp"

#include <iterator>

namespace {

constexpr Layer kLayers[] = {
    {"ssexttau", 0.25f, 0.5f, {0.88f, 1.00f, 0.94f}, 3.5f,
     {{0.000f, 0.100f, 0.380f, 0.000f},
      {0.000f, 0.235f, 0.680f, 0.280f},
      {0.000f, 0.450f, 0.820f, 0.580f},
      {0.000f, 0.640f, 0.790f, 0.800f},
      {0.080f, 0.850f, 0.790f, 0.900f},
      {0.740f, 0.980f, 0.900f, 0.940f}}},
    {"duexttau", 1.0f, 1.0f, {1.00f, 0.97f, 0.84f}, 0.8f,
     {{0.250f, 0.100f, 0.000f, 0.000f},
      {0.480f, 0.200f, 0.000f, 0.280f},
      {0.800f, 0.400f, 0.020f, 0.620f},
      {0.980f, 0.610f, 0.080f, 0.850f},
      {1.000f, 0.810f, 0.300f, 0.915f},
      {1.000f, 0.960f, 0.740f, 0.945f}}},
    // Kilograms per square meter. Vapor is everywhere, so the scale starts at 15 and is linear.
    {"tqv", 70.0f, 90.0f, {0.90f, 0.95f, 1.00f}, 0.08f,
     {{0.120f, 0.020f, 0.320f, 0.000f},
      {0.250f, 0.040f, 0.600f, 0.320f},
      {0.400f, 0.120f, 0.820f, 0.540f},
      {0.540f, 0.260f, 0.970f, 0.720f},
      {0.620f, 0.500f, 1.000f, 0.850f},
      {0.820f, 0.900f, 1.000f, 0.930f}},
     120.0f, 15.0f, true, 0.8f},
    {"ocexttau,bcexttau,brexttau", 1.0f, 1.0f, {1.00f, 0.92f, 0.85f}, 0.9f,
     {{0.400f, 0.000f, 0.200f, 0.000f},
      {0.640f, 0.010f, 0.290f, 0.360f},
      {0.860f, 0.060f, 0.330f, 0.680f},
      {1.000f, 0.250f, 0.340f, 0.860f},
      {1.000f, 0.540f, 0.420f, 0.915f},
      {1.000f, 0.870f, 0.730f, 0.945f}}},
    {"suexttau,niexttau", 0.75f, 1.0f, {0.98f, 1.00f, 0.82f}, 0.9f,
     {{0.000f, 0.340f, 0.200f, 0.000f},
      {0.020f, 0.540f, 0.240f, 0.440f},
      {0.120f, 0.720f, 0.160f, 0.740f},
      {0.450f, 0.850f, 0.080f, 0.870f},
      {0.800f, 0.940f, 0.180f, 0.920f},
      {1.000f, 1.000f, 0.640f, 0.945f}}},
    {"totexttau", 1.5f, 1.5f, {1.00f, 0.95f, 0.86f}, 0.6f,
     {{0.200f, 0.130f, 0.560f, 0.000f},
      {0.360f, 0.210f, 0.820f, 0.420f},
      {0.740f, 0.270f, 0.800f, 0.720f},
      {1.000f, 0.410f, 0.560f, 0.860f},
      {1.000f, 0.670f, 0.400f, 0.915f},
      {1.000f, 0.930f, 0.690f, 0.945f}}},
    // Millimeters per hour, from kg/m²/s. Logarithmic, since drizzle and downpours differ by hundreds of times.
    {"prectot", 30.0f, 10.0f, {1.00f, 0.80f, 0.42f}, 0.02f,
     {{0.000f, 0.140f, 0.550f, 0.000f},
      {0.000f, 0.300f, 0.880f, 0.440f},
      {0.000f, 0.500f, 1.000f, 0.760f},
      {0.200f, 0.710f, 1.000f, 0.890f},
      {0.670f, 0.890f, 1.000f, 0.930f},
      {1.000f, 0.955f, 0.620f, 0.945f}},
     1000.0f, 0.1f, false, 0, true, 3600.0f},
};
static_assert(std::size(kLayers) == SALT_LAYER_COUNT);

}  // namespace

const Layer &layerInfo(SaltLayer layer) { return kLayers[layer]; }
const char *salt_layer_variable(SaltLayer layer) { return layerInfo(layer).variables; }
float salt_layer_top(SaltLayer layer) { return layerInfo(layer).scaleTop; }
float salt_layer_bottom(SaltLayer layer) { return layerInfo(layer).scaleBottom; }
