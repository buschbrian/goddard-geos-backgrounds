// The colors of every layer in every look, number for number from rampStops and its tables in Sources/SaltCore/Layers.cpp.
// Change them there first. Those of Night and Dusk, By Layer, are in layers.js.
import { LAYERS } from "../layers.js";

const DAY = {
  "salt":
    [[0.300, 0.780, 0.840, 0.000], [0.160, 0.700, 0.800, 0.560], [0.000, 0.550, 0.700, 0.800],
     [0.000, 0.390, 0.610, 0.890], [0.010, 0.240, 0.580, 0.930], [0.020, 0.110, 0.440, 0.945]],
  "dust":
    [[1.000, 0.740, 0.300, 0.000], [1.000, 0.620, 0.160, 0.580], [0.950, 0.460, 0.040, 0.820],
     [0.800, 0.310, 0.020, 0.890], [0.620, 0.190, 0.020, 0.930], [0.420, 0.090, 0.010, 0.945]],
  "vapor":
    [[0.720, 0.600, 1.000, 0.000], [0.620, 0.480, 0.990, 0.540], [0.500, 0.320, 0.950, 0.740],
     [0.380, 0.170, 0.850, 0.850], [0.250, 0.070, 0.620, 0.910], [0.120, 0.020, 0.340, 0.945]],
  "carbon":
    [[1.000, 0.620, 0.660, 0.000], [1.000, 0.440, 0.520, 0.560], [0.950, 0.220, 0.350, 0.800],
     [0.780, 0.050, 0.250, 0.890], [0.520, 0.010, 0.200, 0.930], [0.260, 0.000, 0.120, 0.945]],
  "sulfate-nitrate":
    [[0.480, 0.840, 0.340, 0.000], [0.340, 0.750, 0.240, 0.560], [0.140, 0.620, 0.180, 0.800],
     [0.040, 0.470, 0.190, 0.890], [0.010, 0.320, 0.180, 0.930], [0.000, 0.160, 0.120, 0.945]],
  "all-aerosols":
    [[1.000, 0.660, 0.400, 0.000], [1.000, 0.500, 0.360, 0.560], [0.900, 0.280, 0.460, 0.800],
     [0.650, 0.130, 0.570, 0.890], [0.370, 0.070, 0.490, 0.930], [0.140, 0.030, 0.280, 0.945]],
  "rain":
    [[0.300, 0.680, 1.000, 0.000], [0.200, 0.600, 1.000, 0.420], [0.040, 0.460, 1.000, 0.800],
     [0.080, 0.240, 0.900, 0.900], [0.380, 0.040, 0.700, 0.930], [0.440, 0.000, 0.260, 0.945]],
};
const NEON = {
  "salt":
    [[0.000, 0.100, 0.700, 0.000], [0.000, 0.300, 1.000, 0.440], [0.000, 0.580, 1.000, 0.720],
     [0.000, 0.820, 1.000, 0.860], [0.200, 0.980, 0.920, 0.920], [0.850, 1.000, 0.950, 0.945]],
  "dust":
    [[0.550, 0.000, 0.120, 0.000], [0.850, 0.060, 0.120, 0.440], [1.000, 0.320, 0.020, 0.720],
     [1.000, 0.600, 0.000, 0.860], [1.000, 0.850, 0.100, 0.920], [1.000, 0.980, 0.700, 0.945]],
  "vapor":
    [[0.220, 0.000, 0.700, 0.000], [0.380, 0.060, 1.000, 0.440], [0.600, 0.200, 1.000, 0.720],
     [0.800, 0.400, 1.000, 0.860], [0.960, 0.620, 1.000, 0.920], [1.000, 0.900, 1.000, 0.945]],
  "carbon":
    [[0.500, 0.000, 0.400, 0.000], [0.820, 0.000, 0.500, 0.440], [1.000, 0.100, 0.520, 0.720],
     [1.000, 0.380, 0.500, 0.860], [1.000, 0.660, 0.500, 0.920], [1.000, 0.920, 0.800, 0.945]],
  "sulfate-nitrate":
    [[0.000, 0.340, 0.400, 0.000], [0.000, 0.560, 0.440, 0.440], [0.000, 0.780, 0.340, 0.720],
     [0.300, 0.950, 0.160, 0.860], [0.780, 1.000, 0.100, 0.920], [1.000, 1.000, 0.660, 0.945]],
  "all-aerosols":
    [[0.120, 0.060, 0.800, 0.000], [0.360, 0.100, 1.000, 0.440], [0.840, 0.120, 0.920, 0.720],
     [1.000, 0.360, 0.560, 0.860], [1.000, 0.700, 0.220, 0.920], [1.000, 0.960, 0.600, 0.945]],
  "rain":
    [[0.500, 0.000, 0.360, 0.000], [0.360, 0.060, 0.960, 0.360], [0.000, 0.480, 1.000, 0.700],
     [0.000, 0.840, 1.000, 0.880], [0.440, 1.000, 0.740, 0.930], [1.000, 1.000, 0.300, 0.945]],
};
// One ramp for every layer: blue, green, yellow, and purple, red, yellow.
const AURORA =
  [[0.060, 0.100, 0.500, 0.000], [0.050, 0.240, 0.720, 0.440], [0.000, 0.500, 0.720, 0.720],
   [0.050, 0.740, 0.520, 0.860], [0.600, 0.920, 0.250, 0.920], [1.000, 0.990, 0.620, 0.945]];
