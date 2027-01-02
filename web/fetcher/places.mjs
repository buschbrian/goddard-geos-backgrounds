// The cities' values for data/v1/<layer>/places.bin. Its layout is in web/js/places/file.js, which the page reads it with.
import { readFileSync } from "node:fs";
import { readCities } from "../js/places/cities.js";
import { indexOf } from "../js/places/cell.js";
import { UNKNOWN, hourOf, read, write } from "../js/places/file.js";

export const CITIES = readCities(readFileSync(new URL("../resources/cities.txt", import.meta.url), "utf8")).most;
const CELLS = CITIES.map(indexOf);

/** The bits of a field's value at each city. */
export function sample(field) {
  const view = new DataView(field.buffer, field.byteOffset, field.byteLength);
  return Uint16Array.from(CELLS, (i) => view.getUint16(i * 2, true));
}

/** A file from the bucket. One that is damaged or for another list stops the run, because writing over it would lose its 30 days. */
export function open(bytes, name) {
  try { return read(bytes, CITIES); } catch (error) { throw new Error(`${name} is not as expected: ${error.message}`); }
}

/** The new file: what an older one had and these samples, a Map(time, bits), from the oldest time on. A city that the older one does not have yet is unknown there. */
export function merge(old, samples, oldest) {
  const rows = new Map((old?.rows ?? []).map(([hour, bits]) => {
    const all = new Uint16Array(CITIES.length).fill(UNKNOWN);
    all.set(bits);
    return [hour, all];
  }));
  for (const [time, bits] of samples) rows.set(hourOf(time), bits);
  return write(CITIES, [...rows].filter(([hour]) => hour >= hourOf(oldest)).sort(([a], [b]) => a - b));
}
