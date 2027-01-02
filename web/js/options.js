// What a person can choose, and where each choice comes from: the address first, then what this browser keeps, then the default.
const KEEP = "geos.v1", KINDS = ["switch", "one", "data", "action", "view"];
const read = (x, page) => (typeof x === "function" ? x(page) : x);

/** An option is { id, group, kind, name, ... }, as "How the page is put together" in README.md says. */
export class Options {
  #all = new Map();
  #now = new Map();      // chosen since the page was opened
  #heard = [];
  #asked; #address; #storage; #read = null;   // what is kept, as last read

  /** storage is a function, because in a private window even looking at localStorage may throw. page is what an option's functions are given. */
  constructor({ address = "http://localhost/", storage = () => globalThis.localStorage, page } = {}) {
    Object.assign(this, { page });
    this.#address = new URL(address);
    this.#asked = new URLSearchParams(this.#address.search);
    this.#storage = storage;
  }

  declare(options) {
    for (const option of options) {
      if (!KINDS.includes(option.kind) || !option.id) throw new Error(`Not an option: ${JSON.stringify(option.id)}`);
      if (this.#all.has(option.id) || option.id === "at") throw new Error(`The option ${option.id} is there already`);
      this.#all.set(option.id, option);
    }
  }
  get all() { return [...this.#all.values()]; }
  option(id) { return this.#all.get(id); }
  /** Those that can be chosen now, each as { value, name, words }. */
  values(id) { return (read(this.#all.get(id)?.values, this.page) ?? []).map((one) => (typeof one === "object" ? { ...one, name: read(one.name, this.page), words: read(one.words, this.page) } : { value: one, name: String(one) })); }
  default(id) { return read(this.#all.get(id)?.default, this.page); }

  #has(option) { return !!option && option.kind !== "action" && option.kind !== "view"; }
  #isPrivate(option) { return option.kind === "data" || !!option.isPrivate; }
  #accepts(option, value) {
    if (option.kind === "switch") return typeof value === "boolean";
    if (option.kind === "one") return this.values(option.id).some((one) => one.value === value);
    return !!option.accepts?.(value);
  }
  #fromAddress(option) {
    const text = this.#asked.get(option.id);
    if (option.kind === "switch") return { 1: true, 0: false, on: true, off: false }[text];
    return this.values(option.id).find((one) => String(one.value) === text)?.value;
  }
  #kept(isFresh = false) {
    if (this.#read && !isFresh) return this.#read;
    try {
      const all = JSON.parse(this.#storage().getItem(KEEP));
      return (this.#read = all && typeof all === "object" && !Array.isArray(all) ? all : {});
    } catch { return (this.#read = {}); }
  }
  #keep(change) {
    try {
      const all = this.#kept(true);   // another tab may have written
      change(all);
      this.#storage().setItem(KEEP, JSON.stringify(all));
    } catch { /* A private window, or no room: the choice lasts as long as the page. */ }
  }

  /** Undefined for an option that is not there. */
  get(id) {
    const option = this.#all.get(id);
    if (!this.#has(option)) return undefined;
    let value;
    if (this.#now.has(id)) value = this.#now.get(id);
    else if (this.#asked.has(id) && !this.#isPrivate(option)) value = this.#fromAddress(option);
    else { const kept = this.#kept(); if (Object.hasOwn(kept, id)) value = kept[id]; }
    return value !== undefined && this.#accepts(option, value) ? value : this.default(id);
  }

  /** What a person chose is kept in this browser. What the page does by itself, such as the tour's 30 days, is not: isLasting is false. */
  set(id, value, isLasting = true) {
    const option = this.#all.get(id);
    if (!this.#has(option) || !this.#accepts(option, value)) return false;
    this.#change([id], () => {
      this.#now.set(id, value);
      if (isLasting) this.#keep((all) => { all[id] = value; });
    });
    return true;
  }
  /** Another value for a while, which is not kept. Gives what puts the chosen one back, unless something else was chosen since. */
  lend(id, value) {
    const chosen = this.get(id);
    this.set(id, value, false);
    return () => { if (this.get(id) === value) this.set(id, chosen, false); };
  }
  /** Back to the defaults. */
  reset(ids) {
    const own = ids.filter((id) => this.#has(this.#all.get(id)));
    this.#change(own, () => {
      for (const id of own) { this.#now.delete(id); this.#asked.delete(id); }
      this.#keep((all) => { for (const id of own) delete all[id]; });
    });
  }
  #change(ids, change) {
    const before = ids.map((id) => this.get(id));
    change();
    ids.forEach((id, i) => {
      const value = this.get(id);
      if (value !== before[i]) for (const one of [...this.#heard]) if (one.id === id || one.id === "*") one.fn(value, id);
    });
  }
  /** fn(value, id) after each change. "*" is every option. Gives what stops it. */
  on(id, fn) {
    const one = { id, fn };
    this.#heard.push(one);
    return () => { this.#heard = this.#heard.filter((other) => other !== one); };
  }

  /** An address that opens the same view: what differs from the default, and what is marked isShared always. Never what is private, such as a home. */
  link(more = {}) {
    const link = new URL(this.#address), words = new URLSearchParams();
    for (const option of this.#all.values()) {
      if (!this.#has(option) || this.#isPrivate(option)) continue;
      const value = this.get(option.id);
      if (value !== undefined && (option.isShared || value !== this.default(option.id))) words.set(option.id, option.kind === "switch" ? +value : value);
    }
    for (const [name, value] of Object.entries(more)) words.set(name, value);
    [link.search, link.hash] = [words, ""];
    return link.href;
  }
}
