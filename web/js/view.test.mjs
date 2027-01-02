// node --test web/js. Synthetic values only.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { broad, strongest } from "./broad.js";
import { CELL, Camera, FASTEST, LATITUDE, POINTS_PER_CELL, WHOLE, apart, around, between, disc, lowest, scale, seconds } from "./camera.js";
import { Clock } from "./clock.js";
import { STEP } from "./fields.js";
import { PACE, Tour, days } from "./tour.js";

const near = (a, b, by = 1e-9) => assert.ok(Math.abs(a - b) <= by, `${a} is not ${b}`);
/** Nearly, for places not far apart. */
const kilometers = (a, b) => 111.2 * Math.hypot(a.latitude - b.latitude, around(a.longitude - b.longitude) * Math.cos(a.latitude * (Math.PI / 180)));
const placed = { radius: 384, x: 700, y: 432 }, RADIANS = Math.PI / 180;

test("the whole globe is drawn exactly where the page puts it", () => {
  const { radius, x, y, distance } = disc(WHOLE, placed, 1440, 900);
  assert.deepEqual({ radius, x, y, distance }, { ...placed, distance: 6 });
  const camera = new Camera(), clock = new Clock();
  clock.turned = 0.3;
  camera.advance(1 / 60, clock.longitude, 1);
  assert.deepEqual(camera.view(clock.longitude), { longitude: clock.longitude, latitude: LATITUDE, height: WHOLE, lift: 0, aside: 0, opacity: 1 });
  assert.equal(camera.turning, 1);
});

test("coming down, the disc only grows, to past every corner of the screen", () => {
  for (const [radius, width, height] of [[384, 1440, 900], [150, 720, 480], [160, 390, 844], [654, 2560, 1440], [1014, 3840, 2160]]) {
    let before = 0;
    for (let h = WHOLE; h >= lowest(radius, width, height); h *= 0.97) {
      const now = disc(h, { ...placed, radius }, width, height).radius;
      assert.ok(now > before);
      before = now;
    }
    const last = disc(lowest(radius, width, height), { ...placed, radius }, width, height);
    near(last.x, width / 2, 1e-6);
    near(last.y, height / 2, 1e-6);
    assert.ok(last.radius > Math.hypot(width, height) / 2, `${width} by ${height}: ${last.radius}`);
  }
});

test("at the floor a row of cells is as many points as is said, and nothing goes below it or above the whole globe", () => {
  for (const [radius, ...size] of [[130, 390, 844], [384, 1440, 900]]) near(scale(lowest(radius, ...size), radius) * CELL * RADIANS, POINTS_PER_CELL);
  const camera = new Camera(), floor = lowest(384, 1440, 900);
  camera.steer({ closer: 1000 }, floor, true);
  assert.equal(camera.height, floor);
  camera.steer({ closer: 1e-6, north: 500 }, floor, true);
  assert.deepEqual([camera.height, camera.latitude], [WHOLE, 90]);
  // A larger window has a higher floor in Earth radii.
  camera.steer({ closer: 1000 }, floor, true);
  camera.advance(0, 0, floor * 2);
  assert.equal(camera.height, floor * 2);
});

test("the globe stops while it is steered, and turns on from where it was left without a jump", () => {
  const camera = new Camera(), clock = new Clock(), floor = lowest(384, 1440, 900);
  clock.turned = 0.9999;   // it also starts its next turn on the way
  const step = () => {
    clock.turned += (camera.turning * (1 / 60)) / 239;
    camera.advance(1 / 60, clock.longitude, floor);
    return camera.view(clock.longitude);
  };
  step();
  camera.isHeld = true;
  camera.steer({ east: 40, north: 10 }, floor, true);
  let last = step();
  for (let i = 0; i < 60; ++i) near(apart(last, last = step()), 0);
  camera.isHeld = false;
  let fastest = 0, still = 0;
  for (let i = 0; i < 360; ++i) {
    const rate = apart(last, last = step()) * 60;
    if (rate < 1e-9) ++still;
    fastest = Math.max(fastest, rate);
  }
  assert.ok(still >= 115 && still < 200, `${still} frames still`);
  near(fastest, 360 / 239, 1e-6);
});

