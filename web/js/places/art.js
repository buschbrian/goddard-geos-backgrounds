// Pictures of names and dots for the globe, as NameArt in PlacesLayer.swift. Each is drawn once, and then only moved.
import { LOOKS, css } from "../look/style.js";
import { Marks } from "../marks.js";
import { KINDS } from "./names.js";

const HALO = 2, MOST = 900, AT_ONCE = 8;
const styleOf = (kind) => ({ size: KINDS[kind].size, weight: KINDS[kind].weight });

export class Art {
  #pictures = new Map(); #widths = new Map(); #ruler = null; #key = "";

  /** In whole points, as the app has it. */
  measure = (text, kind) => {
    const key = `${kind} ${text}`;
    if (!this.#widths.has(key)) {
      this.#ruler ??= document.createElement("canvas").getContext("2d");
      this.#ruler.font = Marks.font(styleOf(kind));
      this.#widths.set(key, Math.ceil(this.#ruler.measureText(text).width));
    }
    return this.#widths.get(key);
  };

  /** The theme, and how many pixels a point has. Another one starts anew. */
  begin(theme) {
    const ratio = Math.min(devicePixelRatio || 1, 2), key = `${theme} ${ratio}`;
    if (key === this.#key && this.#pictures.size < MOST) return;
    this.#pictures.clear();
    Object.assign(this, { look: LOOKS[theme] ?? LOOKS.night, ratio });
    this.#key = key;
  }
  #make(key, width, height, draw) {
    let one = this.#pictures.get(key);
    if (!one) {
      ++this.made;
      const picture = document.createElement("canvas");
      [picture.width, picture.height] = [width, height].map((side) => Math.ceil(side * this.ratio));
      const context = picture.getContext("2d");
      context.scale(this.ratio, this.ratio);
      draw(context);
      this.#pictures.set(key, (one = { picture, width: picture.width / this.ratio, height: picture.height / this.ratio }));
    }
    return one;
  }
  /** A rim in the color of the page keeps the ink readable over any field, without a box that hides it. */
  name(text, kind) {
    const { height } = KINDS[kind], { page, ink, home } = this.look;
    return this.#make(`${kind} ${text}`, this.measure(text, kind) + 2 * HALO, height + 2 * HALO, (context) => {
      Object.assign(context, { font: Marks.font(styleOf(kind)), textBaseline: "middle", lineJoin: "round", lineWidth: 2 * HALO, strokeStyle: css(page, 0.8), fillStyle: css(kind === "place" ? ink : home) });
      context.strokeText(text, HALO, HALO + height / 2);
      context.fillText(text, HALO, HALO + height / 2);
    });
  }
  dot(kind) {
    const r = KINDS[kind].dot, middle = r + HALO, { page, ink, home } = this.look;
    return this.#make(`dot ${kind}`, 2 * middle, 2 * middle, (context) => {
      for (const [radius, color] of [[middle - 0.5, css(page, 0.8)], [r, css(kind === "place" ? ink : home)]]) {
        context.fillStyle = color;
        context.beginPath();
        context.arc(middle, middle, radius, 0, 2 * Math.PI);
        context.fill();
      }
    });
  }

  /** Whether names are still without their picture. */
  waits = false;
  made = 0;
  /** Draws what Names.update gave. Where many names are new at once, as after a glide, the most important come first and the rest in the next frames. */
  draw(context, shown) {
    this.made = 0;
    this.waits = false;
    const isReady = new Set(shown.filter(({ place, opacity }) => {
      if (!(opacity > 0)) return false;
      if (this.#pictures.has(`${place.isHome ? "home" : "place"} ${place.name}`)) return true;
      if (this.made >= AT_ONCE) return !(this.waits = true);
      return !!this.name(place.name, place.isHome ? "home" : "place");
    }));
    const put = ({ picture, width, height }, x, y, opacity) => {
      context.globalAlpha = opacity;
      context.drawImage(picture, x - width / 2, y - height / 2, width, height);
    };
    context.save();
    // The first is the most important, and is on top.
    for (const one of shown.toReversed()) {
      const { place, x, y, name, note, opacity, dot } = one;
      const kind = place.isHome ? "home" : "place";
      put(this.dot(kind), x, y, dot);
      if (!isReady.has(one)) continue;
      put(this.name(place.name, kind), name.x, name.y, opacity);
      if (note) put(this.name(note.text, "note"), note.x, note.y, opacity);
    }
    context.restore();
  }
}
