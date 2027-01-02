// places.bin: every city's value in each field of a layer's 30 days, so that a home's line does not need the fields. Little endian:
// "GPL1", uint16 cities, uint16 fields, uint32 CRC-32 of those cities in the list, then the fields' times, each a uint32 of whole hours
// since 1970, oldest first, then a half float for each city in each field, field by field. NaN is a value that is not known.
// A layer's fields may be at half past the hour. They are three hours apart, so the whole hour tells which one it is.
import { half, indexOf } from "./cell.js";

const MAGIC = 0x314c5047, HEADER = 12;   // GPL1
export const UNKNOWN = 0x7e00;           // NaN
export const hourOf = (time) => Math.floor(time / 3_600_000);

function crc32(bytes) {
  let crc = ~0;
  for (const byte of bytes) {
    crc ^= byte;
    for (let k = 0; k < 8; ++k) crc = crc >>> 1 ^ (crc & 1 && 0xedb88320);
  }
  return ~crc >>> 0;
}
/** Of the cities as lines of cities.txt. */
export const sumOf = (cities) => crc32(new TextEncoder().encode(cities.map((c) => `${c.name}\t${c.latitude.toFixed(2)}\t${c.longitude.toFixed(2)}\n`).join("")));

/** rows: for each hour, oldest first, [hour, the bits of each city's value]. */
export function write(cities, rows) {
  const n = cities.length, bytes = new Uint8Array(HEADER + rows.length * (4 + 2 * n)), view = new DataView(bytes.buffer);
  view.setUint32(0, MAGIC, true);
  view.setUint16(4, n, true);
  view.setUint16(6, rows.length, true);
  view.setUint32(8, sumOf(cities), true);
  rows.forEach(([hour, bits], t) => {
    if (bits.length !== n) throw new Error(`${bits.length} values for ${n} cities`);
    view.setUint32(HEADER + 4 * t, hour, true);
    bits.forEach((value, i) => view.setUint16(HEADER + 4 * rows.length + 2 * (t * n + i), value, true));
  });
  return bytes;
}

/** The rows that were written, of the first count cities of this list. An error says what is wrong with a file that is not whole or not for this list. */
export function read(bytes, cities) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (bytes.length < HEADER || view.getUint32(0, true) !== MAGIC) throw new Error("it is no file of places");
  const count = view.getUint16(4, true), fields = view.getUint16(6, true), from = HEADER + 4 * fields;
  if (bytes.length !== from + 2 * fields * count) throw new Error("its size is not what it says");
  if (count > cities.length || view.getUint32(8, true) !== sumOf(cities.slice(0, count))) throw new Error("it is for another list of cities");
  const rows = Array.from({ length: fields }, (_, t) => [view.getUint32(HEADER + 4 * t, true), Uint16Array.from({ length: count }, (_, i) => view.getUint16(from + 2 * (t * count + i), true))]);
  if (rows.some(([hour], t) => t && hour <= rows[t - 1][0])) throw new Error("its times are out of order");
  return { count, rows };
}

/** A place's values at these times from a file that was read, null where there is none. Null for a place in no listed city's cell: the file says nothing about it. */
export function valuesAt({ count, rows }, cities, at, times) {
  const cell = indexOf(at), i = cities.slice(0, count).findIndex((city) => indexOf(city) === cell);
  if (i < 0) return null;
  const known = new Map(rows.map(([hour, bits]) => [hour, half(bits[i])]));
  return times.map((time) => { const value = known.get(hourOf(time)); return Number.isFinite(value) ? value : null; });
}
