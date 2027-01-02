// The questions of CityDialog in Cities.swift, on a pane of glass: which city, and then whether it is that one and what to call it.
import { BUTTONS, LOCATION, ask, confirm, named, nothing } from "./words.js";
import { listed, readWorld, search } from "./cities.js";
import { coordinates } from "./home.js";
import { make, row } from "./parts.js";

let count = 0;

export class Pane {
  #world = null; #back = null; #turn = 0;

  /** cities() are those of the globe, view(city) what the advice needs, and done(city) is given the one that was added. */
  constructor(slot, { cities, advice, done }) {
    Object.assign(this, { slot, cities, advice, done });
  }
  get isOpen() { return !!this.element; }

  open(isHome) {
    this.close();
    this.isHome = isHome;
    this.#back = document.activeElement;
    const element = (this.element = make("div", "glass"));
    Object.assign(element, { id: "city" });
    for (const [name, value] of [["role", "dialog"], ["aria-modal", "false"], ["aria-labelledby", "city-title"], ["data-glass", "menu"]]) element.setAttribute(name, value);
    element.addEventListener("keydown", (event) => this.#key(event));
    this.slot.append(element);
    this.#ask();
    this.#read();
  }
  close() {
    if (!this.element) return;
    const hadFocus = this.element.contains(document.activeElement);
    ++this.#turn;
    this.element.remove();
    this.element = null;
    if (hadFocus) (this.#back?.isConnected && this.#back.checkVisibility({ visibilityProperty: true }) ? this.#back : document.getElementById("options"))?.focus();
  }

  /** The full list is only fetched when someone looks for a city. */
  async #read() {
    if (this.#world) return;
    const text = await fetch(new URL("world.txt", import.meta.url)).then((reply) => (reply.ok ? reply.text() : null)).catch(() => null);
    if (text) this.#world ??= readWorld(text, this.cities());
    this.refresh?.();
  }
  get #list() { return this.#world ?? listed(this.cities()); }

  #fill(title, ...parts) {
    const head = make("div", "head"), name = make("h2", "", title), shut = make("button", "shut", BUTTONS.cancel), body = make("form", "ask");
    name.id = "city-title";
    shut.type = "button";
    shut.onclick = () => this.close();
    head.append(name, shut);
    body.append(...parts);
    body.noValidate = true;
    this.element.replaceChildren(head, body);
    return body;
  }
  #field(label, value) {
    const wrap = make("label", "field"), input = make("input");
    Object.assign(input, { type: "text", name: "city", value, autocomplete: "off", spellcheck: false, enterKeyHint: "go", maxLength: 200 });
    input.setAttribute("autocapitalize", "words");
    wrap.append(make("span", "", label), input);
    return { wrap, input };
  }
  #button(words) { const button = make("button", "main", words); button.type = "submit"; return button; }

  #ask(text = "") {
    const words = make("p"), { wrap, input } = this.#field("City, or latitude and longitude", text), results = make("div", "results"), said = make("p", "said"), body = this.#fill(ask(this.isHome, 0).title, words, wrap, results, said);
    results.id = `city-results-${++count}`;
    results.setAttribute("role", "group");
    results.setAttribute("aria-label", "Places found");
    input.setAttribute("aria-controls", results.id);
    said.setAttribute("role", "status");
    const find = this.#button(BUTTONS.find), mine = row(LOCATION.name, { words: LOCATION.words, run: () => this.#locate(mine, said) });
    mine.classList.add("mine");
    if (!navigator.geolocation || !isSecureContext) mine.hidden = true;
    body.append(find, mine);
    const show = () => {
      const at = coordinates(input.value), found = at ? [] : search(input.value, this.#list);
      results.replaceChildren(...found.map((city) => row(city.name, { words: city.where, run: () => this.#confirm(city, input.value) })));
      return at ? { name: "", ...at } : found[0];
    };
    this.refresh = () => {
      words.textContent = ask(this.isHome, this.#list.length).words;
      if (input.isConnected) show();
    };
    input.oninput = () => { said.textContent = ""; show(); };
    body.onsubmit = (event) => {
      event.preventDefault();
      const typed = input.value.trim();
      if (!typed) return input.focus();
      const first = show();
      if (first) return this.#confirm(first, typed);
      const { title, words } = nothing(typed, this.#list.length);
      said.textContent = `${title}. ${words}`;
      input.select();
    };
    this.refresh();
    input.focus();
  }

  /** The browser's own location, which is asked for only here. Two decimals are finer than the model's cells, and are all that is kept. */
  #locate(button, said) {
    const turn = ++this.#turn;
    button.setAttribute("aria-disabled", "true");
    said.textContent = LOCATION.waits;
    const end = (use) => (one) => {
      if (turn !== this.#turn || !button.isConnected) return;
      button.removeAttribute("aria-disabled");
      said.textContent = "";
      use(one);
    };
    navigator.geolocation.getCurrentPosition(
      end(({ coords }) => this.#confirm({ name: "", latitude: +coords.latitude.toFixed(2), longitude: +coords.longitude.toFixed(2) }, "")),
      end(({ code }) => { said.textContent = code === 1 ? LOCATION.refused : LOCATION.failed; }),
      { timeout: 20_000, maximumAge: 600_000 });
  }

  #confirm(city, typed) {
    ++this.#turn;
    this.refresh = null;
    const { title, words, label } = confirm(city, this.isHome, ...this.advice(city)), { wrap, input } = this.#field(label, city.name), back = make("button", "", "Back"), body = this.#fill(title, make("p", "lines", words), wrap);
    const buttons = make("div", "buttons");
    back.type = "button";
    back.onclick = () => this.#ask(typed);
    buttons.append(back, this.#button(BUTTONS.add));
    body.append(buttons);
    body.onsubmit = (event) => {
      event.preventDefault();
      const name = named(input.value, city), { isHome } = this;
      this.close();
      this.done({ name, latitude: city.latitude, longitude: city.longitude, isHome });
    };
    input.select();
    input.focus();
  }

  #key(event) {
    if (event.key === "Escape") { event.stopPropagation(); return this.close(); }
    const all = [...this.element.querySelectorAll("input, .row:not([hidden]), .main")], at = all.indexOf(document.activeElement), to = { ArrowDown: at + 1, ArrowUp: at - 1 }[event.key];
    if (to !== undefined && at >= 0) {
      all[Math.min(Math.max(to, 0), all.length - 1)].focus();
      event.preventDefault();
    }
    if (to !== undefined || event.target.matches("input")) event.stopPropagation();
  }
}
