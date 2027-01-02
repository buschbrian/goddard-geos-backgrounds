// node --test web/js. The cases of PlacesTests, HomeTests and MenuTests, with their numbers, and no page. Synthetic values only.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { LATITUDE, WHOLE, around, heightOf } from "../camera.js";
import { LAYERS } from "../layers.js";
import { cellOf, half, indexOf } from "./cell.js";
import { DENSITIES, FIRST, isCrowded, listed, place, readCities, readWorld, search } from "./cities.js";
import { CLOSEST, Flight } from "./flight.js";
import { hourOf, read, sumOf, valuesAt, write } from "./file.js";
import { adding, changingHome, coordinates, here, keepOwn, note, position, readOwn, showing } from "./home.js";
import { KINDS, Names, gap } from "./names.js";
import { HomeValues } from "./values.js";
import { about } from "../panels/about.js";
import { MENU, NO_FILE, NO_LINE, VALUE, ask, confirm, entry, named, nothing, remove } from "./words.js";

const source = (file) => readFileSync(new URL(`../../../Sources/SeaSaltBackground/${file}`, import.meta.url), "utf8");
const CITIES = readCities(readFileSync(new URL("../../resources/cities.txt", import.meta.url), "utf8")), ALL = CITIES.most, RADIANS = Math.PI / 180;
const TILTS = [65, 30, 0, -14, -65], MILLCREEK = place("Millcreek", 40.69, -111.88, true);
/** The app's disc on a screen of 1800 by 1169, and two of this page's. */
const DISCS = [{ x: 692.308, y: 463.462, radius: 398.846 }, { x: 720, y: 432, radius: 384 }, { x: 1280, y: 700, radius: 654 }];
/** About as wide as the app's letters. */
const measure = (text, kind) => Math.ceil(text.length * KINDS[kind].size * 0.52);

/** As Sight in EventsLayer.swift, with the camera at any distance. */
function look({ x, y, radius }, longitude, latitude, distance = 6) {
  const o = longitude * RADIANS, a = latitude * RADIANS;
  return { x, y, radius, distance, latitude, see: ({ x: px, y: py, z: pz }) => {
    const east = px * Math.cos(o) - pz * Math.sin(o), out = pz * Math.cos(o) + px * Math.sin(o);
    const north = py * Math.cos(a) - out * Math.sin(a), z = out * Math.cos(a) + py * Math.sin(a), k = (radius * Math.sqrt(distance ** 2 - 1)) / (distance - z), edge = 1 / distance;
    return z > edge ? { x: x + east * k, y: y - north * k, facing: (z - edge) / (1 - edge) } : null;
  } };
}
const names = (density, own = []) => new Names({ cities: CITIES[density], own, isCrowded: isCrowded(density), measure });
const shows = (all, name) => all.some((one) => one.place.name === name && one.opacity > 0.9);