test("what is asked by wheel or key is reached smoothly, and at once with Reduce Motion", () => {
  const camera = new Camera();
  camera.steer({ closer: 2, east: 10 }, 0.5);
  camera.advance(1 / 60, 0, 0.5);
  assert.ok(camera.height < WHOLE && camera.height > 2.5 && camera.isMoving);
  for (let i = 0; i < 120; ++i) camera.advance(1 / 60, 0, 0.5);
  assert.deepEqual([camera.height, camera.east, camera.isMoving], [2.5, 10, false]);
  camera.isCalm = true;
  camera.steer({ closer: 2 }, 0.5);
  assert.deepEqual([camera.height, camera.isMoving], [1.25, false]);
});

test("a glide goes the short way across the date line, rises over a long way, and keeps to its speed", () => {
  const a = { longitude: 170, latitude: 40, height: 1.7 }, b = { longitude: -60, latitude: -30, height: 1.7 };
  near(apart(a, b), Math.hypot(130, 70));
  const length = seconds(a, b, 4);
  let last = a, highest = 0;
  for (let i = 1; i <= 1000; ++i) {
    const now = between(a, b, i / 1000);
    assert.ok((apart(last, now) / length) * 1000 <= FASTEST + 1e-6);
    highest = Math.max(highest, now.height);
    last = now;
  }
  near(around(last.longitude), -60);
  assert.ok(highest > 4 && highest <= WHOLE);
  // As a cut it is only ever at one of the two, and dark where it changes.
  const views = Array.from({ length: 101 }, (_, i) => between(a, b, i / 100, true));
  assert.ok(views.every((v) => v.longitude === a.longitude || v.longitude === b.longitude));
  assert.deepEqual([views[0].opacity, views[50].opacity, views[100].opacity], [1, 0, 1]);
});

const START = Date.UTC(2026, 11, 2, 1, 30), BLOCKS = [144, 90];
/** A field's means, as broad() gives them, with these strengths at these places and 1 elsewhere. */
function means(...spots) {
  const out = new Float32Array(BLOCKS[0] * BLOCKS[1]).fill(1);
  for (const [latitude, longitude, strength] of spots) out[Math.floor((latitude + 90) / 2) * BLOCKS[0] + Math.floor((longitude + 180) / 2.5)] = strength;
  return out;
}
const slotsOf = (fields, start = START) => fields.map((broad, i) => ({ time: start + i * STEP, state: broad ? "here" : "gone", broad: broad ?? null }));
const day = (...spots) => Array.from({ length: 8 }, () => means(...spots));
const screen = { radius: 384, width: 1440, height: 900 }, step = 1 / 60 / PACE;
/** Every view of one time round the loop. */
function goRound(tour, length, isCalm) {
  const views = [];
  for (let p = 0; p <= length; p += step) {
    tour.follow(p);
    views.push(tour.view(p, screen, isCalm));
  }
  return views;
}
const A = [11, 21.25], B = [-29, 101.25], C = [41, -158.75];   // middles of blocks
const isAt = (view, [latitude, longitude]) => view.latitude === latitude && view.longitude === longitude;

