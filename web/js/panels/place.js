// Which panels stand beside the globe and where, in CSS points from the top left. The globe never moves for them: what has no room goes to the menu.
// From Arrangement.swift and Layout.swift. Left: what is shown, how to read it, how it is made. Right: when, how much, the 30 days.

/** In the order of the menu. Dataset Details is off unless chosen. */
export const PANELS = { dataset: "Dataset", details: "Dataset Details", date: "Date", legend: "Legend", numbers: "Global Numbers", chart: "30-Day Chart", timeline: "Timeline", method: "How It Is Made", sources: "Sources" };
/** The two sides of each row can change places. */
export const ROWS = { top: "Dataset and Date", middle: "Legend and Numbers", bottom: "Sources and Timeline" };
export const TEXT = { small: 0.8, standard: 1, large: 1.2 }, GLOBE = { small: 0.7, medium: 0.85, full: 1 };

export const MARGIN = 24;
const TOP = 20, CLEAR = 12, GAP = 24, LEAST = 90;
/** The chart and the timeline are one pane, and so are the dataset and its details. This is between their halves, as in css/panels.css. */
export const INSIDE = 12;
// The order within a stack is from the edge of the screen in. The first in FIRST gets its room first. "credit" is the short form of the sources, which always stays.
const SIDES = { left: { top: ["dataset", "details"], middle: "legend", bottom: ["sources", "credit", "method"] }, right: { top: ["date"], middle: "numbers", bottom: ["timeline", "chart"] } };
const FIRST = ["date", "legend", "dataset", "sources", "numbers", "method", "timeline", "chart", "details"];
const isJoined = (a, b) => [["dataset", "details"], ["chart", "timeline"]].some((pair) => pair.includes(a) && pair.includes(b));

const meets = (a, b, by) => a.x < b.x + b.width + by && b.x < a.x + a.width + by && a.y < b.y + b.height + by && b.y < a.y + a.height + by;
const clears = (box, { x, y, radius }) => Math.hypot(Math.max(box.x - x, x - box.x - box.width, 0), Math.max(box.y - y, y - box.y - box.height, 0)) >= radius + CLEAR;

/** screen: its width and height. disc: the globe as the page has put it. sizes: of each panel, of "flat", the legend lying down, and of "credit".
 *  hidden: panels turned off. swapped: rows the other way around. taken: boxes of the buttons and whatever else is there.
 *  Gives the boxes, which panels wait in the menu, and whether the legend lies flat. */
