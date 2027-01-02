// What is shown and how it plays: the subject and the layer, the speed and the days, Pause, the way back to the whole globe, and new data.
import { index, label, slots } from "../fields.js";
import { LIGHTER, SPEEDS, WORDS, bytesOf, framesPerSecond, hasNews, isDue, isLighter, lighterName, pixelRatio, size, turnsGlobe } from "./speed.js";
import { KEYS, SUBJECTS, holding, nameOf, opening } from "./subjects.js";

const CHECK = 15 * 60_000;   // milliseconds from one look for new fields to the next. They come every 3 hours
const EMPTY = 10;            // seconds on a layer without fields before the next one has its turn
let choice = null, first = null, drawn = -Infinity, before = 0, news = { words: null, isWaiting: false, at: 0 }, copied = null, timer = 0, isNext = false;

/** What is chosen. Made when it is first asked for, which is when the layers that are there are known. */
function now(page) {
  if (!choice) {
    const asked = Object.fromEntries(["layer", "subject", "show"].map((id) => [id, page.asked.get(id)]));
    ({ choice, layer: first } = opening({ asked, saved: page.options.get("choice"), offer: page.names }));
  }
  return choice;
}
/** Another choice, with what follows from it. A layer that is on screen and still belongs to it stays. */
function choose(page, next, isKept = true) {
  const { options } = page;
  choice = next;
  options.set("subject", next.subject, false);
  options.set("show", next.show, false);
  options.set("choice", next.saved, isKept);
  page.clock.repeats = !(next.show === "turns" && next.layers.length > 1);
  if (page.layer) page.choose(next.layer(page.layer));   // the page shows the first one itself, when every part is there
  page.refresh();
}
/** When a loop is over, the next layer begins with its first field. */
function takeTurn(page) {
  if (page.clock.repeats) return;
  isNext = true;
  page.choose(now(page).after(page.layer));
}

const daysWords = (page, days) => { const bytes = bytesOf(slots(page.index?.fields ?? [], days)); return bytes ? `About ${size(bytes)} to fetch for this layer` : undefined; };
function fastWords(page) {
  const fields = page.index?.fields ?? [], each = fields.reduce((sum, field) => sum + (field.bytes ?? 0), 0) / fields.length;
  return each ? `Needs about ${(each / SPEEDS.fast.perField / 1e6).toFixed(1)} MB a second, or it waits` : undefined;
}

/** Reads the layer's list again. isAsked: someone pressed for it, so new fields come at once. Otherwise they come when the loop starts again. */
async function check(page, isAsked) {
  const { layer } = page;
  news.at = Date.now();
  if (isAsked) tell(page, "Checking…");
  const read = await index(page.address(`${layer}/index.json`));
  if (page.layer !== layer) return;
  if (read.problem) { if (isAsked) tell(page, "The list of fields could not be read. Try again in a few minutes"); return; }
  if (!hasNews(page.index, read)) { if (isAsked) tell(page, "Nothing new"); return; }
  if (isAsked || !page.reel) return void page.reload();
  news.isWaiting = true;
  tell(page, "New fields show when the loop starts again. Press to show them now");
}
function tell(page, words) { news.words = words; page.refresh(); }

async function copyLink(page) {
  const link = page.link();
  try {
    await navigator.clipboard.writeText(link);
    copied = "Link Copied";
  } catch {
    history.replaceState(null, "", link);
    copied = "Copy It from the Address Bar";
  }
  page.refresh();
  clearTimeout(timer);
  timer = setTimeout(() => { copied = null; page.refresh(); }, 3000);
}

const isLight = (page) => isLighter(page.options.get("lighter"), navigator.deviceMemory);
const jump = (page, go) => { page.clock[go](); page.seek(page.clock.time); };

