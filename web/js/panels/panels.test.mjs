// node --test web/js. The words and numbers are held against the app's own source. Synthetic fields only.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { LAYERS, RAMP_SIZE, ramp } from "../layers.js";
import { STEP } from "../fields.js";
import { FEATURES, about, parts } from "./about.js";
import panels from "./index.js";
import { COUNT, chart, dayLabel, heading, series, timeAt, timeline } from "./chart.js";
import { LEVEL, figures, here, mean, peak, place as where } from "./figures.js";
import { BAR, NIGHT, color, contrast, gradient, overOcean, position, textColor, ticks } from "./legend.js";
import { PANELS, ROWS, TEXT, GLOBE, place, seat } from "./place.js";
import { COMPUTED, HONESTY, MOTION, SOURCES_HEADING, METHOD_HEADING, WORDS, credit, details, lasting, method, note, sources } from "./words.js";

/** A width for where there is no page to measure on. A little more than Inter and the system's faces take. */
function estimate(text, size) {
  let ems = 0;
  for (const c of text) ems += /[iljtfrI.,:;'|()\s]/.test(c) ? 0.34 : /[mwMW—]/.test(c) ? 0.9 : /[A-Z0-9+×]/.test(c) ? 0.68 : 0.57;
  return ems * size;
}
/** How many lines a text takes, broken between words. */
function lines(text, width, size) {
  let count = 1, line = "";
  for (const word of text.split(" ")) {
    const next = line ? `${line} ${word}` : word;
    if (line && estimate(next, size) > width) { ++count; line = word; } else line = next;
  }
  return count;
}
/** About what the page measures for each panel. */
function sizes(name, text = 1) {
  const LINE = 18, tall = (texts, width, size = 13) => texts.reduce((sum, one) => sum + lines(one, width, size), 0) * LINE, under = tall([note(name)], 224, 12);
  const all = {
    dataset: [240, LINE + 34 + 2 * LINE], details: [304, details(name).length * LINE], date: [224, 34 + 2 * LINE], legend: [224, LINE + 8 + BAR.height + 8 + under], flat: [304, LINE + 6 + 46 + LINE],
    numbers: [224, 3 * LINE + 2 * 44 + 30 + 24], chart: [304, LINE + 6 + 72], timeline: [304, 16 + LINE], method: [224, tall(["H", ...method(name)], 224)],
    sources: [304, tall(["S", ...sources(), "Newest field: 31 Dec 2026  21:00–24:00 UTC"], 304)], credit: [490, 4 * 17],
  };
  return Object.fromEntries(Object.entries(all).map(([panel, [width, height]]) => [panel, { width: width * text, height: height * text }]));
}

const near = (a, b, by = 1e-6) => assert.ok(Math.abs(a - b) <= by, `${a} is not ${b}`);
const swift = (file) => readFileSync(new URL(`../../../Sources/${file}`, import.meta.url), "utf8");
const app = (file) => swift(`SeaSaltBackground/${file}.swift`), species = app("Species"), NAMES = Object.keys(LAYERS);
const cases = { "sulfate-nitrate": "sulfateNitrate", "all-aerosols": "allAerosols" };

/** What a switch of Species.swift gives for each of the seven layers. */
function choices(start) {
  const from = species.indexOf(start), body = species.slice(from, species.indexOf("\n    }\n", from));
  assert.ok(from >= 0, start);
  return Object.fromEntries(NAMES.map((name) => {
    const line = body.split("\n").find((l) => l.trim().startsWith("case ") && l.slice(0, l.indexOf(":")).split(/[\s,]+/).includes(`.${cases[name] ?? name}`)) ?? body.split("\n").find((l) => l.trim().startsWith("default:"));
    return [name, line.slice(line.indexOf(":") + 1).trim()];
  }));
}

test("the words of each layer are those of the app's source", () => {
  const plain = choices("var plain: String {"), observed = choices("private var observed: String {"), collection = choices("var collection: String {"), marks = choices("var ticks: [Float] {"), legend = choices("var legend: (");
  const name = choices("var name: String {");
  for (const layer of NAMES) {
    assert.deepEqual([LAYERS[layer].name, WORDS[layer].plain, WORDS[layer].observed, WORDS[layer].collection].map((s) => JSON.stringify(s)), [name[layer], plain[layer], observed[layer], collection[layer]]);
    assert.deepEqual(WORDS[layer].ticks, JSON.parse(marks[layer]), layer);
    assert.ok(legend[layer].startsWith(`("${LAYERS[layer].unit}", "`), legend[layer]);
    assert.equal(legend[layer].includes("Clear below"), note(layer).includes("clear below"));
  }
  assert.deepEqual(NAMES.map((layer) => note(layer)).slice(0, 3), ["Brighter means more", "Brighter means more", "Brighter means more, clear below 15"]);
  assert.equal(note("rain", true), "Darker means more, clear below 0.03");
  assert.ok(app("Theme").includes('"Darker means more" : "Brighter means more"'));
  assert.ok(species.includes("var accent: Float { isRain ? 0.55 : 0.85 }") && NAMES.every((layer) => WORDS[layer].accent === (layer === "rain" ? 0.55 : 0.85)));
  // The app is a page here, and it did not work out the numbers itself.
  const here = (words) => words.replace("This app", "This page");
  for (const words of [HONESTY, here(MOTION)]) assert.ok(species.includes(`"${words.replace("This page", "This app")}"`), words);
  assert.equal(COMPUTED.replace("this project", "this app"), /computed = "([^"]+)"/.exec(species)[1]);
  assert.deepEqual(method("all-aerosols"), ["Observations correct this total", MOTION, COMPUTED]);
  assert.deepEqual([lasting(true), lasting(false)], [[MOTION, COMPUTED], [MOTION]]);
  for (const words of [METHOD_HEADING, SOURCES_HEADING]) assert.ok((app("PanelsLayer") + app("LabelsLayer")).includes(`"${words}"`));
});

