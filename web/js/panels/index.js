// The panels around the globe: what each one shows, where it stands, and "Panels and Sizes" and "About" in the menu.
import { label as dateOf } from "../fields.js";
import { LOOKS, PALETTES, showsLights } from "../look/style.js";
import { colored } from "../look/palettes.js";
import events from "../events/index.js";
import look from "../look/index.js";
import places from "../places/index.js";
import playback from "../playback/index.js";
import { about, parts } from "./about.js";
import { css, textColor } from "./legend.js";
import { GLOBE, PANELS, ROWS, TEXT, place, seat } from "./place.js";
import { chartView, detailsView, legendView, make, methodView, numbered, numbersView, put, sourcesView } from "./views.js";
import { HONESTY, WORDS, credit, lasting } from "./words.js";

const $ = (id) => document.getElementById(id);
const shows = (page, panel) => page.options.get("data-panels") && page.options.get(`panel-${panel}`);
const hasHome = (page) => !!page.homeSeries;
const homeName = (page) => page.homeSeries?.name ?? "Home City";

const COLUMN = 256;   // points: the width of the tour's column in a small window
let page = null, own = null, latest = null, views = [], sheet = [], days = null, homeLine = null, now = null, wanted = NaN, wasPaused = null, wasTour = false, newest = null, colors = "";

/** What the views are given. */
function read(moment) {
  const name = page.layer, chosen = page.look, theme = LOOKS[chosen?.theme] ? chosen.theme : "night", palette = PALETTES[chosen?.palette] ? chosen.palette : "byLayer", list = page.homeSeries;
  if (days && list && homeLine?.list !== list) homeLine = { list, line: numbered(Array.isArray(list) ? list : list.fields ?? [], (field) => field.value, days.newest) };
  const home = days && hasHome(page) && page.options.get("chart-line") === "home" ? { name: homeName(page), words: list.words } : null;
  return {
    name, theme, palette, look: LOOKS[theme], layer: colored(LOOKS[theme].isDay, palette, page.layers[name]), hasLights: chosen?.theme ? showsLights({ globe: "lights", ...chosen }) : true,
    days, home, line: home ? homeLine.line : days, count: page.index?.fields?.length, slots: page.clock.slots,
    field: moment?.field, time: moment?.slot?.time, at: moment?.at, label: moment?.label, isTour: page.isTour,
  };
}
function paint() {
  const { name, layer, look } = now, key = `${name} ${now.theme} ${now.palette}`;
  if (key === colors) return;
  colors = key;
  const { style } = document.body;
  style.setProperty("--accent", css(textColor(layer, WORDS[name].accent, look)));
  style.setProperty("--knob", css(textColor({ stops: layer.stops }, 1, look)));
  style.setProperty("--home", css(look.home));
  put(own.plain, WORDS[name].plain);
}
function update() {
  if (!page.layer) return;
  now = read(latest);
  paint();
  for (const view of views) if (view.isOwn || view.element.isConnected) view.update(now, view.isFlat?.());
  // While there is none, the page's own line says so.
  const [day, hours = ""] = (now.label ?? "").split("  ");
  put(own.day, day);
  put(own.hours, hours);
  own.day.classList.toggle("none", day.startsWith("No field"));
  put(own.short, credit(now.hasLights));
  put(own.narrow, `GEOS-FP, NASA Goddard · ${now.hasLights ? "Black Marble · " : ""}Natural Earth`);
}

/** To a field of the 30 days. One that is not playing first needs more days. */
function seek(time) {
  const { slots } = page.clock;
  if (!slots.length || !days) return;
  if (time >= slots[0].time) return page.seek(time);
  const least = page.options.values("days").map(({ value }) => value).find((count) => time > days.newest - count * 86_400_000);
  if (!least) return;
  wanted = time;
  page.options.set("days", least, false);
}
/** The globe stands still while someone draws the knob along. */
function hold(isHeld) {
  if (isHeld && wasPaused === null) { wasPaused = page.clock.paused; page.pause(true); }
  if (!isHeld && wasPaused !== null) { const isPaused = wasPaused; wasPaused = null; if (!isPaused) page.pause(false); }
}