export default {
  id: "playback",
  options: [
    { id: "subject", group: "Subject and Layers", order: 10, kind: "one", name: "Subject",
      values: (page) => now(page).subjects.map((id) => ({ value: id, name: SUBJECTS[id].name, words: id === choice.subject ? undefined : nameOf(choice.in(id).show) })),
      default: (page) => holding(now(page).show) },
    { id: "next-subject", group: "Subject and Layers", order: 20, kind: "action", key: "s", enabled: (page) => !!now(page).nextSubject,
      name: (page) => { const next = now(page).nextSubject; return next ? `Next Subject: ${SUBJECTS[next].name}` : "Next Subject"; }, run: (page) => choose(page, choice.in(choice.nextSubject)) },
    { id: "show", group: "Subject and Layers", order: 30, kind: "one", name: "Layer", bar: { order: 1, isWide: true },
      values: (page) => now(page).shows.map((show) => ({ value: show, name: nameOf(show), key: KEYS[show], words: show === "turns" ? "One layer for each loop, fetched when its turn comes" : undefined })),
      default: (page) => page.options.get("layer") },
    // The layer on screen, whoever chose it. Menu and controls have "show", which may be taking turns.
    { id: "layer", group: "Subject and Layers", kind: "one", name: "Layer", isShared: true, isHidden: () => true,
      values: (page) => page.names.map((name) => ({ value: name, name: page.layers[name].name })), default: (page) => page.names[0] },
    { id: "choice", group: "Subject and Layers", kind: "data", accepts: (value) => !!value && typeof value === "object", default: null },
    { id: "whole", group: "On the Globe", kind: "action", name: "Whole Globe", hint: "0", bar: { order: 5, name: "Whole globe" },
      enabled: (page) => !page.isHome && !page.isTour, run: (page) => page.whole() },
    { id: "pause", group: "Playback", order: 10, kind: "action", name: (page) => (page.clock.paused ? "Play" : "Pause"), key: "p", bar: { order: 3 },
      run: (page) => page.pause(!page.clock.paused) },
    { id: "first-day", group: "Playback", order: 11, kind: "action", name: WORDS.first, key: "b", run: (page) => jump(page, "toFirstDay") },
    { id: "newest-day", group: "Playback", order: 12, kind: "action", name: WORDS.newest, key: "e", run: (page) => jump(page, "toNewestDay") },
    { id: "next-layer", group: "Playback", order: 13, kind: "action", key: "n", enabled: (page) => !!now(page).next,
      name: (page) => { const { next } = now(page); return next ? `Next Layer: ${nameOf(next)}` : "Next Layer"; }, run: (page) => choose(page, choice.with(choice.next)) },
    { id: "turning", group: "Playback", order: 14, kind: "switch", name: WORDS.turning, key: "g", default: (page) => turnsGlobe(null, page.camera.isCalm) },
    { id: "speed", group: "Playback", order: 30, kind: "one", name: WORDS.speed, default: "normal",
      values: (page) => Object.entries(SPEEDS).map(([value, { name }]) => ({ value, name, words: value === "fast" ? fastWords(page) : undefined })) },
    { id: "days", group: "Playback", order: 50, kind: "one", name: "Days", isShared: true, bar: { order: 2, isWide: true }, enabled: (page) => !page.isTour,
      values: (page) => [3, 10, 30].map((value) => ({ value, name: `${value} days`, words: daysWords(page, value) })), default: 3 },
    { id: "lighter", group: "Playback", order: 60, kind: "one", name: WORDS.lighter, isPrivate: true, default: "automatic",
      values: () => LIGHTER.map((value) => ({ value, name: lighterName(value, navigator.deviceMemory), words: value === "on" ? "Fewer frames and pixels, the same data" : undefined })) },
    { id: "check", group: "Playback", order: 80, kind: "action", name: "Check for New Data Now", key: "u", enabled: (page) => !!page.layer,
      words: (page) => news.words ?? (page.clock.slots.length ? `Newest field: ${label(page.clock.slots.at(-1).time)}` : undefined), run: (page) => void check(page, true) },
    { id: "copy-link", group: "Playback", order: 90, kind: "action", name: () => copied ?? "Copy Link", words: "Opens this layer with these settings, and at this time if the page is paused. It never has your home in it", run: (page) => void copyLink(page) },
  ],

  mount(page) {
    const { options, clock } = page;
    options.on("subject", (subject) => { if (subject !== choice.subject) choose(page, choice.in(subject)); });
    options.on("show", (show) => { if (show !== choice.show) choose(page, choice.with(show)); });
    // Another part may choose a layer too.
    options.on("layer", (layer) => { if (!choice.layers.includes(layer)) choose(page, choice.with(layer)); });
    const speed = () => { clock.speed = page.pace = SPEEDS[options.get("speed")].perField; };
    options.on("speed", speed);
    // Back to the usual, it follows Reduce Motion again.
    options.on("turning", (turns) => { if (turns === options.default("turning")) options.reset(["turning"]); });
    page.pixelRatio = () => pixelRatio(isLight(page), { width: innerWidth, height: innerHeight, ratio: devicePixelRatio });
    speed();
    choose(page, now(page).with(choice.show), false);   // what the address asks for is not kept
    options.set("layer", first, false);

    const look = () => { if (document.visibilityState === "visible" && page.layer && Date.now() - news.at >= CHECK && !news.isWaiting) check(page, false); };
    setInterval(look, 60_000);
    document.addEventListener("visibilitychange", look);
  },
  layer(page, name, list) {
    news = { words: null, isWaiting: false, at: list && !list.problem ? Date.now() : news.at };
    before = 0;
    if (list && isNext) { isNext = false; page.clock.toFirstDay(); }
    // One without fields does not end the turns.
    if (list && !page.clock.slots.length && !page.clock.repeats) setTimeout(() => { if (page.layer === name && !page.reel) takeTurn(page); }, EMPTY * 1000);
  },
  /** Draws fewer frames where fewer look the same, or were asked for. */
  skips(page, time) {
    page.clock.turnsGlobe = page.options.get("turning");
    const { camera } = page, rate = framesPerSecond({ isLighter: isLight(page), perField: page.pace, isMoving: page.isTour || camera.isHeld || camera.isMoving });
    if (!isDue(time, drawn, rate)) return true;
    drawn = time;
    return false;
  },
  frame(page, { isOver }) {
    const { position } = page.clock, isAgain = position < 1 && before > 1;
    before = position;
    // After this frame, which is still of the layer that ends.
    if (isOver) queueMicrotask(() => takeTurn(page));
    else if (isAgain && news.isWaiting) queueMicrotask(() => page.reload());
  },
};
