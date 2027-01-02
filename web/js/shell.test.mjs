// node --test web/js. What the parts of the page stand on. Synthetic values only.
import assert from "node:assert/strict";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { test } from "node:test";
import { STEP, daysFor, timeOf } from "./fields.js";
import route, { NAME } from "../cloudflare/data.js";
import { WHOLE, disc } from "./camera.js";
import { cellOf, values } from "./cells.js";
import { Clock } from "./clock.js";
import { FEATURES, caller } from "./features.js";
import { between, clears, room } from "./layout.js";
import { Claims } from "./marks.js";
import { GROUPS, rowsOf } from "./menu.js";
import { Options } from "./options.js";
import { KEYS } from "./playback/subjects.js";
import { point, sight } from "./sight.js";

const RADIANS = Math.PI / 180, near = (a, b, by = 1e-9) => assert.ok(Math.abs(a - b) <= by, `${a} is not ${b}`);

test("every part has an id of its own, options that can be declared, and groups that the menu has", () => {
  const options = new Options({ storage: () => null });
  for (const feature of FEATURES) options.declare(feature.options ?? []);
  assert.equal(new Set(FEATURES.map((feature) => feature.id)).size, FEATURES.length);
  const keys = [...options.all.flatMap((option) => (option.key ? [option.key.toLowerCase()] : [])), ...Object.values(KEYS)], shell = ["o", ",", "0", "+", "=", "-", "_"];
  assert.equal(new Set([...keys, ...shell]).size, keys.length + shell.length, `a key is used twice: ${keys}`);
  for (const option of options.all) assert.ok(GROUPS.includes(option.group), `${option.id}: ${option.group}`);
  for (const id of ["layer", "days", "pause", "whole", "tour", "about"]) assert.ok(options.option(id), id);
});

test("a part that fails is left out, and the others go on", () => {
  const said = [], heard = [], parts = caller([
    { id: "bad", frame() { throw new Error("no"); }, view: () => 1 },
    { id: "good", frame: (...args) => heard.push(args.length), view: () => 2, place: (page, disc) => ({ ...disc, radius: disc.radius / 2 }) },
    { id: "none" },
  ], (words) => said.push(words));
  assert.equal(parts.first("view"), 1);
  parts.each("frame", 1, 2);
  parts.each("frame", 1, 2);
  assert.deepEqual([said.length, heard, parts.first("view"), parts.first("tap")], [1, [2, 2], 2, undefined]);
  assert.deepEqual(parts.pass("place", {}, { radius: 100, x: 5 }), { radius: 50, x: 5 });
});

test("the menu has the rows of its options in order, and says which are chosen and which cannot be", () => {
  const page = { isHome: true, options: new Options({ storage: () => null }) };
  page.options.page = page;
  page.options.declare([
    { id: "speed", group: "Playback", order: 30, kind: "one", name: "Speed", values: [{ value: 1, name: "Normal" }, { value: 5, name: "Slow", isOff: true }], default: 1 },
    { id: "pause", group: "Playback", order: 10, kind: "action", name: () => "Pause", key: "p" },
    { id: "turn", group: "Playback", order: 20, kind: "switch", name: "Turn the Globe", default: true, enabled: (page) => !page.isHome },
    { id: "list", group: "Playback", order: 40, kind: "data", accepts: Array.isArray, default: [] },
  ]);
  assert.deepEqual(rowsOf("Playback", page).map((row) => [row.type, row.name, !!row.isChecked, row.isEnabled, row.hint]), [
    ["action", "Pause", false, true, "P"], ["switch", "Turn the Globe", true, false, undefined], ["heading", "Speed", false, undefined, undefined],
    ["radio", "Normal", true, true, undefined], ["radio", "Slow", false, false, undefined],
  ]);
  assert.deepEqual(rowsOf("Appearance", page), []);
});

