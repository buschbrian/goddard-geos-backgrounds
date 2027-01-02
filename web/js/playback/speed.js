// How fast the loop plays, and how much is drawn. The words and numbers are those of Menu.swift, Wallpaper.swift and Lighter.swift. Change them there first.

const speed = (name, seconds) => ({ name: `${name}, ${seconds} seconds a day`, seconds, perField: seconds / 8 });
export const SPEEDS = { fast: speed("Fast", 2), normal: speed("Normal", 8), slow: speed("Slow", 40) };
export const WORDS = { first: "Back to the First Day", newest: "Go to the Newest Day", turning: "Turn the Globe", speed: "Speed", lighter: "Lighter" };

/** Whether the globe turns by itself. Until someone chooses, that follows Reduce Motion. */
export const turnsGlobe = (chosen, isCalm) => chosen ?? !isCalm;
/** What to keep after the switch is used. Back to the usual, it follows Reduce Motion again. */
export const toggledTurning = (chosen, isCalm) => (turnsGlobe(chosen, isCalm) === !isCalm ? isCalm : null);

/** Less drawing, for an older or smaller computer. It never changes a field, a number or a color scale. */
export const LIGHTER = ["automatic", "on", "off"];
/** memory: navigator.deviceMemory, in GB, which is never more than 8 in many browsers and unknown in others. So automatic is on only below that. */
export const isLighter = (choice, memory) => choice === "on" || (choice === "automatic" && memory < 8);
export const lighterName = (choice, memory) => (choice === "automatic" ? `Automatic (${isLighter(choice, memory) ? "on" : "off"} for this device)` : choice === "on" ? "On" : "Off");

/** Pixels for each point of the screen, each way. Width and height are in points. */
export function pixelRatio(isLighter, { width, height, ratio }) {
  if (!isLighter) return ratio;
  const pixels = width * height * ratio * ratio;
  return pixels > 3840 * 2160 ? ratio * 0.75 : Math.min(ratio, Math.max(0.75 * Math.min(ratio, 2), 1));
}
/** Frames a second at most. The slowest speed looks the same with fewer, unless the view itself moves.
 *  perField: the speed chosen. isMoving: the globe is steered, or flies, or is on tour. */
export const framesPerSecond = ({ isLighter, perField, isMoving }) => (isLighter || (perField > 2.5 && !isMoving) ? 30 : Infinity);
/** Whether to draw at this call of requestAnimationFrame. Both times in milliseconds: the screen's own are never exactly even. */
export const isDue = (now, last, rate) => now - last >= 1000 / rate - 2;

/** What these fields are to fetch, in bytes, from the sizes in the layer's index. */
export const bytesOf = (slots) => slots.reduce((sum, { field }) => sum + (field?.bytes ?? 0), 0);
/** In the app's words, rounded. */
export function size(bytes) {
  const megabytes = bytes / 1e6, step = megabytes >= 300 ? 50 : 5;
  return megabytes >= 1000 ? `${(megabytes / 1000).toFixed(1)} GB` : `${Math.max(Math.round(megabytes / step) * step, 1)} MB`;
}

/** Whether a layer's list, read again, has other fields than the one the page has. */
export const hasNews = (now, read) => !!read?.fields && JSON.stringify(read.fields.map((field) => field.time)) !== JSON.stringify((now?.fields ?? []).map((field) => field.time));
