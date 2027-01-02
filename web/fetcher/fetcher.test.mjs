// node --test web/fetcher, after web/tools/build-core.sh. Synthetic values only, and no server but the one in standin.mjs.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chmod, cp, mkdir, mkdtemp, readFile, readdir, rm, writeFile } from "node:fs/promises";
import { once } from "node:events";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { Bucket } from "./bucket.mjs";
import { DECODED, FIELD, decode, isValid, pack, shortest, stats, unpack, variables } from "./core.mjs";
import { fromFolder, fromNASA } from "./fetch.mjs";
import { COUNT, LAYERS, STEP, nameOf, timeOf } from "./layers.mjs";
import { AGENT, Failure, NotYet, Nasa, Server, readCatalog, serverDays } from "./nasa.mjs";
import { LATITUDES, LONGITUDES, das, dods, standIn, valueAt } from "./standin.mjs";

const NOW = Date.UTC(2026, 11, 16, 6), NEWEST = Date.UTC(2026, 11, 15, 13, 30), ALL = Object.keys(LAYERS);
const own = (name, k = 0) => NEWEST + (name === "vapor" ? STEP / 2 : 0) + k * STEP;
const quiet = () => {};

async function inFolder(t) {
  const folder = await mkdtemp(join(tmpdir(), "fetcher-"));
  t.after(() => rm(folder, { recursive: true, force: true }));
  return folder;
}
async function nasaFor(t, setup = {}) {
  const nasa = await standIn({ newest: NEWEST, ...setup });
  t.after(nasa.close);
  return nasa;
}
async function files(folder) {
  const all = await readdir(folder, { recursive: true, withFileTypes: true }).catch(() => []);
  return all.filter((f) => f.isFile()).map((f) => join(f.parentPath, f.name).slice(folder.length + 1)).sort();
}
const index = async (folder, name) => JSON.parse(await readFile(join(folder, "data/v1", name, "index.json"), "utf8"));

/** A bucket that lists these fields, as steps from NEWEST. Their files are not there: the program must not want them. */
async function bucketWith(folder, lists) {
  const layers = [];
  for (const [name, steps] of Object.entries(lists)) {
    const fields = steps.map((k) => ({ time: nameOf(own(name, k)), bytes: 1000, mean: 0.5, max: 1, maxLatitude: 0, maxLongitude: 0, shareAbove: 0.25 }));
    await mkdir(join(folder, "data/v1", name), { recursive: true });
    await writeFile(join(folder, "data/v1", name, "index.json"), JSON.stringify({ version: 1, layer: name, updated: "2026-12-15T00:00:00Z", level: LAYERS[name].level, fields }));
    layers.push(name);
  }
  await mkdir(join(folder, "data/v1"), { recursive: true });
  await writeFile(join(folder, "data/v1/index.json"), JSON.stringify({ version: 1, updated: "2026-12-15T00:00:00Z", layers }));
  return folder;
}
const range = (from, to) => Array.from({ length: to - from + 1 }, (_, i) => from + i);
const whole = range(1 - COUNT, 0);
/** Every layer whole but for what is given. */
const allBut = (lists) => Object.fromEntries(ALL.map((name) => [name, lists[name] ?? whole]));

let runs = 0;
/** One run without the command line, at a time of its own. */
async function run(nasa, folder, from, { cap = 24, now = NOW, isNew = false } = {}) {
  const out = join(folder, `out${++runs}`), said = [], bucket = await Bucket.open(from, out, { isNew, now });
  const before = nasa.asked.length, isWhole = await fromNASA(new Server(nasa.address, { pause: 0 }), bucket, { cap, now, say: (words) => said.push(words) });
  const { isChanged, gone } = await bucket.finish();
  assert.deepEqual(nasa.problems, []);
  return { out, said, isWhole, isChanged, gone, asked: nasa.asked.slice(before) };
}
/** Copies an output to the bucket in the order of the layout. */
async function publish(out, bucket) {
  if (!(await files(out)).length) return;
  await cp(join(out, "data"), join(bucket, "data"), { recursive: true });
  const gone = await readFile(join(out, "delete.txt"), "utf8").catch(() => "");
  for (const path of gone.split("\n").filter(Boolean)) await rm(join(bucket, path), { force: true });
}

function expected(name, time) {
  const out = new Float32Array(FIELD / 2);
  for (const variable of variables(LAYERS[name])) for (let i = 0; i < out.length; ++i) out[i] += Math.fround(valueAt(variable, time, i) * (name === "rain" ? 3600 : 1));
  return out;
}
/** A half float as a number. */
function half(bits) {
  const e = bits >> 10 & 31, m = bits & 1023;
  return e ? (1 + m / 1024) * 2 ** (e - 15) : m * 2 ** -24;
}