const boxOf = (element) => { const { left: x, top: y, width, height } = element.getBoundingClientRect(); return { x, y, width, height }; };
/** Puts the panels in their places, as large as they are now. */
function arrange() {
  if (!page?.layer || !page.size.width) return;
  const { body } = document, { slots, isNarrow, isTour, size } = page, before = sheet.join();
  const off = Object.keys(PANELS).filter((panel) => !shows(page, panel)), head = $("head"), date = slots.date;
  if (isNarrow !== (date.parentElement === $("words"))) isNarrow ? $("words").append(date) : $("right").prepend(date);
  if (isNarrow !== (slots.chart.parentElement === $("foot"))) isNarrow ? slots.legend.after(slots.chart) : $("right").append(slots.chart);
  const away = (element, isAway) => element.classList.toggle("away", isAway);
  let text = TEXT[page.options.get("text-size")];
  const scale = () => body.style.setProperty("--text", text);
  scale();
  for (const element of own.panels) element.style.width = "";
  body.classList.remove("small-tour");
  page.column = 0;

  if (isNarrow) {
    for (const element of [...own.panels, $("tour-panel")]) element?.removeAttribute("style");
    for (const element of [...own.dataset, own.details.element, date, head]) away(element, false);
    away(own.details.element, true);
    body.classList.remove("without-dataset");
    sheet = ["details", "numbers", "chart", "method", "sources"];
    own.isFlat = true;
    away(slots.legend, off.includes("legend"));
    away(own.thirty.chart, true);
    away(own.thirty.timeline, off.includes("timeline"));
    away(slots.chart, off.includes("timeline"));
  } else {
    const measured = () => {
      body.classList.add("measuring");
      const { sources, legend } = slots, { details, thirty } = own, sizes = {};
      const lie = (isFlat) => { own.isFlat = isFlat; own.legend.update(now, isFlat); };
      own.lasting.replaceChildren(...lasting(true).map((words) => make("span", "", words)));
      const isMade = off.includes("method");
      for (const one of [details.element, thirty.chart, thirty.timeline]) one.classList.remove("gone");
      details.element.classList.add("gone");
      sizes.dataset = boxOf(head);
      details.element.classList.remove("gone");
      sizes.details = boxOf(details.element);
      for (const [name, element] of [["date", date], ["numbers", slots.numbers], ["method", slots.method], ["chart", thirty.chart], ["timeline", thirty.timeline]]) sizes[name] = boxOf(element);
      sources.classList.remove("short");
      own.lasting.classList.toggle("gone", !isMade);
      sizes.sources = boxOf(sources);
      sources.classList.add("short");
      own.lasting.classList.remove("gone");
      sizes.credit = boxOf(sources);
      lie(true);
      sizes.flat = boxOf(legend);
      lie(false);
      sizes.legend = boxOf(legend);
      body.classList.remove("measuring");
      return sizes;
    };
    if (!now) now = read(latest);
    const swapped = Object.keys(ROWS).filter((row) => page.options.get(`swap-${row}`)), taken = [boxOf($("bar"))].filter(({ width }) => width);
    const find = () => place(size, page.disc, measured(), { hidden: off, swapped, taken });
    let found = find();
    // Larger words never cost the legend.
    if (text > 1 && !off.includes("legend") && !found.boxes.legend) { text = 1; scale(); found = find(); }
    const { boxes, isFlat } = found;
    sheet = found.sheet;
    own.isFlat = isFlat;
    body.classList.toggle("without-dataset", !boxes.dataset);
    for (const element of own.dataset) away(element, !boxes.dataset);
    away(own.details.element, !boxes.details);
    away(own.thirty.chart, !boxes.chart);
    away(own.thirty.timeline, !boxes.timeline);
    head.classList.toggle("bare", !boxes.dataset && !boxes.details);
    slots.sources.classList.toggle("short", !boxes.sources);
    away(own.lasting, !!boxes.method);
    own.lasting.lastChild.hidden = !boxes.numbers && !boxes.chart;
    for (const [element, box] of [[head, boxes.dataset ?? boxes.details], [date, boxes.date], [slots.legend, boxes.legend], [slots.numbers, boxes.numbers], [slots.chart, boxes.chart ?? boxes.timeline], [slots.method, boxes.method], [slots.sources, boxes.sources ?? boxes.credit]]) {
      if (element !== head) away(element, !box);
      if (!box) continue;
      const isRight = box.x + box.width / 2 > size.width / 2;
      element.classList.toggle("right", isRight);
      element.style.top = `${box.y / text}px`;
      element.style.left = isRight ? "auto" : `${box.x / text}px`;
      element.style.right = isRight ? `${(size.width - box.x - box.width) / text}px` : "auto";
    }
    // The timeline may be narrower than the chart. Close in, the panes at the left are one column.
    slots.chart.style.width = boxes.timeline && !boxes.chart ? `${boxes.timeline.width / text}px` : "";
    const column = Math.max(0, ...["dataset", "details", "date", "legend", "numbers", "method", "sources"].map((panel) => boxes[panel]).filter((box) => box && box.x + box.width / 2 < size.width / 2).map(({ width }) => width));
    body.style.setProperty("--column", `${column / text}px`);
    if (isTour) {
      const around = Object.entries(boxes).map(([, box]) => (box.x + box.width / 2 < size.width / 2 && box !== boxes.timeline && box !== boxes.credit ? { ...box, width: Math.max(box.width, column) } : box)).map(({ x, y, width, height }) => ({ x: x - 12, y: y - 8, width: width + 24, height: height + 16 }));
      const at = seat(size, [...around, ...taken]) ?? small(off, away, text), { style } = $("tour-panel");
      [style.left, style.bottom, style.width] = [at.x, size.height - at.bottom, at.width].map((length) => `${length}px`);
    }
  }
  update();
  own.legend.update(now, own.isFlat);
  uncover();
  if (sheet.join() !== before) page.refresh();
}

