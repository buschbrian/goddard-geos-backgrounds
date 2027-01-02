// Which cell of the model's grid holds a place, as GridCell in HomeValues.swift.
import { COLUMNS, ROWS } from "../fields.js";

/** A value stands at the middle of its cell, as the shader draws it: column 0 at 180W, 0.3125° apart and around the date line,
 *  and row 0 at 90S, 0.25° apart. The rows at the poles are half as tall. */
export function cellOf({ latitude, longitude }) {
  const east = Math.floor((longitude + 180) / 0.3125 + 0.5);
  return {
    column: ((east % COLUMNS) + COLUMNS) % COLUMNS,
    row: Math.min(Math.max(Math.floor((latitude + 90) / 0.25 + 0.5), 0), ROWS - 1),
  };
}
/** Its place among a field's values. */
export const indexOf = (at) => { const { column, row } = cellOf(at); return row * COLUMNS + column; };

/** A half float as a number. */
export function half(bits) {
  const e = bits >> 10 & 31, m = bits & 1023, size = e === 31 ? (m ? NaN : Infinity) : e ? (1 + m / 1024) * 2 ** (e - 15) : m * 2 ** -24;
  return bits & 0x8000 ? -size : size;
}