test("the layers are those of the app's source", async () => {
  const source = (file) => readFile(new URL(`../../Sources/SeaSaltBackground/${file}`, import.meta.url), "utf8");
  const [species, steps, feed] = await Promise.all(["Species.swift", "ModelStep.swift", "NASAFeed.swift"].map(source));
  for (const line of ['case .salt, .dust, .carbon, .sulfateNitrate, .allAerosols: "tavg3_2d_aer_Nx"', 'case .vapor, .ozone: "inst3_2d_asm_Nx"', 'case .rain: "tavg3_2d_smp_Nx"']) assert.ok(species.includes(line), line);
  assert.ok(species.includes("var hours: Int { self == .vapor || self == .ozone ? 0 : self == .clouds ? 1 : 3 }") && species.includes("var timeOffset: Int { hours == 0 ? 0 : 5_400 }"));
  const share = species.slice(species.indexOf("var shareLevel: Float {"), species.indexOf("var shareUnit"));
  for (const line of ["case .vapor: 40", "case .rain, .observedRain, .carbonMonoxide: 1", "default: 0.1"]) assert.ok(share.includes(line), line);
  assert.ok(species.includes('var folderName: String { self == .salt ? "fields" : rawValue }'));
  assert.ok(steps.includes("static let days = 30") && steps.includes("static let seconds = 10_800") && steps.includes("+ 719_164"));
  assert.ok(feed.includes("private static let row = 360") && feed.includes("< 1e-6 }"));
  const names = { "salt": "ssexttau", "dust": "duexttau", "vapor": "tqv", "carbon": "ocexttau,bcexttau,brexttau", "sulfate-nitrate": "suexttau,niexttau", "all-aerosols": "totexttau", "rain": "prectot" };
  assert.deepEqual(Object.fromEntries(ALL.map((name) => [name, variables(LAYERS[name]).join()])), names);
});

test("times, names and the server's days", () => {
  const time = timeOf("20261215_1330", LAYERS.salt);
  assert.equal(time, NEWEST);
  // The number NASA returned for this field, from the app's test matchesServerCalendar.
  assert.equal(serverDays(time), 739966.5625);
  assert.equal(nameOf(time), "20261215_1330");
  for (const [name, layer] of [["20261215_1330", "vapor"], ["20261215_1200", "salt"], ["20261315_1330", "salt"], ["20261215_1330.f16", "salt"]]) assert.ok(Number.isNaN(timeOf(name, LAYERS[layer])), name);
});

test("a catalog page", () => {
  // The same pages as the app's tests readsCatalog and vaporKeepsItsOwnTimeGrid.
  const page = (start, size, step = "180mn") => `Attributes {\n    time {\n        String grads_size "${size}";\n        String grads_min "${start}";\n        String grads_step "${step}";\n    }\n}`;
  assert.equal(nameOf(readCatalog(page("01:30z27feb2026", 2453), LAYERS.salt).newest), "20261230_1330");
  assert.equal(nameOf(readCatalog(page("00z01dec2017", 26540), LAYERS.vapor).newest), "20261231_0900");
  assert.equal(nameOf(readCatalog(page("03:00z01dec2017", 1), LAYERS.vapor).first), "20171201_0300");
  for (const [bad, name] of [["Attributes {}", "salt"], [page("00z01dec2017", 5), "salt"], [page("01:30z01dec2017", 5), "vapor"], [page("01:30z27feb2026", 0), "salt"], [page("01:30z27feb2026", 5, "60mn"), "salt"], [page("01:30z31feb2026", 5), "salt"], [page("01:30z27xyz2026", 5), "salt"]])
    assert.throws(() => readCatalog(bad, LAYERS[name]), Failure);
});

for (const name of ALL) test(`the catalog and the request for ${name}`, async (t) => {
  const nasa = await nasaFor(t), feed = new Nasa(new Server(nasa.address, { pause: 0 }), NOW), layer = LAYERS[name], time = own(name, -3);
  const catalog = await feed.catalog(layer);
  assert.equal(catalog.newest, own(name));
  const field = await feed.field(layer, time, catalog);
  assert.deepEqual(nasa.problems, []);
  const at = `[317:317][0:720][0:1151]`, query = variables(layer).map((v) => v + at).join(",");
  assert.deepEqual(nasa.asked.map((ask) => decodeURIComponent(ask.url)), [`/dods/GEOS-5/fp/0.25_deg/assim/${layer.collection}.das`, `/dods/GEOS-5/fp/0.25_deg/assim/${layer.collection}.dods?${query}`]);
  assert.ok(nasa.asked.every((ask) => ask.agent === AGENT && !/[[\]]/.test(ask.url)));
  const bits = new Uint16Array(field.buffer, field.byteOffset, FIELD / 2), right = expected(name, time);
  for (let i = 0; i < bits.length; i += 101) assert.ok(Math.abs(half(bits[i]) - right[i]) <= Math.max(right[i] / 2048, 2 ** -24), `cell ${i}`);
});

