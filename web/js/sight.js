// From a place to a point of the screen, the other way around from what the shader does for a pixel. Ported from Sight in
// Sources/SeaSaltBackground/EventsLayer.swift, with the camera's own distance in place of the app's fixed 6.
const RADIANS = Math.PI / 180;

/** A place as sight() takes it. Work it out once for a place that stays. */
export function point(latitude, longitude) {
  const [a, o] = [latitude * RADIANS, longitude * RADIANS];
  return { x: Math.cos(a) * Math.sin(o), y: Math.sin(a), z: Math.cos(a) * Math.cos(o) };
}

/** look is what the globe is drawn with, in pixels. What comes out is in points of the page, from its top left. */
export function sight({ longitude, latitude, center, radius, distance, reach, pixelRatio }) {
  const [o, a] = [longitude * RADIANS, latitude * RADIANS], [co, so, ca, sa] = [Math.cos(o), Math.sin(o), Math.cos(a), Math.sin(a)];
  const [cx, cy, size] = [center[0] / pixelRatio, center[1] / pixelRatio, (radius * reach) / pixelRatio], edge = 1 / distance;
  return {
    /** facing is 1 in the middle of the globe and 0 at its edge. Null on the far side. */
    project(p) {
      const x = p.x * co - p.z * so, east = p.z * co + p.x * so, y = p.y * ca - east * sa, z = east * ca + p.y * sa;
      if (z <= edge) return null;
      const k = size / (distance - z);
      return { x: cx + x * k, y: cy - y * k, facing: (z - edge) / (1 - edge) };
    },
  };
}
