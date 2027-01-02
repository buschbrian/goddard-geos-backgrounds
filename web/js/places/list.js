// "Your Cities" in the menu: a row for each, which opens to what can be done with it. Over the home's stands its value and its 30-day line.
import { timeOf } from "../fields.js";
import { COUNT, chart, heading, series as days } from "../panels/chart.js";
import { make, row } from "./parts.js";
import { MENU, VALUE, entry, remove } from "./words.js";

const WIDTH = 256, TALL = 44;   // points of the line's picture

export class List {
  element = make("div", "cities");
  #open = null;   // the name of the city whose rows are open
  #key = "";

  /** on: fly(city), home(i), remove(i). */
  constructor(on) { this.on = on; }

  /** own: the cities. goal: the one the globe is at or on its way to. */
  update(own, { goal, value, series, time, slots }) {
    const key = JSON.stringify([own.map(({ name, latitude, longitude, isHome }) => [name, latitude, longitude, isHome]), this.#open, goal?.name]);
    if (key !== this.#key) {
      const held = this.element.contains(document.activeElement) ? document.activeElement.dataset.is : null;
      this.#key = key;
      this.#build(own, goal);
      if (held !== null) ([...this.element.querySelectorAll("[data-is]")].find((one) => one.dataset.is === held) ?? this.element.querySelector(".row"))?.focus();
    }
    this.#say({ value, series, time, slots });
  }

  #build(own, goal) {
    this.now = null;
    this.element.replaceChildren(...own.flatMap((city, i) => {
      const isOpen = this.#open === city.name, head = row(entry(city), { run: () => { this.#open = isOpen ? null : city.name; this.on.change(); } }), out = [head];
      head.classList.add("opens");
      head.dataset.is = `city ${city.name}`;
      head.setAttribute("aria-expanded", isOpen);
      if (city.isHome) out.push((this.now = this.#home()).element);
      if (!isOpen) return out;
      const group = make("div", "of"), isGoal = goal?.name === city.name;
      group.setAttribute("role", "group");
      group.setAttribute("aria-label", city.name);
      const here = row(MENU.here, { isOn: isGoal, run: () => this.on.fly(city) }), home = row(MENU.isHome, { isOn: city.isHome, run: () => this.on.home(i) });
      here.setAttribute("aria-pressed", isGoal);
      home.setAttribute("role", "switch");
      home.setAttribute("aria-checked", city.isHome);
      group.append(here, home, row(remove(city), { run: () => { this.#open = null; this.on.remove(i); } }));
      [...group.children].forEach((one, k) => { one.dataset.is = `${city.name} ${k}`; });
      return [...out, group];
    }));
  }

  #home() {
    const element = make("div", "home"), value = make("p", "value"), head = make("p", "over"), words = make("p", "note", VALUE), title = make("span"), range = make("span");
    head.append(title, range);
    const picture = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    for (const [name, one] of [["viewBox", `0 0 ${WIDTH} ${TALL}`], ["aria-hidden", "true"]]) picture.setAttribute(name, one);
    picture.innerHTML = '<path/><circle r="3"/>';
    element.append(value, head, picture, words);
    return { element, value, head, title, range, picture };
  }
  #say({ value, series, time, slots }) {
    if (!this.now) return;
    const { now } = this, put = (one, words) => { if (one.textContent !== words) one.textContent = words; };
    put(now.value, value);
    const isKnown = !!series?.fields;
    now.head.hidden = !isKnown && !series?.words;
    now.picture.toggleAttribute("hidden", !isKnown);
    if (!isKnown) { put(now.title, series?.words ?? ""); return put(now.range, ""); }
    const all = days(series.fields, (field) => field.value ?? NaN, timeOf(series.fields.at(-1).time)), line = chart(all, { width: WIDTH, height: TALL, slots, time });
    put(now.title, line.known === COUNT ? "30 days" : `30 days, ${line.known} fields`);
    put(now.range, heading(series.layer, line, { home: series.name }).range);
    const [path, dot] = now.picture.children;
    path.setAttribute("d", line.path);
    dot.style.display = line.marker ? "" : "none";
    if (line.marker) for (const [name, at] of [["cx", line.marker.x], ["cy", line.marker.y]]) dot.setAttribute(name, at);
  }
}
