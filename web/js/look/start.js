// What a person has chosen of the look, known before there is a page to ask, so that a page kept in Day opens in Day.
import { Options } from "../options.js";
import { GLOBES, LOOKS, PALETTES, THEMES, TILTS, css, globeName, ink, themeOf } from "./style.js";
import { DAYLIGHT, SUNLIT, sunNote } from "./sun.js";

const LIGHT = "(prefers-color-scheme: light)";
export const device = () => globalThis.matchMedia?.(LIGHT);
/** What the graphics processor would not draw, as "theme day", so that the menu can say so. */
export const refused = new Set();

const only = (names, more = () => ({})) => Object.entries(names).map(([value, name]) => ({ value, name: name.name ?? name, words: () => (refused.has(value) ? "This browser could not draw it" : undefined), ...more(value) }));
const themeIn = (page) => themeOf(page?.options.get("theme") ?? "night", device()?.matches);
const isDay = (page) => LOOKS[themeIn(page)].isDay;

/** The names of the options and their values are those of the app's --snapshot. */
export const OPTIONS = [
  { id: "borders", group: "On the Globe", order: 30, kind: "switch", name: "Country Borders", default: true },
  { id: "daylight", group: "On the Globe", order: 40, kind: "one", name: "Day and Night", default: "off", enabled: (page) => !isDay(page),
    values: only(DAYLIGHT, (value) => ({
      words: (page) => (value !== "shown" || !page ? undefined : isDay(page) ? SUNLIT : sunNote({ secondsPerField: page.pace, isCalm: page.camera.isCalm }) ?? undefined),
    })) },
  { id: "theme", group: "Appearance", order: 10, kind: "one", name: "Theme", default: "night", values: only(THEMES) },
  { id: "colors", group: "Appearance", order: 20, kind: "one", name: "Colors", default: "byLayer", values: only(PALETTES) },
  { id: "globe", group: "Appearance", order: 30, kind: "one", name: "Globe", default: "lights", values: only(GLOBES, (value) => ({ name: (page) => globeName(value, themeIn(page)) })) },
  { id: "from", group: "Appearance", order: 40, kind: "one", name: "View", default: "south", values: only(TILTS) },
];

/** What the globe is asked to draw, as setLook takes it. */
export function chosen(options) {
  return {
    theme: themeOf(options.get("theme"), device()?.matches), palette: options.get("colors"), globe: options.get("globe"),
    borderWidth: options.get("borders") ? 0.6 : 0, hasSun: options.get("daylight") !== "off",
  };
}
/** The look the page opens with, and the page's own colors with it. */
export function firstLook() {
  const options = new Options({ address: globalThis.location?.href });
  options.declare(OPTIONS);
  const look = chosen(options);
  if (globalThis.document) dress(look);
  return look;
}

const three = (color) => color.map((c) => Math.round(c * 255)).join(" ");
/** The page's own colors: the variables of css/page.css. css/look.css does the rest for a light page. */
export function dress({ theme }) {
  const { page, isDay, tint } = LOOKS[theme], root = document.documentElement;
  const words = { "color-scheme": isDay ? "light" : "dark", "--page": css(page), "--ink": three(LOOKS[theme].ink), "--behind": css(page, isDay ? 0.78 : 0.6), "--tint": three(tint) };
  // In Day the words on the glass are ink too.
  if (isDay) Object.assign(words, { "--light": three(LOOKS[theme].ink), "--words": ink(theme, 0.9), "--dim": ink(theme, 0.7), "--rule": ink(theme, 0.2) });
  for (const name of ["color-scheme", "--page", "--ink", "--behind", "--tint", "--light", "--words", "--dim", "--rule"]) {
    // Night is as the style sheet has it.
    if (theme !== "night" && words[name]) root.style.setProperty(name, words[name]);
    else root.style.removeProperty(name);
  }
  root.classList.toggle("day", isDay);
  root.dataset.theme = theme;
}
