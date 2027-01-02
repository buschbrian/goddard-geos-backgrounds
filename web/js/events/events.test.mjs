// node --test web/js. Made-up storms and fires only. The cases and numbers are those of EventsTests.swift and MapClassTests.swift.
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { LAYERS, ramp } from "../layers.js";
import { rowsOf } from "../menu.js";
import { Options } from "../options.js";
import { CLEARANCE, KEY, contrast, inkOf, key, lineInk, okLab, overOcean, parts, reach } from "./marks.js";
import part, { asOf } from "./index.js";
import { MOST, Names, WIDEST } from "./names.js";
import { CADENCE, DAY, FADE, FIRE_SIZES, HURRICANE, KINDS_OF, Report, TAIL, credit, distance, fold, has, kindsOf, point, read, sorted } from "./reports.js";

const HOUR = 3_600_000, RADIANS = Math.PI / 180, NIGHT = { page: [0, 0, 0], ocean: [0.04, 0.05, 0.11] };
const at = (text) => Date.parse(text), near = (a, b, by = 1e-6, what = "") => assert.ok(Math.abs(a - b) <= by, `${a} is not ${b} ${what}`);
/** An event from its reports, each a date or milliseconds, a longitude, a latitude and a size. */
const event = (id, name, kind, reports, sources = ["x"]) => new Report({ id, name, kind, sources, fixes: reports.map(([time, longitude, latitude, size = null]) => ({ time: new Date(time).getTime(), place: point(latitude, longitude), size })) });
const north = (p) => Math.asin(p[1]) / RADIANS, east = (p) => Math.atan2(p[0], p[2]) / RADIANS;

test("an event is shown only when it was reported", () => {
  const storm = event("storm", "Tropical Cyclone A", "storm", [["2026-12-20T00:00:00Z", 10, 0], ["2026-12-20T12:00:00Z", 14, 0], ["2026-12-22T00:00:00Z", 20, 0], ["2026-12-22T06:00:00Z", 22, 0]]);
  const fire = event("fire", "Wildfire in B", "fire", [["2026-12-20T19:00:00Z", 30, 5]]), longitude = (one, time) => { const place = one.place(at(time)); return place && east(place.point); };
  assert.equal(event("once", "Tropical Cyclone C", "storm", [["2026-12-20T00:00:00Z", 10, 0]]).spans.length, 0, "one report has no track");
  assert.equal(event("leap", "Tropical Cyclone D", "storm", [["2026-12-20T00:00:00Z", 10, 0], ["2026-12-20T06:00:00Z", 90, 0]]).spans.length, 0, "no storm crosses 80° in 6 hours");
  near(longitude(storm, "2026-12-20T06:00:00Z"), 12, 0.01);
  assert.equal(longitude(storm, "2026-12-19T23:59:00Z"), null);
  assert.equal(longitude(storm, "2026-12-20T12:01:00Z"), null, "36 hours without a report");
  near(longitude(storm, "2026-12-22T05:59:59Z"), 22, 0.01);
  assert.equal(longitude(storm, "2026-12-22T06:01:00Z"), null);
  assert.ok(!longitude(fire, "2026-12-19T23:59:00Z") && !longitude(fire, "2026-12-21T00:01:00Z"));
  assert.equal(fire.place(at("2026-12-20T12:00:00Z")).strength, 1);
  assert.ok(fire.place(at("2026-12-20T00:30:00Z")).strength < 0.2);
  assert.ok(storm.isReadable(2) && !fire.isReadable(2) && fire.isReadable(8) && fire.isReadable(Infinity));
});

test("a storm is only as strong as its report", () => {
  const days = ["2026-12-10T00:00:00Z", "2026-12-10T06:00:00Z", "2026-12-10T12:00:00Z", "2026-12-10T18:00:00Z"], sizes = [null, 63, 64, 35];
  const storm = event("x", "Tropical Cyclone A", "storm", days.map((day, i) => [day, 60, -10 - i, sizes[i]]));
  assert.deepEqual(days.map((day) => storm.mark(at(day))), ["unknown", "below", "hurricane", "below"].map((strength) => ({ kind: "storm", strength, isSouth: true })));
  assert.equal(storm.mark(at("2026-12-10T11:59:00Z")).strength, "below", "the next report is not known yet");
  assert.equal(storm.hectares, 0);
  assert.equal(event("x", "A", "storm", days.map((day) => [day, 60, 12])).mark(at(days[1])).isSouth, false);
});

