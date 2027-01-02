// Each panel as an element that brings itself up to date, so that one can be beside the globe and another like it in the menu.
// update(now) is called on every frame and does nothing while nothing it shows has changed. now is what index.js works out from the page.
import { DAYS, chart, heading, series, timeAt, timeline } from "./chart.js";
import { figures } from "./figures.js";
import { BAR, gradient, ticks } from "./legend.js";
import { METHOD_HEADING, SOURCES_HEADING, WORDS, details, method, note, sources } from "./words.js";
import { STEP } from "../fields.js";
import { NO_LINE } from "../places/words.js";

export function make(tag, className = "", ...children) {
  const element = document.createElement(tag);
  if (className) element.className = className;
  element.append(...children);
  return element;
}
export const put = (element, words) => { if (element.textContent !== words) element.textContent = words; };
const lines = (all) => all.map((words) => make("p", "", words));
/** Runs fill only when what it is given has changed. */
function onChange(fill) {
  let before;
  return (...values) => {
    const key = values.join("\n");
    if (key === before) return;
    before = key;
    fill(...values);
  };
}

export function numbersView() {
  const element = make("dl", "numbers"), rows = Array.from({ length: 3 }, () => [make("dt"), make("dd")]);
  element.append(...rows.flat());
  return {
    element,
    update({ name, field }) {
      figures(name, field).forEach(({ label, value }, i) => { put(rows[i][0], label); put(rows[i][1], value); });
    },
  };
}

export function detailsView() {
  const element = make("dl", "details"), fill = onChange((name, count) => element.replaceChildren(...details(name, count).flatMap(([label, value]) => [make("dt", "", label), make("dd", "", value)])));
  return { element, update: ({ name, count }) => fill(name, count) };
}

export function methodView() {
  const element = make("div", "method"), fill = onChange((name) => element.replaceChildren(make("h3", "", METHOD_HEADING), ...lines(method(name))));
  return { element, update: ({ name }) => fill(name) };
}

/** The last line of sources(), that NASA did not make the page, stands once below, with the link to the source code. */
export function sourcesView() {
  const element = make("div", "credits"), fill = onChange((hasLights) => element.replaceChildren(make("h3", "", SOURCES_HEADING), ...lines(sources(hasLights).slice(0, -1))));
  return { element, update: ({ hasLights }) => fill(hasLights) };
}

const SWATCH = '<i class="scale" aria-hidden="true"><i class="bar"></i></i>';
export function legendView() {
  const element = make("div", "legend");
  element.setAttribute("role", "img");
  element.innerHTML = `<p class="unit"></p>${SWATCH}<p class="note"></p>`;
  const [unit, scale, words] = element.children, [bar] = scale.children;
  const fill = onChange((name, theme, palette, isFlat) => {
    const { layer, look } = element.now, values = WORDS[name].ticks;
    element.classList.toggle("flat", isFlat);
    put(unit, layer.unit);
    put(words, note(name, look.isDay));
    bar.style.background = gradient(layer, { ocean: look.ocean, isFlat });
    scale.replaceChildren(bar, ...ticks(layer, values, { length: isFlat ? 100 : BAR.height, isFlat }).map((tick) => {
      const label = make("b", tick.edge, tick.words);
      if (isFlat) label.style.left = `${tick.x}%`;
      else label.style.top = `${tick.middle}px`;
      return label;
    }));
    element.setAttribute("aria-label", `${layer.unit}, from ${values[0]} to ${values.at(-1)} or more. ${words.textContent}`);
  });
  return {
    element,
    update(now, isFlat) {
      element.now = now;
      fill(now.name, now.theme, now.palette, isFlat);
    },
  };
}

