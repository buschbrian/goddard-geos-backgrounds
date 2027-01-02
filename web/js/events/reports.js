// Reported storms and wildfires, as the app reads and places them: Events.swift. Change it there first.
// A report is not model output. Times are milliseconds since 1970, and a place is a point on a globe of radius 1,
// as [x, y, z]: x at 90°E, y at the North Pole, z at 0°E.
const RADIANS = Math.PI / 180, HOUR = 3_600_000;
export const DAY = 24 * HOUR;
/** A label comes and goes over this much of the data's time, always inside the time of the reports. */
export const FADE = 3 * HOUR;
/** Knots of sustained wind from which a tropical cyclone is of hurricane strength. */
export const HURRICANE = 64;
/** Hectares from which a fire has the middle and the large mark. */
export const FIRE_SIZES = [10_000, 50_000];
/** How much of a storm's track stays behind it. */
export const TAIL = 5 * DAY;
/** Reports further apart than this have a gap between them. The centers report a storm every 6 hours. */
export const CADENCE = 9 * HOUR;
/** In the order they are chosen. */
export const KINDS = ["storm", "fire"];

/** What can explain something seen in a layer: Species.events. The volcanic part of sulfate is an average of past years. */
export const KINDS_OF = {
  "salt": ["storm"], "dust": [], "vapor": ["storm"], "carbon": ["fire"], "sulfate-nitrate": [], "all-aerosols": ["storm", "fire"], "rain": ["storm"],
};
/** The kinds for the layers on screen. */
export const kindsOf = (layers) => KINDS.filter((kind) => layers.some((layer) => KINDS_OF[layer]?.includes(kind)));

export function point(latitude, longitude) {
  const a = latitude * RADIANS, o = longitude * RADIANS;
  return [Math.cos(a) * Math.sin(o), Math.sin(a), Math.cos(a) * Math.cos(o)];
}
export const distance = (p, q) => Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2]);
/** From one point to another, t from 0 to 1, along the great circle. */
function mix(p, q, t) {
  const m = p.map((v, k) => v * (1 - t) + q[k] * t), long = Math.hypot(...m);
  return m.map((v) => v / long);
}
/** On the great circle between two reports. */
const between = (a, b, time) => mix(a.place, b.place, (time - a.time) / (b.time - a.time));

/** Reports that follow each other, as { start, end, fixes }. Nothing is known before the first or after the last.
 *  A storm moves along its reports where they are at most a day apart. A fire has a date and a place only, so it is shown on that date.
 *  A fix is { time, place, size }: as reported, a storm's wind in knots or a fire's area in hectares, and null when the report gives none. */
export function spans(kind, fixes) {
  const groups = [], isStorm = kind === "storm";
  for (const one of [...fixes].sort((a, b) => a.time - b.time)) {
    const fix = { ...one, time: isStorm ? one.time : Math.floor(one.time / DAY) * DAY }, group = groups.at(-1), last = group?.at(-1);
    if (!last) { groups.push([fix]); continue; }
    if (fix.time === last.time) {
      if (!isStorm) fix.size = larger(last.size, fix.size);
      group[group.length - 1] = fix;
    } else if (fix.time - last.time <= DAY && (!isStorm || fix.place.reduce((sum, v, k) => sum + v * last.place[k], 0) > 0.9)) {
      // More than 25° in a day is not a storm's movement but a mistake.
      group.push(fix);
    } else groups.push([fix]);
  }
  return groups.filter((group) => !isStorm || group.length > 1)
    .map((group) => ({ start: group[0].time, end: group.at(-1).time + (isStorm ? 0 : DAY), fixes: group }));
}
const larger = (a, b) => (a === null ? b : b === null ? a : Math.max(a, b));

/** One event: its source's name, and the places and dates of its reports. */
export class Report {
  /** hectares: the largest burned area reported, to choose between fires. sources: who reported it, as EONET abbreviates them, such as GDACS. */
  constructor({ id, name, kind, sources = [], fixes }) {
    Object.assign(this, { id, name, kind, sources, spans: spans(kind, fixes) });
    this.hectares = kind === "fire" ? fixes.reduce((most, { size }) => Math.max(most, size ?? 0), 0) : 0;
  }

