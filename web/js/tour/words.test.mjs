// node --test web/js. Synthetic values only.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { AROUND } from "../broad.js";
import { STEP } from "../fields.js";
import { KEEP, READ, Tour } from "../tour.js";
import { before, card, controls, kilometers, line, where, why } from "./words.js";

const START = Date.UTC(2026, 11, 2, 1, 30), WIDE = 144, CITIES = [{ name: "N'Djamena", latitude: 12.12, longitude: 15.05 }, { name: "Suva", latitude: -18.13, longitude: 178.44 }];
const indexOf = ([latitude, longitude]) => Math.floor((latitude + 90) / 2) * WIDE + Math.floor((longitude + 180) / 2.5);
function means(...spots) {
  const out = new Float64Array(WIDE * 90).fill(0.01);
  for (const [latitude, longitude, strength] of spots) out[indexOf([latitude, longitude])] = strength;
  return out;
}
const slotsOf = (fields, start = START) => fields.map((broad, i) => ({ time: start + i * STEP, state: broad ? "here" : "gone", broad: broad ?? null }));
const day = (...spots) => Array.from({ length: 8 }, () => means(...spots));
const A = [13, 16.25], B = [-29, 101.25], C = [41, -158.75];
const isCalm = true, screen = { radius: 384, width: 1440, height: 900 };
/** Goes there field by field, as the loop does, and gives the words a little after the glide. */
function at(tour, position, from = 0) {
  for (let p = from; p <= position; p += 0.5) tour.follow(p);
  tour.view(position, screen, isCalm);
  return tour.now;
}
const about = (slots, layer = "dust", cities = CITIES) => ({ slots, layer, cities });

test("before it starts", () => {
  assert.equal(before(240), "Goes each day to the region where this layer is strongest, or stays where it is nearly as strong. 30 days, about 12 minutes.");
  assert.match(before(80), / 10 days, about 4 minutes\.$/);
  assert.match(before(238), / About 30 days, about 12 minutes\.$/);
  assert.match(before(8), / 1 day, about 1 minute\.$/);
});

test("the card, and the rule in the README, are about the same numbers", () => {
  const readme = readFileSync(new URL("../../README.md", import.meta.url), "utf8"), [what, means, source, leave] = card("dust", false);
  assert.ok(readme.includes("average over the 1,500 km around it, in the day's first four fields, is greatest") && readme.includes("at least nine tenths of that"));
  assert.deepEqual([AROUND, READ, KEEP], [1500, 4, 0.9]);
  assert.equal(means, "Strongest means the greatest average over the 1,500 km around a place, in the first four fields of a day.");
  assert.match(source, /not from measurements/);
  assert.equal(what, "Each day the tour goes to where dust is strongest, or stays where it is nearly as strong.");
  assert.match(card("rain")[0], /rain and snow are strongest, or stays where they are nearly/);
  assert.equal(leave, "Escape ends the tour.");
  assert.match(card("dust", true)[3], /^Touch the screen/);
});

test("a place has the name of a city within 1,000 km, and otherwise none", () => {
  assert.equal(where({ latitude: 13, longitude: 16.25 }, CITIES), "near N'Djamena, 13° N, 16° E");
  assert.equal(where({ latitude: -29, longitude: 101.25 }, CITIES), "29° S, 101° E");
  assert.equal(where({ latitude: -17, longitude: -178.75 }, CITIES), "near Suva, 17° S, 179° W", "across the date line");
  assert.equal(where({ latitude: 0, longitude: 0 }), "0°, 0°");
  const north = (km) => ({ latitude: (km / 6371) * (180 / Math.PI), longitude: 0 }), city = [{ name: "X", latitude: 0, longitude: 0 }];
  assert.ok(Math.abs(kilometers(north(999), city[0]) - 999) < 1e-6);
  assert.ok(where(north(999), city).startsWith("near X") && !where(north(1001), city).includes("X"));
  assert.ok(where(north(300), [...city, { name: "Y", latitude: 3, longitude: 0 }]).startsWith("near Y"));
});