test("a track ends at the time shown", () => {
  const days = Array.from({ length: 20 }, (_, i) => Date.UTC(2026, 11, i + 1)), storm = event("x", "A", "storm", days.map((day, i) => [day, 60, i, 40])), { fixes } = storm.spans[0];
  for (let hour = 0; hour <= 19 * 24; hour += 5) {
    const now = days[0] + hour * HOUR, track = storm.track(now), known = fixes.filter((fix) => fix.time <= now && fix.time > now - TAIL);
    assert.deepEqual(track.map((one) => one.place), known.map((fix) => fix.place).reverse(), `hour ${hour}`);
    assert.ok(track.every(({ age }, i) => age >= 0 && age < 1 && age >= (track[i - 1]?.age ?? 0)));
  }
  assert.ok(days.every((day) => !storm.line(day).length), "reports a day apart are not joined as others are");
  const far = event("x", "A", "storm", [[days[0], 60, 0], [days[0] + 6 * HOUR, 60, 1], [days[2], 60, 2], [days[2] + 6 * HOUR, 60, 3]]);
  assert.ok(far.spans.length === 2 && !far.line(days[2] + HOUR, true).length, "nothing is across more than a day");
  assert.ok(!storm.track(days[0] - 1).length && !storm.track(days[19] + 1).length);
  assert.equal(event("x", "A", "fire", [[days[0], 60, 0, 9000]]).track(days[0] + HOUR).length, 0);
});

test("a line joins reports and stays open across a gap", () => {
  // Every 6 hours, but for one of 12 after the fifth report.
  const hours = [0, 6, 12, 18, 24, 36, 42, 48, 54, 60], start = at("2026-12-10T00:00:00Z"), storm = event("x", "A", "storm", hours.map((hour, i) => [start + hour * HOUR, 60, 3 * i, 40]));
  const sum = (line) => line.reduce((all, [from, to]) => all + north(to) - north(from), 0);
  assert.equal(storm.spans.length, 1);
  for (let minute = 1; minute <= 60 * 60; minute += 7) {
    const now = start + minute * 60_000, line = storm.line(now), shown = storm.place(now).point, gap = storm.line(now, true), top = north(shown);
    assert.ok(line.every(([from, to]) => north(to) <= top + 1e-6 && north(from) < north(to)), "no part is after the time shown");
    assert.ok(line.every(([from, to]) => north(to) <= 12 + 1e-6 || north(from) >= 15 - 1e-6), "no part is across the gap");
    assert.ok(line.every(([from, to]) => Math.abs(Math.hypot(...from) - 1) < 1e-9 && distance(from, to) <= 0.051));
    // It reaches the storm, but not in the gap.
    assert.equal(line.length > 0 && distance(line.at(-1)[1], shown) < 1e-9, !(minute > 24 * 60 && minute <= 36 * 60), `${minute}`);
    assert.ok(gap.every(([from, to]) => north(from) >= 12 - 1e-6 && north(to) <= Math.min(15, top) + 1e-6));
    near(sum(gap), Math.min(Math.max(top - 12, 0), 3), 1e-6, `${minute}`);
    near(sum(line), Math.min(top, 12) + Math.max(top - 15, 0), 1e-6, `${minute}`);
  }
});

test("a fire is as large as its largest report so far", () => {
  const day = "2026-12-10T19:00:00Z", noon = at("2026-12-10T12:00:00Z"), size = (one, time) => one.mark(time).size;
  for (const [area, expected] of [[5000, 0], [9999, 0], [10_000, 1], [49_999, 1], [50_000, 2]]) assert.equal(size(event("x", "A", "fire", [[day, 60, 0, area]]), noon), expected);
  const fire = event("x", "A", "fire", [[day, 60, 0, 6000], ["2026-12-11T19:00:00Z", 60, 0, 60_000]]);
  assert.deepEqual([size(fire, noon), size(fire, noon + DAY), fire.hectares], [0, 2, 60_000], "a later report does not change an earlier day");
  const days = ["2026-12-08", "2026-12-12", "2026-12-13"];
  for (const [areas, sizes] of [[[60_000, null, 6000], [2, 2, 2]], [[6000, null, 20_000], [0, 0, 1]], [[null, null, 60_000], [null, null, 2]]]) {
    const one = event("x", "A", "fire", days.map((date, i) => [`${date}T19:00:00Z`, 60, 0, areas[i]]));
    assert.equal(one.spans.length, 2);
    assert.deepEqual(days.map((date) => size(one, at(`${date}T12:00:00Z`))), sizes);
  }
  assert.equal(size(event("x", "A", "fire", [[day, 60, 0, null], [day, 60, 0, 7000], [day, 60, 0, null]]), noon), 0, "of several on one day the largest counts");
  assert.deepEqual([0, 1, 2].map((one) => reach({ kind: "fire", size: one })), [6, 9, 13]);
});

