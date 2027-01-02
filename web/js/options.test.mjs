// node --test web/js. Synthetic values only.
import assert from "node:assert/strict";
import { test } from "node:test";
import { Options } from "./options.js";

const store = (kept) => {
  const items = new Map(kept ? [["geos.v1", typeof kept === "string" ? kept : JSON.stringify(kept)]] : []);
  return { getItem: (key) => items.get(key) ?? null, setItem: (key, value) => void items.set(key, value), read: () => JSON.parse(items.get("geos.v1") ?? "{}") };
};
const isPlace = (place) => Number.isFinite(place?.latitude) && Number.isFinite(place?.longitude);
function make(search = "", kept, page) {
  const storage = store(kept), options = new Options({ address: `https://example.org/globe/${search}#x`, storage: () => storage, page });
  options.declare([
    { id: "layer", kind: "one", group: "Subject and Layers", values: ["salt", "dust", "rain"], default: "salt", isShared: true },
    { id: "days", kind: "one", group: "Playback", values: [{ value: 3, name: "3 days" }, { value: 10, name: "10 days" }, { value: 30, name: "30 days" }], default: 3 },
    { id: "names", kind: "switch", group: "On the Globe", default: true },
    { id: "home", kind: "data", group: "On the Globe", accepts: isPlace, default: null },
    { id: "pause", kind: "action", group: "Playback" },
  ]);
  return { options, storage };
}

test("the address comes first, then what is kept, then the default", () => {
  assert.equal(make().options.get("layer"), "salt");
  assert.equal(make("", { layer: "dust" }).options.get("layer"), "dust");
  assert.equal(make("?layer=rain", { layer: "dust" }).options.get("layer"), "rain");
  assert.deepEqual([make("?days=30").options.get("days"), make("?names=0").options.get("names"), make("?names=on", { names: false }).options.get("names")], [30, false, true]);
});

test("an unknown value falls to the default, and an option that is not there or has no value is undefined", () => {
  assert.equal(make("?layer=lava", { layer: "dust" }).options.get("layer"), "salt");
  assert.equal(make("?names=perhaps").options.get("names"), true);
  for (const kept of [{ layer: "lava", days: "3", names: 1, home: { latitude: "x" } }, "not JSON", "[1]", "null"]) {
    const { options } = make("", kept);
    assert.deepEqual(["layer", "days", "names", "home"].map((id) => options.get(id)), ["salt", 3, true, null]);
  }
  const { options } = make();
  assert.deepEqual([options.get("nothing"), options.get("pause"), options.set("layer", "lava"), options.set("nothing", 1)], [undefined, undefined, false, false]);
  assert.equal(options.get("constructor"), undefined);
});

test("the days lent to the tour go back to those chosen, unless others were chosen since", () => {
  for (const chosen of [3, 10, 30]) {
    const { options, storage } = make("", { days: chosen }), giveBack = options.lend("days", 30);
    assert.equal(options.get("days"), 30);
    giveBack();
    assert.equal(options.get("days"), chosen);
    assert.equal(make(new URL(options.link()).search).options.get("days"), chosen);
    assert.deepEqual(storage.read(), { days: chosen });
  }
  const { options } = make("?days=3"), giveBack = options.lend("days", 30);
  options.set("days", 10);
  giveBack();
  assert.equal(options.get("days"), 10);
});

test("only what a person chooses is kept, and what the address says is not", () => {
  const { options, storage } = make("?layer=rain", { other: 7 });
  options.get("layer");
  options.set("names", false);
  assert.deepEqual(storage.read(), { other: 7, names: false });
  options.set("days", 30, false);   // the tour's
  assert.equal(options.get("days"), 30);
  assert.deepEqual(storage.read(), { other: 7, names: false });
  options.set("layer", "rain");   // the same, but now chosen
  assert.deepEqual(storage.read(), { other: 7, names: false, layer: "rain" });
  options.set("layer", "dust");
  assert.equal(options.get("layer"), "dust");
  options.reset(["layer", "names"]);
  assert.deepEqual([options.get("layer"), options.get("names"), storage.read()], ["salt", true, { other: 7 }]);
});

test("those who listen hear of changes only, and can stop", () => {
  const { options } = make(), heard = [], stop = options.on("layer", (value, id) => heard.push(`${id} ${value}`));
  options.on("*", (value, id) => heard.push(`* ${id}`));
  options.set("layer", "salt");
  options.set("layer", "dust");
  stop();
  options.set("layer", "rain");
  options.reset(["layer"]);
  assert.deepEqual(heard, ["layer dust", "* layer", "* layer", "* layer"]);
});

test("storage that throws does not break the page", () => {
  const no = () => { throw new Error("SecurityError"); };
  for (const storage of [no, () => ({ getItem: no, setItem: no }), () => undefined, () => ({ getItem: () => null, setItem: no })]) {
    const options = new Options({ storage });
    options.declare([{ id: "names", kind: "switch", default: true }]);
    assert.equal(options.get("names"), true);
    assert.equal(options.set("names", false), true);
    assert.equal(options.get("names"), false);
    options.reset(["names"]);
    assert.equal(options.get("names"), true);
  }
});

test("an address to share holds what differs, and never the home", () => {
  const { options } = make("?utm=1&home=40,-111", { home: { latitude: 40.5, longitude: -111.5 } });
  assert.deepEqual(options.get("home"), { latitude: 40.5, longitude: -111.5 });
  assert.equal(options.link(), "https://example.org/globe/?layer=salt");
  options.set("home", { latitude: 1, longitude: 2 });
  options.set("names", false);
  options.set("days", 30);
  const link = options.link({ at: "20261230_2230" });
  assert.equal(link, "https://example.org/globe/?layer=salt&days=30&names=0&at=20261230_2230");
  const again = make(new URL(link).search).options;
  assert.deepEqual([again.get("days"), again.get("names")], [30, false]);
});

test("values and their names may depend on the page, and two options cannot have one name", () => {
  const page = { names: [] }, options = new Options({ address: "https://example.org/?layer=dust", storage: store, page });
  const layer = { id: "layer", kind: "one", values: (page) => page.names.map((value) => ({ value, name: (page) => `${value} of ${page.names.length}` })), default: (page) => page.names[0] };
  options.declare([layer]);
  page.names = ["salt", "dust"];
  assert.equal(options.get("layer"), "dust");
  assert.equal(options.values("layer")[1].name, "dust of 2");
  page.names = ["salt"];
  assert.equal(options.get("layer"), "salt");
  assert.throws(() => options.declare([layer]), /there already/);
  assert.throws(() => options.declare([{ id: "at", kind: "switch" }]), /there already/);
  assert.throws(() => options.declare([{ id: "x", kind: "slider" }]), /Not an option/);
});
