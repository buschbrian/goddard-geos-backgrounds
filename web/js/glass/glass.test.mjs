import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { STEPS, hole, lookOf, luma, pack, shift, softness, table } from "./lens.js";

test("the glass bends most at the edge and not at all in the middle", () => {
  let last = Infinity;
  for (let t = 0.05; t <= 1; t += 0.01) {
    assert.ok(shift(t) >= 0 && shift(t) <= last, `at ${t}`);
    last = shift(t);
  }
  assert.ok(shift(0) > 0.4);
  assert.equal(shift(1), 0);
  assert.ok(shift(0.98) < 1e-3, "and it comes to rest without a kink");
  for (let t = 0; t <= 1; t += 0.01) assert.ok(t + shift(t) < 1.2, "it never takes from past the middle of a round corner");
});

test("the table follows the curve", () => {
  const values = table();
  assert.equal(values.length, (STEPS + 1) * 4);
  assert.ok(values.every(Number.isFinite));
  for (let t = 0.001; t < 1; t += 0.003) {
    const at = Math.sqrt(t) * STEPS, i = Math.floor(at), between = values[i * 4] + (at - i) * (values[i * 4 + 4] - values[i * 4]);
    assert.ok(Math.abs(between - shift(t)) < 0.01, `at ${t}: ${between} for ${shift(t)}`);
  }
  assert.ok(Math.abs(values.at(-3) - 1) < 0.01, "the middle is neither larger nor smaller");
});

test("only panes that can be seen are drawn, with corners and a rim that fit", () => {
  const box = { x: 10, y: 10, width: 200, height: 32, radius: 99 };
  const [x, y, width, height, radius, rim, opacity] = pack([box], 1440, 900);
  assert.deepEqual([x, y, width, height, radius, opacity], [10, 10, 200, 32, 16, 1]);
  assert.ok(rim > 0 && rim < 16);
  const unseen = [{ ...box, width: 0 }, { ...box, opacity: 0 }, { ...box, x: 1440 }, { ...box, y: -32 }];
  assert.equal(pack(unseen, 1440, 900).length, 0);
  assert.equal(pack([], 1440, 900).length, 0);
});

test("the words under the menu are cut out, and no others", () => {
  const box = { x: 100, y: 700, width: 400, height: 40 }, pane = { x: 50, y: 400, width: 300, height: 320, radius: 14 };
  assert.equal(hole(box, []), "");
  assert.equal(hole(box, [{ ...pane, height: 300 }]), "", "touching is not covering");
  const path = hole(box, [pane]);
  assert.ok(path.startsWith("path(evenodd,") && path.includes("M-36 -300h272a14 14 0 0 1 14 14v292a"), path);
});

test("a blur is as wide on every screen", () => {
  assert.ok(Math.abs(softness(9) - softness(4.5) - 1) < 1e-12);
  assert.equal(softness(0.1), 0);
});

const linear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4), encode = (c) => 1.055 * c ** (1 / 2.4) - 0.055;
const page = readFileSync(new URL("../../css/page.css", import.meta.url), "utf8"), value = (name) => page.match(new RegExp(`${name}: ([^;]+);`))[1];
test("the faintest words of the menu, at 0.78, keep a contrast of 4.5 over the brightest and the darkest picture", () => {
  for (const [tint, light] of [[value("--tint"), value("--light")], ["251 247 237", "18 33 69"]]) {
    const look = lookOf(tint, light), ink = light.split(" ").map((c) => c / 255);
    for (const picture of [0, 1]) {
      const ground = (picture / Math.hypot(1, picture / look.ceiling)) * (1 - look.tint[3]) + luma(look.tint) * look.tint[3];
      const words = luma(ink.map((c) => linear(c * 0.78 + encode(ground) * 0.22)));
      const contrast = (Math.max(words, ground) + 0.05) / (Math.min(words, ground) + 0.05);
      assert.ok(contrast >= 4.5, `${contrast} with ${tint} over ${picture}`);
    }
  }
});

test("the shader's table is as long as this one", () => {
  const code = readFileSync(new URL("../../shaders/glass.wgsl", import.meta.url), "utf8");
  assert.ok(code.includes(`array<vec4f, ${STEPS + 1}>`) && code.includes(`sqrt(t) * ${STEPS}.0`) && code.includes(`${STEPS - 1}u`));
});