test("a title is said once, and a long name takes two lines at most", () => {
  const words = (name, kind) => Object.values(event("", name, kind, []).words);
  assert.deepEqual(words("Tropical Cyclone Jenna", "storm"), ["TROPICAL CYCLONE", "Jenna"]);
  assert.deepEqual(words("Super Typhoon Ragasa", "storm"), ["SUPER TYPHOON", "Ragasa"]);
  assert.deepEqual(words("Nor'easter", "storm"), ["SEVERE STORM", "Nor'easter"]);
  assert.deepEqual(words("Hurricane", "storm"), ["SEVERE STORM", "Hurricane"]);
  assert.deepEqual(words("Wildfire in South Sudan, Chad", "fire"), ["WILDFIRE", "South Sudan, Chad"]);
  assert.deepEqual(words("Wildfire Marsh 2, Yuma, Arizona", "fire"), ["WILDFIRE", "Marsh 2, Yuma, Arizona"]);
  assert.deepEqual(words("Prescribed Fire RX Upper Shirts, Boise, Idaho", "fire"), ["PRESCRIBED FIRE", "RX Upper Shirts, Boise, Idaho"], "a planned burn is not a wildfire");

  const width = (text) => 7.2 * text.length, folded = (name) => fold(name, WIDEST, width);
  assert.deepEqual(folded("Ghana"), ["Ghana"]);
  assert.deepEqual(folded("Central African Rep., South Sudan"), ["Central African Rep.,", "South Sudan"]);
  assert.ok(folded("Central African Republic, Democratic Republic…").join(" ").endsWith("…"));
  for (const name of ["Central African Republic, South Sudan, Sudan, Chad, Cameroon", "W".repeat(60), "TXBRR-HFR-FY26-RX-Austin Bayou, Brazoria, Texas", "a b c d e f g h i j k l m n o p q r s t u v w x y z a b c d e f"]) {
    const lines = folded(name);
    assert.ok(lines.length <= 2 && lines.every((line) => line && width(line) <= WIDEST), `${lines}`);
  }
});

test("the credit names who reported, and a layer knows whether it has events", () => {
  const of = (sources, room = 100) => credit(sources.map((source, i) => event(`${i}`, "Fire", "fire", [["2026-12-20T00:00:00Z", 0, 0]], [source].filter((one) => !one.includes(" ")))), (text) => text.length <= room);
  assert.equal(of(["IRWIN", "GDACS", "GDACS"]), "Events: GDACS, IRWIN via NASA EONET, approximate");
  assert.equal(of(["IRWIN", "GDACS", "GDACS"], 46), "Events: GDACS, IRWIN, NASA EONET, approximate");
  assert.equal(of(["IRWIN", "GDACS", "JTWC"], 46), "Events: GDACS, IRWIN, JTWC via NASA EONET");
  assert.equal(of(["A", "B", "C", "D", "E"]), "Events: A, B, C and 2 more via NASA EONET, approximate");
  assert.equal(of(["not an abbreviation"]), "Events: NASA EONET reports, approximate");

  const events = [event("a", "Storm A", "storm", [["2026-12-20T00:00:00Z", 0, 0], ["2026-12-21T00:00:00Z", 0, 0]]), event("b", "Fire B", "fire", [["2026-12-20T00:00:00Z", 0, 0]])];
  const window = [at("2026-12-01T10:30:00Z"), at("2026-12-31T07:30:00Z")];
  assert.ok(has(events, ["carbon"], ...window) && !has(events, ["carbon"], ...window, 2), "too fast to read");
  assert.ok(has([], ["rain"], ...window), "not known before there is a list");
  assert.ok(has(events, ["rain"], ...window) && !has(events, ["sulfate-nitrate"], ...window) && !has(events, ["rain"], window[0] + 25 * DAY, window[1] + 25 * DAY));
  assert.deepEqual(kindsOf(["salt", "carbon"]), ["storm", "fire"]);
  assert.deepEqual(Object.keys(KINDS_OF), Object.keys(LAYERS));
  assert.deepEqual([["rain"], ["carbon"], ["dust"], ["all-aerosols"]].map((layers) => key(kindsOf(layers)).map((one) => one.word)), [["storm", "64+ kt"], ["wildfire"], [], ["storm", "64+ kt", "wildfire"]]);
});