const WIDE = 304, TALL = 72, TITLE = "600 11px Inter, -apple-system, system-ui, sans-serif";
let pen = null, clips = 0;
function measure(text) {
  pen ??= document.createElement("canvas").getContext("2d");
  pen.font = TITLE;
  return pen.measureText(text).width;
}
/** The chart over its timeline. seek(time, isFirst) goes to a field of the 30 days, and hold(isHeld) says that the knob is being drawn along. */
export function chartView({ seek, hold }) {
  const id = `playing-${++clips}`, element = make("div", "thirty");
  element.innerHTML = `<div class="chart"><p class="over"><b></b><span></span></p><div class="plot"><svg viewBox="0 0 ${WIDE} ${TALL}" preserveAspectRatio="none" role="img">
<clipPath id="${id}"><rect height="${TALL}"></rect></clipPath><rect class="band" height="${TALL}"></rect><path></path><path clip-path="url(#${id})"></path></svg><i class="dot"></i></div></div>
<div class="timeline"><div class="slide" role="slider" tabindex="0" aria-label="Time shown, in the newest ${DAYS} days"><i class="track"></i><i class="playing"></i><i class="fill"></i><i class="knob"></i></div><p class="ends"><span></span><span></span></p></div>`;
  const [plotted, timed] = element.children, [title, range] = plotted.querySelectorAll(".over > *"), svg = plotted.querySelector("svg"), plot = plotted.querySelector(".plot");
  const [clip, band] = svg.querySelectorAll("rect"), paths = svg.querySelectorAll("path"), dot = plotted.querySelector(".dot");
  const slide = timed.querySelector(".slide"), [, playing, fill, knob] = slide.children, [first, last] = timed.querySelectorAll(".ends span");
  let now = null;

  const draw = onChange((_line, _start, _end, time) => {
    const { name, line, home, slots } = now, all = chart(line, { width: WIDE, height: TALL, slots, time }), { marker, known } = all;
    const words = heading(name, all, { home: home?.name, width: WIDE, measure });
    put(title, known || !home ? words.title : NO_LINE);
    put(range, words.range);
    svg.setAttribute("aria-label", known ? `${words.title.toLowerCase()}, ${words.range}` : "No values");
    for (const path of paths) path.setAttribute("d", all.path);
    for (const box of [clip, band]) { box.setAttribute("x", all.playing?.x ?? 0); box.setAttribute("width", all.playing?.width ?? 0); }
    band.style.visibility = all.playing?.width < WIDE - 1 ? "" : "hidden";
    element.classList.toggle("home", !!home);
    dot.hidden = !marker;
    if (marker) Object.assign(dot.style, { left: `${(marker.x / WIDE) * 100}%`, top: `${marker.y}px` });
  });
  const slideTo = onChange((_line, _start, _end, at) => {
    const all = timeline(now.days, { width: WIDE * 2, slots: now.slots, time: at }), share = (x) => `${(x / WIDE / 2) * 100}%`;
    put(first, all.first);
    put(last, all.last);
    knob.hidden = all.knob === null;
    for (const [one, box] of [[playing, all.playing], [fill, all.fill]]) Object.assign(one.style, { left: share(box?.x ?? 0), width: share(box?.width ?? 0) });
    if (all.knob !== null) knob.style.left = share(all.knob);
  });
  const say = onChange((_line, time, label) => {
    const { slots, days } = now, at = (time) => Math.round((time - days.oldest) / STEP);
    for (const [name, value] of [["valuemin", at(slots[0].time)], ["valuemax", at(slots.at(-1).time)], ["valuenow", at(time)], ["valuetext", label || "Loading"]]) slide.setAttribute(`aria-${name}`, value);
  });

  const over = (event, box) => { const { left, width } = box.getBoundingClientRect(); return [Math.min(Math.max(event.clientX - left, 0), width), width]; };
  for (const box of [slide, plot]) {
    box.addEventListener("pointerdown", (event) => {
      if (event.button || !now?.slots.length) return;
      event.preventDefault();
      box.setPointerCapture(event.pointerId);
      const [x, width] = over(event, box), { oldest } = now.days;
      hold(true);
      seek(oldest + Math.round((x / width) * (now.days.values.length - 1)) * STEP);
    });
    box.addEventListener("pointermove", (event) => {
      if (!box.hasPointerCapture(event.pointerId) || !now?.slots.length) return;
      seek(timeAt(now.days, ...over(event, box), now.slots));
    });
    box.addEventListener("lostpointercapture", () => hold(false));
  }
  slide.addEventListener("keydown", (event) => {
    const { slots = [], time } = now ?? {}, at = slots.findIndex((slot) => slot.time === time);
    const to = { ArrowLeft: at - 1, ArrowDown: at - 1, ArrowRight: at + 1, ArrowUp: at + 1, PageDown: at - 8, PageUp: at + 8, Home: 0, End: slots.length - 1 }[event.key];
    if (to === undefined || event.metaKey || event.ctrlKey || event.altKey) return;
    event.preventDefault();
    event.stopPropagation();
    if (slots.length) seek(slots[Math.min(Math.max(to, 0), slots.length - 1)].time);
    slide.dispatchEvent(new Event("change", { bubbles: true }));   // the tour hears that someone is here
  });
  return {
    element, chart: plotted, timeline: timed,
    update(next) {
      element.classList.toggle("waiting", !next.days);
      if (!next.days) return;
      now = next;
      const { line, days, slots, time, at, label, home } = next, start = slots[0]?.time, end = slots.at(-1)?.time;
      draw([line.id, next.name, home?.name], start, end, time);
      slideTo(days.id, start, end, slots.length ? Math.round((at - days.oldest) / STEP * 10) / 10 * STEP + days.oldest : NaN);
      if (slots.length) say(days.id, time, label);
    },
  };
}

let made = 0;
/** series() with a number of its own, so that a view can tell one from another. */
export const numbered = (...given) => ({ ...series(...given), id: ++made });
