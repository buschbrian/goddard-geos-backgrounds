// node --test web/js. The tables against the app's source, and the colors against its compiled core where that is built with _salt_color.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { LAYERS, RAMP_SIZE, ramp } from "../layers.js";
import { colorAt, colored, light, stopsOf, swatch, toLinear, toSRGB } from "./palettes.js";
import { Options } from "../options.js";
import { OPTIONS, chosen } from "./start.js";
import { DEFAULTS, GLOBES, LOOKS, PALETTES, THEMES, TILTS, css, globeName, ground, ink, isPlain, rim, rule, showsLights, themeOf, tiltShowing } from "./style.js";

const source = (path) => readFileSync(new URL(`../../../Sources/${path}`, import.meta.url), "utf8");
const NAMES = Object.keys(LAYERS), LOOKS_AND_PALETTES = [false, true].flatMap((isDay) => Object.keys(PALETTES).map((palette) => [isDay, palette]));
const core = await import("../../core/core.js").then((m) => m.default(), () => null);
const isBuilt = !!(core?._salt_color && core._salt_scale_position);

test("every look's tables are those of the app's source", () => {
  const cpp = source("SaltCore/Layers.cpp");
  const table = (name) => {
    const start = cpp.indexOf(`constexpr Stops ${name}`), numbers = [...cpp.slice(start, cpp.indexOf("};", start)).matchAll(/(\d\.\d+)f/g)].map((m) => +m[1]);
    assert.ok(start > 0 && numbers.length % 24 === 0, name);
    return (layer) => Array.from({ length: 6 }, (_, i) => numbers.slice(layer * 24 + i * 4, layer * 24 + i * 4 + 4));
  };
  const [day, neon, aurora, ember, soft, softDay] = ["kDayStops[]", "kNeon[]", "kAurora", "kEmber", "kSoft[]", "kSoftDay[]"].map(table);
  for (const name of NAMES) {
    const row = LAYERS[name].core;
    assert.deepEqual(stopsOf(true, "byLayer", name), day(row));
    assert.deepEqual(stopsOf(false, "neon", name), neon(row));
    assert.deepEqual(stopsOf(false, "aurora", name), aurora(0));
    assert.deepEqual(stopsOf(false, "ember", name), ember(0));
    assert.deepEqual(stopsOf(false, "soft", name), soft(row));
    if (row < 2) assert.deepEqual(stopsOf(true, "soft", name), softDay(row));
  }
});

test("the page's first look is the one it has always had, object and all", () => {
  for (const name of NAMES) assert.equal(colored(LOOKS[DEFAULTS.theme].isDay, DEFAULTS.palette, LAYERS[name]), LAYERS[name]);
  assert.ok(isPlain(DEFAULTS, false) && !isPlain(DEFAULTS, true) && isPlain({ ...DEFAULTS, palette: "neon", borderWidth: 0 }, false));
  for (const other of [{ theme: "dusk" }, { theme: "day" }, { globe: "dark" }, { globe: "outlines" }]) assert.ok(!isPlain({ ...DEFAULTS, ...other }, false));
});

test("every color is the core's own", { skip: isBuilt ? false : "web/core is not built with _salt_color and _salt_scale_position" }, () => {
  const at = core._malloc(24), floats = () => new DataView(core.HEAPU8.buffer);
  let most = 0;
  LOOKS_AND_PALETTES.forEach(([isDay, palette]) => {
    // A struct goes by its address: the look, then the palette.
    floats().setInt32(at, +isDay, true);
    floats().setInt32(at + 4, Object.keys(PALETTES).indexOf(palette), true);
    for (const name of NAMES) {
      const { core: layer, scale, bottom, top } = LAYERS[name], stops = stopsOf(isDay, palette, name);
      for (let k = 0; k < RAMP_SIZE; ++k) {
        const t = k / (RAMP_SIZE - 1), value = scale === 2 ? bottom * (top / bottom) ** t : bottom + (top - bottom) * (scale === 1 ? t : t * t);
        const position = core._salt_scale_position(layer, value);
        assert.ok(Math.abs(position - t) < 2e-6, `${name}: ${position} is not ${t}`);
        core._salt_color(at, layer, value, at + 8);
        const mine = colorAt(stops, position);
        for (let c = 0; c < 4; ++c) most = Math.max(most, Math.abs(mine[c] - floats().getFloat32(at + 8 + c * 4, true)));
      }
    }
  });
  core._free(at);
  assert.ok(most < 1e-6, `off by ${most}`);
});