test("a field is refused with another date, grid, part or value, or cut short, and nothing is written for it", async (t) => {
  const folder = await inFolder(t), time = own("salt"), one = ["ssexttau"];
  const faults = {
    "the field before it": dods(one, time - STEP), "a second late": dods(one, time, { days: serverDays(time) + 1 / 86_400 }), "no date": dods(one, time, { days: NaN }),
    "a missing value": dods(one, time, { change: (v) => { v[5] = 1e15; } }), "not a number": dods(one, time, { change: (v) => { v[5] = NaN; } }),
    "below zero": dods(one, time, { change: (v) => { v[5] = -0.1; } }), "above the limit": dods(one, time, { change: (v) => { v[5] = 51; } }),
    "cut short": dods(one, time).subarray(0, -1), "cut in half": dods(one, time).subarray(0, 2_000_000), "nothing": Buffer.alloc(0),
    "an error page": Buffer.from("Error {\n    code = 0;\n};"), "another page": Buffer.from("<html>busy</html>"),
    "another variable": dods(["duexttau"], time), "one too many": dods(["duexttau", "ssexttau"], time), "one row": dods(one, time, { row: 360 }),
    "north first": dods(one, time, { latitudes: LATITUDES.toReversed() }), "shifted": dods(one, time, { longitudes: LONGITUDES.map((x) => x + 0.125) }),
    "too long": Buffer.alloc(6_000_000, 7),
  };
  const nasa = await nasaFor(t), bucket = await bucketWith(join(folder, "bucket"), allBut({ salt: range(-238, -1) }));
  for (const [what, body] of Object.entries(faults)) {
    nasa.fault = (ask) => (ask.kind === "dods" ? { body } : undefined);
    const { out, isWhole, asked } = await run(nasa, folder, bucket);
    assert.equal(isWhole, false, what);
    assert.equal(asked.filter((ask) => ask.kind === "dods").length, 1, `${what}: nothing is asked after it`);
    assert.deepEqual(await files(out), ["data/v1/index.json", "data/v1/salt/index.json"], what);
    const { fields, refused } = await index(out, "salt");
    assert.deepEqual([fields.length, fields.at(-1).time, refused.length], [238, nameOf(own("salt", -1)), 1], what);
  }
  // The same of one part of a sum.
  const names = variables(LAYERS.carbon), sum = { part: dods(names.slice(0, 2), own("carbon")), other: dods(["ocexttau", "bcexttau", "duexttau"], own("carbon")),
    value: dods(names, own("carbon"), { change: (v, name) => { if (name === "ocexttau") v[v.length - 1] = 1e15; } }), cut: dods(names, own("carbon")).subarray(0, 7_000_000) };
  await bucketWith(bucket, allBut({ carbon: range(-239, -1) }));
  for (const [what, body] of Object.entries(sum)) {
    nasa.fault = (ask) => (ask.kind === "dods" ? { body } : undefined);
    const { out, isWhole } = await run(nasa, folder, bucket);
    assert.equal(isWhole, false, what);
    assert.ok((await files(out)).every((file) => file.endsWith("index.json")), what);
  }
});

test("carbon comes from the combined series only where it is the analysis", async (t) => {
  const folder = await inFolder(t), bucket = await bucketWith(join(folder, "bucket"), allBut({ carbon: range(-239, -3) })), names = variables(LAYERS.carbon);
  const nasa = await nasaFor(t, { lacks: ["brexttau"] });
  // The newest time in the combined series is still a forecast: another value in one cell of the equator, in the last bit.
  nasa.fault = (ask) => (ask.series === "seamless" && ask.time === own("carbon") ? { body: dods(names, ask.time, { change: (v, name) => {
    if (name === "ocexttau") new Uint32Array(v.buffer)[360 * 1152 + 700] ^= 1;
  } }) } : undefined);
  const first = await run(nasa, folder, bucket), carbon = first.asked.filter((ask) => ask.collection.includes("aer") && (ask.kind === "dods" || ask.series === "seamless"));
  assert.ok(first.isWhole);
  assert.deepEqual((await files(first.out)).filter((f) => f.endsWith("z")), [-2, -1].map((k) => `data/v1/carbon/${nameOf(own("carbon", k))}.f16z`));
  assert.deepEqual(carbon.map((ask) => `${ask.series} ${ask.kind} ${ask.isRow ? ask.names : ""}`), ["seamless das ", ...Array(3).fill(["assim dods ocexttau", "seamless dods "]).flat()]);
  assert.deepEqual((await index(first.out, "carbon")).refused, [{ time: nameOf(own("carbon")), count: 1, again: "2026-12-16T06:00:00Z" }]);
  // Once it is the analysis, it is taken, and the refusal is forgotten.
  await publish(first.out, bucket);
  nasa.fault = () => {};
  const second = await run(nasa, folder, bucket), after = await index(second.out, "carbon");
  assert.equal(after.fields.at(-1).time, nameOf(own("carbon")));
  assert.ok(!("refused" in after));
  // And with the part in neither series, the layer waits and the others go on.
  nasa.fault = (ask) => (ask.kind === "das" && ask.collection.includes("aer") ? { body: das(NEWEST - 320 * STEP, 321, ["ssexttau", "duexttau", "suexttau", "niexttau", "totexttau", "ocexttau", "bcexttau"]) } : undefined);
  await bucketWith(join(folder, "other"), allBut({ carbon: range(-239, -3), salt: range(-239, -2) }));
  const third = await run(nasa, folder, join(folder, "other"));
  assert.equal(third.isWhole, false);
  assert.deepEqual((await files(third.out)).filter((f) => f.endsWith("z")), [-1, 0].map((k) => `data/v1/salt/${nameOf(own("salt", k))}.f16z`));
});

