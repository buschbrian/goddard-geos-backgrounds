import { Clock } from "./clock.js";
import { index, kind, label, slots, timeOf } from "./fields.js";
import { Globe } from "./globe.js";
import { LAYERS } from "./layers.js";
import { numbers } from "./numbers.js";
import { Core, Reel } from "./reel.js";

const $ = (id) => document.getElementById(id);
const clock = new Clock(), canvas = $("globe"), asked = new URLSearchParams(location.search);
// Where to start, for a picture of one time: ?layer=rain&at=20261231_1630
let when = timeOf(asked.get("at"));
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
  const ratio = canvas.width / Math.max(box.width, 1);
  return { radius: placed.radius * ratio, center: [placed.x * ratio, placed.y * ratio], pixelRatio: ratio };
}

function draw(now) {
  frame = 0;
  const moment = clock.advance(last ? (now - last) / 1000 : 0), { pair } = moment;
  last = now;
  globe.draw({ ...(pair && reel.textures(pair)), between: pair?.[2] ?? 0, longitude: clock.longitude, ...place() });
  // A date stands only beside its own field. Without one it says so, and while that loads there is none.
  $("date").textContent = pair ? label(moment.time) : moment.state === "gone" ? `No field for ${label(moment.time)}` : "";
  $("kind").textContent = pair ? kind(moment.time) : "";
  const shown = numbers(chosen, listed?.level, pair && clock.slots[clock.mix < 0.5 ? clock.index : clock.index + 1].field);
  for (const [id, words] of Object.entries(shown)) if ($(id).textContent !== words) $(id).textContent = words;
  if (reel) {
    reel.move(clock.index);
    if (!isBroken) say(moment.waits ? `Loading… ${reel.progress}` : "");
  }
  if (!isDrawn && pair) {
    isDrawn = true;
    globe.device.queue.onSubmittedWorkDone().then(() => performance.mark("first-field-drawn"));
  }
  if (!clock.paused) redraw();
}
function redraw() { if (globe.layer) frame ||= requestAnimationFrame(draw); }

/** Shows a layer, or the same one with another number of days. */
async function choose(name) {
  const isNew = name !== chosen;
  chosen = name;
  $("layer").value = name;
  $("name").textContent = LAYERS[name].name;
  $("unit").textContent = LAYERS[name].unit;
  if (Number.isFinite(clock.time)) when = clock.time;
  reel?.close();
  reel = null;
  clock.take([], null);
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
  redraw();
  if (!reel) say(read.problem ?? "No fields of this layer are here.");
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
  const match = () => { clock.turnsGlobe = !still.matches; };
  still.onchange = match;
  match();
  new ResizeObserver(redraw).observe(canvas);

  $("words").hidden = $("controls").hidden = false;
  if (Number.isFinite(when)) pause(true);
  await choose(names.includes(asked.get("layer")) ? asked.get("layer") : names[0]);
}
start().catch((error) => {
  console.error(error);
  say("The globe could not be loaded.");
});
