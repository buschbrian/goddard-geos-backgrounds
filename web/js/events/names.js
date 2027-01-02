// Which events have a name on the globe, and where it stands: EventsLayer.swift, as arithmetic only. Change it there first.
// The mark is exactly on the reported place, and stays while it is in sight. The name stands off it, clear of the storm's own track, of the home
// and of other events. It is there in full or not at all: where it finds no place, only the mark shows.
// In points of the screen with y down. A box is { left, top, right, bottom }.
import { reach } from "./marks.js";
import { distance, fold, kindsOf } from "./reports.js";

export const MOST = 6;
/** The widest line of a name. */
export const WIDEST = 170;
/** How far a name may stand off, the nearest first. */
const STEPS = [0, 14, 28, 42, 56];
/** The room a name needs to come, and what it needs to stay. Between the two nothing changes, so nothing jumps. */
const COMES = 16, STAYS = 10;
/** From the edge of the globe to a name, and how much of its strength a mark has where it can have one. */
const RIM = 12, FULL = 0.95;
const INK = 1.6, GAP = 0.7, BEAD = 4.2;
/** How much wider than its ink a line's casing is, on each side. */
export const CASING = 1.2;

const clamp = (x, low, high) => Math.min(Math.max(x, low), high);
/** Across or up and down, whichever is more, to the nearest of them. Below 0 they overlap. */
const gap = (a, all) => all.reduce((least, b) => Math.min(least, Math.max(a.left - b.right, b.left - a.right, a.top - b.bottom, b.top - a.bottom)), Infinity);
const long = (one) => Math.hypot(one.to.x - one.from.x, one.to.y - one.from.y);
const along = (a, b, t) => ({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });

/** Lines in pieces small enough for their boxes to follow them. */
function pieces(strokes) {
  return strokes.flatMap((one) => {
    const n = Math.max(Math.ceil(long(one) / 12), 1), wide = one.width / 2 + CASING;
    return Array.from({ length: n }, (_, i) => {
      const p = along(one.from, one.to, i / n), q = along(one.from, one.to, (i + 1) / n);
      return { left: Math.min(p.x, q.x) - wide, top: Math.min(p.y, q.y) - wide, right: Math.max(p.x, q.x) + wide, bottom: Math.max(p.y, q.y) + wide };
    });
  });
}

/** From the mark to the nearest point of its name. Null where they are next to each other. */
function leader(box, { anchor, mark }) {
  const x = clamp(anchor.x, box.left, box.right) - anchor.x, y = clamp(anchor.y, box.top, box.bottom) - anchor.y;
  const far = Math.hypot(x, y), from = (mark.right - mark.left) / 2 + 3;
  if (!(far - 2 > from + 2)) return null;
  const at = (r) => ({ x: anchor.x + (x / far) * r, y: anchor.y + (y / far) * r });
  return { from: at(from), to: at(far - 2), width: 1.2 };
}

/** The globe as it is seen in one frame.
 *  disc: its middle and radius, { x, y, radius }. see(place): { x, y, facing }, where facing is 1 in the middle of the globe and 0 at its edge, or
 *  null on the far side. radius: that of the whole globe, enlarged as much as the ground in the middle of the view is. latitude: of that middle.
 *  screen: a box outside which nothing can be seen, for a globe that is larger than the screen. covers: boxes that hide the globe, such as a menu. */
class View {
  constructor({ disc, see, latitude, radius = disc.radius, screen = null, covers = [] }) { Object.assign(this, { disc, see, latitude, radius, screen, covers }); }

  /** From a box to the nearest edge of the screen, or of what covers it. */
  within(box) {
    const s = this.screen;
    return Math.min(s ? Math.min(box.left - s.left, box.top - s.top, s.right - box.right, s.bottom - box.bottom) : Infinity, gap(box, this.covers));
  }
  /** From the edge of the globe, or of the screen, to the nearest corner. */
  inside(box) {
    const { x, y, radius } = this.disc;
    const far = Math.hypot(Math.max(Math.abs(box.left - x), Math.abs(box.right - x)), Math.max(Math.abs(box.top - y), Math.abs(box.bottom - y)));
    return Math.min(radius - far, this.within(box));
  }

