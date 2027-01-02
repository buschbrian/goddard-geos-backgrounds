// Storms and wildfires over the globe, with what their marks mean and who reported them: EventsLayer, EventKey and EventStore of the app.
import { overlap } from "../layout.js";
import { LOOKS } from "../look/style.js";
import { Marks } from "../marks.js";
import { SUBJECTS } from "../playback/subjects.js";
import { CASING, Names } from "./names.js";
import { KEY, RIMS, TYPE, css, inkOf, key, lineInk, overOcean, paint, parts, reach } from "./marks.js";
import { credit, has, kindsOf, read } from "./reports.js";

const AGAIN = 300_000;   // milliseconds for which a list just read is not asked for again. Its address may be cached as long
const HEIGHT = { kind: 14, name: 17 }, BELOW = 0.211;   // of a line, as the app sets it, and the share of the size that is under the letters' foot

let list = null, askedAt = -Infinity, names = null, inks = null, blocks = [], written = "", hush = new Map();
const isForced = (page) => !!SUBJECTS[page.options.get("subject")]?.overlays.includes("events");
const isOn = (page) => isForced(page) || page.options.get("events");
/** Of the data's time. A paused globe gives all the time there is to read. */
const secondsPerDay = (page) => (page.clock.paused ? Infinity : page.clock.pace * 8);

/** The list of the page's own address, kept until a good one comes. Without one there is nothing on the globe, and the menu says so. */
async function load(page) {
  const now = performance.now();
  if (!isOn(page) || now - askedAt < AGAIN) return;
  askedAt = now;
  const fresh = read(await fetch(page.address("events.json")).then((reply) => (reply.ok ? reply.json() : null)).catch(() => null));
  if (fresh) list = fresh;
  tell(page);
  page.refresh();
  page.redraw();
}

/** Whether the days that play have an event that this layer shows. */
function isEmpty(page) {
  const { slots } = page.clock;
  return !!list && slots.length > 0 && !has(list.events, [page.layer], slots[0].time, slots.at(-1).time, secondsPerDay(page));
}
const DAY = new Intl.DateTimeFormat("en-US", { day: "numeric", month: "short", year: "numeric", timeZone: "UTC" });
/** 2 Jan 2027, 04:02 UTC */
export function asOf(time) {
  const part = Object.fromEntries(DAY.formatToParts(time).map(({ type, value }) => [type, value]));
  return `Events as of ${part.day} ${part.month} ${part.year}, ${new Date(time).toISOString().slice(11, 16)} UTC`;
}

function type() {
  const canvas = document.createElement("canvas").getContext("2d");
  const width = (kind) => (text) => { set(canvas, kind); return Math.ceil(canvas.measureText(text).width); };
  return { kind: { height: HEIGHT.kind, width: width("kind") }, name: { height: HEIGHT.name, width: width("name") } };
}
/** The letters of an event's words. */
function set(c, kind) {
  const { size, weight, isItalic, spacing } = TYPE[kind];
  c.font = `${isItalic ? "italic " : ""}${Marks.font({ size, weight })}`;
  c.letterSpacing = `${spacing}px`;
}

/** The inks that stand clear of the data's colors, in the theme and palette on screen. */
function mix(page) {
  const { colors } = page, { theme } = page.look;
  if (inks?.colors === colors && inks.theme === theme) return inks;
  const { page: behind, ocean, isDay = false } = LOOKS[theme] ?? LOOKS.night, under = [overOcean(colors, ocean)], storm = inkOf("storm", under, isDay);
  return (inks = { colors, theme, page: behind, storm, fire: inkOf("fire", under, isDay), line: lineInk(storm, behind, isDay) });
}