  /** An event with only a date is on screen for a day. At the fastest speed that is too short to read. */
  isReadable(secondsPerDay) { return this.kind === "storm" || secondsPerDay >= 5; }

  #span(time) { return this.spans.find((one) => one.start <= time && time <= one.end); }

  /** What the reports up to that time say of it, and nothing they do not say: { kind, strength, isSouth } or { kind, size }.
   *  Between two reports of a storm the earlier one counts. */
  mark(time) {
    if (this.kind === "storm") {
      const last = this.#span(time)?.fixes.findLast((fix) => fix.time <= time), size = last?.size ?? null;
      return { kind: "storm", strength: size === null ? "unknown" : size >= HURRICANE ? "hurricane" : "below", isSouth: (last?.place[1] ?? 0) < 0 };
    }
    // Of all its reports so far, also those from before a day without one.
    const area = this.spans.flatMap((one) => one.fixes).filter((fix) => fix.time <= time).reduce((most, fix) => larger(most, fix.size), null);
    return { kind: "fire", size: area === null ? null : FIRE_SIZES.filter((least) => area >= least).length };
  }

  /** Where the event is reported to be, and how strongly to show it, as { point, strength }. Null at any time without a report. */
  place(time) {
    const span = this.#span(time);
    if (!span) return null;
    const strength = Math.min(Math.min(time - span.start, span.end - time) / FADE, 1);
    const i = Math.max(span.fixes.findLastIndex((fix) => fix.time <= time), 0), a = span.fixes[i], b = span.fixes[i + 1];
    return { point: this.kind === "storm" && b ? between(a, b, time) : a.place, strength };
  }

  /** The storm's reported places up to that time, the newest first, and how old each is from 0 to 1. */
  track(time) {
    const span = this.kind === "storm" && this.#span(time);
    if (!span) return [];
    return span.fixes.filter((fix) => fix.time <= time && time - fix.time < TAIL).slice(-40).reverse().map(({ place, time: then }) => ({ place, age: (time - then) / TAIL }));
  }

  /** The reported places that are at least this far apart on a globe of radius 1, counted from the first. */
  beads(apart) {
    const all = [];
    for (const { place } of this.spans.flatMap((one) => one.fixes)) if (all.every((other) => distance(other, place) >= apart)) all.push(place);
    return all;
  }

  /** The track as a line, in pairs of points: from each reported place to the next, along the great circle, and from the last to where the storm
   *  is shown. Never past that time. The path between two reports is not known. Across a gap, which is at most a day long, the storm is shown on
   *  the same straight path, and that part of the line is apart from the rest. */
  line(time, acrossGaps = false) {
    const span = this.kind === "storm" && this.#span(time);
    if (!span) return [];
    const now = this.place(time).point, oldest = time - TAIL;
    return span.fixes.slice(1).flatMap((b, k) => {
      const a = span.fixes[k];
      if (!(a.time < time && b.time > oldest && (b.time - a.time > CADENCE) === acrossGaps)) return [];
      // The end of the tail moves along the line, so that it never jumps.
      const from = a.time < oldest ? between(a, b, oldest) : a.place, to = b.time > time ? now : b.place;
      const n = Math.max(Math.ceil(distance(from, to) / 0.05), 1), all = Array.from({ length: n + 1 }, (_, i) => mix(from, to, i / n));
      return all.slice(1).map((end, i) => [all[i], end]);
    });
  }

  /** The kind and the name of a title such as "Tropical Cyclone Jenna" or "Wildfire in Ghana". The words are the source's own. */
  get words() {
    for (const kind of TITLES[this.kind]) {
      if (this.name.startsWith(`${kind} `)) return { kind: kind.replace(/ in$/, "").toUpperCase(), name: this.name.slice(kind.length + 1) };
    }
    // Without one, EONET's own category.
    return { kind: this.kind === "storm" ? "SEVERE STORM" : "WILDFIRE", name: this.name };
  }
}
const TITLES = {
  storm: ["Post-Tropical Cyclone", "Potential Tropical Cyclone", "Tropical Cyclone", "Subtropical Storm", "Tropical Storm", "Tropical Depression", "Super Typhoon", "Typhoon", "Hurricane", "Cyclone", "Severe Storm"],
  fire: ["Prescribed Fire", "Wildfire in", "Wildfire"],
};

