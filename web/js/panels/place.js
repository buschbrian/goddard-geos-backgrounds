// Which panels stand beside the globe and where, in CSS points from the top left. The globe never moves for them: what has no room goes to the sheet.
// From Arrangement.swift and Layout.swift. Left: what is shown, how to read it, how it is made. Right: when, how much, the 30 days.
import { BAR } from "./legend.js";
import { HONESTY, METHOD_HEADING, WORDS, details, method, note, sources } from "./words.js";
import { LAYERS } from "../layers.js";

/** In the order of the menu. Dataset Details is off unless chosen. */
export const PANELS = { dataset: "Dataset", details: "Dataset Details", date: "Date", legend: "Legend", numbers: "Global Numbers", chart: "30-Day Chart", timeline: "Timeline", method: "How It Is Made", sources: "Sources" };
/** The two sides of each row can change places. */
export const ROWS = { top: "Dataset and Date", middle: "Legend and Numbers", bottom: "Sources and Timeline" };
export const TEXT = { small: 0.8, standard: 1, large: 1.2 }, GLOBE = { small: 0.7, medium: 0.85, full: 1 };

const MARGIN = 24, TOP = 20, CLEAR = 12, GAP = 24, LINE = 18, COLUMN = 224, WIDE = 304;
export const PHONE = 600;
// The order within a stack is from the edge of the screen in. The first in FIRST gets its room first.
const SIDES = { left: { top: ["dataset", "details"], middle: "legend", bottom: ["sources", "method"] }, right: { top: ["date"], middle: "numbers", bottom: ["timeline", "chart"] } };
const FIRST = ["legend", "dataset", "date", "sources", "numbers", "method", "timeline", "chart", "details"];

/** A width for where there is no page to measure on. A little more than Inter and the system's faces take. */
export function estimate(text, size) {
  let ems = 0;
  for (const c of text) ems += /[iljtfrI.,:;'|()\s]/.test(c) ? 0.34 : /[mwMW—]/.test(c) ? 0.9 : /[A-Z0-9+×]/.test(c) ? 0.68 : 0.57;
  return ems * size;
}
/** How many lines a text takes, broken between words. */
export function lines(text, width, size = 13, measure = estimate) {
  let count = 1, line = "";
  for (const word of text.split(" ")) {
    const next = line ? `${line} ${word}` : word;
    if (line && measure(next, size) > width) { ++count; line = word; } else line = next;
  }
  return count;
}

/** Each panel's size at Standard, for one layer. The flat legend is as wide as it is let. */
export function sizes(name, { count, hasLights, measure } = {}) {
  const tall = (texts, size) => texts.reduce((sum, text) => sum + lines(text, COLUMN, size, measure), 0) * LINE;
  const column = (height) => ({ width: COLUMN, height }), under = tall([note(name)], 12);
  return {
    dataset: column(lines(LAYERS[name].name, COLUMN, 28, measure) * 34 + tall([WORDS[name].plain, HONESTY])),
    details: { width: WIDE, height: details(name, count).length * LINE + 8 },
    date: column(34 + 2 * LINE),
    legend: column(LINE + 8 + BAR.height + 8 + under),
    flat: { width: WIDE, height: LINE + 6 + BAR.flat + 4 + LINE + LINE },
    numbers: column(214),
    chart: { width: WIDE, height: LINE + 8 + 64 },
    timeline: { width: WIDE, height: 12 + 4 + LINE },
    method: column(tall([METHOD_HEADING, ...method(name)])),
    sources: column(tall(["SOURCES", ...sources(hasLights)])),
  };
}

const meets = (a, b, by) => a.x < b.x + b.width + by && b.x < a.x + a.width + by && a.y < b.y + b.height + by && b.y < a.y + a.height + by;
const clears = (box, { x, y, radius }) => Math.hypot(Math.max(box.x - x, x - box.x - box.width, 0), Math.max(box.y - y, y - box.y - box.height, 0)) >= radius + CLEAR;

/** screen: its width and height. disc: the globe as the page has put it. taken: boxes of the buttons and whatever else is there.
 *  hidden: panels turned off. swapped: rows the other way around. text: a factor.
 *  Gives the boxes, which panels wait in the sheet, whether the legend lies flat, and the factor used: larger words never cost the legend. Under 600 wide the page itself has the name and the date over the globe. */
export function place(screen, disc, sizes, { hidden = ["details"], swapped = [], text = 1, taken = [] } = {}) {
  const wanted = FIRST.filter((panel) => !hidden.includes(panel));
  const isFree = (box) => box.x >= 0 && box.y >= 0 && box.x + box.width <= screen.width && box.y + box.height <= screen.height && clears(box, disc) && !taken.some((other) => meets(box, other, CLEAR));
  if (screen.width < PHONE) {
    const legend = { x: MARGIN, y: disc.y + disc.radius + CLEAR, width: screen.width - 2 * MARGIN, height: sizes.flat.height * text };
    const isHere = wanted.includes("legend") && isFree(legend);
    return { boxes: isHere ? { legend } : {}, sheet: wanted.filter((panel) => !["dataset", "date", ...(isHere ? ["legend"] : [])].includes(panel)), isFlat: true, text };
  }

  const isLeft = (side, row) => (side === "left") !== swapped.includes(row);
  /** Everything in its place, or nothing if that is too much. */
  function arrange(panels, isFlat) {
    const boxes = {};
    for (const left of [true, false]) {
      const box = (panel, y) => {
        const own = sizes[panel === "legend" && isFlat ? "flat" : panel], width = own.width * text, height = own.height * text;
        return { x: left ? MARGIN : screen.width - MARGIN - width, y, width, height };
      };
      const stack = (row) => Object.entries(SIDES).filter(([side]) => isLeft(side, row) === left).flatMap(([, its]) => its[row]).filter((panel) => panels.includes(panel));
      let top = TOP, foot = screen.height - TOP;
      for (const panel of stack("top")) {
        const at = box(panel, top);
        for (const other of taken) if (meets(at, other, CLEAR)) at.y = Math.max(at.y, other.y + other.height + CLEAR);
        boxes[panel] = at;
        top = at.y + at.height + GAP;
      }
      const middle = stack("middle")[0], lower = stack("bottom");
      for (const panel of isFlat && middle === "legend" ? ["legend", ...lower] : lower) {
        const at = box(panel, foot);
        at.y -= at.height;
        for (const other of taken.toSorted((a, b) => b.y - a.y)) if (meets(at, other, CLEAR)) at.y = Math.min(at.y, other.y - CLEAR - at.height);
        boxes[panel] = at;
        foot = at.y - GAP;
      }
      if (middle && !(isFlat && middle === "legend")) {
        const at = box(middle, 0);
        at.y = Math.max(Math.min(disc.y - at.height / 2, foot - at.height), top);
        boxes[middle] = at;
      }
    }
    const all = Object.values(boxes);
    return all.every(isFree) && !all.some((box, i) => all.slice(i + 1).some((other) => meets(box, other, CLEAR))) ? boxes : null;
  }
  // Upright beside the globe if it can be, else flat in the corner, as on the Mac.
  const isFlat = wanted.includes("legend") && !arrange(["legend"], false);
  if (text > 1 && wanted.includes("legend") && !arrange(["legend"], isFlat)) return place(screen, disc, sizes, { hidden, swapped, taken, text: 1 });
  let shown = [], boxes = {};
  for (const panel of wanted) {
    const next = arrange([...shown, panel], isFlat);
    if (next) [shown, boxes] = [[...shown, panel], next];
  }
  return { boxes, sheet: wanted.filter((panel) => !shown.includes(panel)), isFlat, text };
}