const svg = (mark, ink) => {
  const r = reach(mark);
  return `<svg viewBox="${-r} ${-r} ${2 * r} ${2 * r}" width="${2 * r}" height="${2 * r}" aria-hidden="true">${parts(mark)
    .map(({ d, line }) => `<path d="${d}" ${line ? `fill="none" stroke="${css(ink)}" stroke-width="${line}"` : `fill="${css(ink)}"`}/>`).join("")}</svg>`;
};
/** The key, the credit and the age of the list, beside the sources and in the tour's line. */
function tell(page) {
  const layer = page.layer, kinds = layer ? kindsOf([layer]) : [], wanted = list && page.colors && isOn(page) ? list.events.filter((event) => kinds.includes(event.kind)) : [];
  const ink = wanted.length ? mix(page) : null, all = wanted.length ? key(kinds) : [], now = JSON.stringify([layer, list?.updated, wanted.length, ink && [ink.storm, ink.fire], page.size.width]);
  if (now === written) return;
  written = now;
  // In the words that fit on one line of the narrower of the two places.
  const room = Math.min(page.size.width - 32, 320), c = document.createElement("canvas").getContext("2d");
  c.font = Marks.font({ size: 13, weight: 400 });
  const marks = all.map(({ mark, word }) => `<span class="mark">${svg(mark, ink[mark.kind])}${word}</span>`).join(" ");
  for (const block of blocks) {
    block.hidden = !wanted.length;
    if (!wanted.length) continue;
    block.querySelector(".key").innerHTML = `<span>${KEY.title}</span> ${marks}`;
    block.querySelector(".credit").textContent = credit(wanted, (text) => c.measureText(text).width <= room);
    block.querySelector(".as-of").textContent = asOf(list.updated);
  }
  arranged(page);
}
/** Where there is no room for all of it, its age is only in the menu. */
function arranged(page) {
  const [block] = blocks;
  if (!block || block.hidden) return;
  block.classList.remove("short");
  if (page.isNarrow || !page.fits("sources")) block.classList.add("short");
}

/** What covers the globe: words and panes of the page, in which nothing of an event shows. */
function covers(page, marks) {
  const own = page.slots.tour.getBoundingClientRect(), same = (box) => box.top === own.top && box.width === own.width && box.height === own.height;
  // The tour's words are in a shade over the whole width, and only they are in the way.
  const extra = [...document.querySelectorAll(page.isTour ? "#menu, .list, [data-slot=tour] p" : "#menu, .list")].filter((one) => one.checkVisibility({ visibilityProperty: true }));
  return [...marks.page().filter((box) => !same(box)), ...extra.map((one) => one.getBoundingClientRect())];
}

function strokes(c, all, color, more) {
  const lines = new Map();
  for (const one of all) { const width = one.width + 2 * more; lines.set(width, [...(lines.get(width) ?? []), one]); }
  Object.assign(c, { strokeStyle: color, lineCap: "round", lineJoin: "round" });
  for (const [width, own] of lines) {
    c.lineWidth = width;
    c.beginPath();
    let last = null;
    for (const { from, to } of own) {
      if (!last || last.x !== from.x || last.y !== from.y) c.moveTo(from.x, from.y);
      c.lineTo(to.x, to.y);
      last = to;
    }
    c.stroke();
  }
}
/** One line of words over the same rim as the marks. */
function say(c, { text, type, x, y }, ink, behind) {
  set(c, type);
  Object.assign(c, { textAlign: "center", textBaseline: "alphabetic", lineJoin: "round", fillStyle: css(ink) });
  const foot = y + HEIGHT[type] / 2 - BELOW * TYPE[type].size;
  for (const [width, alpha] of RIMS) { c.lineWidth = 2 * width; c.strokeStyle = css(behind, alpha); c.strokeText(text, x, foot); }
  c.fillText(text, x, foot);
}

