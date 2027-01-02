// City names over the globe, a person's own cities and the home. Ported from PlacesLayer, Cities, HomeValues and Flight of the app.
import { apart, scale } from "../camera.js";
import { TILTS, tiltShowing } from "../look/style.js";
import { Art } from "./art.js";
import { DENSITIES, FIRST, isCrowded, isSame, place, readCities } from "./cities.js";
import { Flight } from "./flight.js";
import { adding, changingHome, keepOwn, note, readOwn } from "./home.js";
import { List } from "./list.js";
import { Names } from "./names.js";
import { Pane } from "./pane.js";
import { HomeValues } from "./values.js";
import { MENU } from "./words.js";

/** Points a second that the ground crosses the screen on a glide, from which names cannot be read, and under which they come back. */
const RUSHES = 160, RESTS = 90, AROUND = 10;
let lists = { own: [], few: FIRST.slice(0, 16), standard: FIRST, many: FIRST, most: FIRST }, own = [], names = null, flight = null, last = null, time = 0, isRushing = false, now = null;
let values, pane, list, art;

const home = () => own.find((one) => one.isHome);
/** Where the globe is going or staying, or will go next. */
const goal = () => flight && (flight.next ?? (flight.isReturning ? null : flight.place));
const box = ({ x, y, width, height }) => ({ left: x, top: y, right: x + width, bottom: y + height });
const unbox = ({ left, top, right, bottom }) => ({ x: left, y: top, width: right - left, height: bottom - top });

/** Another list, density or city: everything is laid out anew. */
function build(page) {
  const density = page.options.get("cities");
  names = page.options.get("names") ? new Names({ cities: lists[density], own, isCrowded: isCrowded(density), measure: art.measure }) : null;
}
function takeOwn(page) {
  const before = home();
  own = readOwn(page.options.get("own"));
  if (before && home() && isSame(before, home())) values.home = home();
  else match(page);
  build(page);
}
const match = (page, index = page.index) => values.match(home() ?? null, page.layer, index, lists.most);
const keep = (page, cities) => page.options.set("own", keepOwn(cities));

/** The views of the whole globe, where there is a choice of them: the one that is on, and the one that shows a city. */
function views(page, { latitude }) {
  const tilt = page.options.get("from");
  return TILTS[tilt] ? [TILTS[tilt], TILTS[tiltShowing(tilt, latitude)]] : [TILTS.south, TILTS.south];
}
/** A home that the view from here hardly shows brings another view with it. */
function showHome(page) {
  const tilt = page.options.get("from"), city = home();
  if (TILTS[tilt] && city) page.options.set("from", tiltShowing(tilt, city.latitude));
  page.options.set("names", true);
}
function add(page, { name, latitude, longitude, isHome }) {
  const all = adding(place(name, latitude, longitude, isHome), own);
  keep(page, all);
  page.options.set("names", true);
  if (all.at(-1).isHome) showHome(page);
}
function removeAt(page, i) {
  const all = own.toSpliced(i, 1);
  // Without any, Only Yours would leave the globe with no names and no way to see why.
  if (!all.length && page.options.get("cities") === "own") page.options.set("cities", "standard");
  if (isSame(goal(), own[i])) flyBack(page);
  keep(page, all);
}

function setOut(page, city) {
  const { latitude, height } = page.view(), from = { east: page.camera.east, latitude, height };
  flight = new Flight(city, { from, usual: page.camera.usual, isCut: page.camera.isCalm });
}
/** Chosen again, it goes back early. From one city to another it goes by way of the whole globe. */
function fly(page, city) {
  if (isSame(city, goal())) return flyBack(page);
  // The tour ends by its own button's way, and its glide home with it.
  if (page.isTour) page.options.option("tour")?.run(page);
  if (page.camera.isMoving) page.camera.steer({}, 0, true);
  if (!flight) setOut(page, city);
  else {
    const isHere = isSame(city, flight.place);
    flight.next = isHere ? null : city;
    if (flight.isReturning === isHere) flight.turnAround();
  }
  page.refresh();
  page.redraw();
}
function flyBack(page) {
  if (!flight) return;
  flight.next = null;
  if (!flight.isReturning) flight.turnAround();
  page.refresh();
  page.redraw();
}
function land(page) {
  const { next, from } = flight;
  flight = null;
  page.camera.opacity = 1;
  if (next) setOut(page, next);
  else if (from.height !== page.camera.height || from.latitude !== page.camera.usual) page.seeWhole();
  page.refresh();
}