test("a field's mean around a place counts the ground near it and nothing else, and a few strong cells do not win", () => {
  const field = new Uint16Array(1152 * 721).fill(0x3c00), at = (latitude, longitude) => Math.round((latitude + 90) * 4) * 1152 + Math.round((longitude + 180) / 0.3125);
  const flat = broad(new Uint8Array(field.buffer));
  assert.ok(flat.length === 12960 && flat.every((mean) => Math.abs(mean - 1) < 1e-5));
  for (let y = 10; y < 30; y += 0.25) for (let x = 170; x < 190; x += 0.3125) field[at(y, x >= 180 ? x - 360 : x)] = 0x4000;   // 2, across the date line
  for (let x = -60; x < -59; x += 0.3125) field[at(-20, x)] = 0x5640;   // 100, in four cells
  const found = strongest([broad(new Uint8Array(field.buffer))]);
  assert.ok(kilometers(found, { latitude: 20, longitude: 180 }) < 300, JSON.stringify(found));
  assert.ok(found.mean > 1.5 && found.mean < 2);
  near(found.near({ latitude: -70, longitude: 0 }), 1, 1e-5);
});

test("the days are those of UTC, and one that is not whole goes with the day beside it", () => {
  assert.deepEqual(days(slotsOf(Array(24).fill(means()))), [0, 8, 16]);
  assert.deepEqual(days(slotsOf(Array(19).fill(means()), START + 6 * STEP)), [0, 10]);
  assert.deepEqual(days(slotsOf(Array(3).fill(means()))), [0]);
  assert.deepEqual(days([]), []);
});

test("the tour goes to the greatest mean of a day's first half, and stays while its own is within a tenth of it", () => {
  const first = [...day([...A, 5]).slice(0, 4), ...day([...B, 50]).slice(0, 4)];
  const slots = slotsOf([...first, ...day([...A, 4.6], [...B, 5]), ...day([...A, 4.4], [...B, 5]), ...day().map(() => null)]);
  const views = goRound(new Tour(slots, 0), slots.length - 1, true), at = (p) => views[Math.round(p / step)];
  for (const p of [0, 7, 9, 15.9]) assert.ok(isAt(at(p), A), `${p}`);
  for (const p of [17, 23, 30]) assert.ok(isAt(at(p), B), `${p}`);
  // Under Reduce Motion it is only ever at a place, and dark when it changes.
  assert.ok(views.every((v) => isAt(v, A) || isAt(v, B)));
  const change = views.findIndex((v) => isAt(v, B));
  assert.ok(views[change].opacity < 0.01 && views[change - 1].opacity < 0.01);
});

test("the tour waits for the fields a place needs, and for no others", () => {
  const slots = slotsOf([...day([...A, 5]), ...day([...B, 5]), ...day([...C, 5])]), means = slots.map((slot) => slot.broad);
  for (const slot of slots) slot.broad = null;
  const tour = new Tour(slots, 0), arrive = (from, to) => { for (let i = from; i < to; ++i) slots[i].broad = means[i]; };
  tour.follow(0);
  assert.equal(tour.view(0, screen), null);
  assert.ok(tour.holds(0));
  arrive(0, 4);
  tour.follow(0);
  assert.ok(!tour.holds(0) && tour.view(0, screen));
  arrive(8, 11);
  tour.follow(7.99);
  assert.ok(tour.holds(8) && !tour.holds(5));
  arrive(11, 12);
  tour.follow(7.99);
  assert.ok(!tour.holds(8));
  tour.follow(22.99);
  assert.ok(!tour.holds(0), "the start of the loop is here");
  slots[2].broad = null;
  const late = new Tour(slots, 8);
  late.follow(8);
  late.follow(22.99);
  assert.ok(late.holds(0));
});

