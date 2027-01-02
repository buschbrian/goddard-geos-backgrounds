import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { DARK } from "./glass.js";
import { STEPS, pack, shift, softness, table } from "./lens.js";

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

test("a blur is as wide on every screen", () => {
  assert.ok(Math.abs(softness(9) - softness(4.5) - 1) < 1e-12);
  assert.equal(softness(0.1), 0);
});

test("the page's words, rgb(240 246 255 / 0.94), keep a contrast of 4.5 over the brightest picture", () => {
  const { tint, ceiling } = DARK, luma = (c) => 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
  const linear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4), encode = (c) => 1.055 * c ** (1 / 2.4) - 0.055;
  const held = 1 / (1 + 1 / ceiling), ground = held * (1 - tint[3]) + luma(tint) * tint[3];
  const words = luma([240, 246, 255].map((c) => linear((c / 255) * 0.94 + encode(ground) * 0.06)));
  const contrast = (words + 0.05) / (ground + 0.05);
  assert.ok(contrast >= 4.5 && contrast < 5.5, String(contrast));
});

test("the shader's table is as long as this one", () => {
  const code = readFileSync(new URL("../../shaders/glass.wgsl", import.meta.url), "utf8");
  assert.ok(code.includes(`array<vec4f, ${STEPS + 1}>`) && code.includes(`sqrt(t) * ${STEPS}.0`) && code.includes(`${STEPS - 1}u`));
});
