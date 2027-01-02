// The symbols of storms and fires and their inks, as the app draws them: MapClass.swift. Change them there first.
// Lengths are in points of the screen, around the reported place, with y down as on a canvas.

/** From the place to the furthest ink. */
export const reach = (mark) => (mark.kind === "storm" ? 10.5 : [6, 9, 13][mark.size ?? 0]);

const THIN = 1.2;   // the line of a flame that is only an outline
const n = (x) => +x.toFixed(4);

/** The parts of a mark, each as { d, line }: d is the data of an SVG path, which Path2D takes, filled where its winding is not 0.
 *  With a line it is not filled but drawn with one that wide. Each part is drawn alone, because overlapping parts that run opposite ways would leave a hole. */
export function parts(mark) {
  const k = reach(mark);
  const circle = (r, turn = 1) => `M${n(-r)} 0A${n(r)} ${n(r)} 0 1 ${turn > 0 ? 1 : 0} ${n(r)} 0A${n(r)} ${n(r)} 0 1 ${turn > 0 ? 1 : 0} ${n(-r)} 0Z`;
  if (mark.kind === "storm") {
    // Two arms that wind inward the way the air turns: counterclockwise north of the equator, clockwise south of it. In the
    // proportions of the usual map symbol: the body is half as wide as the whole, and its hole two thirds of the body.
    const body = 0.515 * k, hole = (body * 2) / 3, side = mark.isSouth ? -1 : 1;
    const arm = (turn) => {
      const p = (x, y) => `${n(x * k * turn * side)} ${n(-y * k * turn)}`;
      return `M${p(-0.515, 0)}C${p(-0.48, 0.45)} ${p(-0.2, 0.87)} ${p(0.18, 0.98)}C${p(-0.01, 0.89)} ${p(-0.16, 0.67)} ${p(-0.25, 0.4)}Z`;
    };
    // The body says the strength: full, a ring, or where no wind is reported a thin ring with a dash in it, as a table has for no value.
    const arms = { d: arm(1) + arm(-1) }, ring = (width) => ({ d: circle(body) + circle(body - width, -1) });
    if (mark.strength === "hurricane") return [arms, { d: circle(body) }];
    if (mark.strength === "below") return [arms, ring(body - hole)];
    return [arms, ring(1.2), { d: "M-1.55 -0.65H1.55A0.65 0.65 0 0 1 1.55 0.65H-1.55A0.65 0.65 0 0 1 -1.55 -0.65Z" }];
  }
  // A flame that leans, drawn in a box from -1 to 1. Only its outline where no area is reported.
  const isOpen = mark.size === null, size = k - (isOpen ? THIN / 2 : 0), p = (x, y) => `${n(x * size)} ${n(-y * size)}`;
  const flame = `M${p(0.08, 1)}C${p(0.18, 0.52)} ${p(0.7, 0.3)} ${p(0.7, -0.28)}C${p(0.7, -0.72)} ${p(0.4, -1)} ${p(0, -1)}C${p(-0.42, -1)} ${p(-0.7, -0.72)} ${p(-0.7, -0.3)}`
    + `C${p(-0.7, -0.02)} ${p(-0.56, 0.2)} ${p(-0.36, 0.4)}C${p(-0.36, 0.2)} ${p(-0.3, 0.06)} ${p(-0.14, 0.02)}C${p(0.06, 0.28)} ${p(0.12, 0.62)} ${p(0.08, 1)}Z`;
  return [isOpen ? { d: flame, line: THIN } : { d: flame }];
}

/** From the outer edge of the ink to that of its rim. */
export const HALO = 2;
/** The strokes of the rim, the widest first. Words in a color have a softer one, which weighs less around small letters. */
export const RIMS = [[HALO, 0.3], [1.5, 0.35], [1, 0.65]];

/** Draws a mark around the canvas's origin, over a rim in the color of the page, which keeps it readable over any field. ink and page are sRGB from 0 to 1. */
export function paint(c, mark, ink, page) {
  const all = parts(mark).map(({ d, line = 0 }) => ({ path: new Path2D(d), line }));
  c.lineJoin = c.lineCap = "round";
  // The rim first, under all of it. Parts share one path, so that it is no darker where they meet.
  for (const [width, alpha] of RIMS) {
    c.strokeStyle = css(page, alpha);
    c.lineWidth = 2 * width + all[0].line;
    const rim = new Path2D();
    for (const { path } of all) rim.addPath(path);
    c.stroke(rim);
  }
  c.fillStyle = c.strokeStyle = css(ink);
  for (const { path, line } of all) {
    c.lineWidth = line;
    line ? c.stroke(path) : c.fill(path);
  }
}
export const css = (color, alpha = 1) => `rgb(${color.map((x) => n(x * 255)).join(" ")} / ${alpha})`;

