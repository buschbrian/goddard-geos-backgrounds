// Where the loop is and which two fields it is between. Speed and turn are those of Engine.advance. Positions count fields from the first.
const WINDOW = 239;   // steps in the app's 30 days, which are one turn of the globe
export const SECONDS_PER_FIELD = 1;   // the app's usual speed, 8 seconds a day

export class Clock {
  slots = [];
  reel = null;   // knows which frames can be drawn
  position = 0;
  turned = null;   // turns of the globe, going on where the loop starts again
  paused = false;
  turning = 1;   // how much of its usual turning the globe does
  pace = SECONDS_PER_FIELD;

  /** Takes another layer's fields, on the one nearest to this time. */
  take(slots, reel, time) {
    const last = Math.max(slots.length - 1, 0), at = slots.length && Number.isFinite(time) ? (time - slots[0].time) / (slots[1]?.time - slots[0].time || 1) : 0;
    [this.slots, this.reel] = [slots, reel];
    this.position = Math.round(Math.min(Math.max(at, 0), last));
    if (slots.length) this.turned ??= this.position / WINDOW;
  }
  /** Goes to the field nearest to a time. */
  seek(time) {
    const { slots } = this;
    if (slots.length && Number.isFinite(time)) this.position = slots.reduce((best, slot, i) => (Math.abs(slot.time - time) < Math.abs(slots[best].time - time) ? i : best), 0);
  }
  get time() {
    const a = this.slots[this.index];
    return a ? a.time + this.mix * ((this.slots[this.index + 1]?.time ?? a.time) - a.time) : NaN;
  }
  get index() { return Math.min(Math.floor(this.position), Math.max(this.slots.length - 2, 0)); }
  /** The slot nearest in time. */
  get nearest() { return this.mix < 0.5 ? this.index : this.index + 1; }
  get mix() { return this.position - this.index; }
  get longitude() { return -150 - 360 * (this.turned % 1); }

  /** Stops on the nearest field, so that a still globe is exactly the field its date names, never a blend of two. */
  stop() {
    this.paused = true;
    this.position = Math.min(Math.round(this.position), Math.max(this.slots.length - 1, 0));
  }

  /** Moves on and says what to draw: fields a and b and the blend between them, always at full strength, and the field nearest in time, which the date is of.
   *  Without one of the two, or the movement between them, the nearest is held if it is here. Otherwise there is nothing to draw: it is missing, or still loading. */
  advance(seconds) {
    const n = this.slots.length, elapsed = seconds > 0.25 ? 1 / 60 : Math.max(seconds, 0);
    const is = (i, state) => this.slots[i]?.state === state;
    let waits = false;
    if (!this.paused && n > 1) {
      this.turned += (this.turning * elapsed) / SECONDS_PER_FIELD / WINDOW;
      // Holds at a field until the frames after it can be drawn.
      const i = this.index, to = this.position + elapsed / this.pace, end = i + 1 - 1e-6;
      waits = !this.reel.passes(i) || (to > end && !this.reel.passes((i + 1) % (n - 1)));
      if (this.reel.passes(i)) this.position = waits ? Math.max(this.position, end) : to;
      // The last field and the first are days apart, so the loop starts again with a cut, never a blend.
      if (this.position >= n - 1) this.position = Math.min(this.position - (n - 1), 0.5);
    }
    const i = this.index, mix = this.mix, near = mix < 0.5 ? i : i + 1, nearest = this.slots[near];
    const pair = this.reel?.joins(i) ? [i, i + 1, mix] : is(near, "here") ? [near, near, 0] : null;
    return { pair, time: nearest?.time, state: nearest?.state, waits: waits || nearest?.state === "waiting" };
  }
}