test("the cities and the five choices are those of the app's source", () => {
  const swift = source("PlacesLayer.swift"), list = swift.slice(swift.indexOf("static let all = ["), swift.indexOf("/// How many cities"));
  const theirs = [...list.matchAll(/Place\("([^"]+)", (-?[\d.]+), (-?[\d.]+)\)/g)].map((m) => [m[1], Number(m[2]), Number(m[3])]);
  assert.deepEqual(FIRST.map((c) => [c.name, c.latitude, c.longitude]), theirs);
  const choices = swift.slice(swift.indexOf("enum CityDensity"), swift.indexOf("private static let others"));
  assert.deepEqual(DENSITIES.map(({ id, name }) => [id, name]), [...choices.matchAll(/case \.(\w+): "([^"]+)"/g)].map((m) => [m[1], m[2]]));
  const lists = DENSITIES.map(({ id }) => CITIES[id].map((c) => c.name));
  assert.deepEqual(lists.map((l) => l.length), [0, 16, 38, 199, 561]);
  for (let i = 1; i < 5; ++i) assert.deepEqual(lists[i].slice(0, lists[i - 1].length), lists[i - 1]);
  assert.equal(new Set(lists[4]).size, 561);
  assert.ok(ALL.every((c) => Math.abs(c.latitude) <= 90 && Math.abs(c.longitude) <= 180));
});

test("a place is in the cell around it, at the date line and the poles too", () => {
  const last = 1151, top = 720;
  for (const [column, row] of [[218, 523], [0, 360], [last, 360], [1, 360], [700, 0], [41, top], [0, 0], [last, top], [900, 137]]) {
    const longitude = -180 + 0.3125 * column, latitude = -90 + 0.25 * row, around = (x) => ((x + 540) % 360) - 180;
    for (const [north, east] of [[0, 0], [0.49, 0.49], [-0.49, -0.49], [0.49, -0.49], [-0.49, 0.49]])
      assert.deepEqual(cellOf({ latitude: Math.min(Math.max(latitude + north * 0.25, -90), 90), longitude: around(longitude + east * 0.3125) }), { column, row });
    for (const [north, east] of [[0, 0.51], [0, -0.51], [0.51, 0], [-0.51, 0]]) {
      if (Math.abs(latitude + north * 0.25) > 90) continue;
      assert.notDeepEqual(cellOf({ latitude: latitude + north * 0.25, longitude: around(longitude + east * 0.3125) }), { column, row });
    }
  }
  assert.deepEqual(cellOf({ latitude: 0, longitude: 180 }), cellOf({ latitude: 0, longitude: -180 }));
  assert.equal(cellOf({ latitude: 0, longitude: 179.9 }).column, 0);
  assert.deepEqual([90, -90].map((latitude) => cellOf({ latitude, longitude: 0 }).row), [top, 0]);
  assert.equal(indexOf(MILLCREEK), 523 * 1152 + 218);
  assert.deepEqual([0x3800, 0x3c00, 0x0001, 0, 0xc000].map(half), [0.5, 1, 2 ** -24, 0, -2]);
  assert.ok(Number.isNaN(half(0x7e00)));
});

test("names are where the app puts them", () => {
  // From the app itself, seen from the south at 24° E: each dot, and the box of its name, with y turned over. Its own widths of the names.
  const theirs = [["Cairo", 741.051, 772.965, 722.535, 778.465, 33, 1], ["Cape Town", 654.775, 304.253, 623.522, 282.753, 69, 1], ["Nairobi", 795.907, 563.557, 767.562, 542.057, 45, 1], ["Dakar", 410.207, 649.223, 404.792, 654.723, 37, 1],
    ["Riyadh", 848.992, 734.455, 819.046, 739.955, 43, 1], ["Antananarivo", 867.601, 414.88, 808.582, 393.38, 82, 1], ["Abuja", 562.953, 639.387, 550.791, 644.887, 36, 1], ["Rome", 627.997, 820.148, 612.899, 825.648, 36, 0.241]];
  const widths = Object.fromEntries(theirs.map((one) => [one[0], one[5]])), places = new Names({ cities: CITIES.standard, measure: (name) => widths[name] ?? 50 });
  const all = places.update(look(DISCS[0], 24, -14)), up = 2 * DISCS[0].y;
  assert.deepEqual(all.map((one) => one.place.name), theirs.map(([name]) => name));
  all.forEach(({ x, y, box, opacity }, i) => [x, up - y, box.x, up - box.y - 16, box.width, opacity].forEach((value, k) => assert.ok(Math.abs(value - theirs[i][k + 1]) < 2e-3, `${theirs[i][0]} ${k}: ${value}`)));
});

test("names stay apart and on the globe, from every side", () => {
  for (const disc of DISCS) for (const latitude of TILTS) for (const { id } of DENSITIES) {
    const places = names(id);
    for (let longitude = 0; longitude < 360; longitude += 6) {
      const all = places.update(look(disc, longitude, latitude)), what = `${id} ${latitude} ${longitude}`;
      assert.ok(all.filter((one) => one.opacity > 0.9).length >= (["own", "few"].includes(id) ? 0 : 2), what);
      const far = ({ box }) => Math.hypot(Math.max(Math.abs(box.x - disc.x), Math.abs(box.x + box.width - disc.x)), Math.max(Math.abs(box.y - disc.y), Math.abs(box.y + box.height - disc.y)));
      for (const [i, a] of all.entries()) {
        assert.ok(far(a) < disc.radius, what);
        if (isCrowded(id)) assert.ok(a.opacity === 1 || far(a) > disc.radius - 20 || Math.hypot(a.x - disc.x, a.y - disc.y) > disc.radius * 0.9, `${what}: ${a.place.name} half faded away from the edge`);
        for (const b of all.slice(i + 1)) if (a.opacity > 0.3 && b.opacity > 0.3) assert.ok(gap(a.box, b.box) >= 0, `${what}: ${a.place.name} and ${b.place.name}`);
      }
    }
  }
});

test("names fade as the globe turns and never blink, and those that take turns never cross", () => {
  for (const density of ["standard", "many", "most"]) {
    const places = names(density);
    let before = new Map();
    for (let i = 0; i <= 3600; ++i) {
      const all = places.update(look(DISCS[0], i / 10, -14), { at: i / 60 }), now = new Map(all.map((one) => [one.place.name, one.opacity]));
      if (i) for (const name of new Set([...before.keys(), ...now.keys()])) assert.ok(Math.abs((before.get(name) ?? 0) - (now.get(name) ?? 0)) < (isCrowded(density) ? 0.15 : 0.35), `${name} at ${i / 10}`);
      before = now;
    }
    assert.ok(before.size > 3);
  }
  const places = names("most");
  for (let i = 0; i < 240 * 30; ++i) {
    const all = places.update(look(DISCS[0], i / 20, -14), { at: i / 30 }).filter((one) => one.opacity > 0.15);
    for (const [k, a] of all.entries()) for (const b of all.slice(k + 1)) assert.ok(gap(a.box, b.box) >= 0, `${a.place.name} and ${b.place.name}`);
  }
});

test("a city in the middle is there in full, gives way to an event, and the home does not", () => {
  const places = names("standard"), at = look(DISCS[0], 36.81, 0), nairobi = places.update(at).find((one) => one.place.name === "Nairobi");
  assert.ok(Math.abs(nairobi.x - DISCS[0].x) < 1e-9 && nairobi.opacity === 1);
  const event = { box: nairobi.box, opacity: 1, marks: [], markOpacity: 1 };
  assert.ok(!places.update(at, { events: [event] }).some((one) => one.place.name === "Nairobi"));
  assert.ok(shows(names("standard", [place("Nairobi", -1.28, 36.81, true)]).update(at, { events: [event] }), "Nairobi"));
});

test("the home comes before every other city, and one of your own before the list", () => {
  for (const { id } of DENSITIES) {
    const all = names(id, [place("Murray", 40.67, -111.89), MILLCREEK]).update(look(DISCS[0], -111, 30)).filter((one) => one.opacity > 0.9).map((one) => one.place.name);
    assert.ok(all[0] === "Millcreek" && !all.includes("Murray") && !all.includes("Salt Lake City") && (all.length === 1) === (id === "own"), `${id}: ${all}`);
  }
  for (const own of [[], [place("Millcreek", 40.69, -111.88)]]) {
    const all = names("standard", own).update(look(DISCS[0], -111, 30));
    assert.deepEqual([shows(all, "Millcreek"), shows(all, "Salt Lake City")], own.length ? [true, false] : [false, true]);
  }
});

test("the value stands under the name and takes its room, and never costs the name its place", () => {
  for (const latitude of [40.69, -33.9]) {
    const places = names("own", [place("Millcreek", latitude, -111.88, true)]), at = look(DISCS[0], -111, latitude > 0 ? 30 : -14), [alone] = places.update(at);
    places.note = note("salt", 0.25, 0.041);
    const [both] = places.update(at);
    assert.equal(both.box.height, 34);
    assert.ok(both.opacity === 1 && both.note.text === "0.041" && both.note.y > both.name.y + 8);
    // The box grows away from the dot.
    const end = (box) => (latitude > 0 ? box.y + box.height : box.y);
    assert.ok(Math.abs(end(both.box) - end(alone.box)) < 1e-9);
  }
  // Seen from far south there is no room for both. On a visit the city is in the middle, so there is.
  const places = names("standard", [MILLCREEK]);
  places.note = note("salt", 0.25, 0.041);
  for (const latitude of TILTS) {
    const visit = { place: MILLCREEK, share: 1, isLeaving: false, isMoving: false, showsPlace: true };
    let all;
    for (const at of [-2, -1.5, -1]) all = places.update({ ...look(DISCS[0], MILLCREEK.longitude, MILLCREEK.latitude), usual: latitude }, { visit, at });
    assert.ok(all[0].place === places.update(look(DISCS[0], MILLCREEK.longitude, 30))[0].place && all[0].note && all[0].opacity === 1);
  }
  for (let latitude = -90; latitude <= 90; latitude += 5) for (const name of ["Millcreek", "Wolverhampton Mammoth Meadows of Midwest"]) {
    const view = showing(latitude, { latitude: -14 }, TILTS.map((t) => ({ latitude: t }))).latitude, home = names("own", [place(name, latitude, 20, true)]), at = look(DISCS[0], 20, view);
    assert.equal(home.update(at)[0]?.opacity, 1, `${name} ${latitude}`);
    home.note = note("vapor", 70, 8.25);
    assert.equal(home.update(at)[0]?.opacity, 1, `${name} ${latitude}`);
  }
});

test("the home's name goes to a side without an event's symbol, fades before it moves, and goes back", () => {
  const places = names("own", [MILLCREEK]), at = look(DISCS[0], -111.88, 30), [usual] = places.update(at, { at: 0 });
  const storm = (x, y) => ({ box: { x: 0, y: 0, width: 1, height: 1 }, opacity: 0, marks: [{ x: x - 8, y: y - 8, width: 16, height: 16 }], markOpacity: 1 }), over = [storm(usual.x, usual.y - 16)];
  assert.ok(places.giveWay(at, over, { at: 0 }));
  const kept = places.kept(at);
  assert.ok(kept.height > usual.box.height + 16, "room for both places while it moves");
  let least = 1, last;
  for (let i = 1; i < 90; ++i) {
    assert.ok(!places.giveWay(at, over, { at: i / 60 }));
    [last] = places.update(at, { events: over, at: i / 60 });
    least = Math.min(least, last.opacity);
  }
  assert.ok(least < 0.05 && last.opacity === 1 && last.box.y > usual.y && gap(last.box, over[0].marks[0]) >= 5);
  assert.ok(places.giveWay(at, [], { at: 1.5 }));
  for (let i = 0; i < 90; ++i) [last] = places.update(at, { at: 1.5 + i / 60 });
  assert.deepEqual(last.box, usual.box);
  assert.ok(!places.giveWay(at, over, { visit: { place: MILLCREEK, isMoving: true } }));
});

test("closer in, names keep to the screen and there is always one's own", () => {
  const screen = { width: 1440, height: 900 }, places = names("most", [MILLCREEK]);
  for (const radius of [500, 1200, 5000]) {
    const at = { ...look({ x: 720, y: 450, radius }, -111.5, 40.5, heightOf(radius, 384) + 1), ...screen }, all = places.update(at);
    assert.ok(shows(all, "Millcreek"), `${radius}`);
    assert.ok(all.every(({ box }) => box.x > 0 && box.y > 0 && box.x + box.width < 1440 && box.y + box.height < 900));
  }
});

test("a city is found by what someone types, and nothing else is", () => {
  const world = readWorld(readFileSync(new URL("./world.txt", import.meta.url), "utf8"), ALL), found = (text) => search(text, world), first = (text) => { const [one] = found(text); return one && `${one.name} | ${one.where}`; };
  for (const [text, expected] of [["new york", "New York | United States of America"], ["reykjavik", "Reykjavík | Suðurnes, Iceland"], [" WASHINGTON dc", "Washington, D.C. | District of Columbia, United States of America"], ["paris", "Paris | Île-de-France, France"],
    ["London, Ontario", "London | Ontario, Canada"], ["portland maine", "Portland | Maine, United States of America"], ["Portland, Oregon", "Portland | Oregon, United States of America"], ["bombay", "Mumbai | Maharashtra, India"], ["denv", "Denver | Colorado, United States of America"]])
    assert.equal(first(text), expected, text);
  assert.ok(found("san").length === 8);
  for (const text of ["", "  ", "...", "Zzyzx", "40.69, -111.88", "Paris, Zzyzx", "Paris, Texas"]) assert.deepEqual(found(text), [], text);
  // Every city of the globe is there, at the place that it has there, and so with its 30 days.
  const there = new Set(world.map((one) => `${one.name} ${one.latitude} ${one.longitude}`));
  assert.ok(ALL.every((city) => there.has(`${city.name} ${city.latitude} ${city.longitude}`)));
  assert.ok(world.length >= 7342 && world.length < 7342 + 20, `${world.length}`);
  assert.ok(world.every((one) => Math.abs(one.latitude) <= 90 && Math.abs(one.longitude) <= 180 && one.name));
  // Without the file the globe's own list does.
  assert.deepEqual([search("lake", listed(ALL))[0].name, search("new york", listed(ALL))], ["Salt Lake City", []]);
});

/** A flight from the globe that turns once in 240 seconds, 120 frames a second, and the view in each. */
function watch(city, turned = 100, { isCut = false, from = { east: 0, latitude: LATITUDE, height: WHOLE } } = {}) {
  const flight = new Flight(city, { from, usual: LATITUDE, isCut }), all = [];
  let time = 0;
  return { flight, all, run(seconds) { for (let i = 0; i < Math.round(seconds * 120) && !flight.isOver; ++i) { time += 1 / 120; all.push(flight.advance(1 / 120, turned - time * 1.5)); } return all.at(-1); }, get turned() { return turned - time * 1.5; } };
}
/** The largest change of speed between two frames, in degrees a second and as a part of the height. */
function jolt(all) {
  const worst = (value, gap = (a, b) => a - b) => Math.max(...all.slice(2).map((_, i) => Math.abs(gap(value(all[i + 2]), value(all[i + 1])) - gap(value(all[i + 1]), value(all[i]))) * 120));
  return { longitude: worst((v) => v.longitude, (a, b) => around(a - b)), latitude: worst((v) => v.latitude), closer: worst((v) => Math.log(v.height)) };
}
test("a visit is smooth, takes the short way, stays 20 seconds and ends where the globe would be", () => {
  const suva = place("Suva", -18.13, 178.44);
  for (const turned of [-150, 20, 100, 178]) for (const city of [MILLCREEK, suva]) {
    const w = watch(city, turned), there = w.run(4.1);
    assert.ok(Math.abs(around(there.longitude - city.longitude)) < 1e-6 && there.latitude === city.latitude && there.height === CLOSEST);
    const way = w.all.slice(1).reduce((sum, view, i) => sum + around(view.longitude - w.all[i].longitude), 0);
    assert.ok(Math.abs(way) < 190, `the short way: ${way}`);
    const still = w.run(19.5);
    assert.ok(Math.abs(around(still.longitude - city.longitude)) < 1e-6 && !w.flight.isReturning && w.flight.visit.showsPlace, "it stays");
    const last = w.run(5);
    assert.ok(w.flight.isOver && Math.abs(around(last.longitude - w.turned)) < 1e-6 && last.latitude === LATITUDE && last.height === WHOLE);
    const most = jolt(w.all);
    assert.ok(most.longitude < 2 && most.latitude < 1 && most.closer < 0.03, JSON.stringify(most));
  }
});
test("a visit turns around smoothly at any time, and one from close in comes back to the whole globe", () => {
  for (const seconds of [0.02, 0.7, 1.6, 2.4, 3.8, 9]) {
    const w = watch(MILLCREEK);
    w.run(seconds);
    w.flight.turnAround();
    w.run(0.9);
    w.flight.turnAround();
    assert.equal(w.run(5.5).height, CLOSEST);
    w.flight.turnAround();
    assert.equal(w.run(4.5).height, WHOLE);
    const most = jolt(w.all);
    assert.ok(most.longitude < 5 && most.latitude < 2 && most.closer < 0.1, `${seconds}: ${JSON.stringify(most)}`);
  }
  const w = watch(MILLCREEK, 100, { from: { east: 30, latitude: 50, height: 0.5 } });
  assert.ok(Math.abs(w.run(0.05).height - 0.5) < 0.01);
  assert.deepEqual([w.run(30).height, w.all.at(-1).latitude, w.flight.isOver], [WHOLE, LATITUDE, true]);
});
test("with Reduce Motion the globe is never seen on the way", () => {
  const w = watch(MILLCREEK, 100, { isCut: true });
  w.run(23);
  assert.ok(w.flight.isOver && w.all.some((view) => view.height === CLOSEST && view.opacity === 1));
  w.all.slice(1).forEach((view, i) => {
    const before = w.all[i];
    assert.ok([WHOLE, CLOSEST].includes(view.height) && Math.abs(view.opacity - before.opacity) < 0.05);
    if (view.height !== before.height) assert.ok(view.opacity < 0.01 || before.opacity < 0.01);
  });
});

test("the home's values come from the file where it is a listed city's cell, and else from the fields on screen", async () => {
  const time = Date.UTC(2026, 11, 15, 13, 30), index = { fields: ["20261215_1030", "20261215_1330"].map((time) => ({ time })) }, settled = () => new Promise((done) => setTimeout(done));
  const file = write(ALL, [[hourOf(time - 3 * 3_600_000), Uint16Array.from(ALL, () => 0x3800)]]), slots = [{ time, state: "here" }, { time: time + 1, state: "waiting" }];
  let changes = 0, bytes = file, asked = [], answer = [0.25];
  const values = new HomeValues({ load: async () => bytes, onChange: () => ++changes }), reel = { values: async (i, cells) => { asked.push([i, ...cells]); return answer; } };
  await values.match(place("A", 40.8, -111.95, true), "salt", index, ALL);
  assert.deepEqual(values.series, { name: "A", layer: "salt", fields: [{ time: "20261215_1030", value: 0.5 }, { time: "20261215_1330", value: null }], words: "" });
  assert.deepEqual([values.at(time - 3 * 3_600_000), values.at(time), changes], [0.5, null, 1]);
  values.follow(reel, slots, 0);
  values.follow(reel, slots, 0);
  await settled();
  assert.deepEqual([values.at(time), asked], [0.25, [[0, indexOf(MILLCREEK)]].map(([i]) => [i, indexOf({ latitude: 40.8, longitude: -111.95 })])]);
  // Nowhere near a listed city there is no line, but there is the value on screen.
  await values.match(place("B", -50, -130, true), "salt", index, ALL);
  assert.deepEqual([values.series.fields, values.series.words, values.at(time)], [null, NO_LINE, null]);
  // A field that leaves before it is read is asked for again.
  answer = null;
  values.follow(reel, slots, 0);
  await settled();
  answer = [NaN];
  values.follow(reel, slots, 0);
  await settled();
  assert.deepEqual([values.at(time), asked.length], [null, 3]);
  // A file that is missing or damaged leaves the rest working, and an answer for an earlier home is not taken.
  for (bytes of [null, new Uint8Array(3)]) { await values.match(MILLCREEK, "salt", index, ALL); assert.deepEqual([values.series.fields, values.series.words], [null, NO_FILE]); }
  bytes = file;
  const late = values.match(MILLCREEK, "salt", index, ALL);
  await values.match(null, "salt", index, ALL);
  await late;
  assert.equal(values.series, null);
});

test("no name is in a box that the page keeps, and names take their time when one opens", () => {
  for (const density of ["standard", "most"]) {
    const places = names(density), at = look(DISCS[1], 20, 30), all = places.update(at, { at: 0 }), pane = { x: 720, y: 200, width: 300, height: 500 };
    assert.ok(all.some((one) => gap(one.box, pane) < 0));
    const [, first] = [1, 2].map((i) => places.update(at, { at: i / 60, blocks: [pane] }));
    assert.ok(places.isFading && first.some((one) => gap(one.box, pane) < 0 && one.opacity > 0.8 && one.opacity < 1), density);
    let last;
    for (let i = 3; i < 100; ++i) last = places.update(at, { at: i / 60, blocks: [pane] });
    assert.ok(!places.isFading && last.length > 2 && last.every((one) => gap(one.box, pane) >= 0), density);
  }
});

test("coordinates as people write them", () => {
  for (const [text, latitude, longitude] of [["40.69, -111.88", 40.69, -111.88], [" -33.9 18.4 ", -33.9, 18.4], ["40.69°, −111.88°", 40.69, -111.88], [position(MILLCREEK), 40.69, -111.88], ["40.69 N, 111.88 W", 40.69, -111.88],
    ["+40.69, -111.88", 40.69, -111.88], ["(40.69, -111.88)", 40.69, -111.88], ["40.69; -111.88", 40.69, -111.88], ["40.69, –111.88", 40.69, -111.88], ["40°41′24″ N 111°52′48″ W", 40.69, -111.88],
    ["N 40.69 W 111.88", 40.69, -111.88], ["111.88 W, 40.69 N", 40.69, -111.88], ["33.9 south 18.4 east", -33.9, 18.4], ["40°41.4'N, 111°52.8'W", 40.69, -111.88]]) {
    const at = coordinates(text);
    assert.ok(at && Math.abs(at.latitude - latitude) < 1e-9 && Math.abs(at.longitude - longitude) < 1e-9, text);
  }
  for (const text of ["Millcreek, Utah", "91, 0", "0, 181", "40.69", "", "40.69 N, 111.88", "40.69 N, 111.88 S", "-40.69 S, 111.88 W", "40°75′ N, 111° W"]) assert.equal(coordinates(text), null, text);
  assert.equal(position(MILLCREEK), "40.69° N, 111.88° W");
  assert.equal(position({ latitude: -0.125, longitude: 0.375 }), "0.12° S, 0.38° E");
});

test("your own cities are kept, with one home at most", () => {
  const murray = place("Murray", 40.67, -111.89), own = adding(MILLCREEK, [murray, place("Old", 0, 0, true)]);
  assert.deepEqual(own.map((c) => [c.name, c.isHome]), [["Murray", false], ["Old", false], ["Millcreek", true]]);
  assert.deepEqual(readOwn(JSON.parse(JSON.stringify(keepOwn(own)))), own);
  assert.deepEqual(adding(place("Millcreek", 1, 2), own).map((c) => [c.name, c.latitude, c.isHome]), [["Murray", 40.67, false], ["Old", 0, false], ["Millcreek", 1, true]]);
  assert.deepEqual(changingHome(0, own).map((c) => c.isHome), [true, false, false]);
  assert.deepEqual(changingHome(2, own).map((c) => c.isHome), [false, false, false]);
  for (const saved of [null, undefined, "", {}, [null, 3], [{ name: "", latitude: 1, longitude: 1 }], [{ name: "A", latitude: 91, longitude: 1 }], [{ name: "A", latitude: "1", longitude: 1 }]]) assert.deepEqual(readOwn(saved), []);
  assert.deepEqual(readOwn([{ name: "A", latitude: 1, longitude: 1, home: true }, { name: "B", latitude: 1, longitude: 1, home: true }]).map((c) => c.isHome), [true, false]);
  const views = TILTS.map((latitude) => ({ latitude })), south = views[3];
  assert.deepEqual([showing(40.69, south, views), showing(40.69, views[1], views), showing(-33.9, south, views)], [views[1], views[1], south]);
});

test("a small value never reads as nothing, and one that is not known is a dash", () => {
  assert.deepEqual([0.04, 0.004, 0, 12.34].map((v) => here("rain", v)), ["0.04", "<0.01", "0.00", "12.3"]);
  assert.deepEqual([here("salt", 0.0004), here("salt", 0.0123), here("vapor", 8.25)], ["<0.001", "0.012", "8.2"]);
  assert.deepEqual(note("salt", LAYERS.salt.top, null), { text: "—", widest: "0.250" });
  assert.equal(note("dust", 1, NaN).text, "—");
  assert.deepEqual([note("vapor", LAYERS.vapor.top, 0.1).text, note("rain", LAYERS.rain.top, 0.1)], ["0.1 kg/m²", { text: "0.10 mm/h", widest: "30.0 mm/h" }]);
});

test("a file of places reads back as it was written, for the home's line", () => {
  const time = Date.UTC(2026, 11, 15, 13, 30), rows = [-6, -3, 0].map((k) => [hourOf(time + k * 3_600_000), Uint16Array.from(ALL, (_, i) => 0x3000 + i)]);
  rows[1][1][12] = 0x7e00;
  const bytes = write(ALL, rows), file = read(bytes, ALL), times = [-9, -6, -3, 0].map((k) => time + k * 3_600_000);
  assert.deepEqual(file, { count: 561, rows });
  assert.deepEqual([...bytes.subarray(0, 8)], [0x47, 0x50, 0x4c, 0x31, 0x31, 0x02, 3, 0]);
  const value = half(0x3000 + 12);
  assert.deepEqual(valuesAt(file, ALL, ALL[12], times), [null, value, null, value]);
  // A place in the same cell has the same values. One in no listed city's has no line.
  assert.deepEqual(valuesAt(file, ALL, { latitude: 40.8, longitude: -111.95 }, times), [null, value, null, value]);
  assert.equal(valuesAt(file, ALL, { latitude: -50, longitude: -130 }, times), null);
  // An older list than the page's, which is fine, and a newer one, which cannot be told from another.
  assert.equal(read(write(ALL.slice(0, 20), []), ALL).count, 20);
  assert.throws(() => read(bytes, ALL.slice(0, 20)), /another list/);
  assert.throws(() => read(write(ALL, [rows[1], rows[0]]), ALL), /out of order/);
  assert.equal(sumOf([place("123456789", 0, 0)]), sumOf([place("123456789", 0, 0, true)]));
});

test("the words are the app's", () => {
  const menu = source("Menu.swift"), dialog = source("Cities.swift"), all = menu + source("Arrangement.swift");
  const { charts, ...rest } = MENU;
  for (const words of [...Object.values(rest), ...Object.values(charts)]) assert.ok(all.includes(`"${words}"`), words);
  assert.ok(about().some(({ paragraphs }) => paragraphs.some((words) => words.includes(VALUE))));
  const long = place("Wolverhampton Mammoth Meadows", 1, 1, true);
  assert.deepEqual([entry(long), remove(long), entry(ALL[1])], ["Wolverhampton Mammoth M… (Home)", "Remove Wolverhampton Mammoth M…", "London"]);
  const count = ALL.length, [south, north] = [{ name: "From the South" }, { name: "From the North" }];
  for (const words of [ask(true, count).title, ask(false, count).title, "or a latitude and longitude, such as 40.69, -111.88.", nothing("1 2", count).words, "type its latitude and longitude.", "Add this city?", "Name on the globe:"]) assert.ok(dialog.includes(words), words);
  assert.equal(nothing("40.69", count).title, "“40.69” could not be read");
  assert.equal(nothing("Zzyzx", count).title, "No place was found for “Zzyzx”");
  assert.equal(confirm(MILLCREEK, true, south, north).words, "Millcreek\n40.69° N, 111.88° W\nThe view changes to From the North, so that it shows.");
  assert.equal(confirm(place("", 40.69, -111.88), false, south, north).words, "40.69° N, 111.88° W\nIt hardly shows in the view From the South. From the North, under Appearance, shows it.");
  assert.ok(!confirm(MILLCREEK, true, north, north).words.includes("view"));
  assert.deepEqual([true, false].map((isHome) => confirm(MILLCREEK, isHome, north, north).title), ["Make this your home city?", "Add this city?"]);
  assert.deepEqual([named("  ", MILLCREEK), named("x".repeat(50), MILLCREEK).length], ["40.69° N, 111.88° W", 40]);
});
