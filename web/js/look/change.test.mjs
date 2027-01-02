// node --test web/js. How one look gives way to another, with a stand-in for the graphics processor.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { Globe } from "../globe.js";
import { LAYERS, ramp } from "../layers.js";
import { Looks } from "./looks.js";
import { stopsOf } from "./palettes.js";
import { DEFAULTS, LOOKS } from "./style.js";

Object.assign(globalThis, { GPUShaderStage: { FRAGMENT: 2 }, GPUBufferUsage: { UNIFORM: 64, COPY_DST: 8 } });

/** A globe without a screen. made are the pipelines asked for, each with what lets it finish or fail. */
function stage() {
  const made = [], written = [];
  const device = {
    createBindGroupLayout: () => ({}), createPipelineLayout: () => ({}), createBuffer: () => ({}), createBindGroup: () => ({}), createShaderModule: ({ code }) => code,
    createRenderPipelineAsync: ({ fragment }) => new Promise((done, fail) => { made.push({ constants: fragment.constants, done: () => done(fragment.constants), fail }); }),
    queue: { writeBuffer: (buffer, at, data) => written.push(data) },
  };
  const globe = Object.assign(new Globe(), { device, earth: { destroy() { this.isGone = true; } } });
  globe.looks = new Looks({ device, format: "bgra8unorm", bindings: {}, code: async () => "code" });
  globe.setLayer(LAYERS.dust);
  return { globe, made, written };
}
const turn = () => new Promise((done) => setImmediate(done));

test("the old look stays whole until all of the new one is ready, and then all of it changes", async () => {
  const { globe, made } = stage(), { earth } = globe;
  assert.deepEqual(globe.look, DEFAULTS);
  const change = globe.setLook({ theme: "day", palette: "neon" });
  await turn();
  assert.equal(made.length, 6);
  for (const one of made.slice(0, 5)) one.done();
  await turn();
  assert.deepEqual(globe.look, DEFAULTS);
  assert.ok(globe.layer === LAYERS.dust && globe.earth === earth && globe.looks.pipeline(globe.look, null, 0, 0) === null);
  made[5].done();
  await change;
  assert.equal(globe.look.theme, "day");
  assert.deepEqual(globe.layer.stops, stopsOf(true, "neon", "dust"));
  assert.deepEqual(globe.colors, ramp(globe.layer));
  assert.deepEqual(globe.looks.pipeline(globe.look, null, 1, 2), { CLOSE: 1, SCALE: 2, DAY: 1, GLOBE: 1, HAS_SUN: 0 });
  assert.ok(earth.isGone && globe.earth === null);
});

test("colors and borders need nothing new, and are there at once", async () => {
  const { globe, made } = stage();
  await globe.setLook({ palette: "ember", borderWidth: 0 });
  assert.equal(made.length, 0);
  assert.ok(globe.look.palette === "ember" && globe.looks.pipeline(globe.look, null, 0, 0) === null);
});

test("the last choice wins, whichever is ready first", async () => {
  const { globe, made } = stage(), dark = globe.setLook({ globe: "dark" }), outlines = globe.setLook({ globe: "outlines" });
  await turn();
  const of = (k) => made.filter((one) => one.constants.GLOBE === k);
  for (const one of of(2)) one.done();
  await outlines;
  for (const one of of(1)) one.done();
  await dark;
  assert.equal(globe.look.globe, "outlines");
});

test("a look that is refused leaves the old one, and can be tried again", async () => {
  const { globe, made } = stage(), change = globe.setLook({ globe: "dark" });
  await turn();
  made[3].fail(new Error("refused"));
  await assert.rejects(change, /refused/);
  assert.deepEqual(globe.look, DEFAULTS);
  const again = globe.setLook({ globe: "dark" });
  await turn();
  assert.equal(made.length, 12);
  for (const one of made.slice(6)) one.done();
  await again;
  assert.equal(globe.look.globe, "dark");
});

test("a sun has shaders of its own, and by day there is none", async () => {
  const { globe, made } = stage(), sun = { latitude: 0, longitude: 0 }, change = globe.setLook({ hasSun: true });
  await turn();
  assert.ok(made.length === 6 && made.every(({ constants }) => constants.HAS_SUN === 1 && constants.GLOBE === 0 && constants.DAY === 0));
  assert.equal(globe.looks.pipeline({ ...globe.look, hasSun: true }, sun, 0, 0), null);
  for (const one of made) one.done();
  await change;
  assert.equal(globe.looks.pipeline(globe.look, sun, 0, 1).HAS_SUN, 1);
  assert.equal(globe.looks.pipeline(globe.look, null, 0, 1), null);
  const day = globe.setLook({ theme: "day" });
  await turn();
  for (const one of made) one.done();
  await day;
  assert.ok(made.length === 12 && globe.looks.pipeline(globe.look, sun, 0, 1).HAS_SUN === 0);
});

test("what the shader is told is in the order it reads", () => {
  const { globe, written } = stage(), day = { ...DEFAULTS, theme: "day", globe: "outlines" };
  globe.looks.write(day, { latitude: 0, longitude: 110 }, 20);
  const shader = readFileSync(new URL("../../shaders/look.wgsl", import.meta.url), "utf8"), names = [...shader.slice(shader.indexOf("struct Look"), shader.indexOf("@group(1)")).matchAll(/^ {2}(\w+): vec3f/gm)].map((m) => m[1]);
  assert.deepEqual(names, ["page", "air", "sea", "land", "sun"]);
  const at = (i) => [...written.at(-1).slice(i * 4, i * 4 + 3)];
  assert.deepEqual(at(1), LOOKS.day.air.map(Math.fround));
  assert.deepEqual(at(3), LOOKS.day.land.outlines.map(Math.fround));
  assert.ok(Math.abs(at(4)[0] - 1) < 1e-6);
});