const EMBER =
  [[0.180, 0.020, 0.420, 0.000], [0.420, 0.040, 0.620, 0.440], [0.780, 0.120, 0.420, 0.720],
   [0.980, 0.380, 0.160, 0.860], [1.000, 0.720, 0.140, 0.920], [1.000, 0.970, 0.660, 0.945]];
const SOFT = {
  "salt":
    [[0.020, 0.090, 0.260, 0.000], [0.030, 0.180, 0.460, 0.160], [0.035, 0.390, 0.580, 0.460],
     [0.050, 0.530, 0.600, 0.740], [0.201, 0.766, 0.737, 0.870], [0.738, 0.965, 0.895, 0.940]],
  "dust":
    [[0.186, 0.108, 0.000, 0.000], [0.338, 0.197, 0.000, 0.180], [0.539, 0.365, 0.220, 0.480],
     [0.726, 0.531, 0.326, 0.740], [0.899, 0.728, 0.478, 0.850], [1.000, 0.927, 0.769, 0.940]],
  "vapor":
    [[0.102, 0.027, 0.239, 0.000], [0.186, 0.049, 0.434, 0.240], [0.289, 0.137, 0.588, 0.430],
     [0.379, 0.243, 0.730, 0.600], [0.466, 0.443, 0.857, 0.750], [0.761, 0.837, 0.988, 0.860]],
  "carbon":
    [[0.195, 0.000, 0.067, 0.000], [0.354, 0.000, 0.121, 0.180], [0.540, 0.130, 0.311, 0.480],
     [0.739, 0.252, 0.392, 0.740], [0.930, 0.491, 0.512, 0.850], [1.000, 0.846, 0.782, 0.900]],
  "sulfate-nitrate":
    [[0.065, 0.120, 0.000, 0.000], [0.119, 0.218, 0.000, 0.180], [0.205, 0.398, 0.170, 0.480],
     [0.394, 0.555, 0.211, 0.740], [0.651, 0.759, 0.347, 0.850], [0.942, 0.965, 0.694, 0.900]],
  "all-aerosols":
    [[0.064, 0.097, 0.143, 0.000], [0.117, 0.177, 0.260, 0.170], [0.327, 0.316, 0.461, 0.460],
     [0.555, 0.433, 0.589, 0.700], [0.804, 0.612, 0.690, 0.830], [1.000, 0.901, 0.829, 0.900]],
  "rain":
    [[0.440, 0.000, 0.260, 0.000], [0.320, 0.060, 0.680, 0.280], [0.030, 0.360, 0.880, 0.600],
     [0.120, 0.620, 0.950, 0.820], [0.560, 0.870, 0.900, 0.900], [1.000, 0.960, 0.560, 0.930]],
};
// Salt and dust by day in Soft. Run backwards, their ramps for the dark end near black.
const SOFT_DAY = {
  "salt":
    [[0.620, 0.840, 0.990, 0.000], [0.420, 0.730, 0.980, 0.560], [0.160, 0.560, 0.930, 0.800],
     [0.050, 0.390, 0.840, 0.890], [0.030, 0.240, 0.680, 0.930], [0.030, 0.120, 0.460, 0.945]],
  "dust":
    [[1.000, 0.800, 0.520, 0.000], [1.000, 0.670, 0.320, 0.560], [0.980, 0.510, 0.150, 0.800],
     [0.870, 0.360, 0.060, 0.890], [0.680, 0.230, 0.030, 0.930], [0.450, 0.120, 0.020, 0.945]],
};