test("the ramp on the graphics processor is that curve in linear light", () => {
  for (const [isDay, palette] of LOOKS_AND_PALETTES) for (const name of NAMES) {
    const layer = colored(isDay, palette, LAYERS[name]), made = ramp(layer);
    for (let k = 0; k < RAMP_SIZE; ++k) {
      colorAt(layer.stops, k / (RAMP_SIZE - 1)).forEach((v, c) => assert.equal(made[k * 4 + c], Math.fround(c < 3 ? toLinear(v) : v)));
    }
  }
});

test("every scale rises in strength: lighter on the dark globe, darker on the pale one, and never fully opaque", () => {
  for (const [isDay, palette] of LOOKS_AND_PALETTES) {
    const sea = light(isDay ? LOOKS.day.ocean : [0.017, 0.055, 0.107]);
    for (const name of NAMES) {
      const { stops, beyond } = colored(isDay, palette, LAYERS[name]);
      let last = -1;
      for (let i = 0; i <= 100; ++i) {
        const c = colorAt(stops, i / 100), away = (light(c) * c[3] + sea * (1 - c[3]) - sea) * (isDay ? -1 : 1);
        assert.ok(away > last && c[3] < 0.95, `${isDay} ${palette} ${name} at ${i}`);
        last = away;
      }
      // Past the end it goes on the same way.
      assert.ok((light(beyond.map(toSRGB)) - light(stops[5])) * (isDay ? -1 : 1) > 0, `${isDay} ${palette} ${name}`);
    }
  }
});

test("names, views and page colors are those of Theme.swift", () => {
  const swift = source("SeaSaltBackground/Theme.swift"), has = (line) => assert.ok(swift.includes(line), line);
  const part = (kind) => swift.slice(swift.indexOf(`enum ${kind}:`), swift.indexOf("\n}\n", swift.indexOf(`enum ${kind}:`)));
  const cases = (kind) => part(kind).match(/case ([^\n:]+)\n/)[1].split(", ");
  for (const [kind, names] of [["Palette", PALETTES], ["Globe", GLOBES], ["Tilt", TILTS], ["ThemeChoice", THEMES]]) {
    assert.deepEqual(cases(kind).map((one) => (one === "mac" ? "device" : one)), Object.keys(names));
    for (const [one, { name, latitude } ] of Object.entries(names).map(([one, x]) => [one, x.name ? x : { name: x }])) {
      if (one !== "device") assert.ok(part(kind).includes(`case .${one}: "${name}"`), `${kind} ${one}`);
      if (latitude !== undefined) assert.ok(part(kind).includes(`case .${one}: ${latitude}\n`), one);
    }
  }
  const numbers = (text) => [...text.matchAll(/(?<![\w.])-?\d+(?:\.\d+)?/g)].map((m) => +m[0]);
  const line = (start) => swift.slice(swift.indexOf(start), swift.indexOf("\n", swift.indexOf(start)));
  for (const name of ["night", "dusk", "day"]) assert.deepEqual(numbers(part("Theme").match(new RegExp(`case \\.${name}: (\\(.*\\))`))[1]), LOOKS[name].page);
  const { day, night } = LOOKS;
  const two = (from) => numbers(swift.slice(swift.indexOf(from)).split("\n").find((l) => l.includes("self == .day ?")));
  assert.deepEqual(two("func ink("), [...day.ink, day.stronger, 1, ...night.ink]);
  assert.deepEqual(two("func rule("), [...day.rule, ...night.rule]);
  assert.deepEqual(two("var home:"), [...day.home, 1, ...night.home, 1]);
  assert.deepEqual(numbers(line("var ocean:")), [...day.ocean, ...night.ocean]);
  has(`"${day.more}" : "${night.more}"`);
  has('case .lights: "City Lights (Night and Dusk only)"');
  has('case .dark: "Plain Land"');
  has("var theme = Theme.night, palette = Palette.byLayer, globe = Globe.lights, tilt = Tilt.south");
});

