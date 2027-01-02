// The stored fields of one layer. Each file is half floats, little endian: row 0 is 90S, column 0 is 180W.
export const COLUMNS = 1152, ROWS = 721;
export const STEP = 10_800_000;   // three hours, in milliseconds

/** The UTC time in words such as 20261215_1330, or NaN. */
export function timeOf(name) {
  const m = /^(\d{4})(\d\d)(\d\d)_(\d\d)(\d\d)$/.exec(name);
  return m ? Date.UTC(+m[1], m[2] - 1, +m[3], +m[4], +m[5]) : NaN;
}

const DAY = new Intl.DateTimeFormat("en-GB", { day: "numeric", timeZone: "UTC" });
const MONTH = new Intl.DateTimeFormat("en-US", { month: "short", timeZone: "UTC" });
/** The day and the three hours that a field averages, or for an instant its time. The same words as ModelStep.label. */
export function label(time) {
  const two = (n) => String(n).padStart(2, "0"), date = new Date(time);
  const day = `${DAY.format(date)} ${MONTH.format(date)} ${date.getUTCFullYear()}`;
  if (time % STEP === 0) return `${day}  ${two(date.getUTCHours())}:00 UTC`;
  const start = date.getUTCHours() - 1;
  return `${day}  ${two(start)}:00–${two(start + 3)}:00 UTC`;
}

/** What the values of a field are. The same words as in PanelsLayer. */
export const kind = (time) => (time % STEP === 0 ? "Values at this moment" : "Average over these 3 hours");

/** One slot for every three hours, from the first listed field of the newest days to the last. One that is not listed keeps its slot, so time stays true. */
export function slots(fields, days) {
  const known = new Map(fields.map((field) => [timeOf(field.time), field])), times = [...known.keys()].filter(Number.isFinite), last = Math.max(...times);
  const inside = times.filter((t) => last - t < days * 8 * STEP), first = Math.min(...inside);
  if (!inside.length || inside.some((t) => (t - first) % STEP)) return [];
  return Array.from({ length: (last - first) / STEP + 1 }, (_, i) => {
    const time = first + i * STEP, field = known.get(time);
    return { time, field, file: field && `${field.time}.f16z`, state: field ? "waiting" : "gone", isAbsent: !field, texture: null, motion: null };
  });
}

/** The fewest days that hold a time, of counts from few to many, or undefined where none does. */
export function daysFor(fields, time, counts) {
  return counts.find((days) => { const all = slots(fields, days); return all.length && time >= all[0].time - STEP / 2 && time <= all.at(-1).time + STEP / 2; });
}

const VERSION = 1;
/** One of the published indexes, or what is wrong with it, in words. */
export async function index(address) {
  const reply = await fetch(address).catch(() => null), read = reply?.ok ? await reply.json().catch(() => null) : null;
  if (read && typeof read === "object" && "version" in read && read.version !== VERSION) return { problem: "The data is of a version this page does not know. Load the page again to get the newest page." };
  return read?.version === VERSION && Array.isArray(read.layers ?? read.fields) ? read : { problem: "The list of fields could not be read. Load the page again in a few minutes." };
}
