// Everything about the look that a person can choose, from Sources/SeaSaltBackground/Theme.swift, and the light of the ground and air from
// Sources/SaltCore/Shaders.hpp. Change them there first. Colors are sRGB from 0 to 1 unless they are called light.
import { toLinear } from "./palettes.js";

export const THEMES = { night: "Night", dusk: "Dusk", day: "Day", device: "Match This Device" };
export const PALETTES = { byLayer: "By Layer", neon: "Neon", aurora: "Aurora", ember: "Ember", soft: "Soft" };
export const GLOBES = { lights: "City Lights", dark: "Dark Land", outlines: "Outlines" };
/** Where the globe is seen from. */
export const TILTS = {
  arctic: { name: "From the Arctic", latitude: 65 },
  north: { name: "From the North", latitude: 30 },
  equator: { name: "From the Equator", latitude: 0 },
  south: { name: "From the South", latitude: -14 },
  antarctic: { name: "From the Antarctic", latitude: -65 },
};
/** The first look, as setLook takes it. hasSun says that a sun may be drawn. */
export const DEFAULTS = { theme: "night", palette: "byLayer", globe: "lights", borderWidth: 0.6, hasSun: false };

/** The Day globe is a sunlit one, so it has no lights to show. */
export const globeName = (globe, theme) => (theme !== "day" ? GLOBES[globe] : { lights: "City Lights (Night and Dusk only)", dark: "Plain Land", outlines: GLOBES.outlines }[globe]);
/** The theme of a choice. isLight says whether this device asks for a light page. */
export const themeOf = (choice, isLight) => (choice !== "device" ? choice : isLight ? "day" : "night");
export const showsLights = ({ theme, globe }) => theme !== "day" && globe === "lights";

/** This view if a city that far north shows well in it, or the one that faces it most. Names fade near the edge of the globe. */
export function tiltShowing(tilt, latitude) {
  const away = (one) => Math.abs(TILTS[one].latitude - latitude);
  return away(tilt) <= 35 ? tilt : Object.keys(TILTS).reduce((best, one) => (away(one) < away(best) ? one : best));
}

const DARK = {
  isDay: false, ink: [0.90, 0.95, 1], stronger: 0, rule: [0.7, 0.85, 1], home: [1, 0.80, 0.28], more: "Brighter means more",
  ocean: [0.04, 0.05, 0.11], border: [0.70, 0.85, 1.00, 0.28], tint: [0.047, 0.071, 0.125], glass: { tint: [0.021, 0.026, 0.036, 0.42], ceiling: 0.29, saturation: 1.15 },
  // Light, as the shader takes it: the air at the edge, the sea, and the land of a globe without city lights.
  air: [0.10, 0.34, 0.95], sea: [0.0014, 0.0046, 0.0112], land: { dark: [0.0150, 0.0200, 0.0340], outlines: [0.0018, 0.0056, 0.0130] },
};
/** What each theme changes beside the data's colors. page is behind the globe, ink is the text, rule is thin lines and tracks, home is the name of
 *  a person's home city, ocean is the open sea as the shader lights it, which the color bars are drawn over, and border is straight-alpha.
 *  The last two are this page's own. tint is what its glass is colored with in css/glass.css. glass is for the pass in js/glass/: a linear color and
 *  how much of it, the linear light that what is behind comes near under the words, and the saturation. With these the words keep a contrast of 4.5. */
export const LOOKS = {
  night: { ...DARK, page: [0, 0, 0] },
  dusk: { ...DARK, page: [0.030, 0.062, 0.150], tint: [0.055, 0.094, 0.196], glass: { tint: [0.019, 0.027, 0.058, 0.42], ceiling: 0.29, saturation: 1.15 } },
  day: {
    page: [0.985, 0.968, 0.930], isDay: true, ink: [0.07, 0.13, 0.27], stronger: 0.08, rule: [0.10, 0.20, 0.38], home: [0.72, 0.16, 0.04], more: "Darker means more",
    ocean: [0.80, 0.89, 0.93], border: [0.07, 0.13, 0.27, 0.24], tint: [0.985, 0.973, 0.949], glass: { tint: [0.93, 0.91, 0.87, 0.55], ceiling: 4, saturation: 1.25 },
    air: [0.30, 0.52, 0.78], sea: [0.604, 0.767, 0.847], land: { dark: [0.805, 0.800, 0.785], outlines: [0.68, 0.81, 0.87] },
  },
};

/** A color for a style sheet. */
export const css = (color, alpha = 1) => `rgb(${color.map((c) => +(c * 255).toFixed(3)).join(" ")} / ${+alpha.toFixed(3)})`;
/** Text. On a light page faint ink needs to be a little stronger to read as well. */
export const ink = (theme, alpha) => css(LOOKS[theme].ink, Math.min(alpha + LOOKS[theme].stronger, 1));
/** The edge around a word or a mark on the globe, in the color of the page, so that it reads over any field (NameArt in PlacesLayer.swift). */
export const rim = (theme, alpha = 0.8) => css(LOOKS[theme].page, alpha);
export const rule = (theme, alpha) => css(LOOKS[theme].rule, alpha);

/** Whether the shaders the page starts with draw this look. Borders and the colors of the data are not in them. */
export const isPlain = ({ theme, globe }, hasSun) => theme === "night" && globe === "lights" && !hasSun;
/** What the other shaders are told of a look, in linear light: the page, the air, the sea and the land. */
export function ground({ theme, globe }) {
  const { page, air, sea, land } = LOOKS[theme];
  return { page: page.map(toLinear), air, sea, land: land[globe] ?? land.dark };
}
