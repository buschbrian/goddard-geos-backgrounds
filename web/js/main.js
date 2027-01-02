// The shell: it reads the lists, keeps the clock and the camera, and draws. What can be seen or chosen beyond that is in the folders that features.js names.
import { Camera, WHOLE, disc, lowest, scale } from "./camera.js";
import { Clock, SECONDS_PER_FIELD } from "./clock.js";
import { FEATURES, caller } from "./features.js";
import { daysFor, index, kind, label, slots, timeOf } from "./fields.js";
import { Globe } from "./globe.js";
import { LAYERS } from "./layers.js";
import { NARROW, between, clears, room } from "./layout.js";
import { Marks } from "./marks.js";
import { Bar, Menu } from "./menu.js";
import { Options } from "./options.js";
import { Core, Reel } from "./reel.js";
import { sight } from "./sight.js";
import { isWriting, steer } from "./steer.js";

const $ = (id) => document.getElementById(id);
const canvas = $("globe"), clock = new Clock(), camera = new Camera(), parts = caller(FEATURES);
const base = new URL(document.querySelector("meta[name=data-base]").content + "v1/", document.baseURI);
// Where to start, for a picture of one time: ?layer=rain&at=20261231_1630
const asked = new URLSearchParams(location.search);
let when = timeOf(asked.get("at")), globe, core, frame = 0, last = 0, isDrawn = false, isBroken = false, isAsked = Number.isFinite(when), later = Infinity, alarm = 0, placed = { key: "" };

/** What every part is given. README.md lists it. */
const page = {
  clock, camera, asked, layers: LAYERS, names: [], layer: null, index: null, reel: null, core: null, globe: null,
  slots: Object.fromEntries([...document.querySelectorAll("[data-slot]")].map((slot) => [slot.dataset.slot, slot])),
  size: { width: 0, height: 0, ratio: 1 }, disc: { radius: 0, x: 0, y: 0 }, sight: null, moment: null,
  pace: SECONDS_PER_FIELD, pixelRatio: () => devicePixelRatio, isTour: false, isHome: true, status: "",
  get look() { return globe.look; },
  get colors() { return globe.colors; },
  get isNarrow() { return page.size.width < NARROW; },
  /** The address of a file of the data, such as "events.json" or "salt/places.bin". */
  address: (path) => new URL(path, base).href,
  choose(name) { if (!page.options.set("layer", name, false)) return; if (page.layer !== name) show(name); },
  /** Reads the layer's list again, for new fields. The time on screen stays. */
  reload: () => page.layer && show(page.layer, true),
  /** The old look stays until the new one is ready. Then the globe, the page's colors, the marks and the menu change in one frame. */
  async setLook(look) {
    await globe.setLook(look);
    parts.each("look", page);
    page.refresh();
    redraw();
  },
  view: () => camera.view(clock.longitude),
  /** Glides to { longitude, latitude, height }, or to a view that moves, given as a function. */
  fly(to, least) { camera.fly(page.view(), typeof to === "function" ? to : () => to, least); redraw(); },
  seeWhole() {
    const to = { longitude: page.view().longitude, latitude: camera.usual, height: WHOLE };
    page.fly(to);
  },
  /** As the button does: whatever moves the globe by itself ends too. */
  whole() { if (!parts.first("leave", page)) page.seeWhole(); },
  seek(time) { clock.seek(time); last = 0; redraw(); },
  pause(isPaused) {
    if (isPaused) clock.stop();
    else clock.paused = false;
    last = 0;
    page.refresh();
    redraw();
  },
  /** The values of cells (cellOf in cells.js) in the field nearest in time, as { time, values }. Null while it is not here. */
  async values(cells) {
    const { reel } = page, i = clock.nearest, time = clock.slots[i]?.time, values = await reel?.values(i, cells);
    return values && page.reel === reel ? { time, values } : null;
  },
  link: () => page.options.link({ ...(clock.paused && page.moment?.time && { at: nameOf(page.moment.time) }), ...(page.isTour && { tour: "" }) }),
  /** Whether a slot is clear of the whole globe, of the other slots and of the controls. */
  fits(name) {
    const box = page.slots[name].getBoundingClientRect(), others = boxes().filter((one) => one.element !== page.slots[name]).map((one) => one.box);
    return box.width > 0 && clears(box, page.disc, others, page.size.width, page.size.height);
  },
  /** The globe is given its place again, after a part changed what place() answers. */
  arrange() { placed.key = ""; redraw(); },
  /** Another frame after so many seconds at most, also while the page is paused. Ask again in each frame(). */
  redrawIn(seconds) { later = Math.min(later, seconds); },
  refresh() { page.menu.refresh(); page.bar.refresh(); if (globe.hasPost) redraw(); },
  redraw, say,
};
page.options = new Options({ address: location.href, page });
const marks = new Marks(canvas, () => covers().filter((element) => element.checkVisibility({ visibilityProperty: true })).map((element) => element.getBoundingClientRect()).filter((box) => box.width && box.height));

