// What is shown and how it plays: the layer, the days, Pause, and the way back to the whole globe.
export default {
  id: "playback",
  options: [
    { id: "layer", group: "Subject and Layers", kind: "one", name: "Layer", isShared: true, bar: { order: 1, isWide: true },
      values: (page) => page.names.map((name) => ({ value: name, name: page.layers[name].name })), default: (page) => page.names[0] },
    { id: "whole", group: "On the Globe", kind: "action", name: "Whole Globe", hint: "0", bar: { order: 5, name: "Whole globe" },
      enabled: (page) => !page.isHome, run: (page) => page.whole() },
    { id: "pause", group: "Playback", order: 10, kind: "action", name: (page) => (page.clock.paused ? "Play" : "Pause"), key: "p", bar: { order: 3 },
      run: (page) => page.pause(!page.clock.paused) },
    { id: "days", group: "Playback", order: 50, kind: "one", name: "Days", isShared: true, bar: { order: 2, isWide: true },
      values: [3, 10, 30].map((value) => ({ value, name: `${value} days` })), default: 3 },
  ],
};