test("the credits are the app's, and the page keeps its own for where the data comes from", () => {
  const [lines, short] = [/\(\["(GEOS-FP: [^"]+)", "([^"]+)"\], "([^"]+)"\)/.exec(species)].map((m) => [`${m[1]} ${m[2]}`, m[3]])[0];
  const [lit, dark] = /"(Lights: [^"]+)" : "([^"]+)"/.exec(app("LabelsLayer")).slice(1);
  assert.deepEqual(sources(), [lines, "Data: NASA Center for Climate Simulation", lit, "This page is not made or endorsed by NASA"]);
  assert.equal(sources(false)[2], dark);
  assert.equal(credit(), [short, ...lit.split(". ")].join(" · "));
  assert.equal(credit(false), `${short} · ${dark}`);
  assert.ok(app("LabelsLayer").includes('"This app is not made or endorsed by NASA"'));
});

test("Dataset Details", () => {
  assert.deepEqual(details("carbon"), [["Collection", "tavg3_2d_aer_Nx, 240 fields"], ["Variable", "OCEXTTAU+BCEXTTAU+BREXTTAU"], ["Wavelength", "550 nm"], ["Scale", "Square root, 0 to 1"],
    ["Grid", "0.3125° × 0.25°  (1152 × 721)"], ["Model", "GEOS-FP, 4D-EnVar, GOCART-2G"], ["Numbers", "Area-weighted"]]);
  assert.deepEqual(details("rain", 238).slice(0, 4), [["Collection", "tavg3_2d_smp_Nx, 238 fields"], ["Variable", "PRECTOT, total precipitation"], ["Weather", "Hybrid 4D-EnVar assimilation"], ["Scale", "Logarithmic, 0.03 to 30"]]);
  assert.deepEqual([details("vapor")[3][1], details("vapor")[5][1]], ["Linear, 15 to 70", "GEOS-FP, ~12.5 km"]);
  const body = species.slice(species.indexOf("static func details("), species.indexOf("private var observed")), core = swift("SaltCore/Layers.cpp");
  for (const name of NAMES) {
    const [codes, kind] = WORDS[name].variable.split(", ");
    assert.ok(core.includes(`{"${codes.toLowerCase().replaceAll("+", ",")}", `) && (!kind || body.includes(`"${kind}"`)), name);
    for (const [label, value] of details(name)) assert.ok(body.includes(`"${label}"`) && (["Collection", "Variable", "Scale"].includes(label) || body.includes(`"${value}"`)), `${name}: ${label}, ${value}`);
  }
  // From the app's vaporWordingIsNotAboutAerosols and theTwoWiderAerosolLayersSayWhatTheyAre.
  const all = (name) => [WORDS[name].plain, LAYERS[name].name, LAYERS[name].unit, note(name), ...details(name).flat(), ...method(name)].join(" ").toLowerCase();
  for (const word of ["aerosol", "optical", "550", "salt", "dust"]) assert.ok(!all("vapor").includes(word), word);
  for (const name of NAMES) assert.ok(!all(name).includes("pollution"));
});

