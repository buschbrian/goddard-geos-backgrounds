// node --test web/js. The cases are those of SubjectTests, MenuTests and LighterTests, for what the browser holds.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { LAYERS } from "../layers.js";
import { Clock, SECONDS_PER_FIELD } from "../clock.js";
import { Options } from "../options.js";
import playback from "./index.js";
import { Choice, KEYS, SUBJECTS, holding, nameOf, opening } from "./subjects.js";
import { LIGHTER, SPEEDS, WORDS, bytesOf, framesPerSecond, hasNews, isDue, isLighter, lighterName, pixelRatio, size, toggledTurning, turnsGlobe } from "./speed.js";

const source = (file) => readFileSync(new URL(`../../../Sources/SeaSaltBackground/${file}`, import.meta.url), "utf8");
const AEROSOLS = ["salt", "dust", "carbon", "sulfate-nitrate", "all-aerosols"], SEVEN = Object.keys(LAYERS);

test("the subjects have their layers", () => {
  assert.deepEqual(Object.values(SUBJECTS).map((one) => one.name), ["Aerosols", "Weather", "Events", "All Layers"]);
  const shows = (subject) => new Choice("turns", { subject }).shows;
  assert.deepEqual(shows("aerosols"), [...AEROSOLS, "turns"]);
  assert.deepEqual(shows("weather"), ["vapor", "rain", "turns"]);
  assert.deepEqual(shows("events"), ["rain", "carbon", "all-aerosols", "turns"]);
  assert.deepEqual(shows("everything"), Object.keys(KEYS));
  assert.deepEqual(new Choice("turns", { subject: "weather" }).layers, ["vapor", "rain"]);
  assert.deepEqual(new Choice("turns", { subject: "everything" }).layers, SEVEN);
  assert.deepEqual(new Choice("turns", { subject: "events" }).layers, ["carbon", "all-aerosols", "rain"]);
});