export function place(screen, disc, sizes, { hidden = ["details"], swapped = [], taken = [] } = {}) {
  const wanted = FIRST.filter((panel) => !hidden.includes(panel));
  const isFree = (box) => box.x >= 0 && box.y >= 0 && box.x + box.width <= screen.width && box.y + box.height <= screen.height && clears(box, disc) && !taken.some((other) => meets(box, other, CLEAR));
  const isLeft = (side, row) => (side === "left") !== swapped.includes(row);
  let isStacked = false;
  /** Everything in its place, or nothing if that is too much. */
  function arrange(panels, isFlat, mustFit = true, isOneStack = isStacked) {
    const boxes = {}, all = panels.includes("sources") ? panels : [...panels, "credit"];
    for (const left of [true, false]) {
      const box = (panel, y) => {
        const { width, height } = sizes[panel === "legend" && isFlat ? "flat" : panel];
        return { x: left ? MARGIN : screen.width - MARGIN - width, y, width, height };
      };
      const stack = (row) => Object.entries(SIDES).filter(([side]) => isLeft(side, row) === left).flatMap(([, its]) => its[row]).filter((panel) => all.includes(panel));
      const upper = isOneStack ? (left === isLeft("left", "top") ? [...SIDES.left.top, "date"].filter((panel) => all.includes(panel)) : []) : stack("top");
      const gap = (a, b) => (!a ? 0 : isJoined(a, b) ? INSIDE : GAP);
      let top = TOP, foot = screen.height - TOP, last = null;
      for (const panel of upper) {
        const at = box(panel, top + gap(last, panel));
        for (const other of taken) if (meets(at, other, CLEAR)) at.y = Math.max(at.y, other.y + other.height + CLEAR);
        boxes[panel] = at;
        [top, last] = [at.y + at.height, panel];
      }
      if (last) top += GAP;
      last = null;
      const middle = stack("middle")[0], lower = stack("bottom");
      for (const panel of isFlat && middle === "legend" ? [...lower, "legend"] : lower) {
        const at = box(panel, 0);
        at.y = foot - gap(last, panel) - at.height;
        for (const other of taken.toSorted((a, b) => b.y - a.y)) if (meets(at, other, CLEAR)) at.y = Math.min(at.y, other.y - CLEAR - at.height);
        boxes[panel] = at;
        [foot, last] = [at.y, panel];
      }
      if (last) foot -= GAP;
      if (middle && !(isFlat && middle === "legend")) {
        const at = box(middle, 0);
        at.y = Math.max(Math.min(disc.y - at.height / 2, foot - at.height), top);
        // So near to what stands under it, it joins that column.
        if (middle === "legend" && last && foot - at.height - at.y < 80) at.y = Math.max(foot - at.height, top);
        // On a tall screen the numbers stand under the date instead.
        if (middle === "numbers" && !isFree(at)) at.y = top;
        boxes[middle] = at;
      }
    }
    // The credit is there in any case, so what reaches the globe of it, such as another part's lines, keeps no panel away.
    const own = Object.values(boxes), isPlaced = ([panel, box]) => panel === "credit" || isFree(box);
    return !mustFit || (Object.entries(boxes).every(isPlaced) && !own.some((one, i) => own.slice(i + 1).some((other) => meets(one, other, INSIDE - 1)))) ? boxes : null;
  }
  // The date is always there: where its own corner has no room, as on a low window, under the dataset.
  isStacked = wanted.includes("date") && !arrange(["date"], false);
  // Upright beside the globe if it can be, else flat in the corner, as on the Mac.
  const isFlat = wanted.includes("legend") && !arrange(wanted.filter((panel) => ["date", "legend", ...(isStacked ? ["dataset"] : [])].includes(panel)), false);
  // The credit is there whatever else has room.
  let shown = [], boxes = arrange([], isFlat, false);
  for (const panel of wanted) {
    const next = arrange([...shown, panel], isFlat);
    if (next) [shown, boxes] = [[...shown, panel], next];
  }
  // A low window has room for the timeline alone, as wide as what the controls leave beside them.
  if (wanted.includes("timeline") && !boxes.timeline && taken.length) {
    const { height } = sizes.timeline, bar = taken[0], y = bar.y + bar.height - height, right = bar.x - CLEAR;
    const box = { x: MARGIN, y, width: Math.min(right - MARGIN, sizes.timeline.width), height };
    if (box.width >= LEAST && isFree(box) && !Object.values(boxes).some((other) => meets(box, other, INSIDE - 1))) { boxes.timeline = box; shown.push("timeline"); }
  }
  return { boxes, sheet: wanted.filter((panel) => !shown.includes(panel)), isFlat };
}

/** Where the tour's own panel goes: at the foot between what stands left and right, or, without room there, over the credit, which is then said elsewhere.
 *  boxes: what it may not lie on. credit: its box. It grows upward from bottom, and tall is about as high as it gets. */
export function seat(screen, boxes, credit, { widest = 560, least = 360, tall = 190 } = {}) {
  const bottom = screen.height - TOP, near = boxes.filter((box) => box.y < bottom && box.y + box.height > bottom - tall), isLeft = (box) => box.x + box.width / 2 < screen.width / 2;
  const left = Math.max(0, ...near.filter(isLeft).map((box) => box.x + box.width)) + CLEAR, right = Math.min(screen.width, ...near.filter((box) => !isLeft(box)).map((box) => box.x)) - CLEAR;
  const width = Math.min(right - left, widest);
  if (width >= least) return { x: Math.min(Math.max((screen.width - width) / 2, left), right - width), bottom, width };
  return { x: credit.x - 12, bottom: credit.y + credit.height, width: Math.min(Math.max(credit.width + 24, least), screen.width - 2 * credit.x + 24) };
}
