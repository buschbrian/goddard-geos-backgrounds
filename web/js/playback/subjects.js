// What the page is about: some layers, and what is always drawn over them. Ported from Sources/SeaSaltBackground/Subject.swift, without what the
// browser does not hold: salt and dust together, the layers of satellites, clouds and gases, and the two subjects made only of those. Change it there first.
import { LAYERS } from "../layers.js";

/** What can be shown, in the order of the menu, and its key. A key never changes its meaning: 3 is the app's for salt and dust together. */
export const KEYS = { "salt": "1", "dust": "2", "carbon": "4", "sulfate-nitrate": "5", "all-aerosols": "6", "vapor": "7", "rain": "8", "turns": "9" };
const SINGLE = Object.keys(KEYS).filter((show) => show !== "turns");

/** In the order of the menu. The last has every layer in turn. */
export const SUBJECTS = {
  aerosols: { name: "Aerosols", layers: ["salt", "dust", "carbon", "sulfate-nitrate", "all-aerosols"], overlays: [] },
  weather: { name: "Weather", layers: ["vapor", "rain"], overlays: [] },
  events: { name: "Events", layers: ["rain", "carbon", "all-aerosols"], overlays: ["events"] },
  everything: { name: "All Layers", layers: SINGLE, overlays: [] },
};
const ALL = Object.keys(SUBJECTS);
const has = (subject, show) => Object.hasOwn(SUBJECTS, subject) && (show === "turns" || SUBJECTS[subject].layers.includes(show));

export const nameOf = (show) => (show === "turns" ? "Take Turns" : LAYERS[show].name);
/** Where a choice belongs that was made without a subject. */
export const holding = (show) => (show === "turns" ? "everything" : ALL.find((subject) => has(subject, show)) ?? "everything");

/** The subject, and what each subject showed last. It never changes: each choice makes a new one. */
export class Choice {
  /** offer: the layers that are published, at least one. A subject or layer without fields gives way to the first that has some. */
  constructor(show, { subject, last = {}, offer = SINGLE } = {}) {
    this.offer = SINGLE.filter((layer) => offer.includes(layer));
    const home = has(subject, show) ? subject : holding(show), isOffered = this.#offers(home);
    this.subject = isOffered ? home : this.subjects[0];
    this.last = Object.fromEntries(Object.entries(last).filter(([name, one]) => has(name, one) && this.#offers(name) && this.#offersShow(one)));
    this.last[this.subject] = isOffered && this.#offersShow(show) ? show : this.#layers(this.subject)[0];
  }
  #layers(subject) { return SUBJECTS[subject].layers.filter((layer) => this.offer.includes(layer)); }
  #offers(subject) { return this.#layers(subject).length > 0; }
  #offersShow(show) { return show === "turns" || this.offer.includes(show); }

  get show() { return this.last[this.subject]; }
  /** What can be chosen, in the order of the menu. */
  get subjects() { return ALL.filter((subject) => this.#offers(subject)); }
  get shows() { return [...this.#layers(this.subject), "turns"]; }
  /** The layers of the choice. Taking turns goes through the subject's one at a time, in the order of LAYERS, which is that of Species. */
  get layers() { return this.show === "turns" ? Object.keys(LAYERS).filter((layer) => this.#layers(this.subject).includes(layer)) : [this.show]; }

  /** With another layer, or taking turns. One that the subject does not have brings its own subject. */
  with(show) { return new Choice(show, this); }
  /** With another subject, as it was left, or with its first layer. */
  in(subject) { return new Choice(this.last[subject] ?? this.#layers(subject)[0], { ...this, subject }); }

  /** The one to show now. Taking turns goes on from the layer on screen if the subject has it. */
  layer(onScreen) { return this.layers.includes(onScreen) ? onScreen : this.layers[0]; }
  /** The one after it, when the loop ends. */
  after(layer) { return this.layers[(this.layers.indexOf(layer) + 1) % this.layers.length]; }

  /** For Next Layer, which passes over taking turns, and Next Subject. Null where there is no other. */
  get next() { return follow(this.shows, this.show).find((show) => show !== "turns") ?? null; }
  get nextSubject() { return follow(this.subjects, this.subject)[0] ?? null; }

  /** chosen: a person's own switches, which a subject never changes. */
  draws(overlay, chosen = []) { return this.isAlways(overlay) || chosen.includes(overlay); }
  isAlways(overlay) { return SUBJECTS[this.subject].overlays.includes(overlay); }

  get saved() { return { show: this.show, subject: this.subject, last: { ...this.last } }; }
  /** From what was saved, whatever it is. What is damaged is left out, and the subject counts only while the layer is the one saved with it. */
  static from(saved, offer) {
    const { show, subject, last } = saved && typeof saved === "object" ? saved : {};
    const known = last && typeof last === "object" ? last : {}, one = Object.hasOwn(KEYS, show) ? show : "salt";
    return new Choice(one, { subject: known[subject] === one ? subject : undefined, last: known, offer });
  }
}
/** What comes after one in a list, once round. */
const follow = (all, one) => { const i = all.indexOf(one); return [...all.slice(i + 1), ...all.slice(0, i)]; };

/** What the page opens with: what the address asks for, and for the rest what was kept. asked has the address's layer, subject and show, which may be anything. */
export function opening({ asked = {}, saved, offer }) {
  const kept = Choice.from(saved, offer), layer = kept.offer.includes(asked.layer) ? asked.layer : null, show = asked.show === "turns" ? "turns" : layer;
  const subject = Object.hasOwn(SUBJECTS, asked.subject) && kept.subjects.includes(asked.subject) ? asked.subject : undefined;
  const choice = show ? new Choice(show, { subject, last: kept.last, offer }) : subject ? kept.in(subject) : kept;
  return { choice, layer: choice.layer(layer) };
}