test("no screen calls the model measured or observed", () => {
  for (const name of NAMES) {
    const said = [WORDS[name].plain, HONESTY, LAYERS[name].unit, note(name), ...details(name).flat(), ...method(name), ...sources(), credit()].join("\n").toLowerCase();
    assert.ok(!/measurement|measured|observed/.test(said.replace("not a measurement", "").replace("not observed", "")), name);
  }
});

test("ticks on the three scales, as in the app's tests", () => {
  const { salt, vapor, rain } = LAYERS;
  for (const name of NAMES) {
    const values = WORDS[name].ticks;
    assert.deepEqual([values[0], values.at(-1)], [LAYERS[name].bottom, LAYERS[name].top]);
    assert.deepEqual([position(LAYERS[name], values[0]), position(LAYERS[name], values.at(-1))], [0, 1]);
  }
  near(position(salt, 0.01), 0.2);
  assert.equal(position(salt, 3), 1);
  near(position(rain, 3) - position(rain, 0.3), position(rain, 30) - position(rain, 3));
  assert.deepEqual([position(rain, 0), position(rain, 200), position(vapor, 0)], [0, 1, 0]);
  // What salt_scale_position gives.
  const core = { salt: [0, 0.2, 0.316228, 0.447214, 0.632456, 0.774597, 1], vapor: [0, 0.272727, 0.454545, 0.636364, 0.818182, 1], rain: [0, 0.174293, 0.333333, 0.507626, 0.666667, 0.84096, 1] };
  for (const [name, places] of Object.entries(core)) places.forEach((at, i) => near(position(LAYERS[name], WORDS[name].ticks[i]), at));

  const upright = ticks(salt, WORDS.salt.ticks), flat = ticks(rain, WORDS.rain.ticks, { length: 342, isFlat: true });
  assert.deepEqual([upright[0], upright.at(-1)], [{ value: 0, words: "0", at: 150, middle: 145.5 }, { value: 0.25, words: "0.25+", at: 0, middle: 4.5 }]);
  near(upright[1].middle, 120);
  assert.deepEqual([flat[0].edge, flat[1].edge, flat.at(-1).edge, flat.at(-1).words, flat.at(-1).x], ["left", "center", "right", "30+", 342]);
  // No two touch, upright or on a phone 360 wide.
  for (const name of NAMES) {
    const all = ticks(LAYERS[name], WORDS[name].ticks);
    for (let i = 1; i < all.length; ++i) assert.ok(all[i - 1].middle - all[i].middle >= 11, `${name} ${all[i].words}`);
    const ends = ticks(LAYERS[name], WORDS[name].ticks, { length: 360 - 48, isFlat: true }).map(({ x, words, edge }) => {
      const width = estimate(words, 12), left = edge === "left" ? x : edge === "right" ? x - width : x - width / 2;
      return [left, left + width];
    });
    for (let i = 1; i < ends.length; ++i) assert.ok(ends[i][0] - ends[i - 1][1] >= 3, `${name} ${WORDS[name].ticks[i]}: ${ends[i][0] - ends[i - 1][1]}`);
  }
});

test("the colors of the bar are the app's, in linear light over its ocean", () => {
  const source = app("Theme");
  assert.deepEqual(NIGHT.ocean, JSON.parse(/var ocean: .*: (\[[^\]]+\]) \}/.exec(source)[1]));
  assert.ok(source.includes("srgbRed: 0.90, green: 0.95, blue: 1, alpha: alpha") && source.includes("case .night: (0, 0, 0)"));
  // From legendPicture's arithmetic with the app's own salt_color: the foot, 50 and 100 of 149 up, and the top.
  const core = {
    "salt": [[10, 13, 28], [5, 69, 148], [2, 170, 186], [184, 243, 223]],
    "dust": [[10, 13, 28], [133, 62, 18], [242, 165, 34], [249, 239, 184]],
    "vapor": [[10, 13, 28], [63, 18, 139], [129, 75, 226], [202, 222, 247]],
    "carbon": [[10, 13, 28], [160, 10, 66], [242, 83, 86], [249, 216, 182]],
    "sulfate-nitrate": [[10, 13, 28], [11, 167, 60], [154, 228, 23], [249, 249, 164]],
    "all-aerosols": [[10, 13, 28], [129, 51, 175], [242, 119, 116], [249, 231, 172]],
    "rain": [[10, 13, 28], [11, 66, 201], [33, 200, 242], [249, 241, 95]],
  };
  for (const name of NAMES) assert.deepEqual([0, 50, 100, 149].map((i) => overOcean(LAYERS[name], i / 149)), core[name], name);
  // The same curve as on the globe.
  const all = ramp(LAYERS.dust), linear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  for (const i of [0, 100, 333, RAMP_SIZE - 1]) color(LAYERS.dust, i / (RAMP_SIZE - 1)).forEach((c, k) => near(k < 3 ? linear(c) : c, all[i * 4 + k]));
  const css = gradient(LAYERS.salt);
  assert.ok(css.startsWith("linear-gradient(to top, rgb(10 13 28) 0%, ") && css.endsWith("rgb(184 243 223) 100%)") && gradient(LAYERS.salt, { isFlat: true }).startsWith("linear-gradient(to right, "));
  for (const name of NAMES) {
    const ink = textColor(LAYERS[name], WORDS[name].accent);
    assert.ok(contrast(ink, NIGHT.page) >= 4.5, name);
    assert.deepEqual(ink, color(LAYERS[name], WORDS[name].accent).slice(0, 3), name);   // all seven read well as they are
  }
  // One too dark to read is moved toward the ink, no farther than needed.
  const dim = textColor({ stops: Array(6).fill([0, 0, 0.4, 1]) }, 0.85);
  assert.ok(contrast(dim, NIGHT.page) >= 4.5 && contrast(dim, NIGHT.page) < 5.5);
});

