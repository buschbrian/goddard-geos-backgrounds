import { Camera, LATITUDE, WHOLE, disc, lowest, scale } from "./camera.js";
import { Clock, SECONDS_PER_FIELD } from "./clock.js";
import { index, kind, label, slots, timeOf } from "./fields.js";
import { Globe } from "./globe.js";
import { LAYERS } from "./layers.js";
import { numbers } from "./numbers.js";
import { Core, Reel } from "./reel.js";
import { steer } from "./steer.js";
import { PACE, Tour } from "./tour.js";

const $ = (id) => document.getElementById(id);
const clock = new Clock(), camera = new Camera(), canvas = $("globe"), asked = new URLSearchParams(location.search);
// Where to start, for a picture of one time: ?layer=rain&at=20261231_1630
let when = timeOf(asked.get("at"));
// The tour, whose words and controls are there while it is awake: so many milliseconds after the last touch.
const tour = { isOn: false, isAwake: false, way: null, isUnderWay: false, wokeAt: 0, timer: 0 }, STAY = 5000;
let globe, core, reel, chosen, listed, frame = 0, last = 0, isDrawn = false, isBroken = false;

const base = new URL(document.querySelector("meta[name=data-base]").content + "v1/", document.baseURI);
const list = (path) => index(new URL(path, base));

function say(words) {
  $("status").textContent = words;
  $("status").hidden = !words;
}

/** The largest globe clear of the words, if the app's own place is not: 34 points free above it and 70 below. */
function room(w, h, words) {
  const fit = (x, y, edge) => Math.min(edge, ...words.map((r) => Math.hypot(Math.max(r.left - x, x - r.right, 0), Math.max(r.top - y, y - r.bottom, 0)) - 12));
  let best = { radius: Math.min(w - 28, h - 132) / 2, x: w / 2, y: 48 + (h - 132) / 2 };
  if (best.radius >= 20 && fit(best.x, best.y, best.radius) >= best.radius) return best;
  best = { radius: 20, x: w / 2, y: h / 2 };
  const step = Math.max(Math.round(Math.max(w, h) / 200), 2);
  for (let y = 0; y <= h; y += step) {
    for (let x = 0; x <= w; x += step) {
      const radius = fit(x, y, Math.min(x, y, w - x, h - y) - 14);
      if (radius > best.radius) best = { radius, x, y };
    }
  }
  return best;
}
let placed = { key: "" };
function place() {
  const box = canvas.getBoundingClientRect(), [width, height] = [box.width, box.height].map((side) => Math.round(side * devicePixelRatio));
  if (width !== canvas.width || height !== canvas.height || !globe.lines) globe.resize(width, height);
  const words = [...document.querySelectorAll(".clear")].map((block) => block.getBoundingClientRect());
  const key = [box.width, box.height, ...words.flatMap((r) => [r.left, r.top, r.right, r.bottom])].join();
  if (key !== placed.key) placed = { key, ...room(box.width, box.height, words) };
  return { width: box.width, height: box.height, ratio: canvas.width / Math.max(box.width, 1) };
}

const view = () => camera.view(clock.longitude);
const floor = () => lowest(placed.radius, canvas.clientWidth, canvas.clientHeight);
/** Degrees of ground for one point in the middle of the screen. */
const degrees = () => 180 / Math.PI / scale(camera.height, placed.radius);
function tourNow() {
  return tour.way?.view(clock.position, { radius: placed.radius, width: canvas.clientWidth, height: canvas.clientHeight }, camera.isCalm);
}
/** Moves the camera and gives what the globe is drawn with. */
function look(elapsed) {
  const { width, height, ratio } = place();
  tour.way?.follow(clock.position);
  const stop = tourNow();
  if (stop && !tour.isUnderWay) {
    tour.isUnderWay = true;
    camera.fly(view(), () => tourNow() ?? view(), 4);
  }
  if (stop && !camera.isFlying) camera.stand(stop, clock.longitude);
  else camera.advance(elapsed, clock.longitude, floor());
  const { longitude, latitude, lift, opacity } = view(), { radius, x, y, distance, reach } = disc(camera.height, placed, width, height, lift);
  canvas.style.opacity = opacity;
  document.body.classList.toggle("close", !camera.isWhole);
  const isHome = camera.isWhole && camera.latitude === LATITUDE;
  if (isHome && document.activeElement === $("whole")) $("tour").focus();   // the button is about to go
  $("whole").hidden = isHome;
  return { longitude, latitude, radius: radius * ratio, center: [x * ratio, y * ratio], distance, reach, zoom: WHOLE / camera.height, pixelRatio: ratio };
}