/** A name on one line or two, as even as they can be, and shorter where that is too little: by whole places, then by words.
 *  width gives that of a text in points. */
export function fold(name, most, width) {
  const folded = (text) => {
    if (width(text) <= most) return [text];
    const cuts = [...text.matchAll(/ /g)].map(({ index }) => [text.slice(0, index), text.slice(index + 1)]).filter((pair) => pair.every((part) => width(part) <= most));
    const wide = (pair) => Math.max(...pair.map(width)), comma = cuts.filter((pair) => pair[0].endsWith(","));
    // After a comma where it can.
    const pairs = comma.length ? comma : cuts;
    return pairs.find((pair) => pairs.every((other) => wide(pair) <= wide(other))) ?? null;
  };
  const whole = folded(name);
  if (whole) return whole;
  for (const mark of [",", " "]) {
    let rest = name;
    for (let cut; (cut = rest.lastIndexOf(mark)) >= 0;) {
      rest = rest.slice(0, cut);
      const short = folded(`${rest.replace(/^[ ,…]+|[ ,…]+$/g, "")}…`);
      if (short) return short;
    }
  }
  const letters = Array.from(new Intl.Segmenter("en").segment(name), (one) => one.segment);
  while (letters.length && width(`${letters.join("")}…`) > most) letters.pop();
  return [`${letters.join("")}…`];
}

/** The app's order: storms, then the largest fires first. */
export const sorted = (reports) => [...reports].sort((a, b) => KINDS.indexOf(a.kind) - KINDS.indexOf(b.kind) || b.hectares - a.hectares || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));

const isWithin = (degrees, most) => Number.isFinite(degrees) && Math.abs(degrees) <= most;
const VERSION = 1, SIZE = (size) => size === null || (Number.isFinite(size) && size > 0);
const TIME = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/;
/** The published list (data/v1/events.json) as { updated, events }, those to choose first at the front, or null if it is not one.
 *  One bad entry does not lose the rest. */
export function read(file) {
  const updated = Date.parse(file?.updated);
  if (file?.version !== VERSION || !Array.isArray(file.events) || !Number.isFinite(updated)) return null;
  const events = [];
  for (const one of file.events) {
    if (typeof one?.id !== "string" || typeof one.name !== "string" || !one.name || !KINDS.includes(one.kind) || !Array.isArray(one.fixes)) continue;
    const fixes = one.fixes.filter((fix) => Array.isArray(fix) && TIME.test(fix[0]) && Number.isFinite(Date.parse(fix[0])) && isWithin(fix[1], 180) && isWithin(fix[2], 90) && SIZE(fix[3]))
      .map(([time, longitude, latitude, size]) => ({ time: Date.parse(time), place: point(latitude, longitude), size }));
    const sources = Array.isArray(one.sources) ? one.sources.filter((source) => typeof source === "string") : [], report = new Report({ ...one, sources, fixes });
    if (report.spans.length) events.push(report);
  }
  return { updated, events: sorted(events) };
}

/** Names those who reported the events, the most frequent first. The best wording that fits, where names count for more than the other words. */
export function credit(events, fits = () => true) {
  const counts = new Map();
  for (const source of events.flatMap((event) => event.sources)) counts.set(source, (counts.get(source) ?? 0) + 1);
  const names = [...counts].sort(([a, n], [b, m]) => m - n || (a < b ? -1 : 1)).map(([name]) => name);
  for (let shown = Math.min(names.length, 3); shown > 0; --shown) {
    const more = names.length - shown, who = `Events: ${names.slice(0, shown).join(", ")}${more ? ` and ${more} more` : ""}`;
    const words = [`${who} via NASA EONET, approximate`, `${who}, NASA EONET, approximate`, `${who} via NASA EONET`].find(fits);
    if (words) return words;
  }
  return "Events: NASA EONET reports, approximate";
}

/** Whether there is anything to show for these layers from start to end. Unknown, so true, until a first list is here. */
export function has(events, layers, start, end, secondsPerDay = 8) {
  if (!events.length) return true;
  const kinds = kindsOf(layers);
  return events.some((event) => kinds.includes(event.kind) && event.isReadable(secondsPerDay) && event.spans.some((span) => span.end > start && span.start < end));
}
