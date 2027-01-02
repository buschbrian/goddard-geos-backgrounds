// The Options menu and the controls on the page, built from the options that the parts declare.
// For a screen reader the menu is a dialog that does not block the page: its rows are buttons, switches and radio buttons, and may be anything else a part
// builds. So each can be reached by Tab, and the arrow keys also go from row to row without choosing.
export const GROUPS = ["Subject and Layers", "On the Globe", "Panels and Sizes", "Appearance", "Playback", "About"];

const read = (x, page) => (typeof x === "function" ? x(page) : x);
const isOn = (option, page) => (option.enabled ? !!option.enabled(page) : true);
const order = (a, b) => (a.order ?? 100) - (b.order ?? 100);

/** What is in a group, in order: headings, and rows each with the option it is of. Arithmetic only, so that it is tested without a page. */
export function rowsOf(group, page) {
  const rows = [];
  let last;
  for (const option of page.options.all.filter((one) => one.group === group && one.kind !== "data" && !one.isHidden?.(page)).sort(order)) {
    const heading = option.heading ?? (option.kind === "one" ? read(option.name, page) : undefined);
    if (heading && heading !== last) rows.push({ key: `heading ${heading}`, type: "heading", name: heading });
    else if (!heading && last) rows.push({ key: `line ${option.id}`, type: "line" });
    last = heading;
    const isEnabled = isOn(option, page), hint = option.hint ?? option.key?.toUpperCase();
    if (option.kind === "one") {
      const now = page.options.get(option.id);
      for (const { value, name, words, key, isOff } of page.options.values(option.id)) {
        rows.push({ key: `${option.id} ${value}`, type: "radio", option, value, name, words, hint: key?.toUpperCase(), isChecked: value === now, isEnabled: isEnabled && !isOff, set: heading });
      }
    } else {
      rows.push({ key: option.id, type: option.kind, option, name: read(option.name, page), words: read(option.words, page), hint, isChecked: option.kind === "switch" && (option.isChecked?.(page) ?? page.options.get(option.id)), isEnabled });
    }
  }
  return rows;
}

function make(tag, className, words) {
  const element = document.createElement(tag);
  if (className) element.className = className;
  if (words !== undefined) element.textContent = words;
  return element;
}
const put = (element, words) => { if (element.textContent !== words) element.textContent = words; };
function attribute(element, name, value) {
  if (value === null || value === undefined) element.removeAttribute(name);
  else if (element.getAttribute(name) !== String(value)) element.setAttribute(name, value);
}
/** A row of the menu, or of the list that opens from a control: a check mark, the name with its words under it, and the key. */
function rowElement(role) {
  const row = make("button", "row");
  row.type = "button";
  if (role) row.setAttribute("role", role);
  row.append(make("span", "tick"), make("span", "name"), make("kbd"));
  row.children[0].setAttribute("aria-hidden", "true");
  row.children[2].setAttribute("aria-hidden", "true");
  row.children[1].append(make("span"), make("small"));
  return row;
}
function fill(row, { name, words = "", hint = "", isChecked, isEnabled = true }) {
  const [, text, key] = row.children;
  put(text.firstChild, name);
  put(text.lastChild, words ?? "");
  put(key, hint);
  attribute(row, "aria-keyshortcuts", hint || null);
  row.classList.toggle("on", !!isChecked);
  attribute(row, "aria-disabled", isEnabled ? null : "true");
}
/** The arrow keys, Home and End go along the rows. True if the key was one of them. */
function walk(event, rows) {
  const at = rows.indexOf(document.activeElement), last = rows.length - 1;
  const to = { ArrowDown: at < last ? at + 1 : 0, ArrowUp: at > 0 ? at - 1 : last, Home: 0, End: last }[event.key];
  if (to === undefined || !rows.length) return false;
  rows[to].focus();
  rows[to].scrollIntoView({ block: "nearest" });
  return true;
}
const isField = (target) => target.matches("input, textarea, select, [contenteditable]");

export class Menu {
  isOpen = false;
  #group = null; #keys = ""; #rows = new Map(); #built = new Map(); #back = null;