test("the light of ground, air and borders is the renderer's", () => {
  const shaders = source("SaltCore/Shaders.hpp"), renderer = source("SaltCore/Renderer.cpp"), { day, night } = LOOKS;
  const three = (c) => `float3(${c.map((v) => v.toFixed(4).replace(/0{1,2}$/, "")).join(", ")})`;
  const has = (text, line) => assert.ok(text.replace(/(\d\.\d{2}\d*?)0*(?=[,)f])/g, "$1").includes(line.replace(/(\d\.\d{2}\d*?)0*(?=[,)f])/g, "$1")), line);
  for (const { sea, land } of [day, night]) has(shaders, `mix(${three(sea)}, kIsDrawn ? ${three(land.outlines)} : ${three(land.dark)}, smoothstep(0.35, 0.65, ground))`);
  has(shaders, `float3 air = ${three(night.air)}`);
  has(shaders, `mix(float3(u.page), ${three(day.air)}, 0.55`);
  for (const { border } of [day, night]) has(renderer, `f.borderWidth, 0, {${border.map((v) => `${v.toFixed(2)}f`).join(", ")}}}`);
  assert.deepEqual(ground({ theme: "day", globe: "lights" }).land, day.land.dark);
  assert.deepEqual(ground({ theme: "night", globe: "outlines" }).page, [0, 0, 0]);
});

test("what is chosen becomes a look, and words on the glass can be read in every theme", () => {
  const look = (words) => {
    const options = new Options({ address: `http://localhost/?${words}`, storage: () => null });
    options.declare(OPTIONS);
    return chosen(options);
  };
  assert.deepEqual(look(""), DEFAULTS);
  assert.deepEqual(look("theme=day&colors=neon&globe=outlines&borders=0&daylight=now"), { theme: "day", palette: "neon", globe: "outlines", borderWidth: 0, hasSun: true });
  assert.deepEqual(look("theme=noon&colors=&globe=x"), DEFAULTS);
  for (const { isDay, ink, glass: { tint, ceiling } } of Object.values(LOOKS)) {
    // The arithmetic of glass.wgsl for the darkest and the lightest that can be behind it.
    const words = light(isDay ? ink : [0.97, 0.985, 1]), [low, high] = [0, 1].map((c) => light([0, 1, 2].map((k) => toSRGB((c / (1 + c / ceiling)) * (1 - tint[3]) + tint[k] * tint[3]))));
    for (const behind of [low, high]) assert.ok((Math.max(words, behind) + 0.05) / (Math.min(words, behind) + 0.05) >= 4.5);
  }
});

test("which view shows a city, and what a choice means", () => {
  // The cases of PlacesTests.theViewShowsHome.
  assert.deepEqual([tiltShowing("south", 40.69), tiltShowing("north", 40.69), tiltShowing("south", -33.9)], ["north", "north", "south"]);
  for (let latitude = -90; latitude <= 90; latitude += 5) for (const tilt of Object.keys(TILTS)) assert.ok(Math.abs(TILTS[tiltShowing(tilt, latitude)].latitude - latitude) <= 35);
  assert.deepEqual([themeOf("device", true), themeOf("device", false), themeOf("dusk", true)], ["day", "night", "dusk"]);
  assert.ok(showsLights(DEFAULTS) && !showsLights({ theme: "day", globe: "lights" }) && !showsLights({ theme: "night", globe: "dark" }));
  assert.equal(rim("day"), css(LOOKS.day.page, 0.8));
  assert.equal(globeName("lights", "day"), "City Lights (Night and Dusk only)");
  assert.equal(globeName("dark", "dusk"), "Dark Land");
  assert.equal(css([0, 0.5, 1]), "rgb(0 127.5 255 / 1)");
  assert.equal(ink("day", 0.5), css(LOOKS.day.ink, 0.58));
  assert.equal(ink("day", 1), css(LOOKS.day.ink));
  assert.equal(rule("night", 0.3), css(LOOKS.night.rule, 0.3));
  assert.equal(swatch(false, "byLayer", "salt").length, 9);
});

test("the color that index.html opens with is the theme's", () => {
  const html = readFileSync(new URL("../../index.html", import.meta.url), "utf8");
  for (const theme of ["dusk", "day"]) {
    const { page, ink, isDay } = LOOKS[theme], words = [isDay ? "light" : "dark", css(page), ink.map((c) => Math.round(c * 255)).join(" ")];
    assert.ok(html.includes(`${theme}: ${JSON.stringify(words).replaceAll(",", ", ")}`), theme);
  }
});