test("numbers are rounded as the app rounds them", () => {
  assert.deepEqual([mean("salt", 0.03325121), mean("vapor", 25.471357), mean("rain", 0.12106933)], ["0.0333", "25.47", "0.121"]);
  assert.deepEqual([peak("salt", 0.58984375), peak("carbon", 4.0859375), peak("vapor", 81.6875), peak("rain", 128.5), peak("rain", 54.25)], ["0.590", "4.09", "81.7", "128", "54.2"]);
  // HomeValues' words for one place.
  assert.deepEqual([here("dust", 0), here("dust", 0.0004), here("rain", 0.004), here("rain", 1.234), here("rain", 12.34), here("vapor", 0.0001)], ["0.000", "<0.001", "<0.01", "1.23", "12.3", "0.0"]);
  assert.equal(where(-5.25, 120), "5.2° S, 120.0° E");
  const field = { mean: 0.12106933, max: 57.65625, maxLatitude: -5.25, maxLongitude: 120, shareAbove: 0.020301763 };
  assert.deepEqual(figures("rain", field), [{ label: "Global mean, mm/h", value: "0.121" }, { label: "Share of globe above 1 mm/h", value: "2.0%" }, { label: "Maximum at 5.2° S, 120.0° E", value: "57.7" }]);
  for (const entry of [undefined, { ...field, max: null }]) for (const name of NAMES) assert.deepEqual(figures(name, entry).map(({ value }) => value), ["—", "—", "—"]);
  const level = choices("var shareLevel: Float {"), unit = choices("var shareUnit: String {");
  for (const name of NAMES) assert.ok(+level[name] === LEVEL(name) && figures(name)[1].label.endsWith(` ${level[name]}${JSON.parse(unit[name])}`), name);
});

const NEWEST = Date.UTC(2026, 11, 31, 22, 30), name = (time) => new Date(time).toISOString().replace(/^(\d+)-(\d+)-(\d+)T(\d+):(\d+).*/, "$1$2$3_$4$5");
/** An index whose field i of the 240 has the value of(i), or is missing. */
const made = (of) => Array.from({ length: COUNT }, (_, i) => ({ time: name(NEWEST - (COUNT - 1 - i) * STEP), mean: of(i) })).filter((field) => field.mean !== undefined);

test("the chart spans 30 days and never draws across a gap", () => {
  const days = series(made((i) => (i > 9 && i < 20 && i !== 15 ? undefined : i))), size = { width: 239, height: 64 };
  assert.deepEqual([days.newest, days.oldest, days.values.length], [NEWEST, NEWEST - 239 * STEP, 240]);
  const { path, low, high, known, marker, playing } = chart(days, { ...size, time: NEWEST, slots: [{ time: NEWEST - 23 * STEP }, { time: NEWEST }] });
  const moves = path.split("M").slice(1).map((run) => run.split("L").map((point) => +point.split(" ")[0]));
  assert.deepEqual(moves.map((run) => [run[0], run.at(-1)]), [[0, 9], [15, 15], [20, 239]]);   // the field alone is a dot
  assert.ok(moves.flat().every((x) => x <= 9 || x === 15 || x >= 20));
  assert.deepEqual([low, high, known, marker, playing], [0, 239, 231, { x: 239, y: 2 }, { x: 216, width: 23 }]);
  assert.ok(path.startsWith("M0 62L0 62"));
  assert.equal(chart(days, { ...size, time: days.oldest + 12 * STEP }).marker, null);
  assert.equal(chart(days, { ...size, time: days.oldest + 0.5 * STEP }).marker, null);
  // One value all along is a line in the middle, and no field is no line.
  assert.equal(chart(series(made(() => 1)), { ...size, time: NEWEST }).marker.y, 32);
  assert.deepEqual([chart(series([]), size).path, chart(series([]), size).marker], ["", null]);
  // A list that starts late keeps its place on the 30 days, and what is older, off the grid or no number is not drawn.
  const late = series([...made((i) => (i < 200 ? undefined : 1)), { time: name(NEWEST - 300 * STEP), mean: 9 }, { time: name(NEWEST - STEP / 2), mean: 9 }, { time: name(NEWEST - 200 * STEP), mean: null }]);
  assert.deepEqual([late.values.findIndex((v) => v !== null), late.values.filter((v) => v !== null).length], [200, 40]);
});