test("the published list is read, and one bad entry does not lose the rest", () => {
  const fix = ["2026-12-20T19:00:00Z", 10, 20, 9000], good = { id: "good", kind: "fire", name: "Wildfire in A", sources: ["GDACS"], fixes: [fix] };
  const list = (...events) => ({ version: 1, updated: "2026-12-31T00:00:00Z", source: "NASA EONET", events });
  const { updated, events } = read(list(good, null, 5, {}, { ...good, kind: "volcano" }, { ...good, name: 5 }, { ...good, fixes: [["yesterday", 0, 0, null], [fix[0], null, 0, 1], [fix[0], 200, 0, 1], [fix[0], 0, 0, "9"]] },
    { ...good, id: "larger", fixes: [fix, null, [fix[0], 0, 0, 20_000]] }, { ...good, id: "storm", kind: "storm", fixes: [fix, ["2026-12-21T01:00:00Z", 11, 20, null]] }));
  assert.equal(updated, at("2026-12-31T00:00:00Z"));
  assert.deepEqual(events.map((one) => one.id), ["storm", "larger", "good"], "storms, then the largest fires first");
  assert.deepEqual([events[1].hectares, events[2].sources], [20_000, ["GDACS"]]);
  for (const bad of [null, 5, {}, { ...list(good), version: 2 }, { ...list(good), events: 5 }, { ...list(good), updated: "soon" }]) assert.equal(read(bad), null);
});

// MARK: Symbols

/** A path as closed loops of points: M, C, A for half circles, H and Z are all that the marks use. */
function loops(d) {
  const all = [];
  let loop, x, y;
  for (const [, letter, text] of d.matchAll(/([MCAHZ])([^MCAHZ]*)/g)) {
    const v = (text.match(/-?[\d.]+/g) ?? []).map(Number);
    if (letter === "M") { [x, y] = v; all.push(loop = [[x, y]]); } else if (letter === "H") loop.push([(x = v[0]), y]);
    else if (letter === "C") {
      for (let i = 1; i <= 16; ++i) { const t = i / 16, b = [(1 - t) ** 3, 3 * t * (1 - t) ** 2, 3 * t * t * (1 - t), t ** 3]; loop.push([0, 1].map((k) => b[0] * [x, y][k] + b[1] * v[k] + b[2] * v[2 + k] + b[3] * v[4 + k])); }
      [x, y] = v.slice(4);
    } else if (letter === "A") {
      const [r, , , , sweep, a, b] = v, middle = [(x + a) / 2, (y + b) / 2], from = Math.atan2(y - middle[1], x - middle[0]);
      near(Math.hypot(a - x, b - y), 2 * r, 1e-3);
      for (let i = 1; i <= 24; ++i) { const turn = from + ((sweep ? 1 : -1) * Math.PI * i) / 24; loop.push([middle[0] + r * Math.cos(turn), middle[1] + r * Math.sin(turn)]); }
      [x, y] = [a, b];
    }
  }
  return all;
}
const edges = (loop) => loop.map((p, i) => [p, loop[(i + 1) % loop.length]]);
/** Whether a mark has ink at a point, by the rule that a canvas fills with. */
function inker(mark) {
  const all = parts(mark).map(({ d, line }) => ({ sides: loops(d).flatMap(edges), line }));
  return (x, y) => all.some(({ sides, line }) => {
    if (line) return sides.some(([[a, b], [c, d]]) => { const s = (c - a) ** 2 + (d - b) ** 2, t = s ? Math.min(Math.max(((x - a) * (c - a) + (y - b) * (d - b)) / s, 0), 1) : 0; return Math.hypot(a + t * (c - a) - x, b + t * (d - b) - y) <= line / 2; });
    let turns = 0;
    for (const [[a, b], [c, d]] of sides) if (b > y !== d > y && x < a + ((y - b) / (d - b)) * (c - a)) turns += d > b ? 1 : -1;
    return turns !== 0;
  });
}
function area(mark) {
  const has = inker(mark), step = 0.2;
  let all = 0;
  for (let y = -14; y < 14; y += step) for (let x = -14; x < 14; x += step) if (has(x + step / 2, y + step / 2)) ++all;
  return all * step * step;
}
const storm = (strength, isSouth = false) => ({ kind: "storm", strength, isSouth }), flame = (size) => ({ kind: "fire", size });

