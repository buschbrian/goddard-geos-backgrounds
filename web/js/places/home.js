// A person's own cities and the value at their home, as Cities.swift, HomeValues.swift and Species.swift have them. Change them there first.
import { fixed } from "../numbers.js";
import { place } from "./cities.js";

/** From what this browser kept. Anything that is no city is left out, and only the first home is one. */
export function readOwn(text) {
  let saved = null, hasHome = false;
  try { saved = JSON.parse(text); } catch { /* as if nothing was kept */ }
  return (Array.isArray(saved) ? saved : []).flatMap((one) => {
    const { name, latitude, longitude, home } = one ?? {};
    if (typeof name !== "string" || !name || !(Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180) || typeof latitude !== "number" || typeof longitude !== "number") return [];
    const isHome = !hasHome && home === true;
    hasHome ||= isHome;
    return [place(name, latitude, longitude, isHome)];
  });
}
export const keepOwn = (own) => JSON.stringify(own.map(({ name, latitude, longitude, isHome }) => ({ name, latitude, longitude, home: isHome })));

const as = (city, isHome) => place(city.name, city.latitude, city.longitude, isHome);
/** One more city, in place of another of the same name. A new home takes over from the old one, which stays as a city. */
export function adding(city, own) {
  const isHome = city.isHome || own.some((one) => one.name === city.name && one.isHome);
  return [...own.filter((one) => one.name !== city.name).map((one) => as(one, one.isHome && !isHome)), as(city, isHome)];
}
/** The city there becomes the home, or stops being it. */
export const changingHome = (i, own) => own.map((one, k) => as(one, k === i && !one.isHome));

const MARKS = { "−": "-", "–": "-", "—": "-", "º": "°", "’": "′", "'": "′", "”": "″", '"': "″", "(": " ", ")": " ", "[": " ", "]": " " };
const ANGLE = /^\s*([NSEW])?\s*([+-])?(\d+(?:\.\d+)?)(?:\s*°)?(?:\s*(\d+(?:\.\d+)?)\s*′(?:\s*(\d+(?:\.\d+)?)\s*″)?)?/;
/** An angle at the start of a text, with its letter before or after it, and what is left. */
function angle(text) {
  const m = ANGLE.exec(text);
  if (!m) return null;
  let way = m[1], rest = text.slice(m[0].length);
  const after = way ? null : /^\s*([NSEW])/.exec(rest);
  if (after) [way, rest] = [after[1], rest.slice(after[0].length)];
  const minutes = Number(m[4] ?? 0), seconds = Number(m[5] ?? 0);
  if (minutes >= 60 || seconds >= 60 || (way && m[2])) return null;
  const size = Number(m[3]) + minutes / 60 + seconds / 3600;
  return { value: m[2] === "-" || way === "S" || way === "W" ? -size : size, way, rest };
}
/** A latitude and longitude as people write them: 40.69, -111.88 or 40.69° N, 111.88° W or 40°41′ N 111°53′ W. Null for anything else. */
export function coordinates(text) {
  const words = text.toUpperCase().replace(/NORTH|SOUTH|EAST|WEST/g, (way) => way[0]).replace(/[−–—º’'”"()[\]]/g, (mark) => MARKS[mark]);
  const first = angle(words), gap = first && /^(?:\s*[,;/]\s*|\s+)/.exec(first.rest), second = gap && angle(first.rest.slice(gap[0].length));
  if (!second || second.rest.trim() || !first.way !== !second.way) return null;
  const isTurned = first.way === "E" || first.way === "W";
  if (second.way && (second.way === "N" || second.way === "S") !== isTurned) return null;
  const [latitude, longitude] = isTurned ? [second.value, first.value] : [first.value, second.value];
  return Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180 ? { latitude, longitude } : null;
}

/** As C's %.2f of a double. A tie, which only an odd number of eighths can be, goes to the even digit. */
function degrees(value) {
  const size = Math.abs(value), whole = Math.floor(size * 100);
  return ((size * 8) % 2 === 1 ? (whole + (whole % 2)) / 100 : size).toFixed(2);
}
export const position = ({ latitude, longitude }) => `${degrees(latitude)}° ${latitude < 0 ? "S" : "N"}, ${degrees(longitude)}° ${longitude < 0 ? "W" : "E"}`;

/** The view that is on if a city that far north shows well in it, or the one of these that faces it most. Names fade near the edge of the globe. */
export function showing(latitude, now, views) {
  const away = (view) => Math.abs(view.latitude - latitude);
  return away(now) <= 35 ? now : views.reduce((best, view) => (away(view) < away(best) ? view : best));
}

const UNITS = { vapor: " kg/m²", rain: " mm/h" };
const peak = (layer, v) => (layer === "vapor" || layer === "rain" ? fixed(v, v < 100 ? 1 : 0) : fixed(v, v < 1 ? 3 : 2));
/** One place's value, often far below the strongest. What would round to nothing says so. */
export function here(layer, value) {
  const least = layer === "rain" ? 0.01 : 0.001;
  if (layer !== "vapor" && value > 0 && value < Math.fround(least)) return `<${least}`;
  return layer === "rain" && value < 10 ? fixed(value, 2) : peak(layer, value);
}
/** What stands under the home's name: the model's value in its cell, or a dash where there is none, and the longest it gets, so that its room
 *  does not change with every field. top is that of the layer's scale. */
export const note = (layer, top, value) => ({ text: value == null || Number.isNaN(value) ? "—" : here(layer, value) + (UNITS[layer] ?? ""), widest: peak(layer, top) + (UNITS[layer] ?? "") });
