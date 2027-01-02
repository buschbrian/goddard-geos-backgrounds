// node --test web/fetcher, after web/tools/build-core.sh. Made-up replies only, and no server but one on this computer.
// The cases of EventsTests.swift and MapClassTests.swift that are about a reply.
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { existsSync } from "node:fs";
import { mkdir, mkdtemp, readFile, readdir, rm, utimes, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { read } from "../js/events/reports.js";
import { FIELD } from "./core.mjs";
import { AGE, FILE, LARGEST, LONGEST_NAME, SMALLEST_FIRE, ask, decode, fileOf, fromApp, refresh, write } from "./events.mjs";
import { STEP, nameOf } from "./layers.mjs";
import { standIn } from "./standin.mjs";

const NOW = Date.parse("2026-12-31T20:00:00Z"), DAY = "2026-12-20T19:00:00Z", bytes = (text) => Buffer.from(text);
/** One entry as EONET sends it. Reports are a date, a longitude and a latitude. */
const entry = (id, title, category, reports, { size = 6_000, unit = "hectare", url = "https://example.org/", from = "x" } = {}) => ({
  id, title, categories: [{ id: category, title: "x" }], sources: [{ id: from, url }],
  geometry: reports.map(([date, longitude, latitude, own = size]) => ({ magnitudeValue: own, magnitudeUnit: unit, date, type: "Point", coordinates: [longitude, latitude] })),
});
const reply = (...events) => bytes(JSON.stringify({ title: "EONET Events", events })), fire = (id, more) => entry(id, `Wildfire in ${id}`, "wildfires", [[DAY, 10, 20]], more);
const storm = entry("storm", "Tropical Cyclone A", "severeStorms", [["2026-12-20T00:00:00Z", 10, -5, 64], ["2026-12-20T06:00:00Z", 11, -6, null]], { unit: "kts", from: "JTWC" });

test("bad replies are refused, and bad entries dropped", () => {
  for (const bad of ["", "<html>busy</html>", "{}", "null", '{"events": []}', '{"events": 5}', '{"events": [5, null, {}]}', JSON.stringify({ events: [fire("A")] }).slice(0, -1)]) assert.throws(() => decode(bytes(bad), NOW), /list of events/, bad);
  const whole = reply(fire("A"));
  assert.equal(decode(Buffer.concat([whole, Buffer.alloc(LARGEST - whole.length, " ")]), NOW).length, 1);
  assert.throws(() => decode(Buffer.concat([whole, Buffer.alloc(LARGEST - whole.length + 1, " ")]), NOW), /could not be read/);
  assert.throws(() => decode(Buffer.concat([whole.subarray(0, 40), Buffer.from([0xff]), whole.subarray(40)]), NOW), /could not be read/);

  const gdacs = "https://www.gdacs.org/report.aspx?eventtype=WF&eventid=1034586", polygon = fire("area"), text = fire("text");
  Object.assign(polygon.geometry[0], { type: "Polygon", coordinates: [[[0, 0], [1, 1], [1, 0], [0, 0]]] });
  text.geometry[0].magnitudeValue = "9000";
  const events = decode(reply(
    entry("good", "Wildfire in Côte d&#039;Ivoire 1034586", "wildfires", [[DAY, -3.7, 8.9]], { url: gdacs }), null, { id: 5 },
    entry("place", "Wildfire in A", "wildfires", [[DAY, 200, 0]]), entry("date", "Wildfire in B", "wildfires", [["yesterday", 0, 0]]), entry("no day", "Wildfire in B", "wildfires", [["2026-02-30T00:00:00Z", 0, 0]]),
    entry("later", "Wildfire in C", "wildfires", [["2027-02-01T00:00:00Z", 0, 0]]), fire("small", { size: 4_000 }), entry("other", "Iceberg A81", "seaLakeIce", [[DAY, 0, 0]]),
    entry("blank", " ", "wildfires", [[DAY, 0, 0]]), entry("good", "Wildfire twice", "wildfires", [[DAY, 0, 0]]), entry("long", "Long name ".repeat(30), "wildfires", [[DAY, 0, 0]], { size: 90_000 }),
    entry("number", "Tropical Cyclone 08", "severeStorms", [["2026-12-20T00:00:00Z", 10, 0], ["2026-12-20T06:00:00Z", 11, 0]]),
    entry("once", "Tropical Cyclone 09", "severeStorms", [["2026-12-20T00:00:00Z", 10, 0]]), { ...fire("no kind"), categories: [{}] }, polygon, text,
  ), NOW), named = Object.fromEntries(events.map((one) => [one.id, one.name]));
  assert.deepEqual(Object.keys(named), ["good", "long", "number"]);
  assert.equal(named.number, "Tropical Cyclone 08", "only the source's own case number goes");
  assert.ok([...named.long].length <= LONGEST_NAME && named.long.endsWith("…"));
  assert.equal(named.good, "Wildfire in Côte d'Ivoire");
  const dated = (date) => decode(reply(entry("a", "Wildfire in A", "wildfires", [[date, 0, 0]])), NOW)[0].fixes[0][0];
  assert.deepEqual(["2026-12-20T19:00:00.5Z", "2026-12-20T19:00:00+01:00"].map(dated), ["2026-12-20T19:00:00Z", "2026-12-20T18:00:00Z"]);
  const [two] = decode(reply(entry("two", "Wildfire in Central African Republic, Democratic Republic of the Congo", "wildfires", [[DAY, 0, 0]])), NOW);
  assert.equal(two.name, "Wildfire in Central African Republic…");
});

test("sizes are knots and hectares, as reported", () => {
  const sizes = (one) => decode(reply(one), NOW)[0].fixes.map((fix) => fix[3]);
  assert.deepEqual(decode(reply(storm), NOW), [{ id: "storm", kind: "storm", name: "Tropical Cyclone A", sources: ["JTWC"], fixes: [["2026-12-20T00:00:00Z", 10, -5, 64], ["2026-12-20T06:00:00Z", 11, -6, null]] }]);
  // Without a unit, or in another one, or nothing.
  for (const [unit, size] of [[null, 120], ["mph", 120], ["kts", 0], ["kts", null]]) assert.deepEqual(sizes({ ...storm, geometry: storm.geometry.map((one) => ({ ...one, magnitudeUnit: unit, magnitudeValue: size })) }), [null, null]);
  assert.deepEqual(sizes(fire("A", { size: 24_000, unit: "acres" })), [24_000 * 0.404686]);
  const isKept = (size, unit) => { try { return decode(reply(fire("A", { size, unit })), NOW).length === 1; } catch { return false; } };
  assert.deepEqual([[SMALLEST_FIRE, "hectare"], [4_999.9, "hectare"], [12_356, "acres"], [12_355, "acres"], [90_000, "km2"]].map((one) => isKept(...one)), [true, false, true, false, false]);
  assert.deepEqual(decode(reply(fire("A", { from: "not an abbreviation" })), NOW)[0].sources, []);
});

test("the page reads what is written", () => {
  const events = decode(reply(storm, fire("A"), fire("B", { size: 70_000 })), NOW), list = read(JSON.parse(fileOf(events, NOW)));
  assert.equal(list.updated, NOW);
  assert.deepEqual(list.events.map((one) => [one.id, one.hectares]), [["storm", 0], ["B", 70_000], ["A", 6_000]]);
  assert.deepEqual(JSON.parse(fileOf(events, NOW)).events, events);
});

test("a server is asked at most every six hours, and the last list stays when it does not answer", async (t) => {
  const replies = [[200, reply(storm, fire("A"))], [503, "busy"], [200, "<html>"], [302, ""]], asked = [];
  const server = createServer((request, response) => { asked.push(request.url); const [status, body] = replies.shift(); response.writeHead(status, { Location: "/elsewhere" }).end(body); }).listen(0, "127.0.0.1");
  t.after(() => { server.closeAllConnections(); server.close(); });
  await once(server, "listening");
  const address = `http://127.0.0.1:${server.address().port}/api/v3/events?status=all&days=33&category=severeStorms,wildfires`, said = [];
  const run = (old, now) => refresh(() => ask(address), old, { now, say: (words) => said.push(words) });
  const first = await run(null, NOW);
  assert.equal(JSON.parse(first).events.length, 2);
  assert.equal(await run(first, NOW + AGE - 1_000), null);
  assert.deepEqual(asked, ["/api/v3/events?status=all&days=33&category=severeStorms,wildfires"], "asks again only after six hours");
  // Busy, not a list, and sent elsewhere: each is asked once and not followed. A damaged list is asked for anew.
  for (const old of [first, first, "{"]) assert.equal(await run(old, NOW + AGE), null);
  assert.equal(asked.length, 4);
  assert.ok(said.slice(-3).every((words) => words.endsWith("The last list stays")), `${said}`);
});

test("the first fill is from the reply that the app keeps, with the time the app got it", async (t) => {
  const folder = await mkdtemp(join(tmpdir(), "events-"));
  t.after(() => rm(folder, { recursive: true, force: true }));
  const file = join(folder, "events.json"), data = reply(storm, fire("A"), fire("small", { size: 10 }));
  await writeFile(file, data);
  await utimes(file, NOW / 1000, NOW / 1000);
  assert.equal((await fromApp(file, join(folder, "out"))).length, 2);
  const text = await readFile(join(folder, "out", FILE), "utf8");
  assert.equal(JSON.parse(text).updated, "2026-12-31T20:00:00Z");
  assert.ok(data.equals(await readFile(file)));
  await assert.rejects(write(join(folder, "out"), text), /EEXIST/);
  const script = fileURLToPath(new URL("events.mjs", import.meta.url));
  assert.equal(spawnSync(process.execPath, [script, "--events-from", file, "--out", join(folder, "other")]).status, 0);
  assert.equal(await readFile(join(folder, "other", FILE), "utf8"), text);
  assert.equal(spawnSync(process.execPath, [script]).status, 1);
});

test("a run of the program takes the list with the fields, and neither stops the other", async (t) => {
  const folder = await mkdtemp(join(tmpdir(), "events-")), newest = Math.floor((Date.now() - 8 * 3_600_000) / STEP) * STEP - STEP / 2, nasa = await standIn({ newest });
  let status = 200;
  const list = createServer((_, response) => response.writeHead(status).end(reply(storm, fire("A")))).listen(0, "127.0.0.1");
  t.after(async () => { await nasa.close(); list.closeAllConnections(); list.close(); await rm(folder, { recursive: true, force: true }); });
  await once(list, "listening");
  async function program(name, ...args) {
    const child = spawn(process.execPath, [fileURLToPath(new URL("fetch.mjs", import.meta.url)), "--out", join(folder, name), ...args], { stdio: "ignore" }), [code] = await once(child, "close");
    return { code, files: await readdir(join(folder, name, "data/v1")).catch(() => []) };
  }
  const common = ["--server", nasa.address, "--bucket", join(folder, "none"), "--new", "--cap", "1", "--pause", "0", "--events", `http://127.0.0.1:${list.address().port}/events?days=33`];
  const whole = await program("whole", ...common);
  assert.deepEqual([whole.code, whole.files.includes("events.json"), whole.files.includes("index.json")], [0, true, true]);
  const again = await program("again", ...common.with(3, join(folder, "whole")));
  assert.deepEqual([again.code, again.files.includes("events.json")], [0, false], "the list in the bucket is young");
  status = 503;
  const alone = await program("fields", ...common);
  assert.deepEqual([alone.code, alone.files.includes("events.json"), alone.files.includes("index.json")], [0, false, true]);
  status = 200;
  nasa.fault = () => ({ status: 503 });
  assert.deepEqual(await program("events", ...common), { code: 75, files: ["events.json"] });

  // The first fill, without any network.
  const app = join(folder, "app"), file = join(app, "events.json");
  await mkdir(join(app, "fields"), { recursive: true });
  await writeFile(join(app, "fields", `${nameOf(newest)}.f16`), Buffer.alloc(FIELD));
  await writeFile(file, reply(storm));
  const asked = nasa.asked.length, first = await program("first", "--from", app, "--events-from", file);
  assert.deepEqual([first.code, first.files.sort(), nasa.asked.length], [0, ["events.json", "index.json", "salt"], asked]);
  for (const wrong of [["--from", app, "--events", "http://127.0.0.1:1/x"], [...common.slice(0, 5), "--events-from", file], [...common.slice(0, 5), "--events", "file:///x"]]) assert.equal((await program("wrong", ...wrong)).code, 1);
});

const SOURCE = new URL("../../Sources/SeaSaltBackground/", import.meta.url);
test("the rules are those of the app's source", { skip: !existsSync(new URL("MapClass.swift", SOURCE)) && "The app's source here is older than its symbols" }, async () => {
  const source = await readFile(new URL("Events.swift", SOURCE), "utf8");
  for (const line of ["static let largest = 4_000_000", "static let smallestFire = 5_000.0", "static let longestName = 60", "private static let age = 6 * 3_600.0", "reply.events.prefix(5_000)", "item.geometry.prefix(1_000)",
    '["hectare": 1, "acres": 0.404686]', '["severeStorms": NaturalEvent.Kind.storm, "wildfires": .fire]', "/[A-Za-z0-9_]{1,12}/", '("&#039;", "\'"), ("&#39;", "\'"), ("&quot;", "\\""), ("&amp;", "&")']) assert.ok(source.includes(line), line);
  const address = /static let address = "([^"]+)"/.exec(source)[1];
  assert.ok((await readFile(new URL("publish.sh", import.meta.url), "utf8")).includes(`--events "${address}"`), address);
  assert.deepEqual([LARGEST, SMALLEST_FIRE, LONGEST_NAME, AGE], [4_000_000, 5_000, 60, 6 * 3_600_000]);
});