test("the arms turn the other way south of the equator, and each strength looks different", () => {
  const strengths = ["unknown", "below", "hurricane"];
  for (const strength of strengths) {
    const up = inker(storm(strength)), down = inker(storm(strength, true));
    let differs = 0;
    for (let y = -10; y <= 10; y += 0.5) for (let x = -10; x <= 10; x += 0.5) { assert.equal(up(x + 0.01, y + 0.01), down(-x - 0.01, y + 0.01)); differs += up(x, y) !== down(x, y); }
    assert.ok(differs > 80);
    // North of the equator the upper arm, followed outward, goes from the left over the top to the right: its tip is at the upper right.
    const tip = parts(storm(strength)).flatMap(({ d }) => loops(d).flat()).reduce((a, b) => (b[1] < a[1] ? b : a));
    assert.ok(tip[0] > 0 && tip[1] < -10 && Math.hypot(...tip) <= reach(storm(strength)));
  }
  // In the middle and 2 points over it: a dash in an open ring, an open ring, a full one.
  assert.deepEqual(strengths.map((one) => { const has = inker(storm(one)); return [has(0, 0), has(0, -2)]; }), [[true, false], [false, false], [true, true]]);
  for (const strength of strengths) { const has = inker(storm(strength)); for (let a = 0; a < 72; ++a) assert.ok(has(4.8 * Math.cos(a / 11.46), 4.8 * Math.sin(a / 11.46)), "the ring is whole"); }
  const areas = strengths.map((one) => area(storm(one)));
  assert.ok(areas[0] < areas[1] && areas[2] / areas[1] >= 1.35, `${areas}`);
});

test("a fire without an area is an outline of the smallest flame", () => {
  const open = inker(flame(null)), full = inker(flame(0));
  assert.ok(!open(0, 1.2) && full(0, 1.2));
  assert.ok(area(flame(null)) < 0.75 * area(flame(0)) && area(flame(0)) < area(flame(1)) && area(flame(1)) < area(flame(2)));
  for (const size of [null, 0, 1, 2]) for (const [x, y] of parts(flame(size)).flatMap(({ d }) => loops(d).flat())) assert.ok(Math.hypot(x, y) <= reach(flame(size)) * 1.02);
});

test("the inks keep away from the data's colors", () => {
  for (const [name, kinds] of Object.entries(KINDS_OF)) for (const kind of kinds) {
    const colors = [overOcean(ramp(LAYERS[name]), NIGHT.ocean)], ink = inkOf(kind, colors), linear = ink.map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4)), own = okLab(linear);
    for (const color of colors[0]) assert.ok(Math.hypot(...okLab(color).map((v, k) => v - own[k])) >= CLEARANCE, `${kind} over ${name}`);
  }
  assert.ok(contrast(lineInk(inkOf("storm", []), NIGHT.page), NIGHT.page) >= 9);
});

// MARK: Names

const TYPE = { kind: { height: 14, width: (text) => Math.ceil(7.6 * text.length) }, name: { height: 17, width: (text) => Math.ceil(7.5 * text.length) } };
const DISC = { x: 600, y: 600, radius: 480 };
/** The app's Sight, with y down. */
function view(longitude, latitude = 0, disc = DISC) {
  const [o, a] = [longitude * RADIANS, latitude * RADIANS];
  const see = ([x, y, z]) => {
    const right = x * Math.cos(o) - z * Math.sin(o), front = z * Math.cos(o) + x * Math.sin(o), up = y * Math.cos(a) - front * Math.sin(a), deep = front * Math.cos(a) + y * Math.sin(a), k = (disc.radius * Math.sqrt(35)) / (6 - deep);
    return deep > 1 / 6 ? { x: disc.x + right * k, y: disc.y - up * k, facing: (deep - 1 / 6) / (5 / 6) } : null;
  };
  return { disc, see, latitude };
}
const overlaps = (a, b) => a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom;
const START = at("2026-12-01T10:30:00Z");

