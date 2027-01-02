// The shape of the glass, as arithmetic only. Lengths are in points of the screen, and where nothing else is said in widths of the rim.
export const STEPS = 64;
const INDEX = 1.5;    // of refraction, as window glass
const RISE = 0.5;     // from the edge of the pane up to its flat top
const BASE = 1;       // from the picture up to the edge
const WIDEST = 22, SHARE = 0.6;   // the rim: at most so many points, and so much of the way to the middle, which stays flat

/** The height of the curved top at t, 0 at the edge and 1 where it is flat, and how steep it is. */
const top = (t) => {
  const s = 1 - t, full = 1 - s ** 4;
  return [full ** 0.25, t > 0 ? s ** 3 * full ** -0.75 : Infinity];
};

/** How far towards the middle the picture is taken from. A ray straight down meets the curved top, is bent there, and goes on to the picture. */
export function shift(t) {
  if (t >= 1) return 0;
  const [height, slope] = top(Math.max(t, 0)), angle = Math.atan(RISE * slope);
  return (BASE + RISE * height) * Math.tan(angle - Math.asin(Math.sin(angle) / INDEX));
}

/** For the shader, at t = (i / STEPS) squared, closer together at the edge, where it changes fastest: the shift, and how many points
 *  of the picture come to one point of the screen, for choosing a blur that leaves nothing out. */
export function table() {
  const t = Float64Array.from({ length: STEPS + 1 }, (_, i) => (i / STEPS) ** 2), at = t.map((x) => x + shift(x));
  const out = new Float32Array((STEPS + 1) * 4);
  for (let i = 0; i <= STEPS; ++i) {
    const [a, b] = [Math.max(i - 1, 0), Math.min(i + 1, STEPS)];
    out.set([at[i] - t[i], Math.abs((at[b] - at[a]) / (t[b] - t[a]))], i * 4);
  }
  return out;
}

/** Panes as the page gives them, { x, y, width, height, radius, opacity }, as the shader reads them: eight numbers each.
 *  Left out are those that cannot be seen on a page of this size. */
export function pack(panes, width, height) {
  const seen = panes.filter((p) => p.width > 0 && p.height > 0 && (p.opacity ?? 1) > 0 && p.x < width && p.y < height && p.x + p.width > 0 && p.y + p.height > 0);
  return new Float32Array(seen.flatMap((p) => {
    const half = Math.min(p.width, p.height) / 2;
    return [p.x, p.y, p.width, p.height, Math.min(Math.max(p.radius ?? 0, 0), half), Math.min(WIDEST, SHARE * half), Math.min(p.opacity ?? 1, 1), 0];
  }));
}

/** Which of the halved pictures, 0 for the picture itself, is as soft as a blur of so many pixels. */
export const softness = (pixels) => Math.max(Math.log2(pixels / Math.sqrt(0.75)), 0);

export const luma = (c) => 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
const linear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
/** How the glass is colored, from the page's own colors for it, --tint and --light in css/page.css: "red green blue" up to 255, where light is
 *  the words'. tint comes in linear light, with how much of it there is. ceiling is what the picture's light comes near under the words and
 *  never reaches. With these the words keep a contrast of 4.5 over any picture. On a light pane, whose words are dark, much tint does it. */
export function lookOf(tint, light) {
  const [ground, words] = [tint, light].map((text) => text.trim().split(/[\s,]+/).slice(0, 3).map((c) => linear(c / 255)));
  return luma(ground) > luma(words) ? { tint: [...ground, 0.64], ceiling: 1e4 } : { tint: [...ground, 0.25], ceiling: 0.125 };
}

/** For clip-path: all of an element but what lies under these panes. Nothing if none of them touches it. Everything is in points of the page. */
export function hole(box, panes) {
  const under = panes.filter((p) => p.x < box.x + box.width && p.y < box.y + box.height && p.x + p.width > box.x && p.y + p.height > box.y);
  if (!under.length) return "";
  const cut = ({ x, y, width: w, height: h, radius: r }) =>
    `M${x - box.x + r} ${y - box.y}h${w - 2 * r}a${r} ${r} 0 0 1 ${r} ${r}v${h - 2 * r}a${r} ${r} 0 0 1 ${-r} ${r}h${2 * r - w}a${r} ${r} 0 0 1 ${-r} ${-r}v${2 * r - h}a${r} ${r} 0 0 1 ${r} ${-r}Z`;
  return `path(evenodd, "M-9999 -9999H9999V9999H-9999Z${under.map(cut).join("")}")`;
}
