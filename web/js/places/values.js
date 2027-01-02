// The model's values at the home, as HomeCache in HomeValues.swift: from places.bin where the home is in the cell of a listed city,
// and else from the fields near the time on screen, which are all that the page has of any other place.
import { timeOf } from "../fields.js";
import { indexOf } from "./cell.js";
import { read, valuesAt } from "./file.js";
import { NO_FILE, NO_LINE } from "./words.js";

export class HomeValues {
  #known = new Map();   // time: value, or null for a field that has none
  #asked = new Set();
  #turn = 0;
  home = null;
  /** For the chart: { name, fields: [{ time, value }] as in the layer's index, or null, words: why there is no line }. Null without a home. */
  series = null;

  /** load(layer) gives the bytes of a places.bin, or null. onChange is called when something has arrived. */
  constructor({ load, onChange }) { Object.assign(this, { load, onChange }); }

  /** Starts anew for another home, layer or list of fields. index is the layer's. */
  async match(home, layer, index, cities) {
    const turn = ++this.#turn;
    this.#known.clear();
    this.#asked.clear();
    this.home = home;
    this.series = home && { name: home.name, layer, fields: null, words: "" };
    if (!home || !index?.fields) return this.onChange();
    const bytes = await Promise.resolve(this.load(layer)).catch(() => null);
    if (turn !== this.#turn) return;
    let file = null;
    try { file = bytes && read(bytes, cities); } catch (error) { console.warn(`places.bin of ${layer}: ${error.message}`); }
    const times = index.fields.map((field) => timeOf(field.time)), values = file && valuesAt(file, cities, home, times);
    if (values) {
      values.forEach((value, i) => { if (value !== null) this.#known.set(times[i], value); });
      this.series = { name: home.name, layer, fields: index.fields.map(({ time }, i) => ({ time, value: values[i] })), words: "" };
    } else this.series = { ...this.series, words: file ? NO_LINE : NO_FILE };
    this.onChange();
  }

  /** The value at a time, or null while it is not known. */
  at(time) { return this.#known.get(time) ?? null; }

  /** Reads the home's cell in the field now on screen and the one after, where they are here and their values are not. */
  follow(reel, slots, i) {
    if (!this.home || !reel) return;
    for (const k of [i, i + 1]) {
      const slot = slots[k];
      if (slot?.state !== "here" || this.#known.has(slot.time) || this.#asked.has(slot.time)) continue;
      const turn = this.#turn, { time } = slot;
      this.#asked.add(time);
      reel.values(k, [indexOf(this.home)]).then((values) => {
        if (turn !== this.#turn) return;
        if (!values) return void this.#asked.delete(time);   // the field has left again
        this.#known.set(time, Number.isFinite(values[0]) ? values[0] : null);
        this.onChange();
      }, () => {});
    }
  }
}
