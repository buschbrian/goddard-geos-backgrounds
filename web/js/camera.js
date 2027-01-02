// Where the globe is seen from, as arithmetic only. The app's camera stands 6 Earth radii from the middle of the Earth (kDistance in
// Sources/SaltCore/Shaders.hpp). Here it comes down from there with the same lens, always over the middle of the view.
const RADIANS = Math.PI / 180;
export const WHOLE = 5;        // Earth radii above the ground, where the whole globe is seen as the app shows it
export const LATITUDE = -14;   // the app's usual view, "From the South"
export const CELL = 0.25;      // degrees from one row of the model's grid to the next
export const POINTS_PER_CELL = 8;   // of the screen, at the closest: see the README
const REACH = Math.sqrt((WHOLE + 1) ** 2 - 1);

export const clamp = (x, low, high) => Math.min(Math.max(x, low), high);
/** From -180 up to 180. */
export const around = (degrees) => degrees - 360 * Math.floor((degrees + 180) / 360);
/** Level at both ends, in speed and in its change. At most 1.875 times as fast as its average. */
export const ease = (x) => { const t = clamp(x, 0, 1); return t * t * t * (t * (t * 6 - 15) + 10); };

/** Points of the screen for one radian of ground in the middle of the view. radius is that of the whole globe, in points. */
export const scale = (height, radius) => (radius * REACH) / height;
/** The height from which so many degrees of ground fill so many points. */
export const heightFor = (degrees, points, radius) => Math.min(scale(points, radius) * degrees * RADIANS, WHOLE);
/** The height from which the disc has a radius of so many points. */
export const heightOf = (points, radius) => Math.min(Math.hypot(1, (radius * REACH) / points) - 1, WHOLE);
/** As far down as it goes: to the cells' size above, or on a very large screen on to where the Earth fills it. */
export const lowest = (radius, width, tall) =>
  Math.min(heightFor(CELL, POINTS_PER_CELL, radius), heightOf(0.52 * Math.hypot(width, tall), radius));

/** The disc as it is drawn from a height: its radius and its middle, which goes from beside the words to the middle of the screen,
 *  or above it by a share of the screen's height, and to the right of it by one of its width. */
export function disc(height, { radius, x, y }, width, tall, lift = 0, aside = 0) {
  const distance = height + 1, reach = Math.sqrt(distance * distance - 1), share = ease(Math.log2(WHOLE / height));
  return { distance, reach, radius: radius * (REACH / reach), x: x + share * (width * (0.5 + aside) - x), y: y + share * (tall * (0.5 - lift) - y) };
}

/** Degrees between two views as the globe turns, the short way round. */
export const apart = (a, b) => Math.hypot(around(b.longitude - a.longitude), b.latitude - a.latitude);

/** A glide from one view to another, t from 0 to 1. Over a long way it rises, so that the ground does not rush by.
 *  As a cut it does not move at all: it fades out at one place and in at the other. */
export function between(a, b, t, isCut = false) {
  if (isCut) return { ...(t < 0.5 ? a : b), opacity: ease(Math.abs(2 * t - 1)) };
  const e = ease(t), high = Math.max(a.height, b.height), rise = Math.log(Math.min(WHOLE, high * (1 + apart(a, b) / 30)) / high);
  const height = Math.exp(Math.log(a.height) * (1 - e) + Math.log(b.height) * e + rise * Math.sin(Math.PI * e) ** 2);
  return {
    longitude: a.longitude + e * around(b.longitude - a.longitude), latitude: a.latitude + e * (b.latitude - a.latitude),
    height: t <= 0 ? a.height : t >= 1 ? b.height : Math.min(height, WHOLE), lift: (a.lift ?? 0) + e * ((b.lift ?? 0) - (a.lift ?? 0)), aside: (a.aside ?? 0) + e * ((b.aside ?? 0) - (a.aside ?? 0)), opacity: 1,
  };
}

