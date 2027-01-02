// Reads, checks and unpacks fields and works out movement with the app's own core, away from the page's own thread.
import Core from "../core/core.js";
import { broad } from "./broad.js";
import { values as read } from "./cells.js";

const FIELD = 1152 * 721 * 2, MOTION = 576 * 361 * 4;   // SALT_CELLS and SALT_MOTION_VALUES, as half floats
const kept = new Map();   // fields by address, for the movement between them

const ready = Core().then((core) => {
  const [a, b, motion] = [FIELD, FIELD, MOTION].map((size) => core._malloc(size));
  const put = (bytes, at) => core.HEAPU8.set(bytes, at);

  /** Null for one that is missing or damaged. It is given up, never guessed. */
  async function field({ url, layer }) {
    const reply = await fetch(url).catch(() => null), bytes = reply?.ok ? await reply.arrayBuffer().then((b) => new Uint8Array(b), () => null) : null;
    if (!bytes) return null;
    if (bytes.length >= FIELD) return null;
    const packed = core._malloc(bytes.length);
    put(bytes, packed);
    const isWhole = core._salt_unpack(packed, bytes.length, a);
    core._free(packed);
    if (!isWhole || !core._salt_field_is_valid(layer, a)) return null;
    const own = core.HEAPU8.slice(a, a + FIELD);
    kept.set(url, own);
    return own.slice();
  }

  function movement({ from, to, layer }) {
    if (!kept.has(from) || !kept.has(to)) return null;
    put(kept.get(from), a);
    put(kept.get(to), b);
    const start = performance.now();
    core._salt_motion(layer, a, b, motion);
    performance.measure("movement", { start });
    return core.HEAPU8.slice(motion, motion + MOTION);
  }
  /** The means around each place, for the tour. */
  const around = ({ url }) => (kept.has(url) ? new Uint8Array(broad(kept.get(url)).buffer) : null);
  /** The values of single cells, each column + 1152 * row, as a Float32Array's bytes. */
  const values = ({ url, cells }) => (kept.has(url) ? new Uint8Array(read(kept.get(url), cells).buffer) : null);
  return { field, movement, around, values };
});

onmessage = async ({ data }) => {
  if (data.forget) return data.forget.forEach((url) => kept.delete(url));
  try {
    const bytes = await (await ready)[data.job](data);
    postMessage({ id: data.id, bytes }, bytes ? [bytes.buffer] : []);
  } catch (error) {
    postMessage({ id: data.id, error: String(error) });
  }
};
