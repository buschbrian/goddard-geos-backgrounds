#include "Layers.hpp"

#include <algorithm>
#include <cmath>
#include <iterator>

namespace {

using Stops = float[6][4];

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
     {{0.000f, 0.400f, 0.260f, 0.000f},
      {0.000f, 0.620f, 0.340f, 0.540f},
      {0.100f, 0.800f, 0.220f, 0.800f},
      {0.500f, 0.910f, 0.080f, 0.890f},
      {0.840f, 0.960f, 0.200f, 0.925f},
      {1.000f, 1.000f, 0.660f, 0.945f}}},
    {"totexttau", 1.5f, 1.5f, {1.00f, 0.95f, 0.86f}, 0.6f,
     {{0.200f, 0.130f, 0.560f, 0.000f},
      {0.360f, 0.210f, 0.820f, 0.420f},
      {0.740f, 0.270f, 0.800f, 0.720f},
      {1.000f, 0.410f, 0.560f, 0.860f},
      {1.000f, 0.670f, 0.400f, 0.915f},
      {1.000f, 0.930f, 0.690f, 0.945f}}},
    // Millimeters per hour, from kg/m²/s. Logarithmic, since drizzle and downpours differ by a thousand times.
    {"prectot", 30.0f, 10.0f, {1.00f, 1.00f, 0.88f}, 0.02f,
     {{0.200f, 0.040f, 0.520f, 0.000f},
      {0.160f, 0.170f, 0.900f, 0.340f},
      {0.000f, 0.420f, 1.000f, 0.700f},
      {0.000f, 0.720f, 1.000f, 0.880f},
      {0.480f, 0.960f, 0.900f, 0.930f},
      {1.000f, 0.970f, 0.380f, 0.945f}},
     1000.0f, 0.03f, false, 0, true, 3600.0f},
    // From NASA's pictures of IMERG, which say nothing of rates below 0.1 or how far above 53 one is. A mean below 0.1 had rain in only
    // some of its pixels and half-hours. The scale and colors are those of the model's rain, value for value.
    {"precipitation", 30.0f, 10.0f, {1.00f, 1.00f, 0.88f}, 0.02f, {}, 54.0f, 0.03f, false, 0, true, 1.0f},
    // Percent of the sky, from a share of 1.
    {"cldtot", 100.0f, 100.0f, {1.00f, 1.00f, 1.00f}, 0.05f,
     {{0.560f, 0.600f, 0.660f, 0.000f},
      {0.600f, 0.640f, 0.700f, 0.120f},
      {0.660f, 0.700f, 0.750f, 0.300f},
      {0.740f, 0.770f, 0.810f, 0.520f},
      {0.850f, 0.870f, 0.900f, 0.750f},
      {0.970f, 0.980f, 0.990f, 0.935f}},
     101.0f, 0, true, 0.8f, false, 100.0f},
    // Dobson units. Ozone is everywhere, so the scale starts at 200 and is linear.
    {"to3", 500.0f, 600.0f, {0.95f, 0.99f, 1.00f}, 0.01f,
     {{0.020f, 0.100f, 0.420f, 0.000f},
      {0.040f, 0.220f, 0.680f, 0.420f},
      {0.120f, 0.420f, 0.920f, 0.660f},
      {0.360f, 0.640f, 1.000f, 0.820f},
      {0.640f, 0.820f, 1.000f, 0.900f},
      {0.910f, 0.970f, 1.000f, 0.940f}},
     1000.0f, 200.0f, true, 0.8f},
    // Grams per square meter, from kg/m². Linear from 0.4, as it is everywhere too.
    {"cocl", 2.5f, 4.0f, {1.00f, 0.95f, 0.98f}, 0.5f,
     {{0.300f, 0.000f, 0.320f, 0.000f},
      {0.520f, 0.040f, 0.520f, 0.420f},
      {0.780f, 0.140f, 0.680f, 0.680f},
      {0.960f, 0.380f, 0.780f, 0.840f},
      {1.000f, 0.660f, 0.870f, 0.910f},
      {1.000f, 0.920f, 0.970f, 0.945f}},
     100.0f, 0.4f, true, 0.8f, false, 1000.0f},
};
static_assert(std::size(kLayers) == SALT_LAYER_COUNT);

