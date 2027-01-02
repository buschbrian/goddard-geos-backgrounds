// Where the globe goes, as arithmetic only. Boxes are { left, top, right, bottom } in points.
const gap = (x, y, r) => Math.hypot(Math.max(r.left - x, x - r.right, 0), Math.max(r.top - y, y - r.bottom, 0));

/** The largest globe clear of the boxes, if the app's own place is not: 34 points free above it and 70 below. */
export function room(w, h, boxes) {
  const fit = (x, y, edge) => Math.min(edge, ...boxes.map((r) => gap(x, y, r) - 12));
  let best = { radius: Math.min(w - 28, h - 132) / 2, x: w / 2, y: 48 + (h - 132) / 2 };
  if (best.radius >= 20 && fit(best.x, best.y, best.radius) >= best.radius) return best;
  best = { radius: 20, x: w / 2, y: h / 2 };
  const step = Math.max(Math.round(Math.max(w, h) / 200), 2);
  for (let y = 0; y <= h; y += step) {
    for (let x = 0; x <= w; x += step) {
      const radius = fit(x, y, Math.min(x, y, w - x, h - y) - 14);
      if (radius > best.radius) best = { radius, x, y };
    }
  }
  return best;
}

export const NARROW = 600;   // points: under this the words are above and below the globe, as in css/page.css
/** On a phone: as wide as the screen, in the middle of what is free between the words above and below. */
export function between(w, top, bottom) {
  return { radius: Math.max(Math.min(w - 16, bottom - top - 16) / 2, 20), x: w / 2, y: (top + bottom) / 2 };
}

/** Whether a box is clear of the globe and of other boxes, and on the screen. */
export const clears = (box, { radius, x, y }, others, w, h) =>
  box.left >= 0 && box.top >= 0 && box.right <= w && box.bottom <= h && gap(x, y, box) >= radius + 12 && !others.some((other) => overlap(box, other));
export const overlap = (a, b, by = 0) => a.left < b.right + by && b.left < a.right + by && a.top < b.bottom + by && b.top < a.bottom + by;