test("subjects, names, keys and order are those of the app's source", () => {
  const swift = source("Subject.swift"), species = source("Species.swift"), file = (name) => name.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`);
  for (const [id, one] of Object.entries(SUBJECTS)) {
    const line = new RegExp(`case \\.${id}: \\("([^"]+)", (.*), \\[(.*)\\]\\)`).exec(swift);
    assert.equal(line[1], one.name);
    assert.deepEqual(line[3] ? line[3].split(", ").map((x) => x.slice(1)) : [], one.overlays);
    if (id !== "everything") assert.deepEqual([...line[2].matchAll(/\.(\w+)/g)].map((m) => file(m[1])).filter((name) => SEVEN.includes(name)), one.layers);
  }
  const shows = /case salt, dust, together,(.*), turns\n/.exec(species)[0], order = [...shows.matchAll(/(\w+)(?: = "([^"]+)")?(?:,|\n)/g)].map((m) => m[2] ?? file(m[1]));
  assert.deepEqual(order.filter((name) => name in KEYS), ["salt", "dust", "carbon", "sulfate-nitrate", "all-aerosols", "vapor", "rain", "turns"]);
  const keys = species.slice(species.indexOf("var key: String {")), swiftly = (name) => name.replace(/-(\w)/g, (_, c) => c.toUpperCase());
  for (const [name, key] of Object.entries(KEYS)) assert.ok(keys.includes(`case .${swiftly(name)}: "${key}"`), name);
  assert.ok(species.includes(`case .turns: "${nameOf("turns")}"`));
  const first = /enum Species[^{]*\{\n\s*case (.*)\n/.exec(species)[1];
  assert.deepEqual([...first.matchAll(/(\w+)(?: = "([^"]+)")?(?:,|$)/g)].map((m) => m[2] ?? file(m[1])).filter((name) => SEVEN.includes(name)), SEVEN);
});

test("a layer chosen without a subject brings its own", () => {
  const before = { "salt": "aerosols", "dust": "aerosols", "carbon": "aerosols", "sulfate-nitrate": "aerosols", "all-aerosols": "aerosols", "vapor": "weather", "rain": "weather", "turns": "everything" };
  assert.deepEqual(Object.keys(before).sort(), Object.keys(KEYS).sort());
  for (const [show, subject] of Object.entries(before)) {
    const choice = Choice.from({ show });
    assert.deepEqual([choice.show, choice.subject, holding(show)], [show, subject, subject]);
    assert.deepEqual(choice.layers, show === "turns" ? SEVEN : [show]);
  }
});

test("the subject and each one's choice are kept, and a damaged setting loses only itself", () => {
  assert.deepEqual(Choice.from(undefined).saved, { show: "salt", subject: "aerosols", last: { aerosols: "salt" } });
  let choice = new Choice("carbon");
  choice = new Choice("turns", { subject: "weather", last: choice.last });
  choice = new Choice("rain", { subject: "events", last: choice.last });
  const again = Choice.from(JSON.parse(JSON.stringify(choice.saved)));
  assert.deepEqual(again, choice);
  assert.deepEqual(again.saved, { show: "rain", subject: "events", last: { aerosols: "carbon", weather: "turns", events: "rain" } });
  // The subject counts only while the layer is the one saved with it.
  assert.deepEqual(Choice.from({ ...again.saved, show: "dust" }).saved, { show: "dust", subject: "aerosols", last: { aerosols: "dust", weather: "turns", events: "rain" } });
  assert.deepEqual(Choice.from({ show: "vapor", subject: "weather", last: { weather: "salt", events: 5, nothing: "rain", aerosols: "carbon" } }).last, { weather: "vapor", aerosols: "carbon" });
  for (const saved of [null, 5, "salt", [], { show: 5, last: 5 }, { show: "toString", subject: "constructor", last: { constructor: "salt" } }]) assert.equal(Choice.from(saved).show, "salt");
  for (const show of Object.keys(KEYS)) for (const subject of Object.keys(SUBJECTS)) for (const left of new Choice("turns", { subject }).shows) {
    const kept = new Choice(left, { subject }).saved;
    assert.deepEqual(Choice.from(kept).saved, kept);
    if (left !== show) assert.deepEqual([Choice.from({ ...kept, show }).show, Choice.from({ ...kept, show }).subject], [show, holding(show)]);
  }
});

test("a subject takes turns with its own layers, each once, and comes back to the first", () => {
  for (const subject of Object.keys(SUBJECTS)) {
    // Coming from a layer that the subject may not have.
    const choice = new Choice("turns", { subject }), seen = [choice.layer("dust")];
    for (let i = 0; i < choice.layers.length; ++i) seen.push(choice.after(seen.at(-1)));
    assert.deepEqual(new Set(seen), new Set(SUBJECTS[subject].layers));
    assert.ok(seen[0] === seen.at(-1) && new Set(seen).size === seen.length - 1, `${seen}`);
  }
  assert.equal(new Choice("turns", { subject: "aerosols" }).layer("dust"), "dust", "the one on screen stays");
  assert.equal(new Choice("rain").after("rain"), "rain");
});

test("each subject comes back as it was left", () => {
  let choice = new Choice("dust");
  assert.deepEqual([choice.in("events").show, choice.in("weather").show], ["rain", "vapor"]);
  choice = choice.in("events").with("turns").in("aerosols");
  assert.deepEqual([choice.show, choice.in("events").show], ["dust", "turns"]);
  assert.deepEqual([choice.with("all-aerosols").subject, choice.with("rain").subject, choice.in("events").with("rain").subject], ["aerosols", "weather", "events"]);
});

test("Next Layer stays in the subject and passes over taking turns, and Next Subject goes round", () => {
  let choice = new Choice("salt", { subject: "everything", offer: ["salt", "vapor", "rain"] });
  const seen = Array.from({ length: 4 }, () => (choice = choice.with(choice.next)).show);
  assert.deepEqual([seen, choice.subject], [["vapor", "rain", "salt", "vapor"], "everything"]);
  assert.equal(new Choice("vapor", { subject: "weather" }).next, "rain");
  assert.equal(new Choice("turns", { subject: "weather" }).next, "vapor");
  assert.deepEqual([new Choice("salt", { offer: ["salt"] }).next, new Choice("salt", { subject: "aerosols", offer: ["salt", "vapor"] }).next], [null, null]);
  choice = new Choice("salt");
  const subjects = Array.from({ length: 4 }, () => (choice = choice.in(choice.nextSubject)).subject);
  assert.deepEqual(subjects, ["weather", "events", "everything", "aerosols"]);
});

test("what is not published is not offered", () => {
  const choice = Choice.from({ show: "dust", subject: "aerosols", last: { aerosols: "dust", weather: "vapor" } }, ["rain", "carbon"]);
  assert.deepEqual([choice.show, choice.subject, choice.shows, choice.last], ["carbon", "aerosols", ["carbon", "turns"], { aerosols: "carbon" }]);
  const only = new Choice("salt", { offer: ["rain"] });
  assert.deepEqual([only.show, only.subject, only.subjects], ["rain", "weather", ["weather", "events", "everything"]]);
});

test("events are always on in their subject, and a person's own switch is neither used nor changed", () => {
  for (const subject of Object.keys(SUBJECTS)) for (const chosen of [[], ["events"]]) {
    const choice = new Choice("turns", { subject });
    assert.equal(choice.draws("events", chosen), subject === "events" || chosen.length === 1);
    assert.equal(choice.isAlways("events"), subject === "events");
  }
});

test("the speeds and the words are the app's", () => {
  const menu = source("Menu.swift");
  for (const { name, seconds } of Object.values(SPEEDS)) assert.ok(menu.includes(`("${name}", ${seconds})`), name);
  for (const words of Object.values(WORDS)) assert.ok(menu.includes(`"${words}"`), words);
  assert.deepEqual(Object.values(SPEEDS).map((one) => one.perField), [0.25, SECONDS_PER_FIELD, 5]);
});

test("the globe turns unless Reduce Motion is on, until someone chooses", () => {
  assert.deepEqual([turnsGlobe(null, false), turnsGlobe(null, true), turnsGlobe(true, true), turnsGlobe(false, false)], [true, false, true, false]);
  assert.deepEqual([toggledTurning(null, false), toggledTurning(false, false), toggledTurning(null, true), toggledTurning(true, true)], [false, null, true, null]);
});

test("Lighter draws fewer frames and fewer pixels", () => {
  assert.deepEqual([4, 8, undefined].map((memory) => LIGHTER.map((choice) => isLighter(choice, memory))), [[true, true, false], [false, true, false], [false, true, false]]);
  assert.deepEqual(LIGHTER.map((choice) => lighterName(choice, 4)), ["Automatic (on for this device)", "On", "Off"]);
  const ratio = (width, height, ratio, isOn = true) => pixelRatio(isOn, { width, height, ratio });
  // A screen larger than 4K loses what it does in the app.
  assert.deepEqual([ratio(2560, 1440, 2), ratio(3008, 1692, 2), ratio(3840, 2160, 1)], [1.5, 1.5, 1]);
  assert.deepEqual([ratio(1440, 900, 2), ratio(390, 844, 3), ratio(1440, 900, 1.25), ratio(1440, 900, 1)], [1.5, 1.5, 1, 1]);
  assert.equal(ratio(2560, 1440, 2, false), 2);
  assert.deepEqual([{}, { isLighter: true }, { perField: 5 }, { perField: 5, isMoving: true }].map((one) => framesPerSecond({ perField: 1, ...one })), [Infinity, 30, 30, Infinity]);
  for (const [screen, rate, drawn] of [[60, Infinity, 60], [120, Infinity, 120], [60, 30, 30], [120, 30, 30]]) {
    let last = -Infinity, count = 0;
    for (let i = 0; i < screen; ++i) {
      const now = (i * 1000) / screen + (i % 3) * 0.3;
      if (isDue(now, last, rate)) [last, count] = [now, count + 1];
    }
    assert.equal(count, drawn);
  }
});

test("how much there is to fetch", () => {
  assert.equal(bytesOf([{ field: { bytes: 5 } }, {}, { field: { bytes: 7 } }, { field: {} }]), 12);
  assert.deepEqual([0, 15.6e6, 155e6, 790e6, 1.38e9].map(size), ["1 MB", "15 MB", "155 MB", "800 MB", "1.4 GB"]);
});

test("the page opens with what its address asks for, and for the rest as it was left", () => {
  const saved = new Choice("turns", { subject: "weather", last: { aerosols: "carbon" } }).saved, open = (asked, kept = saved) => { const { choice, layer } = opening({ asked, saved: kept, offer: SEVEN }); return [choice.subject, choice.show, layer]; };
  assert.deepEqual(open({}), ["weather", "turns", "vapor"]);
  assert.deepEqual(open({}, null), ["aerosols", "salt", "salt"]);
  assert.deepEqual(open({ layer: "rain" }), ["weather", "rain", "rain"]);
  assert.deepEqual(open({ layer: "rain", subject: "events" }), ["events", "rain", "rain"]);
  assert.deepEqual(open({ layer: "dust", subject: "weather" }), ["aerosols", "dust", "dust"], "the layer wins");
  assert.deepEqual(open({ layer: "rain", subject: "events", show: "turns" }), ["events", "turns", "rain"]);
  assert.deepEqual(open({ subject: "aerosols" }), ["aerosols", "carbon", "carbon"]);
  assert.deepEqual(open({ layer: "ozone", subject: "toString", show: "salt" }), ["weather", "turns", "vapor"]);
});

test("new fields are those that were not listed before", () => {
  const list = (...times) => ({ fields: times.map((time) => ({ time })) });
  assert.ok(!hasNews(list("a", "b"), list("a", "b")) && hasNews(list("a", "b"), list("b", "c")) && hasNews(list("a", "c"), list("a", "b", "c")));
  assert.ok(hasNews({ problem: "x" }, list("a")) && !hasNews(list("a"), { problem: "x" }) && !hasNews(list("a"), undefined));
});

/** The part itself with a page that has nothing but its options and clock. */
function opened(asked = "", names = SEVEN) {
  const shown = [], page = { names, layers: LAYERS, asked: new URLSearchParams(asked), clock: new Clock(), camera: { isCalm: false }, layer: null, refresh() {}, redraw() {} };
  page.options = new Options({ address: `http://127.0.0.1/?${asked}`, storage: () => null, page });
  page.choose = (name) => { assert.ok(page.layer, "the page shows the first layer itself"); page.options.set("layer", name, false); };
  page.options.declare(playback.options);
  page.options.on("layer", (name) => { if (page.layer) shown.push((page.layer = name)); });
  return { page, shown };
}
test("one layer on screen, however it was chosen, and a link that opens the same", () => {
  Object.assign(globalThis, { document: { addEventListener() {}, visibilityState: "visible" } });
  const real = globalThis.setInterval;
  globalThis.setInterval = () => 0;   // no looking for new data here
  const { page, shown } = opened("layer=rain&subject=events&show=turns&speed=slow");
  playback.mount(page);
  globalThis.setInterval = real;
  const now = () => ["subject", "show", "layer"].map((id) => page.options.get(id));
  assert.deepEqual([now(), page.clock.repeats, page.clock.speed, page.pace], [["events", "turns", "rain"], false, 5, 5]);
  page.layer = "rain";
  assert.match(page.options.link(), /\?subject=events&show=turns&layer=rain&speed=slow&days=3$/);
  page.options.set("show", "carbon");
  assert.deepEqual([now(), page.clock.repeats, shown], [["events", "carbon", "carbon"], true, ["carbon"]]);
  page.choose("dust");   // as another part may
  assert.deepEqual(now(), ["aerosols", "dust", "dust"]);
  page.options.set("subject", "events");
  assert.deepEqual([now(), shown], [["events", "carbon", "carbon"], ["carbon", "dust", "carbon"]]);
  page.options.option("next-layer").run(page);
  assert.deepEqual(now(), ["events", "all-aerosols", "all-aerosols"]);
  page.options.option("next-subject").run(page);
  page.options.option("next-layer").run(page);
  assert.equal(now()[0], "everything");
  page.options.set("subject", "aerosols");
  assert.deepEqual(now(), ["aerosols", "dust", "dust"]);
  assert.match(page.options.link(), /\?layer=dust&speed=slow&days=3$/);
  // With Reduce Motion the globe is still until someone chooses, and back at the usual it follows the setting again.
  page.camera.isCalm = true;
  assert.equal(page.options.get("turning"), false);
  page.options.set("turning", true);
  assert.equal(page.options.get("turning"), true);
  page.options.set("turning", false);
  page.camera.isCalm = false;
  assert.equal(page.options.get("turning"), true);
});
