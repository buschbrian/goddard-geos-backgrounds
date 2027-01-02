// Single cells of a stored field. The cell of a place is that of GridCell in Sources/SeaSaltBackground/HomeValues.swift.
import { half } from "./broad.js";
import { COLUMNS, ROWS } from "./fields.js";

export function cellOf(latitude, longitude) {
  const column = Math.floor((longitude + 180) / 0.3125 + 0.5), row = Math.floor((latitude + 90) / 0.25 + 0.5);
  return Math.min(Math.max(row, 0), ROWS - 1) * COLUMNS + (((column % COLUMNS) + COLUMNS) % COLUMNS);
}
/** The stored values of these cells. NaN for one that is not in the field. */
export function values(bytes, cells) {
  const field = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  return Float32Array.from(cells, (cell) => (Number.isInteger(cell) && cell >= 0 && cell < COLUMNS * ROWS ? half(field.getUint16(cell * 2, true)) : NaN));
}