test("at each place, and on the way", () => {
  const slots = slotsOf([...day([...A, 0.5]), ...day([...A, 0.46], [...B, 0.5]), ...day([...A, 0.2], [...B, 0.5]), ...day([...B, 0.6])]), tour = new Tour(slots, 0);
  assert.deepEqual(line(tour.now, about(slots)), ["Day 1 of 4", "Finding where dust is strongest"]);
  let now = at(tour, 2);
  assert.deepEqual(line(now, about(slots)), ["Day 1 of 4", "Near N'Djamena, 13° N, 16° E", "Strongest average for dust in the first four fields of 2 Dec"]);
  assert.deepEqual(line(now, { ...about(slots), isGliding: true }), ["Day 1 of 4", "Next: near N'Djamena, 13° N, 16° E"]);
  assert.deepEqual(why(now, about(slots)), [
    "This page averaged dust over the 1,500 km around each of 12,960 places, in the first four fields of 2 Dec.",
    "The greatest of those averages, an optical depth of 0.5000, is near N'Djamena, 13° N, 16° E.", "All of this is a model’s output, not a measurement.",
  ]);
  now = at(tour, 10, 2);
  assert.deepEqual(line(now, about(slots)), ["Day 2 of 4", "Near N'Djamena, 13° N, 16° E", "Still within a tenth of the strongest in the first four fields of 3 Dec, so the view stays"]);
  assert.deepEqual(why(now, about(slots, "vapor")).slice(1, 3), ["The greatest of those averages, 0.50 kg/m², is at 29° S, 101° E.", "The one here is 92% of that, and the view stays while it is at least 90%."]);
  now = at(tour, 16, 10);
  assert.deepEqual(line(now, about(slots)), ["Day 3 of 4", "Next: 29° S, 101° E"]);
  now = at(tour, 26, 16);
  assert.deepEqual(line(now, about(slots)), ["Day 4 of 4", "29° S, 101° E", "Still the strongest average for dust in the first four fields of 5 Dec"]);
  assert.deepEqual([controls(now).next, controls(at(tour, 2, 2)).next], ["Back to the first day", "Next day"]);
});

test("exactly nine tenths stays, and is never said to be less", () => {
  const slots = slotsOf([...day([...A, 0.5]), ...day([...A, 0.9 * 0.7], [...B, 0.7])]), now = at(new Tour(slots, 0), 10);
  assert.match(line(now, about(slots))[2], /^Still within a tenth/);
  assert.match(why(now, about(slots))[2], / 90% of that/);
});

test("a tour begun late in a day, and days that are not whole", () => {
  const slots = slotsOf([...day([...A, 0.5]), ...day([...B, 0.5]), ...day([...C, 0.5])]), late = at(new Tour(slots, 6), 9, 6);
  assert.deepEqual(line(late, about(slots)), ["Day 2 of 3", "29° S, 101° E", "Strongest average for dust in the four fields from 2 Dec, 18:00 UTC"]);
  assert.ok(why(late, about(slots)).includes("The tour of this layer began in the middle of a day, so its first place comes from the next four fields, and it keeps that place through the next day."));
  const noon = at(new Tour(slots, 4), 5, 4);
  assert.ok(why(noon, about(slots)).includes("The tour of this layer began in the middle of a day, so its first place comes from the next four fields."));
  const end = at(new Tour(slots, 22), 22.5, 22);
  assert.equal(line(end, about(slots))[2], "Strongest average for dust in the loop’s last two fields");
  assert.match(why(end, about(slots)).join(" "), /began near the end of the loop, so its first place comes from the fields left there\./);
  assert.match(line(at(new Tour(slots, 23), 23, 23), about(slots))[2], /in the loop’s last field$/);
  // As the page has it now: five fields, whole days, then three.
  const loop = slotsOf([...day([...A, 0.5]).slice(0, 5), ...day([...A, 0.5]), ...day([...A, 0.5]), ...day([...A, 0.5]).slice(0, 3)], START + 3 * STEP), tour = new Tour(loop, 0);
  const first = at(tour, 3);
  assert.deepEqual(line(first, about(loop)), ["Day 1 of 2", "Near N'Djamena, 13° N, 16° E", "Strongest average for dust in the four fields from 2 Dec, 09:00 UTC"]);
  assert.ok(why(first, about(loop)).includes("A day that is not whole goes with the day beside it."));
  const last = at(tour, 23, 3);   // the date shown is 5 Dec
  assert.deepEqual(line(last, about(loop)).filter((_, i) => i !== 1), ["Day 2 of 2", "Still the strongest average for dust in the first four fields of 4 Dec"]);
  assert.ok(why(last, about(loop)).includes("A day that is not whole goes with the day beside it."));
});