/** The tour where its panel has no room between the others: what it needs in one column at the left, and the globe in the rest. Gives the panel's place. */
function small(off, away, text) {
  const { slots, size } = page, head = $("head"), { body } = document, width = COLUMN * text;
  body.classList.add("small-tour");
  body.classList.remove("without-dataset");
  body.style.setProperty("--column", `${COLUMN}px`);
  for (const element of own.dataset) away(element, false);
  away(own.details.element, true);
  own.legend.update(now, (own.isFlat = true));
  let top = 20;
  for (const element of own.panels) {
    const isShown = element === head || (element === slots.date && !off.includes("date")) || (element === slots.legend && !off.includes("legend"));
    if (element !== head) away(element, !isShown);
    if (!isShown) continue;
    element.classList.remove("right", "bare");
    Object.assign(element.style, { left: `${24 / text}px`, right: "auto", top: `${top / text}px`, width: `${COLUMN}px` });
    top += element.getBoundingClientRect().height + 24;
  }
  page.column = 24 + width + 12;
  return { x: 12, bottom: size.height - 12, width: width + 24 };
}

/** Panels under the menu go while it is there: its glass may be drawn with the globe, and then it cannot blur the page's words. */
function uncover() {
  const over = [...document.querySelectorAll("#menu, .list, #city, #tour-panel")].filter((one) => one.offsetWidth).map(({ id, offsetLeft: left, offsetTop: top, offsetWidth, offsetHeight }) => ({ by: id === "tour-panel" ? 2 : 12, left, top, right: left + offsetWidth, bottom: top + offsetHeight }));
  const panels = page.isNarrow ? [$("head"), page.slots.legend, page.slots.chart, page.slots.sources] : own.panels;
  for (const panel of own.panels) {
    const box = panel.getBoundingClientRect();
    panel.classList.toggle("under", panels.includes(panel) && over.some(({ by, left, top, right, bottom }) => box.left < right + by && left < box.right + by && box.top < bottom + by && top < box.bottom + by));
  }
  // Under the tour's panel the credit goes where the controls are after a touch.
  document.body.classList.toggle("said-below", page.isTour && page.slots.sources.classList.contains("under"));
}