test("a comparison of another kind proves nothing", async (t) => {
  const nasa = await nasaFor(t, { lacks: ["brexttau"] }), time = own("carbon"), name = ["ocexttau"], row = { row: 360 };
  const wrong = { early: dods(name, time - STEP, row), "a minute late": dods(name, time, { ...row, days: serverDays(time) + 1 / 1440 }), "not at the equator": dods(name, time, { ...row, latitudes: [10] }),
    "the whole field": dods(name, time), "cut short": dods(name, time, row).subarray(0, -4), "another variable": dods(["bcexttau"], time, row) };
  for (const [what, body] of Object.entries(wrong)) {
    nasa.fault = (ask) => (ask.isRow ? { body } : undefined);
    const feed = new Nasa(new Server(nasa.address, { pause: 0 }), NOW), catalog = await feed.catalog(LAYERS.carbon);
    await assert.rejects(feed.field(LAYERS.carbon, time, catalog), Failure, what);
    assert.ok(nasa.asked.at(-1).isRow, `${what}: the large request is not made`);
  }
  nasa.fault = (ask) => (ask.isRow ? { body: dods(name, time, { ...row, change: (v) => { v[3] += 0.001; } }) } : undefined);
  const feed = new Nasa(new Server(nasa.address, { pause: 0 }), NOW);
  await assert.rejects(feed.field(LAYERS.carbon, time, await feed.catalog(LAYERS.carbon)), NotYet);
});

test("a busy reply, an error or a lost connection stops the run, and everything before it is kept", async (t) => {
  const folder = await inFolder(t), bucket = await bucketWith(join(folder, "bucket"), allBut({ salt: range(-239, -5), dust: range(-239, -5) }));
  const nasa = await nasaFor(t), cases = [{ status: 429, headers: { "Retry-After": "3600" } }, { status: 503 }, { status: 500 }, { status: 404 }, { status: 421 }, { status: 302, headers: { Location: "http://127.0.0.1:9/" } }, { cut: true, body: "Dataset {" }];
  for (const reply of cases) {
    let fields = 0;
    nasa.fault = (ask) => (ask.kind === "dods" && ++fields === 3 ? { body: "busy", ...reply } : undefined);
    const { out, isWhole, asked } = await run(nasa, folder, bucket), what = JSON.stringify(reply);
    assert.equal(isWhole, false, what);
    assert.equal(asked.filter((ask) => ask.kind === "dods").length, 3, what);
    assert.equal(asked.at(-1).kind, "dods", `${what}: nothing is asked after it`);
    const written = (await files(out)).filter((f) => f.endsWith("z")), name = written[0].split("/")[2], list = await index(out, name);
    assert.deepEqual(written, [-1, 0].map((k) => `data/v1/${name}/${nameOf(own(name, k))}.f16z`), what);
    assert.deepEqual(list.fields.slice(-2).map((f) => f.time), [-1, 0].map((k) => nameOf(own(name, k))));
    // Busy is not the field's fault.
    assert.equal(list.refused?.length ?? 0, [429, 503].includes(reply.status) ? 0 : 1, what);
  }
  // A busy reply to the first page of all leaves nothing at all.
  nasa.fault = () => ({ status: 503 });
  const none = await run(nasa, folder, bucket);
  assert.deepEqual([none.asked.length, none.isWhole, await files(none.out)], [1, false, []]);
});

test("a server that goes quiet is given up", async (t) => {
  const server = createServer((_, response) => { response.writeHead(200); response.write("Dataset {"); });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => { server.closeAllConnections(); server.close(); });
  const polite = new Server(`http://127.0.0.1:${server.address().port}/`, { pause: 0 });
  await assert.rejects(polite.get("a.das", 0.2), Failure);
  await assert.rejects(polite.get("a.das", 0.2), /out of turn/);
});

