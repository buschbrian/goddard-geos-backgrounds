// What NASA's subset server is asked, and how its replies are read: NASAFeed.swift for the seven model layers, analysis only.
import http from "node:http";
import https from "node:https";
import { setTimeout as rest } from "node:timers/promises";
import { createGunzip, createInflate } from "node:zlib";
import { CELLS, COLUMNS, DECODED, ROWS, decode, variables } from "./core.mjs";
import { STEP, nameOf } from "./layers.mjs";

export const AGENT = "geos-visualization-background-fetcher/1 (+https://github.com/buschbrian/geos-visualization-background)";

/** The server did not do as asked, or sent something that is not a whole good answer. Nothing more is asked in this run. */
export class Failure extends Error { isBusy = false; }
/** Whole answers, and no field of the analysis yet. */
export class NotYet extends Error {}

// Each part of a reply is its length twice, its values, and its time, latitudes and longitudes in the same form.
const PART = 8 + CELLS * 4 + 16 + 16 + (ROWS + COLUMNS) * 8, PAGE = 1_000_000;
const EQUATOR = 360;
const MARK = Buffer.from("\nData:\n");
const UNPACKERS = new Map([["identity", null], ["gzip", createGunzip], ["x-gzip", createGunzip], ["deflate", createInflate]]);

/** One request at a time, a pause between them, and none after the first failure. */
export class Server {
  #last = -Infinity;
  #busy = false;
  #stopped = false;
  #agents = {};
  requests = 0;

