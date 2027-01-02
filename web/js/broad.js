// The mean of a field over the 1,500 km around each place, from the stored numbers. Worked out in the worker, for the tour.
import { COLUMNS, ROWS } from "./fields.js";

export const AROUND = 1500;   // km
// The places are 2° by 2.5° apart, each on the centre of a cell, from 89S and 178.75W. What is averaged is every cell of the field.
const SIDE = 8;
const WIDE = COLUMNS / SIDE, TALL = (ROWS - 1) / SIDE, RADIANS = Math.PI / 180, REACH = Math.cos(AROUND / 6371);
const latitude = (row) => (row + 0.5) * (180 / TALL) - 90, longitude = (column) => (column + 0.5) * (360 / WIDE) - 180;

export const half = (h) => {
  const e = (h >> 10) & 31, m = h & 1023;
  return (h & 32768 ? -1 : 1) * (e ? (1 + m / 1024) * 2 ** (e - 15) : m * 2 ** -24);
};
let numbers, weights, spans, areas;
function prepare() {
  numbers = Float32Array.from({ length: 31744 }, (_, h) => half(h));   // a field has no negative numbers
  const north = (row) => row * (180 / (ROWS - 1)) - 90;
  weights = Float64Array.from({ length: ROWS }, (_, row) => Math.max(Math.cos(north(row) * RADIANS), 0));
  // For a place in each row of places, how many cells to either side of it have their centres near enough, in every row of cells. -1 for none.
  spans = Array.from({ length: TALL }, (_, r) => Int16Array.from({ length: ROWS }, (_, row) => {
    const [a, b] = [latitude(r) * RADIANS, north(row) * RADIANS];
    const cosine = (REACH - Math.sin(a) * Math.sin(b)) / Math.max(Math.cos(a) * Math.cos(b), 1e-12);
    return cosine > 1 ? -1 : cosine <= -1 ? COLUMNS / 2 : Math.floor((Math.acos(cosine) / RADIANS) * (COLUMNS / 360));
  }));
  areas = spans.map((near) => near.reduce((sum, span, row) => sum + Math.min(2 * span + 1, COLUMNS) * (span < 0 ? 0 : weights[row]), 0));
}

/** A field's means, one for each place, from the south and from 180W. */
export function broad(bytes) {
  if (!numbers) prepare();
  const values = new Uint16Array(bytes.buffer, bytes.byteOffset, COLUMNS * ROWS);
  const out = new Float64Array(WIDE * TALL);
  // Running sums along a row of cells, over three turns of the globe, so that any stretch of it is one subtraction.
  const run = new Float64Array(3 * COLUMNS + 1);
  for (let row = 0; row < ROWS; ++row) {
    for (let c = 0; c < 3 * COLUMNS; ++c) run[c + 1] = run[c] + numbers[values[row * COLUMNS + (c % COLUMNS)]];
    for (let r = 0; r < TALL; ++r) {
      const span = spans[r][row];
      if (span < 0) continue;
      const count = Math.min(2 * span + 1, COLUMNS), share = weights[row] / areas[r];
      for (let c = 0, from = COLUMNS + SIDE / 2 - span; c < WIDE; ++c, from += SIDE) out[r * WIDE + c] += (run[from + count] - run[from]) * share;
    }
  }
  return out;
}

/** Where the mean of several fields' means is greatest, and that mean. near() gives it for any other place. Null without fields. */
export function strongest(fields) {
  if (!fields.length) return null;
  const mean = (i) => fields.reduce((sum, field) => sum + field[i], 0) / fields.length;
  let best = 0, most = -1;
  for (let i = 0; i < WIDE * TALL; ++i) {
    const now = mean(i);
    if (now > most) [best, most] = [i, now];
  }
  const near = (place) => mean(Math.min(Math.max(Math.floor((place.latitude + 90) * (TALL / 180)), 0), TALL - 1) * WIDE + ((Math.floor((place.longitude + 180) * (WIDE / 360)) % WIDE) + WIDE) % WIDE);
  return { latitude: latitude(Math.floor(best / WIDE)), longitude: longitude(best % WIDE), mean: most, near };
}
