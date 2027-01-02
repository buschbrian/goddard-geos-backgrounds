// Brings the bucket of the browser version up to date with NASA's GEOS-FP fields, as a folder to copy there. See "The fetcher" in web/README.md.
import { open, readdir } from "node:fs/promises";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { Bucket, readBytes } from "./bucket.mjs";
import { FIELD, isValid, unpack } from "./core.mjs";
import { FILE, ask, fromApp, refresh, write } from "./events.mjs";
import { LAYERS, STEP, nameOf, oldestFor, timeOf } from "./layers.mjs";
import { Failure, Nasa, NotYet, Server } from "./nasa.mjs";

/** What the program ends with when it stopped early: nothing is wrong with what it wrote, and the next run goes on from there. */
export const AGAIN = 75;
/** Analyses come in sets of two fields, so two that are not there yet say that the rest of a set may not be either. */
const NOT_YET = 2;

/** Asks NASA for what the bucket does not list. True if nothing is left for now but what the cap or the time limit left out. */
export async function fromNASA(server, bucket, { cap, now, say }) {
  const nasa = new Nasa(server, now), asked = {}, notYet = {}, later = [];
  let isWhole = true;

  /** False if the layer is to be left for this run. */
  async function take(name, time, catalog) {
    if (asked[name] >= cap || notYet[name] >= NOT_YET || server.isOver) return false;
    ++asked[name];
    let field;
    try { field = await nasa.field(LAYERS[name], time, catalog); } catch (error) {
      if (!(error instanceof NotYet) && !(error instanceof Failure)) throw error;
      // A busy server says nothing about the field.
      if (!error.isBusy) bucket.refuse(name, time);
      say(`${name} ${nameOf(time)}: ${error.message}`);
      if (error instanceof Failure) throw error;
      ++notYet[name];
      return true;
    }
    await bucket.keep(name, time, field);
    say(`${name} ${nameOf(time)}: kept`);
    return true;
  }

  // Another layer comes first in each hour, so that one that always fails does not keep the others waiting for good.
  const names = Object.keys(LAYERS), turn = Math.floor(now / 3_600_000) % names.length;
  try {
    for (const name of [...names.slice(turn), ...names.slice(0, turn)]) {
      if (server.isOver) break;
      [asked[name], notYet[name]] = [0, 0];
      let catalog;
      try { catalog = await nasa.catalog(LAYERS[name]); } catch (error) {
        say(`${name}: ${error.message}`);
        if (!(error instanceof NotYet)) throw error;
        isWhole = false;
        continue;
      }
      // NASA's catalog can step back, as its servers do not all change at once. The days that are here stay.
      const oldest = Math.max(oldestFor(Math.max(catalog.newest, bucket.newest(name))), catalog.first), missing = [];
      // The newest first: a visitor then sees the latest days, without gaps, from the first run on.
      for (let time = catalog.newest; time >= oldest; time -= STEP) if (!bucket.has(name, time)) missing.push(time);
      say(`${name}: NASA has it to ${nameOf(catalog.newest)}, and ${missing.length} of the 30 days are missing here`);
      for (const time of missing.filter((time) => bucket.refusal(name, time))) later.push({ name, time, catalog, again: bucket.refusal(name, time).again });
      for (const time of missing.filter((time) => !bucket.refusal(name, time))) if (!await take(name, time, catalog)) break;
    }
    // What was refused before comes after everything else, the longest left alone first.
    for (const { name, time, catalog, again } of later.sort((a, b) => a.again - b.again)) if (again <= now) await take(name, time, catalog);
  } catch (error) {
    if (!(error instanceof Failure)) throw error;
    say("Nothing more is asked in this run");
    isWhole = false;
  }
  return isWhole;
}

/** The field in a file of the app's, or null if it is not whole and sound. */
async function readField(file, layer) {
  const handle = await open(file, "r");
  try {
    const { size } = await handle.stat(), isPacked = file.endsWith("z");
    if (isPacked ? size >= FIELD : size !== FIELD) return null;
    const data = await handle.readFile(), field = isPacked ? unpack(data) : data;
    return field && isValid(layer, field) ? field : null;
  } finally { await handle.close(); }
}

