// Themes, palettes, views and the sunlight, as the app's Appearance and Day and Night menus.
import { LAYERS } from "../layers.js";
import { swatch } from "./palettes.js";
import { OPTIONS, chosen, device, dress, refused } from "./start.js";
import { LOOKS, PALETTES, TILTS, css, showsLights } from "./style.js";
import { SunPath, nowLine, sunAt, sunTime } from "./sun.js";

const path = new SunPath(), lines = [], LIGHTS = " · Black Marble", credits = new Map();
let lit = NaN, last = 0, drawn = null;

const same = (a, b) => Object.keys(a).every((key) => a[key] === b[key]);
/** Asks for the look that is chosen now. One that the graphics processor refuses goes back to the one before. */
async function apply(page, ids = []) {
  const look = chosen(page.options), before = { ...page.look }, [id] = ids;
  try {
    await page.setLook(look);
  } catch (error) {
    console.error("This look could not be drawn:", error);
    const to = { theme: before.theme, colors: before.palette, globe: before.globe, daylight: before.hasSun ? undefined : "off" };
    for (const one of id ? [id] : Object.keys(to)) {
      const value = page.options.get(one);
      if (to[one] === undefined || to[one] === value) continue;
      refused.add(value);
      page.options.set(one, to[one]);
    }
    page.refresh();
  }
}

/** A sample of the layer's colors beside each palette's name. css/look.css puts it there. */
function sample(page) {
  const { isDay } = LOOKS[page.look.theme], name = page.layer ?? Object.keys(LAYERS)[0];
  Object.keys(PALETTES).forEach((palette, i) => document.documentElement.style.setProperty(`--sample-${i + 1}`, `linear-gradient(90deg, ${swatch(isDay, palette, name).map((c) => css(c)).join(", ")})`));
}
/** What the picture is, for who cannot see it. */
function describe(page) {
  const { theme, globe } = page.look, { isDay } = LOOKS[theme];
  const kind = showsLights(page.look) ? "A dark globe with city lights" : globe === "outlines" ? `A ${isDay ? "pale" : "dark"} globe with its coasts outlined` : `A ${isDay ? "pale" : "dark"} globe with plain land`;
  document.getElementById("globe").setAttribute("aria-label", `${kind}. The layer named on this page is drawn over it in color.`);
  // The picture of the lights is credited while it is shown, as in LabelsLayer.earthCredit: on a line of its own, or within one.
  for (const line of page.slots.sources.querySelectorAll("p")) {
    if (line.textContent === "Lights: NASA Black Marble") line.hidden = !showsLights(page.look);
    else if (credits.has(line) || line.textContent.includes(LIGHTS)) {
      if (!credits.has(line)) credits.set(line, line.textContent);
      line.textContent = showsLights(page.look) ? credits.get(line) : credits.get(line).replace(LIGHTS, "");
    }
  }
}

/** The whole globe from this far north. A view that someone has chosen by hand stays until they ask for the whole globe. */
function tilt(page, isFirst) {
  const { camera } = page, wasUsual = camera.isWhole && camera.latitude === camera.usual;
  camera.usual = TILTS[page.options.get("from")].latitude;
  if (isFirst) camera.latitude = camera.usual;
  else if ((wasUsual || camera.isFlying) && !page.isTour) page.seeWhole();
}

export default {
  id: "look",
  options: OPTIONS,
  mount(page) {
    for (const id of ["theme", "colors", "globe", "borders", "daylight"]) page.options.on(id, (value) => { refused.delete(value); apply(page, [id]); });
    page.options.on("from", () => tilt(page));
    device().addEventListener("change", () => { if (page.options.get("theme") === "device") apply(page, ["theme"]); });
    tilt(page, true);
    // Under the date, and in the tour above its line, where the date is then.
    for (const slot of [page.slots.now, page.slots.tour]) {
      const line = Object.assign(document.createElement("span"), { className: "present", hidden: true });
      slot.prepend(line);
      lines.push(line);
    }
    this.look(page);
    // The globe opened with this look, unless it could not be made.
    if (!same(chosen(page.options), page.look)) apply(page);
  },
  layer(page) { sample(page); },
  look(page) {
    dress(page.look);
    sample(page);
    describe(page);
  },
  /** Where the sun is overhead in this frame, or null. Once for each frame, as it may be gliding. */
  sun(page, time) {
    const now = performance.now(), elapsed = Math.min((now - last) / 1000, 0.25);
    last = now;
    // While the next layer or field is awaited the light stays where it was.
    if (Number.isFinite(time)) lit = time;
    const daylight = page.look.hasSun && !LOOKS[page.look.theme].isDay ? page.options.get("daylight") : "off";
    drawn = sunTime(daylight, { shown: lit, now: Date.now(), secondsPerField: page.clock.pace, isCalm: page.camera.isCalm });
    return path.follow(drawn === null ? null : sunAt(drawn), page.clock.paused ? null : elapsed);
  },
  frame(page) {
    const isNow = page.options.get("daylight") === "now" && drawn !== null, words = isNow ? nowLine("now", false, drawn) : "";
    for (const line of lines) {
      if (line.textContent !== words) line.textContent = words;
      line.hidden = !words;
    }
    // The present goes on while the loop is paused.
    if (isNow) page.redrawIn(10);
  },
};