const closeable = (heading, words) => {
  const button = make("button", "row", make("span", "name", heading)), body = make("div", "words", ...words.map((paragraph) => make("p", "", ...parts(paragraph).map(({ text, isBold, href }) => {
    if (!href) return isBold ? make("strong", "", text) : text;
    const link = make("a", "", text);
    Object.assign(link, { href, target: "_blank", rel: "noopener" });
    return link;
  }))));
  button.type = "button";
  body.hidden = true;
  button.setAttribute("aria-expanded", "false");
  button.onclick = () => {
    body.hidden = !body.hidden;
    button.setAttribute("aria-expanded", !body.hidden);
  };
  return [button, body];
};
/** The parts of the page that are there, for what About says of them. */
const features = () => [[playback.options?.some(({ id }) => id === "subject"), "playback"], [look.options?.length, "look"], [look.sun, "sun"], [events.options?.length, "events"], [places.options?.length, "places"], [true, "tour"]].filter(([isHere]) => isHere).map(([, name]) => name);
function buildAbout() {
  const [first, ...rest] = about(features());
  newest = make("p");
  sayNewest();
  return make("div", "prose about", ...first.paragraphs.map((words) => make("p", "", words)), newest, ...rest.flatMap(({ heading, paragraphs }) => closeable(heading, paragraphs)));
}
function sayNewest() { if (newest) newest.textContent = days ? `Newest field: ${dateOf(days.newest)}` : "Newest field: none yet"; }

/** A panel in the menu, where there is no room for it on the page. */
const inMenu = (panel, order, view) => ({
  id: `show-${panel}`, group: "Panels and Sizes", order, kind: "view", heading: PANELS[panel], isHidden: (page) => !sheet.includes(panel) || !page.options.get("data-panels"),
  build() {
    const made = view();
    views.push(made);
    const element = make("div", "in-menu", made.element);
    if (now) made.update(now, made.isFlat?.());
    return element;
  },
});
const only = (part) => () => { const made = chartView({ seek, hold }); made[part === "chart" ? "timeline" : "chart"].remove(); return made; };
const LAID = { group: "Panels and Sizes" };

const options = [
  inMenu("details", 10, detailsView), inMenu("legend", 11, () => ({ ...legendView(), isFlat: () => true })), inMenu("numbers", 12, numbersView), inMenu("chart", 13, only("chart")), inMenu("timeline", 14, only("timeline")),
  inMenu("method", 15, methodView), inMenu("sources", 16, sourcesView),
  { ...LAID, id: "data-panels", order: 20, kind: "switch", name: "Show Data Panels", key: "d", default: true },
  ...Object.entries(PANELS).map(([panel, name], i) => ({
    ...LAID, id: `panel-${panel}`, order: 30 + i, kind: "switch", name, default: panel !== "details", enabled: (page) => page.options.get("data-panels"),
    isHidden: (page) => page.isNarrow && !["legend", "timeline"].includes(panel), words: panel === "sources" ? "Off leaves a short credit" : undefined,
  })),
  { ...LAID, id: "chart-line", order: 50, kind: "one", name: "Chart Shows", values: (page) => [{ value: "global", name: "Global Mean" }, ...(hasHome(page) ? [{ value: "home", name: homeName(page) }] : [])], default: (page) => (hasHome(page) ? "home" : "global"), isHidden: (page) => !hasHome(page), isPrivate: true },
  ...Object.entries(ROWS).map(([row, name], i) => ({ ...LAID, id: `swap-${row}`, order: 60 + i, kind: "switch", heading: "Swap Left and Right", name, default: false, isHidden: (page) => page.isNarrow })),
  { ...LAID, id: "text-size", order: 70, kind: "one", name: "Text Size", values: [["small", "Small"], ["standard", "Standard"], ["large", "Large"]].map(([value, name]) => ({ value, name })), default: "standard" },
  { ...LAID, id: "globe-size", order: 80, kind: "one", name: "Globe Size", values: [["small", "Small"], ["medium", "Medium"], ["full", "Full"]].map(([value, name]) => ({ value, name })), default: "full" },
  { ...LAID, id: "put-back", order: 90, kind: "action", name: "Put Everything Back", enabled: (page) => mine().some((id) => page.options.get(id) !== page.options.default(id)), run: (page) => page.options.reset(mine()) },
  { id: "about", group: "About", kind: "view", name: "About the Data", key: "i", build: buildAbout, update: sayNewest, run: (page) => page.menu.open("About") },
];
const mine = () => options.filter(({ group, kind }) => group === LAID.group && (kind === "switch" || kind === "one")).map(({ id }) => id);