test("fields that are missing are said to be", () => {
  const spot = means([...A, 0.5]), first = (...here) => slotsOf([...here.map((is) => (is ? spot : null)), ...Array(4).fill(spot), ...day([...A, 0.5]).map(() => null)]);
  const words = (slots, position = 2) => line(at(new Tour(slots, 0), position), about(slots)).at(-1);
  assert.match(words(first(1, 0, 1, 1)), / in three of the first four fields of 2 Dec \(the other is missing\)$/);
  assert.match(words(first(0, 0, 0, 1)), / in one of the first four fields of 2 Dec \(the others are missing\)$/);
  assert.equal(words(first(0, 0, 0, 0)), "The first four fields of 2 Dec are missing, so there is no place to go to yet");
  assert.equal(words(first(1, 1, 1, 1), 10), "The first four fields of 3 Dec are missing, so the view stays");
});

/** The rule once more, from the README's words alone: what the line says must be so for the fields that it names. */
test("on any loop, from any start, each line is true of the fields it names", () => {
  let seed = 7;
  const random = (n) => (seed = (seed * 48271) % 2147483647) % n, spots = [A, B, C], seen = new Set(), number = { one: 1, two: 2, three: 3 };
  for (let round = 0; round < 300; ++round) {
    const length = 3 + random(40), offset = random(8), strengths = () => spots.map((at) => [...at, [0.5, 0.52, 0.45, 0.3][random(4)]]);
    let today = strengths(), isOut = false;
    const slots = slotsOf(Array.from({ length }, (_, i) => {
      if ((i + offset) % 8 === 0) [today, isOut] = [strengths(), !random(5)];
      return isOut || !random(6) ? null : means(...today);
    }), START + offset * STEP);
    const first = random(length), tour = new Tour(slots, first), steps = (from) => Array.from({ length: (length - 1 - from) * 2 + 1 }, (_, i) => from + i / 2);
    let place = null, start = -1, before = null;
    for (const p of [...steps(first), ...steps(0)]) {   // on to the end, and once round
      tour.follow(p);
      const view = tour.view(p, screen, isCalm), { now } = tour, words = line(now, { ...about(slots), isGliding: false }).at(-1);
      assert.ok(!now.isDue, "nothing is waited for here");
      if (now.start !== start) [before, start] = [place, now.start];
      place = now.place && [now.place.latitude, now.place.longitude];
      // The fields it names.
      const from = /four fields from (\d+) Dec, (\d\d):00 UTC/.exec(words), whole = /first four fields of (\d+) Dec/.exec(words), end = /loop’s last (?:(two|three) fields|field)/.exec(words);
      const total = end ? number[end[1] ?? "one"] : 4, begin = from ? Date.UTC(2026, 11, +from[1], +from[2], 90) : whole ? Date.UTC(2026, 11, +whole[1], 0, 90) : slots.at(-total).time;
      const named = slots.filter((slot) => slot.time >= begin && slot.time < begin + total * STEP), here = named.filter((slot) => slot.broad);
      assert.equal(named.length, total);
      // They begin with a day of the loop, or with the tour.
      assert.ok(begin % 86_400_000 < STEP || begin === slots[0].time || begin === slots[first].time, words);
      const count = /(one|two|three) of the/.exec(words);
      if (here.length) {
        assert.equal(count ? number[count[1]] : total, here.length);
        const mean = (at) => here.reduce((sum, slot) => sum + slot.broad[indexOf(at)], 0) / here.length, greatest = Math.max(...spots.map(mean));
        if (/strongest average/i.test(words)) assert.equal(mean(place), greatest);
        else assert.ok(/^Still within a tenth/.test(words) && mean(place) < greatest && mean(place) >= 0.9 * greatest, words);
        if (/^Still/.test(words)) assert.deepEqual(place, before);
      } else assert.ok(words.endsWith(place ? "missing, so the view stays" : "missing, so there is no place to go to yet"), words);
      // The view is there once the short fade is over.
      if (view && p - now.start >= 0.5) assert.deepEqual([view.latitude, view.longitude], place);
      for (const kind of [/^Strongest/, /^Still the/, /^Still within/, /missing\)/, /missing, so the view/, /so there is no/, /last/, /from/, /first four/]) if (kind.test(words)) seen.add(kind.source);
    }
  }
  assert.equal(seen.size, 9, [...seen].join());
});
