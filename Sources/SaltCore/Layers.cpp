#include "Layers.hpp"

#include <iterator>

namespace {

constexpr Layer kLayers[] = {
    {"ssexttau", 0.25f, 0.5f, {0.76f, 0.96f, 0.89f}, 3.5f,
     {{0.020f, 0.090f, 0.260f, 0.00f},
      {0.030f, 0.180f, 0.460f, 0.16f},
      {0.035f, 0.390f, 0.580f, 0.46f},
      {0.050f, 0.530f, 0.600f, 0.74f},
      {0.201f, 0.766f, 0.737f, 0.87f},
      {0.738f, 0.965f, 0.895f, 0.94f}}},
    {"duexttau", 1.0f, 1.0f, {1.00f, 0.94f, 0.79f}, 0.8f,
     {{0.186f, 0.108f, 0.000f, 0.00f},
      {0.338f, 0.197f, 0.000f, 0.18f},
      {0.539f, 0.365f, 0.220f, 0.48f},
      {0.726f, 0.531f, 0.326f, 0.74f},
      {0.899f, 0.728f, 0.478f, 0.85f},
      {1.000f, 0.927f, 0.769f, 0.94f}}},
    // Kilograms per square meter. Vapor is everywhere, so the scale starts at 15 and is linear.
    {"tqv", 70.0f, 90.0f, {0.77f, 0.83f, 0.98f}, 0.08f,
     {{0.102f, 0.027f, 0.239f, 0.00f},
      {0.186f, 0.049f, 0.434f, 0.24f},
      {0.289f, 0.137f, 0.588f, 0.43f},
      {0.379f, 0.243f, 0.730f, 0.60f},
      {0.466f, 0.443f, 0.857f, 0.75f},
      {0.761f, 0.837f, 0.988f, 0.86f}},
     120.0f, 15.0f, true, 0.8f},
    {"ocexttau,bcexttau,brexttau", 1.0f, 1.0f, {1.00f, 0.83f, 0.77f}, 0.9f,
     {{0.195f, 0.000f, 0.067f, 0.00f},
      {0.354f, 0.000f, 0.121f, 0.18f},
      {0.540f, 0.130f, 0.311f, 0.48f},
      {0.739f, 0.252f, 0.392f, 0.74f},
      {0.930f, 0.491f, 0.512f, 0.85f},
      {1.000f, 0.846f, 0.782f, 0.90f}}},
    {"suexttau,niexttau", 0.75f, 1.0f, {0.91f, 0.94f, 0.71f}, 0.9f,
     {{0.065f, 0.120f, 0.000f, 0.00f},
      {0.119f, 0.218f, 0.000f, 0.18f},
      {0.205f, 0.398f, 0.170f, 0.48f},
      {0.394f, 0.555f, 0.211f, 0.74f},
      {0.651f, 0.759f, 0.347f, 0.85f},
      {0.942f, 0.965f, 0.694f, 0.90f}}},
    {"totexttau", 1.5f, 1.5f, {1.00f, 0.89f, 0.83f}, 0.6f,
     {{0.064f, 0.097f, 0.143f, 0.00f},
      {0.117f, 0.177f, 0.260f, 0.17f},
      {0.327f, 0.316f, 0.461f, 0.46f},
      {0.555f, 0.433f, 0.589f, 0.70f},
      {0.804f, 0.612f, 0.690f, 0.83f},
      {1.000f, 0.901f, 0.829f, 0.90f}}},
    // Millimeters per hour, from kg/m²/s. Logarithmic, since drizzle and downpours differ by hundreds of times.
    {"prectot", 30.0f, 10.0f, {1.00f, 0.80f, 0.42f}, 0.02f,
     {{0.000f, 0.100f, 0.420f, 0.00f},
      {0.000f, 0.230f, 0.690f, 0.36f},
      {0.000f, 0.420f, 0.930f, 0.68f},
      {0.200f, 0.640f, 1.000f, 0.84f},
      {0.660f, 0.850f, 1.000f, 0.91f},
      {1.000f, 0.960f, 0.720f, 0.93f}},
     1000.0f, 0.1f, false, 0, true, 3600.0f},
};
static_assert(std::size(kLayers) == SALT_LAYER_COUNT);

}  // namespace

const Layer &layerInfo(SaltLayer layer) { return kLayers[layer]; }
const char *salt_layer_variable(SaltLayer layer) { return layerInfo(layer).variables; }
float salt_layer_top(SaltLayer layer) { return layerInfo(layer).scaleTop; }
float salt_layer_bottom(SaltLayer layer) { return layerInfo(layer).scaleBottom; }
