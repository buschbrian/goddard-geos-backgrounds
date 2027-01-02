// Stands in for NASA's server in the tests, on this computer only: synthetic values, in the form that Tests/SeaSaltTests/UpdaterTests.swift (FakeNASA) gives them.
import { createServer } from "node:http";
import { once } from "node:events";

const STEP = 10_800_000, CELLS = 1152 * 721;
export const serverDays = (time) => time / 86_400_000 + 719_164;
const ALL = { tavg3_2d_aer_Nx: ["bcexttau", "brexttau", "duexttau", "niexttau", "ocexttau", "ssexttau", "suexttau", "totexttau"], inst3_2d_asm_Nx: ["tqv"], tavg3_2d_smp_Nx: ["prectot"] };

const MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
/** 01:30z27feb2026, and 00z01dec2017 because the server drops zero minutes. */
export function catalogTime(time) {
  const d = new Date(time), two = (n) => String(n).padStart(2, "0"), minutes = d.getUTCMinutes();
  return `${two(d.getUTCHours())}${minutes ? `:${two(minutes)}` : ""}z${two(d.getUTCDate())}${MONTHS[d.getUTCMonth()]}${d.getUTCFullYear()}`;
}
export const das = (first, count, names, step = "180mn") =>
  `Attributes {\n    time {\n        String grads_size "${count}";\n        String grads_min "${catalogTime(first)}";\n        String grads_step "${step}";\n    }\n${names.map((name) => `    ${name} {\n        Float32 _FillValue 9.9999999E14;\n    }\n`).join("")}}`;

const list = (values) => {
  const out = Buffer.alloc(8 + values.length * 8);
  out.writeUInt32BE(values.length, 0);
  out.writeUInt32BE(values.length, 4);
  values.forEach((v, i) => out.writeDoubleBE(v, 8 + i * 8));
  return out;
};
export const LATITUDES = Array.from({ length: 721 }, (_, i) => -90 + 0.25 * i), LONGITUDES = Array.from({ length: 1152 }, (_, i) => -180 + 0.3125 * i);

/** The value of a cell: another for each variable, time and place, in the server's own units and within what the layer can have. */
export function valueAt(name, time, cell) {
  const wave = ((cell * 7 + Math.floor(cell / 1152) * 31 + name.charCodeAt(0) * 3 + (time / STEP) * 13) % 997) / 997;
  return Math.fround(name === "tqv" ? 5 + wave * 60 : name === "prectot" ? wave / 3600 * 4 : wave * 0.6);
}

/** A .dods reply. NASA sends the parts of a sum in an order of its own, here by name. */
export function dods(names, time, { row, change = () => {}, days = serverDays(time), latitudes, longitudes = LONGITUDES } = {}) {
  const rows = row === undefined ? 721 : 1, from = row === undefined ? 0 : row * 1152, cells = rows * 1152;
  names = [...names].sort();
  const parts = [Buffer.from(`Dataset {\n${names.map((n) => ` Float32 ${n}[time = 1][lat = ${rows}][lon = 1152];\n`).join("")}} x;\nData:\n`)];
  for (const name of names) {
    const values = Float32Array.from({ length: cells }, (_, i) => valueAt(name, time, from + i));
    change(values, name);
    const raw = Buffer.alloc(8 + cells * 4);
    raw.writeUInt32BE(cells, 0);
    raw.writeUInt32BE(cells, 4);
    values.forEach((v, i) => raw.writeFloatBE(v, 8 + i * 4));
    parts.push(raw, list([days]), list(latitudes ?? (row === undefined ? LATITUDES : [LATITUDES[row]])), list(longitudes));
  }
  return Buffer.concat(parts);
}

/** newest: the last average (its middle) of the analysis. fault(ask): another reply, as { status, headers, body, cut }, or nothing. */
export async function standIn({ newest, days = 40, lacks = [], fault = () => {} }) {
  const nasa = { newest, lacks, fault, asked: [], most: 0, problems: [] };
  let busy = 0;
  const server = createServer(async (request, response) => {
    nasa.most = Math.max(nasa.most, ++busy);
    const ask = { url: request.url, agent: request.headers["user-agent"], start: performance.now() };
    nasa.asked.push(ask);
    response.on("close", () => { ask.end = performance.now(); --busy; });
    const { status = 200, headers = {}, body, cut } = answer(ask);
    response.writeHead(status, headers);
    // No length, as from NASA.
    if (cut) { response.write(body); response.destroy(); } else response.end(body);
  });
  function answer(ask) {
    const wrong = (what) => { nasa.problems.push(`${what}: ${ask.url}`); return { status: 400, body: what }; };
    const m = /^\/dods\/GEOS-5\/fp\/0\.25_deg\/(assim|seamless)\/(\w+?)(\.latest)?\.(das|dods)(?:\?(.*))?$/.exec(ask.url);
    if (!m || (m[1] === "seamless") !== !!m[3] || !ALL[m[2]]) return wrong("no such address");
    const [, series, collection, , kind, query] = m, isCombined = series === "seamless", last = nasa.newest + (collection.startsWith("inst") ? STEP / 2 : 0);
    // The combined series starts elsewhere and goes on into a forecast.
    const first = last - days * 8 * STEP + (isCombined ? 5 * STEP : 0), count = (last - first) / STEP + 1 + (isCombined ? 40 : 0);
    const names = ALL[collection].filter((name) => isCombined || !nasa.lacks.includes(name));
    Object.assign(ask, { series, collection, kind });
    if (kind === "das") return nasa.fault(ask) ?? { body: das(first, count, names) };
    const parts = (query ?? "").split(",").map((part) => /^(\w+)%5B(\d+):(\d+)%5D%5B(\d+):(\d+)%5D%5B0:1151%5D$/.exec(part));
    if (!parts.length || parts.some((p) => !p || p[2] !== p[3] || p[2] !== parts[0][2])) return wrong("no such query");
    const [, , t, , south, north] = parts[0], isRow = south === "360" && north === "360";
    if (!isRow && !(south === "0" && north === "720")) return wrong("another grid");
    Object.assign(ask, { names: parts.map((p) => p[1]), time: first + t * STEP, isRow });
    if (+t >= count || ask.names.some((name) => !names.includes(name))) return wrong("not on the server");
    return nasa.fault(ask) ?? { body: dods(ask.names, ask.time, isRow ? { row: 360 } : {}) };
  }
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  nasa.address = `http://127.0.0.1:${server.address().port}/dods/GEOS-5/fp/0.25_deg/`;
  nasa.close = () => { server.closeAllConnections(); server.close(); };
  return nasa;
}
