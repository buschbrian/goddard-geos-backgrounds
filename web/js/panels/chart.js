// The 30-day chart and the timeline under it, as PanelsLayer.swift and LabelsLayer.swift draw them, in points from the top left.
// Both always span the newest 30 days, so that each day of the chart stands over its own date, and both say which part of them is playing.
import { STEP, label, timeOf } from "../fields.js";
import { here, mean, unit } from "./figures.js";

export const COUNT = 240, DAYS = 30;
/** Such as 2 Dec. */
export const dayLabel = (time) => label(time).split("  ")[0].slice(0, -5);

/** 240 values three hours apart that end with the newest field, null where there is none. fields: the layer's index, or others with a time and a value. */
export function series(fields, value = (field) => field.mean, newest = Math.max(...fields.map((field) => timeOf(field.time)).filter(Number.isFinite))) {
  const values = Array(COUNT).fill(null);
  for (const field of fields) {
    const i = COUNT - 1 - (newest - timeOf(field.time)) / STEP, v = value(field);
    if (Number.isInteger(i) && i >= 0 && i < COUNT && Number.isFinite(v)) values[i] = Math.fround(v);
  }
  return { newest, oldest: newest - (COUNT - 1) * STEP, values };
}

/** Where a time is on the 30 days, 0 to 1. */
const along = ({ oldest }, time) => Math.min(Math.max((time - oldest) / ((COUNT - 1) * STEP), 0), 1);
const round = (x) => +x.toFixed(2);
/** The part that is playing. slots: the clock's. */
function played(days, slots, width) {
  if (!slots?.length) return null;
  const x = along(days, slots[0].time) * width;
  return { x, width: along(days, slots.at(-1).time) * width - x };
}

/** path: an SVG path that stops at a gap and goes on after it. time: of the field that the date names. marker: null where that has no value. */
export function chart(days, { width, height, slots, time }) {
  const known = days.values.filter((v) => v !== null), low = Math.min(...known), high = Math.max(...known);
  const point = (i) => [(width * i) / (COUNT - 1), height - 2 - (high > low ? (days.values[i] - low) / (high - low) : 0.5) * (height - 4)];
  let path = "", isOpen = false;
  days.values.forEach((v, i) => {
    if (v === null) return void (isOpen = false);
    const [x, y] = point(i).map(round);
    // A field alone between gaps still shows, as a dot: a line of no length with round ends.
    path += isOpen ? `L${x} ${y}` : `M${x} ${y}L${x} ${y}`;
    isOpen = true;
  });
  const now = (time - days.oldest) / STEP, [x, y] = Number.isInteger(now) && (days.values[now] ?? null) !== null ? point(now) : [];
  return { path, low, high, known: known.length, marker: x === undefined ? null : { x, y }, playing: played(days, slots, width) };
}

/** What stands over the chart: whose line it is and for how long, and its least and most. home: the name of the home city, if the line is its.
 *  A long name is cut short before it reaches the range. */
export function heading(name, { low, high, known }, { home, width = Infinity, measure = () => 0 } = {}) {
  const ending = known === COUNT ? `, ${DAYS} DAYS` : `, ${known} FIELDS`, number = (v) => (home ? here(name, v) : mean(name, v));
  const range = !known ? "" : (number(low) === number(high) ? "" : `${number(low)} to `) + number(high) + (home ? unit(name) : "");
  let title = home ? home.toUpperCase() : "GLOBAL MEAN";
  const room = width - (range ? measure(range) + 12 : 0);
  if (home && measure(title + ending) > room) {
    while (title && measure(`${title}…${ending}`) > room) title = title.slice(0, -1);
    title = `${title.replace(/^[ ,]+|[ ,]+$/g, "")}…`;
  }
  return { title: title + ending, range };
}

/** time: the clock's, between fields too. fill: from the start of what is playing to there. */
export function timeline(days, { width, slots, time }) {
  const playing = played(days, slots, width);
  // Whole half-points keep this from being drawn again on every frame.
  const knob = playing && Number.isFinite(time) ? Math.round(along(days, time) * width * 2) / 2 : null;
  return { first: dayLabel(days.oldest), last: dayLabel(days.newest), playing, knob, fill: knob === null ? null : { x: playing.x, width: Math.max(knob - playing.x, 0) } };
}
/** The time of the playing field nearest to a place on the timeline. */
export function timeAt(days, x, width, slots) {
  const wanted = days.oldest + (x / width) * (COUNT - 1) * STEP;
  return slots.reduce((best, slot) => (Math.abs(slot.time - wanted) < Math.abs(best - wanted) ? slot.time : best), slots[0]?.time ?? NaN);
}