test("the heading of the chart", () => {
  const whole = { low: 0.0312, high: 0.0361, known: 240 }, measure = (text) => text.length * 7;
  assert.deepEqual(heading("salt", whole), { title: "GLOBAL MEAN, 30 DAYS", range: "0.0312 to 0.0361" });
  assert.deepEqual(heading("salt", { ...whole, known: 238, high: 0.03121 }), { title: "GLOBAL MEAN, 238 FIELDS", range: "0.0312" });
  assert.deepEqual(heading("rain", { known: 0 }), { title: "GLOBAL MEAN, 0 FIELDS", range: "" });
  assert.deepEqual(heading("vapor", { low: 3.21, high: 12.5, known: 240 }, { home: "Ogden" }), { title: "OGDEN, 30 DAYS", range: "3.2 to 12.5 kg/m²" });
  const cut = heading("vapor", { low: 3.21, high: 12.5, known: 240 }, { home: "A very long name, of a city", width: 304, measure });
  assert.ok(/^A VERY.*[^ ,]…, 30 DAYS$/.test(cut.title) && measure(cut.title) + 12 + measure(cut.range) <= 304, cut.title);
});

test("the timeline stands under the chart's days", () => {
  const days = series(made((i) => i)), slots = Array.from({ length: 24 }, (_, i) => ({ time: NEWEST - (23 - i) * STEP }));
  assert.equal(dayLabel(NEWEST), "31 Dec");
  const at = timeline(days, { width: 478, slots, time: NEWEST - 12.5 * STEP });
  assert.deepEqual(at, { first: "2 Dec", last: "31 Dec", playing: { x: 432, width: 46 }, knob: 453, fill: { x: 432, width: 21 } });
  assert.equal(chart(days, { width: 478, height: 64, time: NEWEST - 12 * STEP }).marker.x, 454);
  assert.deepEqual([timeline(days, { width: 478, slots: [], time: NaN }).knob, timeline(days, { width: 478, slots, time: NaN }).fill], [null, null]);
  assert.deepEqual([timeAt(days, 0, 478, slots), timeAt(days, 454.4, 478, slots), timeAt(days, 999, 478, slots)], [slots[0].time, NEWEST - 12 * STEP, NEWEST]);
});

/** Where the page puts the globe when no words are in its way. */
const disc = (width, height) => ({ radius: Math.min(width - 28, height - 132) / 2, x: width / 2, y: 48 + (height - 132) / 2 });
const controls = (width, height) => [{ x: width - 24 - 260, y: height - 20 - 34, width: 260, height: 34 }];

test("every panel stands beside the globe at 1440 and 2560 wide", () => {
  for (const layer of NAMES) {
    const all = [...Object.keys(PANELS).filter((panel) => panel !== "details")];
    for (const [width, height] of [[1440, 900], [2560, 1440]]) {
      const { boxes, sheet, isFlat } = place({ width, height }, disc(width, height), sizes(layer), { taken: controls(width, height) });
      assert.deepEqual([Object.keys(boxes).sort(), sheet, isFlat], [all.toSorted(), [], false], `${layer} ${width}`);
      // The left ones start at one edge, and the right ones end at the other.
      for (const panel of ["dataset", "legend", "method", "sources"]) assert.equal(boxes[panel].x, 24);
      for (const panel of ["date", "numbers", "chart", "timeline"]) assert.equal(boxes[panel].x + boxes[panel].width, width - 24);
      // The chart and its timeline are one pane.
      assert.equal(boxes.timeline.y - boxes.chart.y - boxes.chart.height, 12);
      assert.ok(boxes.method.y + boxes.method.height < boxes.sources.y);
    }
  }
});

