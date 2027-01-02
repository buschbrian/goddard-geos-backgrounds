// The glass of the menu, the controls and the panels: every element with data-glass. glass.js draws it with the globe, which it bends, and
// css/glass.css where that cannot be: before it is ready, while the globe fades, and, solid, for those who ask for less to see through.
import { Glass, watchPlain } from "./glass.js";
import { hole, lookOf } from "./lens.js";

let glass = null, drawn = "", isStale = true;
const keyOf = (panes) => panes.flatMap(({ x, y, width, height, radius, opacity }) => [x, y, width, height, radius, opacity]).join();

function opacityOf(element) {
  let all = 1;
  for (let one = element; one && one !== document.body; one = one.parentElement) all *= +getComputedStyle(one).opacity;
  return all;
}
const isOver = ({ kind }) => kind === "menu" || kind === "list";   // those that lie over the rest of the page
/** The panes that can be seen, those over others last, in points of the page: the box, the radius of the corners, how far faded in, and the kind, such as "menu" or "button". */
function regions() {
  return [...document.querySelectorAll("[data-glass]")].filter((element) => element.checkVisibility({ visibilityProperty: true })).map((element) => {
    const { left, top, width, height } = element.getBoundingClientRect();
    return { element, kind: element.dataset.glass, x: left, y: top, width, height, radius: Math.min(parseFloat(getComputedStyle(element).borderTopLeftRadius) || 0, width / 2, height / 2), opacity: opacityOf(element) };
  }).filter(({ width, height, opacity }) => width > 0 && height > 0 && opacity > 0).sort((a, b) => isOver(a) - isOver(b));
}

/** The colors of the page's theme. Read before the next frame is drawn, when every part has heard of the new one. */
function color() {
  isStale = false;
  const style = getComputedStyle(document.body);
  glass.look = lookOf(style.getPropertyValue("--tint"), style.getPropertyValue("--light"));
}

const WORDS = ["marks", "left", "right", "tour", "bar"];
/** The globe is seen through the glass, and the page's words are not: they lie over the canvas, so they would stand unbent among the menu's own. */
function cover(panes) {
  const over = panes.filter(isOver);
  for (const name of WORDS) {
    const element = document.getElementById(name) ?? document.querySelector(`[data-slot=${name}]`), box = element?.getBoundingClientRect();
    if (!box) continue;
    const path = hole(box, over);
    if (element.style.clipPath !== path && (path || element.style.clipPath)) element.style.clipPath = path;
  }
}

/** While the page is paused nothing else asks for a frame when a pane comes, goes, or takes another size or place without an animation. */
function watchPanes(page) {
  const check = () => { if (glass.isActive && page.clock.paused && keyOf(regions()) !== drawn) page.redraw(); };
  const sizes = new ResizeObserver(check), seen = new WeakSet();
  const look = () => {
    for (const pane of document.querySelectorAll("[data-glass]")) if (!seen.has(pane)) { seen.add(pane); sizes.observe(pane); }
    check();
  };
  new MutationObserver(look).observe(document.body, { subtree: true, childList: true, attributes: true, attributeFilter: ["hidden", "class"] });
  look();
}

export default {
  id: "glass",
  options: [],
  async mount(page) {
    page.glass = { regions };
    const { device, format } = page.globe;
    try {
      glass = await Glass.make(device, format);
    } catch (error) {
      return console.warn("The page's own glass is shown.", error);
    }
    page.globe.setPost({
      prepare(size) {
        if (isStale) color();
        const panes = regions();
        drawn = keyOf(panes);
        cover(panes);
        glass.set(panes, size);
      },
      get isActive() { return glass.isActive; },
      get target() { return glass.target; },
      draw: (encoder, view) => glass.draw(encoder, view),
    });
    watchPlain((isPlain) => { glass.isPlain = isPlain; page.redraw(); });
    watchPanes(page);
  },
  look() { isStale = true; },
};