function nameOf(time) { return new Date(time).toISOString().replace(/^(\d+)-(\d\d)-(\d\d)T(\d\d):(\d\d).*/, "$1$2$3_$4$5"); }
function say(words) {
  page.status = words;
  if ($("status").textContent === words) return;
  $("status").textContent = words;
  $("status").hidden = !words;
}
/** What nothing on the globe may lie under: words, controls and every pane. The tour's words are in a shade over the whole width, and only they are in the way. */
const covers = () => [$("head"), ...Object.values(page.slots).filter((slot) => slot !== page.slots.tour), ...page.slots.tour.children, $("bar"), ...document.querySelectorAll("[data-glass]")];
/** The words and controls that can be seen. */
function boxes() {
  return [...Object.values(page.slots), $("bar")].filter((element) => element.checkVisibility({ visibilityProperty: true }))
    .map((element) => ({ element, box: element.getBoundingClientRect() })).filter(({ box }) => box.width && box.height);
}

function place() {
  const box = canvas.getBoundingClientRect(), [width, height] = [box.width, box.height].map((side) => Math.round(side * page.pixelRatio()));
  if (width !== canvas.width || height !== canvas.height || !globe.lines) globe.resize(width, height);
  const isNarrow = box.width < NARROW, held = (isNarrow ? [$("head"), $("foot")] : [...document.querySelectorAll(".clear")]).map((block) => block.getBoundingClientRect());
  const key = [box.width, box.height, ...held.flatMap((r) => [r.left, r.top, r.right, r.bottom])].join();
  page.size = { width: box.width, height: box.height, ratio: canvas.width / Math.max(box.width, 1) };
  if (key === placed.key) return;
  placed.key = key;
  page.disc = parts.pass("place", page, isNarrow ? between(box.width, held[0].bottom, held[1].top) : room(box.width, box.height, held.filter((r) => r.width)));
  parts.each("arranged", page);
}

const floor = () => lowest(page.disc.radius, canvas.clientWidth, canvas.clientHeight);
/** Moves the camera and gives what the globe is drawn with. */
function aim(elapsed) {
  place();
  const stop = parts.first("view", page);
  if (stop && !camera.isFlying) camera.stand(stop, clock.longitude);
  else camera.advance(elapsed, clock.longitude, floor());
  const { width, height, ratio } = page.size, { longitude, latitude, lift, aside, opacity } = page.view(), { radius, x, y, distance, reach } = disc(camera.height, page.disc, width, height, lift, aside);
  canvas.style.opacity = opacity;
  document.body.classList.toggle("close", !camera.isWhole);
  const isHome = camera.isWhole && camera.latitude === camera.usual;
  if (isHome !== page.isHome) { page.isHome = isHome; page.refresh(); }
  return { longitude, latitude, radius: radius * ratio, center: [x * ratio, y * ratio], distance, reach, zoom: WHOLE / camera.height, pixelRatio: ratio, opacity };
}

