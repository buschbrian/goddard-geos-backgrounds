// What the tour says about itself, from its own state. Each sentence has to be true to the rule in the README at any moment of the loop.
import { label } from "../fields.js";
import { LAYERS } from "../layers.js";
import { fixed } from "../numbers.js";
import { KEEP, PACE, READ } from "../tour.js";

export const CARD = 12;   // seconds that the card at the start stays
const NEAR = 1000;   // km within which a city is named
const DAY = 86_400_000, STEP = 10_800_000, RADIANS = Math.PI / 180, EARTH = 6371;
const COUNT = ["none", "one", "two", "three", "four"];
const nameOf = (layer) => LAYERS[layer].name.toLowerCase();
const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
const upper = (words) => words[0].toUpperCase() + words.slice(1);

/** Beside the button. fields: how many the tour would go through. */
export function before(fields) {
  const days = fields / 8, minutes = Math.max(Math.round(((fields - 1) * PACE) / 60), 1);
  return `Goes each day to the region where this layer is strongest, or stays where it is nearly as strong. ${Number.isInteger(days) ? "" : "About "}${plural(Math.max(Math.round(days), 1), "day")}, about ${plural(minutes, "minute")}.`;
}

/** At the start, for CARD seconds. isTouch: there is no keyboard. */
export const card = (layer, isTouch) => [
  `Each day the tour goes to where ${nameOf(layer)} ${isMany(layer) ? "are" : "is"} strongest, or stays where ${isMany(layer) ? "they are" : "it is"} nearly as strong.`,
  "Strongest means the greatest average over the 1,500 km around a place, in the first four fields of a day.",
  "This page works it out from a model’s output, not from measurements.",
  isTouch ? "Touch the screen for the controls, and to end the tour." : "Escape ends the tour.",
];

export function kilometers(a, b) {
  const [p, q] = [a.latitude * RADIANS, b.latitude * RADIANS];
  const h = Math.sin((q - p) / 2) ** 2 + Math.cos(p) * Math.cos(q) * Math.sin(((b.longitude - a.longitude) * RADIANS) / 2) ** 2;
  return 2 * EARTH * Math.asin(Math.min(Math.sqrt(h), 1));
}
/** cities: { name, latitude, longitude }, of the public list only, never a person's own. */
export function where(place, cities = []) {
  const side = (value, [plus, minus]) => { const n = Math.round(Math.abs(value)); return `${n}°${n ? ` ${value < 0 ? minus : plus}` : ""}`; };
  const spot = `${side(place.latitude, "NS")}, ${side(place.longitude, "EW")}`;
  let name = null, least = NEAR;
  for (const city of cities) {
    const far = kilometers(place, city);
    if (far <= least) [name, least] = [city.name, far];
  }
  return name ? `near ${name}, ${spot}` : spot;
}

/** The fields that chose the place. It names their day, because the date on the screen changes a little before the tour's day does. */
function fieldsOf({ start, total }, slots) {
  const { time } = slots[start], [date, hours] = label(time).split("  "), day = date.slice(0, -5);
  if (total < READ) return total === 1 ? "loop’s last field" : `loop’s last ${COUNT[total]} fields`;
  return time % DAY < STEP ? `first four fields of ${day}` : `four fields from ${day}, ${hours.slice(0, 5)} UTC`;
}
function within(now, slots) {
  const fields = fieldsOf(now, slots), gone = now.total - now.count;
  return gone ? `in ${COUNT[now.count]} of the ${fields} (the other${gone === 1 ? " is" : "s are"} missing)` : `in the ${fields}`;
}
const missing = (now, slots) => `The ${fieldsOf(now, slots)} ${now.total === 1 ? "is" : "are"} missing, so ${now.place ? "the view stays" : "there is no place to go to yet"}`;
const isGreatest = ({ mean, strongest }) => mean >= strongest.mean;

/** The line at each place, as its parts. now is the tour's getter. isGliding: also while the page flies in. */
export function line(now, { slots, layer, cities, isGliding = now.isGliding }) {
  const day = `Day ${now.day} of ${now.days}`, place = now.place && where(now.place, cities);
  if (now.isDue) return [day, place && upper(place), `Finding where ${nameOf(layer)} ${isMany(layer) ? "are" : "is"} strongest`].filter(Boolean);
  if (place && isGliding && !now.stays) return [day, `Next: ${place}`];
  if (!now.strongest) return [day, place && upper(place), missing(now, slots)].filter(Boolean);
  if (isGreatest(now)) return [day, upper(place), `${now.stays ? "Still the strongest" : "Strongest"} average for ${nameOf(layer)} ${within(now, slots)}`];
  return [day, upper(place), `Still within a tenth of the strongest ${within(now, slots)}, so the view stays`];
}
const isMany = (layer) => ["carbon", "sulfate-nitrate", "all-aerosols", "rain"].includes(layer);

const amount = (layer, value) => (layer === "vapor" ? `${fixed(value, 2)} kg/m²` : layer === "rain" ? `${fixed(value, 3)} mm/h` : `an optical depth of ${fixed(value, 4)}`);

/** The answer to "Why here?", a sentence each. */
export function why(now, { slots, layer, cities }) {
  if (now.isDue) return [`${line(now, { slots, layer, cities }).at(-1)}. The fields it takes are not all here yet.`];
  const out = [];
  if (!now.strongest) out.push(`${missing(now, slots)}.`);
  else {
    const { mean, strongest } = now;
    out.push(`This page averaged ${nameOf(layer)} over the 1,500 km around each of 12,960 places, ${within(now, slots)}.`);
    if (isGreatest(now)) out.push(`The greatest of those averages, ${amount(layer, mean)}, is ${placed(now.place, cities)}.`);
    else {
      const share = Math.min(Math.max(Math.floor((100 * mean) / strongest.mean), 100 * KEEP), 99);
      out.push(`The greatest of those averages, ${amount(layer, strongest.mean)}, is ${placed(strongest, cities)}.`, `The one here is ${share}% of that, and the view stays while it is at least 90%.`);
    }
  }
  const time = slots[now.start].time % DAY;
  if (now.isLate) {
    if (now.total < READ) out.push("The tour of this layer began near the end of the loop, so its first place comes from the fields left there.");
    else if (time >= STEP) out.push(`The tour of this layer began in the middle of a day, so its first place comes from the next four fields${now.isCarried ? ", and it keeps that place through the next day" : ""}.`);
  }
  if (now.isJoined) out.push("A day that is not whole goes with the day beside it.");
  out.push("All of this is a model’s output, not a measurement.");
  return out;
}
const placed = (place, cities) => { const words = where(place, cities); return words.startsWith("near ") ? words : `at ${words}`; };

/** The controls after a touch. The view may stay on the next day, so the button does not promise another place. It goes to now.nextDay. */
export const controls = (now) => ({ next: now.nextDay ? "Next day" : "Back to the first day", why: "Why here?", end: "End tour" });
