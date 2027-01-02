// The stored fields of one layer. Each file is half floats, little endian: row 0 is 90S, column 0 is 180W.
export const COLUMNS = 1152, ROWS = 721, BYTES = COLUMNS * ROWS * 2;
export const STEP = 10_800_000;   // three hours, in milliseconds

/** The UTC time in a name such as 20261215_1330.f16, or NaN. */
export function timeOf(name) {
  const m = /^(\d{4})(\d\d)(\d\d)_(\d\d)(\d\d)(\.f16)?$/.exec(name);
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

/** The bits of a half float, for a number that is one exactly. */
function halfBits(x) {
  const e = Math.floor(Math.log2(x));
  return ((e + 15) << 10) | ((x / 2 ** e - 1) * 1024);
}
/** As salt_field_is_valid: nothing negative, missing or beyond the layer's limit. Such bits are in the order of their values. */
export function isWhole(bytes, limit) {
  if (bytes.byteLength !== BYTES) return false;
  const top = halfBits(limit);
  return new Uint16Array(bytes).every((v) => v <= top);
}

/** One slot for every three hours from the first field to the last. A field that is not there keeps its slot, so time stays true. */
export function slots(names) {
  const times = names.map(timeOf).filter(Number.isFinite).sort((a, b) => a - b), first = times[0];
  if (!times.length || times.some((t) => (t - first) % STEP)) return [];
  const known = new Set(times);
  return Array.from({ length: (times.at(-1) - first) / STEP + 1 }, (_, i) => {
    const time = first + i * STEP;
    return { time, state: known.has(time) ? "waiting" : "gone", texture: null };
  });
}
export function fileName(time) {
  const s = new Date(time).toISOString();
  return `${s.slice(0, 10).replaceAll("-", "")}_${s.slice(11, 13)}${s.slice(14, 16)}.f16`;
}