const put = (id, words) => { if ($(id).textContent !== words) $(id).textContent = words; };
function draw(now) {
  frame = 0;
  if (parts.first("skips", page, now)) return redraw();
  const since = last ? (now - last) / 1000 : 0, elapsed = since > 0.25 ? 1 / 60 : Math.max(since, 0), { reel } = page;
  clock.turning = parts.first("isStill", page) ? 0 : camera.turning;
  const moment = clock.advance(elapsed), { pair } = moment;
  last = now;
  clearTimeout(alarm);
  later = Infinity;
  const look = aim(elapsed);
  globe.draw({ ...(pair && reel.textures(pair)), between: pair?.[2] ?? 0, ...look, sun: parts.first("sun", page, clock.time) ?? null });
  document.body.classList.toggle("lens", globe.isPosted);
  // A date stands only beside its own field. Without one it says so, and while that loads there is none.
  const date = pair ? label(moment.time) : moment.state === "gone" ? `No field for ${label(moment.time)}` : "";
  put("date", date);
  put("kind", pair ? kind(moment.time) : "");
  if (reel) {
    reel.move(clock.index);
    if (!isBroken) say(moment.waits ? `Loading… ${reel.progress}` : "");
  }
  page.sight = sight(look);
  const slot = clock.slots[clock.nearest];
  page.moment = { ...moment, at: clock.time, label: date, slot, field: pair ? slot?.field : undefined, look, sight: page.sight, elapsed, isTour: page.isTour };
  parts.each("frame", page, page.moment);
  marks.begin(page.size, look.opacity);
  parts.each("draw", page, marks);
  marks.end();
  if (!isDrawn && pair) {
    isDrawn = true;
    globe.device.queue.onSubmittedWorkDone().then(() => performance.mark("first-field-drawn"));
  }
  if (!clock.paused || camera.isMoving || parts.first("isMoving", page) || (globe.hasPost && isSettling())) redraw();
  else if (later < Infinity) alarm = setTimeout(redraw, later * 1000);
}
/** Whether a pane, or anything else of the page, is still on its way. */
const isSettling = () => document.getAnimations().some((one) => one.playState === "running" && one.effect?.getComputedTiming().endTime < Infinity);
function redraw() { if (globe?.layer) frame ||= requestAnimationFrame(draw); }

/** Shows a layer, or the same one with another number of days. */
async function show(name, isFresh = false) {
  const isNew = name !== page.layer || isFresh;
  page.layer = name;
  $("name").textContent = LAYERS[name].name;
  $("unit").textContent = LAYERS[name].unit;
  if (Number.isFinite(clock.time)) when = clock.time;
  page.reel?.close();
  page.reel = null;
  clock.take([], null);
  $("date").textContent = $("kind").textContent = $("newest").textContent = "";
  parts.each("layer", page, name, null);
  say("Loading…");
  const read = isNew || page.index?.problem ? await index(page.address(`${name}/index.json`)) : page.index;
  if (page.layer !== name || page.reel) return;
  page.index = read;
  // A link that names a time shows that time, also where the days chosen do not go back so far.
  if (isAsked && !page.isTour) {
    isAsked = false;
    const days = page.options.get("days"), least = daysFor(read.fields ?? [], when, page.options.values("days").map(({ value }) => value).filter((count) => count >= days));
    if (least > days) return void page.options.set("days", least, false);   // and comes here again
  }
  const here = slots(read.fields ?? [], page.options.get("days"));
  globe.setLayer(LAYERS[name]);
  if (here.length) {
    page.reel = new Reel(here, { core, globe, layer: LAYERS[name].core, folder: page.address(`${name}/`), onChange: redraw });
    $("newest").textContent = `Newest field: ${label(here.at(-1).time)}`;
  }
  clock.take(here, page.reel, when);
  parts.each("layer", page, name, read);
  page.refresh();
  redraw();
  if (!page.reel) say(read.problem ?? "No fields of this layer are here.");
}