constexpr Stops kDayStops[] = {
    {{0.300f, 0.780f, 0.840f, 0.000f},
     {0.160f, 0.700f, 0.800f, 0.560f},
     {0.000f, 0.550f, 0.700f, 0.800f},
     {0.000f, 0.390f, 0.610f, 0.890f},
     {0.010f, 0.240f, 0.580f, 0.930f},
     {0.020f, 0.110f, 0.440f, 0.945f}},
    {{1.000f, 0.740f, 0.300f, 0.000f},
     {1.000f, 0.620f, 0.160f, 0.580f},
     {0.950f, 0.460f, 0.040f, 0.820f},
     {0.800f, 0.310f, 0.020f, 0.890f},
     {0.620f, 0.190f, 0.020f, 0.930f},
     {0.420f, 0.090f, 0.010f, 0.945f}},
    {{0.720f, 0.600f, 1.000f, 0.000f},
     {0.620f, 0.480f, 0.990f, 0.540f},
     {0.500f, 0.320f, 0.950f, 0.740f},
     {0.380f, 0.170f, 0.850f, 0.850f},
     {0.250f, 0.070f, 0.620f, 0.910f},
     {0.120f, 0.020f, 0.340f, 0.945f}},
    {{1.000f, 0.620f, 0.660f, 0.000f},
     {1.000f, 0.440f, 0.520f, 0.560f},
     {0.950f, 0.220f, 0.350f, 0.800f},
     {0.780f, 0.050f, 0.250f, 0.890f},
     {0.520f, 0.010f, 0.200f, 0.930f},
     {0.260f, 0.000f, 0.120f, 0.945f}},
    {{0.480f, 0.840f, 0.340f, 0.000f},
     {0.340f, 0.750f, 0.240f, 0.560f},
     {0.140f, 0.620f, 0.180f, 0.800f},
     {0.040f, 0.470f, 0.190f, 0.890f},
     {0.010f, 0.320f, 0.180f, 0.930f},
     {0.000f, 0.160f, 0.120f, 0.945f}},
    {{1.000f, 0.660f, 0.400f, 0.000f},
     {1.000f, 0.500f, 0.360f, 0.560f},
     {0.900f, 0.280f, 0.460f, 0.800f},
     {0.650f, 0.130f, 0.570f, 0.890f},
     {0.370f, 0.070f, 0.490f, 0.930f},
     {0.140f, 0.030f, 0.280f, 0.945f}},
    {{0.300f, 0.680f, 1.000f, 0.000f},
     {0.200f, 0.600f, 1.000f, 0.420f},
     {0.040f, 0.460f, 1.000f, 0.800f},
     {0.080f, 0.240f, 0.900f, 0.900f},
     {0.380f, 0.040f, 0.700f, 0.930f},
     {0.440f, 0.000f, 0.260f, 0.945f}},
    {{0.620f, 0.670f, 0.730f, 0.000f},
     {0.550f, 0.600f, 0.670f, 0.350f},
     {0.460f, 0.510f, 0.580f, 0.600f},
     {0.360f, 0.410f, 0.480f, 0.780f},
     {0.250f, 0.300f, 0.370f, 0.890f},
     {0.140f, 0.180f, 0.240f, 0.945f}},
    {{0.520f, 0.740f, 1.000f, 0.000f},
     {0.360f, 0.620f, 0.980f, 0.500f},
     {0.180f, 0.460f, 0.920f, 0.760f},
     {0.070f, 0.300f, 0.800f, 0.880f},
     {0.030f, 0.170f, 0.600f, 0.930f},
     {0.010f, 0.070f, 0.360f, 0.945f}},
    {{1.000f, 0.620f, 0.900f, 0.000f},
     {0.960f, 0.460f, 0.820f, 0.500f},
     {0.860f, 0.260f, 0.700f, 0.760f},
     {0.680f, 0.100f, 0.560f, 0.880f},
     {0.460f, 0.020f, 0.400f, 0.930f},
     {0.240f, 0.000f, 0.220f, 0.945f}},
};
// Rain from satellites has the colors of the model's rain, and no place of its own in the lists of a look.
constexpr int lookIndex(SaltLayer layer) { return layer < SALT_LAYER_OBSERVED_RAIN ? layer : layer - 1; }
static_assert(std::size(kDayStops) == SALT_LAYER_COUNT - 1 && lookIndex(SALT_LAYER_OBSERVED_RAIN) == SALT_LAYER_RAIN);

