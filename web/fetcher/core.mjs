// The app's own core (Sources/SaltCore) for Node: decoding, checks, packing and numbers. A field is its 1,661,184 bytes.
import load from "../core/core.js";

export const COLUMNS = 1152, ROWS = 721, CELLS = COLUMNS * ROWS, FIELD = CELLS * 2, HEADER = 16;
export const DECODED = { ok: 0, malformed: 1, wrongGrid: 2, badValue: 3 };

const core = await load();
// Places that stay: a field, another for the check of a packed one, and room for a time or the five numbers.
const a = core._malloc(FIELD), b = core._malloc(FIELD), small = core._malloc(32);

// The memory may have moved after any call, so it is looked up each time.
const bytes = (at, length) => core.HEAPU8.slice(at, at + length);
const view = () => new DataView(core.HEAPU8.buffer);
function put(data, at, length = data.length) {
  if (data.length !== length) throw new Error(`The core was given ${data.length} bytes for ${length}`);
  core.HEAPU8.set(data, at);
}
function borrow(length, use) {
  const at = core._malloc(length);
  if (!at) throw new Error("The core has no memory left");
  try { return use(at); } finally { core._free(at); }
}

/** The variables that a layer sums, by their names on NASA's server. */
export function variables(layer) {
  const at = core._salt_layer_variable(layer.core);
  return new TextDecoder().decode(core.HEAPU8.slice(at, core.HEAPU8.indexOf(0, at))).split(",");
}

/** A whole reply of NASA's: one of DECODED, and the field and the server's own time for it, in days, if that is ok. */
export function decode(layer, reply) {
  return borrow(reply.length || 1, (at) => {
    put(reply, at);
    const result = core._salt_decode(layer.core, at, reply.length, a, small);
    return result === DECODED.ok ? { result, field: bytes(a, FIELD), days: view().getFloat64(small, true) } : { result };
  });
}

export function isValid(layer, field) {
  if (field.length !== FIELD) return false;
  put(field, a, FIELD);
  return !!core._salt_field_is_valid(layer.core, a);
}

/** The field of a packed file, or null if it is damaged. */
export function unpack(packed) {
  if (packed.length <= HEADER || packed.length >= FIELD) return null;
  return borrow(packed.length, (at) => {
    put(packed, at);
    return core._salt_unpack(at, packed.length, b) ? bytes(b, FIELD) : null;
  });
}

/** The field in less room, unpacked again and compared with this one. */
export function pack(field) {
  put(field, a, FIELD);
  const packed = borrow(FIELD - 1, (at) => bytes(at, core._salt_pack(a, at, FIELD - 1)));
  const again = unpack(packed);
  if (!again || Buffer.compare(again, field)) throw new Error("The core did not give a packed field back as it was");
  return packed;
}

/** What salt_stats_above gives, as the core's own floats. */
export function stats(layer, field) {
  put(field, a, FIELD);
  core._salt_stats_above(a, layer.level, small);
  const [mean, max, maxLatitude, maxLongitude, shareAbove] = [0, 4, 8, 12, 16].map((at) => view().getFloat32(small + at, true));
  return { mean, max, maxLatitude, maxLongitude, shareAbove };
}

/** The shortest number that reads back as the same float. */
export function shortest(float) {
  for (let digits = 1; digits <= 9; ++digits) {
    const number = Number(float.toPrecision(digits));
    if (Math.fround(number) === float) return number;
  }
  throw new Error(`Not a float: ${float}`);
}
