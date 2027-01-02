// Which names of cities show, where and how strongly, as PlacesLayer.swift has it. Change it there first. In points, with y down.
// Nothing is drawn here. The names of the app's satellites, which others give way to, are not in the browser.
import { isSame } from "./cities.js";

/** size and weight of the letters, the height of a line, and the radius of the dot, as in MapClass.swift. The note has digits of one width. */
export const KINDS = {
  place: { size: 13, weight: 500, height: 16, dot: 2.5 },
  home: { size: 15, weight: 600, height: 18, dot: 4 },
  note: { size: 13, weight: 500, height: 16, isTabular: true },
};
const FADE = 0.35, APART = 8;
/** A name needs more room to come than to stay, so it does not come and go at the edge of another. */
const COME = 12, STAY = 6;
/** Where a name stands at its dot: side 0 is the usual one, over or under it, 1 the other of the two, 2 the right and 3 the left. */
const USUAL = { side: 0, off: 0 }, STANDS = [0, 8, 16].flatMap((off) => [0, 1, 2, 3].map((side) => ({ side, off })));
const isThere = (a, b) => a.side === b.side && a.off === b.off;

const grown = (b, by) => ({ x: b.x - by, y: b.y - by, width: b.width + 2 * by, height: b.height + 2 * by });
const meet = (a, b) => a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height;
/** Across or up and down, whichever is more. Below 0 they overlap. */
export const gap = (a, b) => Math.max(a.x - b.x - b.width, b.x - a.x - a.width, a.y - b.y - b.height, b.y - a.y - a.height);
function union(a, b) {
  const x = Math.min(a.x, b.x), y = Math.min(a.y, b.y);
  return { x, y, width: Math.max(a.x + a.width, b.x + b.width) - x, height: Math.max(a.y + a.height, b.y + b.height) - y };
}

/** A look is where the globe is seen from now:
 *  { x, y, radius } the disc, { distance, latitude } of the camera, see(point) -> { x, y, facing } or null on the far side,
 *  { width, height } of the screen where the disc reaches past it, and during a visit "usual", the latitude it is seen from otherwise.
 *  A visit is { place, share, isLeaving, isMoving, showsPlace }, as Flight.View, while the view goes to a city, stays and comes back.
 *  An event is { box, opacity, marks, markOpacity }: its words, and the boxes of its symbol and then of its track. */
export class Names {
  /** { text, widest }, which stands under the home's name, or null. */
  note = null;
  #marks;       // { place, kind, name: width }
  #crowded;
  #measure;
  #fades;       // how far each name has faded in, whether it has its place, and that place
  #turns;       // only for the home and the city visited, whose names go to another side where the symbol of an event needs the place
  #last;
  #count = 0;   // of what stood in the way in the last frame
  isFading = false;   // another frame is needed, though the globe stands still
  #settling = 0;   // seconds after a visit in which names still take their time

  /** measure(text, kind) gives a width, which is asked for once for each name. A person's own cities come first, the home before the others. */
  constructor({ cities, own = [], isCrowded = false, measure }) {
    const first = [...own.filter((one) => one.isHome), ...own.filter((one) => !one.isHome)], names = new Set(own.map((one) => one.name));
    this.#marks = [...first, ...cities.filter((city) => !names.has(city.name))].map((place) => ({ place, kind: place.isHome ? "home" : "place", width: null }));
    this.#crowded = isCrowded;
    this.#measure = measure;
    this.#fades = this.#marks.map(() => ({ value: 0, isOn: false, box: null }));
    this.#turns = this.#marks.map(() => ({ at: USUAL, next: null, value: 1 }));
  }

  #width(mark) { return (mark.width ??= this.#measure(mark.place.name, mark.kind)); }