/** What the shader's globe() does for a pixel, from globe.wgsl: the place under it, or null beside the globe. */
function under(x, y, { longitude, latitude, center, radius, distance, reach }) {
  const p = [(x - center[0]) / radius, -(y - center[1]) / radius];
  if (Math.hypot(...p) >= 1) return null;
  const long = Math.hypot(p[0] * distance / reach, p[1] * distance / reach, distance), ray = [p[0] * distance / reach / long, p[1] * distance / reach / long, -distance / long];
  const b = distance * ray[2], way = -b - Math.sqrt(Math.max(b * b - distance * distance + 1, 0)), n = [ray[0] * way, ray[1] * way, distance + ray[2] * way];
  const [cl, sl] = [Math.cos(latitude * RADIANS), Math.sin(latitude * RADIANS)], g = [n[0], n[1] * cl + n[2] * sl, n[2] * cl - n[1] * sl];
  return { latitude: Math.asin(Math.min(Math.max(g[1], -1), 1)) / RADIANS, longitude: Math.atan2(g[0], g[2]) / RADIANS + longitude };
}
test("a place is put on the pixel where the shader draws it, from the whole globe to close in", () => {
  for (const [height, ratio] of [[WHOLE, 1], [WHOLE, 2], [1.7, 2], [0.3, 1]]) for (const [longitude, latitude] of [[-150, -14], [179, 62], [10, -90]]) {
    const at = disc(height, { radius: 384, x: 700, y: 432 }, 1440, 900, 0.08), look = { longitude, latitude, center: [at.x * ratio, at.y * ratio], radius: at.radius * ratio, distance: at.distance, reach: at.reach, pixelRatio: ratio };
    const { project } = sight(look);
    let seen = 0;
    for (let x = 5; x < 1440 * ratio; x += 97) for (let y = 5; y < 900 * ratio; y += 83) {
      const place = under(x, y, look);
      if (!place) continue;
      const back = project(point(place.latitude, place.longitude));
      assert.ok(back && back.facing > 0 && back.facing <= 1);
      near(back.x * ratio, x, 1e-3);
      near(back.y * ratio, y, 1e-3);
      ++seen;
    }
    assert.ok(seen > 40, `${seen}`);
    near(project(point(latitude, longitude)).facing, 1);
    assert.equal(project(point(-latitude, longitude + 180)), null);
    // Just inside the edge and just beyond it.
    const edge = Math.acos(1 / at.distance) / RADIANS;
    if (latitude === -14) for (const [by, isSeen] of [[-0.01, true], [0.01, false]]) assert.equal(!!project(point(latitude + edge + by, longitude)), isSeen);
  }
});

test("two things never take one place: the home before events, events before cities", () => {
  const claims = new Claims(), box = (left, top, right = left + 50, bottom = top + 10) => ({ left, top, right, bottom });
  assert.ok(claims.claim(box(0, 0), "city"));
  assert.ok(!claims.claim(box(40, 5), "city"));
  assert.ok(!claims.claim(box(51, 0), "city"), "two points of room");
  assert.ok(claims.claim(box(53, 0), "city"));
  assert.ok(claims.claim(box(40, 5), "event"), "both cities give way");
  assert.ok(!claims.claim(box(0, 5), "city"));
  assert.ok(!claims.claim(box(60, 5), "event"));
  assert.ok(claims.claim(box(60, 5), "home") && claims.claim(box(0, 0), "city"));
  assert.ok(claims.claim(box(60, 5), "page") && !claims.claim(box(60, 5), "home"));
  claims.clear();
  assert.ok(claims.claim(box(60, 5), "city"));
  assert.throws(() => claims.claim(box(0, 0), "town"), /Not a rank/);
});

test("the values of cells are those stored, at the cell nearest to a place, also across the date line and at the poles", () => {
  assert.deepEqual([[-90, -180], [90, 179.9], [0, 0], [-14, 180], [12.1, -0.2]].map(([a, o]) => cellOf(a, o)), [0, 720 * 1152, 360 * 1152 + 576, 304 * 1152, 408 * 1152 + 575]);
  assert.equal(cellOf(5, 179.8), 380 * 1152 + 1151);
  assert.equal(cellOf(5, 540), cellOf(5, 180));
  const field = new Uint16Array(1152 * 721), at = cellOf(40, -111);
  [field[at], field[0], field[1], field[1152 * 721 - 1]] = [0x3c00, 0x3555, 0x0001, 0x7bff];
  const bytes = new Uint8Array(field.buffer.byteLength + 1);   // also where it does not start on an even byte
  bytes.set(new Uint8Array(field.buffer), 1);
  for (const one of [new Uint8Array(field.buffer), bytes.subarray(1)]) {
    assert.deepEqual([...values(one, [at, 0, 1, 1152 * 721 - 1, 2, -1, 1152 * 721, 1.5])], [1, 0.333251953125, 2 ** -24, 65504, 0, NaN, NaN, NaN]);
  }
});