test("the cap, the newest first, and nothing that the index lists", async (t) => {
  const folder = await inFolder(t), bucket = await bucketWith(join(folder, "bucket"), allBut({ salt: [-239, -3, -1], rain: [] })), nasa = await nasaFor(t);
  const { out, isWhole, asked } = await run(nasa, folder, bucket, { cap: 3 }), of = (c) => asked.filter((ask) => ask.kind === "dods" && ask.collection.includes(c)).map((ask) => (ask.time - NEWEST) / STEP);
  assert.ok(isWhole);
  assert.deepEqual(of("aer"), [0, -2, -4]);
  assert.deepEqual(of("smp"), [0, -1, -2]);
  assert.deepEqual((await index(out, "salt")).fields.map((f) => f.time), [-239, -4, -3, -2, -1, 0].map((k) => nameOf(own("salt", k))));
  // One page for each collection, though five layers are in one.
  assert.equal(asked.filter((ask) => ask.kind === "das").length, 3);
  // Only the 30 days, though the server has 40.
  const other = await run(nasa, folder, await bucketWith(join(folder, "other"), allBut({ salt: range(-237, 0) })));
  assert.deepEqual(other.asked.filter((ask) => ask.kind === "dods").map((ask) => (ask.time - NEWEST) / STEP), [-238, -239]);
});

test("a run with nothing new asks only for the catalogs and writes nothing", async (t) => {
  const folder = await inFolder(t), bucket = await bucketWith(join(folder, "bucket"), allBut({})), nasa = await nasaFor(t);
  const { out, isWhole, isChanged, asked } = await run(nasa, folder, bucket);
  assert.deepEqual([isWhole, isChanged, await files(out)], [true, false, []]);
  assert.deepEqual(asked.map((ask) => ask.kind), ["das", "das", "das"]);
  // Also when NASA's catalog has stepped back.
  nasa.newest = NEWEST - 20 * STEP;
  assert.equal((await run(nasa, folder, bucket)).isChanged, false);
});

test("a field that leaves the 30 days goes from the index and onto the delete list", async (t) => {
  const folder = await inFolder(t), bucket = await bucketWith(join(folder, "bucket"), allBut({})), nasa = await nasaFor(t, { newest: NEWEST + 2 * STEP });
  const { out, gone } = await run(nasa, folder, bucket), list = (await readFile(join(out, "delete.txt"), "utf8")).trim().split("\n");
  assert.equal(gone.length, 14);
  assert.deepEqual(list.toSorted(), ALL.flatMap((name) => [-239, -238].map((k) => `data/v1/${name}/${nameOf(own(name, k))}.f16z`)).sort());
  for (const name of ALL) {
    const { fields } = await index(out, name);
    assert.deepEqual([fields.length, fields[0].time, fields.at(-1).time], [240, nameOf(own(name, -237)), nameOf(own(name, 2))]);
  }
  // Nothing goes for a field that did not come: the 30 days end at the newest one here.
  nasa.fault = (ask) => (ask.kind === "dods" ? { status: 503 } : undefined);
  const none = await run(nasa, folder, bucket);
  assert.deepEqual(await files(none.out), []);
});

test("a field that NASA has no good copy of does not hold up the others", async (t) => {
  const folder = await inFolder(t), bucket = await bucketWith(join(folder, "bucket"), allBut({ rain: range(-239, -4) })), nasa = await nasaFor(t);
  nasa.fault = (ask) => (ask.time === own("rain") ? { body: dods(ask.names, ask.time, { change: (v) => { v[9] = 1e15; } }) } : undefined);
  const counts = [], HOUR = 3_600_000;
  for (const now of [0, 3, 6, 9, 9.5, 10.5]) {
    const { out, asked, isWhole } = await run(nasa, folder, bucket, { now: NOW + now * HOUR });
    const times = asked.filter((ask) => ask.kind === "dods").map((ask) => (ask.time - NEWEST) / STEP);
    await publish(out, bucket);
    counts.push([isWhole, ...times]);
  }
  // It stops the first run, comes last in the next, and after the third time it is left alone for 1 hour, then 2.
  assert.deepEqual(counts, [[false, 0], [false, -1, -2, -3, 0], [false, 0], [false, 0], [true], [true]]);
  assert.deepEqual((await index(bucket, "rain")).refused, [{ time: nameOf(own("rain")), count: 4, again: "2026-12-16T17:00:00Z" }]);
});

test("one layer that always fails does not keep the others waiting for good", async (t) => {
  const folder = await inFolder(t), bucket = await bucketWith(join(folder, "bucket"), allBut({ rain: range(-239, -1), vapor: range(-239, -1), dust: range(-239, -1) })), nasa = await nasaFor(t);
  nasa.fault = (ask) => (ask.collection.includes("inst") && ask.kind === "das" ? { body: "<html>moved</html>" } : undefined);
  for (let hour = 0; hour < 21; hour += 3) await publish((await run(nasa, folder, bucket, { now: NOW + hour * 3_600_000 })).out, bucket);
  for (const [name, count] of [["rain", 240], ["dust", 240], ["vapor", 239]]) assert.equal((await index(bucket, name)).fields.length, count, name);
});