/** A short press on the globe that does not move it, for the parts that have something there. */
function listenForTaps() {
  let from = null;
  canvas.addEventListener("pointerdown", ({ clientX: x, clientY: y, isPrimary, timeStamp }) => { from = isPrimary && !document.body.classList.contains("tour") ? { x, y, timeStamp } : null; });
  canvas.addEventListener("pointerup", ({ clientX: x, clientY: y, timeStamp }) => {
    if (from && Math.hypot(x - from.x, y - from.y) < 6 && timeStamp - from.timeStamp < 500) parts.first("tap", page, { x, y });
    from = null;
  });
}
/** The one key of each option that has one. */
function listenForKeys() {
  addEventListener("keydown", (event) => {
    if (event.defaultPrevented || event.repeat || event.metaKey || event.ctrlKey || event.altKey || isWriting(event.target)) return;
    const key = event.key.toLowerCase();
    if (key === "o" || key === ",") { event.preventDefault(); parts.each("stir", page); return page.menu.toggle(); }
    for (const option of page.options.all) {
      if (option.key?.toLowerCase() === key) page.menu.press(option);
      else if (option.kind === "one") { const one = page.options.values(option.id).find((one) => one.key?.toLowerCase() === key); if (one) page.menu.press(option, one.value); else continue; }
      else continue;
      return event.preventDefault();
    }
  });
}

async function start() {
  say("Loading…");
  const reading = index(new URL("index.json", base));
  globe = page.globe = await Globe.make(canvas);
  if (!globe) return say("This page needs WebGPU, which this browser does not have.");
  globe.device.lost.then(() => {
    cancelAnimationFrame(frame);
    say("The graphics processor stopped. Load the page again.");
  });
  core = page.core = new Core(() => {
    isBroken = true;
    say("The app's core could not be loaded. The README beside this page says how to build it.");
  });
  const { layers, problem } = await reading;
  page.names = (layers ?? []).filter((name) => Object.hasOwn(LAYERS, name));
  if (!page.names.length) return say(problem ?? "There are no fields yet.");

  for (const feature of FEATURES) page.options.declare(feature.options ?? []);
  page.menu = new Menu(page, $("menu"));
  page.bar = new Bar(page, $("bar"));
  page.options.on("*", () => { page.refresh(); redraw(); });
  page.options.on("layer", (name) => { if (page.layer) show(name); });
  page.options.on("days", () => { if (page.layer) show(page.layer); });

  const still = matchMedia("(prefers-reduced-motion: reduce)");
  const match = () => { camera.isCalm = still.matches; };
  still.onchange = match;
  match();
  new ResizeObserver(redraw).observe(canvas);
  // Glass that is drawn with the globe has to move with its pane, also while the page is paused.
  for (const name of ["animationstart", "transitionrun", "transitionend", "animationend"]) addEventListener(name, () => { if (globe.hasPost) redraw(); });
  listenForTaps();
  listenForKeys();
  steer(canvas, {
    /** Whether a touch is for the globe. */
    touch() { return !parts.first("touch", page) && !!globe.layer; },
    stir() { parts.each("stir", page); },
    hold(isHeld) { camera.isHeld = isHeld; redraw(); },
    /** Points to the right and up that the view moves by, and how much closer it comes. */
    move({ x = 0, y = 0, closer = 1 }, isAtOnce) {
      parts.each("steered", page);
      const each = 180 / Math.PI / scale(camera.height, page.disc.radius);   // degrees of ground for one point in the middle of the screen
      camera.steer({ east: (x * each) / Math.max(Math.cos((camera.latitude * Math.PI) / 180), 0.2), north: y * each, closer }, floor(), isAtOnce);
      redraw();
    },
    whole: page.whole,
    leave() { if (page.menu.isOpen) page.menu.close(); else if (!parts.first("leave", page) && !page.isHome) page.seeWhole(); },
  });

  $("words").hidden = $("bar").hidden = false;
  if (Number.isFinite(when)) page.pause(true);
  parts.each("mount", page);
  page.refresh();
  await show(page.options.get("layer"));
}
start().catch((error) => {
  console.error(error);
  say("The globe could not be loaded.");
});