constexpr Stops kNeon[] = {
    {{0.000f, 0.100f, 0.700f, 0.000f},
     {0.000f, 0.300f, 1.000f, 0.440f},
     {0.000f, 0.580f, 1.000f, 0.720f},
     {0.000f, 0.820f, 1.000f, 0.860f},
     {0.200f, 0.980f, 0.920f, 0.920f},
     {0.850f, 1.000f, 0.950f, 0.945f}},
    {{0.550f, 0.000f, 0.120f, 0.000f},
     {0.850f, 0.060f, 0.120f, 0.440f},
     {1.000f, 0.320f, 0.020f, 0.720f},
     {1.000f, 0.600f, 0.000f, 0.860f},
     {1.000f, 0.850f, 0.100f, 0.920f},
     {1.000f, 0.980f, 0.700f, 0.945f}},
    {{0.220f, 0.000f, 0.700f, 0.000f},
     {0.380f, 0.060f, 1.000f, 0.440f},
     {0.600f, 0.200f, 1.000f, 0.720f},
     {0.800f, 0.400f, 1.000f, 0.860f},
     {0.960f, 0.620f, 1.000f, 0.920f},
     {1.000f, 0.900f, 1.000f, 0.945f}},
    {{0.500f, 0.000f, 0.400f, 0.000f},
     {0.820f, 0.000f, 0.500f, 0.440f},
     {1.000f, 0.100f, 0.520f, 0.720f},
     {1.000f, 0.380f, 0.500f, 0.860f},
     {1.000f, 0.660f, 0.500f, 0.920f},
     {1.000f, 0.920f, 0.800f, 0.945f}},
    {{0.000f, 0.340f, 0.400f, 0.000f},
     {0.000f, 0.560f, 0.440f, 0.440f},
     {0.000f, 0.780f, 0.340f, 0.720f},
     {0.300f, 0.950f, 0.160f, 0.860f},
     {0.780f, 1.000f, 0.100f, 0.920f},
     {1.000f, 1.000f, 0.660f, 0.945f}},
    {{0.120f, 0.060f, 0.800f, 0.000f},
     {0.360f, 0.100f, 1.000f, 0.440f},
     {0.840f, 0.120f, 0.920f, 0.720f},
     {1.000f, 0.360f, 0.560f, 0.860f},
     {1.000f, 0.700f, 0.220f, 0.920f},
     {1.000f, 0.960f, 0.600f, 0.945f}},
    {{0.500f, 0.000f, 0.360f, 0.000f},
     {0.360f, 0.060f, 0.960f, 0.360f},
     {0.000f, 0.480f, 1.000f, 0.700f},
     {0.000f, 0.840f, 1.000f, 0.880f},
     {0.440f, 1.000f, 0.740f, 0.930f},
     {1.000f, 1.000f, 0.300f, 0.945f}},
    {{0.500f, 0.620f, 0.760f, 0.000f},
     {0.560f, 0.680f, 0.820f, 0.160f},
     {0.640f, 0.760f, 0.900f, 0.360f},
     {0.740f, 0.850f, 0.960f, 0.600f},
     {0.860f, 0.940f, 1.000f, 0.820f},
     {0.980f, 1.000f, 1.000f, 0.945f}},
    {{0.080f, 0.060f, 0.700f, 0.000f},
     {0.120f, 0.160f, 1.000f, 0.440f},
     {0.260f, 0.400f, 1.000f, 0.720f},
     {0.480f, 0.620f, 1.000f, 0.860f},
     {0.720f, 0.820f, 1.000f, 0.920f},
     {0.950f, 0.980f, 1.000f, 0.945f}},
    {{0.420f, 0.000f, 0.460f, 0.000f},
     {0.720f, 0.000f, 0.720f, 0.440f},
     {0.980f, 0.080f, 0.880f, 0.720f},
     {1.000f, 0.400f, 0.900f, 0.860f},
     {1.000f, 0.680f, 0.940f, 0.920f},
     {1.000f, 0.930f, 0.990f, 0.945f}},
};
// One ramp for every layer: blue, green, yellow, and purple, red, yellow.
constexpr Stops kAurora = {{0.060f, 0.100f, 0.500f, 0.000f},
                           {0.050f, 0.240f, 0.720f, 0.440f},
                           {0.000f, 0.500f, 0.720f, 0.720f},
                           {0.050f, 0.740f, 0.520f, 0.860f},
                           {0.600f, 0.920f, 0.250f, 0.920f},
                           {1.000f, 0.990f, 0.620f, 0.945f}};