test("the numbers in the index read back as the core's floats", async (t) => {
  const folder = await inFolder(t), nasa = await nasaFor(t), { out } = await run(nasa, folder, join(folder, "empty"), { cap: 1, isNew: true });
  const top = JSON.parse(await readFile(join(out, "data/v1/index.json"), "utf8"));
  assert.deepEqual(top, { version: 1, updated: "2026-12-16T06:00:00Z", layers: ALL });
  for (const name of ALL) {
    const { fields, ...rest } = await index(out, name), [entry] = fields, packed = await readFile(join(out, `data/v1/${name}/${entry.time}.f16z`)), field = unpack(packed);
    assert.deepEqual(rest, { version: 1, layer: name, updated: "2026-12-16T06:00:00Z", level: { vapor: 40, rain: 1 }[name] ?? 0.1 });
    assert.deepEqual(Object.keys(entry), ["time", "bytes", "mean", "max", "maxLatitude", "maxLongitude", "shareAbove"]);
    assert.equal(entry.bytes, packed.length);
    const core = stats(LAYERS[name], field);
    for (const key of Object.keys(core)) assert.ok(Object.is(Math.fround(entry[key]), core[key]), `${name} ${key}`);
    // And the core's numbers are those of the values, worked out again here.
    const right = expected(name, own(name));
    let sum = 0, weights = 0, above = 0;
    for (let i = 0; i < right.length; ++i) { const w = Math.cos((LATITUDES[Math.floor(i / 1152)] * Math.PI) / 180); sum += w * right[i]; weights += w; if (right[i] > rest.level) above += w; }
    assert.ok(Math.abs(sum / weights / entry.mean - 1) < 1e-3 && Math.abs(above / weights - entry.shareAbove) < 2e-3, name);
  }
  for (const x of [0.1, 1e-7, 1 / 3, 83.77, 0]) assert.equal(Math.fround(shortest(Math.fround(x))), Math.fround(x));
});

test("a folder of the app's gives the same files as the network", async (t) => {
  const folder = await inFolder(t), nasa = await nasaFor(t), net = await run(nasa, folder, join(folder, "empty"), { cap: 2, isNew: true }), app = join(folder, "app");
  for (const name of ALL) {
    const at = join(app, LAYERS[name].folder);
    await mkdir(join(at, "forecast/20261215_00"), { recursive: true });
    for (const [i, { time }] of (await index(net.out, name)).fields.entries()) {
      const packed = await readFile(join(net.out, `data/v1/${name}/${time}.f16z`));
      // One of each kind.
      await (i ? writeFile(join(at, `${time}.f16z`), packed) : writeFile(join(at, `${time}.f16`), unpack(packed)));
      if (!i) await writeFile(join(at, `forecast/20261215_00/${nameOf(own(name, 1))}.f16`), unpack(packed));
    }
    await writeFile(join(at, "statistics.kept"), "x");
  }
  const before = await files(app), out = join(folder, "again"), bucket = await Bucket.open(undefined, out, { now: NOW });
  assert.equal(await fromFolder(app, bucket, { now: NOW, say: quiet }), 0);
  await bucket.finish();
  assert.deepEqual(await files(out), await files(net.out));
  assert.equal((await files(out)).length, 7 * 4 + 1);
  for (const file of await files(out)) assert.ok((await readFile(join(out, file))).equals(await readFile(join(net.out, file))), file);
  assert.deepEqual(await files(app), before);
});

test("a folder's damaged or impossible fields are refused", async (t) => {
  const folder = await inFolder(t), at = join(folder, "app/fields"), good = Buffer.alloc(FIELD), packed = pack(good), file = (k, end) => join(at, nameOf(own("salt", k)) + end);
  await mkdir(at, { recursive: true });
  const bad = Buffer.from(good), flipped = Buffer.from(packed);
  bad.writeUInt16LE(0x7e00, 4000);
  flipped[flipped.length - 20] ^= 1;
  await writeFile(file(0, ".f16"), good);
  await writeFile(file(-1, ".f16"), bad);
  await writeFile(file(-2, ".f16"), good.subarray(1));
  await writeFile(file(-3, ".f16z"), flipped);
  await writeFile(file(-4, ".f16z"), pack(bad));
  // A damaged compressed file beside a good plain one.
  await writeFile(file(-5, ".f16z"), flipped);
  await writeFile(file(-5, ".f16"), good);
  await writeFile(file(-240, ".f16"), good);
  await writeFile(file(9000, ".f16"), good);
  await writeFile(join(at, "20261215_1200.f16"), good);
  const out = join(folder, "out"), bucket = await Bucket.open(undefined, out, { now: NOW });
  assert.equal(await fromFolder(join(folder, "app"), bucket, { now: NOW, say: quiet }), 5);
  await bucket.finish();
  assert.deepEqual((await files(out)).filter((f) => f.endsWith("z")), [-5, 0].map((k) => `data/v1/salt/${nameOf(own("salt", k))}.f16z`));
  await assert.rejects(fromFolder(folder, bucket, { now: NOW, say: quiet }), /No folder/);
});