/** What Names takes, from what the page has for this frame. */
function lookOf(page, { look, sight }) {
  const { center, radius, distance, latitude, pixelRatio: ratio } = look;
  return { x: center[0] / ratio, y: center[1] / ratio, radius: radius / ratio, distance, latitude, usual: page.camera.usual, see: sight.project, width: page.size.width, height: page.size.height };
}
/** On its way by itself, as in the tour, the globe may turn too fast to read names. In a hand it may not: then they stay with it. */
function rushes(page, elapsed) {
  const view = page.view(), before = last;
  last = view;
  if (!before || !(elapsed > 0)) return isRushing;
  const pace = (apart(before, view) * (Math.PI / 180) * scale(view.height, page.disc.radius) + Math.abs(Math.log(view.height / before.height)) * page.disc.radius) / elapsed;
  return (isRushing = !page.camera.isHeld && (page.isTour || page.camera.isFlying) && pace > (isRushing ? RESTS : RUSHES));
}

const hasHome = () => !!home();
const heading = MENU.own;

export default {
  id: "places",
  options: [
    { id: "names", group: "On the Globe", order: 10, kind: "switch", name: MENU.names, key: "l", default: true },
    { id: "cities", group: "On the Globe", order: 60, kind: "one", name: MENU.density, default: "standard", enabled: (page) => page.options.get("names"),
      values: () => DENSITIES.map(({ id, name }) => ({ value: id, name, isOff: id === "own" && !own.length })) },
    { id: "own-list", group: "On the Globe", order: 70, kind: "view", name: MENU.own, heading, isHidden: () => !own.length,
      build: (page) => { list ??= new List({ change: page.refresh, fly: (city) => { page.menu.close(); fly(page, city); }, home: (i) => { keep(page, changingHome(i, own)); showHome(page); }, remove: (i) => removeAt(page, i) }); return list.element; },
      update: (page) => list.update(own, {
        goal: goal(), value: said(page), series: values.series, time: page.moment?.time, slots: page.clock.slots }) },
    { id: "home-value", group: "On the Globe", order: 71, kind: "switch", name: MENU.value, heading, default: true, isPrivate: true, isHidden: () => !hasHome() },
    { id: "set-home", group: "On the Globe", order: 72, kind: "action", closes: true, name: () => (hasHome() ? MENU.change : MENU.set), key: "h", heading, run: () => pane.open(true) },
    { id: "add-city", group: "On the Globe", order: 73, kind: "action", closes: true, name: MENU.add, key: "a", heading, run: () => pane.open(false) },
    // G, the app's key for it, turns the globe here.
    { id: "fly-home", group: "On the Globe", order: 74, kind: "action", closes: true, name: MENU.home, key: "f", heading, isHidden: () => !hasHome(), run: (page) => hasHome() && fly(page, home()) },
    { id: "fly-back", group: "On the Globe", order: 75, kind: "action", closes: true, name: MENU.back, heading, isHidden: () => !goal(), run: flyBack },
    // Kept in this browser only. An option of this kind is never in a link, and is not read from one.
    { id: "own", group: "On the Globe", kind: "data", default: [], accepts: Array.isArray },
  ],

  mount(page) {
    art = new Art();
    pane = new Pane(page.slots.sheet, { cities: () => lists.most, advice: (city) => views(page, city), done: (city) => add(page, city) });
    values = new HomeValues({
      load: (layer) => fetch(page.address(`${layer}/places.bin`)).then(async (reply) => (reply.ok ? new Uint8Array(await reply.arrayBuffer()) : null)),
      onChange() { page.homeSeries = values.series; page.refresh(); page.redraw(); },
    });
    // They would stand in one place.
    new MutationObserver(() => { if (page.menu.isOpen) pane.close(); }).observe(page.menu.element, { attributeFilter: ["hidden"] });
    takeOwn(page);
    page.options.on("own", () => takeOwn(page));
    for (const id of ["names", "cities"]) page.options.on(id, () => build(page));
    page.cities = lists.most;
    fetch(new URL("../../resources/cities.txt", import.meta.url)).then((reply) => (reply.ok ? reply.text() : Promise.reject(new Error(reply.status)))).then((text) => {
      lists = readCities(text);
      page.cities = lists.most;
      build(page);
      if (hasHome()) match(page);
      page.redraw();
    }).catch((error) => console.warn(`The list of cities could not be read: ${error.message}`));
  },
  layer(page, name, index) { match(page, index); },

  /** Where the globe is seen from during a visit. */
  view(page) {
    const before = time;
    time = performance.now() / 1000;
    if (!flight) return null;
    const elapsed = time - before;
    return flight.advance(elapsed > 0.25 ? 1 / 60 : elapsed, page.clock.longitude);
  },
  isMoving: () => !!flight || !!names?.isFading || art.waits,
  steered(page) { if (flight) { flight = null; page.refresh(); } },
  leave(page) {
    if (pane.isOpen) { pane.close(); return true; }
    if (!flight) return false;
    flyBack(page);
    return true;
  },

  frame(page, moment) {
    if (flight && page.isTour) flight = null;
    if (flight?.isOver) land(page);
    values.follow(page.reel, page.clock.slots, page.clock.nearest);
    if (page.menu.isOpen && list && moment.time !== now?.time) page.menu.refresh();
    const visit = flight?.visit ?? (rushes(page, moment.elapsed) ? { place: null, share: 0, isMoving: true } : null), look = lookOf(page, moment), { layer } = page;
    now = { time: moment.time, visit, look, at: page.camera.isCalm ? null : (now?.at ?? 0) + moment.elapsed };
    page.homeName = null;
    if (!names) return;
    names.note = hasHome() && layer && page.options.get("home-value") && !(moment.waits && !moment.pair) ? note(layer, page.layers[layer].top, values.at(moment.time)) : null;
    names.giveWay(look, page.eventsShown ?? [], { visit, at: now.at });
    const kept = names.kept(look, visit);
    /** The room of the home's name, or of the city visited, for the names of events to keep clear of. */
    page.homeName = kept && box(kept);
  },
  draw(page, marks) {
    if (!names) return void (art.waits = false);
    const { look, visit, at } = now;
    if (page.homeName) marks.in("home", () => marks.claim(page.homeName, "home"));
    marks.in("city", () => {
      const taken = marks.taken, events = taken.filter((one) => one.rank === "event").map((one) => ({ box: unbox(one.box), opacity: 1, marks: [], markOpacity: 1 }));
      const panes = [document.getElementById("head"), ...page.slots.sheet.children].filter((one) => one.checkVisibility({ visibilityProperty: true })).map((one) => one.getBoundingClientRect());
      // Close in, the words of the page stand on panes that reach this much further.
      const around = document.body.classList.contains("close") ? AROUND : 0;
      const blocks = [...taken.filter((one) => one.rank === "page").map((one) => one.box), ...panes].map((one) => unbox({ left: one.left - around, top: one.top - around, right: one.right + around, bottom: one.bottom + around }));
      const shown = names.update(look, { visit, at, events, blocks });
      art.begin(page.look.theme);
      if (shown.length) art.draw(marks.context, shown);
      else art.waits = false;
    });
  },
};

/** The value at home in the field that the date names, in words. */
function said(page) {
  const { layer, moment } = page;
  return layer && moment?.time ? note(layer, page.layers[layer].top, values.at(moment.time)).text : "—";
}
