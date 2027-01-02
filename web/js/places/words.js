// What the menu and the questions about cities say, as Menu.swift and Cities.swift have it. Change it there first.
// The browser differs where the app asks Apple's map service for a name: this page asks nobody, and looks in its own list.
import { position } from "./home.js";

export const MENU = {
  names: "City Names", density: "How Many Cities", own: "Your Cities", here: "Fly Here", isHome: "Home City", value: "Value at Home",
  set: "Set Home City…", change: "Change Home City…", add: "Add a City…", home: "Fly Home", back: "Back to the Globe",
  chart: "Chart Shows", charts: { global: "Global Mean", home: "Home City" },
};
export const BUTTONS = { find: "Find", add: "Add", cancel: "Cancel" };
/** A city's name in the menu, cut short if it is long. */
export const short = (name) => ([...name].length > 24 ? `${[...name].slice(0, 23).join("")}…` : name);
export const entry = (city) => (city.isHome ? `${short(city.name)} (Home)` : short(city.name));
export const remove = (city) => `Remove ${short(city.name)}`;

const number = (count) => count.toLocaleString("en-US");
export const ask = (isHome, count) => ({
  title: isHome ? "Set your home city" : "Add a city",
  words: `Type a city, such as New York, or a latitude and longitude, such as 40.69, -111.88. The name is looked up in this page's own list of ${number(count)} cities, and nothing is sent.`,
});
/** For a text that gave neither coordinates nor a city. With a number in it, it was meant as coordinates. */
export const nothing = (text, count) => (/\p{N}/u.test(text)
  ? { title: `“${text}” could not be read`, words: "Type a latitude and longitude like 40.69, -111.88 or 40.69° N, 111.88° W, or the name of a city. Nothing was sent." }
  : { title: `No place was found for “${text}”`, words: `Check the spelling, or type its latitude and longitude. The list has ${number(count)} cities.` });
/** now and better are views: the one that is on, and the one that shows the city. */
export function confirm(city, isHome, now, better) {
  const advice = now === better ? "" : isHome ? `\nThe view changes to ${better.name}, so that it shows.` : `\nIt hardly shows in the view ${now.name}. ${better.name}, under Appearance, shows it.`;
  return { title: isHome ? "Make this your home city?" : "Add this city?", words: `${city.name ? `${[city.name, city.where].filter(Boolean).join(", ")}\n` : ""}${position(city)}${advice}`, label: "Name on the globe:" };
}
/** What goes on the globe: the name as it was typed, or the coordinates without one. */
export const named = (typed, at) => [...typed.trim()].slice(0, 40).join("") || position(at);

/** For the browser's own location, which is asked for only with this button. */
export const LOCATION = {
  name: "Use My Location", words: "Your browser finds it, and may ask its maker's service to. What it gives stays in this browser.", waits: "Asking your browser…",
  refused: "The browser was not allowed to give the location. Type a city, or a latitude and longitude.", failed: "The browser could not find the location. Type a city, or a latitude and longitude.",
};
export const NO_LINE = "No 30-day line for this spot";
export const NO_FILE = "The 30-day line could not be loaded";
/** What the value at home is, as js/panels/about.js says it. The app's sentence names Utah's latitude, and a home here may be anywhere. */
export const VALUE = "It is the value for a cell about 17 miles from north to south, which is about 22 miles wide at the equator and narrower toward the poles. It is not a measurement at the city and not air quality advice.";