test("the tour is the same each time round, keeps to its speed, never stands still, and holds its place in the clear part", () => {
  // Far places every day, the hardest case.
  const spots = [A, B, C, A, C, B, A, B], slots = slotsOf(spots.flatMap((at) => day([...at, 5]))), length = slots.length - 1;
  const tour = new Tour(slots, 0), once = goRound(tour, length), again = goRound(tour, length), third = goRound(tour, length);
  assert.deepEqual(again, third);
  assert.deepEqual(goRound(new Tour(slots, 0), length), once);
  assert.deepEqual(once.slice(8 / step), again.slice(8 / step));
  const all = [...once, ...again];
  for (let i = 1; i < all.length; ++i) {
    const moved = apart(all[i - 1], all[i]) * 60;
    assert.ok(moved <= FASTEST + 1.5, `${moved} degrees a second`);
    assert.ok(Math.abs(Math.log(all[i].height / all[i - 1].height)) < 0.03);
  }
  // In any 15 seconds the view sways or comes closer by an amount anyone would see.
  const size = (v) => disc(v.height, { radius: 384, x: 720, y: 432 }, 1440, 900, v.lift).radius;
  for (let i = 0; i + 900 < once.length; i += 60) {
    const moves = [300, 600, 900].map((k) => Math.max(apart(once[i], once[i + k]) / 2, Math.abs(size(once[i + k]) / size(once[i]) - 1) * 10));
    assert.ok(Math.max(...moves) > 1, `${i}: ${moves}`);
  }
  // Held, the place stays within a few degrees of the middle, which is above that of the screen.
  for (const [k, at] of spots.entries()) for (let p = k * 8 + 5; p < k * 8 + 8 && p < length; p += 0.5) {
    const v = once[Math.round(p / step)];
    assert.ok(apart(v, { latitude: at[0], longitude: at[1] }) <= 5 + 1e-9 && v.lift === 0.08);
  }
});

test("a tour that starts late in a day goes on with its first place through the next", () => {
  const slots = slotsOf([...day([...A, 5]), ...day([...B, 5]), ...day([...C, 5])]), tour = new Tour(slots, 6);
  for (const [p, at] of [[6, B], [9, B], [15, B], [17, C]]) {
    tour.follow(p);
    assert.ok(isAt(tour.view(p, screen, true), at) || p === 17, `${p}`);
  }
  tour.follow(1);
  assert.ok(isAt(tour.view(1, screen, true), A));
});

/**
 * The lines of globe.wgsl that read a value between 16 cells, run here as they stand in the shader: their arithmetic is also valid JavaScript.
 * Only the reading of the cells themselves is made up, in the order that the shader says textureGather gives them.
 */
function sampler() {
  const shader = readFileSync(new URL("../shaders/globe.wgsl", import.meta.url), "utf8"), body = shader.slice(shader.indexOf("fn sampleField("));
  const lines = (from, to) => {
    const [a, b] = [body.indexOf(from), body.indexOf(to)];
    assert.ok(a > 0 && b > a, `globe.wgsl no longer has "${from}" before "${to}"`);
    return body.slice(a, b);
  };
  const saturate = (x) => Math.min(Math.max(x, 0), 1), four = (x, y, z, w) => ({ x, y, z, w, wz: [w, z], xy: [x, y] });
  const words = {
    min: Math.min, max: Math.max, exp: Math.exp, saturate, clamp: (x, low, high) => Math.min(Math.max(x, low), high), mix: (a, b, t) => a + (b - a) * t,
    vec4f: (...parts) => four(...parts.flat()), dot: (a, b) => a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w,
  };
  const run = (names, text) => new Function(...Object.keys(words), ...names, text).bind(null, ...Object.values(words));
  const weigh = run(["f", "contrast"], `${lines("let c = contrast;", "// Four gathers")} return [w0, w1, w2, w3];`);
  const add = run(["nw", "ne", "sw", "se", "w0", "w1", "w2", "w3", "u", "SCALE", "CLOSE"], `${lines("let wx =", "return max(sum, 0.0);")} return max(sum, 0.0);`);
  /** rows: four rows of four cells. x and y: how far between the middle ones. */
  return (rows, x, y, zoom, contrast = 0) => {
    const gather = (r, c) => four(rows[r + 1][c], rows[r + 1][c + 1], rows[r][c + 1], rows[r][c]), across = weigh(x, contrast), down = weigh(y, contrast);
    return add(gather(0, 0), gather(0, 2), gather(2, 0), gather(2, 2), ...across.map((w, i) => ({ x: w, y: down[i] })), { zoom }, 0, zoom > 1);
  };
}

