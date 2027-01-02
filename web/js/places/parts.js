// The rows of the menu, for the two places where this part builds its own: the list of your cities, and the questions.
export function make(tag, className = "", words) {
  const element = document.createElement(tag);
  if (className) element.className = className;
  if (words !== undefined) element.textContent = words;
  return element;
}
/** A row as css/glass.css has it: a check mark, a name with words under it, and something at the end. */
export function row(name, { words = "", hint = "", isOn = false, run } = {}) {
  const button = make("button", "row"), text = make("span", "name"), tick = make("span", "tick");
  button.type = "button";
  tick.setAttribute("aria-hidden", "true");
  text.append(make("span", "", name), make("small", "", words));
  button.append(tick, text, make("kbd", "", hint));
  button.classList.toggle("on", isOn);
  button.onclick = run;
  return button;
}
