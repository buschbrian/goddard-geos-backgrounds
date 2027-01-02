// The tour as the page runs it: its button, its words, and the camera while it is on. Where it goes is in ../tour.js, and what it says in words.js.
import { slots as slotsOf } from "../fields.js";
import { NARROW } from "../layout.js";
import { FIRST, readCities } from "../places/cities.js";
import { bytesOf, size } from "../playback/speed.js";
import { PACE, Tour } from "../tour.js";
import { CARD, before, card, controls, line, why } from "./words.js";

const STAY = 8000, READING = 30_000;   // milliseconds for which the words and controls are there after the last touch, and while "Why here?" is open
let isOn = false, isAwake = false, isAsking = false, way = null, isUnderWay = false, wokeAt = 0, timer = 0, cardTimer = 0, parts, cities = null, isCardDue = false, isFromAddress = false, giveBack = null;

// The date in large and what stands under it are for Only the Date. Otherwise the page keeps its panels, and the tour has one of its own among them.
const WORDS = `<p id="tour-date"><span id="tour-day"></span><span id="tour-hours"></span></p>
<p id="tour-place"></p>
<p id="tour-line"><span id="tour-layer"></span> · A NASA model (GEOS-FP, NASA Goddard), not a measurement · Not made or endorsed by NASA</p>`;
const PANEL = `<section id="tour-panel" class="glass" data-glass="panel" aria-label="Tour" hidden>
<div id="tour-card" role="status"></div><div id="tour-at"></div><div id="tour-why" hidden></div><p id="tour-credit"></p>
<div id="tour-buttons"><button id="tour-next" type="button"></button><button id="tour-ask" type="button" aria-expanded="false" aria-controls="tour-why"></button></div></section>`;

const put = (element, words) => { if (element.textContent !== words) element.textContent = words; };
/** A paragraph, or a span, for each. They stay the same elements while the words are the same. */
function fill(element, tag, all) {
  while (element.children.length > all.length) element.lastChild.remove();
  while (element.children.length < all.length) element.append(document.createElement(tag));
  all.forEach((words, i) => put(element.children[i], words));
}

/** Beside the tour's column in a small window the place is in the middle of what the column leaves. On a phone the globe keeps between the words above and below it, as it does outside the tour. */
function room({ disc: { radius, y }, size: { width, height }, isNarrow, column = 0 }) {
  if (!isNarrow) return { radius, width: width - column, height, aside: column / 2 / width };
  const [top, bottom] = [document.getElementById("head").getBoundingClientRect().bottom, document.getElementById("foot").getBoundingClientRect().top];
  return { radius, width, height, most: Math.max((bottom - top) / 2, radius * 1.04), lift: 0.5 - y / height };
}
const where = (page) => way?.view(page.clock.position, room(page), page.camera.isCalm);
/** Three days have only two places or three. On a phone ten are enough to fetch, unless more are chosen. */
const daysOf = (page) => (innerWidth < NARROW ? Math.max(page.options.get("days"), 10) : 30);
function invitation(page) {
  if (isOn) return "Back to the whole globe";
  const fields = slotsOf(page.index?.fields ?? [], daysOf(page)), bytes = bytesOf(fields);
  return before(fields.length || daysOf(page) * 8) + (bytes ? ` Fetches about ${size(bytes)} on the way.` : "");
}
/** The public list, never a person's own. The first of them until the rest are read. */
async function readNames() {
  if (cities) return;
  cities = FIRST;
  const reply = await fetch(new URL("resources/cities.txt", document.baseURI)).catch(() => null);
  if (reply?.ok) cities = readCities(await reply.text()).most;
}

/** From here on. It sets out once the first place is known. */
function setOut(page) {
  if (!page.reel) return;
  way = page.reel.tour = new Tour(page.clock.slots, page.clock.position);
  isUnderWay = false;
}
/** Shows the words and controls for a while. */
function wake(page) {
  if (!isAwake) wokeAt = performance.now();
  isAwake = true;
  document.body.classList.remove("tour");
  clearTimeout(timer);
  timer = setTimeout(sleep, isAsking ? READING : STAY, page);
  show(page);
}
function sleep(page) {
  clearTimeout(timer);
  // Not while someone reads the menu, or the mouse rests on a button.
  if (isOn && (page.menu.isOpen || (matchMedia("(hover: hover)").matches && document.querySelector("#tour-panel:hover, #bar:hover")))) return void (timer = setTimeout(sleep, STAY, page));
  isAwake = false;
  ask(page, false);
  document.body.classList.toggle("tour", isOn);
  show(page);
}
/** The tour's panel: where it is and why, and after a touch its buttons. It gives way to the menu. */
function show(page) { parts.panel.hidden = !isOn || page.menu.isOpen || (!isAwake && page.options.get("only-date")); }
function ask(page, isIt) {
  isAsking = isIt;
  parts.why.hidden = !isIt;
  parts.ask.setAttribute("aria-expanded", isIt);
  page.redraw();
}
function sayCard(page, isIt) {
  clearTimeout(cardTimer);
  isCardDue = false;
  parts.card.classList.toggle("on", isIt);
  fill(parts.card, "p", isIt ? card(page.layer ?? page.options.get("layer"), matchMedia("(pointer: coarse)").matches) : []);
}

