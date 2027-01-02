// Where the tour goes, worked out from the fields themselves as they come in. The README says the rule in words.
import { strongest } from "./broad.js";
import { apart, between, heightOf, seconds } from "./camera.js";

export const PACE = 3;     // seconds for each field. Closer in, the weather then crosses the screen about as fast as on the whole globe
export const READ = 4;     // fields of a day that decide its place: as many as are always here by the time it begins
export const KEEP = 0.9;         // it stays where it is while the mean there is at least this much of the greatest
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
  #starts; #first; #before = -1; #now = null; #next = null; #isCalm = false;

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
  /** The place for a stretch, with the means that chose it, or nothing yet. Where it has no fields the tour stays. */
  #choose(start, held) {
    const read = this.slots.slice(start, start + READ);
    if (read.some((slot) => slot.state !== "gone" && !slot.broad)) return null;
    const here = read.filter((slot) => slot.state !== "gone"), found = strongest(here.map((slot) => slot.broad));
    const about = { start, count: here.length, total: read.length };
    if (!found) return { ...about, place: held, mean: null, strongest: null };
    const { near, ...most } = found, mean = held ? near(held) : 0;
    if (held && mean >= KEEP * most.mean) return { ...about, place: held, mean, strongest: most };
    return { ...about, place: { latitude: most.latitude, longitude: most.longitude }, mean: most.mean, strongest: most };
  }
  /** Follows the loop. The start of the loop takes the greatest whatever was before, so each time round is the same. */
  follow(position) {
    if (position < this.#before - 1) this.#first = 0;
    this.#before = position;
    const start = this.#start(position);
    if (!this.#now) {
      const first = this.#choose(start, null);
      if (first) this.#now = { ...first, from: null, since: start };
    } else if (this.#now.start !== start) {
      const next = this.#next?.start === start ? this.#next : this.#choose(start, start ? this.#now.place : null);
      if (!next) return;
      // After a jump into the middle of a day the glide begins there, not at the day's start.
      this.#now = { ...next, place: next.place ?? this.#now.place, from: this.#now.place, since: position - start <= 1 ? start : position };
      this.#next = null;   // it was chosen from the place before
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

  /** Seconds for the way from the place before, or 0 where there is none. */
  #glide() {
    const { from, place } = this.#now ?? {};
    if (!from || from === place) return 0;
    return this.#isCalm ? 1 : seconds({ ...from, height: 1 }, { ...place, height: 1 }, GLIDE);
  }

  /** What the tour does where the loop is, for the words about it. Positions are those of slots.
   *  start: where the stretch with this place began, and with it the fields that chose it: count of total were here, or null while that is not known.
   *  place, and mean there. strongest: the greatest mean and its place. Both means are null without fields.
   *  stays: the place is the one before, because of the rule or because there were no fields.
   *  isDue: the place for the day shown is not known yet, and the view is still where it was.
   *  next: the next stretch. Its place and stays are null until they are known.
   *  day of days, where the next day begins, and whether this one has part of another with it. */
  get now() {
    const position = this.#before < 0 ? this.#first : this.#before, starts = this.#starts, due = this.#start(position);
    const { start = due, place = null, from = null, mean = null, strongest = null, count = null, since = 0 } = this.#now ?? {};
    const day = Math.max(starts.findLastIndex((at) => at <= position), 0), end = starts[day + 1] ?? this.slots.length;
    const date = (i) => Math.floor(this.slots[i].time / DAY), ahead = starts.find((at) => at > position && this.#start(at) === at) ?? 0;
    const next = this.#now && this.#next?.start === ahead ? { start: ahead, place: this.#next.place ?? place, stays: !this.#next.place || this.#next.place === place } : { start: ahead, place: null, stays: null };
    return {
      start, place, mean, strongest, count, total: Math.min(READ, this.slots.length - start), stays: !!place && from === place, next,
      isDue: !this.#now || start !== due, isGliding: !!from && apart(from, place) > 0 && Math.max(position - since, 0) * PACE < this.#glide(),
      day: day + 1, days: starts.length, nextDay: starts[day + 1] ?? 0, isJoined: date(starts[day]) !== date(end - 1),
      isLate: !!this.#now && !starts.includes(start), isCarried: starts.some((at) => at > start && at < start + READ),
    };
  }

  /** The view at a position. radius is that of the whole globe, and most the largest the disc may be. Null before the first place is known. */
  view(position, { radius, width, height, most = Infinity, lift = LIFT, aside = 0 }, isCalm) {
    const { place, from, since } = this.#now ?? {};
    this.#isCalm = !!isCalm;
    if (!place) return null;
    const length = Math.max(this.slots.length - 1, 1), phase = isCalm ? 0 : (2 * Math.PI * Math.max(Math.round(length / ROUND), 1) * position) / length;
    const tall = heightOf(Math.min(SIZE * (1 + PUSH * Math.sin(phase)) * Math.min(width, height), most), radius);
    const over = (place) => ({ latitude: place.latitude, longitude: place.longitude + (isCalm ? 0 : SWAY * Math.cos(phase)), height: tall, lift, aside, opacity: 1 });
    if (!from) return over(place);
    const time = Math.max(position - since, 0) * PACE, [a, b] = [over(from), over(place)], way = this.#glide();
    return time < way ? between(a, b, time / way, isCalm) : b;
  }
}