/** The elements beside the globe. A slot may hold what another part put there, so each gets its own within. */
function mount(given) {
  page = given;
  const { data, date, legend, numbers, chart, method, sources } = page.slots, head = $("head");
  const pane = () => { const one = make("i", "pane glass"); one.dataset.glass = "panel"; one.setAttribute("aria-hidden", "true"); return one; };
  own = {
    plain: make("p", "on-wide"), honesty: make("p", "on-wide", HONESTY), day: make("p", "day on-wide"), hours: make("p", "hours on-wide"), details: detailsView(), thirty: chartView({ seek, hold }),
    legend: legendView(), lasting: make("p", "lasting"), short: make("p"), isFlat: false, panels: [head, date, legend, numbers, chart, method, sources],
  };
  own.dataset = [head.querySelector("h1"), $("name"), $("unit"), own.plain, own.honesty];
  data.append(own.plain, own.honesty, own.details.element);
  date.prepend(own.day, own.hours);
  const figures = numbersView(), made = methodView(), full = sourcesView(), before = $("newest"), [honest] = sources.querySelectorAll("p");
  own.narrow = sources.querySelector(".narrow");
  for (const one of sources.querySelectorAll(".wide:not(#newest)")) one.hidden = true;   // said again, in full, below
  honest.classList.add("honest");
  before.before(own.lasting, full.element, make("div", "brief", own.short, make("p", "", "Data: NASA Center for Climate Simulation")));
  numbers.append(figures.element);
  method.append(made.element);
  chart.append(own.thirty.element);
  legend.append(own.legend.element);
  for (const panel of own.panels) { panel.classList.add("panel"); (panel === legend ? own.legend.element : panel).append(pane()); }
  views = [figures, made, full, own.details, own.thirty, { ...own.legend, isFlat: () => own.isFlat }].map((view) => ({ ...view, isOwn: true }));

  const ids = mine();
  page.options.on("*", (_, id) => { if (id === "globe-size") page.arrange(); if (ids.includes(id)) arrange(); });
  // In the next frame: arranging sets the sizes of what is observed here and below.
  let due = 0;
  const settle = new ResizeObserver(() => { due ||= requestAnimationFrame(() => { due = 0; arrange(); }); });
  for (const element of [head, date, sources, $("bar")]) settle.observe(element);
  const over = new ResizeObserver(() => uncover()), follow = () => { for (const one of page.slots.sheet.children) over.observe(one); uncover(); };
  follow();
  new MutationObserver(follow).observe(page.slots.sheet, { childList: true });
}

export default {
  id: "panels",
  options,
  mount,
  layer(page, name, index) {
    days = homeLine = null;
    if (index?.fields?.length) days = numbered(index.fields);
    const { slots } = page.clock;
    if (index && Number.isFinite(wanted)) { if (slots.length) page.seek(wanted); wanted = NaN; }
    document.body.classList.toggle("empty", !!index && !slots.length);
    sayNewest();
    latest = null;
    update();
    arrange();
  },
  look: () => { update(); arrange(); },
  place: (page, disc) => ({ ...disc, radius: disc.radius * GLOBE[page.options.get("globe-size")] }),
  arranged: arrange,
  frame(page, moment) {
    if (page.isTour !== wasTour) { wasTour = page.isTour; arrange(); }
    if (wasTour) uncover();
    latest = moment;
    update();
  },
};
