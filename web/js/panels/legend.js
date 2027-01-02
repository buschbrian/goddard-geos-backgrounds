// The legend: where values stand on a layer's scale and the colors along it, as Field.cpp, PanelsLayer.swift and LabelsLayer.swift have them.
// A layer here is one of LAYERS, or the same with other stops for another palette or theme.

const toLinear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const toSRGB = (c) => (c <= 0.0031308 ? c * 12.92 : 1.055 * c ** (1 / 2.4) - 0.055);
const clamp = (x, low = 0, high = 1) => Math.min(Math.max(x, low), high);

/** The open ocean as the globe lights it, which the bar is drawn over, and the ink and page of the words. sRGB. */
export const NIGHT = { ocean: [0.04, 0.05, 0.11], ink: [0.90, 0.95, 1], page: [0, 0, 0] };

/** Where a value is on the scale, 0 to 1. As salt_scale_position. */
export function position({ scale, bottom, top }, value) {
  if (scale === 2) return clamp(Math.log(Math.max(value, bottom) / bottom) / Math.log(top / bottom));
  const t = clamp((value - bottom) / (top - bottom));
  return scale === 1 ? t : Math.sqrt(t);
}

/** The color at a place on the scale, straight-alpha sRGB. The curve of salt_color, which ramp() in layers.js also has. */
export function color({ stops }, at) {
  const last = stops.length - 1, t = clamp(at) * last, i = Math.min(Math.floor(t), last - 1), f = t - i;
  const [p, q, r, s] = [Math.max(i - 1, 0), i, i + 1, Math.min(i + 2, last)].map((j) => stops[j]);
  return q.map((_, c) => clamp(q[c] + 0.5 * f * (r[c] - p[c] + f * (2 * p[c] - 5 * q[c] + 4 * r[c] - s[c] + f * (3 * (q[c] - r[c]) + s[c] - p[c])))));
}

/** The same as it looks on the globe: in linear light over the open ocean. Whole sRGB numbers to 255. */
export function overOcean(layer, at, ocean = NIGHT.ocean) {
  const [r, g, b, a] = color(layer, at);
  return [r, g, b].map((c, k) => Math.round(toSRGB(toLinear(ocean[k]) * (1 - a) + toLinear(c) * a) * 255));
}

const ROWS = 150;
/** The bar as a CSS background, its bottom value at the foot, or at the left. */
export function gradient(layer, { ocean, isFlat = false } = {}) {
  const colors = Array.from({ length: ROWS }, (_, i) => `rgb(${overOcean(layer, i / (ROWS - 1), ocean).join(" ")}) ${+((i / (ROWS - 1)) * 100).toFixed(3)}%`);
  return `linear-gradient(to ${isFlat ? "right" : "top"}, ${colors.join(", ")})`;
}

// In text points. The Mac's bar is 22 wide. CAP is the height of a digit of 12 points.
export const BAR = { width: 44, height: 150, flat: 28, beside: 8 };
const CAP = 9;
/** Each tick's words and its place along the bar. The scale goes on past its top, which a plus says.
 *  Upright, middle is where the middle of the digits stands, down from the bar's top: at its tick, and never past either end of the bar.
 *  Flat, x is from the left, where the first and last words keep within the bar. */
export function ticks(layer, values, { length = BAR.height, isFlat = false } = {}) {
  return values.map((value) => {
    const at = position(layer, value) * length, words = `${value}${value === layer.top ? "+" : ""}`;
    if (!isFlat) return { value, words, at: length - at, middle: length - clamp(at, CAP / 2, length - CAP / 2) };
    return { value, words, at, x: at, edge: value === layer.bottom ? "left" : value === layer.top ? "right" : "center" };
  });
}

/** WCAG contrast of two opaque sRGB colors. */
export function contrast(a, b) {
  const [x, y] = [a, b].map((c) => 0.2126 * toLinear(c[0]) + 0.7152 * toLinear(c[1]) + 0.0722 * toLinear(c[2]));
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
}
/** The layer's color for its name and numbers, moved toward the ink only as far as easy reading needs. */
export function textColor(layer, accent, { ink, page } = NIGHT) {
  const own = color(layer, accent);
  for (let step = 0; step <= 20; ++step) {
    const mixed = ink.map((c, k) => own[k] * (1 - step / 20) + c * (step / 20));
    if (contrast(mixed, page) >= 4.5) return mixed;
  }
  return ink;
}
export const css = (c, alpha = 1) => `rgb(${c.slice(0, 3).map((x) => Math.round(x * 255)).join(" ")} / ${alpha})`;