/** One sRGB channel to linear light, and back. */
export const toLinear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
export const toSRGB = (c) => (c <= 0.0031308 ? c * 12.92 : 1.055 * c ** (1 / 2.4) - 0.055);
/** The light of a straight-alpha sRGB color, 0 to 1. */
export const light = (c) => 0.2126 * toLinear(c[0]) + 0.7152 * toLinear(c[1]) + 0.0722 * toLinear(c[2]);

// Yellows and whites would be lighter than the pale sea, so the faint end starts further along the ramp.
const COVER = [0, 0.56, 0.80, 0.89, 0.93, 0.945], LIGHTEST = [0.56, 0.50, 0.42, 0.32, 1, 1];
/** A ramp made for the dark, run the other way for the pale globe, so that more is darker. */
function backwards(stops) {
  return COVER.map((cover, i) => {
    let color;
    // The steps add up in single precision, as in the core.
    for (let at = 5 - i; at >= 0; at = Math.fround(at - Math.fround(0.05))) {
      const below = Math.min(Math.floor(at), 4), f = at - below;
      color = [0, 1, 2].map((k) => stops[below][k] + (stops[below + 1][k] - stops[below][k]) * f);
      if (light(color) <= LIGHTEST[i]) break;
    }
    return [...color, cover];
  });
}

/** The six stops of a layer, evenly spaced straight-alpha sRGB. isDay is for the pale globe, and palette is a key of PALETTES in style.js. */
export function stopsOf(isDay, palette, name) {
  if (palette === "byLayer") return isDay ? DAY[name] : LAYERS[name].stops;
  if (isDay && palette === "soft" && SOFT_DAY[name]) return SOFT_DAY[name];
  const stops = { neon: NEON[name], aurora: AURORA, ember: EMBER, soft: SOFT[name] }[palette];
  return isDay ? backwards(stops) : stops;
}

/** A layer of layers.js in these colors. Night, By Layer, is that very object.
 *  Past the scale's end the color goes on the same way: lighter on the dark globe, darker on the pale one (encode in Renderer.cpp). */
export function colored(isDay, palette, layer) {
  if (!isDay && palette === "byLayer") return layer;
  const name = Object.keys(LAYERS).find((one) => LAYERS[one].core === layer.core), stops = stopsOf(isDay, palette, name), end = stops[5].slice(0, 3).map(toLinear);
  return { ...layer, stops, beyond: end.map((c) => (isDay ? c * 0.35 : 0.4 * c + 0.6)) };
}

/** The color at a place on the scale, 0 to 1, as salt_color in Field.cpp: straight-alpha sRGB. */
export function colorAt(stops, position) {
  const t = position * 5, i = Math.min(Math.floor(t), 4), f = t - i;
  const [p, q, r, s] = [Math.max(i - 1, 0), i, i + 1, Math.min(i + 2, 5)].map((j) => stops[j]);
  return [0, 1, 2, 3].map((c) => Math.min(Math.max(q[c] + 0.5 * f * (r[c] - p[c] + f * (2 * p[c] - 5 * q[c] + 4 * r[c] - s[c] + f * (3 * (q[c] - r[c]) + s[c] - p[c]))), 0), 1));
}

/** Nine opaque colors, evenly spaced, for the sample beside a palette's name, as Menu.swatch. */
export const swatch = (isDay, palette, name) => Array.from({ length: 9 }, (_, i) => colorAt(stopsOf(isDay, palette, name), 0.12 + 0.11 * i).slice(0, 3));