function draw(now) {
  frame = 0;
  const since = last ? (now - last) / 1000 : 0, elapsed = since > 0.25 ? 1 / 60 : Math.max(since, 0);
  clock.turning = camera.isCalm || tour.isOn ? 0 : camera.turning;
  const moment = clock.advance(elapsed), { pair } = moment;
  last = now;
  globe.draw({ ...(pair && reel.textures(pair)), between: pair?.[2] ?? 0, ...look(elapsed) });
  // A date stands only beside its own field. Without one it says so, and while that loads there is none.
  $("date").textContent = pair ? label(moment.time) : moment.state === "gone" ? `No field for ${label(moment.time)}` : "";
  $("kind").textContent = pair ? kind(moment.time) : "";
  const shown = numbers(chosen, listed?.level, pair && clock.slots[clock.mix < 0.5 ? clock.index : clock.index + 1].field);
  for (const [id, words] of Object.entries(shown)) if ($(id).textContent !== words) $(id).textContent = words;
  if (reel) {
    reel.move(clock.index);
    if (!isBroken) say(moment.waits ? `Loading… ${reel.progress}` : "");
  }
  // The day and the hours, each on a line of its own where there is no room for both.
  const [day, hours = ""] = ($("date").textContent || $("status").textContent).split("  ");
  if ($("tour-day").textContent !== day) $("tour-day").textContent = day;
  if ($("tour-hours").textContent !== hours) $("tour-hours").textContent = hours;
  if (!isDrawn && pair) {
    isDrawn = true;
    globe.device.queue.onSubmittedWorkDone().then(() => performance.mark("first-field-drawn"));
  }
  if (!clock.paused || camera.isMoving) redraw();
}
function redraw() { if (globe.layer) frame ||= requestAnimationFrame(draw); }

/** Shows a layer, or the same one with another number of days. */
async function choose(name) {
  const isNew = name !== chosen;
  chosen = name;
  $("layer").value = name;
  $("name").textContent = LAYERS[name].name;
  $("unit").textContent = LAYERS[name].unit;
  $("tour-layer").textContent = LAYERS[name].name;
  if (Number.isFinite(clock.time)) when = clock.time;
  reel?.close();
  reel = null;
  clock.take([], null);
  tour.way = null;
  $("date").textContent = $("kind").textContent = "";
  $("newest").textContent = "";
  $("numbers").hidden = true;
  say("Loading…");
  const read = isNew || listed?.problem ? await list(`${name}/index.json`) : listed;
  if (chosen !== name || reel) return;
  listed = read;
  const here = slots(read.fields ?? [], +$("days").value);
  globe.setLayer(LAYERS[name]);
  if (here.length) {
    reel = new Reel(here, { core, globe, layer: LAYERS[name].core, folder: new URL(`${name}/`, base).href, onChange: redraw });
    $("newest").textContent = `Newest field: ${label(here.at(-1).time)}`;
    $("numbers").hidden = false;
  }
  clock.take(here, reel, when);
  if (tour.isOn) goOnTour();
  redraw();
  if (!reel) say(read.problem ?? "No fields of this layer are here.");
}

