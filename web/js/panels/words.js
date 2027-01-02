// The words of each layer, as Species.swift, LabelsLayer.swift and CreditLine.swift have them. Change them there first.
// "This app" is "This page" here. What only the app can do is left out.
import { LAYERS } from "../layers.js";

export const HONESTY = "A NASA model, not a measurement", MOTION = "This page estimates motion between 3-hour steps", COMPUTED = "Numbers calculated by this project";
export const METHOD_HEADING = "HOW IT IS MADE", SOURCES_HEADING = "SOURCES";

const AEROSOL = "tavg3_2d_aer_Nx", PARTS = "Observations correct only the total of all particles", WEATHER = ["Weather", "Hybrid 4D-EnVar assimilation"];
/** variable: as Dataset Details writes it. ticks: what the legend is marked at. accent: where on its scale a layer takes the color of its name and numbers. */
export const WORDS = {
  "salt": { plain: "Sea spray in the air", observed: PARTS, collection: AEROSOL, variable: "SSEXTTAU", ticks: [0, 0.01, 0.025, 0.05, 0.1, 0.15, 0.25], accent: 0.85 },
  "dust": { plain: "Dust carried in the air", observed: PARTS, collection: AEROSOL, variable: "DUEXTTAU", ticks: [0, 0.05, 0.1, 0.2, 0.4, 0.6, 1], accent: 0.85 },
  "vapor": { plain: "The invisible water in the air", observed: "Observations correct the model's weather", collection: "inst3_2d_asm_Nx", variable: "TQV, total water vapor", fact: WEATHER, ticks: [15, 30, 40, 50, 60, 70], accent: 0.85 },
  "carbon": { plain: "Smoke, soot and other carbon particles", observed: PARTS, collection: AEROSOL, variable: "OCEXTTAU+BCEXTTAU+BREXTTAU", ticks: [0, 0.05, 0.1, 0.2, 0.4, 0.6, 1], accent: 0.85 },
  "sulfate-nitrate": { plain: "Haze from people and from nature", observed: PARTS, collection: AEROSOL, variable: "SUEXTTAU+NIEXTTAU", ticks: [0, 0.05, 0.1, 0.2, 0.4, 0.75], accent: 0.85 },
  "all-aerosols": { plain: "All the particles in the air", observed: "Observations correct this total", collection: AEROSOL, variable: "TOTEXTTAU", ticks: [0, 0.1, 0.25, 0.5, 1, 1.5], accent: 0.85 },
  "rain": { plain: "Water that reaches the ground", observed: "Rain and snow are simulated, not observed", collection: "tavg3_2d_smp_Nx", variable: "PRECTOT, total precipitation", fact: WEATHER, ticks: [0.03, 0.1, 0.3, 1, 3, 10, 30], accent: 0.55 },
};

/** How the colors read, and where they start: the line under the legend. */
export function note(name, isDay = false) {
  const { scale, bottom } = LAYERS[name];
  return (isDay ? "Darker means more" : "Brighter means more") + (scale ? `, clear below ${bottom}` : "");
}

/** The three lines of How It Is Made. */
export const method = (name) => [WORDS[name].observed, MOTION, COMPUTED];
/** What of them stays on the screen where that panel is not. The last is needed only with numbers or the chart. */
export const lasting = (hasNumbers) => (hasNumbers ? [MOTION, COMPUTED] : [MOTION]);

const map = (hasLights) => (hasLights ? ["Lights: NASA Black Marble", "Map: Natural Earth"] : ["Map: Natural Earth"]);
/** The full credit, and the short one for where that is not shown. */
export const sources = (hasLights = true) => ["GEOS-FP: NASA Goddard Space Flight Center, Global Modeling and Assimilation Office", "Data: NASA Center for Climate Simulation", map(hasLights).join(". "), "This page is not made or endorsed by NASA"];
export const credit = (hasLights = true) => ["Model: GEOS-FP, NASA Goddard", ...map(hasLights)].join(" · ");

/** Dataset Details: the codes and terms that About the Data explains. count: the fields in the layer's index. */
export function details(name, count = 240) {
  const { collection, variable, fact = ["Wavelength", "550 nm"] } = WORDS[name], { scale, bottom, top } = LAYERS[name];
  return [
    ["Collection", `${collection}, ${count} fields`],
    ["Variable", variable],
    fact,
    ["Scale", `${["Square root", "Linear", "Logarithmic"][scale]}, ${bottom} to ${top}`],
    ["Grid", "0.3125° × 0.25°  (1152 × 721)"],
    ["Model", collection === AEROSOL ? "GEOS-FP, 4D-EnVar, GOCART-2G" : "GEOS-FP, ~12.5 km"],
    ["Numbers", "Area-weighted"],
  ];
}