test("on any screen no panel is on the globe, on another or off the screen, none is lost, and the credit is always there", () => {
  for (const [width, height] of [[720, 480], [844, 390], [768, 1024], [1024, 768], [1280, 720], [1280, 800], [1440, 900], [1512, 982], [1920, 1080], [2560, 1440], [3440, 1440], [1080, 1920], [1440, 2560]]) {
    const at = disc(width, height), taken = controls(width, height);
    for (const text of Object.values(TEXT)) for (const swapped of [[], ["top"], ["middle"], ["bottom"], Object.keys(ROWS)]) for (const hidden of [["details"], [], ["legend", "date"], ["sources"], Object.keys(PANELS)]) {
      const { boxes, sheet } = place({ width, height }, at, sizes("carbon", text), { swapped, hidden, taken }), all = Object.entries(boxes), what = `${width} by ${height}, ${text}, ${swapped}, without ${hidden}`;
      assert.equal(!!boxes.credit, !boxes.sources, what);
      for (const [panel, box] of all.filter(([panel]) => panel !== "credit")) {
        assert.ok(box.x >= 0 && box.y >= 0 && box.x + box.width <= width && box.y + box.height <= height, `${what}: ${panel}`);
        const x = Math.min(Math.max(at.x, box.x), box.x + box.width), y = Math.min(Math.max(at.y, box.y), box.y + box.height);
        assert.ok(Math.hypot(x - at.x, y - at.y) >= at.radius + 12, `${what}: ${panel} on the globe`);
        for (const [other, b] of [...all.filter(([o]) => o !== panel), ...taken.map((b) => ["controls", b])]) assert.ok(box.x >= b.x + b.width || b.x >= box.x + box.width || box.y >= b.y + b.height || b.y >= box.y + box.height, `${what}: ${panel} on ${other}`);
      }
      assert.deepEqual([...Object.keys(boxes).filter((panel) => panel !== "credit"), ...sheet].toSorted(), Object.keys(PANELS).filter((panel) => !hidden.includes(panel)).toSorted(), what);
    }
  }
  // Each row changes sides alone.
  const swap = place({ width: 1440, height: 900 }, disc(1440, 900), sizes("salt"), { swapped: ["middle"] }).boxes;
  assert.ok(swap.legend.x > 720 && swap.numbers.x === 24 && swap.dataset.x === 24);
  // Without room beside the globe the colors lie flat in the corner, as on the Mac, and the numbers stand under the date.
  const tall = place({ width: 1080, height: 1920 }, disc(1080, 1920), sizes("salt"));
  assert.ok(tall.isFlat && tall.boxes.numbers.y === tall.boxes.date.y + tall.boxes.date.height + 24);
  // On a low window, where the globe is at the right, the date stands under the dataset and is never lost.
  const low = place({ width: 720, height: 480 }, { x: 550, y: 168, radius: 152 }, sizes("dust"), { taken: [{ x: 282, y: 426, width: 414, height: 34 }] });
  assert.ok(low.boxes.date.x === 24 && low.boxes.date.y > low.boxes.dataset.y + low.boxes.dataset.height && low.isFlat && low.boxes.legend, JSON.stringify(low));
  // The timeline is there too, as wide as what the controls leave.
  assert.deepEqual(low.boxes.timeline, { x: 24, y: 426, width: 246, height: 34 });
});

test("the tour's panel stands between the panels, and says where it cannot", () => {
  for (const [width, height] of [[1440, 900], [1920, 1080], [2560, 1440]]) {
    const { boxes } = place({ width, height }, disc(width, height), sizes("dust"), { taken: controls(width, height) }), at = seat({ width, height }, [...Object.values(boxes), ...controls(width, height)]);
    assert.ok(at.width >= 360 && at.width <= 560, `${width}`);
    for (const box of [...Object.values(boxes), ...controls(width, height)]) assert.ok(at.x >= box.x + box.width || at.x + at.width <= box.x || box.y + box.height <= at.bottom - 190, `${width}: ${JSON.stringify([at, box])}`);
  }
  assert.equal(seat({ width: 720, height: 480 }, [{ x: 24, y: 310, width: 490, height: 104 }, { x: 282, y: 426, width: 414, height: 34 }]), null);
});