constexpr Stops kEmber = {{0.180f, 0.020f, 0.420f, 0.000f},
                          {0.420f, 0.040f, 0.620f, 0.440f},
                          {0.780f, 0.120f, 0.420f, 0.720f},
                          {0.980f, 0.380f, 0.160f, 0.860f},
                          {1.000f, 0.720f, 0.140f, 0.920f},
                          {1.000f, 0.970f, 0.660f, 0.945f}};
constexpr Stops kSoft[] = {
    {{0.020f, 0.090f, 0.260f, 0.000f},
     {0.030f, 0.180f, 0.460f, 0.160f},
     {0.035f, 0.390f, 0.580f, 0.460f},
     {0.050f, 0.530f, 0.600f, 0.740f},
     {0.201f, 0.766f, 0.737f, 0.870f},
     {0.738f, 0.965f, 0.895f, 0.940f}},
    {{0.186f, 0.108f, 0.000f, 0.000f},
     {0.338f, 0.197f, 0.000f, 0.180f},
     {0.539f, 0.365f, 0.220f, 0.480f},
     {0.726f, 0.531f, 0.326f, 0.740f},
     {0.899f, 0.728f, 0.478f, 0.850f},
     {1.000f, 0.927f, 0.769f, 0.940f}},
    {{0.102f, 0.027f, 0.239f, 0.000f},
     {0.186f, 0.049f, 0.434f, 0.240f},
     {0.289f, 0.137f, 0.588f, 0.430f},
     {0.379f, 0.243f, 0.730f, 0.600f},
     {0.466f, 0.443f, 0.857f, 0.750f},
     {0.761f, 0.837f, 0.988f, 0.860f}},
    {{0.195f, 0.000f, 0.067f, 0.000f},
     {0.354f, 0.000f, 0.121f, 0.180f},
     {0.540f, 0.130f, 0.311f, 0.480f},
     {0.739f, 0.252f, 0.392f, 0.740f},
     {0.930f, 0.491f, 0.512f, 0.850f},
     {1.000f, 0.846f, 0.782f, 0.900f}},
    {{0.065f, 0.120f, 0.000f, 0.000f},
     {0.119f, 0.218f, 0.000f, 0.180f},
     {0.205f, 0.398f, 0.170f, 0.480f},
     {0.394f, 0.555f, 0.211f, 0.740f},
     {0.651f, 0.759f, 0.347f, 0.850f},
     {0.942f, 0.965f, 0.694f, 0.900f}},
    {{0.064f, 0.097f, 0.143f, 0.000f},
     {0.117f, 0.177f, 0.260f, 0.170f},
     {0.327f, 0.316f, 0.461f, 0.460f},
     {0.555f, 0.433f, 0.589f, 0.700f},
     {0.804f, 0.612f, 0.690f, 0.830f},
     {1.000f, 0.901f, 0.829f, 0.900f}},
    {{0.440f, 0.000f, 0.260f, 0.000f},
     {0.320f, 0.060f, 0.680f, 0.280f},
     {0.030f, 0.360f, 0.880f, 0.600f},
     {0.120f, 0.620f, 0.950f, 0.820f},
     {0.560f, 0.870f, 0.900f, 0.900f},
     {1.000f, 0.960f, 0.560f, 0.930f}},
    {{0.460f, 0.490f, 0.530f, 0.000f},
     {0.500f, 0.530f, 0.570f, 0.080f},
     {0.560f, 0.590f, 0.630f, 0.220f},
     {0.640f, 0.670f, 0.700f, 0.420f},
     {0.740f, 0.760f, 0.790f, 0.640f},
     {0.880f, 0.890f, 0.910f, 0.860f}},
    {{0.040f, 0.100f, 0.280f, 0.000f},
     {0.080f, 0.190f, 0.450f, 0.240f},
     {0.170f, 0.340f, 0.620f, 0.460f},
     {0.310f, 0.500f, 0.770f, 0.660f},
     {0.520f, 0.690f, 0.900f, 0.790f},
     {0.800f, 0.900f, 0.990f, 0.880f}},
    {{0.200f, 0.030f, 0.220f, 0.000f},
     {0.340f, 0.080f, 0.350f, 0.240f},
     {0.520f, 0.200f, 0.490f, 0.460f},
     {0.700f, 0.360f, 0.630f, 0.680f},
     {0.860f, 0.580f, 0.780f, 0.800f},
     {0.980f, 0.850f, 0.930f, 0.880f}},
};
static_assert(std::size(kNeon) == SALT_LAYER_COUNT - 1 && std::size(kSoft) == SALT_LAYER_COUNT - 1);

