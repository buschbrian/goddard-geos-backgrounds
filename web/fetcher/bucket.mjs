// The layout of the bucket, version 1: data/v1/index.json, data/v1/<layer>/index.json, data/v1/<layer>/<time>.f16z and data/v1/<layer>/places.bin.
import { mkdir, readFile, readdir, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { FIELD, HEADER, isValid, pack, shortest, stats } from "./core.mjs";
import { LAYERS, nameOf, oldestFor, timeOf } from "./layers.mjs";
import { AGENT } from "./nasa.mjs";
import { merge, open as openPlaces, sample } from "./places.mjs";

const ROOT = "data/v1", HOUR = 3_600_000;
const indexOf = (name) => `${ROOT}/${name}/index.json`, placesOf = (name) => `${ROOT}/${name}/places.bin`;
const seconds = (time) => new Date(time).toISOString().replace(/\.\d+Z$/, "Z");

/** A file of the bucket, or null if it is not there. Anything else that goes wrong is an error: a bucket that cannot be read is not an empty one. */
export async function readBytes(bucket, path) {
  if (/^https?:\/\//.test(bucket)) {
    const reply = await fetch(`${bucket.replace(/\/*$/, "/")}${path}`, { headers: { "User-Agent": AGENT }, redirect: "error", signal: AbortSignal.timeout(30_000) });
    if (reply.status === 404) return null;
    if (reply.status !== 200) throw new Error(`The bucket answered ${reply.status} for ${path}`);
    return new Uint8Array(await reply.arrayBuffer());
  }
  try { return await readFile(join(bucket, path)); } catch (error) {
    if (error.code === "ENOENT") return null;
    throw error;
  }
}
async function readJSON(bucket, path) {
  const bytes = await readBytes(bucket, path);
  if (!bytes) return null;
  try { return JSON.parse(new TextDecoder().decode(bytes)); } catch { throw new Error(`${path} in the bucket is not JSON`); }
}

/** What the program may build on. An index that it did not write itself, or that is damaged, stops the run before anything is asked. */
function check(name, index, now) {
  const layer = LAYERS[name], wrong = (what) => { throw new Error(`${indexOf(name)} in the bucket is not as expected: ${what}`); };
  if (index?.version !== 1 || index.layer !== name || !Array.isArray(index.fields)) wrong("its version, layer or fields");
  if (index.level !== layer.level) wrong("its level");
  let last = -Infinity;
  for (const field of index.fields) {
    const time = timeOf(field?.time, layer);
    if (!(time > last && time <= now)) wrong("the times of its fields");
    if (!(Number.isInteger(field.bytes) && field.bytes > HEADER && field.bytes < FIELD)) wrong(`the size of ${field.time}`);
    if (!["mean", "max", "maxLatitude", "maxLongitude", "shareAbove"].every((key) => Number.isFinite(field[key]))) wrong(`the numbers of ${field.time}`);
    last = time;
  }
  const refused = index.refused ?? [];
  if (!Array.isArray(refused) || !refused.every((r) => Number.isFinite(timeOf(r?.time, layer)) && r.count > 0 && Number.isFinite(Date.parse(r.again)))) wrong("what was refused");
}

/** The bucket as its indexes have it, and what a run changes in it, written to a folder laid out the same way. */
export class Bucket {
  #layers = new Map();   // name: { fields: Map(time, entry), refused: Map(time, { count, again }), places, samples: Map(time, values), isChanged }
  #listed = [];

  /** bucket is an address or a folder that holds data/v1. Without one, or with isNew and no index there, it starts with nothing. */
  static async open(bucket, out, { isNew = false, now }) {
    const made = new Bucket();
    [made.out, made.now] = [out, now];
    await mkdir(out, { recursive: true });
    if ((await readdir(out)).length) throw new Error(`The output folder is not empty: ${out}`);
    const top = bucket === undefined ? null : await readJSON(bucket, `${ROOT}/index.json`);
    if (bucket !== undefined && !top && !isNew) throw new Error("The bucket has no index. If it really is empty, say so with --new");
    if (top && (top.version !== 1 || !Array.isArray(top.layers) || !top.layers.every((name) => Object.hasOwn(LAYERS, name)))) throw new Error("The bucket's first index is not as expected");
    made.#listed = top?.layers ?? [];
    for (const name of Object.keys(LAYERS)) {
      const index = bucket === undefined ? null : await readJSON(bucket, indexOf(name));
      if (!index && made.#listed.includes(name)) throw new Error(`The bucket lists ${name} and has no index for it`);
      if (index) check(name, index, now);
      const places = index ? await readBytes(bucket, placesOf(name)) : null;
      made.#layers.set(name, {
        fields: new Map((index?.fields ?? []).map((field) => [timeOf(field.time, LAYERS[name]), field])),
        refused: new Map((index?.refused ?? []).map(({ time, count, again }) => [timeOf(time, LAYERS[name]), { count, again: Date.parse(again) }])),
        places: places && openPlaces(places, `${placesOf(name)} in the bucket`),
        samples: new Map(),
        isChanged: false,
      });
    }
    return made;
  }

  has(name, time) { return this.#layers.get(name).fields.has(time); }
  refusal(name, time) { return this.#layers.get(name).refused.get(time); }
  newest(name) { return Math.max(...this.#layers.get(name).fields.keys()); }

  async #write(path, data) {
    const file = join(this.out, path);
    await mkdir(dirname(file), { recursive: true });
    await writeFile(file, data, { flag: "wx" });
  }

  /** Checks, packs and writes one exact field, and lists it with its values at the cities. */
  async keep(name, time, field) {
    const layer = LAYERS[name], mine = this.#layers.get(name);
    if (mine.fields.has(time)) throw new Error(`${name} ${nameOf(time)} is there already`);
    if (!isValid(layer, field)) throw new Error(`${name} ${nameOf(time)} has a value that the model cannot give`);
    const packed = pack(field), numbers = Object.entries(stats(layer, field)).map(([key, value]) => [key, shortest(value)]);
    await this.#write(`${ROOT}/${name}/${nameOf(time)}.f16z`, packed);
    mine.fields.set(time, { time: nameOf(time), bytes: packed.length, ...Object.fromEntries(numbers) });
    mine.samples.set(time, sample(field));
    mine.refused.delete(time);
    mine.isChanged = true;
  }

  /** Remembers a field that NASA has no good copy of, so that the next runs ask for others first. Twice it may be asked again at once, then after 1, 2, 4 hours and so on, to a day: as the app does. */
  refuse(name, time) {
    const mine = this.#layers.get(name), count = (mine.refused.get(time)?.count ?? 0) + 1;
    mine.refused.set(time, { count, again: this.now + (count < 3 ? 0 : HOUR * Math.min(2 ** Math.min(count - 3, 5), 24)) });
    mine.isChanged = true;
  }

  /** Writes the cities' values and the indexes that changed, the first one last, and the list of files to delete. The 30 days end at the newest field that is here. */
  async finish() {
    const gone = [], updated = seconds(this.now);
    for (const [name, mine] of this.#layers) {
      if (!mine.isChanged) continue;
      const oldest = oldestFor(this.newest(name));
      for (const time of mine.fields.keys()) if (time < oldest) { mine.fields.delete(time); gone.push(`${ROOT}/${name}/${nameOf(time)}.f16z`); }
      for (const time of mine.refused.keys()) if (time < oldest) mine.refused.delete(time);
      const fields = [...mine.fields].sort(([a], [b]) => a - b).map(([, entry]) => entry);
      const refused = [...mine.refused].sort(([a], [b]) => a - b).map(([time, { count, again }]) => ({ time: nameOf(time), count, again: seconds(again) }));
      const words = [`"version": 1`, `"layer": ${JSON.stringify(name)}`, `"updated": "${updated}"`, `"level": ${LAYERS[name].level}`, `"fields": ${rows(fields)}`];
      if (refused.length) words.push(`"refused": ${rows(refused)}`);
      if (mine.samples.size) await this.#write(placesOf(name), merge(mine.places, mine.samples, oldest));
      await this.#write(indexOf(name), `{\n  ${words.join(",\n  ")}\n}\n`);
    }
    const layers = [...this.#layers].filter(([, mine]) => mine.fields.size).map(([name]) => name);
    const isChanged = [...this.#layers.values()].some((mine) => mine.isChanged) || layers.join() !== this.#listed.join();
    if (isChanged) await this.#write(`${ROOT}/index.json`, `${JSON.stringify({ version: 1, updated, layers })}\n`);
    if (gone.length) await this.#write("delete.txt", `${gone.join("\n")}\n`);
    return { isChanged, gone };
  }
}

const rows = (list) => (list.length ? `[\n    ${list.map((one) => JSON.stringify(one)).join(",\n    ")}\n  ]` : "[]");
