// The glass of the menu and the controls. css/glass.css draws it. A pass set with page.globe.setPost() can draw it with the globe instead.

function opacityOf(element) {
  let all = 1;
  for (let one = element; one && one !== document.body; one = one.parentElement) all *= +getComputedStyle(one).opacity;
  return all;
}
/** The panes that can be seen, in points of the page: the box, the radius of the corners, how far faded in, and the kind, such as "menu" or "button". */
function regions() {
  return [...document.querySelectorAll("[data-glass]")].filter((element) => element.checkVisibility({ visibilityProperty: true })).map((element) => {
    const { left, top, width, height } = element.getBoundingClientRect();
    return { element, kind: element.dataset.glass, x: left, y: top, width, height, radius: Math.min(parseFloat(getComputedStyle(element).borderTopLeftRadius) || 0, width / 2, height / 2), opacity: opacityOf(element) };
  }).filter(({ width, height, opacity }) => width > 0 && height > 0 && opacity > 0);
}

export default {
  id: "glass",
  options: [],
  mount(page) { page.glass = { regions }; },
};