test("a bucket that cannot be read is not an empty one", async (t) => {
  const folder = await inFolder(t), open = (place, isNew = false) => Bucket.open(place, join(folder, `o${++runs}`), { isNew, now: NOW }), good = await bucketWith(join(folder, "good"), { salt: [0] });
  await assert.rejects(open(join(folder, "none")), /no index/);
  await open(join(folder, "none"), true);
  const change = async (path, edit) => {
    const at = join(folder, `b${++runs}`);
    await cp(good, at, { recursive: true });
    const file = join(at, "data/v1", path), json = JSON.parse(await readFile(file, "utf8"));
    await writeFile(file, JSON.stringify(edit(json) ?? json));
    return at;
  };
  const wrong = [["index.json", (j) => { j.version = 2; }], ["index.json", (j) => { j.layers.push("dust"); }], ["index.json", (j) => { j.layers = ["../x"]; }],
    ["salt/index.json", (j) => { j.layer = "dust"; }], ["salt/index.json", (j) => { j.level = 0.2; }], ["salt/index.json", (j) => { j.fields.push(j.fields[0]); }],
    ["salt/index.json", (j) => { j.fields[0].time = "20261215_1200"; }], ["salt/index.json", (j) => { j.fields[0].time = "20361215_1330"; }], ["salt/index.json", (j) => { j.fields[0].bytes = FIELD; }], ["salt/index.json", (j) => { j.fields[0].mean = null; }]];
  for (const [path, edit] of wrong) await assert.rejects(open(await change(path, edit), true), /./, String(edit));
  await writeFile(join(good, "data/v1/salt/index.json"), "{");
  await assert.rejects(open(good), /not JSON/);
  // The same over a network.
  let status = 500;
  const server = createServer((_, response) => { response.writeHead(status); response.end("{}"); });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => { server.closeAllConnections(); server.close(); });
  const address = `http://127.0.0.1:${server.address().port}`;
  await assert.rejects(open(address, true), /answered 500/);
  status = 404;
  await assert.rejects(open(address), /no index/);
  await open(address, true);
  const full = join(folder, "full");
  await mkdir(full);
  await writeFile(join(full, "x"), "");
  await assert.rejects(Bucket.open(good, full, { now: NOW }), /not empty/);
});

test("a catalog that reaches past the clock stops the run", async (t) => {
  const folder = await inFolder(t), nasa = await nasaFor(t, { newest: NEWEST + 800 * STEP }), { isWhole, isChanged, asked } = await run(nasa, folder, await bucketWith(join(folder, "bucket"), allBut({})));
  assert.deepEqual([isWhole, isChanged, asked.length], [false, false, 1]);
});

test("the core refuses what the app refuses", () => {
  const time = own("salt");
  assert.equal(decode(LAYERS.salt, dods(["ssexttau"], time)).result, DECODED.ok);
  assert.equal(decode(LAYERS.salt, dods(["ssexttau"], time, { change: (v) => { v[0] = 1e15; } })).result, DECODED.badValue);
  assert.equal(decode(LAYERS.salt, Buffer.alloc(0)).result, DECODED.malformed);
  const field = decode(LAYERS.salt, dods(["ssexttau"], time)).field, packed = pack(field);
  assert.ok(isValid(LAYERS.salt, field) && Buffer.compare(unpack(packed), field) === 0);
  assert.equal(unpack(packed.subarray(0, -1)), null);
  assert.equal(isValid(LAYERS.salt, field.subarray(2)), false);
});

/** The program itself, as the workflow runs it. */
async function program(args) {
  const child = spawn(process.execPath, [new URL("./fetch.mjs", import.meta.url).pathname, ...args], { stdio: ["ignore", "pipe", "pipe"] });
  let said = "";
  for (const stream of [child.stdout, child.stderr]) stream.on("data", (d) => { said += d; });
  const [code] = await once(child, "close");
  return { code, said };
}

