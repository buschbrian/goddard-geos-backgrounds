// The numbers beside the globe, and what the page says about itself in the menu.
import { label } from "../fields.js";
import { numbers } from "../numbers.js";

const NUMBERS = `<dl>
  <dt id="mean-name"></dt><dd id="mean"></dd>
  <dt id="share-name"></dt><dd id="share"></dd>
  <dt id="peak-name"></dt><dd id="peak"></dd>
</dl><p>Numbers calculated by this project</p>`;

const ABOUT = `<p>This page shows NASA’s GEOS-FP weather and aerosol model on a turning globe, one layer at a time.</p>
<p><strong>A NASA model, not a measurement.</strong> The model works out a field every 3 hours. Each one is shown as it is stored at its own time. What moves between two of them is an estimate by this page.</p>
<dl>
  <dt>Newest field</dt><dd data-newest></dd>
  <dt>Model</dt><dd>GEOS-FP, NASA Goddard</dd>
  <dt>Data</dt><dd>NASA Center for Climate Simulation</dd>
  <dt>City lights</dt><dd>NASA Black Marble</dd>
  <dt>Map</dt><dd>Natural Earth</dd>
</dl>
<p>This page is not made or endorsed by NASA.</p>
<p><a href="https://github.com/buschbrian/geos-visualization-background">Source code</a></p>`;

let slot, about;
function sayNewest(page) {
  const newest = page.clock.slots.at(-1);
  if (about) about.querySelector("[data-newest]").textContent = newest ? label(newest.time) : "None yet";
}

export default {
  id: "panels",
  options: [
    { id: "about", group: "About", kind: "view", name: "About this page", build(page) {
      about = document.createElement("div");
      about.className = "prose";
      about.innerHTML = ABOUT;
      sayNewest(page);
      return about;
    } },
  ],
  mount(page) {
    slot = page.slots.numbers;
    slot.insertAdjacentHTML("beforeend", NUMBERS);
    slot.hidden = true;
  },
  layer(page, name, index) {
    slot.hidden = !index || !page.clock.slots.length;
    sayNewest(page);
  },
  frame(page, { field }) {
    const shown = numbers(page.layer, page.index?.level, field);
    for (const [id, words] of Object.entries(shown)) {
      const place = document.getElementById(id);
      if (place.textContent !== words) place.textContent = words;
    }
  },
};