  /** Where things are on the screen: the mark, and a storm's track behind it, as a line with a bead on each report there is room for.
   *  Null when the event is not reported at that time or is not in sight. */
  spot(event, now) {
    const reported = event.place(now), anchor = reported?.strength > 0 ? this.see(reported.point) : null, { disc } = this;
    if (!anchor) return null;
    const around = reach(event.mark(now)), out = (p) => Math.hypot(p.x - disc.x, p.y - disc.y);
    const mark = { left: anchor.x - around, top: anchor.y - around, right: anchor.x + around, bottom: anchor.y + around };
    const strength = Math.min(reported.strength, (anchor.facing - 0.1) / 0.1, (disc.radius - around - out(anchor)) / 8, this.within(mark) / 8);
    if (!(strength > 0)) return null;

    /** Inside the globe, and for the line not under the mark either. */
    const clip = (a, b, width) => {
      const d = { x: b.x - a.x, y: b.y - a.y }, square = d.x * d.x + d.y * d.y;
      if (!(square > 0)) return [];
      /** The part of the line that is in a circle. */
      const part = (middle, r) => {
        const p = { x: a.x - middle.x, y: a.y - middle.y }, half = (p.x * d.x + p.y * d.y) / square, root = half * half - (p.x * p.x + p.y * p.y - r * r) / square;
        if (!(root > 0)) return null;
        const from = Math.max(-half - Math.sqrt(root), 0), to = Math.min(-half + Math.sqrt(root), 1);
        return from < to ? [from, to] : null;
      };
      const all = part(disc, disc.radius - 4), hidden = all && part(anchor, around - 3.5);
      if (!all) return [];
      const shown = hidden ? [[all[0], Math.min(all[1], hidden[0])], [Math.max(all[0], hidden[1]), all[1]]].filter(([from, to]) => from < to) : [all];
      return shown.map(([from, to]) => ({ from: along(a, b, from), to: along(a, b, to), width }));
    };
    const seen = (all, width) => all.flatMap(([from, to]) => { const a = this.see(from), b = a && this.see(to); return b ? clip(a, b, width) : []; });
    /** Each part begins and ends with half a space, so that parts join evenly. */
    const dashed = (one) => {
      const n = Math.max(Math.round(long(one) / 7), 1);
      return Array.from({ length: n }, (_, i) => ({ from: along(one.from, one.to, (i + 0.25) / n), to: along(one.from, one.to, (i + 0.75) / n), width: one.width }));
    };
    // Thin and dashed where reports are missing.
    const line = [...seen(event.line(now, true), GAP).flatMap(dashed), ...seen(event.line(now), INK)];

    // First those that are apart on the globe itself, counted from the first report, so that the same ones show as it turns. Then on the screen.
    const apart = 10, track = event.track(now), beads = [];
    for (const place of track.length ? event.beads(apart / this.radius) : []) {
      const age = track.find((one) => distance(one.place, place) === 0)?.age, at = age === undefined ? null : this.see(place);
      if (!at) continue;
      // It grows out of the line at the edge of the globe, and shrinks into it at the end of the tail.
      const share = Math.min((disc.radius - 4 - out(at)) / 6, (1 - age) * 10, 1), width = INK + (BEAD - INK) * share;
      if (!(share > 0) || !(Math.hypot(at.x - anchor.x, at.y - anchor.y) > around + width / 2 + 1) || beads.some(({ from }) => Math.hypot(from.x - at.x, from.y - at.y) < apart)) continue;
      beads.push({ from: { x: at.x, y: at.y }, to: { x: at.x, y: at.y }, width });
    }
    return { anchor: { x: anchor.x, y: anchor.y }, mark, line, beads, pieces: pieces([...line, ...beads]), strength };
  }

  /** The middle of a name is over or under the mark. Near the edge of the globe it holds back, and a name is fit for its place until its mark
   *  is past its end. How much is left till then comes with the box. */
  place({ width, height }, { mark }, { side, off }) {
    const away = 3 + off, x = (mark.left + mark.right) / 2, y = (mark.top + mark.bottom) / 2, boxed = (left, top) => ({ left, top, right: left + width, bottom: top + height });
    if (side === "left" || side === "right") {
      const box = boxed(side === "left" ? mark.left - away - width : mark.right + away, y - height / 2);
      return { box, left: this.inside(box) - RIM };
    }
    const { disc, screen } = this, top = side === "below" ? mark.bottom + away : mark.top - away - height;
    const far = Math.max(Math.abs(top - disc.y), Math.abs(top + height - disc.y)), deep = disc.radius - RIM;
    const room = Math.sqrt(Math.max(deep * deep - far * far, 0)) - width / 2;
    let middle = clamp(x, disc.x - Math.max(room, 0), disc.x + Math.max(room, 0)), least = room;
    if (screen) {
      middle = clamp(middle, screen.left + RIM + width / 2, screen.right - RIM - width / 2);
      const isOut = Math.abs(middle - disc.x) > Math.max(room, 0) + 1e-6;
      least = isOut ? -1 : Math.min(least, top - screen.top - RIM, screen.bottom - RIM - top - height);
    }
    const box = boxed(middle - width / 2, top);
    return { box, left: Math.min(least, gap(box, this.covers) - RIM, width / 2 - Math.abs(middle - x)) };
  }
}

