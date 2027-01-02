// Where the tour goes, worked out from the fields themselves as they come in. The README says the rule in words.
import { strongest } from "./broad.js";
import { between, heightOf, seconds } from "./camera.js";

export const PACE = 3;     // seconds for each field. Closer in, the weather then crosses the screen about as fast as on the whole globe
export const READ = 4;     // fields of a day that decide its place: as many as are always here by the time it begins
const KEEP = 0.9;          // it stays where it is while the mean there is at least this much of the greatest
const GLIDE = 4;           // seconds, at least
const DAY = 86_400_000;
const LIFT = 0.08;         // of the screen's height, by which the place is above the middle, clear of the date
// The Earth's disc is this much of the shorter side in radius, more and less by PUSH, while the view sways by SWAY degrees. Once in about ROUND fields.
const SIZE = 0.74, PUSH = 0.12, SWAY = 5, ROUND = 16;

/** The positions where the days begin. Days are those of UTC, and one that is not whole goes with the day beside it. */
export function days(slots) {
  const starts = slots.flatMap((slot, i) => (i === 0 || Math.floor(slot.time / DAY) !== Math.floor(slots[i - 1].time / DAY) ? [i] : []));
  if (starts.length > 1 && starts[1] < 8) starts.splice(1, 1);
  if (starts.length > 1 && slots.length - starts.at(-1) < 8) starts.pop();
  return starts;
}

/** One way through the loop. It only needs the fields that are here anyway. */
export class Tour {
  #starts; #first; #before = -1; #now = null; #next = null;

  constructor(slots, position) {
    this.slots = slots;
    this.#starts = days(slots);
    this.#first = Math.round(position);
  }

  /** Where the stretch with one place began. The first goes from where the tour starts, and on through the next day if little is left of its own. */
  #start(position, first = this.#first) {
    const at = this.#starts.findLast((start) => start <= position) ?? 0;
    return first && at < first + READ ? first : at;
  }
  /** The place for a stretch, or nothing yet. Where it has no fields the tour stays. */
  #choose(start, held) {
    const read = this.slots.slice(start, start + READ);
    if (read.some((slot) => slot.state !== "gone" && !slot.broad)) return null;
    const found = strongest(read.filter((slot) => slot.state !== "gone").map((slot) => slot.broad));
    if (!found || (held && found.near(held) >= KEEP * found.mean)) return { start, place: held };
    return { start, place: { latitude: found.latitude, longitude: found.longitude } };
  }
  /** Follows the loop. The start of the loop takes the greatest whatever was before, so each time round is the same. */
  follow(position) {
    if (position < this.#before - 1) this.#first = 0;
    this.#before = position;
    const start = this.#start(position);
    if (!this.#now) {
      const first = this.#choose(start, null);
      if (first) this.#now = { ...first, from: null };
    } else if (this.#now.start !== start) {
      const next = this.#next?.start === start ? this.#next : this.#choose(start, start ? this.#now.place : null);
      if (next) this.#now = { ...next, place: next.place ?? this.#now.place, from: this.#now.place };
    } else {
      const ahead = this.#starts.find((other) => other > position && this.#start(other) === other) ?? 0;
      if (this.#next?.start !== ahead) this.#next = this.#choose(ahead, ahead ? this.#now.place : null);
    }
  }
  /** Whether the loop has to wait before the interval from field i, because its place is not known yet. */
  holds(i) {
    const start = this.#start(i, i < this.#before - 1 ? 0 : this.#first);   // the loop may be about to begin again
    return start === i && this.#now?.start !== i && this.#next?.start !== i;
  }

  /** The view at a position. radius is that of the whole globe. Null before the first place is known. */
  view(position, { radius, width, height }, isCalm) {
    const { place, from, start } = this.#now ?? {};
    if (!place) return null;
    const length = Math.max(this.slots.length - 1, 1), phase = isCalm ? 0 : (2 * Math.PI * Math.max(Math.round(length / ROUND), 1) * position) / length;
    const tall = heightOf(SIZE * (1 + PUSH * Math.sin(phase)) * Math.min(width, height), radius);
    const over = (place) => ({ latitude: place.latitude, longitude: place.longitude + (isCalm ? 0 : SWAY * Math.cos(phase)), height: tall, lift: LIFT, opacity: 1 });
    if (!from) return over(place);
    const time = Math.max(position - start, 0) * PACE, [a, b] = [over(from), over(place)], way = isCalm ? 1 : seconds(a, b, GLIDE);
    // A place that stays needs no glide.
    return time < way && from !== place ? between(a, b, time / way, isCalm) : b;
  }
}