test("what can be chosen: each panel, the sides, the sizes and the way back", () => {
  const ids = panels.options.map(({ id }) => id), option = (id) => panels.options.find((one) => one.id === id);
  for (const panel of Object.keys(PANELS)) assert.ok(ids.includes(`panel-${panel}`) && option(`panel-${panel}`).default === (panel !== "details"));
  for (const row of Object.keys(ROWS)) assert.equal(option(`swap-${row}`).default, false);
  assert.deepEqual([option("text-size").values.map(({ value }) => value), option("globe-size").values.map(({ value }) => value)], [Object.keys(TEXT), Object.keys(GLOBE)]);
  const chosen = new Map([["globe-size", "small"]]), fake = { options: { get: (id) => (chosen.has(id) ? chosen.get(id) : option(id).default), default: (id) => option(id).default, reset: (all) => all.forEach((id) => chosen.delete(id)) } };
  assert.deepEqual(panels.place(fake, { radius: 100, x: 1, y: 2 }), { radius: 70, x: 1, y: 2 });
  assert.equal(option("put-back").enabled(fake), true);
  option("put-back").run(fake);
  assert.deepEqual([option("put-back").enabled(fake), panels.place(fake, { radius: 100, x: 1, y: 2 }).radius], [false, 100]);
  // The home's line is offered only where a part of the page has one, and the address never tells of it.
  assert.ok(option("chart-line").isHidden({}) && !option("chart-line").isHidden({ homeSeries: { name: "A", fields: [] } }) && option("chart-line").isPrivate);
  // As in the app, the chart shows the home as soon as there is one.
  assert.deepEqual([{}, { homeSeries: { name: "A", fields: [] } }].map((page) => option("chart-line").default(page)), ["global", "home"]);
});

