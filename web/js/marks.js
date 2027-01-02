// Words and marks over the globe, on one canvas of its own. It is made when something is first drawn, and until then nothing is there.
import { overlap } from "./layout.js";

export const RANKS = ["page", "home", "event", "city"];   // who keeps the place where two would be: the first. "page" is the words and controls
const FACE = 'Inter, -apple-system, system-ui, "Segoe UI", Roboto, sans-serif';

/** The boxes taken in one frame. */
export class Claims {
  #taken = [];
  clear() { this.#taken = []; }
  /** What is taken so far, as { box, rank }. */
  get taken() { return this.#taken.map(({ box, rank }) => ({ box, rank: RANKS[rank] })); }
  /** False if something of the same rank or a higher one is there. One of a lower rank gives way. */
  claim(box, rank, gap = 2) {
    const own = RANKS.indexOf(rank);
    if (own < 0) throw new Error(`Not a rank: ${rank}`);
    const there = this.#taken.filter((other) => overlap(box, other.box, gap));
    // The page's own boxes may lie over each other, as words do on their pane, and all of them count.
    if (own && there.some((other) => other.rank <= own)) return false;
    this.#taken = this.#taken.filter((other) => !there.includes(other));
    this.#taken.push({ box, rank: own });
    return true;
  }
}

export class Marks {
  #claims = new Claims();
  #later = [];
  #widths = new Map();
  #canvas = null; #context = null; #isUsed = false; #wasUsed = false; #page = null;

  /** after: the globe's canvas. page() gives the boxes of the page's own words and controls. */
  constructor(after, page = () => []) { Object.assign(this, { after, page }); }

  begin({ width, height }, opacity = 1) {
    Object.assign(this, { width, height, opacity });
    this.#claims.clear();
    [this.#later, this.#page, this.#isUsed] = [[], null, false];
  }
  /** Runs what was put off, in the order of the ranks, and clears what an earlier frame left. */
  end() {
    for (const rank of RANKS) for (const one of this.#later.filter((one) => one.rank === rank)) one.draw(this);
    if (this.#wasUsed && !this.#isUsed) this.#wipe();
    this.#wasUsed = this.#isUsed;
  }
  /** Has something drawn when those of a higher rank have their places. The sure way for names that must give way. */
  in(rank, draw) { this.#later.push({ rank, draw }); }
  claim(box, rank) {
    if (!this.#page) for (const own of (this.#page = this.page())) this.#claims.claim(own, "page");
    return this.#claims.claim(box, rank);
  }
  /** What is taken so far, as { box, rank }, for names that fade as they come near it. */
  get taken() {
    if (!this.#page) for (const own of (this.#page = this.page())) this.#claims.claim(own, "page");
    return this.#claims.taken;
  }

  #wipe() {
    const ratio = Math.min(globalThis.devicePixelRatio || 1, 2), size = [this.width, this.height].map((side) => Math.max(Math.round(side * ratio), 1));
    if (this.#canvas.width !== size[0] || this.#canvas.height !== size[1]) [this.#canvas.width, this.#canvas.height] = size;
    this.#context.setTransform(1, 0, 0, 1, 0, 0);
    this.#context.clearRect(0, 0, ...size);
    this.#context.scale(ratio, ratio);
    this.#canvas.style.opacity = this.opacity;
  }
  /** The 2D context for this frame, in points of the page, for what text() and mark() cannot do. */
  get context() {
    if (!this.#canvas) {
      this.#canvas = document.createElement("canvas");
      this.#canvas.id = "marks";
      this.#canvas.setAttribute("aria-hidden", "true");
      this.after.after(this.#canvas);
      this.#context = this.#canvas.getContext("2d");
    }
    if (!this.#isUsed) this.#wipe();
    this.#isUsed = true;
    return this.#context;
  }

  static font({ size = 12, weight = 500 } = {}) { return `${weight} ${size}px ${FACE}`; }
  /** How wide words are, worked out once. */
  measure(words, style) {
    const font = Marks.font(style), key = `${font}|${words}`;
    if (!this.#widths.has(key)) {
      const { context } = this;
      context.save();
      context.font = font;
      if (this.#widths.size > 4000) this.#widths.clear();
      this.#widths.set(key, context.measureText(words).width);
      context.restore();
    }
    return this.#widths.get(key);
  }
  /** One line of words with a dark edge, so that it reads over any color. y is its middle. Gives its box. */
  text(words, x, y, { size = 12, weight = 500, color = "rgb(236 244 255)", edge = "rgb(0 0 0 / 0.75)", align = "left", opacity = 1 } = {}) {
    const { context } = this, width = this.measure(words, { size, weight }), left = align === "left" ? x : align === "right" ? x - width : x - width / 2;
    context.save();
    Object.assign(context, { font: Marks.font({ size, weight }), textAlign: "left", textBaseline: "middle", lineJoin: "round", globalAlpha: opacity, lineWidth: 3, strokeStyle: edge, fillStyle: color });
    if (edge) context.strokeText(words, left, y);
    context.fillText(words, left, y);
    context.restore();
    return { left, top: y - size * 0.65, right: left + width, bottom: y + size * 0.65 };
  }
  /** A Path2D around 0, 0, put at a place and made this many times as large. */
  mark(path, x, y, { scale = 1, fill = null, stroke = null, width = 1.5, edge = null, opacity = 1 } = {}) {
    const { context } = this;
    context.save();
    context.translate(x, y);
    context.scale(scale, scale);
    Object.assign(context, { globalAlpha: opacity, lineJoin: "round", lineCap: "round" });
    if (edge) { Object.assign(context, { strokeStyle: edge, lineWidth: (width + 2) / scale }); context.stroke(path); }
    if (fill) { context.fillStyle = fill; context.fill(path); }
    if (stroke) { Object.assign(context, { strokeStyle: stroke, lineWidth: width / scale }); context.stroke(path); }
    context.restore();
  }
}