function start(page) {
  if (isOn) return;
  page.isTour = isOn = true;
  page.clock.pace = PACE;
  document.body.classList.add("touring");
  readNames();
  sleep(page);
  isCardDue = !page.options.get("only-date");
  const days = daysOf(page), isLonger = page.options.get("days") !== days, isShown = !!page.layer;
  // Asked for by the address, before there is a layer, it begins with that.
  if (isShown && page.clock.paused) page.pause(false);
  if (isLonger) giveBack = page.options.lend("days", days);
  else if (isShown) setOut(page);
  page.refresh();
  page.redraw();
}
/** Back to the page as it was, at the speed and with the days that were chosen. Someone who takes hold of the globe keeps the view. */
function end(page, keepsView) {
  if (!isOn) return;
  page.isTour = isOn = false;
  way = null;
  if (page.reel) page.reel.tour = null;
  page.clock.pace = null;
  document.body.classList.remove("touring");
  sayCard(page, false);
  sleep(page);
  if (!keepsView) page.seeWhole();
  giveBack?.();
  giveBack = null;
  page.refresh();
  page.redraw();
}

/** What the tour does now, in words. */
function say(page) {
  const now = way?.now;
  if (!now) return void (fill(parts.place, "span", []), fill(parts.at, "p", [page.status]));
  const about = { slots: page.clock.slots, layer: page.layer, cities, isGliding: now.isGliding || (page.camera.isFlying && !now.stays) }, all = line(now, about);
  fill(parts.place, "span", all);
  fill(parts.at, "p", [all.slice(0, 2).join(" · "), ...all.slice(2)]);
  if (isAsking) fill(parts.why, "p", why(now, about));
  const names = controls(now);
  put(parts.next, names.next);
  put(parts.ask, names.why);
  // The card comes when the first place is behind it, not on the way there.
  if (!isCardDue || !now.place || !isUnderWay || page.camera.isFlying) return;
  sayCard(page, true);
  cardTimer = setTimeout(() => { sayCard(page, false); page.redraw(); }, CARD * 1000);
}

export default {
  id: "tour",
  options: [
    { id: "tour", group: "Playback", order: 20, kind: "action", closes: true, name: (page) => (page.isTour ? "End tour" : "Tour"), key: "t", bar: { order: 4 },
      words: invitation, run: (page) => (isOn ? end(page) : start(page)) },
    { id: "only-date", group: "Playback", order: 21, kind: "switch", name: "Only the Date", words: "On tour, leaves the globe and the date", default: false },
  ],
  mount(page) {
    page.slots.tour.insertAdjacentHTML("beforeend", WORDS);
    page.slots.sheet.insertAdjacentHTML("beforeend", PANEL);
    const ids = { card: "card", day: "day", hours: "hours", place: "place", layer: "layer", panel: "panel", at: "at", why: "why", next: "next", ask: "ask", credit: "credit" };
    parts = Object.fromEntries(Object.entries(ids).map(([name, id]) => [name, document.getElementById(`tour-${id}`)]));
    parts.next.onclick = () => { const now = way?.now; if (now) page.seek(page.clock.slots[now.nextDay].time); };
    parts.ask.onclick = () => { ask(page, !isAsking); wake(page); };
    const match = () => document.body.classList.toggle("only-date", page.options.get("only-date"));
    page.options.on("only-date", (isIt) => { match(); if (isIt) sayCard(page, false); });
    match();
    if (page.asked.has("tour")) { isFromAddress = true; start(page); }
  },
  layer(page, name, index) {
    put(parts.layer, page.layers[name].name);
    if (!index) way = null;
    else if (isOn) setOut(page);
  },
  /** Where the camera stands now, or null while it is the page's own. */
  view(page) {
    way?.follow(page.clock.position);
    const stop = where(page);
    if (stop && !isUnderWay) {
      isUnderWay = true;
      // Opened with the tour, nobody was looking at another place, so there is no way to show.
      page.camera.fly(page.view(), () => where(page) ?? page.view(), 4, page.camera.isCalm || isFromAddress);
      isFromAddress = false;
    }
    return stop;
  },
  isStill: () => isOn,
  frame(page, { label }) {
    if (!isOn) return;
    // The day and the hours, each on a line of its own where there is no room for both.
    const [first, second = ""] = (label || page.status).split("  ");
    put(parts.day, first);
    put(parts.hours, second);
    show(page);
    put(parts.credit, ["GEOS-FP, NASA Goddard", "Not made or endorsed by NASA", page.events?.credit].filter(Boolean).join(" · "));
    say(page);
  },
  /** In the tour the first touch only brings the words back. */
  touch(page) {
    const isFirst = isOn && !(isAwake && performance.now() - wokeAt > 600);
    if (isOn) wake(page);
    return isFirst;
  },
  stir(page) { if (isOn) wake(page); },
  steered(page) { end(page, true); },
  leave(page) {
    if (!isOn) return false;
    end(page);
    return true;
  },
};
