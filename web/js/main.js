import { Clock } from "./clock.js";
import { fileName, isWhole, kind, label, slots, timeOf } from "./fields.js";
import { Globe } from "./globe.js";
import { LAYERS } from "./layers.js";

const $ = (id) => document.getElementById(id);
const clock = new Clock(), canvas = $("globe"), asked = new URLSearchParams(location.search);
// Where to start, for a picture of one time: ?layer=rain&at=20261231_1630
let when = timeOf(asked.get("at"));
let globe, loading, frame = 0, last = 0, isDrawn = false;

const json = async (path) => {
  const reply = await fetch(path, { cache: "no-cache" });
  return reply.ok ? reply.json() : [];
};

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
  const moment = clock.advance(last ? (now - last) / 1000 : 0);
  last = now;
  const [i, j, between] = moment.pair ?? [], a = clock.slots[i]?.texture, b = clock.slots[j]?.texture;
  globe.draw({ a, b, between: between ?? 0, longitude: clock.longitude, ...place() });
  // A date stands only beside its own field. Without one it says so, and while that loads there is none.
  $("date").textContent = moment.pair ? label(moment.time) : moment.state === "gone" ? `No field for ${label(moment.time)}` : "";
  $("kind").textContent = moment.pair ? kind(moment.time) : "";
  if (!isDrawn && a) {
    isDrawn = true;
    globe.device.queue.onSubmittedWorkDone().then(() => performance.mark("first-field-drawn"));
  }
  if (!clock.paused) redraw();
}
function redraw() { if (globe.layer) frame ||= requestAnimationFrame(draw); }

async function choose(name) {
  loading?.abort();
  const { signal } = (loading = new AbortController());
  $("layer").value = name;
  $("name").textContent = LAYERS[name].name;
  $("unit").textContent = LAYERS[name].unit;
  if (Number.isFinite(clock.time)) when = clock.time;
  for (const slot of clock.slots) slot.texture?.destroy();
  clock.take([]);
  $("date").textContent = $("kind").textContent = "";
  say("Loading…");
  const names = await json(`data/${name}/index.json`);
  if (signal.aborted) return;
  const here = slots(names);
  globe.setLayer(LAYERS[name]);
  clock.take(here, when);
  redraw();
  if (!here.length) return say("No fields of this layer are here.");

  // What is on screen first, then the rest in the order it will play. Two at a time.
  const from = clock.index, queue = here.map((_, k) => here[(from + k) % here.length]).filter((slot) => slot.state === "waiting");
  const count = queue.length;
  let done = 0;
  const tell = () => say(done < count ? `Loading… ${here.filter((slot) => slot.state === "here").length} of ${count} fields` : "");
  tell();
  const work = async () => {
    for (let slot; (slot = queue.shift()); ) {
      const bytes = await fetch(`data/${name}/${fileName(slot.time)}`, { signal }).then((r) => (r.ok ? r.arrayBuffer() : null)).catch(() => null);
      if (signal.aborted) return;
      // A field that is missing or damaged is given up, never guessed.
      if (bytes && isWhole(bytes, LAYERS[name].limit)) [slot.texture, slot.state] = [globe.upload(bytes), "here"];
      else slot.state = "gone";
      ++done;
      tell();
      if (clock.paused) redraw();
    }
  };
  await Promise.all([work(), work()]);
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
  globe = await Globe.make(canvas);
  if (!globe) return say("This page needs WebGPU, which this browser does not have.");
  globe.device.lost.then(() => {
    cancelAnimationFrame(frame);
    say("The graphics processor stopped. Load the page again.");
  });
  const names = (await json("data/index.json")).filter((name) => LAYERS[name]);
  if (!names.length) return say("There is no sample data yet. The README beside this page says how to copy some.");
  $("layer").replaceChildren(...names.map((name) => new Option(LAYERS[name].name, name)));
  $("layer").onchange = () => choose($("layer").value);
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