test("a name belongs to its layer and leaves with it", () => {
  const events = [event("s", "Storm", "storm", [["2026-12-20T00:00:00Z", 0, 30], ["2026-12-21T00:00:00Z", 0, 30]]), event("f", "Fire", "fire", [["2026-12-20T00:00:00Z", 0, 0]])], names = new Names(TYPE);
  const show = (layers, more = {}) => { names.update({ events, layers, time: at("2026-12-20T12:00:00Z"), view: view(0), ...more }); return names.shown; };
  for (const [layer, expected] of [["salt", ["Storm"]], ["rain", ["Storm"]], ["carbon", ["Fire"]], ["sulfate-nitrate", []], ["dust", []], ["all-aerosols", ["Storm", "Fire"]]]) {
    assert.deepEqual(show([layer]).map((one) => [one.event.name, one.opacity]), expected.map((name) => [name, 1]));
  }
  assert.ok(show(["all-aerosols"], { strength: 0.25 }).every((one) => one.opacity === 0.25 && one.markOpacity === 0.25));
  assert.equal(show(["all-aerosols"], { view: view(180) }).length, 0);
  // A day passes in 2 seconds at the fastest speed. A storm's track is still long enough to read.
  assert.deepEqual(show(["all-aerosols"], { secondsPerDay: 2 }).map((one) => one.event.name), ["Storm"]);
});

test("names never touch, leave the globe or flicker", () => {
  let seed = 7;
  const random = (low, high) => { seed = (seed * 48271) % 2147483647; return low + (high - low) * (seed / 2147483647); };
  const events = sorted([
    ...Array.from({ length: 240 }, (_, i) => event(`f${i}`, `Wildfire in Place ${i}`, "fire", [[Date.UTC(2026, 11, 15 + (i % 16), 19), random(-180, 180), random(-40, 60), 5000 + i]])),
    ...Array.from({ length: 6 }, (_, i) => event(`s${i}`, `Tropical Cyclone ${i}`, "storm", Array.from({ length: 17 }, (_, k) => [Date.UTC(2026, 11, 15 + k), i * 60 - 180 + k, k - 20]))),
  ]), names = new Names(TYPE);
  let before = new Map(), came = 0, most = 0, short = 0;
  const since = new Map();
  for (let frame = 0; frame < 14_400; ++frame) {
    const clock = frame / 60, phase = clock / 240;
    names.update({ events, layers: ["all-aerosols"], time: START + phase * 239 * 3 * HOUR, view: view(-150 - 360 * phase, -14) }, clock);
    const shown = names.shown.filter((one) => one.opacity > 0), now = new Map(shown.map((one) => [one.event.name, one]));
    most = Math.max(most, shown.length);
    shown.forEach((a, i) => {
      for (const x of [a.box.left, a.box.right]) for (const y of [a.box.top, a.box.bottom]) assert.ok(Math.hypot(x - DISC.x, y - DISC.y) < DISC.radius);
      for (const b of shown.slice(0, i)) assert.ok(!overlaps(a.box, b.box));
      for (const mark of a.boxes) assert.ok(!overlaps(mark, a.box), `${a.event.name} is over its own mark or track`);
      const last = before.get(a.event.name);
      if (last) assert.ok(Math.abs(a.opacity - last.opacity) < 0.08 && Math.hypot(a.box.left - last.box.left, a.box.top - last.box.top) < 1.5);
      else { ++came; since.set(a.event.name, clock); assert.ok(a.opacity < 0.08, "fades in"); }
    });
    for (const [name, last] of before) if (!now.has(name)) { assert.ok(last.opacity < 0.08, "fades out"); short += clock - since.get(name) < 1; }
    before = now;
  }
  assert.ok(most === MOST && came > 40, `${most} ${came}`);
  assert.ok(short < came * 0.1, `${short} of ${came} stayed for less than a second`);
});

