// The stored fields of one layer. Each file is half floats, little endian: row 0 is 90S, column 0 is 180W.
export const COLUMNS = 1152, ROWS = 721;
export const STEP = 10_800_000;   // three hours, in milliseconds

/** The UTC time in a name such as 20261215_1330.f16, or .f16z for a compressed one, or NaN. */
export function timeOf(name) {
  const m = /^(\d{4})(\d\d)(\d\d)_(\d\d)(\d\d)(\.f16z?)?$/.exec(name);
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

/** One slot for every three hours from the first field to the last. A field that is not there keeps its slot, so time stays true. */
export function slots(names) {
  const times = names.map(timeOf).filter(Number.isFinite).sort((a, b) => a - b), first = times[0];
  if (!times.length || times.some((t) => (t - first) % STEP)) return [];
  // A plain file goes before a compressed one of the same time.
  const known = new Map(names.toSorted().reverse().map((name) => [timeOf(name), name]));
  return Array.from({ length: (times.at(-1) - first) / STEP + 1 }, (_, i) => {
    const time = first + i * STEP;
    return { time, file: known.get(time), state: known.has(time) ? "waiting" : "gone", isAbsent: !known.has(time), texture: null, motion: null };
  });
}