test("close in, a value between cells is never outside the four cells around it", () => {
  const sample = sampler(), cells = (edge) => [[edge, edge, edge, edge], [edge, 0.133, 0.137, edge], [edge, 0.139, 0.258, edge], [edge, edge, edge, edge]];
  const range = (edge, zoom, contrast) => {
    const all = Array.from({ length: 441 }, (_, i) => sample(cells(edge), (i % 21) / 20, Math.floor(i / 21) / 20, zoom, contrast));
    return [Math.min(...all), Math.max(...all)];
  };
  assert.ok(range(3, 1, 0)[0] < 0.1 && range(0, 1, 0)[1] > 0.26, "without the limit the curve leaves the four here, so these cases can tell");
  for (const edge of [3, 0]) {
    for (const contrast of [0, 0.1, 0.2]) for (const zoom of [1.25, 2, 8]) {   // the page's contrast is 0.2 at most
      const [low, high] = range(edge, zoom, contrast);
      assert.ok(low >= 0.133 - 1e-12 && high <= 0.258 + 1e-12, `beside ${edge}, zoom ${zoom}, contrast ${contrast}: ${low} to ${high}`);
    }
    // At a cell it is that cell's own value.
    for (const zoom of [1, 2]) for (const [x, y, value] of [[0, 0, 0.133], [1, 0, 0.137], [0, 1, 0.139], [1, 1, 0.258]]) near(sample(cells(edge), x, y, zoom), value);
    // The limit comes in with the first of the zoom, without a jump.
    near(range(edge, 1.0001, 0)[0], range(edge, 1, 0)[0], 1e-3);
  }
});

test("the clock keeps its speed and turn unless it is told otherwise", () => {
  const slots = Array.from({ length: 9 }, (_, i) => ({ time: START + i * STEP, state: "here" }));
  const clock = new Clock();
  clock.take(slots, { passes: () => true, joins: () => true }, START);
  clock.advance(0.1);
  near(clock.position, 0.1);
  near(clock.turned, 0.1 / 239);
  [clock.pace, clock.turning] = [PACE, 0];
  clock.advance(0.1);
  near(clock.position, 0.1 + 0.1 / PACE);
  near(clock.turned, 0.1 / 239);
});

const playing = (length, start = START) => Array.from({ length }, (_, i) => ({ time: start + i * STEP, state: "here" })), ready = { passes: () => true, joins: () => true };

test("the tour's speed is its own, and the one a person chose comes back", () => {
  const clock = new Clock();
  clock.take(playing(9), ready, START);
  for (const speed of [0.25, 1, 5]) {
    clock.speed = speed;
    clock.pace = PACE;
    assert.equal(clock.pace, PACE);
    clock.pace = null;
    assert.equal(clock.pace, speed);
  }
  // Chosen during the tour, it waits for its end.
  clock.pace = PACE;
  clock.speed = 0.25;
  assert.equal(clock.pace, PACE);
  clock.pace = null;
  clock.turned = 0;
  clock.advance(0.1);
  near(clock.position, 0.4);
  near(clock.turned, 0.4 / 239);   // one turn in 30 days at any speed
  clock.turnsGlobe = false;
  clock.advance(0.1);
  near(clock.position, 0.8);
  near(clock.turned, 0.4 / 239);
});

test("a jump goes to the first field or to the newest 24 hours, and neither turns the globe nor starts a loop that is stopped", () => {
  const clock = new Clock();
  clock.take(playing(240), ready, START + 100 * STEP);
  clock.stop();
  const { longitude } = clock;
  clock.toNewestDay();
  assert.equal(clock.slots.at(-1).time - clock.time, 8 * STEP);
  clock.toFirstDay();
  assert.deepEqual([clock.position, clock.longitude, clock.paused], [0, longitude, true]);
  clock.take(playing(5), ready, START);
  clock.toNewestDay();
  assert.equal(clock.position, 0);
});

