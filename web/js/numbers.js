// The numbers of one field, in the words and the rounding of Species.swift and PanelsLayer.swift. Change them there first.

/** As C's %.Nf, which gives a tie to the even digit: 54.25 is 54.2. toFixed would say 54.3. */
export function fixed(value, digits) {
  const scaled = Math.fround(value) * 10 ** digits, whole = Math.floor(scaled);   // exact: a float has few enough bits
  const rounded = scaled - whole === 0.5 ? whole + (whole % 2) : Math.round(scaled);
  return (rounded / 10 ** digits).toFixed(digits);
}

const unit = (name) => ({ vapor: " kg/m²", rain: " mm/h" })[name] ?? "";
const mean = (name, v) => fixed(v, { vapor: 2, rain: 3 }[name] ?? 4);
/** Not finer than half precision, in which the fields are kept. */
const peak = (name, v) => (name === "vapor" || name === "rain" ? fixed(v, v < 100 ? 1 : 0) : fixed(v, v < 1 ? 3 : 2));

/** field is an entry of the layer's index, or nothing where there is none. */
export function numbers(name, level, field) {
  const known = field && ["mean", "max", "maxLatitude", "maxLongitude", "shareAbove"].every((key) => Number.isFinite(field[key]));
  const { maxLatitude: y, maxLongitude: x } = field ?? {};
  const place = known ? ` at ${fixed(Math.abs(y), 1)}° ${y < 0 ? "S" : "N"}, ${fixed(Math.abs(x), 1)}° ${x < 0 ? "W" : "E"}` : "";
  return {
    "mean-name": "Global mean" + (unit(name) && `,${unit(name)}`), mean: known ? mean(name, field.mean) : "—",
    "share-name": `Share of globe above ${+Math.fround(level).toPrecision(6)}${unit(name)}`, share: known ? `${fixed(Math.fround(field.shareAbove) * 100, 1)}%` : "—",
    "peak-name": "Maximum" + place, peak: known ? peak(name, field.max) : "—",
  };
}