  constructor(page, element) {
    Object.assign(this, { page, element });
    Object.assign(element, { className: "glass", hidden: true });
    for (const [name, value] of [["role", "dialog"], ["aria-modal", "false"], ["aria-labelledby", "menu-title"], ["data-glass", "menu"]]) element.setAttribute(name, value);
    const head = make("div", "head");
    this.back = make("button", "back");
    this.title = make("h2");
    this.title.id = "menu-title";
    this.shut = make("button", "shut", "Done");
    for (const button of [this.back, this.shut]) button.type = "button";
    this.body = make("div", "body");
    for (const name of ["scroll", "click"]) this.body.addEventListener(name, () => this.#cue());
    addEventListener("resize", () => this.#cue());
    head.append(this.back, this.title, this.shut);
    element.append(head, this.body);
    this.back.setAttribute("aria-label", "Back to all options");
    this.back.onclick = () => this.#leaveGroup();
    this.shut.onclick = () => this.close();
    element.addEventListener("keydown", (event) => this.#key(event));
    // On a phone the sheet covers most of the page, so a touch beside it closes it.
    addEventListener("pointerdown", ({ target }) => { if (this.isOpen && page.isNarrow && !element.contains(target) && !target.closest?.("#bar")) this.close(); });
  }

  /** Chooses, switches or runs, as a press on the row does. */
  press(option, value) {
    const { page } = this;
    if (!isOn(option, page)) return;
    if (option.kind === "switch") page.options.set(option.id, !page.options.get(option.id));
    else if (option.kind === "one") page.options.set(option.id, value);
    else option.run?.(page);
    if (option.closes && this.isOpen) this.close();
    page.refresh();
  }

  toggle() { this.isOpen ? this.close() : this.open(); }
  /** At the list of groups, or in one of them. */
  open(group = null) {
    if (!this.isOpen) this.#back = document.activeElement;
    this.isOpen = true;
    this.element.hidden = false;
    document.body.classList.add("menu");
    this.#show(group);
    this.page.refresh();
  }
  close() {
    if (!this.isOpen) return;
    const hadFocus = this.element.contains(document.activeElement);
    this.isOpen = false;
    this.element.hidden = true;
    document.body.classList.remove("menu");
    const back = this.#back?.isConnected && this.#back !== document.body && this.#back.checkVisibility({ visibilityProperty: true }) ? this.#back : this.page.bar.button;
    if (hadFocus) back.focus();
    this.page.refresh();
  }
  #show(group, from = null) {
    this.#group = group;
    this.#keys = "";
    this.refresh();
    this.body.scrollTop = 0;
    // A group that begins with something to read opens there, not at a choice farther down.
    const reads = this.body.querySelector(":scope > h3:first-child + .view") && this.back;
    (this.#rows.get(from) ?? reads ?? this.body.querySelector(".row.on[role=radio]") ?? this.body.querySelector(".row, input") ?? (group ? this.back : this.shut)).focus();
  }
  #leaveGroup() { this.#show(null, `group ${this.#group}`); }
  #focusable() { return [...this.body.querySelectorAll("button, a[href], input, select, textarea, [tabindex='0']")].filter((one) => one.checkVisibility()); }

  #key(event) {
    if (event.key === "Escape") { event.stopPropagation(); return this.close(); }
    // What is typed into a field is not for the page.
    if (isField(event.target)) return event.stopPropagation();
    const group = event.target.closest(".row")?.dataset.group;
    let isMine = true;
    const step = { ArrowDown: 54, ArrowUp: -54 }[event.key];
    if (event.key === "ArrowRight" && group) this.#show(group);
    else if (event.key === "ArrowLeft" && this.#group) this.#leaveGroup();
    else if (step && !this.body.querySelector(".row")) this.body.scrollBy(0, step);   // only words to read
    else isMine = walk(event, this.#focusable()) || event.key.startsWith("Arrow");
    if (isMine) { event.preventDefault(); event.stopPropagation(); }
  }

  /** Brings what is shown up to date. Rows stay the same elements while they are the same rows, so nothing loses the focus. */
  refresh() {
    if (!this.isOpen) return;
    const { page } = this, full = GROUPS.filter((group) => rowsOf(group, page).length);
    if (this.#group && !full.includes(this.#group)) this.#group = null;
    const group = this.#group, rows = group ? rowsOf(group, page) : full.map((name) => ({ key: `group ${name}`, type: "group", name, hint: page.options.all.find((one) => one.group === name && one.kind === "view" && one.key)?.key.toUpperCase() }));
    put(this.title, group ?? "Options");
    this.back.hidden = !group;
    const keys = rows.map((row) => row.key).join("|");
    if (keys !== this.#keys) this.#build(rows, keys);
    for (const row of rows) {
      const element = this.#rows.get(row.key);
      if (row.type === "view") row.option.update?.(page, element);
      else if (!["heading", "line"].includes(row.type)) {
        fill(element, row);
        if (row.type === "radio" || row.type === "switch") attribute(element, "aria-checked", !!row.isChecked);
      }
    }
    this.#cue();
  }
  /** The last rows fade while there are more below them. */
  #cue() { this.body.classList.toggle("more", this.body.scrollHeight - this.body.scrollTop - this.body.clientHeight > 4); }
  #build(rows, keys) {
    const held = [...this.#rows].find(([, element]) => element === document.activeElement)?.[0];
    this.#keys = keys;
    this.#rows.clear();
    this.body.replaceChildren();
    let set = this.body;
    for (const row of rows) {
      let element;
      if (row.type === "line") element = make("hr");
      else if (row.type === "heading") element = make("h3", "", row.name);
      else if (row.type === "view") {
        element = this.#built.get(row.key) ?? row.option.build(this.page);
        element.classList.add("view");
        this.#built.set(row.key, element);
      } else {
        element = rowElement({ radio: "radio", switch: "switch" }[row.type]);
        if (row.type === "group") {
          element.dataset.group = row.name;
          element.onclick = () => this.#show(row.name);
        } else element.onclick = () => this.press(row.option, row.value);
      }
      if (row.type === "radio") {
        if (set === this.body || set.dataset.of !== row.option.id) {
          set = make("div");
          set.dataset.of = row.option.id;
          set.setAttribute("role", "radiogroup");
          set.setAttribute("aria-label", row.set);
          this.body.append(set);
        }
        set.append(element);
      } else {
        set = this.body;
        set.append(element);
      }
      this.#rows.set(row.key, element);
    }
    if (held) this.#rows.get(held)?.focus();
  }
}

/** The controls on the page: a button for each option with a bar, and Options last. */
export class Bar {
  #controls = new Map(); #list = null;

  constructor(page, element) {
    Object.assign(this, { page, element });
    for (const option of page.options.all.filter((one) => one.bar).sort((a, b) => order(a.bar, b.bar))) {
      const button = this.#button(`bar-${option.id}`);
      if (option.bar.isWide) button.classList.add("wide");
      if (option.kind === "one") {
        button.classList.add("picks");
        button.setAttribute("aria-haspopup", "listbox");
        button.setAttribute("aria-expanded", "false");
        button.onclick = () => (this.#list?.option === option ? this.#shut() : this.#pick(option, button));
      } else button.onclick = () => page.menu.press(option);
      this.#controls.set(option, button);
    }
    this.button = this.#button("options");
    this.button.textContent = "Options";
    this.button.title = "Options (O)";
    this.button.setAttribute("aria-haspopup", "dialog");
    this.button.setAttribute("aria-controls", "menu");
    this.button.setAttribute("aria-keyshortcuts", "O");
    this.button.onclick = () => page.menu.toggle();
    addEventListener("pointerdown", ({ target }) => { if (this.#list && !this.#list.element.contains(target) && !this.#list.button.contains(target)) this.#shut(false); });
    addEventListener("resize", () => this.#shut(false));
  }
  #button(id) {
    const button = make("button", "glass");
    Object.assign(button, { type: "button", id });
    button.dataset.glass = "button";
    this.element.append(button);
    return button;
  }

  refresh() {
    const { page } = this;
    attribute(this.button, "aria-expanded", page.menu.isOpen);
    for (const [option, button] of this.#controls) {
      const isShown = (isOn(option, page) || option.bar.stays) && !option.isHidden?.(page);
      if (!isShown && button === document.activeElement) this.button.focus();   // the button is about to go
      button.hidden = !isShown;
      button.disabled = !isOn(option, page);
      const name = read(option.bar.name ?? option.name, page), now = option.kind === "one" ? page.options.values(option.id).find((one) => one.value === page.options.get(option.id))?.name ?? "" : name;
      put(button, now);
      if (option.kind === "one") attribute(button, "aria-label", `${name}: ${now}`);
      if (option.kind === "switch") attribute(button, "aria-pressed", page.options.get(option.id));
      const key = option.hint ?? option.key?.toUpperCase(), words = read(option.words, page);
      attribute(button, "title", [words ?? name, key && `(${key})`].filter(Boolean).join(" "));
      attribute(button, "aria-keyshortcuts", key);
    }
  }

  /** A list over a control, in place of the browser's own, which cannot be given the glass. */
  #pick(option, button) {
    this.#shut(false);
    const { page } = this, now = page.options.get(option.id), element = make("div", "glass list"), box = button.getBoundingClientRect();
    element.dataset.glass = "list";
    element.setAttribute("role", "listbox");
    element.setAttribute("aria-label", read(option.name, page));
    const rows = page.options.values(option.id).map((one) => {
      const row = rowElement("option");
      fill(row, { ...one, hint: one.key?.toUpperCase(), isChecked: one.value === now, isEnabled: !one.isOff });
      row.setAttribute("aria-selected", one.value === now);
      row.tabIndex = -1;
      row.onclick = () => { this.#shut(); page.menu.press(option, one.value); };
      return row;
    });
    element.append(...rows);
    element.style.bottom = `${innerHeight - box.top + 8}px`;
    element.style.maxHeight = `${box.top - 32}px`;
    page.slots.sheet.append(element);
    element.style.left = `${Math.max(Math.min(box.left, innerWidth - element.offsetWidth - 12), 12)}px`;
    element.onkeydown = (event) => {
      if (event.key === "Tab") return this.#shut();
      if (event.key === "Escape") this.#shut();
      else if (!walk(event, rows)) return;
      event.preventDefault();
      event.stopPropagation();
    };
    button.setAttribute("aria-expanded", "true");
    this.#list = { option, button, element };
    (rows.find((row) => row.classList.contains("on")) ?? rows[0])?.focus();
  }
  #shut(goesBack = true) {
    if (!this.#list) return;
    const { button, element } = this.#list;
    this.#list = null;
    element.remove();
    button.setAttribute("aria-expanded", "false");
    if (goesBack) button.focus();
  }
}