test("new fields keep the time shown and the globe where it is", () => {
  const clock = new Clock();
  clock.take(playing(24), ready, START + 10 * STEP);
  const { time, longitude } = clock;
  clock.take(playing(24, START + 2 * STEP), ready, time);
  assert.deepEqual([clock.time, clock.longitude, clock.position], [time, longitude, 8]);
});

test("taking turns, the loop ends at its last field and does not wait for its start", () => {
  const clock = new Clock(), run = () => { let moment; for (let i = 0; i < 20; ++i) moment = clock.advance(0.1); return moment; };
  clock.take(playing(4), { passes: (i) => i > 0, joins: () => true }, START + 2 * STEP);
  clock.repeats = false;
  const over = run();
  assert.deepEqual([over.isOver, over.waits, clock.position, over.time], [true, false, 3, START + 3 * STEP]);
  // Switched off there, it goes on as it did, which is to wait for the start here.
  clock.repeats = true;
  const waiting = run();
  assert.deepEqual([waiting.isOver, waiting.waits, clock.position], [false, true, 3]);
  clock.reel = ready;
  clock.advance(0.1);
  assert.ok(clock.position < 0.2);
  // A last field that is not ready is waited for.
  clock.take(playing(4), { passes: (i) => i < 2, joins: () => true }, START + 2 * STEP);
  clock.repeats = false;
  assert.deepEqual([run().isOver, run().waits], [false, true]);
});

test("the tour tells where it is, why, and what comes next", () => {
  const slots = slotsOf([...day([...A, 5]), ...day([...A, 4.6], [...B, 5]), ...day([...A, 4.4], [...C, 5]), ...day().map(() => null)]), tour = new Tour(slots, 0);
  const at = (position) => { tour.follow(position); tour.follow(position); tour.view(position, screen, false); return tour.now; };
  const place = ([latitude, longitude]) => ({ latitude, longitude });
  const unknown = tour.now;
  assert.deepEqual([unknown.place, unknown.isDue, unknown.start, unknown.total, unknown.next], [null, true, 0, 4, { start: 8, place: null, stays: null }]);
  let now = at(1);
  assert.deepEqual([now.start, now.place, now.mean, now.stays, now.isDue, now.day, now.days, now.nextDay], [0, place(A), 5, false, false, 1, 4, 8]);
  assert.deepEqual(now.next, { start: 8, place: place(A), stays: true });
  now = at(8);
  assert.deepEqual([now.start, now.place, now.stays, now.isGliding, now.strongest], [8, place(A), true, false, { ...place(B), mean: 5 }]);
  near(now.mean, 4.6, 1e-6);
  assert.deepEqual(now.next, { start: 16, place: place(C), stays: false });
  now = at(16);
  assert.deepEqual([now.start, now.place, now.mean, now.stays, now.isGliding], [16, place(C), 5, false, true]);
  assert.equal(at(23).isGliding, false);
  now = at(24);
  assert.deepEqual([now.place, now.mean, now.strongest, now.count, now.stays, now.nextDay], [place(C), null, null, 0, true, 0]);
  assert.deepEqual(now.next, { start: 0, place: place(A), stays: false });
});

test("after a jump the tour glides from where it is, and waits to say why until it knows", () => {
  const slots = slotsOf([...day([...A, 5]), ...day([...B, 5]), ...day([...C, 5])]), { broad } = slots[17], tour = new Tour(slots, 0);
  tour.follow(0);
  slots[17].broad = null;
  tour.follow(20);
  assert.ok(tour.now.isDue && isAt(tour.view(20, screen, true), A));
  slots[17].broad = broad;
  tour.follow(20);
  assert.ok(!tour.now.isDue && tour.now.isGliding && isAt(tour.view(20, screen, true), A) && isAt(tour.view(20 + 1 / PACE, screen, true), C));
  // Back to the first day, where the day after is judged from the new place.
  tour.follow(0);
  tour.follow(0);
  assert.deepEqual([tour.now.day, tour.now.next.stays], [1, false]);
});
