// The cities on the globe, as PlacesLayer.swift and Resources/cities.txt have them. Change them there first.
// Their order is that of the columns of places.bin. New ones only go at the end of cities.txt, and none is taken away or moved.
import { point } from "../sight.js";

/** A city to find your way by. At most one of a person's own is the home. */
export const place = (name, latitude, longitude, isHome = false) => ({ name, latitude, longitude, isHome, point: point(latitude, longitude), isSouth: latitude < 0 });
/** The same city, home or not. */
export const isSame = (a, b) => !!a && !!b && a.name === b.name && a.latitude === b.latitude && a.longitude === b.longitude;

/** Mostly capitals, spread so that every side of the globe has some. Where two come close, the first one stays. */
export const FIRST = [
  ["Washington, D.C.", 38.90, -77.01], ["London", 51.50, -0.12], ["Tokyo", 35.69, 139.75], ["Cairo", 30.05, 31.25],
  ["New Delhi", 28.60, 77.20], ["Brasília", -15.78, -47.92], ["Canberra", -35.28, 149.13], ["Cape Town", -33.92, 18.43],
  ["Nairobi", -1.28, 36.81], ["Mexico City", 19.44, -99.13], ["Beijing", 39.90, 116.39], ["Honolulu", 21.30, -157.86],
  ["Salt Lake City", 40.78, -111.93], ["Buenos Aires", -34.61, -58.43], ["Moscow", 55.75, 37.61], ["Jakarta", -6.17, 106.83],
  ["Dakar", 14.72, -17.48], ["Reykjavík", 64.14, -21.94], ["Wellington", -41.29, 174.78], ["Lima", -12.05, -77.05],
  ["Anchorage", 61.21, -149.89], ["Manila", 14.61, 120.98], ["Riyadh", 24.63, 46.72], ["Perth", -31.95, 115.84],
  ["Astana", 51.18, 71.43], ["Antananarivo", -18.91, 47.51], ["Papeete", -17.53, -149.57], ["Abuja", 9.05, 7.49],
  ["Bangkok", 13.75, 100.51], ["Bogotá", 4.60, -74.09], ["Suva", -18.13, 178.44], ["Rome", 41.90, 12.48],
  ["Nuuk", 64.20, -51.73], ["Port Moresby", -9.46, 147.19], ["Yakutsk", 62.03, 129.74], ["Lisbon", 38.72, -9.15],
  ["Punta Arenas", -53.16, -70.94], ["McMurdo Station", -77.73, 166.87],
].map((city) => place(...city));

/** How many cities there are to show. Each choice adds to the one before it, and names still give way where they would meet. */
export const DENSITIES = [["own", "Only Yours"], ["few", "Fewer"], ["standard", "Standard"], ["many", "More"], ["most", "Most"]].map(([id, name]) => ({ id, name }));
/** So many names that one is always near another. Each is then shown or not, with a short fade between, and none stays half faded. */
export const isCrowded = (density) => density === "many" || density === "most";

/** The cities of each choice, from the text of cities.txt: two groups with an empty line between. "most" is the whole list. */
export function readCities(text) {
  const [more = [], rest = []] = text.split("\n\n").map((group) => group.split("\n").flatMap((line) => {
    const [name, ...at] = line.split("\t"), [latitude, longitude] = at.map(Number);
    return at.length === 2 && Number.isFinite(latitude) && Number.isFinite(longitude) ? [place(name, latitude, longitude)] : [];
  }));
  return { own: [], few: FIRST.slice(0, 16), standard: FIRST, many: [...FIRST, ...more], most: [...FIRST, ...more, ...rest] };
}

const folded = (text) => text.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().replace(/[.'’]/g, "").replace(/[^\p{L}\p{N}]+/gu, " ").trim();
const searched = ({ name, where = "" }, others = []) => ({ names: [name, ...others].map(folded), all: folded(`${name} ${where}`) });

/** What a name is looked up in, from the text of world.txt: { name, where, latitude, longitude }, the largest first. A city of the globe's own list
 *  is there with the place that it has on the globe, because only for that one are the 30 days known. */
export function readWorld(text, cities) {
  const own = new Map(cities.map((city) => [city.name, city])), near = (a, b) => Math.hypot(a.latitude - b.latitude, a.longitude - b.longitude) < 0.3;
  const world = text.split("\n").flatMap((line) => {
    const [name, region, country, ...rest] = line.split("\t"), [latitude, longitude] = rest.map(Number), city = own.get(name);
    if (rest.length < 2 || !Number.isFinite(latitude) || !Number.isFinite(longitude)) return [];
    const one = { name, where: [region !== name && region, country].filter(Boolean).join(", "), latitude, longitude };
    if (city && near(city, one)) {
      own.delete(name);
      Object.assign(one, { latitude: city.latitude, longitude: city.longitude });
    }
    return [{ ...one, ...searched({ name, where: `${region} ${country}` }, rest[2]?.split("|")) }];
  });
  return [...world, ...listed([...own.values()])];
}
/** The globe's own list for the same, where the other cannot be had. */
export const listed = (cities) => cities.map(({ name, latitude, longitude }) => ({ name, where: "", latitude, longitude, ...searched({ name }) }));

/** Cities for what someone types, the nearest match first and then in the order of the list. Accents and punctuation do not matter, and a region or
 *  country may follow the name. */
export function search(text, world, most = 8) {
  const wanted = folded(text), found = [[], [], [], [], [], []];
  if (!wanted) return [];
  const words = wanted.split(" ");
  for (const one of world) {
    const has = (test) => one.names.some(test);
    const rank = has((name) => name === wanted) ? 0 : one.all.startsWith(`${wanted} `) || (words.length > 1 && one.all.startsWith(wanted)) ? 1 : has((name) => name.startsWith(wanted)) ? 2
      : has((name) => name.includes(` ${wanted}`)) ? 3 : words.length > 1 && has((name) => wanted.startsWith(`${name} `)) && words.every((word) => ` ${one.all}`.includes(` ${word}`)) ? 4 : has((name) => name.includes(wanted)) ? 5 : 6;
    found[rank]?.push(one);
  }
  return found.flat().slice(0, most);
}
