// The fields of one layer and the movement between them, only those near the moment on screen: the same as the app keeps open.
const NEAR = [0, 1, -1, 2, 3, 4, 5];   // fields from the one just passed, in the order they are needed
const AT_ONCE = 2;

/** Asks the worker, which answers in its own time. */
export class Core {
  #worker = new Worker(new URL("worker.js", import.meta.url), { type: "module" });
  #asked = new Map();
  #count = 0;

  constructor(onFailure) {
    this.#worker.onerror = () => onFailure();
    this.#worker.onmessage = ({ data: { id, bytes, error } }) => {
      if (error) onFailure();
      this.#asked.get(id)(bytes ?? null);
      this.#asked.delete(id);
    };
  }
  ask(job, about) {
    return new Promise((answer) => {
      this.#asked.set(++this.#count, answer);
      this.#worker.postMessage({ id: this.#count, job, ...about });
    });
  }
  forget(urls) { if (urls.length) this.#worker.postMessage({ forget: urls }); }
}

export class Reel {
  #loading = 0;
  #near = [];
  #isClosed = false;

  /** Slots are those of fields.js. Each gets its texture, and the movement from it to the next one. */
  constructor(slots, { core, globe, layer, folder, onChange }) {
    Object.assign(this, { slots, core, globe, layer, onChange });
    for (const slot of slots) slot.url = new URL(folder + slot.file, document.baseURI).href;
  }

  /** Lets go of what is behind, and fetches what is ahead, the start of the loop after its end. */
  move(index) {
    if (this.#isClosed) return;
    const n = this.slots.length, near = new Set(NEAR.map((k) => index + k).filter((i) => i >= 0).map((i) => i % n));
    const left = this.#near.filter((i) => !near.has(i));
    this.#near = [...near];
    this.#free(left);
    for (const i of near) {
      if (this.#loading >= AT_ONCE) break;
      if (this.slots[i].state === "waiting" && !this.slots[i].isAsked) this.#load(i);
    }
    for (const i of near) this.#join(i);
  }

  #free(indices) {
    for (const slot of indices.map((i) => this.slots[i])) {
      slot.texture?.destroy();
      slot.motion?.destroy();
      [slot.texture, slot.motion, slot.joined, slot.broad] = [null, null, null, null];
      // One that failed is asked for again when the loop comes round.
      if (!slot.isAbsent) slot.state = "waiting";
    }
    this.core.forget(indices.map((i) => this.slots[i].url));
  }

  async #load(i) {
    const slot = this.slots[i];
    slot.isAsked = true;
    ++this.#loading;
    const bytes = await this.core.ask("field", { url: slot.url, layer: this.layer });
    slot.isAsked = false;
    --this.#loading;
    if (this.#isClosed || !this.#near.includes(i)) this.core.forget([slot.url]);
    else if (bytes) [slot.texture, slot.state] = [this.globe.upload(bytes), "here"];
    else slot.state = "gone";
    if (!this.#isClosed) this.onChange();
    if (slot.state !== "here") return;
    const { texture } = slot, means = await this.core.ask("around", { url: slot.url });
    if (this.#isClosed || !means || slot.texture !== texture) return;
    slot.broad = new Float64Array(means.buffer);
    this.onChange();
  }

  /** The movement from a field to the next. Never from the last to the first, or across one that is missing. */
  async #join(i) {
    const [a, b] = [this.slots[i], this.slots[i + 1]];
    if (a.joined || a.state !== "here" || b?.state !== "here") return;
    const joined = (a.joined = {});
    const bytes = await this.core.ask("movement", { from: a.url, to: b.url, layer: this.layer });
    if (this.#isClosed || a.joined !== joined) return;
    if (bytes) a.motion = this.globe.uploadMotion(bytes);
    else this.#free([i, i + 1]);   // the worker no longer has them, so they are read again
    this.onChange();
  }

  /** Whether the frames from field i to the next can be drawn: both are here, with the movement across them and across the intervals on
   *  both sides, which bend the path. Like the app, the page never starts an interval without it: what is shown would jump when it came. */
  joins(i) {
    const at = (k) => this.slots[k], isKnown = (k) => !!at(k).motion;
    return at(i)?.state === "here" && at(i + 1)?.state === "here" && isKnown(i)
      && (i === 0 || at(i - 1).state === "gone" || isKnown(i - 1)) && (i + 2 >= this.slots.length || at(i + 2).state === "gone" || isKnown(i + 1));
  }
  /** Whether the loop can go on across this interval: drawn, or held and then bare where a field is missing. */
  passes(i) {
    if (this.tour?.holds(i)) return false;
    const states = [this.slots[i].state, this.slots[i + 1].state];
    return !states.includes("waiting") && (states.includes("gone") || this.joins(i));
  }

  /** What the globe needs for a moment of the clock. */
  textures([i, j]) {
    const across = i === j ? null : this.slots[i].motion;
    return { a: this.slots[i].texture, b: this.slots[j].texture, motion: across, before: (across && this.slots[i - 1]?.motion) ?? across, after: (across && this.slots[j].motion) ?? across };
  }

  /** The stored values of these cells in field i, as a Float32Array. Null unless the field is among those near the moment on screen. */
  async values(i, cells) {
    if (this.slots[i]?.state !== "here") return null;
    const bytes = await this.core.ask("values", { url: this.slots[i].url, cells });
    return bytes && new Float32Array(bytes.buffer);
  }

  get progress() {
    const near = this.#near.map((i) => this.slots[i]).filter((slot) => slot.state !== "gone");
    return `${near.filter((slot) => slot.state === "here").length} of ${near.length} fields`;
  }

  close() {
    this.#isClosed = true;
    this.#free(this.#near);
  }
}
