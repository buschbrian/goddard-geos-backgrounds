// Land and borders from Resources: little-endian int16 pairs, longitude and latitude in 1/180 degree, with a pair of -32768 before, between and after.
const GAP = -32768;

/** As mapPoints in Sources/SaltCore/Land.cpp. */
export function mapPoints(bytes) {
  const points = new Int16Array(bytes), n = points.length;
  let good = n >= 8 && n % 2 === 0 && points[0] === GAP && points[n - 2] === GAP;
  for (let i = 0; good && i < n; i += 2) {
    good = points[i] === GAP ? points[i + 1] === GAP : Math.abs(points[i]) <= 180 * 180 && Math.abs(points[i + 1]) <= 90 * 180;
  }
  if (!good) throw new Error("Not a file of map lines");
  return points;
}

/** How much of each texel is land, 0 to 255, as landMap in Sources/SaltCore/Land.cpp. Row 0 is 90N, column 0 is 180W.
 *  Each edge adds the area it leaves to its right, signed by its direction, so a running sum along a row is the exact cover. */
export function landMap(points, w, h) {
  const stride = w + 2, area = new Float32Array(stride * h), map = new Uint8Array(w * h);
  const across = w / (360 * 180), down = h / (180 * 180);
  for (let i = 0; i + 2 < points.length; i += 2) {
    if (points[i] === GAP || points[i + 2] === GAP) continue;
    const x0 = (points[i] + 180 * 180) * across, y0 = (90 * 180 - points[i + 1]) * down;
    const x1 = (points[i + 2] + 180 * 180) * across, y1 = (90 * 180 - points[i + 3]) * down;
    if (y0 === y1) continue;
    const slope = (x1 - x0) / (y1 - y0), top = Math.min(y0, y1), bottom = Math.max(y0, y1);
    for (let y = Math.floor(top); y < h && y < bottom; ++y) {
      const from = Math.max(top, y), to = Math.min(bottom, y + 1);
      const a = x0 + (from - y0) * slope, b = x0 + (to - y0) * slope;
      const left = Math.min(a, b), right = Math.max(a, b), height = y1 > y0 ? to - from : from - to, row = y * stride;
      let start = left;
      do {
        const x = Math.min(Math.max(Math.floor(start), 0), w), end = Math.min(right, x + 1);
        const part = right > left ? (height * (end - start)) / (right - left) : height, middle = (start + end) * 0.5 - x;
        area[row + x] += part * (1 - middle);
        area[row + x + 1] += part * middle;
        if (end <= start) break;
        start = end;
      } while (start < right);
    }
  }
  for (let y = 0; y < h; ++y) {
    let sum = 0;
    for (let x = 0; x < w; ++x) {
      sum += area[y * stride + x];
      map[y * w + x] = Math.min(Math.max(sum, 0), 1) * 255 + 0.5;
    }
  }
  return map;
}
