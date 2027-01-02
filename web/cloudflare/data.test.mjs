import { test } from "node:test";
import assert from "node:assert/strict";
import worker from "./data.js";

// A stand-in for the bucket with one field and one list.
const kept = { "data/v1/salt/20261202_1030.f16z": new Uint8Array([1, 2, 3]), "data/v1/salt/index.json": new TextEncoder().encode("{}") };
const FIELDS = {
  head: async (key) => (kept[key] ? { size: kept[key].length, httpEtag: '"a"' } : null),
  get: async (key) => (kept[key] ? { size: kept[key].length, httpEtag: '"a"', body: kept[key] } : null),
};
const ask = (path, settings = {}, method = "GET") => worker.fetch(new Request(`https://example.org/${path}`, { method }), { FIELDS, ...settings });
const PAGE = "https://pages.example";

test("only the bucket's own names are answered", async () => {
  assert.equal((await ask("data/v1/salt/20261202_1030.f16z")).status, 200);
  assert.equal((await ask("data/v1/salt/index.json")).status, 200);
  // Names the bucket never has are refused before it is asked.
  const none = { head: async () => assert.fail("the bucket was asked"), get: async () => assert.fail("the bucket was asked") };
  for (const path of ["data/v2/index.json", "data/v1/salt/notes.txt", "data/v1/salt/index.json.bak", "data/v1//index.json", "data/v1/SALT/index.json"]) {
    assert.equal((await worker.fetch(new Request(`https://example.org/${path}`), { FIELDS: none })).status, 404, path);
  }
  assert.equal((await ask("data/v1/salt/20261203_1030.f16z")).status, 404);
  assert.equal((await ask("anything-else")).status, 404);
  assert.equal((await ask("data/v1/salt/index.json", {}, "POST")).status, 405);
});

test("without a second address no browser elsewhere is told it may read", async () => {
  for (const path of ["data/v1/salt/20261202_1030.f16z", "data/v1/salt/index.json", "data/v1/salt/20261203_1030.f16z", "nothing"]) {
    assert.equal((await ask(path)).headers.get("Access-Control-Allow-Origin"), null, path);
  }
});

test("the one second address may read every answer, found or not, and no other address is named", async () => {
  for (const [path, method, status] of [
    ["data/v1/salt/20261202_1030.f16z", "GET", 200], ["data/v1/salt/index.json", "HEAD", 200],
    ["data/v1/salt/20261203_1030.f16z", "GET", 404], ["nothing", "GET", 404], ["data/v1/salt/index.json", "POST", 405],
  ]) {
    const reply = await ask(path, { PAGE }, method);
    assert.equal(reply.status, status, path);
    assert.equal(reply.headers.get("Access-Control-Allow-Origin"), PAGE, path);
  }
  const field = await ask("data/v1/salt/20261202_1030.f16z", { PAGE });
  assert.equal(field.headers.get("Cache-Control"), "public, max-age=31536000, immutable");
  assert.deepEqual(new Uint8Array(await field.arrayBuffer()), new Uint8Array([1, 2, 3]));
});