/** The letters of an event's words, slanted as an atlas slants the names of natural features. size in points, spacing between letters. */
export const TYPE = { kind: { size: 11, weight: 600, isItalic: false, spacing: 0.4 }, name: { size: 14, weight: 600, isItalic: true, spacing: 0 } };

/** What the marks mean, on one line that begins with the first word. Only the kinds that the layer on screen has. */
export const KEY = { title: "Reported:", all: [
  { mark: { kind: "storm", strength: "below", isSouth: false }, word: "storm" },
  { mark: { kind: "storm", strength: "hurricane", isSouth: false }, word: "64+ kt" },
  { mark: { kind: "fire", size: 0 }, word: "wildfire" },
] };
export const key = (kinds) => KEY.all.filter(({ mark }) => kinds.includes(mark.kind));

const hex = (...all) => all.map((one) => [one >> 16, (one >> 8) & 255, one & 255].map((v) => v / 255));
const INKS = { storm: { dark: hex(0xf957d0), light: hex(0xa3009e) }, fire: { dark: hex(0xd4840a, 0xbf7000), light: hex(0x6c0000) } };
/** As far as an ink has to be in OKLab from every color of the data under it. Fires stand over the warm colors of smoke, where
 *  further means darker, and too dark to read well on its rim. */
export const CLEARANCE = 0.07;

const toLinear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
/** Björn Ottosson's OKLab, in which equal distances look about equally different. From linear light. */
export function okLab([x, y, z]) {
  const l = Math.cbrt(0.4122214708 * x + 0.5363325363 * y + 0.0514459929 * z);
  const m = Math.cbrt(0.2119034982 * x + 0.6806995451 * y + 0.1073969566 * z);
  const s = Math.cbrt(0.0883024619 * x + 0.2817188376 * y + 0.6299787005 * z);
  return [0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s];
}

/** The colors along a layer's scale as they look over the open ocean, in linear light, at 49 places.
 *  table is that of ramp() in js/layers.js: linear light with straight alpha. ocean is sRGB. */
export function overOcean(table, ocean) {
  const last = table.length / 4 - 1, under = ocean.map(toLinear);
  return Array.from({ length: 49 }, (_, i) => {
    const t = (i / 48) * last, k = Math.min(Math.floor(t), last - 1), at = (c) => table[k * 4 + c] * (1 - t + k) + table[k * 4 + 4 + c] * (t - k);
    return under.map((u, c) => u * (1 - at(3)) + at(c) * at(3));
  });
}

/** The ink of a kind, clear of the data's colors: the first that is, or the one that is furthest from them. colors: overOcean() of every layer on screen. */
export function inkOf(kind, colors, isLight = false) {
  const inks = INKS[kind][isLight ? "light" : "dark"];
  if (inks.length === 1) return inks[0];
  const under = colors.flat().map(okLab);
  const apart = inks.map((ink) => { const own = okLab(ink.map(toLinear)); return under.reduce((least, one) => Math.min(least, Math.hypot(...own.map((v, k) => v - one[k]))), Infinity); });
  const clear = apart.findIndex((one) => one >= CLEARANCE);
  return inks[clear >= 0 ? clear : apart.indexOf(Math.max(...apart))];
}

const light = (color) => { const [r, g, b] = color.map(toLinear); return 0.2126 * r + 0.7152 * g + 0.0722 * b; };
/** WCAG contrast of two sRGB colors. */
export function contrast(a, b) {
  const [p, q] = [light(a), light(b)];
  return (Math.max(p, q) + 0.05) / (Math.min(p, q) + 0.05);
}
/** The ink of a thin line: the same, but lighter on a dark page and darker on a light one, until it is so far from its casing that one of
 *  the two has a contrast of 3 to 1 with any color under them. */
export function lineInk(ink, page, isLight = false) {
  const end = isLight ? 0 : 1, all = Array.from({ length: 41 }, (_, i) => ink.map((v) => v + ((end - v) * i) / 40));
  return all.find((one) => contrast(one, page) >= 9.1) ?? all[40];
}
