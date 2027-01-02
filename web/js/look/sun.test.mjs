// node --test web/js. The cases of Tests/SeaSaltTests/DaylightTests.swift that are arithmetic.
import assert from "node:assert/strict";
import { test } from "node:test";
import { DAYLIGHT, SunPath, nowLine, sunAt, sunNote, sunTime, toward } from "./sun.js";

const DAY = 86_400_000, time = Date.parse;
const near = (a, b, by, what = "") => assert.ok(Math.abs(a - b) <= by, `${a} is not ${b} ${what}`);
const apart = (a, b) => Math.abs(a - b - 360 * Math.round((a - b) / 360));

test("the sun is where the almanac puts it", () => {
  // The equinoxes and solstices of 2026, to the minute.
  for (const [moment, latitude] of [["2026-03-20T14:46:00Z", 0], ["2026-06-21T08:25:00Z", 23.44], ["2026-09-23T00:05:00Z", 0], ["2026-12-21T20:50:00Z", -23.44]]) near(sunAt(time(moment)).latitude, latitude, 0.05, moment);
  // At noon UTC the equation of time is all that keeps it from longitude 0: 14.2 minutes slow in February, 16.4 fast in November.
  assert.ok(apart(sunAt(time("2026-02-11T12:00:00Z")).longitude, 3.55) < 0.1);
  assert.ok(apart(sunAt(time("2026-11-03T12:00:00Z")).longitude, -4.11) < 0.1);
  for (let day = 0; day < 730; ++day) {
    const noon = time("2026-01-01T12:00:00Z") + day * DAY, sun = sunAt(noon);
    assert.ok(Math.abs(sun.longitude) < 4.2 && Math.abs(sun.latitude) < 23.45);
    // 15 degrees west in an hour, across the date line too.
    const hour = noon + (day % 24) * 3_600_000, before = sunAt(hour), after = sunAt(hour + 3_600_000);
    assert.ok(apart(before.longitude - 15, after.longitude) < 0.01 && Math.abs(after.longitude) <= 180);
  }
});

test("the sun is the app's own, by what its Swift gives", () => {
  for (const [seconds, latitude, longitude] of [
    [0.0, -23.054805878082252, -179.18354888865724],
    [1766161800.0, -23.42043743555024, -68.17867004452273],
    [1798761600.5, -23.033852219753854, -179.19863336673006],
    [1798815061.0, -22.98355894268458, -41.87760540889576],
    [2500000000.0, 0.7906763775052019, 115.039381980896],
    [-600000000.0, -23.34278248566343, -19.759336250834167],
  ]) {
    const sun = sunAt(seconds * 1000);
    near(sun.latitude, latitude, 1e-9);
    near(sun.longitude, longitude, 1e-6);
  }
  const path = new SunPath(), a = { latitude: -23.2, longitude: 170 }, b = { latitude: 3, longitude: -125 };
  const seen = [[a, 0.016], [b, 0.016], [b, 0.1], [a, 0.05], [b, 0.5], [b, 3]].map(([sun, elapsed]) => path.follow(sun, elapsed));
  [
    [-23.2, 170.0],
    [-21.57573098770511, 174.02967503050257],
    [-13.473605127037978, -165.8696310403614],
    [-15.236701400925982, -170.24372484962552],
    [0.5319308506041507, -131.12307231720345],
    [2.9999848356590433, -125.00003762145657],
  ].forEach(([latitude, longitude], i) => {
    near(seen[i].latitude, latitude, 1e-9);
    near(seen[i].longitude, longitude, 1e-9);
  });
});

test("the sun is drawn only when it can be followed", () => {
  const shown = time("2026-12-19T16:30:00Z"), now = time("2027-01-01T15:00:00Z");
  const drawn = (daylight, secondsPerField = 1, isCalm = false) => sunTime(daylight, { shown, now, secondsPerField, isCalm });
  assert.deepEqual(Object.keys(DAYLIGHT), ["off", "shown", "now"]);
  assert.deepEqual([0.25, 1, 5].map((s) => drawn("off", s)), [null, null, null]);
  assert.deepEqual([0.25, 1, 5, Infinity].map((s) => drawn("shown", s)), [null, shown, shown, shown]);
  assert.equal(drawn("shown", 5, true), null);
  assert.equal(sunTime("shown", { shown: NaN, now, secondsPerField: 1, isCalm: false }), null);
  assert.equal(drawn("now", 0.25, true), now);
  // The words say so exactly when it is not drawn.
  for (const secondsPerField of [0.25, 1, 5]) for (const isCalm of [false, true]) assert.equal(sunNote({ secondsPerField, isCalm }) === null, drawn("shown", secondsPerField, isCalm) !== null);
  assert.deepEqual([sunNote({ secondsPerField: 0.25, isCalm: false }), sunNote({ secondsPerField: 1, isCalm: true })], ["Not drawn at the Fast speed", "Not drawn with Reduce Motion"]);
});

test("where the loop starts again the light glides across", () => {
  // The loop's last field and its first are 3 hours short of a whole number of days apart.
  const first = time("2026-12-02T13:30:00Z"), path = new SunPath();
  const at = (position) => sunAt(first + (position % 239) * DAY / 8);
  let position = 0.9995 * 239, last = path.follow(at(position), 1 / 60);
  for (let i = 1; i <= 240; ++i) {
    position += 1 / 60;
    const sun = path.follow(at(position), 1 / 60);
    assert.ok(apart(sun.longitude, last.longitude) < 6, `frame ${i}`);
    last = sun;
  }
  assert.ok(position > 239 && apart(last.longitude, at(position).longitude) < 0.1);
  // In a pause there is no later frame to glide in.
  assert.deepEqual(path.follow(at(100), null), at(100));
  assert.equal(path.follow(null, 1 / 60), null);
  assert.deepEqual(path.follow(at(5), 1 / 60), at(5));
});

test("toward the sun, as the shader has the globe", () => {
  const is = (sun, longitude, want) => toward(sun, longitude).forEach((v, i) => near(v, want[i], 1e-12));
  is({ latitude: 0, longitude: 20 }, 20, [0, 0, 1]);
  is({ latitude: 0, longitude: 110 }, 20, [1, 0, 0]);
  is({ latitude: 0, longitude: -170 }, 100, [1, 0, 0]);
  is({ latitude: 90, longitude: 0 }, 20, [0, 1, 0]);
});

test("the line for the present", () => {
  const now = time("2027-01-01T20:31:59Z");
  assert.equal(nowLine("now", false, now), "Sunlight: now, 20:31 UTC");
  assert.deepEqual([nowLine("now", true, now), nowLine("shown", false, now), nowLine("off", false, now)], [null, null, null]);
});