test("a name leaves before it touches another", () => {
  const events = ["A", "B"].map((name, i) => event(name, `Cyclone ${name}`, "storm", Array.from({ length: 16 }, (_, k) => [Date.UTC(2026, 11, 15 + k), i * 12, 0]))), names = new Names(TYPE), counts = [];
  let last = 1;
  for (let frame = 0; frame < 1_200; ++frame) {
    names.update({ events, layers: ["rain"], time: at("2026-12-20T12:00:00Z"), view: view(6 - (frame / 1_200) * 75) }, frame / 60);
    const shown = names.shown.filter((one) => one.opacity > 0), second = names.shown.find((one) => one.event.id === "B");
    if (shown.length === 2) assert.ok(!overlaps(shown[0].box, shown[1].box));
    if (frame > 60 && second) { assert.ok(last - second.opacity < 0.08, "fades, never cut off"); last = second.opacity; }
    if (counts.at(-1) !== shown.length) counts.push(shown.length);
  }
  assert.ok(counts.slice(0, 3).join() === "0,2,1" && counts.length <= 6 && counts.at(-1) <= 1, `${counts}`);
});

/** A storm with a report every 6 hours for 4 days, and the time of the one in the middle. */
const passing = (id, place) => event(id, `Tropical Cyclone ${id}`, "storm", Array.from({ length: 17 }, (_, i) => [START + DAY * (10 + i / 4), ...place(i), 50])), MIDDLE = START + 12 * DAY;

test("a name is there in full or not at all, and the home keeps its own", () => {
  let marks = 0, named = 0;
  for (let latitude = -80; latitude <= 80; latitude += 10) for (let longitude = -80; longitude <= 80; longitude += 10) {
    const events = [passing("Somewhere", (i) => [longitude + (i - 8) / 4, latitude]), passing("B", (i) => [longitude + 8 + (i - 8) / 4, latitude - 6])];
    for (const clocks of [[null], [0, 0.25, 0.5, 0.75, 1, 1.25, 1.5]]) {
      const names = new Names(TYPE), kept = { left: 560, top: 570, right: 650, bottom: 592 };
      for (const clock of clocks) names.update({ events, layers: ["rain"], time: MIDDLE, view: view(0, -14), kept }, clock);
      for (const one of names.shown) {
        assert.ok(one.opacity === 0 || one.opacity >= 0.95, `${latitude} ${longitude} ${one.opacity}`);
        if (one.opacity) assert.ok(!overlaps(one.box, kept));
        assert.ok(one.beads.every((a, i) => one.beads.slice(0, i).every((b) => Math.hypot(a.from.x - b.from.x, a.from.y - b.from.y) > (a.width + b.width) / 2 + 2)), "no two beads overlap");
        if (clocks[0] === null && one.event.id === "Somewhere") { ++marks; named += one.opacity > 0; }
      }
    }
  }
  assert.ok(named > marks * 0.75, `${named} of ${marks}`);
});

test("closer in, a name stays on the screen, and what is off it takes no place", () => {
  const disc = { x: 195, y: 422, radius: 2_000 }, screen = { left: 0, top: 0, right: 390, bottom: 844 };
  const events = Array.from({ length: 12 }, (_, i) => passing(`${i}`, () => [i < 8 ? 30 + i : (i - 8) * 1.7, 0]));
  let named = 0;
  for (let longitude = -6; longitude < 10; longitude += 0.5) {
    const names = new Names(TYPE);
    names.update({ events, layers: ["rain"], time: MIDDLE, view: { ...view(longitude, 0, disc), screen } });
    for (const one of names.shown) {
      assert.ok(one.anchor.x > 0 && one.anchor.x < 390);
      if (one.opacity) { ++named; assert.ok(one.box.left >= 11.9 && one.box.right <= 378.1); }
    }
  }
  assert.ok(named > 20, `${named}`);
});

test("what covers the globe hides a mark and sends a name elsewhere, and a name settles", () => {
  const events = [passing("A", () => [0, 0])], names = new Names(TYPE), menu = { left: 560, top: 540, right: 700, bottom: 578 };
  const show = (covers, clock) => { names.update({ events, layers: ["rain"], time: MIDDLE, view: { ...view(0), covers } }, clock); return names.shown[0]; };
  show([], 0);
  for (let i = 1; names.isSettling; ++i) { assert.ok(i < 100); show([], i / 60); }
  const before = show([], 3);
  assert.ok(before.opacity === 1 && overlaps(before.box, menu), JSON.stringify([before.opacity, before.box]));
  // It fades before it moves, and then stands clear of it.
  show([menu], 3.02);
  assert.ok(names.isSettling);
  for (let i = 0; names.isSettling; ++i) { assert.ok(i < 200); show([menu], 3.04 + i / 60); }
  const after = show([menu], 8);
  assert.ok(after.opacity === 1 && !overlaps(after.box, menu) && after.markOpacity === 1);
  assert.equal(show([{ left: 580, top: 500, right: 700, bottom: 700 }], 8.1), undefined, "nothing of an event is under a pane");
});