test("two runs of the program: one request at a time, a pause, its name, the cap, and nothing asked twice", async (t) => {
  const last = Math.floor((Date.now() - 8 * 3_600_000) / STEP) * STEP - STEP / 2, folder = await inFolder(t), bucket = join(folder, "bucket");
  const nasa = await nasaFor(t, { newest: last }), common = ["--server", nasa.address, "--bucket", bucket, "--cap", "2", "--pause", "0.15"];
  for (const k of [1, 2]) {
    const out = join(folder, `run${k}`), { code, said } = await program([...common, "--out", out, ...(k === 1 ? ["--new"] : [])]);
    assert.equal(code, 0, said);
    assert.equal((await files(out)).filter((f) => f.endsWith("z")).length, 14);
    await publish(out, bucket);
  }
  assert.deepEqual(nasa.problems, []);
  const { asked, most } = nasa, fields = asked.filter((ask) => ask.kind === "dods").map((ask) => ask.url);
  assert.deepEqual([most, asked.length, fields.length, new Set(fields).size], [1, 34, 28, 28]);
  assert.ok(asked.every((ask) => ask.agent === AGENT));
  // Not between the two runs, which are hours apart.
  const pauses = asked.slice(1).map((ask, i) => ask.start - asked[i].end).toSpliced(asked.length / 2 - 1, 1);
  assert.ok(Math.min(...pauses) >= 145, `the shortest pause was ${Math.min(...pauses)} ms`);
  // A busy server ends the program with the code that says to try again, and a wrong setting with another.
  nasa.fault = (ask) => (ask.kind === "dods" ? { status: 429 } : undefined);
  const busy = await program([...common, "--out", join(folder, "busy")]);
  assert.equal(busy.code, 75, busy.said);
  const before = asked.length;
  for (const args of [[...common.slice(0, 2), "--out", join(folder, "x")], [...common, "--out", join(folder, "x"), "--cap", "0"], ["--out", join(folder, "x")], ["--server", nasa.address, "--bucket", join(folder, "none"), "--out", join(folder, "y")]])
    assert.equal((await program(args)).code, 1);
  assert.equal(asked.length, before);
});

/** Neither the program nor a server is asked here: both tools are stand-ins, and no other node is on the path. */
test("what is published goes in the order of the layout, and nothing does after an error", async (t) => {
  const folder = await inFolder(t), tools = join(folder, "tools"), log = join(folder, "log"), made = join(folder, "made");
  const field = "data/v1/salt/20261215_1330.f16z", old = "data/v1/salt/20261115_1330.f16z";
  await mkdir(join(made, "data/v1/salt"), { recursive: true });
  for (const [path, text] of [[field, "x"], ["data/v1/salt/places.bin", "x"], ["data/v1/salt/index.json", "{}"], ["data/v1/index.json", "{}"], ["data/v1/events.json", "{}"], ["delete.txt", `${old}\n`]]) await writeFile(join(made, path), text);
  await mkdir(tools);
  await writeFile(join(tools, "aws"), '#!/bin/bash\necho "$*" >> "$LOG"\n[ -z "$FAIL" ] || [[ "$*" != *"$FAIL"* ]]\n');
  await writeFile(join(tools, "node"), '#!/bin/bash\necho "node $*" >> "$LOG"\nwhile [ "$1" != --out ]; do shift; done\n[ -z "$MADE" ] || cp -R "$MADE" "$2"\nexit "$CODE"\n');
  for (const tool of ["aws", "node"]) await chmod(join(tools, tool), 0o755);
  async function publishing(settings) {
    await writeFile(log, "");
    const env = { PATH: `${tools}:/usr/bin:/bin`, LOG: log, MADE: made, CODE: "0", FAIL: "", R2_BUCKET: "bucket", R2_ACCOUNT_ID: "account", ...settings };
    const child = spawn(new URL("./publish.sh", import.meta.url).pathname, [join(folder, `work${++runs}`)], { env, stdio: "ignore" }), [code] = await once(child, "close");
    return { code, lines: (await readFile(log, "utf8")).trim().split("\n") };
  }
  for (const CODE of ["0", "75"]) {
    const { code, lines } = await publishing({ CODE });
    assert.equal(code, 0);
    assert.equal(lines.length, 8);
    assert.ok(lines[0].includes("s3 cp s3://bucket/data/v1/ ") && lines[0].includes("--include */places.bin") && lines[0].includes("--include events.json") && lines[1].startsWith("node ") && !lines[1].includes("--new"));
    assert.ok(lines[2].includes("/data/v1/events.json s3://bucket/data/v1/events.json") && lines[2].includes("--cache-control public, max-age=300"));
    assert.ok(lines[3].includes("--include *.f16z") && lines[3].includes("--cache-control public, max-age=31536000, immutable"));
    assert.ok(lines[4].includes("--include */places.bin") && lines[4].includes("--cache-control public, max-age=300"));
    assert.ok(lines[5].includes("--include */index.json") && lines[5].includes("--cache-control public, max-age=300"));
    assert.ok(lines[6].includes("/data/v1/index.json s3://bucket/data/v1/index.json") && lines[6].includes("--cache-control public, max-age=300"));
    assert.ok(lines[7].startsWith(`s3 rm s3://bucket/${old} `));
  }
  assert.ok((await publishing({ NEW_BUCKET: "true" })).lines[1].endsWith(" --new"));
  // The program says that something is wrong, the indexes cannot be read, or a field does not arrive: no index is written.
  assert.deepEqual([(await publishing({ CODE: "1" })).lines.length, (await publishing({ FAIL: "s3://bucket/data/v1/ " })).lines.length], [2, 1]);
  const lost = await publishing({ FAIL: "*.f16z" });
  assert.ok(lost.code !== 0 && lost.lines.length === 4);
  assert.deepEqual((await publishing({ MADE: "", CODE: "75" })).lines.length, 2);
});
