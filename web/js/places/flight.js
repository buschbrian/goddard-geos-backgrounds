// A visit to one city, as Flight.swift has it: the view glides there, stays, and eases back to wherever the turning globe is by then.
// The app enlarges the picture 3.5 times. Here the camera comes down until the ground is as large.
import { WHOLE, around, ease } from "../camera.js";

/** Seconds each way, and there. With Reduce Motion the globe fades out and in again at the other place instead. */
export const WAY = 4, STAY = 20, CUT = 1;
export const CLOSEST = WHOLE / 3.5;   // the height, in Earth radii
const clamp = (x) => Math.min(Math.max(x, 0), 1);

export class Flight {
  next = null;          // chosen on the way, for when the globe is whole again
  isReturning = false;
  // Seconds since this way began, where it began from 0 to 1, and the rate there. A flight turned around slows down first.
  #time = 0; #start = 0; #rate; #turn = null; #length;

  /** from: { east, latitude, height }, where it sets out. east is counted from the turning globe. usual is the latitude it comes back to. */
  constructor(place, { from, usual, isCut = false }) {
    Object.assign(this, { place, from, usual, isCut });
    this.#length = isCut ? CUT : WAY;
    this.#rate = 1 / this.#length;
  }

  get #goal() { return (this.isReturning ? -1 : 1) / this.#length; }
  /** Seconds to change from one rate to the other. */
  get #bend() { return Math.abs(this.#goal - this.#rate) * this.#length ** 2 * 0.075; }
  /** How much of the way there, in time. */
  get along() {
    const t = Math.max(this.#time, 0), bend = this.#bend, eased = t < bend ? t - (t * t) / (2 * bend) : bend / 2;
    return clamp(this.#start + this.#goal * t + (this.#rate - this.#goal) * eased);
  }
  get isOver() { return this.isReturning && this.along === 0; }

  turnAround() {
    const now = this.along, bend = this.#bend, pace = this.#time < bend ? this.#rate + ((this.#goal - this.#rate) * Math.max(this.#time, 0)) / bend : this.#goal;
    this.isReturning = !this.isReturning;
    // At either end the view stands still whatever the rate. From there it takes the short way anew, and back from a city always to the whole globe.
    const stands = now === 0 || now === 1;
    [this.#start, this.#rate, this.#time] = [now, stands ? this.#goal : pace, 0];
    if (stands) this.#turn = null;
    if (now === 1) this.from = { east: this.from.east, latitude: this.usual, height: WHOLE };
  }

  /** turned is the longitude of the turning globe. Gives the view to draw. */
  advance(elapsed, turned) {
    this.#time += elapsed;
    const late = this.#time - (1 - this.#start - ((this.#rate - this.#goal) * this.#bend) / 2) / this.#goal - STAY;
    if (!this.isReturning && late > 0) {
      this.turnAround();
      this.#time = late;
    }
    // Followed from frame to frame, because the globe may turn past the far side of the city on the way.
    const { place, from, share, isCut } = this, before = this.#turn ?? 0, longitude = turned + from.east;
    this.#turn = before + around(place.longitude - longitude - before);
    const closer = isCut ? share : ease((this.along - 0.25) / 0.75);
    return {
      longitude: longitude + share * this.#turn, latitude: from.latitude * (1 - share) + place.latitude * share,
      height: closer === 0 ? from.height : closer === 1 ? CLOSEST : from.height * (CLOSEST / from.height) ** closer, lift: 0, opacity: isCut ? ease(Math.abs(2 * this.along - 1)) : 1,
    };
  }

  /** Most of the turn is done before the globe is close, so that little rushes by. */
  get share() { return this.isCut ? (this.along < 0.5 ? 0 : 1) : ease(this.along / 0.8); }
  /** What the names are told: too fast to read, all go but the city's own, which shows once it is near the middle. */
  get visit() {
    const { place, along, share, isReturning } = this;
    return { place, share, isLeaving: isReturning, isMoving: along > 0.05 && along < 0.95, showsPlace: !isReturning && share > 0.9 };
  }
}