// Salt and dust by day in Soft. Run backwards, their ramps for the dark end near black, and mixed they turn gray.
constexpr Stops kSoftDay[] = {
    {{0.620f, 0.840f, 0.990f, 0.000f},
     {0.420f, 0.730f, 0.980f, 0.560f},
     {0.160f, 0.560f, 0.930f, 0.800f},
     {0.050f, 0.390f, 0.840f, 0.890f},
     {0.030f, 0.240f, 0.680f, 0.930f},
     {0.030f, 0.120f, 0.460f, 0.945f}},
    {{1.000f, 0.800f, 0.520f, 0.000f},
     {1.000f, 0.670f, 0.320f, 0.560f},
     {0.980f, 0.510f, 0.150f, 0.800f},
     {0.870f, 0.360f, 0.060f, 0.890f},
     {0.680f, 0.230f, 0.030f, 0.930f},
     {0.450f, 0.120f, 0.020f, 0.945f}},
};
static_assert(SALT_LAYER_SEA_SALT == 0 && SALT_LAYER_DUST == 1);

}  // namespace

const Layer &layerInfo(SaltLayer layer) { return kLayers[layer]; }
void rampStops(SaltStyle style, SaltLayer layer, float out[6][4]) {
    if (layer == SALT_LAYER_OBSERVED_RAIN) layer = SALT_LAYER_RAIN;
    const int row = lookIndex(layer);
    const bool day = style.look == SALT_LOOK_DAY, softDay = day && style.palette == SALT_PALETTE_SOFT && layer <= SALT_LAYER_DUST,
               // Run backwards, the pale ramps of the clouds would stay pale.
               cloudDay = day && layer == SALT_LAYER_CLOUDS && (style.palette == SALT_PALETTE_NEON || style.palette == SALT_PALETTE_SOFT),
               own = softDay || cloudDay || style.palette == SALT_PALETTE_BY_LAYER;
    const Stops *from = softDay ? &kSoftDay[layer] : own ? (day ? &kDayStops[row] : &layerInfo(layer).stops)
        : style.palette == SALT_PALETTE_NEON ? &kNeon[row]
        : style.palette == SALT_PALETTE_AURORA ? &kAurora
        : style.palette == SALT_PALETTE_EMBER ? &kEmber : &kSoft[row];
    // On the pale globe a ramp made for the dark runs the other way, so more is darker.
    constexpr float cover[] = {0.0f, 0.56f, 0.80f, 0.89f, 0.93f, 0.945f};
    if (!day || own) {
        std::copy(&(*from)[0][0], &(*from)[0][0] + 24, &out[0][0]);
        return;
    }
    // Yellows and whites would be lighter than the pale sea, so the faint end starts further along the ramp.
    constexpr float lightest[] = {0.56f, 0.50f, 0.42f, 0.32f, 1.0f, 1.0f};
    for (int i = 0; i < 6; ++i) {
        for (float at = float(5 - i); at >= 0; at -= 0.05f) {
            const int below = std::min(int(at), 4);
            const float *a = (*from)[below], *b = (*from)[below + 1], f = at - float(below);
            for (int k = 0; k < 3; ++k) out[i][k] = a[k] + (b[k] - a[k]) * f;
            if (0.2126f * toLinear(out[i][0]) + 0.7152f * toLinear(out[i][1]) + 0.0722f * toLinear(out[i][2]) <= lightest[i]) break;
        }
        out[i][3] = cover[i];
    }
}
const char *salt_layer_variable(SaltLayer layer) { return layerInfo(layer).variables; }
float salt_layer_top(SaltLayer layer) { return layerInfo(layer).scaleTop; }
float salt_layer_bottom(SaltLayer layer) { return layerInfo(layer).scaleBottom; }