/** The names on the globe, from frame to frame. */
export class Names {
  #held = [];          // in use, the longest shown first
  #gone = new Set();   // left because another came too close. They stay away until their time or place is over
  #blocks = new Map();
  #wanted = [];
  #events = null;
  #layers = null;
  #last = null;
  #wasMoving = false;
  strength = 1;

  /** type: how the words are set, as { kind: { height, width(text) }, name: { height, width(text) } } in points. */
  constructor(type) { this.type = type; }

  /** The events that the layers on screen can have, those to choose first at the front. */
  get wanted() { return this.#wanted; }

  /** Whether the next frame differs though neither the globe nor the time moves: a name comes, goes or is about to move. */
  get isSettling() { return this.strength > 0 && this.#held.some((label) => label.isLeaving || label.moves || label.alpha < 1 || (label.choice && label.said < 1)); }

  /** What one frame shows. frame: { events, layers, time, secondsPerDay, strength, view, isMoving, kept }
   *  events: in the app's order. layers: their names. time: of the data, in milliseconds. strength: of the field, 0 where there is none, for a name never
   *  shows without the field it explains. view: what View takes. isMoving: on a glide, during which names go. kept: the box of the home's name.
   *  clock: seconds of a real clock. Without one there is no later frame, so nothing fades in. */
  update({ events, layers, time, secondsPerDay = 8, strength = 1, view, isMoving = false, kept = null }, clock = null) {
    const elapsed = clock === null ? null : clamp(clock - (this.#last ?? clock), 0, 0.25), isSame = layers.join() === this.#layers?.join();
    this.#last = clock;
    if (!isSame || events !== this.#events) {
      if (!isSame) this.#held = [];
      [this.#layers, this.#events] = [[...layers], events];
      const kinds = kindsOf(layers);
      this.#wanted = events.filter((event) => kinds.includes(event.kind));
      this.#gone.clear();
      this.#held = this.#held.filter((label) => (label.event = this.#wanted.find((event) => event.id === label.event.id && event.name === label.event.name)));
    }
    this.strength = strength;
    if (!(strength > 0)) return;
    const sight = new View(view), homes = kept ? [kept] : [];
    // Those that left for a glide may come back after it.
    if (isMoving !== this.#wasMoving) this.#gone.clear();
    this.#wasMoving = isMoving;

    this.#held = this.#held.filter((label) => label.event.isReadable(secondsPerDay) && (label.spot = sight.spot(label.event, time)));
    // Turning brings events together. The newer one moves its name, goes on without it, or leaves, before they touch.
    this.#held.forEach((label, i) => {
      const others = room(this.#held.slice(0, i)), between = gap(label.spot.mark, others.solid);
      if (between < STAYS || isMoving) [label.isLeaving, label.comesBack] = [true, isMoving];
      if (label.choice) {
        label.box = sight.place(label.block, label.spot, label.choice).box;
        if (!label.moves && (label.spot.strength < FULL || !isClear(sight, label, label.choice, others, homes, STAYS))) [label.moves, label.room] = [true, Math.min(label.room + 12, 40)];
        if (label.moves && !label.isLeaving) {
          label.said = elapsed === null ? 0 : Math.max(label.said - elapsed / 0.3, 0);
          if (label.said === 0) [label.choice, label.box, label.moves] = [null, null, false];
        }
      }
      const choice = label.choice || label.isLeaving ? null : choose(sight, label, others, homes);
      // It starts to show in the next frame, so that it is never seen in two places.
      if (choice) [label.choice, label.box, label.said] = [choice, sight.place(label.block, label.spot, choice).box, elapsed === null ? 1 : 0];
      else if (label.choice && !label.moves && !label.isLeaving) label.said = elapsed === null ? 1 : Math.min(label.said + elapsed / 0.4, 1);
      label.alpha = elapsed === null ? +!label.isLeaving : clamp(label.alpha + elapsed / (label.isLeaving ? -0.3 : 0.6), 0, 1);
      const share = (space) => clamp(space / 10, 0, 1);
      label.markOpacity = label.spot.strength * label.alpha * share(between);
      if (!label.choice) return void (label.wordsOpacity = 0);
      // All of these are 1 where the name may stay, and only hurry one that is already leaving.
      const near = Math.min(gap(label.box, others.solid), gap(label.box, [...label.spot.pieces, ...homes]) * 2, sight.inside(label.box) - 2);
      label.wordsOpacity = label.alpha * label.said * Math.min(label.spot.strength / FULL, 1) * share(near);
    });
    this.#held = this.#held.filter((label) => {
      if (!label.isLeaving || label.alpha > 0) return true;
      if (!label.comesBack) this.#gone.add(label.event.id);
      return false;
    });

    for (const event of isMoving ? [] : this.#wanted) {
      if (this.#held.length === MOST && !this.#gone.size) break;
      if (!event.isReadable(secondsPerDay) || this.#held.some((label) => label.event.id === event.id)) continue;
      const spot = sight.spot(event, time);
      if (!spot) { this.#gone.delete(event.id); continue; }
      // Neighboring fires often share one name, which is worth saying once.
      if (this.#held.length === MOST || this.#gone.has(event.id) || this.#held.some((label) => label.event.name === event.name)) continue;
      const others = room(this.#held);
      if (gap(spot.mark, others.solid) < COMES) continue;
      // The room it needs to come is more each time it had to move, so that it does not hop from place to place where events are close.
      const label = { event, spot, block: this.#block(event), room: COMES, moves: false, isLeaving: false, comesBack: false, box: null };
      label.choice = choose(sight, label, others, homes);
      // Where only other events are in the way of its name, one that can have a name goes first.
      if (!label.choice && choose(sight, label, { solid: [], tracks: [] }, homes)) continue;
      label.alpha = elapsed === null ? 1 : 0;
      label.said = label.choice ? 1 : 0;
      label.markOpacity = spot.strength * label.alpha;
      label.wordsOpacity = label.choice ? label.alpha : 0;
      if (label.choice) label.box = sight.place(label.block, spot, label.choice).box;
      this.#held.push(label);
    }
    for (const label of this.#held) label.mark = label.event.mark(time);
  }

  /** What to draw, the longest shown first, each as { event, mark, anchor, box, opacity, markOpacity, line, beads, leader, words, boxes }.
   *  line and beads are strokes with round ends, { from, to, width }, and go under every mark and name with markOpacity: first all their casings,
   *  CASING wider on each side, then their ink. The leader goes with opacity. words: { text, type, x, y } with the middle of each line.
   *  boxes: the mark's and the track's, which need room too. */
  get shown() {
    return this.#held.map(({ event, mark, spot, box, block, choice, wordsOpacity, markOpacity }) => ({
      event, mark, anchor: spot.anchor, box, opacity: wordsOpacity * this.strength, markOpacity: markOpacity * this.strength,
      line: spot.line, beads: spot.beads, leader: choice && leader(box, spot), words: choice ? this.#words(box, block, choice) : [], boxes: [spot.mark, ...spot.pieces],
    }));
  }

  #words(box, { lines, width }, { side }) {
    // Against the mark where the name is beside it.
    const lean = { left: 1, right: -1 }[side] ?? 0;
    let top = box.top;
    return lines.map((one) => {
      const { height } = this.type[one.type];
      top += height;
      return { text: one.text, type: one.type, x: (box.left + box.right) / 2 + ((width - one.width) / 2) * lean, y: top - height / 2 };
    });
  }

  /** The words of an event as they are set. */
  #block(event) {
    if (!this.#blocks.has(event.name)) {
      const { kind, name } = this.type, { words } = event;
      const lines = [{ text: words.kind, type: "kind", width: kind.width(words.kind) }, ...fold(words.name, WIDEST, name.width).map((text) => ({ text, type: "name", width: name.width(text) }))];
      this.#blocks.set(event.name, { lines, width: Math.max(...lines.map((line) => line.width)), height: kind.height + (lines.length - 1) * name.height });
    }
    return this.#blocks.get(event.name);
  }
}

const room = (labels) => ({ solid: labels.flatMap((label) => (label.choice ? [label.box, label.spot.mark] : [label.spot.mark])), tracks: labels.flatMap((label) => label.spot.pieces) });

function isClear(sight, { block, spot }, choice, others, homes, space) {
  const { box, left } = sight.place(block, spot, choice), comes = space > STAYS;
  if (left < (comes ? 4 : 0) || gap(box, others.solid) < space || gap(box, [...spot.pieces, ...others.tracks, ...homes]) < space * 0.6) return false;
  // From a mark that is over the home's name, the line has to cross it.
  const crossed = [...others.solid, ...homes.filter((home) => gap(home, [spot.mark]) >= 0)], line = leader(box, spot);
  return !line || pieces([line]).every((piece) => gap(piece, crossed) >= (comes ? 3 : 0));
}

/** The nearest place for a name that has the room, toward the middle of the globe where there is a choice. Null where there is none. */
function choose(sight, label, others, homes) {
  if (label.spot.strength < 1) return null;
  const isNorth = label.event.spans[0].fixes[0].place[1] > Math.sin(sight.latitude * (Math.PI / 180)), isRight = label.spot.anchor.x > sight.disc.x;
  const sides = [...(isNorth ? ["below", "above"] : ["above", "below"]), ...(isRight ? ["left", "right"] : ["right", "left"])];
  for (const off of STEPS) for (const side of sides) if (isClear(sight, label, { side, off }, others, homes, label.room)) return { side, off };
  return null;
}
