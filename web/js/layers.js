// Each layer's scale and colors, number for number from Sources/SaltCore/Layers.cpp (Night, By Layer),
// and its words from Sources/SeaSaltBackground/Species.swift. Change them there first.

const OPTICAL_DEPTH = "Optical depth: dimming of light";

/** core: its number in SaltCore.h. scale: 0 square root, 1 linear, 2 logarithmic. stops: evenly spaced straight-alpha sRGB. */
export const LAYERS = {
  "salt": {
    core: 0, name: "Sea salt", unit: OPTICAL_DEPTH, scale: 0, bottom: 0, top: 0.25, beyond: [0.88, 1.00, 0.94], beyondRate: 3.5,
    stops: [[0.000, 0.100, 0.380, 0.000], [0.000, 0.235, 0.680, 0.280], [0.000, 0.450, 0.820, 0.580],
            [0.000, 0.640, 0.790, 0.800], [0.080, 0.850, 0.790, 0.900], [0.740, 0.980, 0.900, 0.940]],
  },
  "dust": {
    core: 1, name: "Dust", unit: OPTICAL_DEPTH, scale: 0, bottom: 0, top: 1, beyond: [1.00, 0.97, 0.84], beyondRate: 0.8,
    stops: [[0.250, 0.100, 0.000, 0.000], [0.480, 0.200, 0.000, 0.280], [0.800, 0.400, 0.020, 0.620],
            [0.980, 0.610, 0.080, 0.850], [1.000, 0.810, 0.300, 0.915], [1.000, 0.960, 0.740, 0.945]],
  },
  "vapor": {
    core: 2, name: "Water vapor", unit: "kg of water above each m²", scale: 1, bottom: 15, top: 70, beyond: [0.90, 0.95, 1.00], beyondRate: 0.08,
    stops: [[0.120, 0.020, 0.320, 0.000], [0.250, 0.040, 0.600, 0.320], [0.400, 0.120, 0.820, 0.540],
            [0.540, 0.260, 0.970, 0.720], [0.620, 0.500, 1.000, 0.850], [0.820, 0.900, 1.000, 0.930]],
  },
  "carbon": {
    core: 3, name: "Carbon aerosols", unit: OPTICAL_DEPTH, scale: 0, bottom: 0, top: 1, beyond: [1.00, 0.92, 0.85], beyondRate: 0.9,
    stops: [[0.400, 0.000, 0.200, 0.000], [0.640, 0.010, 0.290, 0.360], [0.860, 0.060, 0.330, 0.680],
            [1.000, 0.250, 0.340, 0.860], [1.000, 0.540, 0.420, 0.915], [1.000, 0.870, 0.730, 0.945]],
  },
  "sulfate-nitrate": {
    core: 4, name: "Sulfate and nitrate", unit: OPTICAL_DEPTH, scale: 0, bottom: 0, top: 0.75, beyond: [0.98, 1.00, 0.82], beyondRate: 0.9,
    stops: [[0.000, 0.400, 0.260, 0.000], [0.000, 0.620, 0.340, 0.540], [0.100, 0.800, 0.220, 0.800],
            [0.500, 0.910, 0.080, 0.890], [0.840, 0.960, 0.200, 0.925], [1.000, 1.000, 0.660, 0.945]],
  },
  "all-aerosols": {
    core: 5, name: "All aerosols", unit: OPTICAL_DEPTH, scale: 0, bottom: 0, top: 1.5, beyond: [1.00, 0.95, 0.86], beyondRate: 0.6,
    stops: [[0.200, 0.130, 0.560, 0.000], [0.360, 0.210, 0.820, 0.420], [0.740, 0.270, 0.800, 0.720],
            [1.000, 0.410, 0.560, 0.860], [1.000, 0.670, 0.400, 0.915], [1.000, 0.930, 0.690, 0.945]],
  },
  "rain": {
    core: 6, name: "Rain and snow", unit: "mm of water per hour", scale: 2, bottom: 0.03, top: 30, beyond: [1.00, 1.00, 0.88], beyondRate: 0.02,
    stops: [[0.200, 0.040, 0.520, 0.000], [0.160, 0.170, 0.900, 0.340], [0.000, 0.420, 1.000, 0.700],
            [0.000, 0.720, 1.000, 0.880], [0.480, 0.960, 0.900, 0.930], [1.000, 0.970, 0.380, 0.945]],
  },
};

const clamp = (x, low, high) => Math.min(Math.max(x, low), high);
const toLinear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);

export const RAMP_SIZE = 512;
/** The colors along a layer's scale, as the app's renderer makes them: the curve of salt_color in Field.cpp, in linear light with straight alpha. */
export function ramp(layer) {
  const out = new Float32Array(RAMP_SIZE * 4), last = layer.stops.length - 1;
  for (let k = 0; k < RAMP_SIZE; ++k) {
    const t = (k / (RAMP_SIZE - 1)) * last, i = Math.min(Math.floor(t), last - 1), f = t - i;
    const [p, q, r, s] = [Math.max(i - 1, 0), i, i + 1, Math.min(i + 2, last)].map((j) => layer.stops[j]);
    for (let c = 0; c < 4; ++c) {
      const value = clamp(q[c] + 0.5 * f * (r[c] - p[c] + f * (2 * p[c] - 5 * q[c] + 4 * r[c] - s[c] + f * (3 * (q[c] - r[c]) + s[c] - p[c]))), 0, 1);
      out[k * 4 + c] = c < 3 ? toLinear(value) : value;
    }
  }
  return out;
}