test("the globe keeps the place it had, and on a phone it is as wide as the screen allows", () => {
  const boxes = [{ left: 24, top: 20, right: 324, bottom: 160 }, { left: 24, top: 790, right: 519.890625, bottom: 880 }, { left: 1099, top: 846, right: 1416, bottom: 880 }];
  assert.deepEqual(room(1440, 900, boxes), { radius: 384, x: 720, y: 432 });
  assert.deepEqual(between(390, 130, 650), { radius: 187, x: 195, y: 390 });
  assert.deepEqual(between(390, 130, 450), { radius: 152, x: 195, y: 290 });
  const globe = { radius: 384, x: 720, y: 432 }, box = { left: 24, top: 200, right: 300, bottom: 280 };
  assert.ok(clears(box, globe, [], 1440, 900));
  assert.ok(!clears({ ...box, right: 400 }, globe, [], 1440, 900) && !clears(box, globe, [{ ...box, left: 200 }], 1440, 900) && !clears({ ...box, left: -1 }, globe, [], 1440, 900));
});

test("the clock goes to the field nearest to a time", () => {
  const clock = new Clock(), slots = Array.from({ length: 5 }, (_, i) => ({ time: i * 100, state: "waiting" }));
  clock.take(slots, null);
  for (const [time, position] of [[240, 2], [1e9, 4], [-5, 0], [NaN, 0]]) { clock.seek(time); assert.equal(clock.position, position); }
});

test("a link's time widens the days as far as it needs, and no farther", () => {
  const newest = Date.UTC(2027, 0, 1, 1, 30), name = (time) => new Date(time).toISOString().replace(/^(\d+)-(\d\d)-(\d\d)T(\d\d):(\d\d).*/, "$1$2$3_$4$5");
  const fields = Array.from({ length: 240 }, (_, i) => ({ time: name(newest - i * STEP) }));
  for (const [time, days] of [["20261212_2100", 30], ["20261225_0130", 10], ["20261231_0130", 3], ["20270101_0130", 3], ["20261101_0000", undefined], ["20270301_0000", undefined]]) assert.equal(daysFor(fields, timeOf(time), [3, 10, 30]), days, time);
  assert.equal(daysFor([], newest, [3, 10, 30]), undefined);
});

test("the data's address answers for the names of the layout, and for nothing else", async () => {
  for (const name of ["index.json", "events.json", "salt/index.json", "sulfate-nitrate/places.bin", "all-aerosols/20261230_2230.f16z"]) assert.ok(NAME.test(`data/v1/${name}`), name);
  for (const name of [
    "data/v1/places.bin", "data/v1/salt/events.json", "data/v1/Salt/places.bin", "data/v1/salt/places.bin.gz", "data/v1/salt/../places.bin", "data/v1//places.bin", "data/v1/salt/x/places.bin",
    "data/v1/eventsxjson", "data/v1/events.json/", "data/v1/events.json\n", "data/v1/other.json", "data/v2/events.json", "xdata/v1/events.json", "data/v1/salt/homes.bin", "data/v1/salt/20261230.f16z", "delete.txt", "",
  ]) assert.ok(!NAME.test(name), name);
  let asked = 0;
  const FIELDS = { get: async () => { ++asked; return { body: "x", size: 1, httpEtag: '"e"' }; } };
  const ask = async (name) => { const { status, headers } = await route.fetch(new Request(`https://example.org/data/v1/${name}`), { FIELDS }); return [status, headers.get("Content-Type"), headers.get("Cache-Control")]; };
  assert.deepEqual(await ask("events.json"), [200, "application/json", "public, max-age=300"]);
  assert.deepEqual(await ask("salt/places.bin"), [200, "application/octet-stream", "public, max-age=300"]);
  assert.deepEqual(await ask("salt/20261230_2230.f16z"), [200, "application/octet-stream", "public, max-age=31536000, immutable"]);
  assert.equal((await ask("salt/homes.bin"))[0], 404);
  assert.equal(asked, 3);
});

test("the page names every style sheet, and every file it names is there", () => {
  const html = readFileSync(new URL("../index.html", import.meta.url), "utf8");
  for (const [, file] of html.matchAll(/(?:href|src)="((?:css|js)\/[^"]+)"/g)) assert.ok(existsSync(new URL(`../${file}`, import.meta.url)), file);
  for (const file of readdirSync(new URL("../css", import.meta.url))) assert.ok(html.includes(`css/${file}`), file);
});