  /** base ends where NASA's folders assim and seamless begin. pause is in seconds, and until a time on the clock of performance.now. */
  constructor(base, { pause = 2, until = Infinity } = {}) {
    this.base = base.replace(/\/*$/, "/");
    this.pause = pause * 1000;
    this.until = until;
  }

  get isOver() { return performance.now() >= this.until; }

  /** seconds: how long it may send nothing. */
  async get(path, seconds) {
    if (this.#busy || this.#stopped) throw new Error("The server was asked out of turn");
    this.#busy = true;
    try {
      const wait = this.#last + this.pause - performance.now();
      if (wait > 0) await rest(Math.ceil(wait));
      ++this.requests;
      return await this.#fetch(this.base + path, seconds, PAGE + (path.includes("?") ? path.split(",").length : 0) * PART);
    } catch (error) {
      this.#stopped = true;
      throw error;
    } finally {
      this.#last = performance.now();
      this.#busy = false;
    }
  }

  // Not Node's own fetch: after some replies, 421 for one, it sends the request a second time by itself.
  #fetch(address, seconds, most) {
    return new Promise((resolve, reject) => {
      const url = new URL(address), parts = [];
      let timer, size = 0, isDone = false;
      const done = (error, reply) => {
        if (isDone) return;
        isDone = true;
        clearTimeout(timer);
        clearTimeout(limit);
        // After a whole answer the connection is kept for the next request.
        if (error) request.destroy();
        error ? reject(error) : resolve(reply);
      };
      const lost = (error) => done(new Failure(`The server did not answer: ${error.code ?? error.message}`, { cause: error }));
      const heard = () => { clearTimeout(timer); timer = setTimeout(() => lost(new Error("TimeoutError")), seconds * 1000); };
      const limit = setTimeout(() => lost(new Error("TimeoutError")), 900_000);
      // A server that sends us elsewhere has answered like any other, and is not followed there.
      const request = (url.protocol === "https:" ? https : http).get(url, { agent: this.#agent(url.protocol), headers: { "User-Agent": AGENT, "Accept-Encoding": "gzip, deflate" } }, (reply) => {
        heard();
        if (reply.statusCode !== 200) {
          const isBusy = reply.statusCode === 429 || reply.statusCode === 503, after = reply.headers["retry-after"];
          return done(Object.assign(new Failure(`The server answered ${reply.statusCode}${isBusy ? ", which means busy" : ""}${after ? `, and asks for a wait: ${JSON.stringify(after)}` : ""}`), { isBusy }));
        }
        const packing = (reply.headers["content-encoding"] ?? "identity").trim().toLowerCase();
        const unpacker = UNPACKERS.get(packing);
        if (unpacker === undefined) return done(new Failure("The reply is packed in a way that was not asked for"));
        const body = unpacker ? reply.pipe(unpacker()) : reply;
        reply.on("data", heard).on("error", lost).on("aborted", () => lost(new Error("ECONNRESET")));
        body.on("error", lost).on("end", () => done(null, Buffer.concat(parts, size))).on("data", (part) => {
          size += part.length;
          // The server gives no length, so stop as it arrives.
          if (size > most) return done(new Failure("The reply is too long"));
          parts.push(part);
        });
      });
      request.on("error", lost);
      heard();
    });
  }

  /** One connection, kept between requests as the app keeps its own. */
  #agent(protocol) { return this.#agents[protocol] ??= new (protocol === "https:" ? https : http).Agent({ keepAlive: true, maxSockets: 1 }); }
}

const MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
/** The first and newest time of an attribute page. The server writes 01:30z27feb2026, and 00z01dec2017 because it drops zero minutes. */
export function readCatalog(page, layer) {
  const block = /\n\s*time \{(.*?)\}/s.exec(page)?.[1] ?? "";
  const count = Number(/grads_size "(\d+)"/.exec(block)?.[1]);
  const m = /grads_min "(\d\d)(?::(\d\d))?z(\d\d)([a-z]{3})(\d{4})"/i.exec(block), month = m ? MONTHS.indexOf(m[4].toLowerCase()) : -1;
  const first = month < 0 ? NaN : Date.UTC(+m[5], month, +m[3], +m[1], +(m[2] ?? 0));
  if (!(count > 0) || !block.includes('grads_step "180mn"') || (first - layer.offset) % STEP !== 0 || new Date(first).getUTCDate() !== +m[3])
    throw new Failure("The catalog page is not as expected");
  return { first, newest: first + (count - 1) * STEP };
}

export class Nasa {
  #pages = new Map();
  constructor(server, now) { [this.server, this.now] = [server, now]; }

  /** Several layers are in one collection, whose page is asked for once in a run. */
  async #page(path) {
    if (!this.#pages.has(path)) this.#pages.set(path, (await this.server.get(path, 25)).toString("utf8"));
    return this.#pages.get(path);
  }

  /** What the analysis series holds. combined is where NASA's combined series starts, if only that one has every part of the layer. */
  async catalog(layer) {
    const has = (page) => variables(layer).every((name) => page.includes(` ${name} {`));
    const page = await this.#page(`assim/${layer.collection}.das`), catalog = readCatalog(page, layer);
    // An analysis cannot be of a time to come. A wrong page would push every field out of the 30 days.
    if (catalog.newest > this.now) throw new Failure("The catalog page lists an analysis of a time to come");
    if (has(page)) return catalog;
    const other = await this.#page(`seamless/${layer.collection}.latest.das`), { first } = readCatalog(other, layer);
    if (!has(other)) throw new NotYet("NASA's server does not have every part of the layer");
    return { ...catalog, combined: first };
  }

  /** The exact bytes of one field of the analysis. */
  async field(layer, time, catalog) {
    const names = variables(layer), place = (from) => (time - from) / STEP, whole = `[0:${ROWS - 1}][0:${COLUMNS - 1}]`;
    if (!(time >= catalog.first && time <= catalog.newest)) throw new Error(`${nameOf(time)} is not on the server`);
    if (catalog.combined === undefined) return read(await this.#ask(`assim/${layer.collection}`, place(catalog.first), whole, names), layer, time);
    if (time < catalog.combined) throw new NotYet("It is from before the combined series");
    // A new time may still be a forecast in the combined series. One row of the analysis tells, to the last bit.
    const row = rowAlone(await this.#ask(`assim/${layer.collection}`, place(catalog.first), `[${EQUATOR}:${EQUATOR}][0:${COLUMNS - 1}]`, names.slice(0, 1)), names[0], time);
    const reply = await this.#ask(`seamless/${layer.collection}.latest`, place(catalog.combined), whole, names), field = read(reply, layer, time);
    if (Buffer.compare(rowWithin(reply, names[0]), row)) throw new NotYet("It is not the analysis yet in NASA's combined series");
    return field;
  }

  #ask(data, t, grid, names) {
    const query = names.map((name) => `${name}[${t}:${t}]${grid}`).join(",");
    return this.server.get(`${data}.dods?${query.replaceAll("[", "%5B").replaceAll("]", "%5D")}`, 90);
  }
}

/** The server counts days from 1-1-1 in the Julian calendar, and in the Gregorian one since 1582. */
export const serverDays = (time) => time / 86_400_000 + 719_164;
/** A field's time is a whole number of sixteenths of a day. This leaves a tenth of a second for the server's own arithmetic. */
const isTime = (days, time) => Math.abs(days - serverDays(time)) < 1e-6;

/** Rejects a field unless its grid, values and own time are all as expected. */
function read(reply, layer, time) {
  const { result, field, days } = decode(layer, reply);
  if (result === DECODED.malformed) throw new Failure("The field did not come whole");
  if (result !== DECODED.ok) throw new Failure(`The field failed its data check: ${result === DECODED.badValue ? "a value is missing or impossible" : "another grid, or a part missing"}`);
  if (!isTime(days, time)) throw new Failure("The field came back with another date");
  return field;
}

function split(reply) {
  const at = reply.indexOf(MARK);
  return at < 0 ? null : { header: reply.toString("latin1", 0, at + MARK.length), data: reply.subarray(at + MARK.length) };
}

/** The same row asked for alone. It must be one row, at its own place and time. */
function rowAlone(reply, name, time) {
  const size = COLUMNS * 4, { header, data } = split(reply) ?? {};
  const isCount = (at, count) => data.readUInt32BE(at) === count && data.readUInt32BE(at + 4) === count;
  const across = 8 + size + 32;
  if (!data || data.length < across + 8 + COLUMNS * 8 || !header.includes(` ${name}[time = 1][lat = 1][lon = ${COLUMNS}]`)
    || !isCount(0, COLUMNS) || !isCount(8 + size, 1) || !isTime(data.readDoubleBE(16 + size), time)
    || !isCount(24 + size, 1) || data.readDoubleBE(32 + size) !== 0 || !isCount(across, COLUMNS)
    || !Array.from({ length: COLUMNS }, (_, i) => data.readDoubleBE(across + 8 + i * 8)).every((x, i) => Math.abs(x - (-180 + 0.3125 * i)) < 1e-6))
    throw new Failure("The row to compare with is not as asked");
  return data.subarray(8, 8 + size);
}

/** That row within a whole reply that the core has accepted. NASA sends the parts of a sum in an order of its own. */
function rowWithin(reply, name) {
  const { header, data } = split(reply), place = [...header.matchAll(/Float32 (\w+)\[time/g)].findIndex((m) => m[1] === name);
  if (place < 0) throw new Failure("The reply does not name its parts");
  const at = place * PART + 8 + EQUATOR * COLUMNS * 4;
  return data.subarray(at, at + COLUMNS * 4);
}
