// The mean of a field over the 1,500 km around each place, from the stored numbers. Worked out in the worker, for the tour.
import { COLUMNS, ROWS } from "./fields.js";

export const AROUND = 1500;   // km
const SIDE = 8;   // cells: the means are of blocks of 2.5° by 2°
const WIDE = COLUMNS / SIDE, TALL = (ROWS - 1) / SIDE, RADIANS = Math.PI / 180, REACH = Math.cos(AROUND / 6371);
const latitude = (row) => (row + 0.5) * (180 / TALL) - 90, longitude = (column) => (column + 0.5) * (360 / WIDE) - 180;

const half = (h) => {
  const e = (h >> 10) & 31, m = h & 1023;
  return (h & 32768 ? -1 : 1) * (e ? (1 + m / 1024) * 2 ** (e - 15) : m * 2 ** -24);
};
let numbers, weights, spans;
function prepare() {
  numbers = Float32Array.from({ length: 31744 }, (_, h) => half(h));   // a field has no negative numbers
  weights = Float64Array.from({ length: ROWS }, (_, row) => Math.max(Math.cos((row * (180 / (ROWS - 1)) - 90) * RADIANS), 0));
  // For a place in each row, how many blocks to either side of it are near enough in every other row. -1 for none.
  spans = Array.from({ length: TALL }, (_, r) => Int16Array.from({ length: TALL }, (_, s) => {
    const [a, b] = [latitude(r) * RADIANS, latitude(s) * RADIANS];
    const cosine = (REACH - Math.sin(a) * Math.sin(b)) / (Math.cos(a) * Math.cos(b));
    return cosine > 1 ? -1 : cosine <= -1 ? WIDE / 2 : Math.floor((Math.acos(cosine) / RADIANS) * (WIDE / 360));
  }));
}

/** A field's means, one for each block, from the south and from 180W. */
export function broad(bytes) {
  if (!numbers) prepare();
  const values = new Uint16Array(bytes.buffer, bytes.byteOffset, COLUMNS * ROWS);
  const sums = new Float64Array(WIDE * TALL), areas = new Float64Array(TALL), out = new Float32Array(WIDE * TALL);
  for (let row = 0; row < ROWS; ++row) {
    const r = Math.min(Math.floor(row / SIDE), TALL - 1);
    areas[r] += weights[row] * SIDE;
    for (let column = 0; column < COLUMNS; ++column) sums[r * WIDE + ((column / SIDE) | 0)] += numbers[values[row * COLUMNS + column]] * weights[row];
  }
  // Running sums along each row, over three turns of the globe, so that any stretch of it is one subtraction.
  const run = new Float64Array((3 * WIDE + 1) * TALL);
  for (let r = 0; r < TALL; ++r) for (let c = 0; c < 3 * WIDE; ++c) run[r * (3 * WIDE + 1) + c + 1] = run[r * (3 * WIDE + 1) + c] + sums[r * WIDE + (c % WIDE)];
  for (let r = 0; r < TALL; ++r) {
    for (let c = 0; c < WIDE; ++c) {
      let sum = 0, area = 0;
      for (let s = 0; s < TALL; ++s) {
        const span = spans[r][s];
        if (span < 0) continue;
        const from = WIDE + c - span, count = Math.min(2 * span + 1, WIDE), at = s * (3 * WIDE + 1) + from;
        sum += run[at + count] - run[at];
        area += count * areas[s];
      }
      out[r * WIDE + c] = sum / area;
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