/** From here on. It sets out once the first place is known. */
function goOnTour() {
  if (!reel) return;
  tour.way = reel.tour = new Tour(clock.slots, clock.position);
  tour.isUnderWay = false;
}
/** Shows the words and controls for a while. */
function wake() {
  if (!tour.isAwake) tour.wokeAt = performance.now();
  tour.isAwake = true;
  document.body.classList.remove("tour");
  clearTimeout(tour.timer);
  tour.timer = setTimeout(sleep, STAY);
}
function sleep() {
  clearTimeout(tour.timer);
  tour.isAwake = false;
  document.body.classList.toggle("tour", tour.isOn);
}
function startTour() {
  if (tour.isOn) return;
  tour.isOn = true;
  clock.pace = PACE;
  $("tour").textContent = "End tour";
  sleep();
  // Three days have only two places or three.
  const isLonger = $("days").value !== "30";
  $("days").value = "30";
  // Asked for by the address, before there is a globe, it begins with the layer.
  if (!globe.layer) return;
  if (clock.paused) pause(false);
  if (isLonger) choose(chosen);
  else goOnTour();
  redraw();
}
/** Back to the page as it was. Someone who takes hold of the globe keeps the view. */
function endTour(keepsView) {
  if (!tour.isOn) return;
  tour.isOn = false;
  tour.way = null;
  if (reel) reel.tour = null;
  clock.pace = SECONDS_PER_FIELD;
  $("tour").textContent = "Tour";
  sleep();
  if (!keepsView) seeWhole();
  redraw();
}
function seeWhole() {
  const from = view(), to = { longitude: from.longitude, latitude: LATITUDE, height: WHOLE };
  camera.fly(from, () => to);
  redraw();
}

function pause(isPaused) {
  if (isPaused) clock.stop();
  else clock.paused = false;
  last = 0;
  $("pause").textContent = isPaused ? "Play" : "Pause";
  redraw();
}

async function start() {
  say("Loading…");
  const reading = list("index.json");
  globe = await Globe.make(canvas);
  if (!globe) return say("This page needs WebGPU, which this browser does not have.");
  globe.device.lost.then(() => {
    cancelAnimationFrame(frame);
    say("The graphics processor stopped. Load the page again.");
  });
  core = new Core(() => {
    isBroken = true;
    say("The app's core could not be loaded. The README beside this page says how to build it.");
  });
  const { layers, problem } = await reading, names = (layers ?? []).filter((name) => Object.hasOwn(LAYERS, name));
  if (!names.length) return say(problem ?? "There are no fields yet.");
  $("layer").replaceChildren(...names.map((name) => new Option(LAYERS[name].name, name)));
  $("layer").onchange = () => choose($("layer").value);
  $("days").onchange = () => choose(chosen);
  $("pause").onclick = () => pause(!clock.paused);

  const still = matchMedia("(prefers-reduced-motion: reduce)");
  const match = () => { camera.isCalm = still.matches; };
  still.onchange = match;
  match();
  new ResizeObserver(redraw).observe(canvas);
  $("whole").onclick = () => (tour.isOn ? endTour() : seeWhole());
  $("tour").onclick = () => (tour.isOn ? endTour() : startTour());
  steer(canvas, {
    /** Whether a touch is for the globe. In the tour the first one only brings the words back. */
    touch() {
      const isFirst = tour.isOn && !(tour.isAwake && performance.now() - tour.wokeAt > 600);
      if (tour.isOn) wake();
      return !isFirst && !!globe.layer;
    },
    stir() { if (tour.isOn) wake(); },
    hold(isHeld) { camera.isHeld = isHeld; redraw(); },
    /** Points to the right and up that the view moves by, and how much closer it comes. */
    move({ x = 0, y = 0, closer = 1 }, isAtOnce) {
      endTour(true);
      const each = degrees();
      camera.steer({ east: (x * each) / Math.max(Math.cos((camera.latitude * Math.PI) / 180), 0.2), north: y * each, closer }, floor(), isAtOnce);
      redraw();
    },
    whole() { tour.isOn ? endTour() : seeWhole(); },
    tour() { tour.isOn ? endTour() : startTour(); },
    leave() { if (tour.isOn) endTour(); else if (!$("whole").hidden) seeWhole(); },
  });

  $("words").hidden = $("controls").hidden = $("view").hidden = false;
  if (Number.isFinite(when)) pause(true);
  if (asked.has("tour")) startTour();
  await choose(names.includes(asked.get("layer")) ? asked.get("layer") : names[0]);
}
start().catch((error) => {
  console.error(error);
  say("The globe could not be loaded.");
});
