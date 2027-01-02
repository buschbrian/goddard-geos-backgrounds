// Reported storms and wildfires for the bucket, as data/v1/events.json, from a reply of NASA's Earth Observatory Natural Event Tracker (EONET):
// EventFeed in Events.swift. Change it there first.
import { mkdir, readFile, stat, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { parseArgs } from "node:util";
import { read, spans, point } from "../js/events/reports.js";
import { Failure, Server } from "./nasa.mjs";

export const FILE = "data/v1/events.json";
/** A list younger than this is not asked for again. */
export const AGE = 6 * 3_600_000;
export const LARGEST = 4_000_000;
/** GDACS lists fires from 5,000 hectares. Smaller ones, often planned burns, are too small to explain a field of 17-mile cells. */
export const SMALLEST_FIRE = 5_000;
export const LONGEST_NAME = 60;
const KINDS = new Map([["severeStorms", "storm"], ["wildfires", "fire"]]);
/** Knots and hectares. A unit that is not known here is no report of a size. */
const UNITS = { storm: new Map([["kts", 1]]), fire: new Map([["hectare", 1], ["acres", 0.404686]]) };

const isText = (value) => typeof value === "string";
const isMissing = (value) => value === undefined || value === null;
const isObject = (value) => typeof value === "object" && value !== null;

const seconds = (time) => new Date(time).toISOString().replace(/\.\d+Z$/, "Z");
/** The time of a date such as 2026-12-22T06:00:00Z, or NaN if there is no such time. */
function timeOf(date) {
  const [, clock, zone] = /^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.\d+)?(Z|[+-]\d\d:\d\d)$/.exec(date) ?? [], time = Date.parse(`${clock}Z`);
  // JavaScript reads February 30 as a day in March.
  return Number.isFinite(time) && seconds(time) === `${clock}Z` ? Date.parse(clock + zone) : NaN;
}

/** The events in EONET's own reply, as { id, kind, name, sources, fixes }, each fix as [date, longitude, latitude, size or null].
 *  Entries without a usable name, place or date are left out. A reply with none at all is refused. */
export function decode(data, now) {
  let reply;
  try { if (data.length <= LARGEST) reply = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(data)); } catch { /* refused below */ }
  if (!Array.isArray(reply?.events)) throw new Failure("The list of events could not be read");
  const seen = new Set(), events = [];
  for (const item of reply.events.slice(0, 5_000)) {
    if (!isText(item?.id) || !isText(item.title) || seen.has(item.id) || !Array.isArray(item.categories) || !item.categories.every((one) => isText(one?.id))
      || !Array.isArray(item.geometry) || !(isMissing(item.sources) || Array.isArray(item.sources))) continue;
    const kind = item.categories.map((one) => KINDS.get(one.id)).find(Boolean);
    const sources = (item.sources ?? []).filter((one) => isObject(one) && [one.id, one.url].every((value) => isMissing(value) || isText(value)));
    const name = nameOf(item.title, sources.map((one) => one.url).filter(isText));
    if (!kind || !name) continue;
    const fixes = item.geometry.slice(0, 1_000).map((one) => fixOf(one, kind, now)).filter(Boolean);
    const known = spans(kind, fixes.map(([date, longitude, latitude, size]) => ({ time: timeOf(date), place: point(latitude, longitude), size })));
    if (!known.length || (kind === "fire" && !fixes.some((fix) => fix[3] >= SMALLEST_FIRE))) continue;
    seen.add(item.id);
    events.push({ id: item.id, kind, name, sources: sources.map((one) => one.id).filter((id) => isText(id) && /^[A-Za-z0-9_]{1,12}$/.test(id)), fixes });
  }
  if (!events.length) throw new Failure("The list of events was empty");
  return events;
}

