// node --test web/fetcher. The cities' values, with made-up fields and no server but one on this computer.
import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { once } from "node:events";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { cellOf, half } from "../js/places/cell.js";
import { hourOf, read, sumOf, valuesAt, write } from "../js/places/file.js";
import { Bucket } from "./bucket.mjs";
import { COLUMNS, FIELD, unpack } from "./core.mjs";
import { COUNT, LAYERS, STEP } from "./layers.mjs";
import { CITIES, merge, open, sample } from "./places.mjs";

const NOW = Date.UTC(2026, 11, 16, 6), NEWEST = Date.UTC(2026, 11, 15, 13, 30), BITS = 0x3800;   // 0.5
async function inFolder(t) {
  const folder = await mkdtemp(join(tmpdir(), "places-"));
  t.after(() => rm(folder, { recursive: true, force: true }));
  return folder;
}
/** Each cell has bits of its own, so that one of another row or column shows. */
function field(seed = 0) {
  const all = new Uint16Array(FIELD / 2).map((_, i) => 0x3000 + ((i * 7 + seed) % 2048));
  return new Uint8Array(all.buffer);
}
const expected = (seed) => CITIES.map((city) => { const { column, row } = cellOf(city); return 0x3000 + (((row * COLUMNS + column) * 7 + seed) % 2048); });
const row = (value) => new Uint16Array(CITIES.length).fill(value);

test("no city in the list was taken away or moved", () => {
  // The columns of every places.bin out there. A new city goes at the end of cities.txt and changes neither number.
  assert.ok(CITIES.length >= 561);
  assert.equal(sumOf(CITIES.slice(0, 561)), 0x6056dcac);
});


test("a run writes each new field's value in every city's cell, and the next one adds to it", async (t) => {
  const folder = await inFolder(t), first = join(folder, "first"), second = join(folder, "second"), file = "data/v1/dust/places.bin";
  let bucket = await Bucket.open(undefined, first, { now: NOW });
  await bucket.keep("dust", NEWEST, field(1));
  await bucket.keep("dust", NEWEST - 3 * STEP, field(2));
  await bucket.finish();
  const bytes = await readFile(join(first, file)), { count, rows } = read(bytes, CITIES);
  assert.equal(bytes.length, 12 + 2 * 4 + 2 * 561 * 2);
  assert.deepEqual([count, rows.map(([hour]) => hour)], [561, [NEWEST - 3 * STEP, NEWEST].map(hourOf)]);
  assert.deepEqual(rows.map(([, bits]) => [...bits]), [expected(2), expected(1)]);
  // And they are those of the field as published.
  const view = unpack(await readFile(join(first, "data/v1/dust/20261215_1330.f16z")));
  assert.deepEqual([...sample(view)], expected(1));

  // Over a network this time.
  const server = createServer((ask, reply) => readFile(join(first, ask.url)).then((data) => reply.end(data), () => { reply.writeHead(404); reply.end(); }));
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => { server.closeAllConnections(); server.close(); });
  bucket = await Bucket.open(`http://127.0.0.1:${server.address().port}`, second, { now: NOW });
  await bucket.keep("dust", NEWEST - STEP, field(3));
  bucket.refuse("salt", NEWEST);
  await bucket.finish();
  const after = read(await readFile(join(second, file)), CITIES).rows;
  assert.deepEqual(after.map(([hour]) => hour), [-3, -1, 0].map((k) => hourOf(NEWEST + k * STEP)));
  assert.deepEqual(after.map(([, bits]) => [...bits]), [expected(2), expected(3), expected(1)]);
  await assert.rejects(readFile(join(second, "data/v1/salt/places.bin")), { code: "ENOENT" }, "nothing new, no file");
});

test("values leave with their field after 30 days, for a layer at the hour and at half past", () => {
  for (const { offset } of [LAYERS.salt, LAYERS.vapor]) {
    const newest = Date.UTC(2026, 11, 15, 12) + offset, times = Array.from({ length: COUNT }, (_, i) => newest - (COUNT - 1 - i) * STEP);
    const old = open(write(CITIES, times.map((time, i) => [hourOf(time), row(i)])), "old"), now = newest + 2 * STEP;
    const { rows } = open(merge(old, new Map([[now, row(BITS)]]), now - (COUNT - 1) * STEP), "new");
    assert.deepEqual([rows.length, rows[0][0], rows[0][1][0], rows.at(-1)], [COUNT - 1, hourOf(times[2]), 2, [hourOf(now), row(BITS)]]);
    assert.deepEqual(valuesAt({ count: 561, rows }, CITIES, CITIES[3], [now, now - STEP]), [0.5, null]);
  }
});

test("a city that an older file does not have is unknown there, and not nothing", () => {
  const fewer = CITIES.slice(0, 500), old = open(write(fewer, [[hourOf(NEWEST - STEP), new Uint16Array(500).fill(BITS)]]), "old");
  const { count, rows } = read(merge(old, new Map([[NEWEST, row(BITS)]]), NEWEST - 9 * STEP), CITIES);
  assert.equal(count, 561);
  assert.deepEqual([rows[0][1][499], rows[1][1][500]].map(half), [0.5, 0.5]);
  assert.ok(rows[0][1].slice(500).every((bits) => Number.isNaN(half(bits))));
  assert.deepEqual(valuesAt({ count, rows }, CITIES, CITIES[520], [NEWEST - STEP, NEWEST]), [null, 0.5]);
});

test("a damaged file, or one for another list, stops the run before anything is asked", async (t) => {
  const folder = await inFolder(t), good = join(folder, "good"), bucket = await Bucket.open(undefined, good, { now: NOW });
  await bucket.keep("salt", NEWEST, field());
  await bucket.finish();
  const at = join(good, "data/v1/salt/places.bin"), bytes = await readFile(at), flip = (i) => { const copy = Buffer.from(bytes); copy[i] ^= 1; return copy; };
  let runs = 0;
  for (const bad of [Buffer.alloc(0), bytes.subarray(0, -1), flip(0), flip(4), flip(6), flip(8), write(CITIES.toReversed(), [])]) {
    await writeFile(at, bad);
    await assert.rejects(Bucket.open(good, join(folder, `o${++runs}`), { now: NOW }), /salt\/places.bin in the bucket is not as expected/);
  }
  await rm(at);
  await Bucket.open(good, join(folder, "none"), { now: NOW });
});
