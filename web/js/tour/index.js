// The tour as the page runs it: its button, its words, and the camera while it is on. Where it goes is in ../tour.js.
import { PACE, Tour } from "../tour.js";

const STAY = 5000;   // milliseconds for which the words and controls are there after the last touch
let isOn = false, isAwake = false, way = null, isUnderWay = false, wokeAt = 0, timer = 0, day, hours, layerName;

const WORDS = `<p id="tour-date"><span id="tour-day"></span><span id="tour-hours"></span></p>
<p id="tour-line"><span id="tour-layer"></span>, over each day’s strongest region · A NASA model (GEOS-FP, NASA Goddard), not a measurement · Not made or endorsed by NASA</p>`;

const where = (page) => way?.view(page.clock.position, { radius: page.disc.radius, width: page.size.width, height: page.size.height }, page.camera.isCalm);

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
  timer = setTimeout(sleep, STAY, page);
}
function sleep(page) {
  clearTimeout(timer);
  // Not while someone reads the menu.
  if (isOn && page.menu.isOpen) return void (timer = setTimeout(sleep, STAY, page));
  isAwake = false;
  document.body.classList.toggle("tour", isOn);
}
function start(page) {
  if (isOn) return;
  page.isTour = isOn = true;
  page.clock.pace = PACE;
  sleep(page);
  // Three days have only two places or three.
  const isLonger = page.options.get("days") !== 30, isShown = !!page.layer;
  // Asked for by the address, before there is a layer, it begins with that.
  if (isShown && page.clock.paused) page.pause(false);
  if (isLonger) page.options.set("days", 30, false);
  else if (isShown) setOut(page);
  page.refresh();
  page.redraw();
}
/** Back to the page as it was. Someone who takes hold of the globe keeps the view. */
function end(page, keepsView) {
  if (!isOn) return;
  page.isTour = isOn = false;
  way = null;
  if (page.reel) page.reel.tour = null;
  page.clock.pace = page.pace;
  sleep(page);
  if (!keepsView) page.seeWhole();
  page.refresh();
  page.redraw();
}

export default {
  id: "tour",
  options: [
    { id: "tour", group: "Playback", order: 20, kind: "action", closes: true, name: (page) => (page.isTour ? "End tour" : "Tour"), key: "t", bar: { order: 4 },
      words: "Goes by itself to each day’s strongest region", run: (page) => (isOn ? end(page) : start(page)) },
  ],
  mount(page) {
    page.slots.tour.insertAdjacentHTML("beforeend", WORDS);
    [day, hours, layerName] = ["tour-day", "tour-hours", "tour-layer"].map((id) => document.getElementById(id));
    if (page.asked.has("tour")) start(page);
  },
  layer(page, name, index) {
    layerName.textContent = page.layers[name].name;
    if (!index) way = null;
    else if (isOn) setOut(page);
  },
  /** Where the camera stands now, or null while it is the page's own. */
  view(page) {
    way?.follow(page.clock.position);
    const stop = where(page);
    if (stop && !isUnderWay) {
      isUnderWay = true;
      page.camera.fly(page.view(), () => where(page) ?? page.view(), 4);
    }
    return stop;
  },
  isStill: () => isOn,
  frame(page, { label }) {
    // The day and the hours, each on a line of its own where there is no room for both.
    const [first, second = ""] = (label || page.status).split("  ");
    if (day.textContent !== first) day.textContent = first;
    if (hours.textContent !== second) hours.textContent = second;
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
