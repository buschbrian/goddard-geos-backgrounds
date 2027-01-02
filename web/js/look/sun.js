// Where the sun is, from Sources/SeaSaltBackground/Daylight.swift, and the line that says so from NowLine.swift. Times are in milliseconds. Change them there first.
const DEGREE = Math.PI / 180;
/** From -180 to 180. */
const around = (degrees) => degrees - 360 * Math.round(degrees / 360);

/** The place where the sun is overhead, in degrees. Worked out from the time alone with the Astronomical Almanac's short formula,
 *  good to about 0.01 degrees from 1950 to 2050. */
export function sunAt(time) {
  const days = time / 86_400_000 - 10_957.5;   // since noon on 1 January 2000
  const anomaly = (357.528 + 0.9856003 * days) * DEGREE;
  const along = (280.460 + 0.9856474 * days + 1.915 * Math.sin(anomaly) + 0.020 * Math.sin(2 * anomaly)) * DEGREE, tilt = (23.439 - 0.0000004 * days) * DEGREE;
  // The sun among the stars, less how far the Earth has turned under them.
  const ascension = Math.atan2(Math.cos(tilt) * Math.sin(along), Math.cos(along)) / DEGREE;
  return { latitude: Math.asin(Math.sin(tilt) * Math.sin(along)) / DEGREE, longitude: around(ascension - 280.46062 - 360.98564737 * days) };
}

/** Which side of the globe is lit. Off shows every place at night. */
export const DAYLIGHT = { off: "Off", shown: "At the Time Shown", now: "Now" };
/** Why Day and Night cannot be chosen in the Day theme. */
export const SUNLIT = "The Day theme is sunlit all round";

/** The time the sun is drawn for, or null. At the Fast speed the day sweeps round too quickly to follow, and Reduce Motion asks for less. */
export function sunTime(daylight, { shown, now, secondsPerField, isCalm }) {
  if (daylight === "now") return now;
  return daylight === "shown" && !isCalm && secondsPerField * 8 >= 5 && Number.isFinite(shown) ? shown : null;
}
/** Why the sun of the time shown is not drawn, or null. */
export function sunNote({ secondsPerField, isCalm }) {
  return isCalm ? "Not drawn with Reduce Motion" : secondsPerField * 8 < 5 ? "Not drawn at the Fast speed" : null;
}

/** The sun from frame to frame. Where the time jumps, as when the loop starts again, it glides to its new place in about a second. */
export class SunPath {
  #last = null;
  #lag = { latitude: 0, longitude: 0 };

  /** Without an elapsed time (null), as in a pause, there is no later frame to glide in. */
  follow(sun, elapsed) {
    const last = this.#last;
    this.#last = sun;
    if (!sun || !last || elapsed === null) {
      this.#lag = { latitude: 0, longitude: 0 };
      return sun;
    }
    // At the Normal speed a frame that came late moves it 11 degrees at most.
    const jump = around(last.longitude - sun.longitude), left = Math.exp(-Math.max(elapsed, 0) * 4);
    let { latitude, longitude } = this.#lag;
    if (Math.abs(jump) > 15) [latitude, longitude] = [latitude + last.latitude - sun.latitude, around(longitude + jump)];
    this.#lag = { latitude: latitude * left, longitude: longitude * left };
    return { latitude: sun.latitude + this.#lag.latitude, longitude: around(sun.longitude + this.#lag.longitude) };
  }
}

/** Toward the sun as the shader takes it: north up, and the globe's own middle longitude toward the camera (encode in Renderer.cpp). */
export function toward(sun, longitude) {
  const east = (sun.longitude - longitude) * DEGREE, north = sun.latitude * DEGREE;
  return [Math.cos(north) * Math.sin(east), Math.sin(north), Math.cos(north) * Math.cos(east)];
}

/** The line under the date while the sun is that of this moment and not of the data, or null. */
export function nowLine(daylight, isDay, now) {
  return daylight === "now" && !isDay ? `Sunlight: now, ${new Date(now).toISOString().slice(11, 16)} UTC` : null;
}