function drawAll(page, marks, shown, boxes, elapsed) {
  const { context: c } = marks, ink = mix(page), claims = (box) => marks.claim(box, "event") || boxes.some((one) => overlap(box, one, 2));
  // A name that meets the home's goes, where that did not say beforehand where it is. The symbols never do.
  const before = hush;
  hush = new Map();
  for (const one of shown) {
    const isFree = !one.box || one.opacity === 0 || claims(one.box), was = before.get(one.event.id) ?? +isFree;
    hush.set(one.event.id, Math.min(Math.max(was + (isFree ? elapsed : -elapsed) / 0.3, 0), 1));
    if (one.markOpacity > 0) one.boxes.forEach(claims);
  }
  c.save();
  // Nothing shows through a pane, which does not blur what is on this canvas.
  c.beginPath();
  c.rect(0, 0, page.size.width, page.size.height);
  for (const { left, top, right, bottom } of boxes) { c.moveTo(left, top); c.lineTo(left, bottom); c.lineTo(right, bottom); c.lineTo(right, top); c.closePath(); }
  c.clip();
  // Under every name and mark, and for each storm all of the casing under all of the ink.
  for (const { line, beads, markOpacity } of shown) {
    if (!line.length || !markOpacity) continue;
    c.globalAlpha = markOpacity;
    strokes(c, [...line, ...beads], css(ink.page), CASING);
    strokes(c, [...line, ...beads], css(ink.line), 0);
  }
  for (const { event, mark, anchor, opacity, markOpacity, leader, words } of shown) {
    const own = ink[event.kind], said = opacity * hush.get(event.id);
    if (leader && said > 0) { c.globalAlpha = said; strokes(c, [leader], css(ink.page), CASING); strokes(c, [leader], css(own), 0); }
    if (markOpacity > 0) {
      c.save();
      c.globalAlpha = markOpacity;
      c.translate(anchor.x, anchor.y);
      paint(c, mark, own, ink.page);
      c.restore();
    }
    if (said > 0) { c.globalAlpha = said; for (const line of words) say(c, line, own, ink.page); }
  }
  c.restore();
}

const boxed = ({ left, top, right, bottom }) => ({ x: left, y: top, width: right - left, height: bottom - top });
const sided = ({ x, y, width, height }) => ({ left: x, top: y, right: x + width, bottom: y + height });

export default {
  id: "events",
  options: [
    { id: "events", group: "On the Globe", order: 10, kind: "switch", key: "v", default: true, enabled: (page) => !isForced(page), isChecked: isOn,
      name: (page) => `Storms and Wildfires${isOn(page) && isEmpty(page) ? " (none now)" : ""}`,
      words: (page) => (!isOn(page) ? "Reported events, from NASA EONET" : list ? `${asOf(list.updated)}, from NASA EONET` : "There is no list of events now") },
  ],
  mount(page) {
    names = new Names(type());
    for (const slot of ["sources", "tour"]) {
      const block = document.createElement("div");
      block.className = "events";
      block.hidden = true;
      block.innerHTML = '<p class="key"></p><p class="credit"></p><p class="as-of"></p>';
      page.slots[slot][slot === "sources" ? "prepend" : "append"](block);
      blocks.push(block);
    }
    // For the names of cities: each event's words, and the boxes of its symbol and then of its track, as Names.update in js/places/names.js takes them.
    page.events = { shown: [], get credit() { return blocks[0].hidden ? "" : blocks[0].querySelector(".credit").textContent; } };
    page.options.on("*", () => { load(page); tell(page); });
    load(page);
  },
  layer(page) { load(page); tell(page); },
  look: tell,
  arranged(page) { tell(page); arranged(page); },
  draw(page, marks) {
    const { at, pair, look, elapsed } = page.moment;
    page.events.shown = [];
    if (!list || !page.colors || !isOn(page)) { if (names.shown.length) names = new Names(names.type); return hush.clear(); }
    const ratio = look.pixelRatio, kept = page.places?.kept, boxes = covers(page, marks);
    names.update({
      events: list.events, layers: [page.layer], time: at, secondsPerDay: secondsPerDay(page), strength: pair ? 1 : 0, isMoving: page.camera.isFlying, kept: kept && sided(kept),
      view: {
        disc: { x: look.center[0] / ratio, y: look.center[1] / ratio, radius: look.radius / ratio }, see: ([x, y, z]) => page.sight.project({ x, y, z }), latitude: look.latitude,
        radius: page.disc.radius * look.zoom, screen: { left: 0, top: 0, right: page.size.width, bottom: page.size.height }, covers: boxes,
      },
    }, performance.now() / 1000);
    const shown = pair ? names.shown : [];
    page.events.shown = shown.map((one) => ({ box: one.box && boxed(one.box), opacity: one.box ? one.opacity : 0, marks: one.boxes.map(boxed), markOpacity: one.markOpacity }));
    if (!shown.length) hush.clear();
    else marks.in("event", () => drawAll(page, marks, shown, boxes, elapsed));
  },
  /** A name on its way in or out, also while the page is paused. */
  isMoving: () => !!names?.isSettling || [...hush.values()].some((value) => value > 0 && value < 1),
};