/** One report, or null if it is not a place at a time that is over. */
function fixOf(one, kind, now) {
  const { type, coordinates, date, magnitudeValue: value, magnitudeUnit: unit } = one ?? {};
  if (type !== "Point" || !Array.isArray(coordinates) || coordinates.length < 2 || !coordinates.every(Number.isFinite) || !isText(date)) return null;
  if (!(isMissing(value) || Number.isFinite(value)) || !(isMissing(unit) || isText(unit))) return null;
  const time = timeOf(date), [longitude, latitude] = coordinates, size = (value ?? 0) * (UNITS[kind].get(unit) ?? 0);
  return time <= now && Math.abs(longitude) <= 180 && Math.abs(latitude) <= 90 ? [seconds(time), longitude, latitude, size > 0 ? size : null] : null;
}

const CODES = [["&#039;", "'"], ["&#39;", "'"], ["&quot;", '"'], ["&amp;", "&"]];
const trim = (text) => text.replace(/^[\p{Zs}\t]+|[\p{Zs}\t]+$/gu, "");
/** The source's own name, without the case number that GDACS adds to it. */
function nameOf(title, addresses) {
  let name = trim(CODES.reduce((text, [code, sign]) => text.replaceAll(code, sign), title).replace(/[\p{Cc}\p{Cf}]/gu, " "));
  const number = /\p{N}+$/u.exec(name)?.[0];
  if (number && (name === number || name.at(-number.length - 1) === " ") && addresses.some((one) => one.endsWith(`eventid=${number}`))) name = trim(name.slice(0, -number.length));
  const letters = Array.from(new Intl.Segmenter("en").segment(name), (one) => one.segment);
  if (letters.length <= LONGEST_NAME) return name;
  // Ends after a whole place where it can.
  const start = letters.slice(0, LONGEST_NAME - 1).join(""), comma = start.lastIndexOf(",");
  return `${trim(comma < 0 ? start : start.slice(0, comma))}…`;
}

/** events.json: what the page reads. One event on a line. */
export const fileOf = (events, updated) =>
  `{"version":1,"updated":"${seconds(updated)}","source":"NASA EONET","events":[\n${events.map((event) => JSON.stringify(event)).join(",\n")}\n]}\n`;

/** Asks a server once. address is that of the whole list, and there is no default, so that nothing is asked of NASA by accident. */
export async function ask(address) {
  const at = address.lastIndexOf("/") + 1;
  return new Server(address.slice(0, at), { pause: 0 }).get(address.slice(at), 60);
}

/** The text of a new events.json, or null where the one in the bucket is to stay: it is younger than six hours, or there was no good answer.
 *  old: the one in the bucket as text, or null. ask: gives the reply. It never throws, so that the fields go on without it. */
export async function refresh(ask, old, { now, say }) {
  let age = NaN;
  try { age = now - read(JSON.parse(old)).updated; } catch { /* no list yet, or a damaged one */ }
  if (age >= 0 && age < AGE) { say("events: younger than six hours, so not asked for"); return null; }
  try {
    const events = decode(await ask(), now);
    say(`events: ${events.filter((event) => event.kind === "storm").length} storms and ${events.filter((event) => event.kind === "fire").length} fires`);
    return fileOf(events, now);
  } catch (error) {
    say(`events: ${error.message}. The last list stays`);
    return null;
  }
}

/** Writes it into the folder of a run, which is laid out like the bucket. */
export async function write(out, text) {
  await mkdir(dirname(join(out, FILE)), { recursive: true });
  await writeFile(join(out, FILE), text, { flag: "wx" });
}

/** The first fill, without any network: from the reply that the app keeps, which is only read. Its time is when the app got it. */
export async function fromApp(file, out) {
  const { mtimeMs } = await stat(file), events = decode(await readFile(file), mtimeMs);
  await write(out, fileOf(events, mtimeMs));
  return events;
}

if (import.meta.main ?? process.argv[1] === import.meta.filename) {
  try {
    const { values } = parseArgs({ options: { "events-from": { type: "string" }, out: { type: "string" } } });
    if (!values["events-from"] || !values.out) throw new Error("Usage:\nnode web/fetcher/events.mjs --events-from FILE --out FOLDER");
    const events = await fromApp(values["events-from"], values.out);
    console.log(`${events.length} events written to ${join(values.out, FILE)}`);
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