  /** Whether a box this size is ever fully on the globe, which it is most nearly with its city straight ahead. */
  #fits({ place, kind }, latitude, look, width, height) {
    const away = (place.latitude - latitude) * (Math.PI / 180), z = Math.cos(away), { distance, radius } = look;
    if (z <= 1 / distance) return false;
    const up = (radius * Math.sqrt(distance * distance - 1) * Math.sin(away)) / (distance - z), reach = KINDS[kind].dot + 3;
    const top = place.isSouth ? reach - up : -up - reach - height;
    return Math.hypot(width / 2, Math.max(Math.abs(top), Math.abs(top + height))) <= radius - 20;
  }

  /** The room a name takes. With a value under it, the name and the value are one box for every rule here.
   *  Where that box could never show, even with its city in the middle, the name stays and the value goes. It must not take the name with it. */
  #size(mark, look, visit) {
    const named = this.#width(mark), { height } = KINDS[mark.kind], { place } = mark;
    if (!place.isHome || !this.note) return { width: named, height, hasNote: false };
    const width = Math.max(named, this.#measure(this.note.widest, "note"), this.#measure(this.note.text, "note")), both = height + KINDS.note.height;
    // A visit brings its city to the middle, whatever the view was. On the way back the value stays until the name has faded.
    const isNear = !!visit && (visit.showsPlace || (visit.isLeaving && visit.share > 0.5)) && isSame(place, visit.place);
    return this.#fits(mark, isNear ? place.latitude : look.usual ?? look.latitude, look, width, both) ? { width, height: both, hasNote: true } : { width: named, height, hasNote: false };
  }

  /** The name, which slides from the right of its dot to the left as the globe turns, so it needs no jump to stay inside. And both together. */
  #room(mark, anchor, look, visit, { side, off }) {
    const reach = KINDS[mark.kind].dot + 3 + off, { width, height, hasNote } = this.#size(mark, look, visit), along = (anchor.x - look.x) / look.radius;
    const x = side < 2 ? anchor.x - (width * (along + 1)) / 2 : side === 2 ? anchor.x + reach : anchor.x - reach - width;
    const y = side > 1 ? anchor.y - height / 2 : mark.place.isSouth === (side === 0) ? anchor.y + reach : anchor.y - reach - height;
    const box = { x, y, width, height };
    return { box, whole: union(box, { x: anchor.x - 4, y: anchor.y - 4, width: 8, height: 8 }), hasNote };
  }

  /** Names fade near the edge of the globe, and of the screen. */
  #strength(box, facing, look) {
    const x = Math.max(Math.abs(box.x - look.x), Math.abs(box.x + box.width - look.x)), y = Math.max(Math.abs(box.y - look.y), Math.abs(box.y + box.height - look.y));
    const inside = look.width === undefined ? Infinity : Math.min(box.x, box.y, look.width - box.x - box.width, look.height - box.y - box.height);
    return Math.min((look.radius - 10 - Math.hypot(x, y)) / 10, (facing - 0.2) / 0.06, inside / 10, 1);
  }

  #visited(visit) { return !visit || visit.isLeaving ? -1 : this.#marks.findIndex(({ place }) => isSame(place, visit.place)); }

  /** What events make room for: the name of the home, or on a visit, from shortly before it gets there, that of the city visited. Null for nothing. */
  kept(look, visit = null) {
    const [home] = this.#marks;
    if (!visit && home?.place.isHome) {
      const anchor = look.see(home.place.point);
      if (!anchor) return null;
      const { at, next } = this.#turns[0], room = this.#room(home, anchor, look, null, at);
      if (!(this.#strength(room.box, anchor.facing, look) > 0)) return null;
      return next ? union(room.whole, this.#room(home, anchor, look, null, next).whole) : room.whole;
    }
    const i = visit?.showsPlace ? this.#visited(visit) : -1;
    if (i < 0) return null;
    const mark = this.#marks[i], { at, next } = this.#turns[i];
    if (!isThere(at, USUAL) || next) return [at, next].filter(Boolean).map((stand) => this.#room(mark, look, look, visit, stand).whole).reduce(union);
    const reach = KINDS[mark.kind].dot + 3, { width, height } = this.#size(mark, look, visit);
    return { x: look.x - width / 2, y: mark.place.isSouth ? look.y - 8 : look.y - reach - height, width, height: reach + height + 8 };
  }

  /** The symbol of an event is never hidden, so the name of the home, or of the city visited, goes to a side without one, and without a track
   *  where there is such a side. It goes back when its usual side is free. True when names of events have to make room for it anew. */
  giveWay(look, events, { visit = null, at = null } = {}) {
    if (visit?.isMoving) return false;
    const first = visit ? this.#visited(visit) : this.#marks[0]?.place.isHome ? 0 : -1, held = events.filter((event) => event.markOpacity > 0);
    let isNew = false;
    this.#marks.forEach((mark, i) => {
      const turn = this.#turns[i];
      if (i !== first && isThere(turn.at, USUAL) && !turn.next) return;
      const now = turn.next ?? turn.at, anchor = look.see(mark.place.point);
      if (!anchor) return void (this.#turns[i] = { at: USUAL, next: null, value: 1 });
      const symbols = i === first ? held.flatMap((event) => event.marks.slice(0, 1)) : [], tracks = i === first ? held.flatMap((event) => event.marks.slice(1)) : [];
      const box = (stand) => this.#room(mark, anchor, look, visit, stand).box, strong = (stand) => this.#strength(box(stand), anchor.facing, look);
      // As near the middle of the globe as its usual place, and with that much room.
      const has = (stand, room, all) => Math.min(...all.map((other) => gap(other, box(stand)))) >= room && strong(stand) >= Math.min(strong(USUAL), 1);
      const every = [...symbols, ...tracks];
      const to = has(USUAL, isThere(now, USUAL) ? 1 : 8, every) ? USUAL : has(now, 1, every) ? now
        : STANDS.find((stand) => has(stand, 5, every)) ?? (has(now, 1, symbols) ? now : STANDS.find((stand) => has(stand, 3, symbols)) ?? now);
      if (isThere(to, now)) return;
      isNew = true;
      // A name fades before it moves.
      this.#turns[i] = at === null || this.#last === undefined || this.#fades[i].value === 0 ? { at: to, next: null, value: 1 }
        : isThere(to, turn.at) ? { at: to, next: null, value: turn.value } : { at: turn.at, next: to, value: turn.value };
    });
    return isNew;
  }

  /** The names that show, the most important first: { place, x, y, box, opacity, dot, name: { x, y }, note }. x and y are those of the dot and of the
   *  middle of the words, opacity is that of the words and dot that of the dot. at is a time in seconds; without one, as in a still, every name is there at once.
   *  Every strength follows from where the globe is, so names fade as they meet and never blink. Home comes first, then events, then cities.
   *  Only a crowded list needs the time. During a visit names take turns as in a crowded list, and the city visited comes first.
   *  blocks are boxes that no name may be in, such as the page's own words, which the app's globe never reaches. */
  update(look, { visit = null, events = [], blocks = [], at = null } = {}) {
    // An event's name, its mark and its track each need their own room, and more than a city does, or its name and a city's read as one.
    const held = events.flatMap((event) => [...(event.opacity > 0 ? [{ box: event.box, strength: event.opacity }] : []), ...event.marks.map((box) => ({ box, strength: event.markOpacity }))])
      .map(({ box, strength }) => ({ box: grown(box, APART), strength }));
    const passed = at === null || this.#last === undefined ? Infinity : at - this.#last, step = passed < 0 || passed > 1 ? 1 : passed / FADE;
    this.#last = at ?? undefined;
    // What comes or goes at once, as a menu does, leaves the names their time too.
    this.#settling = visit || this.#count !== events.length + blocks.length ? 1 : Math.max(this.#settling - passed, 0);
    this.#count = events.length + blocks.length;
    this.isFading = false;
    const takesTurns = this.#crowded || !!visit, first = this.#visited(visit), shown = [], fades = this.#fades;
    const order = this.#marks.map((_, n) => (first < 0 ? n : n === 0 ? first : n <= first ? n - 1 : n));
    for (const [n, i] of order.entries()) {
      const mark = this.#marks[i], { place } = mark, anchor = look.see(place.point);
      if (!anchor) { fades[i] = { value: 0, isOn: false, box: null }; continue; }
      if (this.#turns[i].next) {
        this.#turns[i].value -= step;
        this.isFading = true;
        if (this.#turns[i].value <= 0) this.#turns[i] = { at: this.#turns[i].next, next: null, value: step < 1 ? 0 : 1 };
      }
      const turn = this.#turns[i], { box, whole, hasNote } = this.#room(mark, anchor, look, visit, turn.at);
      // Names of events make room for it first.
      if (!turn.next && turn.value < 1 && !events.some((event) => event.opacity > 0 && meet(event.box, whole))) [turn.value, this.isFading] = [Math.min(turn.value + step, 1), true];
      const most = this.#strength(box, anchor.facing, look);
      let strength = most;
      // Events have made room for the home, which is the first of the marks. On a visit they make room for the city visited instead, which is then the first.
      const before = (place.isHome && !visit) || (i === first && n === 0) ? [] : held;
      if (takesTurns) {
        const fade = fades[i], room = grown(whole, fade.isOn ? STAY : COME);
        fade.isOn = strength > 0 && (!visit?.isMoving || (i === first && visit.showsPlace)) && !before.some((other) => other.strength > 0 && meet(room, other.box)) && !blocks.some((other) => meet(room, other));
        fade.box = whole;
        // It waits for a name that is leaving the same spot.
        const waits = fade.isOn && step < 1 && fade.value < 1 && fades.some((other, k) => k !== i && other.value > 0 && meet(other.box, whole));
        fade.value = !fade.isOn ? Math.max(fade.value - step, 0) : waits ? fade.value : Math.min(fade.value + step, 1);
        if (fade.isOn) held.push({ box: whole, strength: 1 });
        strength = Math.min(strength, fade.value);
        if (fade.isOn ? fade.value < 1 && !waits : fade.value > 0) this.isFading = true;
      } else {
        for (const other of before) if (strength > 0) strength = Math.min(strength, Math.max((gap(whole, other.box) - 4) / 5, 1 - other.strength * 10));
        for (const other of blocks) strength = Math.min(strength, (gap(whole, other) - 4) / 5);
        // Never more than it has near the edge of the globe.
        if (this.#settling > 0) strength = Math.min(Math.max(strength, fades[i].value - step), fades[i].value + step, most);
        fades[i] = { value: Math.max(strength, 0), isOn: strength > 0, box: whole };
      }
      if (!(strength > 0)) continue;
      if (!takesTurns) held.push({ box: whole, strength });
      const along = (anchor.x - look.x) / look.radius, { side } = turn.at, said = strength * turn.value, { height } = KINDS[mark.kind];
      // Each line slides across its dot as one alone would, or begins or ends beside it.
      const middle = (line) => (side === 2 ? box.x + line / 2 : side === 3 ? box.x + box.width - line / 2 : anchor.x - (line * (along + 1)) / 2 + line / 2);
      shown.push({
        place, x: anchor.x, y: anchor.y, box, opacity: said, dot: strength, name: { x: middle(this.#width(mark)), y: box.y + height / 2 },
        note: hasNote ? { text: this.note.text, x: middle(this.#measure(this.note.text, "note")), y: box.y + height + KINDS.note.height / 2 } : null,
      });
    }
    if (at === null) this.#settling = 0;
    if (this.#settling > 0 && !visit) this.isFading = true;
    return shown;
  }
}