/** Takes the fields of a folder laid out like the app's own, which is only read. Returns how many files it refused. */
export async function fromFolder(folder, bucket, { now, say }) {
  let refused = 0, found = 0;
  for (const [name, layer] of Object.entries(LAYERS)) {
    const files = await readdir(join(folder, layer.folder)).catch((error) => { if (error.code === "ENOENT") return null; throw error; });
    if (!files) continue;
    ++found;
    // A forecast is in a folder inside this one, and is never taken. Of two files for one time the compressed one is read first, as in the app.
    const times = new Map();
    for (const file of files.sort().reverse()) {
      const m = /^(\d{8}_\d{4})\.f16z?$/.exec(file), time = m ? timeOf(m[1], layer) : NaN;
      if (time <= now) times.set(time, [...(times.get(time) ?? []), file]);
    }
    let newest = bucket.newest(name), kept = 0;
    for (const time of [...times.keys()].sort((a, b) => b - a)) {
      if (time < oldestFor(newest)) break;
      if (bucket.has(name, time)) continue;
      let field = null;
      for (const file of times.get(time)) {
        field = await readField(join(folder, layer.folder, file), layer);
        if (field) break;
        ++refused;
        say(`${name} ${file}: refused, because it is damaged or has a value that the model cannot give`);
      }
      if (!field) continue;
      await bucket.keep(name, time, field);
      newest = Math.max(newest, time);
      ++kept;
    }
    say(`${name}: ${kept} fields`);
  }
  if (!found) throw new Error(`No folder of a layer in ${folder}`);
  return refused;
}

const USAGE = `node web/fetcher/fetch.mjs --out FOLDER --server ADDRESS --bucket PLACE [--new] [--cap 24] [--pause 2] [--minutes 40] [--events ADDRESS]
node web/fetcher/fetch.mjs --out FOLDER --from FOLDER [--bucket PLACE [--new]] [--events-from FILE]`;

async function main() {
  const { values } = parseArgs({ options: {
    out: { type: "string" }, server: { type: "string" }, bucket: { type: "string" }, from: { type: "string" }, new: { type: "boolean", default: false },
    cap: { type: "string", default: "24" }, pause: { type: "string", default: "2" }, minutes: { type: "string", default: "40" },
    events: { type: "string" }, "events-from": { type: "string" },
  } });
  const [cap, pause, minutes] = [values.cap, values.pause, values.minutes].map((text) => (/^\d+(\.\d+)?$/.test(text) ? Number(text) : NaN));
  if (!values.out || !values.server === !values.from || (values.server && !values.bucket) || [values.server, values.events].some((address) => address && !/^https?:\/\//.test(address)) || (values.events && !values.server) || (values["events-from"] && !values.from)
    || !(Number.isInteger(cap) && cap > 0) || !(pause >= 0) || !(minutes > 0)) throw new Error(`Usage:\n${USAGE}`);
  const now = Date.now(), say = (words) => console.log(words);
  const bucket = await Bucket.open(values.bucket, values.out, { isNew: values.new, now });
  let isWhole = true;
  if (values.from) {
    const refused = await fromFolder(values.from, bucket, { now, say });
    if (refused) console.error(`${refused} files were refused and are not in the output`);
  } else {
    const server = new Server(values.server, { pause, until: performance.now() + minutes * 60_000 });
    isWhole = await fromNASA(server, bucket, { cap, now, say });
    say(`${server.requests} requests`);
  }
  if (values["events-from"]) say(`events: ${(await fromApp(values["events-from"], values.out)).length} kept`);
  if (values.events) {
    // Whatever becomes of it, the fields are published.
    const old = await readBytes(values.bucket, FILE).catch(() => null), list = await refresh(() => ask(values.events), old && new TextDecoder().decode(old), { now, say });
    if (list) await write(values.out, list);
  }
  const { isChanged, gone } = await bucket.finish();
  say(isChanged ? `Written to ${values.out}${gone.length ? `, with ${gone.length} files to delete` : ""}` : "Nothing new");
  return isWhole ? 0 : AGAIN;
}

if (import.meta.main ?? process.argv[1] === import.meta.filename) {
  try { process.exitCode = await main(); } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