test("the switch is on by itself, and cannot be turned off in the Events subject", () => {
  const made = (address) => { const page = { layer: null, clock: { slots: [] } }; page.options = new Options({ address, page }); page.options.declare([...part.options, { id: "subject", kind: "data", accepts: (x) => x === "events" || x === "weather" }]); return page; };
  const row = (page) => { const { name, isChecked, isEnabled, hint } = rowsOf("On the Globe", page)[0]; return [name, isChecked, isEnabled, hint]; };
  assert.deepEqual(row(made("http://x/")), ["Storms and Wildfires", true, true, "V"]);
  const off = made("http://x/?events=0");
  assert.deepEqual(row(off), ["Storms and Wildfires", false, true, "V"]);
  off.options.set("subject", "weather", false);
  assert.equal(row(off)[1], false);
  off.options.set("subject", "events", false);
  assert.deepEqual(row(off), ["Storms and Wildfires", true, false, "V"]);
  assert.equal(asOf(at("2027-01-02T04:02:13Z")), "Events as of 2 Jan 2027, 04:02 UTC");
});

const SOURCE = new URL("../../../Sources/SeaSaltBackground/", import.meta.url);
test("the numbers and words are those of the app's source", { skip: !existsSync(new URL("MapClass.swift", SOURCE)) && "The app's source here is older than its symbols" }, () => {
  const [events, layer, marks, species] = ["Events", "EventsLayer", "MapClass", "Species"].map((file) => readFileSync(new URL(`${file}.swift`, SOURCE), "utf8"));
  const has = (source, ...lines) => { for (const line of lines) assert.ok(source.includes(line), line); };
  has(events, `static let fade = ${FADE / HOUR} * 3_600.0`, `static let hurricane = ${HURRICANE}.0`, "static let fireSizes = [10_000.0, 50_000]", `static let tail = ${TAIL / DAY} * day`, `static let cadence = ${CADENCE / HOUR} * 3_600.0`,
    "case .salt, .vapor, .rain, .observedRain, .clouds: [.storm]", "case .carbon, .carbonMonoxide: [.fire]", "case .allAerosols: [.storm, .fire]", "case .dust, .sulfateNitrate, .ozone: []",
    "via NASA EONET, approximate", ", NASA EONET, approximate", '"Events: NASA EONET reports, approximate"', "secondsPerDay >= 5",
    '["Post-Tropical Cyclone", "Potential Tropical Cyclone", "Tropical Cyclone", "Subtropical Storm", "Tropical Storm", "Tropical Depression", "Super Typhoon", "Typhoon", "Hurricane", "Cyclone", "Severe Storm"]', '["Prescribed Fire", "Wildfire in", "Wildfire"]');
  assert.deepEqual(FIRE_SIZES, [10_000, 50_000]);
  has(layer, `static let most = ${MOST}`, `static let widest: CGFloat = ${WIDEST}`, "steps: [CGFloat] = [0, 14, 28, 42, 56]", "(comes, stays): (CGFloat, CGFloat) = (16, 10)", "rim: CGFloat = 12, full = 0.95",
    "inkWidth: CGFloat = 1.6, gapWidth: CGFloat = 0.7, beadWidth: CGFloat = 4.2, casing: CGFloat = 1.2", `"${KEY.title}"`, '"storm", .storm)', '"\\(Int(NaturalEvent.hurricane))+ kt"', '"wildfire", .fire)');
  has(marks, "case .storm: 10.5", "[6, 9, 13][size ?? 0]", "body = 0.515 * k, hole = body * 2 / 3", "let thin: CGFloat = 1.2", `static let clearance = ${CLEARANCE}`, "rgb(0xf957d0)", "rgb(0xa3009e)", "rgb(0xd4840a, 0xbf7000)", "rgb(0x6c0000)", ">= 9.1");
  assert.ok(species.length);
});
