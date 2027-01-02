// A layer's values in words, rounded as in Species.swift and PanelsLayer.swift. Change them there first.
import { fixed } from "../numbers.js";

const isRain = (name) => name === "rain", isVapor = (name) => name === "vapor";
export const unit = (name) => (isVapor(name) ? " kg/m²" : isRain(name) ? " mm/h" : "");
/** The share of the globe is counted above this. */
export const LEVEL = (name) => (isVapor(name) ? 40 : isRain(name) ? 1 : 0.1);

export const mean = (name, value) => fixed(value, isVapor(name) ? 2 : isRain(name) ? 3 : 4);
/** Not finer than half precision, in which the fields are kept: steps of 0.001 from 1, and of an eighth from 128. */
export const peak = (name, value) => (isVapor(name) || isRain(name) ? fixed(value, Math.fround(value) < 100 ? 1 : 0) : fixed(value, Math.fround(value) < 1 ? 3 : 2));
/** One place's value, often far below the strongest. What would round to nothing says so. */
export function here(name, value) {
  const least = isRain(name) ? 0.01 : 0.001, v = Math.fround(value);
  if (!isVapor(name) && v > 0 && v < Math.fround(least)) return `<${least}`;
  return isRain(name) && v < 10 ? fixed(v, 2) : peak(name, v);
}
export const share = (value) => `${fixed(Math.fround(value) * 100, 1)}%`;
export const place = (latitude, longitude) => `${fixed(Math.abs(latitude), 1)}° ${latitude < 0 ? "S" : "N"}, ${fixed(Math.abs(longitude), 1)}° ${longitude < 0 ? "W" : "E"}`;

const KEYS = ["mean", "max", "maxLatitude", "maxLongitude", "shareAbove"];
/** The three numbers of one field, each a label and a value. field is an entry of the layer's index, or nothing where there is none. */
export function figures(name, field) {
  const isKnown = !!field && KEYS.every((key) => Number.isFinite(field[key]));
  return [
    { label: "Global mean" + (unit(name) && `,${unit(name)}`), value: isKnown ? mean(name, field.mean) : "—" },
    { label: `Share of globe above ${LEVEL(name)}${unit(name)}`, value: isKnown ? share(field.shareAbove) : "—" },
    { label: "Maximum" + (isKnown ? ` at ${place(field.maxLatitude, field.maxLongitude)}` : ""), value: isKnown ? peak(name, field.max) : "—" },
  ];
}
