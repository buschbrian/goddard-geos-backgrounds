// Every part of the page, each in a folder of its own. Nobody has to edit this list. "How the page is put together" in README.md says what a part offers.
import glass from "./glass/index.js";
import playback from "./playback/index.js";
import tour from "./tour/index.js";
import look from "./look/index.js";
import panels from "./panels/index.js";
import events from "./events/index.js";
import places from "./places/index.js";

export const FEATURES = [glass, playback, tour, look, panels, events, places];

/** Calls one hook of every part that has it. A part that fails is left out from then on, and the page goes on without it. */
export function caller(features, complain = console.error) {
  const broken = new Set();
  const run = (feature, hook, args) => {
    if (!feature[hook] || broken.has(feature)) return undefined;
    try { return feature[hook](...args); } catch (error) {
      broken.add(feature);
      complain(`The part "${feature.id}" failed in ${hook} and is left out:`, error);
      return undefined;
    }
  };
  return {
    /** All of them, for what they do. */
    each(hook, ...args) { for (const feature of features) run(feature, hook, args); },
    /** The first answer that is not undefined, null or false. */
    first(hook, ...args) {
      for (const feature of features) { const answer = run(feature, hook, args); if (answer) return answer; }
      return undefined;
    },
    /** Each one's answer on what the one before it gave. */
    pass(hook, page, value, ...args) { return features.reduce((now, feature) => run(feature, hook, [page, now, ...args]) ?? now, value); },
  };
}