test("the names of panels, rows and sizes are the app's", () => {
  const source = app("Arrangement");
  for (const words of [...Object.values(PANELS), ...Object.values(ROWS)]) assert.ok(source.includes(`: "${words}"`), words);
  for (const [sizes, start] of [[TEXT, "enum TextSize"], [GLOBE, "enum GlobeSize"]]) assert.deepEqual(/factor: CGFloat \{ self == \.small \? ([\d.]+) : self == \.\w+ \? ([\d.]+) : ([\d.]+)/.exec(source.slice(source.indexOf(start))).slice(1).map(Number), Object.values(sizes));
  assert.ok(app("PanelsLayer").includes("width + 8 : start - 8") && app("Layout").includes("static let legend: ClosedRange<CGFloat> = 35...185") && BAR.height === 150 && BAR.beside === 8);
});

/** The sections of About.swift with both switches off, run as JavaScript: its strings differ only in how a value is put in. */
function appAbout() {
  const source = app("About"), from = source.indexOf("let all = [") + 10, text = source.slice(from, source.indexOf("\n        ]\n", from) + 11);
  let out = "", i = 0;
  const string = () => {
    out += "`";
    for (++i; text[i] !== '"'; ++i) {
      if (text[i] === "\\" && text[i + 1] === "(") { i += 2; out += "${"; code(")"); out += "}"; }
      else if (text[i] === "\\") out += text[++i];
      else out += text[i] === "`" || text[i] === "$" ? `\\${text[i]}` : text[i];
    }
    out += "`";
  };
  const code = (end) => {
    for (let depth = 0; i < text.length && !(depth === 0 && text[i] === end); ++i) {
      if (text[i] === '"') { string(); continue; }
      if (text[i] === "\\") { i += /^\\\.\w+/.exec(text.slice(i))[0].length; out += "0"; }   // a key path, only in what is left out
      depth += text[i] === "(" ? 1 : text[i] === ")" ? -1 : 0;
      out += text[i];
    }
  };
  code("");
  out = out.replace(/\((`[^`]*`), \[$/gm, "[$1, [").replace(/^( +)\]\),$/gm, "$1]],");
  const any = new Proxy(function () {}, { get: (_, key) => (key === Symbol.toPrimitive ? () => 0 : any), apply: () => any });
  const own = Object.fromEntries(NAMES.map((layer) => [cases[layer] ?? layer, { ...LAYERS[layer], shareLevel: LEVEL(layer), downloadBytes: 0 }]));
  const given = { isOn: false, hasUnchecked: false, only: () => "", unchecked: () => "", number: (v) => `${v}`, Float: (v) => v, Int: () => 0, Species: new Proxy(own, { get: (all, key) => (key === "sharedTop" ? 1 : all[key] ?? any) }),
    FieldWindow: { days: 30, count: COUNT }, LayerState: { size: () => "" }, FieldStore: any, NaturalEvent: { hurricane: 64, tail: 5, day: 1, cadence: 32400 }, Satellite: any, Spotlight: any, SatelliteFeed: any, SatelliteStore: any };
  return Function(...Object.keys(given), `return ${out}`)(...Object.values(given)).map(([heading, paragraphs]) => ({ heading, paragraphs: paragraphs.filter(Boolean) })).filter(({ paragraphs }) => paragraphs.length);
}
const sentences = (sections) => sections.flatMap(({ paragraphs }) => paragraphs).flatMap((paragraph) => paragraph.split(/(?<=[.)*])\s+(?=[A-Z[*])/));

test("About the Data is the app's, but for what differs in a browser", () => {
  const theirs = sentences(appAbout()), ours = sentences(about());
  // Each sentence here that is not in the app, by its first words. Any other one has drifted from it.
  const OWN = ["This is an independent page", "Dataset Details, under", "The scales end at", "This project computes", "The chart always covers", "Where there is no room for a panel", "The loop covers the newest 3", "The globe turns once in the time",
    "Each day, in UTC, the tour", "It stays where it is", "A first or last day", "This project works the places", "They are where the layer", "Between two times, the page", "Blending softens fine detail, so the page", "Where a field is missing, the nearest", "Past that the globe", "The loop starts again",
    "Names of storms and large", "Storms and Wildfires in the menu turns", "The page works out the sun", "The twilight band", "A place is found", "Neither is sent", "They show who holds", "The page reads fields", "Only the fields near", "If Reduce Motion is on in your", "It is the value for a cell", "Value at Home, under Your Cities", "[The source code",
    // In the app's newer text, which this folder may not hold yet.
    "Capitals and other cities", "Your home comes first", "Storms and fires have slanted", "A storm's mark", "Its body is filled", "In the same way a fire", "The beads behind", "The line joins", "It is thin and dashed", "A fire's flame", "Winds and areas"];
  const isOwn = (sentence) => OWN.some((start) => sentence.startsWith(start));
  assert.deepEqual(ours.filter((sentence) => !theirs.includes(sentence) && !isOwn(sentence)), []);
  assert.deepEqual(OWN.filter((start) => !ours.some((sentence) => sentence.startsWith(start))), []);
  // And each of the app's that is not here, because the page has no such thing or has its own sentence for it.
  const LEFT_OUT = ["This is an independent app", "Dataset Details, under", "The scales end at", "Shown together,", "Equal distance along", "On the shared scale", "This app computes", "Where the corners beside", "Without room beside the globe", "The loop covers the newest 30", "The globe turns once in 30",
    "Between two times, the app", "Blending softens fine detail, so the app", "Each layer fades out", "5-Day Forecast", "NASA says these forecasts", "The word Forecast", "The 30-day numbers leave", "The Events subject always", "The app works out the sun", "The twilight band", "The name you type", "A latitude and longitude",
    "They show who holds", "A layer is downloaded", "Each keeps about", "Compress Stored", "It is lossless", "Turned off, it leaves", "An older version", "If Reduce Motion is on in System", "It is the value for a cell", "Value at Home, in the city's submenu", "Turn the Globe", "Places you type", "Drawing: Apple", "[metal-cpp]",
    "Capitals and other cities", "Your home comes first", "Storms and fires have slanted", "A storm's mark", "Its body is filled", "In the same way a fire", "The beads behind", "The line joins", "It is thin and dashed", "A fire's flame", "Winds and areas"];
  assert.deepEqual(theirs.filter((sentence) => !ours.includes(sentence) && !LEFT_OUT.some((start) => sentence.startsWith(start))), []);
});

test("About the Data speaks only of what the page has", () => {
  const bare = about([]), text = bare.flatMap(({ paragraphs }) => paragraphs).join(" ");
  assert.ok(!/Day theme|Subject in|EONET|Home City|tour|Fast/.test(text), text);
  assert.ok(!bare.some(({ heading }) => ["The tour", "Events", "City names", "Over your home city"].includes(heading)));
  for (const feature of FEATURES) assert.notDeepEqual(about([feature]), bare, feature);
  const all = about().flatMap(({ heading, paragraphs }) => [heading, ...paragraphs]).join(" ");
  // The five sources that wait behind the app's switches, and what only a Mac can do.
  assert.ok(!/IMERG|GIBS|ozone|carbon monoxide|Satellite Situation|this app|The app|Apple|this Mac|forecast/i.test(all), all.match(/.{30}(IMERG|GIBS|ozone|carbon monoxide|this app|The app|Apple|this Mac|forecast).{20}/i)?.[0]);
  assert.ok(!/undefined|NaN|  /.test(all));
  assert.deepEqual(parts("**Dust.** See [it](https://nasa.gov/) now"), [{ text: "Dust.", isBold: true }, { text: " See " }, { text: "it", href: "https://nasa.gov/" }, { text: " now" }]);
  assert.deepEqual(parts("[bad](javascript:x) <b>"), [{ text: "[bad](javascript:x) <b>" }]);
});