export const FASTEST = 30;   // degrees a second
/** Seconds for a glide, so that it never turns faster than that. */
export const seconds = (a, b, least) => Math.max(least, (1.875 * apart(a, b)) / FASTEST, Math.abs(Math.log(b.height / a.height)));

const REST = 2, GATHER = 2;   // seconds after the last touch until the globe turns again, and until it does so at its full rate
const FOLLOW = 10;   // a second: how quickly the view follows what was asked of it

/** The view as a person steers it. Its longitude is counted from that of the turning globe, and is 0 until someone turns it. */
export class Camera {
  east = 0;
  latitude = LATITUDE;
  usual = LATITUDE;    // that of the whole globe as the page shows it
  height = WHOLE;
  lift = 0;
  aside = 0;
  opacity = 1;
  isCalm = false;      // for Reduce Motion: nothing glides
  isHeld = false;      // a finger or a button is down
  #goal = null;        // on the way to what was asked, as { east, latitude, height }
  #flight = null;      // or on a way of its own
  #rested = Infinity;  // seconds since it was last steered

  get isWhole() { return this.height === WHOLE; }
  get isFlying() { return !!this.#flight; }
  get isMoving() { return !!(this.#goal || this.#flight); }
  /** How much of its usual turning the globe does. Closer in it is slower, and so crosses the screen as fast as the whole globe does. */
  get turning() { return this.isHeld || this.isMoving ? 0 : ease((this.#rested - REST) / GATHER) * (this.height / WHOLE); }
  view(turned) { return { longitude: turned + this.east, latitude: this.latitude, height: this.height, lift: this.lift, aside: this.aside, opacity: this.opacity }; }
  /** Stands at a view, with the globe turned this far by itself. */
  stand(view, turned) {
    Object.assign(this, { east: around(view.longitude - turned), latitude: view.latitude, height: view.height, lift: view.lift ?? 0, aside: view.aside ?? 0, opacity: view.opacity });
  }

  /** Turns by degrees, and comes closer by a factor. At once for what is dragged. */
  steer({ east = 0, north = 0, closer = 1 }, floor, isAtOnce = false) {
    this.#flight = null;
    this.opacity = 1;
    this.#rested = 0;
    const from = this.#goal ?? this;
    const goal = { east: from.east + east, latitude: clamp(from.latitude + north, -90, 90), height: clamp(from.height / closer, floor, WHOLE) };
    if (!isAtOnce && !this.isCalm) return void (this.#goal = goal);
    Object.assign(this, goal);
    this.#goal = null;
  }

  /** Glides to a view, or to one that moves: to() gives it. As a cut it fades out and in again there. */
  fly(from, to, least = 2, isCut = this.isCalm) {
    this.#goal = null;
    this.#flight = { from, to, isCut, time: 0, length: isCut ? 1 : seconds(from, to(), least) };
  }

  /** Where it is after so many seconds. turned is the longitude of the turning globe. */
  advance(elapsed, turned, floor) {
    this.#rested = this.isHeld ? 0 : this.#rested + elapsed;
    if (this.#flight) {
      this.#rested = 0;
      const { from, to, isCut, length } = this.#flight, t = (this.#flight.time += elapsed) / length;
      this.stand(between(from, to(), t, isCut), turned);
      if (t >= 1) this.#flight = null;
    } else if (this.#goal) {
      const goal = this.#goal, left = Math.exp(-FOLLOW * elapsed);
      goal.height = Math.max(goal.height, floor);
      const isThere = Math.abs(Math.log(goal.height / this.height)) < 5e-4 && Math.hypot(goal.east - this.east, goal.latitude - this.latitude) < 5e-4 * this.height;
      if (isThere) this.#goal = null;
      for (const key of ["east", "latitude"]) this[key] = isThere ? goal[key] : goal[key] + left * (this[key] - goal[key]);
      this.height = isThere ? goal.height : goal.height * (this.height / goal.height) ** left;
    } else this.height = Math.max(this.height, floor);   // the window changed
  }
}
