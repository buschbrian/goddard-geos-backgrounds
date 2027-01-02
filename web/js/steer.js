// What a hand does to the globe: wheel, trackpad, drag, pinch and keys. Lengths are in points of the screen.
const KEY_STEP = 80, KEY_CLOSER = 1.25;
const KEYS = {
  ArrowLeft: { x: -KEY_STEP }, ArrowRight: { x: KEY_STEP }, ArrowUp: { y: KEY_STEP }, ArrowDown: { y: -KEY_STEP },
  "+": { closer: KEY_CLOSER }, "=": { closer: KEY_CLOSER }, "-": { closer: 1 / KEY_CLOSER }, _: { closer: 1 / KEY_CLOSER },
};
const COMMANDS = { 0: "whole", Home: "whole", Escape: "leave" };
/** Where keys are for writing. */
export const isWriting = (target) => !!target.closest?.("input, textarea, select, [contenteditable]");

/** on: touch() says whether a touch is for the globe, and hold, move, whole and leave do what was asked. stir() hears of the rest. */
export function steer(canvas, on) {
  const down = new Map();   // the fingers or the button on the globe, by their place
  const spread = () => {
    const [a, b] = [...down.values()];
    return { x: b ? (a.x + b.x) / 2 : a.x, y: b ? (a.y + b.y) / 2 : a.y, apart: b ? Math.max(Math.hypot(a.x - b.x, a.y - b.y), 20) : 0 };
  };
  canvas.addEventListener("pointerdown", (event) => {
    if (event.button || down.size > 1 || !on.touch()) return;
    canvas.setPointerCapture(event.pointerId);
    down.set(event.pointerId, { x: event.clientX, y: event.clientY });
    on.hold(true);
  });
  canvas.addEventListener("pointermove", (event) => {
    if (!down.has(event.pointerId)) return;
    const before = spread();
    down.set(event.pointerId, { x: event.clientX, y: event.clientY });
    const after = spread();
    if (after.x !== before.x || after.y !== before.y || after.apart !== before.apart) {
      on.move({ x: before.x - after.x, y: after.y - before.y, closer: before.apart ? after.apart / before.apart : 1 }, true);
    }
  });
  for (const end of ["pointerup", "pointercancel", "lostpointercapture"]) {
    canvas.addEventListener(end, (event) => { if (down.delete(event.pointerId) && !down.size) on.hold(false); });
  }
  canvas.addEventListener("wheel", (event) => {
    event.preventDefault();
    if (!on.touch()) return;
    // A pinch on a trackpad comes as a wheel with Control, in smaller steps.
    const points = event.deltaY * [1, 16, 400][event.deltaMode], rate = event.ctrlKey ? 0.01 : 0.002;
    on.move({ closer: Math.exp(-Math.min(Math.max(points * rate, -0.5), 0.5)) });
  }, { passive: false });
  // Safari has its own events for a pinch on a trackpad. On a touch screen it sends them beside the fingers' own.
  let size = 1;
  for (const name of ["gesturestart", "gesturechange"]) {
    canvas.addEventListener(name, (event) => {
      event.preventDefault();
      if (name === "gesturechange" && !down.size && on.touch()) on.move({ closer: event.scale / size });
      size = event.scale;
    });
  }

  let mouse = null;
  addEventListener("pointermove", ({ clientX, clientY }) => {
    // One that only tells of a change under a resting pointer is no touch.
    if (mouse && Math.hypot(clientX - mouse.x, clientY - mouse.y) > 2) on.stir();
    mouse = { x: clientX, y: clientY };
  });
  addEventListener("pointerdown", ({ target }) => { if (target !== canvas) on.stir(); });
  addEventListener("change", () => on.stir());
  addEventListener("keydown", (event) => {
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    const { key, target } = event, command = COMMANDS[key];
    if (command === "leave") return on.leave();
    if (!on.touch() || isWriting(target)) return;
    if (command) on[command]();
    else if (KEYS[key]) on.move(KEYS[key]);
    else return;
    event.preventDefault();
  });
}
